param(
	[switch]$Auto,
	[switch]$NoReboot,
	[ValidateSet('full', 'ims', 'web')][string]$Mode,
	[string]$Operators,
	[ValidateSet('static', 'bundle', 'system')][string]$Sqlite
)

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$adb = Join-Path $root 'adb\adb.exe'
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\smswebhook\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\..\smswebhook\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\..\..\smswebhook\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = 'adb' }

# 支持三种目录布局：payload（发布包）、程序在 output\（开发目录）、程序与本脚本同级
$payload = Join-Path $root 'payload'
if (Test-Path (Join-Path $payload 'install.sh')) {
	$pkgRoot = $payload
	$scriptRoot = $payload
}
else {
	$pkgRoot = $root
	if (-not (Test-Path (Join-Path $root 'zxct-ims'))) { $pkgRoot = Join-Path $root 'output' }
	$scriptRoot = $root
}
$variantName = Split-Path $root -Leaf

$pkgFiles = @(
	(Join-Path $pkgRoot 'smswebhook'),
	(Join-Path $pkgRoot 'zxct-ims'),
	(Join-Path $scriptRoot 'install.sh'),
	(Join-Path $scriptRoot 'supervisor.sh'),
	(Join-Path $scriptRoot 'start.sh'),
	(Join-Path $scriptRoot 'stop.sh'),
	(Join-Path $scriptRoot 'global.sh')
)
# 精简版二进制（SQLite 动态链接），随包版与精简版共用，存在时一并推送
$slimPath = Join-Path $pkgRoot 'zxct-ims-slim'
if (Test-Path $slimPath) { $pkgFiles += $slimPath }
# 短信转发的精简版：只有 SQLite 动态链接，其余代码仍静态编入
$webSlimPath = Join-Path $pkgRoot 'smswebhook-slim'
if (Test-Path $webSlimPath) { $pkgFiles += $webSlimPath }
# 随包版 SQLite 运行库（3.45.1），只有随包版才推送并安装
$libPath = Join-Path $pkgRoot 'libsqlite.so'
if (Test-Path $libPath) { $pkgFiles += $libPath }
$script:serial = $null

# 安装包体积（只看本地文件，供运行库选择时展示）
function LocalKb($path) {
	if (Test-Path $path) { return [int][math]::Ceiling((Get-Item $path).Length / 1024) }
	return 0
}
$webKb = LocalKb (Join-Path $pkgRoot 'smswebhook')
$webSlimKb = LocalKb (Join-Path $pkgRoot 'smswebhook-slim')
$staticKb = LocalKb (Join-Path $pkgRoot 'zxct-ims')
$slimKb = LocalKb (Join-Path $pkgRoot 'zxct-ims-slim')
$scriptKb = 0
foreach ($n in @('supervisor.sh', 'start.sh', 'stop.sh', 'global.sh')) {
	$scriptKb += LocalKb (Join-Path $scriptRoot $n)
}
$needWeb = $webKb + $scriptKb
$needWebSlim = $webSlimKb + $scriptKb
$needImsSlim = $slimKb + $scriptKb
$needImsStatic = $staticKb + $scriptKb
$needFullSlim = $webSlimKb + $slimKb + $scriptKb
$needFullStatic = $webKb + $staticKb + $scriptKb
$libKb = LocalKb (Join-Path $pkgRoot 'libsqlite.so')
$needWebBundle = $webSlimKb + $libKb + $scriptKb
$needImsBundle = $slimKb + $libKb + $scriptKb
$needFullBundle = $webSlimKb + $slimKb + $libKb + $scriptKb

