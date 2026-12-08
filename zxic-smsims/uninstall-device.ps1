param(
	[ValidateSet('auto', 'all', 'ims', 'web')][string]$Component = 'auto',
	[switch]$Auto,
	[switch]$Purge,
	[switch]$RebootCheck
)

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$adb = Join-Path $root 'adb\adb.exe'
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\smswebhook\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\..\smswebhook\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = Join-Path $root '..\..\..\smswebhook\adb\adb.exe' }
if (-not (Test-Path $adb)) { $adb = 'adb' }
$script:serial = $null

function Say($msg, $color) {
	if ($color) { Write-Host $msg -ForegroundColor $color } else { Write-Host $msg }
}
function Fail($msg) { Say $msg 'Red'; exit 1 }
function Get-DevSerial {
	$out = & $adb devices 2>$null
	foreach ($l in $out) {
		if ($l -match '^(\S+)\s+device\s*$') { return $Matches[1] }
	}
	return $null
}
function AdbShell($cmd, $timeoutSec = 30) {
	# 用独立进程执行并限时等待；Start-Job 里 adb shell 会一直挂住，不能再用。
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
function Wait-Device($timeoutSec) {
	$psi = New-Object System.Diagnostics.ProcessStartInfo
	$psi.FileName = $adb
	$psi.Arguments = '-s ' + $script:serial + ' wait-for-device'
	$psi.UseShellExecute = $false
	$psi.CreateNoWindow = $true
	$psi.RedirectStandardOutput = $true
	$psi.RedirectStandardError = $true
	$psi.RedirectStandardInput = $true
	try { $p = [System.Diagnostics.Process]::Start($psi) } catch { return $false }
	$p.StandardInput.Close()
	$outTask = $p.StandardOutput.ReadToEndAsync()
	$errTask = $p.StandardError.ReadToEndAsync()
	if (-not $p.WaitForExit($timeoutSec * 1000)) {
		try { $p.Kill() } catch { }
		return $false
	}
	$null = $outTask.Result
	$null = $errTask.Result
	return ($p.ExitCode -eq 0)
}
function AskNo($msg) {
	if ($Auto) { return $false }
	$a = Read-Host $msg
	return ($a -match '^[Yy]')
}
function AskYes($msg) {
	if ($Auto) { return $true }
	$a = Read-Host $msg
	return ($a -match '^[Yy]')
}

Say "============================================================"
Say "  smsims 卸载（可选择组件）"
Say "============================================================"
Say ""

$script:uninstaller = Join-Path $root 'uninstall.sh'
if (-not (Test-Path $script:uninstaller)) { $script:uninstaller = Join-Path $root 'payload\uninstall.sh' }
if (-not (Test-Path $script:uninstaller)) { Fail "[错误] 缺少卸载脚本：uninstall.sh（根目录或 payload\\）" }

$script:serial = Get-DevSerial
if (-not $script:serial) { & $adb devices; Fail "[错误] 未检测到 adb 设备" }
Say "使用设备：$($script:serial)"
Say "使用 adb ：$adb"
Say ""

Say "[检查] 当前安装状态 ..."
$dirInstalled = (AdbShell '[ -d /mnt/userdata/smsims ] && echo YES || echo NO' 15) -eq 'YES'
$webInstalled = (AdbShell '[ -f /mnt/userdata/smsims/smswebhook ] && echo YES || echo NO' 15) -eq 'YES'
$imsInstalled = (AdbShell '[ -f /mnt/userdata/smsims/zxct-ims ] && echo YES || echo NO' 15) -eq 'YES'
$legacyInstalled = (AdbShell '[ -d /mnt/userdata/smswebhook ] && echo YES || echo NO' 15) -eq 'YES'
$webRunning = AdbShell 'ps | grep -v grep | grep /mnt/userdata/smsims/smswebhook' 15
$imsRunning = AdbShell 'ps | grep -v grep | grep /mnt/userdata/smsims/zxct-ims' 15
$mounts = AdbShell "grep -E 'smslist|statusBar|device_info' /proc/mounts" 15
$pathsh = (AdbShell 'nv get path_sh 2>/dev/null' 10).Trim()
$confState = AdbShell '[ -f /mnt/userdata/etc_rw/smswebhook.conf ] && echo EXISTS || echo GONE' 15
$dbState = AdbShell '[ -f /mnt/userdata/etc_rw/sms.db ] && echo EXISTS || echo GONE' 15

if ($webInstalled) { Say "  短信转发：已安装$(if ($webRunning) { '，运行中' } else { '，未运行' })" 'Green' }
else { Say "  短信转发：未安装" 'DarkGray' }
if ($imsInstalled) { Say "  IMS     ：已安装$(if ($imsRunning) { '，运行中' } else { '，未运行' })" 'Green' }
else { Say "  IMS     ：未安装" 'DarkGray' }
if ($legacyInstalled) { Say "  旧版目录：存在（/mnt/userdata/smswebhook）" 'Yellow' }
if ($mounts) { Say "  页面补丁：已挂载" 'Yellow' } else { Say "  页面补丁：未挂载" 'DarkGray' }
if ($pathsh) {
	if ($pathsh -match '/mnt/userdata/(smsims|smswebhook)') {
		# 指向程序目录但没有可运行组件时属于残留，需要随卸载恢复
		if ($webInstalled -or $imsInstalled) { Say "  开机自启：path_sh=$pathsh" 'Green' }
		else { Say "  开机自启：path_sh=$pathsh（残留，卸载时恢复）" 'Yellow' }
	}
	else { Say "  开机自启：path_sh=$pathsh" 'DarkGray' }
}
if ($confState -eq 'EXISTS') { Say "  转发配置：存在" 'Green' } else { Say "  转发配置：不存在" 'DarkGray' }
if ($dbState -eq 'EXISTS') { Say "  短信数据库：存在（不会删除）" 'Green' } else { Say "  短信数据库：不存在" 'DarkGray' }
Say ""

$choice = $Component
if ($choice -eq 'auto') {
	if ($Auto) {
		$choice = 'all'
	}
	elseif ($webInstalled -and $imsInstalled) {
		Say "  请选择要卸载的组件："
		Say "    1. 短信转发（smswebhook）"
		Say "    2. IMS（zxct-ims）"
		Say "    3. 全部卸载"
		$sel = Read-Host "  请输入 1、2 或 3"
		switch ($sel) {
			'1' { $choice = 'web' }
			'2' { $choice = 'ims' }
			'3' { $choice = 'all' }
			default { Say "无效选择。"; exit 1 }
		}
	}
	elseif ($webInstalled) { $choice = 'web' }
	elseif ($imsInstalled) { $choice = 'ims' }
	elseif ($legacyInstalled -or $mounts -or ($pathsh -match '/mnt/userdata/(smsims|smswebhook)')) { $choice = 'all' }
	else { Say "未检测到已安装的组件，无需卸载。"; exit 0 }
}

if ($choice -ne 'all' -and -not $dirInstalled) { Fail "[错误] 程序目录不存在，请改用[全部卸载]" }
if ($choice -eq 'web' -and -not $webInstalled -and -not $legacyInstalled) { Fail "[错误] 没有安装短信转发组件" }
if ($choice -eq 'ims' -and -not $imsInstalled) { Fail "[错误] 没有安装 IMS 组件" }
# 只装了 IMS 时，“仅卸载 IMS”之后不会有任何组件保留，按全部卸载处理
if ($choice -eq 'ims' -and -not $webInstalled -and -not $legacyInstalled) {
	Say "  未安装短信转发组件，卸载 IMS 后不会保留任何组件，按[全部卸载]处理。" 'Yellow'
	$choice = 'all'
}
# 只装了短信转发时，卸载后同样不会留下组件，按全部卸载处理
if ($choice -eq 'web' -and -not $imsInstalled) {
	Say "  未安装 IMS 组件，卸载短信转发后不会保留任何组件，按[全部卸载]处理。" 'Yellow'
	$choice = 'all'
}

switch ($choice) {
	'web' { $componentText = '短信转发（smswebhook）'; $keepText = '' }
	'ims' { $componentText = 'IMS（zxct-ims）'; $keepText = '短信转发将保留并继续运行' }
	'all' { $componentText = '全部组件'; $keepText = '程序目录会被删除' }
}
if ($keepText) { Say "本次卸载：$componentText（$keepText）" }
else { Say "本次卸载：$componentText" }
if (-not (AskYes "确认卸载？[y/N]")) { Say "已取消。"; exit 0 }

$doPurge = [bool]$Purge
if ($choice -eq 'ims') { $doPurge = $false }
elseif (-not $Auto -and -not $Purge -and $confState -eq 'EXISTS') {
	$doPurge = AskNo "是否同时删除转发配置文件 smswebhook.conf？[y/N]（回车=保留）"
}

Say ""
Say "[卸载] 停止服务并清理 ..."
AdbShell 'rm -rf /mnt/userdata/smsims_pkg; mkdir -p /mnt/userdata/smsims_pkg' 20 | Out-Null
& $adb -s $script:serial push $script:uninstaller '/mnt/userdata/smsims_pkg/uninstall.sh' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { Fail "[错误] 推送卸载脚本失败" }

$arg = "--component $choice"
if ($doPurge) { $arg += ' --purge' }
$out = AdbShell "cd /mnt/userdata/smsims_pkg && chmod 755 uninstall.sh && sh uninstall.sh $arg" 150
if ($out -eq '__TIMEOUT__') { Say "  [警告] 设备执行卸载超时，将继续检查现场" 'Yellow' }
else { $out -split "`n" | ForEach-Object { if ($_ -ne '') { Say "  $_" } } }
AdbShell 'rm -rf /mnt/userdata/smsims_pkg' 20 | Out-Null

if ($choice -eq 'web') {
	# IMS 重新启动并注册，页面补丁会在注册成功后自动挂载
	for ($i = 0; $i -lt 20; $i++) {
		$mounts = AdbShell "grep -E 'smslist|statusBar|device_info' /proc/mounts" 10
		if ($mounts) { break }
		Start-Sleep -Seconds 2
	}
}
elseif ($choice -eq 'ims') {
	Start-Sleep -Seconds 4
}

Say ""
Say "[检查] 卸载结果 ..."
$ok = $true

if ($choice -eq 'all') {
	$proc = AdbShell 'ps | grep -v grep | grep -e /mnt/userdata/smsims/ -e /mnt/userdata/smswebhook/' 15
	if ($proc) { Say "  [FAIL] 仍有进程未退出" 'Red'; $proc -split "`n" | ForEach-Object { if ($_ -ne '') { Say "         $_" } }; $ok = $false }
	else { Say "  [PASS] 进程已全部停止" 'Green' }
	$mounts = AdbShell "grep -E 'smslist|statusBar|device_info' /proc/mounts" 15
	if ($mounts) { Say "  [FAIL] 页面补丁仍在挂载" 'Red'; $ok = $false }
	else { Say "  [PASS] 页面补丁已还原原厂文件" 'Green' }
	$dirState = AdbShell '[ -e /mnt/userdata/smsims ] && echo EXISTS || echo GONE' 15
	if ($dirState -eq 'GONE') { Say "  [PASS] 程序目录已删除" 'Green' }
	else { Say "  [FAIL] 程序目录仍存在：/mnt/userdata/smsims" 'Red'; $ok = $false }
	$pkgState = AdbShell '[ -e /mnt/userdata/smsims_pkg ] && echo EXISTS || echo GONE' 15
	if ($pkgState -eq 'GONE') { Say "  [PASS] 临时安装目录已清理" 'Green' }
	else { Say "  [FAIL] 临时目录仍存在" 'Red'; $ok = $false }
	$legacyState = AdbShell '[ -e /mnt/userdata/smswebhook ] && echo EXISTS || echo GONE' 15
	if ($legacyState -eq 'GONE') { Say "  [PASS] 旧版目录已清理" 'Green' }
	else { Say "  [FAIL] 旧版目录仍存在：/mnt/userdata/smswebhook" 'Red'; $ok = $false }
	$pathsh = (AdbShell 'nv get path_sh 2>/dev/null' 10).Trim()
	if ($pathsh -eq '/mnt/userdata/smsims' -or $pathsh -like '/mnt/userdata/smsims/*' -or
		$pathsh -eq '/mnt/userdata/smswebhook' -or $pathsh -like '/mnt/userdata/smswebhook/*') {
		Say "  [FAIL] 开机自启仍指向已删除目录：path_sh=$pathsh" 'Red'; $ok = $false
	}
	elseif ($pathsh) { Say "  [PASS] 开机自启已恢复：path_sh=$pathsh" 'Green' }
	else { Say "  [跳过] 设备没有 NV path_sh 机制" }
}
elseif ($choice -eq 'web') {
	$webFile = AdbShell '[ -f /mnt/userdata/smsims/smswebhook ] && echo EXISTS || echo GONE' 15
	if ($webFile -eq 'GONE') { Say "  [PASS] 短信转发程序已删除" 'Green' }
	else { Say "  [FAIL] 短信转发程序仍存在" 'Red'; $ok = $false }
	$imsFile = AdbShell '[ -f /mnt/userdata/smsims/zxct-ims ] && echo EXISTS || echo GONE' 15
	if ($imsFile -eq 'EXISTS') { Say "  [PASS] IMS 程序已保留" 'Green' }
	else { Say "  [FAIL] IMS 程序丢失" 'Red'; $ok = $false }
	$imsRunning = AdbShell 'ps | grep -v grep | grep /mnt/userdata/smsims/zxct-ims' 15
	if ($imsRunning) { Say "  [PASS] IMS 已重新启动" 'Green' }
	else { Say "  [FAIL] IMS 未运行" 'Red'; $ok = $false }
	$mounts = AdbShell "grep -E 'smslist|statusBar|device_info' /proc/mounts" 15
	if ($mounts) { Say "  [PASS] 页面补丁已重新挂载" 'Green' }
	else { Say "  [提示] IMS 仍在注册，注册成功后会自动挂载页面补丁" 'Yellow' }
	$mode = (AdbShell "grep '^mode=' /mnt/userdata/smsims/smsims.conf" 10).Trim()
	if ($mode -eq 'mode=ims') { Say "  [PASS] 工作模式已改为 ims" 'Green' }
	else { Say "  [FAIL] 工作模式不正确：$mode" 'Red'; $ok = $false }
	$legacyState = AdbShell '[ -e /mnt/userdata/smswebhook ] && echo EXISTS || echo GONE' 15
	if ($legacyState -eq 'GONE') { Say "  [PASS] 旧版目录已清理" 'Green' }
	else { Say "  [FAIL] 旧版目录仍存在：/mnt/userdata/smswebhook" 'Red'; $ok = $false }
}
elseif ($choice -eq 'ims') {
	$imsFile = AdbShell '[ -f /mnt/userdata/smsims/zxct-ims ] && echo EXISTS || echo GONE' 15
	if ($imsFile -eq 'GONE') { Say "  [PASS] IMS 程序已删除" 'Green' }
	else { Say "  [FAIL] IMS 程序仍存在" 'Red'; $ok = $false }
	$webFile = AdbShell '{ [ -f /mnt/userdata/smsims/smswebhook ] || [ -d /mnt/userdata/smswebhook ]; } && echo EXISTS || echo GONE' 15
	if ($webFile -eq 'EXISTS') { Say "  [PASS] 短信转发程序已保留" 'Green' }
	else { Say "  [FAIL] 短信转发程序丢失" 'Red'; $ok = $false }
	$webRunning = AdbShell 'ps | grep -v grep | grep smswebhook' 15
	if ($webRunning) { Say "  [PASS] 短信转发已重新启动" 'Green' }
	else { Say "  [FAIL] 短信转发未运行" 'Red'; $ok = $false }
	$mounts = AdbShell "grep -E 'smslist|statusBar|device_info' /proc/mounts" 15
	if ($mounts) { Say "  [FAIL] 页面补丁仍在挂载" 'Red'; $ok = $false }
	else { Say "  [PASS] 页面补丁已还原原厂文件" 'Green' }
	$mode = (AdbShell "grep '^mode=' /mnt/userdata/smsims/smsims.conf" 10).Trim()
	if ($mode -eq 'mode=web') { Say "  [PASS] 工作模式已改为 web" 'Green' }
	else { Say "  [FAIL] 工作模式不正确：$mode" 'Red'; $ok = $false }
}

$pathsh = (AdbShell 'nv get path_sh 2>/dev/null' 10).Trim()
if ($choice -eq 'web' -or $choice -eq 'ims') {
	if ($pathsh -eq '/mnt/userdata/smsims') { Say "  [PASS] 开机自启保持：path_sh=$pathsh" 'Green' }
	else { Say "  [提示] 开机自启为 path_sh=${pathsh}，请确认保留组件仍能随系统启动" 'Yellow' }
}

$confState = AdbShell '[ -f /mnt/userdata/etc_rw/smswebhook.conf ] && echo EXISTS || echo GONE' 15
if ($choice -eq 'ims') {
	if ($confState -eq 'EXISTS') { Say "  [PASS] 转发配置未改动" 'Green' }
}
elseif ($doPurge) {
	if ($confState -eq 'GONE') { Say "  [PASS] 转发配置已删除" 'Green' }
	else { Say "  [FAIL] 转发配置未删除" 'Red'; $ok = $false }
}
elseif ($confState -eq 'EXISTS') { Say "  [PASS] 转发配置已保留" 'Green' }

$dbState = AdbShell '[ -f /mnt/userdata/etc_rw/sms.db ] && echo EXISTS || echo GONE' 15
if ($dbState -eq 'EXISTS') { Say "  [PASS] 短信数据库保持原样（未删除）" 'Green' }
else { Say "  [提示] 未找到 /mnt/userdata/etc_rw/sms.db" 'Yellow' }

# ---- 重启后开机验证（确认没有残留自启 / 保留组件能自启）----
$doReboot = $false
if ($RebootCheck) { $doReboot = $true }
elseif (-not $Auto) { $doReboot = AskNo '是否重启设备做最终开机验证？（约 1-2 分钟）[y/N] ' }
if ($doReboot) {
	Say ""
	Say "[验证] 重启设备 ..."
	AdbShell 'sync; reboot' 10 | Out-Null
	Say "  已发送重启命令，等待设备重新连接（如果拔了 USB 请插回） ..."
	$waitStart = Get-Date
	$lastNote = -20
	$connected = $false
	for ($i = 0; $i -lt 18; $i++) {
		Start-Sleep -Seconds 10
		$out = & $adb devices 2>$null
		# 设备重启后 adb 序列号可能变化，这里接受任意已就绪设备并更新序列号
		foreach ($l in $out) {
			if ($l -match '^(\S+)\s+device\s*$') {
				if ($Matches[1] -ne $script:serial) { Say "  设备序列号已变为 $($Matches[1])" 'Yellow' }
				$script:serial = $Matches[1]
				$connected = $true
				break
			}
		}
		if ($connected) { break }
		$elapsed = [int]((Get-Date) - $waitStart).TotalSeconds
		if ($elapsed - $lastNote -ge 20) { $lastNote = $elapsed; Say "  [等待] 设备重新连接 ... ${elapsed}s" 'Yellow' }
	}
	if (-not $connected) {
		Say "  [警告] 180 秒内未重新连接，跳过开机验证" 'Yellow'
	}
	else {
		$ready = $false
		for ($i = 0; $i -lt 30; $i++) {
			if ((AdbShell 'echo ready' 8) -eq 'ready') { $ready = $true; break }
			Start-Sleep -Seconds 3
		}
		if (-not $ready) { Say "  [警告] 设备 shell 未就绪，跳过开机验证" 'Yellow' }
		else {
			# 给固件自启脚本留出执行时间
			Start-Sleep -Seconds 20
			Say "[验证] 开机后状态 ..."
			if ($choice -eq 'all') {
				$proc = AdbShell 'ps | grep -v grep | grep -e /mnt/userdata/smsims/ -e /mnt/userdata/smswebhook/' 15
				if ($proc) { Say "  [FAIL] 开机后仍有相关进程自启" 'Red'; $proc -split "`n" | ForEach-Object { if ($_ -ne '') { Say "         $_" } }; $ok = $false }
				else { Say "  [PASS] 开机后无相关进程自启" 'Green' }
				$mounts = AdbShell "grep -E 'smslist|statusBar|device_info' /proc/mounts" 15
				if ($mounts) { Say "  [FAIL] 开机后页面补丁又被挂载" 'Red'; $ok = $false }
				else { Say "  [PASS] 开机后页面补丁未挂载" 'Green' }
				$pathsh = (AdbShell 'nv get path_sh 2>/dev/null' 10).Trim()
				if ($pathsh -eq '/mnt/userdata/smsims' -or $pathsh -eq '/mnt/userdata/smswebhook') {
					Say "  [FAIL] 开机自启仍指向已删除目录：path_sh=$pathsh" 'Red'; $ok = $false
				}
				else { Say "  [PASS] 开机自启未指向被删目录：path_sh=$pathsh" 'Green' }
				$ports = AdbShell "netstat -lnt 2>/dev/null | grep -E '18765|32095'" 15
				if ($ports) { Say "  [FAIL] 开机后接口端口仍在监听" 'Red'; $ok = $false }
				else { Say "  [PASS] 开机后 18765/32095 未监听" 'Green' }
			}
			elseif ($choice -eq 'web') {
				$imsUp = $false
				for ($i = 0; $i -lt 30; $i++) {
					if (AdbShell 'ps | grep -v grep | grep /mnt/userdata/smsims/zxct-ims' 10) { $imsUp = $true; break }
					Start-Sleep -Seconds 3
				}
				if ($imsUp) { Say "  [PASS] 开机后 IMS 已自动启动" 'Green' }
				else { Say "  [FAIL] 开机后 IMS 未自动启动" 'Red'; $ok = $false }
				$webProc = AdbShell 'ps | grep -v grep | grep smswebhook' 10
				if ($webProc) { Say "  [FAIL] 已删除的短信转发仍在运行" 'Red'; $ok = $false }
				else { Say "  [PASS] 短信转发未自启" 'Green' }
			}
			elseif ($choice -eq 'ims') {
				$webUp = $false
				for ($i = 0; $i -lt 20; $i++) {
					if (AdbShell 'ps | grep -v grep | grep smswebhook' 10) { $webUp = $true; break }
					Start-Sleep -Seconds 3
				}
				if ($webUp) { Say "  [PASS] 开机后短信转发已自动启动" 'Green' }
				else { Say "  [FAIL] 开机后短信转发未自动启动" 'Red'; $ok = $false }
				$imsProc = AdbShell 'ps | grep -v grep | grep /mnt/userdata/smsims/zxct-ims' 10
				if ($imsProc) { Say "  [FAIL] 已删除的 IMS 仍在运行" 'Red'; $ok = $false }
				else { Say "  [PASS] IMS 未自启" 'Green' }
			}
		}
	}
}

Say ""
if ($ok) {
	if ($choice -eq 'all') { Say "结论：卸载完成，设备已恢复原厂状态。" 'Green' }
	else { Say "结论：已卸载 $componentText，保留组件运行正常。" 'Green' }
	exit 0
}
Say "结论：卸载未完全清理，请根据上面的 FAIL 项处理。" 'Red'
exit 1
