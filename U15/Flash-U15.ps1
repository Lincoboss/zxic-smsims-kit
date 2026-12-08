# ============================================================================
#  U15 一键刷入优化版后台 + 短信转发
#  只替换 /etc_ro/web（370 个文件：优化版后台 + 短信转发），不写 mtd、不改 goahead
#  载荷：payload\advanced\etc_ro\web + payload\advanced\manifest.tsv（逐文件大小 + MD5 自检）
#  web 替换完成后，自动调用 ..\zxic-smsims\install-device.ps1 安装短信转发 / IMS
#  日志与设备文件备份统一存放在 backup\
# ============================================================================
param(
  [switch]$NoReboot,
  [switch]$DryRun
)
$ErrorActionPreference = "Continue"
$SELF = Split-Path -Parent $MyInvocation.MyCommand.Path
$ADB = Join-Path $SELF "..\adb\adb.exe"
$PayloadWeb = Join-Path $SELF "payload\advanced\etc_ro\web"
$LogDir = Join-Path $SELF "backup"
if (-not (Test-Path $LogDir)) {
  try { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
  catch { $LogDir = $env:TEMP }
}
$LOG = Join-Path $LogDir ("flash-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

function Adb([string[]]$a) { return (& $script:ADB @a 2>&1 | Out-String) }
function Md5p([string]$p) { return ([BitConverter]::ToString(([Security.Cryptography.MD5]::Create()).ComputeHash([IO.File]::ReadAllBytes($p))).Replace("-", "")).ToLower() }
function Log([string]$msg, [string]$color = "Gray") {
  $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $msg
  Write-Host $line -ForegroundColor $color
  try { Add-Content -Path $script:LOG -Value $line -Encoding UTF8 -ErrorAction Stop }
  catch { $script:LOG = Join-Path $env:TEMP (Split-Path -Leaf $script:LOG) }
}
function Stage([string]$msg) {
  Log ("=" * 62) "DarkGray"
  Log $msg "Cyan"
  Log ("=" * 62) "DarkGray"
}
# 一次性取回设备 web 目录的 md5 清单，返回 @{ 相对路径 = md5 }
function DevWebMd5([string]$root) {
  $raw = Adb @("shell", ("cd " + $root + " 2>/dev/null && find . -type f -exec md5sum {} \;"))
  $map = @{}
  foreach ($l in @($raw -split "`r?`n")) {
    $t = $l.Trim()
    if ($t -match "^([0-9a-f]{32})\s+\./(.+)$") { $map[$Matches[2]] = $Matches[1] }
  }
  return $map
}
# 安全上传 web 目录：打包成 zip 单文件上传，设备端解压，避免 adb push 目录多套一层
function BuildWebZip([string]$src) {
  # 临时 zip 放在脚本目录下的 tmp\，不放 C 盘；每次打包前清理上次残留
  $tmpDir = Join-Path $SELF "tmp"
  try {
    if (-not (Test-Path $tmpDir)) { New-Item -ItemType Directory -Force -Path $tmpDir -ErrorAction Stop | Out-Null }
  } catch { $tmpDir = $env:TEMP }
  Get-ChildItem $tmpDir -Filter "sw_web_*.zip" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  $zip = Join-Path $tmpDir ("sw_web_" + [Guid]::NewGuid().ToString("N") + ".zip")
  # 注意：Compress-Archive 在 PS5.1 会把条目路径写成反斜杠，设备 unzip 会解出一堆 "css\at.css" 这样的平铺文件
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  Add-Type -AssemblyName System.IO.Compression
  $root = (Resolve-Path $src).Path.TrimEnd("\")
  $zs = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
  try {
    foreach ($f in (Get-ChildItem $root -Recurse -File -Force)) {
      $rel = $f.FullName.Substring($root.Length + 1).Replace("\","/")
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zs, $f.FullName, $rel, [IO.Compression.CompressionLevel]::Optimal)
    }
  } finally { $zs.Dispose() }
  return $zip
}
function PushWebZip([string]$zip, [string]$dst) {
  try {
    Adb @("shell",("rm -rf {0}; rm -f /tmp/sw_web.zip" -f $dst)) | Out-Null
    Adb @("push",$zip,"/tmp/sw_web.zip") | Out-Null
    Adb @("shell",("mkdir -p {0}; busybox unzip -o -q /tmp/sw_web.zip -d {0} >/dev/null 2>&1" -f $dst)) | Out-Null
  } finally {
    # 无论 push/解压是否成功，都强制清掉设备临时包与本地 zip
    try { Adb @("shell","rm -f /tmp/sw_web.zip") | Out-Null } catch { }
    if (Test-Path $zip) { Remove-Item $zip -Force -ErrorAction SilentlyContinue }
  }
}
function PushWebDir([string]$src, [string]$dst) {
  $zip = BuildWebZip $src
  PushWebZip $zip $dst
}
# 上传失败时用 [4/8] 拉取的备份回灌 /etc_ro/web
function RestoreWeb([string]$backupDir) {
  Log "  正在用备份回灌 /etc_ro/web …" "Yellow"
  $rzip = BuildWebZip $backupDir
  Adb @("shell", "rm -rf /etc_ro/web") | Out-Null
  PushWebZip $rzip "/etc_ro/web"
  $n = @(((Adb @("shell", "find /etc_ro/web -type f")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
  Adb @("shell", "mount -o remount,ro / 2>/dev/null; sync") | Out-Null
  Log ("  回灌完成：设备 {0} 个文件，rootfs 已恢复只读" -f $n) "Yellow"
}

# 临时目录：项目所在盘根下的 u15-tmp（纯 ASCII，避开 adb pull 无法建中文目录的问题）
function Get-StageDir {
  $p = Join-Path ([IO.Path]::GetPathRoot($SELF)) "u15-tmp"
  try {
    if (-not (Test-Path $p)) { New-Item -ItemType Directory -Force -Path $p -ErrorAction Stop | Out-Null }
    return $p
  } catch { return $null }
}

Stage "U15 一键刷入优化版后台 + 短信转发  开始"
Log ("脚本目录 : " + $SELF)
Log ("载荷目录 : " + $PayloadWeb)
Log ("日志文件 : " + $LOG)
Log ("模式     : " + $(if ($DryRun) { "演练（不改设备）" } elseif ($NoReboot) { "写入但不重启" } else { "写入并自动重启" }))

# [1/8] 载荷自检
Stage "[1/8] 载荷自检（文件数 + 大小 + MD5）"
if (-not (Test-Path $PayloadWeb)) { Log "缺少 payload\advanced\etc_ro\web，包不完整，中止" "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
$mf = Join-Path $SELF "payload\advanced\manifest.tsv"
if (-not (Test-Path $mf)) { Log "缺少 payload\advanced\manifest.tsv，包不完整，中止" "Red"; Read-Host "回车退出" | Out-Null; exit 1 }

# 载荷文件名必须为 ASCII：adb push 无法正确处理中文文件名，会导致设备端 MD5 校验失败
$badNames = @(Get-ChildItem $PayloadWeb -Recurse -File | Where-Object { $_.Name -match '[^\x20-\x7E]' })
if ($badNames.Count -gt 0) {
  Log ("载荷含非 ASCII 文件名（{0} 个），adb 推送会错乱，请改名/移除后重试：" -f $badNames.Count) "Red"
  $badNames | ForEach-Object { Log ("  " + $_.FullName.Substring($PayloadWeb.Length + 1)) "Red" }
  Read-Host "回车退出" | Out-Null; exit 1
}
$items = @()
foreach ($l in (Get-Content $mf -Encoding UTF8)) {
  if (-not $l.Trim()) { continue }
  $p = $l -split "`t"
  if ($p.Count -lt 4) { continue }
  $items += [pscustomobject]@{ Rel = $p[0]; Md5 = $p[1]; Perm = $p[2]; Size = [int]$p[3] }
}
if ($items.Count -lt 300) { Log ("载荷条目异常（{0} 条），中止" -f $items.Count) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
$bad = 0
$fails = @()
foreach ($it in $items) {
  $f = Join-Path $SELF ("payload\advanced" + ($it.Rel -replace "/", "\"))
  if (-not (Test-Path $f)) { Log ("  缺失 " + $it.Rel) "Red"; $bad++; $fails += ("缺失      " + $it.Rel); continue }
  if ((Get-Item $f).Length -ne $it.Size) { Log ("  大小不符 " + $it.Rel) "Red"; $bad++; $fails += ("大小不符  " + $it.Rel); continue }
  if ((Md5p $f) -ne $it.Md5) { Log ("  MD5 不符 " + $it.Rel) "Red"; $bad++; $fails += ("MD5 不符  " + $it.Rel) }
}
if ($bad -gt 0) {
  Log ("载荷自检失败（{0} 处）：" -f $bad) "Red"
  foreach ($x in $fails) { Log ("    " + $x) "Red" }
  Log "  继续覆盖可能写入不完整或损坏的文件，建议先修复载荷" "Yellow"
  $ans = Read-Host "是否继续覆盖？输入 y 继续（直接回车 = 取消）"
  if ($ans -notmatch "^[yY]$") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
  Log "  已选择继续（忽略上述自检失败）" "Yellow"
}
Log ("  载荷 OK：{0} 个文件 / {1:N2} MiB" -f $items.Count, (($items | Measure-Object -Property Size -Sum).Sum / 1MB)) "Green"

# [2/8] 连接设备
Stage "[2/8] 连接设备"
if (-not (Test-Path $ADB)) { $ADB = "adb" }
$script:ADB = $ADB
Log ("使用 adb：" + $ADB)
Adb @("start-server") | Out-Null
Start-Sleep -Seconds 2
$devline = @((Adb @("devices")) -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | Select-Object -First 1
if (-not $devline) {
  Log "未检测到设备：请开启 高级设置-调试模式 并重新插拔 USB" "Red"
  Log "设备没有任何改动" "Yellow"
  Read-Host "回车退出" | Out-Null
  exit 1
}
$SER = ($devline.Trim() -split "\s+")[0]
Log ("设备号：" + $SER) "Green"
$imeiBefore = ((Adb @("shell", "nv get imei")) -replace "[^0-9A-Za-z]", "")
Log ("刷入前 IMEI：" + $imeiBefore) "Yellow"

# [3/8] 机型校验
Stage "[3/8] 机型校验"
$kern = (Adb @("shell", "uname -r")).Trim()
$arch = (Adb @("shell", "uname -m")).Trim()
Log ("内核：" + $kern + "   架构：" + $arch)
if ($arch -notmatch "armv7") {
  Log ("目标不是 ARMv7 设备（架构 {0}），中止" -f $arch) "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ((Adb @("shell", "[ -f /etc_ro/web/index.html ] && echo YES")) -notmatch "YES") {
  Log "目标设备没有 /etc_ro/web/index.html，不是本包适配的后台，中止" "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ((Adb @("shell", "[ -d /mnt/userdata ] && echo YES")) -notmatch "YES") {
  Log "目标设备没有 /mnt/userdata，中止" "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($kern -notmatch "3\.4\.110") {
  Log ("内核 {0} 与适配版本 3.4.110 不同，确认是本机同代固件后再继续" -f $kern) "Yellow"
  $ans = Read-Host "确认继续请输入 1（直接回车 = 取消）"
  if ($ans -ne "1") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
}
Log "机型校验通过：armv7 / /etc_ro/web / /mnt/userdata" "Green"

# [4/8] 备份设备当前 web
if ($DryRun) {
  Stage "[4/8] 备份（演练跳过）"
} else {
  Stage "[4/8] 备份设备当前 /etc_ro/web"
  $bk = Join-Path $LogDir ("backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
  New-Item -ItemType Directory -Force -Path $bk | Out-Null
  $bkWeb = Join-Path $bk "web"
  # 先直接拉取到 backup（项目路径为纯 ASCII 时可用）
  Adb @("pull", "/etc_ro/web", $bkWeb) | Out-Null
  $bn = 0
  if (Test-Path $bkWeb) { $bn = @(Get-ChildItem $bkWeb -Recurse -File).Count }
  if ($bn -lt 300) {
    # 中文路径下 adb pull 无法建目录：改用 <项目盘>\u15-tmp 中转，再复制回 backup
    Log ("  直接拉取仅得到 " + $bn + " 个文件，改用 " + ([IO.Path]::GetPathRoot($SELF)) + "u15-tmp 中转") "Yellow"
    if (Test-Path $bkWeb) { Remove-Item $bkWeb -Recurse -Force -ErrorAction SilentlyContinue }
    $stageRoot = Get-StageDir
    if (-not $stageRoot) {
      Log "无法创建临时目录 <项目盘>\u15-tmp，已中止；设备未做任何修改" "Red"
      Read-Host "回车退出" | Out-Null; exit 1
    }
    Get-ChildItem $stageRoot -Directory -Filter "u15web-*" -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    $stage = Join-Path $stageRoot ("u15web-" + (Get-Date -Format "yyyyMMddHHmmss"))
    Adb @("pull", "/etc_ro/web", $stage) | Out-Null
    if (Test-Path $stage) {
      try { Move-Item $stage $bkWeb -Force -ErrorAction Stop } catch { Copy-Item $stage $bkWeb -Recurse -Force; Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
    $bn = 0
    if (Test-Path $bkWeb) { $bn = @(Get-ChildItem $bkWeb -Recurse -File).Count }
  }
  if ($bn -ge 300) {
    Log ("  已备份 web {0} 个文件 -> {1}" -f $bn, (Split-Path -Leaf $bk)) "Green"
  } else {
    Log ("  web 备份失败（仅 {0} 个文件）。为避免无法回滚，已中止；设备未做任何修改" -f $bn) "Red"
    Read-Host "回车退出" | Out-Null; exit 1
  }
}

# [5/8] 删除旧 web 并上传新 web（1 倍空间流程）
Stage "[5/8] 删除旧 web 并上传新 web"
if ($DryRun) {
  Log "  演练结束：未 remount、未 push、未替换" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  Read-Host "回车退出" | Out-Null
  exit 0
}
$bkWeb = Join-Path $bk "web"
$bkCount = 0
if (Test-Path $bkWeb) { $bkCount = @(Get-ChildItem $bkWeb -Recurse -File).Count }
if ($bkCount -lt 300) {
  Log ("[4/8] 备份只有 {0} 个文件，无法保证回滚，已中止（设备未做任何修改）" -f $bkCount) "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
Adb @("shell", "mount -o remount,rw / 2>/dev/null; mount | grep ' / '") | ForEach-Object { Log ("  " + (($_ -replace "\s+", " ").Trim())) }
# 写 web 前先停 smsims 并卸载页面补丁，避免写穿 bind mount
Adb @("shell", "if [ -x /mnt/userdata/smsims/stop.sh ]; then sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1; fi; for M in /etc_ro/web /etc_ro/web/js /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js; do umount $M 2>/dev/null; done; killall -9 smswebhook zxct-ims 2>/dev/null; true") | Out-Null
Log "  已停止 smsims 并卸载页面补丁挂载" "Green"
# 先在本机打好包，打包成功后再删设备 web，避免打包失败导致设备 web 为空
$webZip = BuildWebZip $PayloadWeb
Log "  载荷已打包完成，开始删除旧 web" "Green"
Adb @("shell", "rm -rf /etc_ro/web_new") | Out-Null
$del = Adb @("shell", "rm -rf /etc_ro/web && echo WEB_DELETED")
if ($del -notmatch "WEB_DELETED") {
  Log "删除旧 web 失败，已中止（请检查挂载状态）" "Red"
  Adb @("shell", "mount -o remount,ro / 2>/dev/null") | Out-Null
  if (Test-Path $webZip) { Remove-Item $webZip -Force -ErrorAction SilentlyContinue }
  Read-Host "回车退出" | Out-Null; exit 1
}
PushWebZip $webZip "/etc_ro/web"
$cnt = @(((Adb @("shell", "find /etc_ro/web -type f")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
Log ("  web 上传完成：设备 {0} 个文件 / 本地 {1} 个" -f $cnt, $items.Count)
if ($cnt -lt $items.Count) {
  Log ("web 文件数不足（设备 {0} < 本地 {1}），上传不完整，开始回灌备份" -f $cnt, $items.Count) "Red"
  RestoreWeb $bkWeb
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($cnt -gt $items.Count) {
  Log ("  设备多出 {0} 个文件（不参与校验，按 MD5 逐项核对）" -f ($cnt - $items.Count)) "Yellow"
}
$devMap = DevWebMd5 "/etc_ro/web"
$vbad = 0
foreach ($it in $items) {
  $rel = $it.Rel -replace "^/etc_ro/web/", ""
  if ($devMap[$rel] -ne $it.Md5) { Log ("  [不一致] " + $it.Rel) "Red"; $vbad++ }
}
if ($vbad -gt 0) {
  Log ("上传校验失败（{0} 个文件不一致），开始回灌备份" -f $vbad) "Red"
  RestoreWeb $bkWeb
  Read-Host "回车退出" | Out-Null; exit 1
}
Log "  上传校验通过：全部文件 MD5 一致" "Green"

# [6/8] 权限设置与回读校验
Stage "[6/8] 设置权限并回读校验"
Adb @("shell", "find /etc_ro/web -type d -exec chmod 755 {} \; ; find /etc_ro/web -type f -exec chmod 644 {} \; ; sync") | Out-Null
$devMap2 = DevWebMd5 "/etc_ro/web"
$rbad = 0
foreach ($it in $items) {
  $rel = $it.Rel -replace "^/etc_ro/web/", ""
  if ($devMap2[$rel] -ne $it.Md5) { Log ("  [回读不一致] " + $it.Rel) "Red"; $rbad++ }
}
$imeiAfter = ((Adb @("shell", "nv get imei")) -replace "[^0-9A-Za-z]", "")
Log ("刷入后 IMEI：" + $imeiAfter) "Yellow"
if ($imeiAfter -ne $imeiBefore) { Log "IMEI 发生变化！请立即停止并检查" "Red"; $rbad++ }
Adb @("shell", "mount -o remount,ro / 2>/dev/null; sync") | Out-Null
Log "  rootfs 已恢复只读" "Green"
if ($rbad -ne 0) { Log ("回读校验失败：{0} 项不一致" -f $rbad) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
Log ("  回读校验通过：{0} 个文件 MD5 一致" -f $items.Count) "Green"

$dcAns = Read-Host "是否执行去控（NV / hosts / 禁用云控 / FOTA 重定向）？去过控的设备无需重复执行 [y/N]"
$doDecontrol = $dcAns.Trim() -match '^(y|yes)$'
if ($doDecontrol) {
# [去控] U15Tool 方式：备份原值 → 禁用云控程序 → 关开关/FOTA 重定向 → 屏蔽云控域名
Stage "去控：U15Tool (备份 → 禁用云控 → FOTA 重定向 → 屏蔽域名)"
$u15Keys = 'twcloud_enable tw_seecom_enable fota_request_host fota_chk_url_gs fota_chk_url_zx fota_reg_url_gs fota_report_sales_url_gs fota_token_gs fota_product_secret tw_seecom_unlocksim tw_seecom_sim_policy'
$bakCmd = 'if [ ! -f /etc_rw/.decloud_bak ]; then { for k in ' + $u15Keys + '; do echo "$k=$(nv get $k)"; done; } > /etc_rw/.decloud_bak; cp -f /etc/hosts /etc_rw/.decloud_bak.hosts 2>/dev/null; echo BAK_NEW; else echo BAK_EXISTS; fi'
$nvBak = Adb @("shell",$bakCmd)
Log ("  NV 原值备份：" + (($nvBak -replace "\s+"," ").Trim())) "Green"
Adb @("shell",'mount -o remount,rw / 2>/dev/null; for b in mu1502set ctiot_aep tw_socket_tool zte_dm; do if [ -f /bin/$b ]; then mv -f /bin/$b /bin/$b.bak; echo DISABLED:$b; fi; done; sync') | Out-Null
$u15Nv = @('twcloud_enable=0','tw_seecom_enable=0','fota_request_host=0.1.2.3','fota_chk_url_gs=0.1.2.3','fota_chk_url_zx=0.1.2.3','fota_reg_url_gs=0.1.2.3','fota_report_sales_url_gs=0.1.2.3')
foreach ($kv in $u15Nv) { Adb @("shell",("nv set " + $kv)) | Out-Null }
Adb @("shell","nv save") | Out-Null
$u15Hosts = 'for k in twcloud_domain aliyun_custom_domain aliyun_mqtt aliyun_thing aliyunthing_custom_domain; do d=$(nv get $k); d=${d#*//}; d=${d%%/*}; [ -n "$d" ] && ! grep -q "$d" /etc/hosts && echo "127.0.0.1 $d" >> /etc/hosts; done; for d in think-will.cloud device.think-will.cloud www.think-will.com; do grep -q "$d" /etc/hosts || echo "127.0.0.1 $d" >> /etc/hosts; done; sync; mount -o remount,ro / 2>/dev/null'
Adb @("shell",$u15Hosts) | Out-Null
Log "  已备份原值，禁用云控程序，关闭 twcloud/seecom，FOTA 指向 0.1.2.3 并屏蔽云控域名" "Green"
} else {
  Log "已跳过去控（去过控的设备无需重复执行）" "Yellow"
}

# [7/8] 安装 smsims（短信转发 / IMS）
Stage "[7/8] 安装 smsims 服务（短信转发 / IMS）"
$smsPs = Join-Path $SELF "..\zxic-smsims\install-device.ps1"
$smsAns = Read-Host "是否安装 短信转发 / IMS注册 [Y/n]"
$doInstall = -not ($smsAns.Trim() -match '^(n|no)$')
if (-not $doInstall) {
  Log "已跳过 smsims 安装（后台已刷好，可稍后单独运行 ..\zxic-smsims\install-device.ps1）" "Yellow"
} elseif (Test-Path $smsPs) {
  Log ("调用 " + $smsPs + " -NoReboot（安装内容可在脚本提示中自行选择）")
  # 直接运行、不捕获输出：安装器菜单用 Write-Host 打印，捕获会丢失选项提示
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $smsPs -NoReboot
  $smsRc = $LASTEXITCODE
  if ($smsRc -eq 0) { Log "smsims 安装完成" "Green" }
  else { Log ("smsims 安装未通过（exit={0}），后台已刷好，可稍后单独重跑" -f $smsRc) "Yellow" }
} else {
  Log "未找到 ..\zxic-smsims\install-device.ps1，跳过 smsims 安装" "Yellow"
}

# [8/8] 重启与验收
Stage "[8/8] 重启与验收"
if ($NoReboot) {
  Log "已跳过重启（-NoReboot），请手动重启后生效" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  Read-Host "回车退出" | Out-Null
  exit 0
}
$rbAns = Read-Host "是否立即重启设备使配置生效？[Y/n]"
if ($rbAns.Trim() -match '^(n|no)$') {
  Log "已跳过重启：请手动重启设备后生效" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  Read-Host "回车退出" | Out-Null
  exit 0
}
Adb @("shell", "sync; reboot") | Out-Null
Log "已发出重启，等待设备回连（最多 180 秒）..." "Cyan"
$up2 = $false
$dl = (Get-Date).AddSeconds(180)
while ((Get-Date) -lt $dl) {
  Start-Sleep -Seconds 3
  $devs = @(((Adb @("devices")) -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | ForEach-Object { ($_.Trim() -split "\s+")[0] })
  if ($devs -contains $SER) { $up2 = $true; break }
  if ($devs.Count -eq 1) {
    # 重启后 adbd 可能换了序列号，接管新号，避免死等旧号
    Log ("  设备序列号已变化：" + $SER + " -> " + $devs[0]) "Yellow"; $SER = $devs[0]; $up2 = $true; break
  }
}
if (-not $up2) {
  Log "180 秒内 adb 未回连：拔插一次 USB 即可；后台一般 30~40 秒后可用" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  exit 0
}
Log "adb 已回连，轮询 goahead :80（最多 90 秒）..." "Cyan"
$ready = $false
$dl = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $dl) {
  $p80 = (Adb @("shell", "netstat -lnt 2>/dev/null | grep ':80 '")) -replace "\s+", " "
  if ($p80 -match ":80\b") { $ready = $true; break }
  Start-Sleep -Seconds 3
}
if ($ready) { Log "  goahead 已监听 :80" "Green" } else { Log "  90 秒内 :80 未监听，稍后刷新 / Ctrl+F5 重试" "Yellow" }
try {
  $w = (Invoke-WebRequest -Uri "http://192.168.0.1/index.html" -TimeoutSec 8 -UseBasicParsing).StatusCode
  Log ("后台 :80 -> {0}，按 Ctrl+F5 强刷查看新界面" -f $w) "Green"
} catch {
  Log "后台 :80 暂未响应，等 30 秒后刷新 / Ctrl+F5" "Yellow"
}
Stage "刷入完成"
Log ("完整日志：" + $LOG) "Cyan"