function Say($msg, $color) {
	if ($color) { Write-Host $msg -ForegroundColor $color } else { Write-Host $msg }
}
function Fail($msg) { Say $msg 'Red'; exit 1 }
# 用 PC 上的备份把设备恢复成安装前的状态（备份不在设备上，避免占 userdata 空间）
function Restore-Backup {
	Say "  正在回滚到安装前的版本 ..." 'Yellow'
	AdbShell 'sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1 || true' 60 | Out-Null
	AdbShell 'for F in /tmp/smsims.pid /tmp/smswebhook.daemon.pid /tmp/smswebhook.pid; do [ -f $F ] && kill -9 $(cat $F) 2>/dev/null; done; true' 20 | Out-Null
	foreach ($f in @('smswebhook','zxct-ims','smsims.conf','supervisor.sh','start.sh','stop.sh','global.sh','previous_path_sh')) {
		$remote = "/mnt/userdata/smsims/$f"
		if ($script:bkPresent.ContainsKey($f)) {
			& $adb -s $script:serial push (Join-Path $script:bkDir $f) $remote 2>&1 | Out-Null
		}
		else {
			AdbShell "rm -f $remote" 10 | Out-Null
		}
	}
	if ($script:bkHasLib) {
		AdbShell 'rm -rf /mnt/userdata/smsims/lib' 10 | Out-Null
		& $adb -s $script:serial push (Join-Path $script:bkDir 'lib') '/mnt/userdata/smsims/lib' 2>&1 | Out-Null
	}
	else {
		AdbShell 'rm -rf /mnt/userdata/smsims/lib' 10 | Out-Null
	}
	if ($script:bkHadConf) {
		& $adb -s $script:serial push (Join-Path $script:bkDir 'smswebhook.conf') '/mnt/userdata/etc_rw/smswebhook.conf' 2>&1 | Out-Null
	}
	else {
		AdbShell 'rm -f /mnt/userdata/etc_rw/smswebhook.conf' 10 | Out-Null
	}
	AdbShell 'cd /mnt/userdata/smsims 2>/dev/null && chmod 755 smswebhook zxct-ims *.sh 2>/dev/null; chmod 666 smsims.conf previous_path_sh 2>/dev/null; [ -d lib ] && chmod 755 lib/*.so 2>/dev/null; chmod 600 /mnt/userdata/etc_rw/smswebhook.conf 2>/dev/null; true' 20 | Out-Null
	if (-not $script:bkHadDir) { AdbShell 'rmdir /mnt/userdata/smsims 2>/dev/null; true' 10 | Out-Null }
	if ($script:bkWasRunning -and ((AdbShell '[ -x /mnt/userdata/smsims/supervisor.sh ] && echo YES' 10) -match 'YES')) {
		AdbShell '/bin/sh /mnt/userdata/smsims/supervisor.sh >>/tmp/smsims.log 2>&1 &' 15 | Out-Null
		Say "  已恢复原文件并重新启动原服务" 'Green'
	}
	else {
		Say "  已恢复原文件" 'Green'
	}
	AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 20 | Out-Null
}
function Get-DevSerial {
	$out = & $adb devices 2>$null
	foreach ($l in $out) {
		if ($l -match '^(\S+)\s+device\s*$') { return $Matches[1] }
	}
	return $null
}
function AdbShell($cmd, $timeoutSec = 30) {
	# 用独立进程执行并限时等待，防止设备重启/掉线时 adb shell 永久卡住。
	# Start-Job 中 adb shell 会挂住不返回，这里不能用。
	# 注意：$cmd 内部只能用单引号，外层由这里统一加双引号。
	$psi = New-Object System.Diagnostics.ProcessStartInfo
	$psi.FileName = $adb
	$psi.Arguments = '-s ' + $script:serial + ' shell "' + $cmd + '"'
	$psi.UseShellExecute = $false
	$psi.CreateNoWindow = $true
	$psi.RedirectStandardOutput = $true
	$psi.RedirectStandardError = $true
	$psi.RedirectStandardInput = $true
	# 设备端脚本输出是 UTF-8，不指定的话 PowerShell 会按 GBK 解码成乱码
	$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
	$psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
	try { $p = [System.Diagnostics.Process]::Start($psi) } catch { return '' }
	$p.StandardInput.Close()
	$outTask = $p.StandardOutput.ReadToEndAsync()
	$errTask = $p.StandardError.ReadToEndAsync()
	if (-not $p.WaitForExit($timeoutSec * 1000)) {
		try { $p.Kill() } catch { }
		return '__TIMEOUT__'
	}
	$text = $outTask.Result
	$null = $errTask.Result
	if ($null -eq $text) { return '' }
	return $text.Trim()
}
function Ask($msg) {
	if ($Auto) { return $true }
	$a = Read-Host $msg
	if ([string]::IsNullOrWhiteSpace($a)) { return $true }
	return ($a -match '^[Yy]')
}
# 默认“否”的询问：回车表示保留/不卸载
function AskNo($msg) {
	if ($Auto) { return $false }
	$a = Read-Host $msg
	return ($a -match '^[Yy]')
}
# 运营商多选：接受 1-4 或名称，按固定顺序输出逗号列表
function Normalize-Operators([string]$raw) {
	$map = @{
		'1' = 'mobile'; '2' = 'unicom'; '3' = 'telecom'; '4' = 'broadnet';
		'telecom' = 'telecom'; 'unicom' = 'unicom'; 'mobile' = 'mobile'; 'broadnet' = 'broadnet'
	}
	$picked = @{}
	if (-not [string]::IsNullOrWhiteSpace($raw)) {
		foreach ($t in ($raw.ToLower() -split '[,，\s]+')) {
			if (-not $t) { continue }
			if (-not $map.ContainsKey($t)) { Fail "[错误] 无效的运营商：$t（可选 1-4，或 telecom/unicom/mobile/broadnet）" }
			$picked[$map[$t]] = $true
		}
	}
	$list = @()
	foreach ($n in @('mobile', 'unicom', 'telecom', 'broadnet')) {
		if ($picked.ContainsKey($n)) { $list += $n }
	}
	if ($list.Count -eq 0) { return 'telecom' }
	return ($list -join ',')
}
function Operators-Text([string]$csv) {
	$labels = @{ 'telecom' = '电信'; 'unicom' = '联通'; 'mobile' = '移动'; 'broadnet' = '广电' }
	$out = @()
	foreach ($n in ($csv -split ',')) {
		if ($n -and $labels.ContainsKey($n)) { $out += $labels[$n] }
	}
	if ($out.Count -eq 0) { return '未选择' }
	return ($out -join ' + ')
}
function Wait-Offline($maxSec) {
	$t = 0
	while ($t -lt $maxSec) {
		if (-not (Get-DevSerial)) { return $true }
		Start-Sleep -Seconds 2
		$t += 2
	}
	return $false
}
function Wait-Online($maxSec) {
	$t = 0
	while ($t -lt $maxSec) {
		$s = Get-DevSerial
		if ($s) { $script:serial = $s; return $true }
		Start-Sleep -Seconds 3
		$t += 3
	}
	return $false
}

Say "============================================================"
Say "  smsims 安装（短信转发 + IMS 收发，支持移动 / 联通 / 电信 / 广电）"
Say "============================================================"
Say ""

foreach ($p in $pkgFiles) {
	if (-not (Test-Path $p)) { Fail "[错误] 缺少文件：$p`n请先运行 build-ims.sh 构建" }
}

$script:serial = Get-DevSerial
if (-not $script:serial) { & $adb devices; Fail "[错误] 未检测到 adb 设备" }
Say "使用设备：$($script:serial)"
Say "使用 adb ：$adb"
Say ""

Say "[预检] 检查设备架构 ..."
$archRaw = AdbShell 'uname -m 2>/dev/null' 15
if ($archRaw -eq '__TIMEOUT__') {
	Fail "[错误] 15 秒内设备无响应，adb shell 卡住。请确认设备已正常开机后重试。`n已中止，未做任何修改。"
}
$arch = (($archRaw -split "`n") | Where-Object { $_ -ne '' } | Select-Object -First 1)
if ($arch) { $arch = $arch.Trim() }
if (-not $arch) {
	Say "  [警告] 无法读取设备架构（uname 不可用）" 'Yellow'
	if (-not (Ask "仍要继续安装？[Y/n]")) { Say "已取消，未做任何修改。"; exit 0 }
}
else {
	Say "  设备架构：$arch"
	if ($arch -match '^(armv7|armv8)') { Say "  架构匹配（32 位 ARM）" 'Green' }
	else { Fail "[错误] 该设备为 $arch，不是 ARMv7 架构，当前程序无法运行。" }
}
Say "  设备可用空间 ..."
$dfOut = AdbShell 'df -k /mnt/userdata 2>/dev/null' 10
$dfLine = @($dfOut -split "`n" | Where-Object { $_ -match 'userdata|mtdblock' } | Select-Object -Last 1)
$dfCols = @(($dfLine -join '') -split '\s+' | Where-Object { $_ -ne '' })
if ($dfCols.Count -ge 4) { Say "  剩余空间 $($dfCols[3]) KB（总 $($dfCols[1]) KB）" }
Say ""

Say "[配置] 安装选项"
$curConf = AdbShell 'cat /mnt/userdata/smsims/smsims.conf 2>/dev/null' 10
$curMode = 'full'; $curOps = 'unicom,telecom,broadnet'; $curSqlite = 'system'
if ($curConf -match '(?m)^mode=(full|ims|web)') { $curMode = $Matches[1] }
if ($curConf -match '(?m)^operators=([a-z,]+)') { $curOps = $Matches[1] }
if ($curConf -match '(?m)^sqlite=(static|bundle|system)') { $curSqlite = $Matches[1] }
# 提示语里显示中文，避免出现 full/ims 这类内部值
$curModeText = '完整版'
if ($curMode -eq 'ims') { $curModeText = '仅 IMS' }
if ($curMode -eq 'web') { $curModeText = '仅短信转发' }
$curOpsText = Operators-Text $curOps
$curSqliteText = '内置版'
if ($curSqlite -eq 'bundle') { $curSqliteText = '随包版' }
elseif ($curSqlite -eq 'system') { $curSqliteText = '精简版' }
if (-not $Mode) {
	if ($Auto) { $Mode = $curMode }
	else {
		Say "  安装内容："
		Say "    1) 完整版（短信转发 + IMS 收发）"
		Say "    2) 仅 IMS"
		Say "    3) 仅短信转发"
		$a = Read-Host "  请选择 [回车保持当前：$curModeText]"
		if ($a -eq '1') { $Mode = 'full' }
		elseif ($a -eq '2') { $Mode = 'ims' }
		elseif ($a -eq '3') { $Mode = 'web' }
		else { $Mode = $curMode }
	}
}

# 先看设备上已装了什么，再让用户选运营商/运行库，避免选了“仅 IMS”后又合并成完整版、
# 但运营商和体积仍按单组件显示
Say ""
Say "[检测] 设备上已安装的组件 ..."
$webInstalled = ((AdbShell '[ -x /mnt/userdata/smsims/smswebhook ] && echo YES') -match 'YES')
$imsInstalled = ((AdbShell '[ -x /mnt/userdata/smsims/zxct-ims ] && echo YES') -match 'YES')
if ($webInstalled) { Say "  短信转发：已安装" 'Green' } else { Say "  短信转发：未安装" }
if ($imsInstalled) { Say "  IMS 程序：已安装" 'Green' } else { Say "  IMS 程序：未安装" }
# 不在这里卸载另一个组件，由卸载脚本单独处理；
# 两个组件都在设备上时按完整版运行，避免新装一个把另一个停掉
if ($Mode -eq 'ims' -and $webInstalled) {
	Say "  设备上已有短信转发，将保留并一起运行（完整版）。" 'Yellow'
	$Mode = 'full'
}
if ($Mode -eq 'web' -and $imsInstalled) {
	Say "  设备上已有 IMS，将保留并一起运行（完整版）。" 'Yellow'
	$Mode = 'full'
}
if (-not $Operators) {
	# 仅短信转发不涉及 IMS，直接沿用当前配置，不询问运营商
	if ($Auto -or $Mode -eq 'web') { $Operators = $curOps }
	else {
		Say "  运营商（哪些卡走 IMS）："
		Say "    1) 移动"
		Say "    2) 联通"
		Say "    3) 电信"
		Say "    4) 广电"
		Say "  可多选，用英文逗号或空格分隔，例如 1,3 表示移动 + 电信"
		$a = Read-Host "  请选择 [回车保持当前：$curOpsText]"
		if ([string]::IsNullOrWhiteSpace($a)) { $Operators = $curOps }
		else { $Operators = Normalize-Operators $a }
	}
}
$Operators = Normalize-Operators $Operators
if (-not $Sqlite) {
	if ($Auto) { $Sqlite = $curSqlite }
	else {
		# 先把本模式的三种体积摊开，再让用户选
		$pickStatic = $needFullStatic
		$pickBundle = $needFullBundle
		$pickSlim = $needFullSlim
		if ($Mode -eq 'ims') {
			$pickStatic = $needImsStatic
			$pickBundle = $needImsBundle
			$pickSlim = $needImsSlim
		}
		elseif ($Mode -eq 'web') {
			$pickStatic = $needWeb
			$pickBundle = $needWebBundle
			$pickSlim = $needWebSlim
		}
		Say "  SQLite 运行库（未压缩上限，jffs2 实际更小）："
		Say "    1) 内置版：约 $pickStatic KB（SQLite 编进程序，不依赖设备库）"
		Say "    2) 随包版：约 $pickBundle KB（精简程序 + 安装包自带 libsqlite.so）"
		Say "    3) 精简版：约 $pickSlim KB（精简程序 + 设备自带 libsqlite.so）"
		$a = Read-Host "  请选择 [回车保持当前：$curSqliteText]"
		if ($a -eq '1') { $Sqlite = 'static' }
		elseif ($a -eq '2') { $Sqlite = 'bundle' }
		elseif ($a -eq '3') { $Sqlite = 'system' }
		else { $Sqlite = $curSqlite }
	}
}

# 随包版 / 精简版都用精简版二进制，安装包里必须有；随包版还要自带 libsqlite.so
if ($Sqlite -ne 'static') {
	if ($Mode -ne 'ims' -and -not (Test-Path $webSlimPath)) {
		Fail "[错误] 安装包缺少精简版短信转发程序 smswebhook-slim，请改用内置版或重新构建。"
	}
	if ($Mode -ne 'web' -and -not (Test-Path $slimPath)) {
		Fail "[错误] 安装包缺少精简版程序 zxct-ims-slim，请改用内置版或重新构建。"
	}
}
if ($Sqlite -eq 'bundle' -and -not (Test-Path $libPath)) {
	Fail "[错误] 安装包缺少随包 SQLite 运行库 libsqlite.so，请改用内置版或重新构建。"
}
# 动态链接 SQLite 时需要设备提供基础运行库
if ($Sqlite -ne 'static') {
	Say "  检查设备依赖库 ..."
	if ($Sqlite -eq 'bundle') {
		# 自带 libsqlite.so，不再依赖设备 /lib/libsqlite.so
		$needLibs = @('/lib/libpthread.so.0', '/lib/libgcc_s.so.1', '/lib/libdl.so.0', '/lib/libc.so.0')
	}
	else {
		$needLibs = @('/lib/libsqlite.so', '/lib/libpthread.so.0', '/lib/libgcc_s.so.1', '/lib/libdl.so.0', '/lib/libc.so.0')
	}
	$missing = @()
	foreach ($lib in $needLibs) {
		if (-not ((AdbShell "[ -e $lib ] && echo YES") -match 'YES')) { $missing += $lib }
	}
	if ($missing.Count -gt 0) {
		if ($PSBoundParameters.ContainsKey('Sqlite')) {
			Fail "[错误] 设备缺少：$($missing -join ', ')，无法使用该运行库版本，请改用 -Sqlite static。"
		}
		Say "  [警告] 设备缺少：$($missing -join ', ')，该运行库版本无法运行" 'Yellow'
		if (-not (Ask "是否改用内置版继续安装？[Y/n]")) { Say "已取消，未做任何修改。"; exit 0 }
		$Sqlite = 'static'
	}
	elseif ($Sqlite -eq 'bundle') { Say "  依赖库齐全（libpthread/libgcc_s/libdl/libc）" 'Green' }
	else { Say "  依赖库齐全（libsqlite/libpthread/libgcc_s/libdl/libc）" 'Green' }
}
$opsValue = Normalize-Operators $Operators
$opsText = Operators-Text $opsValue
$sqliteText = '内置版'
if ($Sqlite -eq 'bundle') { $sqliteText = '随包版' }
elseif ($Sqlite -eq 'system') { $sqliteText = '精简版' }
$modeText = '完整版（转发 + IMS 收发）'
if ($Mode -eq 'ims') { $modeText = '仅 IMS（设备收发短信）' }
elseif ($Mode -eq 'web') { $modeText = '仅短信转发（不启动 IMS）' }
Say "  安装模式：$modeText"
if ($Mode -ne 'web') { Say "  运营商  ：$opsText" }
Say "  运行库  ：$sqliteText"
Say ""

# ---- 短信数据库路径：优先探测，探测不到再询问（留空用默认）----
$smsDb = ''
# 先查常见位置，再查常见挂载点；都没有就询问（全盘搜索太慢，已去掉）
$dbRaw = AdbShell 'if [ -f /mnt/userdata/etc_rw/sms.db ]; then echo /mnt/userdata/etc_rw/sms.db; else find /mnt /data /var /etc /etc_rw /opt /usr/local -name sms.db 2>/dev/null | head -n 1; fi' 20
if ($dbRaw -eq '__TIMEOUT__') { $dbRaw = '' }
$dbHit = @($dbRaw -split "`n" | Where-Object { $_ -match '/sms\.db$' } | Select-Object -First 1)
if ($dbHit.Count -gt 0) {
	$smsDb = $dbHit[0].Trim()
	Say "  短信数据库：$smsDb" 'Green'
}
else {
	Say "  短信数据库：未检测到" 'Yellow'
	if (-not $Auto) {
		# 格式或路径不对时重新输入，避免静默用默认值或写进空库
		$first = $true
		while (-not $smsDb) {
			if ($first) { $a = Read-Host "  请输入 sms.db 路径 [留空使用默认 /mnt/userdata/etc_rw/sms.db]" }
			else { $a = Read-Host "  请重新输入 sms.db 路径 [留空使用默认 /mnt/userdata/etc_rw/sms.db]" }
			$first = $false
			if ([string]::IsNullOrWhiteSpace($a)) { $smsDb = '/mnt/userdata/etc_rw/sms.db'; break }
			$p = $a.Trim()
			if (-not $p.StartsWith('/')) {
				Say "  [警告] 路径需以 / 开头" 'Yellow'
				continue
			}
			$chk = AdbShell ("[ -f '$p' ] && echo YES") 10
			if ($chk -match 'YES') { $smsDb = $p }
			else { Say "  [警告] 文件不存在：$p" 'Yellow' }
		}
	}
	if (-not $smsDb) { $smsDb = '/mnt/userdata/etc_rw/sms.db' }
	Say "  短信数据库：$smsDb"
}

if ((AdbShell '[ -x /mnt/userdata/smsims/zxct-ims ] || [ -x /mnt/userdata/smsims/smswebhook ] && echo YES') -match 'YES') {
	Say "[提示] 设备上已安装过 smsims，将覆盖升级（$modeText / $opsText）：" 'Yellow'
	$old = AdbShell 'ps | grep -v grep | grep smsims || echo NOT_RUNNING' 15
	$old -split "`n" | ForEach-Object { if ($_ -ne '') { Say "  $_" } }
	if (-not (Ask "是否覆盖安装？[Y/n]")) { Say "已取消，未做任何修改。"; exit 0 }
	Say ""
}

# ---- 空间预估：按最终安装内容与设备上现有文件，算出各场景需求与净增 ----
$dfNow = AdbShell 'df -k /mnt/userdata 2>/dev/null' 10
$dfNowLine = @($dfNow -split "`n" | Where-Object { $_ -match 'userdata|mtdblock' } | Select-Object -Last 1)
$dfNowCols = @(($dfNowLine -join '') -split '\s+' | Where-Object { $_ -ne '' })
$totalKb = 0; $availKb = 0
if ($dfNowCols.Count -ge 4) { $totalKb = [int]$dfNowCols[1]; $availKb = [int]$dfNowCols[3] }
$usedKb = $totalKb - $availKb

function DevKb($name) {
	$v = AdbShell ("[ -f /mnt/userdata/smsims/$name ] && { stat -c %s /mnt/userdata/smsims/$name 2>/dev/null || wc -c < /mnt/userdata/smsims/$name; } || echo 0") 10
	$v = ($v -split "`n" | Where-Object { $_ -match '^\d+$' } | Select-Object -First 1)
	if (-not $v) { return 0 }
	return [int][math]::Ceiling([int]$v / 1024)
}

$curWeb = DevKb 'smswebhook'
$curIms = DevKb 'zxct-ims'
$curLib = DevKb 'lib/libsqlite.so'
$curScriptKb = 0
foreach ($n in @('supervisor.sh', 'start.sh', 'stop.sh', 'global.sh', 'smsims.conf', 'previous_path_sh')) {
	$curScriptKb += DevKb $n
}

$needKb = $needFullStatic
if ($Mode -eq 'web') {
	if ($Sqlite -eq 'system') { $needKb = $needWebSlim }
	elseif ($Sqlite -eq 'bundle') { $needKb = $needWebBundle }
	else { $needKb = $needWeb }
}
elseif ($Mode -eq 'ims') {
	if ($Sqlite -eq 'system') { $needKb = $needImsSlim }
	elseif ($Sqlite -eq 'bundle') { $needKb = $needImsBundle }
	else { $needKb = $needImsStatic }
}
else {
	if ($Sqlite -eq 'system') { $needKb = $needFullSlim }
	elseif ($Sqlite -eq 'bundle') { $needKb = $needFullBundle }
	else { $needKb = $needFullStatic }
}

# 会被本次替换/删除的旧文件可用空间
$replaceBins = 0
$replaceAny = $false
if ($Mode -ne 'ims' -and $curWeb -gt 0) { $replaceBins += $curWeb; $replaceAny = $true }
if ($Mode -ne 'web' -and $curIms -gt 0) { $replaceBins += $curIms; $replaceAny = $true }
$replaceKb = $replaceBins
if ($replaceAny) { $replaceKb += $curScriptKb }
# 旧随包库在本次安装中一定会被替换或删除，可释放其空间
$replaceKb += $curLib
$addKb = $needKb - $replaceKb
if ($addKb -lt 0) { $addKb = 0 }

Say "[空间] 预估安装占用（未压缩上限，jffs2 实际通常更小）"
Say "  分区：总 $totalKb KB，已用 $usedKb KB，可用 $availKb KB"
Say "  设备现有：短信转发 $curWeb KB，IMS $curIms KB，随包库 $curLib KB，脚本/配置 $curScriptKb KB"
Say "  本次（$modeText / $sqliteText）：需要 $needKb KB，替换旧文件可释放 $replaceKb KB，净增 $addKb KB"
if ($addKb -gt $availKb) {
	Say "  [警告] 预计空间不足，还差 $($addKb - $availKb) KB" 'Yellow'
	$bundleNeed = $needWebBundle
	$slimNeed = $needWebSlim
	if ($Mode -eq 'ims') { $bundleNeed = $needImsBundle; $slimNeed = $needImsSlim }
	elseif ($Mode -eq 'full') { $bundleNeed = $needFullBundle; $slimNeed = $needFullSlim }
	if ($Sqlite -eq 'static' -and ($bundleNeed - $replaceKb) -le $availKb) {
		Say "  可改用随包版：约 $bundleNeed KB，能够装下。" 'Yellow'
	}
	if ($Sqlite -ne 'system' -and ($slimNeed - $replaceKb) -le $availKb) {
		Say "  可改用精简版：约 $slimNeed KB，能够装下。" 'Yellow'
	}
	if (-not $Auto) {
		if (-not (Ask "仍要继续安装？[y/N]")) { Say "已取消，未做任何修改。"; exit 0 }
	}
}
else { Say "  [PASS] 空间预计够用" 'Green' }
Say ""

Say "[1/5] 推送安装包 ..."
# userdata 分区很小（部分机型只有 1.3 MB），只推送本次真正用到的 IMS 二进制，
# 否则内置版 + 精简版一起占满分区，后面复制到安装目录时就写不进去了。
$pushFiles = @()
$slimRuntime = ($Sqlite -ne 'static')
foreach ($p in $pkgFiles) {
	$leaf = Split-Path $p -Leaf
	if ($leaf -eq 'smswebhook' -and ($Mode -eq 'ims' -or $slimRuntime)) { continue }
	if ($leaf -eq 'smswebhook-slim' -and ($Mode -eq 'ims' -or -not $slimRuntime)) { continue }
	if ($leaf -eq 'zxct-ims' -and ($Mode -eq 'web' -or $slimRuntime)) { continue }
	if ($leaf -eq 'zxct-ims-slim' -and ($Mode -eq 'web' -or -not $slimRuntime)) { continue }
	if ($leaf -eq 'libsqlite.so' -and $Sqlite -ne 'bundle') { continue }
	$pushFiles += $p
}
AdbShell 'rm -rf /mnt/userdata/smsims_pkg; mkdir -p /mnt/userdata/smsims_pkg' 20 | Out-Null
foreach ($p in $pushFiles) {
	$dst = "/mnt/userdata/smsims_pkg/" + (Split-Path $p -Leaf)
	& $adb -s $script:serial push $p $dst 2>&1 | Out-Null
	if ($LASTEXITCODE -ne 0) { Fail "[错误] 推送失败：$p`n请检查设备 /mnt/userdata 剩余空间。" }
}
Say "  已推送 $($pushFiles.Count) 个文件"

# 完整性校验：优先用设备 md5sum 与本地 MD5 比对；设备没有 md5sum 时退回字节数比对
Say "  校验文件完整性 ..."
$leaves = @($pushFiles | ForEach-Object { Split-Path $_ -Leaf })
$devHashes = @{}
$md5Out = AdbShell ("cd /mnt/userdata/smsims_pkg && md5sum " + ($leaves -join ' ')) 60
if ($md5Out -ne '__TIMEOUT__') {
	foreach ($line in ($md5Out -split "`n")) {
		if ($line -match '^([0-9a-fA-F]{32})\s+\*?(\S+)\s*$') { $devHashes[$Matches[2]] = $Matches[1].ToLower() }
	}
}
if ($devHashes.Count -eq $leaves.Count) {
	$bad = @()
	foreach ($p in $pushFiles) {
		$leaf = Split-Path $p -Leaf
		$localMd5 = (Get-FileHash -Path $p -Algorithm MD5).Hash.ToLower()
		if ($devHashes[$leaf] -ne $localMd5) { $bad += $leaf }
	}
	if ($bad.Count -gt 0) {
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] MD5 校验失败：$($bad -join ', ')`n文件在传输中损坏，已清理安装包，未修改设备。`n请检查 USB 连接后重新运行安装脚本。"
	}
	Say "  [PASS] MD5 一致（$($leaves.Count) 个文件）" 'Green'
}
else {
	Say "  [警告] 设备没有可用的 md5sum，改用字节数校验" 'Yellow'
	$sizeOut = AdbShell ("cd /mnt/userdata/smsims_pkg && wc -c " + ($leaves -join ' ')) 60
	$devSizes = @{}
	foreach ($line in ($sizeOut -split "`n")) {
		if ($line -match '^\s*(\d+)\s+(\S+)\s*$') { $devSizes[$Matches[2]] = [int64]$Matches[1] }
	}
	$bad = @()
	foreach ($p in $pushFiles) {
		$leaf = Split-Path $p -Leaf
		if (-not $devSizes.ContainsKey($leaf) -or $devSizes[$leaf] -ne (Get-Item $p).Length) { $bad += $leaf }
	}
	if ($bad.Count -gt 0) {
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] 字节数校验失败：$($bad -join ', ')`n文件在传输中损坏，已清理安装包，未修改设备。`n请检查 USB 连接后重新运行安装脚本。"
	}
	Say "  [PASS] 字节数一致（$($leaves.Count) 个文件）" 'Green'
}

Say "  试运行程序 ..."
$probeEnv = ''
if ($Sqlite -eq 'bundle') {
	# 随包库在安装包目录，试运行时先指向这里
	$probeEnv = 'chmod 755 /mnt/userdata/smsims_pkg/libsqlite.so; LD_LIBRARY_PATH=/mnt/userdata/smsims_pkg '
}
if ($Mode -ne 'ims') {
	$webBin = 'smswebhook'
	if ($Sqlite -ne 'static') { $webBin = 'smswebhook-slim' }
	$webProbe = AdbShell ("chmod 755 /mnt/userdata/smsims_pkg/$webBin; ${probeEnv}/mnt/userdata/smsims_pkg/$webBin -v 2>&1; echo EXIT:`$?") 20
	if ($webProbe -eq '__TIMEOUT__') {
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] $webBin 试运行超时，设备可能异常或分区空间不足。"
	}
	if ($webProbe -match 'smswebhook\s+\d') { Say "  $webBin 正常：$(($webProbe -split "`n")[0])" 'Green' }
	elseif ($Sqlite -ne 'static') {
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] $sqliteText短信转发无法在设备上运行：$webProbe`n请改用内置版（-Sqlite static）重新安装。"
	}
	else {
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] 设备无法运行 $webBin：$webProbe"
	}
}
else { Say "  [跳过] 仅 IMS 模式：不检查短信转发程序" }
if ($Mode -ne 'web') {
	$probeBin = 'zxct-ims'
	if ($Sqlite -ne 'static') { $probeBin = 'zxct-ims-slim' }
	$probeCmd = 'chmod 755 /mnt/userdata/smsims_pkg/{0}; {1}/mnt/userdata/smsims_pkg/{0} </dev/null >/dev/null 2>&1; echo EXIT:$?'
	$imsProbe = AdbShell ($probeCmd -f $probeBin, $probeEnv) 20
	if ($imsProbe -eq '__TIMEOUT__') {
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] $probeBin 试运行超时（等待设备响应 AT 未启动时不应当发生）。"
	}
	if ($imsProbe -match 'EXIT:1') { Say "  $probeBin 可执行（空口令按预期退出）" 'Green' }
	elseif ($Sqlite -ne 'static') {
		# 动态链接版无法启动通常意味着缺库或缺符号，必须在改动设备前中止
		AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 10 | Out-Null
		Fail "[错误] $sqliteText无法在设备上运行：$imsProbe`n请改用内置版（-Sqlite static）重新安装。"
	}
	else { Say "  [警告] $probeBin 试运行返回：$imsProbe" 'Yellow' }
}
else { Say "  [跳过] 仅短信转发模式：不检查 IMS 程序" }

Say "[2/5] 备份现有文件并安装（不写 NV，不影响开机）..."
# 备份放在 PC 的 backup\ 下：设备 userdata 分区很小，备份不占设备空间
$script:bkDir = Join-Path (Join-Path $root 'backup') ("smsims-$($script:serial)-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $script:bkDir | Out-Null
$script:bkPresent = @{}
$script:bkHasLib = $false; $script:bkHadConf = $false; $script:bkHadDir = $false; $script:bkWasRunning = $false
$bkProbe = AdbShell 'for f in smswebhook zxct-ims smsims.conf supervisor.sh start.sh stop.sh global.sh previous_path_sh; do [ -e /mnt/userdata/smsims/$f ] && echo F:$f; done; [ -d /mnt/userdata/smsims ] && echo F:_DIR_; [ -d /mnt/userdata/smsims/lib ] && echo F:_LIB_; [ -f /mnt/userdata/etc_rw/smswebhook.conf ] && echo F:_CONF_; ps | grep -v grep | grep -q /mnt/userdata/smsims/smswebhook && echo F:_RUNNING_; true' 30
$bkSeen = @{}
foreach ($ln in ($bkProbe -split "`n")) {
	$t = $ln.Trim()
	if (-not $t.StartsWith('F:')) { continue }
	$n = $t.Substring(2)
	if ($n -eq '_DIR_') { $script:bkHadDir = $true }
	elseif ($n -eq '_LIB_') { $script:bkHasLib = $true }
	elseif ($n -eq '_CONF_') { $script:bkHadConf = $true }
	elseif ($n -eq '_RUNNING_') { $script:bkWasRunning = $true }
	else { $bkSeen[$n] = $true }
}
foreach ($f in @('smswebhook','zxct-ims','smsims.conf','supervisor.sh','start.sh','stop.sh','global.sh','previous_path_sh')) {
	if ($bkSeen.ContainsKey($f)) {
		$script:bkPresent[$f] = $true
		& $adb -s $script:serial pull "/mnt/userdata/smsims/$f" (Join-Path $script:bkDir $f) 2>&1 | Out-Null
		if ($LASTEXITCODE -ne 0) { Fail "[错误] 备份 $f 失败，已中止（设备文件未改动）。" }
	}
}
if ($script:bkHasLib) {
	& $adb -s $script:serial pull /mnt/userdata/smsims/lib (Join-Path $script:bkDir 'lib') 2>&1 | Out-Null
	if ($LASTEXITCODE -ne 0) { Fail "[错误] 备份 lib/ 失败，已中止（设备文件未改动）。" }
}
if ($script:bkHadConf) {
	& $adb -s $script:serial pull /mnt/userdata/etc_rw/smswebhook.conf (Join-Path $script:bkDir 'smswebhook.conf') 2>&1 | Out-Null
	if ($LASTEXITCODE -ne 0) { Fail "[错误] 备份 smswebhook.conf 失败，已中止（设备文件未改动）。" }
}
Say "  已备份 $($script:bkPresent.Count) 个程序文件到 $script:bkDir" 'Green'
$envDb = ''
if ($smsDb) { $envDb = "SMS_DB='$smsDb' " }
$out = AdbShell "cd /mnt/userdata/smsims_pkg && chmod 755 * && ${envDb}SMSIMS_MODE=$Mode SMSIMS_OPERATORS=$opsValue SMSIMS_SQLITE=$Sqlite sh install.sh --no-autostart" 180
if ($out -eq '__TIMEOUT__') { Fail "[错误] 安装脚本执行超时（180 秒），设备可能卡住，请检查后重试。" }
$out -split "`n" | ForEach-Object { if ($_ -ne '') { Say "  $_" } }
Say ""
# install.sh 中途失败（最常见是 No space left on device）时必须停下并回滚，不能把设备留在半装状态
if ($out -notmatch '安装完成') {
	Restore-Backup
	$freeKb = ((AdbShell 'df -k /mnt/userdata 2>/dev/null' 10) -split "`n" | Where-Object { $_ -match 'userdata|mtdblock' } | Select-Object -Last 1)
	Fail "[错误] 安装没有完成，设备输出见上方。已回滚到安装前的文件并清理上传包。`n常见原因：/mnt/userdata 空间不足（$freeKb）。`n可改用精简版、卸载旧组件或清理设备文件后重试。"
}

Say "[3/5] 试运行测试（NV 未修改，失败会自动回滚）..."
Say "  设备当前状态（进程 / IMS 状态 / 最近日志）："
$test = AdbShell 'sleep 3; ps | grep -v grep | grep -e smswebhook -e zxct-ims; echo ---; cat /tmp/zxct-ims.status 2>/dev/null; echo ---; tail -n 3 /tmp/smsims.log 2>/dev/null' 30
$test -split "`n" | ForEach-Object { if ($_ -ne '') { Say "  $_" } }
# 没有默认路由时 supervisor 本来就不会启动 IMS，这一项跳过检查（联网后会自动拉起）
$hasRoute = ((AdbShell 'ip route 2>/dev/null | grep -q "^default" && echo YES || echo NO' 10) -match 'YES')
$imsSkip = ($Mode -ne 'web' -and -not $hasRoute)
$imsSkipWhy = ''
if ($imsSkip) { Say "  [跳过] 设备没有默认网络，IMS 无法启动，跳过 IMS 检查" 'Yellow'; $imsSkipWhy = 'no-route' }
# 设备没有 pidof，直接解析 ps 第一列取 PID
function Get-DevPid($pattern) {
	$o = AdbShell ("ps | grep -v grep | grep -F " + $pattern + " | head -n 1 | awk '{print `$1}'") 10
	if ($o -eq '__TIMEOUT__') { return '' }
	$line = ($o -split "`n" | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1)
	if ($line) { return $line.Trim() } else { return '' }
}
$webPat = '/mnt/userdata/smsims/smswebhook'
$imsPat = '/mnt/userdata/smsims/zxct-ims'
$wantWeb = ($Mode -ne 'ims')
$wantIms = ($Mode -ne 'web' -and -not $imsSkip)
# 当前 SIM 的运营商不在启用列表（退出码 3）或没有卡（2）时，zxct-ims 本来就不会常驻，
# 这不是安装失败：跳过 IMS 存活检查，避免整包被误判回滚
if ($wantIms) {
	$simEnv = ''
	if ($Sqlite -eq 'bundle') { $simEnv = 'LD_LIBRARY_PATH=/mnt/userdata/smsims/lib ' }
	$simChk = AdbShell ('nv get admin_Password 2>/dev/null | ' + $simEnv + '/mnt/userdata/smsims/zxct-ims --check-sim 2>&1; echo CODE=$?') 15
	if ($simChk -match 'CODE=3') {
		Say "  [跳过] 当前 SIM 运营商不在启用列表（operators=$opsValue），跳过 IMS 存活检查" 'Yellow'
		$wantIms = $false; $imsSkip = $true; $imsSkipWhy = 'operator'
	}
	elseif ($simChk -match 'CODE=2') {
		Say "  [跳过] 未检测到 SIM 卡，跳过 IMS 存活检查" 'Yellow'
		$wantIms = $false; $imsSkip = $true; $imsSkipWhy = 'no-sim'
	}
}
# 先等进程出现，最多 40 秒（supervisor 需先拉起短信转发、确认基线后才启动 IMS，
# 首次安装且尚未配置推送目标时这一步也要等满一轮循环，窗口太短会误判回滚）
Say "  等待进程启动（最多 40 秒）..."
$w1 = ''; $i1 = ''
for ($i = 0; $i -lt 40; $i++) {
	$w1 = ''; $i1 = ''
	if ($wantWeb) { $w1 = Get-DevPid $webPat }
	if ($wantIms) { $i1 = Get-DevPid $imsPat }
	if ((-not $wantWeb -or $w1) -and (-not $wantIms -or $i1)) { break }
	Start-Sleep -Seconds 1
}
$w1Text = if ($w1) { $w1 } else { '无' }
$i1Text = if ($i1) { $i1 } else { '无' }
Say "  第 1 次采样：smswebhook $w1Text，zxct-ims $i1Text"
Start-Sleep -Seconds 5
$w2 = ''; $i2 = ''
if ($wantWeb) { $w2 = Get-DevPid $webPat }
if ($wantIms) { $i2 = Get-DevPid $imsPat }
$w2Text = if ($w2) { $w2 } else { '无' }
$i2Text = if ($i2) { $i2 } else { '无' }
Say "  第 2 次采样（间隔 5 秒）：smswebhook $w2Text，zxct-ims $i2Text"
$webOk = $true; $imsOk = $true
if ($wantWeb) { $webOk = ($w1 -and $w2 -and ($w1 -eq $w2)) }
if ($wantIms) { $imsOk = ($i1 -and $i2 -and ($i1 -eq $i2)) }
if (-not ($webOk -and $imsOk)) {
	Restore-Backup
	Fail "[错误] 试运行测试未通过：程序启动后没有稳定运行（可能刚启动就退出）。`n已回滚到安装前的版本并清理上传包，NV 未修改，设备可以正常开机。`n备份目录：$script:bkDir"
}
if ($imsSkipWhy -eq 'operator') {
	Say "  [PASS] 程序稳定运行（两次采样间隔 5 秒），IMS 因当前 SIM 运营商未启用而跳过校验" 'Green'
	Say "  提示：启用列表为 $opsValue；插对应运营商的卡（或重装时改选）重启后才会注册 IMS。" 'Yellow'
}
elseif ($imsSkipWhy -eq 'no-sim') { Say "  [PASS] 程序稳定运行（两次采样间隔 5 秒），IMS 因未插卡跳过校验" 'Green' }
elseif ($imsSkipWhy -eq 'no-route') { Say "  [PASS] 程序稳定运行（两次采样间隔 5 秒），IMS 因无网络跳过" 'Green' }
else { Say "  [PASS] 程序稳定运行（两次采样间隔 5 秒），未修改 NV" 'Green' }
Say ""

# 试运行测试通过后直接写 NV 自启；个别设备 nv save 后会立即重启
$autostartEnabled = $false
Say "  写入开机自启（nv set path_sh + nv save）..."
$ar = AdbShell 'cd /mnt/userdata/smsims_pkg && sh install.sh --autostart-only' 90
if ($ar -eq '__TIMEOUT__') { $ar = '' }
$ar -split "`n" | ForEach-Object { if ($_ -ne '') { Say "  $_" } }
$psh = (AdbShell 'nv get path_sh 2>/dev/null' 10).Trim()
if ($psh -match 'smsims') {
	$autostartEnabled = $true
	Say "  [PASS] NV path_sh = $psh（重启后由固件网络脚本拉起）" 'Green'
}
else {
	Say "  [警告] 开机自启未写入（当前：$psh）" 'Yellow'
	Say "  本次仍可正常使用，但重启后需手动执行 /mnt/userdata/smsims/start.sh" 'Yellow'
}
AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 20 | Out-Null
Say "  安装前的文件备份在：$script:bkDir" 'Green'
Say ""

Say "[4/5] 当前运行状态 ..."
$cur = AdbShell 'sleep 3; ps | grep -v grep | grep -e smswebhook -e zxct-ims; echo ---; cat /tmp/zxct-ims.status 2>/dev/null; echo ---; tail -n 5 /tmp/smsims.log 2>/dev/null' 30
$cur -split "`n" | ForEach-Object { if ($_ -ne '') { Say "  $_" } }

$doReboot = $false
if (-not $autostartEnabled) {
	Say ""
	Say "未启用开机自启，跳过重启验证（服务当前已在运行）。"
}
elseif ($NoReboot) { Say ""; Say "已按参数跳过重启。" }
elseif (Ask "现在重启设备验证开机自启？[Y/n]") { $doReboot = $true }
else { Say "已跳过重启。" }

if ($doReboot) {
	Say "[5/5] 重启并验证 ..."
	& $adb -s $script:serial shell 'sync; reboot' 2>$null | Out-Null
	Start-Sleep -Seconds 6
	if (-not (Wait-Offline 60)) {
		Say "  设备未断开，尝试 adb reboot ..." 'Yellow'
		& $adb -s $script:serial reboot 2>$null | Out-Null
		Start-Sleep -Seconds 6
		[void](Wait-Offline 60)
	}
	if (-not (Wait-Online 180)) { Fail "[错误] 180 秒内设备未重新连接，请拔插 USB 后重试" }
	Say "  设备已重连：$($script:serial)"
	Say "  等待服务启动（IMS 注册通常需要 60~100 秒，最多等 3 分钟）..."
}
else {
	Say "[5/5] 等待服务就绪并验证（不重启，最多等 3 分钟）..."
}
$imsStatus = ''
$skipImsWait = $false
if ($Mode -ne 'web') {
	$simProc = AdbShell 'ps | grep -v grep | grep /mnt/userdata/smsims/zxct-ims' 10
	if ($simProc) { Say "  IMS 已在运行，跳过 SIM 预检" }
	else {
		# 先看默认路由：没有网络时不管有没有卡都注册不了，直接跳过，省去 SIM 检查
		$hasRoute = $false
		for ($r = 0; $r -lt 5; $r++) {
			if ((AdbShell 'ip route 2>/dev/null | grep -q "^default" && echo YES || echo NO' 10) -match 'YES') { $hasRoute = $true; break }
			if ($r -lt 4) { Start-Sleep -Seconds 3 }
		}
		if (-not $hasRoute) {
			Say "  [跳过] 设备没有默认网络，IMS 无法注册，跳过等待" 'Yellow'
			$skipImsWait = $true
		}
		else {
			Say "  检查 SIM 卡 ..."
			# 随包版把 libsqlite.so 装在 smsims/lib，这里直接调用也要带上库路径
			$simEnv = ''
			if ($Sqlite -eq 'bundle') { $simEnv = 'LD_LIBRARY_PATH=/mnt/userdata/smsims/lib ' }
			$simCmd = 'nv get admin_Password 2>/dev/null | ' + $simEnv + '/mnt/userdata/smsims/zxct-ims --check-sim 2>&1; echo CODE=$?'
			$sim = AdbShell $simCmd 15
			if ($sim -match 'no SIM card' -or $sim -match 'CODE=2') {
				Say "  [跳过] 未检测到 SIM 卡，跳过 IMS 注册等待" 'Yellow'
				$skipImsWait = $true
			}
			elseif ($sim -match 'CODE=3') {
				Say "  [跳过] 当前 SIM 运营商不在启用列表，跳过 IMS 注册等待" 'Yellow'
				$skipImsWait = $true
			}
			elseif ($sim -match 'CODE=0') { Say "  SIM 卡正常" 'Green' }
			else { Say "  [警告] SIM 预检未通过，继续等待注册" 'Yellow' }
		}
	}
}
if ($Mode -ne 'web' -and -not $skipImsWait) {
	# 每 3 秒查一次，最多 180 秒；每 15 秒打印一次进度，避免看起来像卡住
	$waitStart = Get-Date
	$lastNote = -15
	for ($i = 0; $i -lt 60; $i++) {
		Start-Sleep -Seconds 3
		$imsStatus = (AdbShell 'cat /tmp/zxct-ims.status 2>/dev/null' 10).Trim()
		$elapsed = [int]((Get-Date) - $waitStart).TotalSeconds
		if ($imsStatus -eq 'registered') {
			Say "  已注册（等待 ${elapsed} 秒）" 'Green'
			break
		}
		if ($elapsed - $lastNote -ge 15) {
			$lastNote = $elapsed
			$stateText = if ($imsStatus) { $imsStatus } else { '未启动' }
			Say "  [等待] ${elapsed}s，IMS 状态：$stateText"
		}
	}
}
elseif (-not $skipImsWait) { Say "  [跳过] 仅短信转发模式：不等待 IMS 注册" }
Start-Sleep -Seconds 2
$script:serial = Get-DevSerial

Say ""
Say "==> 运行验证"
$needWeb = ($Mode -ne 'ims')
$needIms = ($Mode -ne 'web')
$okProc = $false; $okPort = (-not $needWeb); $okApi = (-not $needWeb)

$proc = AdbShell 'ps | grep -v grep | grep -e /mnt/userdata/smsims/smswebhook -e /mnt/userdata/smsims/zxct-ims' 15
if ($proc) {
	Say "  [PASS] 进程运行" 'Green'
	$proc -split "`n" | ForEach-Object { Say "         $_" }
	$okProc = $true
	if ($needIms -and -not $skipImsWait -and -not ($proc -match 'zxct-ims')) { $okProc = $false }
	if ($needWeb -and -not ($proc -match 'smswebhook')) { $okProc = $false }
	if (-not $okProc) { Say "  [警告] 进程未按预期运行" 'Yellow' }
}
elseif ($skipImsWait) { Say "  [跳过] 未插卡，IMS 未运行（插卡后会自动启动）" 'Yellow'; $okProc = $true }
else { Say "  [FAIL] 未发现 smsims 进程" 'Red' }

if ($needWeb) {
	$port = AdbShell 'netstat -tln 2>/dev/null | grep 32095' 10
	if ($port) { Say "  [PASS] 端口监听：$port" 'Green'; $okPort = $true }
	else { Say "  [FAIL] 32095 未监听" 'Red' }

	& $adb -s $script:serial forward tcp:19095 tcp:32095 2>$null | Out-Null
	try {
		$r = Invoke-RestMethod -Uri 'http://127.0.0.1:19095/api/status' -TimeoutSec 8
		if ($r.ok) {
			Say "  [PASS] 接口响应：running=$($r.running) db_ready=$($r.db_ready) last_id=$($r.last_id)" 'Green'
			$okApi = $true
		} else { Say "  [FAIL] 接口返回 ok=false" 'Red' }
	}
	catch { Say "  [FAIL] 接口无响应" 'Red' }
	& $adb -s $script:serial forward --remove tcp:19095 2>$null | Out-Null
}
else { Say "  [跳过] 仅 IMS 模式：不检查短信转发与 32095 接口" }

if ($needIms) {
	if ($skipImsWait) {
		Say "  [跳过] 未插卡、无网络或运营商未启用，IMS 暂不注册；恢复后会自动注册" 'Yellow'
	}
	else {
		Say "  IMS 状态：$imsStatus"
		$ims = AdbShell 'cat /tmp/zxct-ims.status 2>/dev/null; echo ---; tail -n 8 /tmp/zxct-ims.log 2>/dev/null' 15
		$ims -split "`n" | ForEach-Object { if ($_ -ne '') { Say "    $_" } }
		if ($imsStatus -ne 'registered') { Say "  [警告] IMS 尚未注册完成（当前：$imsStatus），可稍后再看" 'Yellow' }
	}
}
else { Say "  [跳过] 仅短信转发模式：不检查 IMS 状态" }

Say ""
$imsOk = (-not $needIms) -or ($imsStatus -eq 'registered') -or $skipImsWait
if ($okProc -and $okPort -and $okApi -and $imsOk) {
	Say "结论：安装成功，开机自启与接口均正常。" 'Green'
	if ($needIms -and $skipImsWait) { Say "说明：未插卡、无网络或运营商未启用，IMS 暂未注册；条件恢复后会自动注册，无需重装。" 'Yellow' }
	if ($needWeb) { Say "配置页：http://192.168.0.1:32095" }
}
else {
	Say "结论：安装未完全通过。" 'Red'
	Say "排查：adb shell cat /tmp/smsims.log"
	Say "      adb shell cat /tmp/zxct-ims.log"
	Say "      adb shell nv get path_sh"
	exit 1
}
