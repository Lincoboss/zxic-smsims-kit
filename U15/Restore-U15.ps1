# ============================================================================
#  U15 一键恢复原厂后台（删除短信转发）
#  只还原 /etc_ro/web（stock\web 356 个原厂文件），不写 mtd、不改 goahead
#  web 还原完成后，自动调用 ..\zxic-smsims\uninstall-device.ps1 卸载短信转发 / IMS
#  日志与设备文件备份统一存放在 backup\
# ============================================================================
param(
  [switch]$NoReboot,
  [switch]$DryRun
)
$ErrorActionPreference = "Continue"
$SELF = Split-Path -Parent $MyInvocation.MyCommand.Path
$ADB = Join-Path $SELF "..\adb\adb.exe"
$StockWeb = Join-Path $SELF "stock\web"
$LogDir = Join-Path $SELF "backup"
if (-not (Test-Path $LogDir)) {
  try { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
  catch { $LogDir = $env:TEMP }
}
$LOG = Join-Path $LogDir ("restore-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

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
function DevWebMd5([string]$root) {
  $raw = Adb @("shell", ("cd " + $root + " 2>/dev/null && find . -type f -exec md5sum {} \;"))
  $map = @{}
  foreach ($l in @($raw -split "`r?`n")) {
    $t = $l.Trim()
    if ($t -match "^([0-9a-f]{32})\s+\./(.+)$") { $map[$Matches[2]] = $Matches[1] }
  }
  return $map
}
# 上传失败时用 [4/8] 拉取的备份回灌 /etc_ro/web
function RestoreWeb([string]$backupDir) {
  Log "  正在用备份回灌 /etc_ro/web …" "Yellow"
  Adb @("shell", "rm -rf /etc_ro/web") | Out-Null
  Adb @("push", $backupDir, "/etc_ro/web") | Out-Null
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

Stage "U15 一键恢复原厂后台  开始"
Log ("脚本目录 : " + $SELF)
Log ("基线目录 : " + $StockWeb)
Log ("日志文件 : " + $LOG)
Log ("模式     : " + $(if ($DryRun) { "演练（不改设备）" } elseif ($NoReboot) { "还原但不重启" } else { "还原并自动重启" }))

# [1/8] 本地基线自检
Stage "[1/8] 本地基线自检"
if (-not (Test-Path $StockWeb)) { Log "缺少 stock\web，包不完整，中止" "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
$idx = Join-Path $StockWeb "index.html"
if (-not (Test-Path $idx)) { Log "缺少 stock\web\index.html，包不完整，中止" "Red"; Read-Host "回车退出" | Out-Null; exit 1 }

# 基线文件名必须为 ASCII：adb push 无法正确处理中文文件名，会导致设备端 MD5 校验失败
$badNames = @(Get-ChildItem $StockWeb -Recurse -File | Where-Object { $_.Name -match '[^\x20-\x7E]' })
if ($badNames.Count -gt 0) {
  Log ("基线含非 ASCII 文件名（{0} 个），adb 推送会错乱，请改名/移除后重试：" -f $badNames.Count) "Red"
  $badNames | ForEach-Object { Log ("  " + $_.FullName.Substring($StockWeb.Length + 1)) "Red" }
  Read-Host "回车退出" | Out-Null; exit 1
}
$want = @{}
$total = 0
foreach ($f in @(Get-ChildItem $StockWeb -Recurse -File)) {
  $rel = $f.FullName.Substring($StockWeb.Length).TrimStart("\") -replace "\\", "/"
  $want[$rel] = (Md5p $f.FullName)
  $total += $f.Length
}
if ($want.Count -lt 300) { Log ("stock\web 只有 {0} 个文件，包不完整，中止" -f $want.Count) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
Log ("  基线 OK：{0} 个文件 / {1:N2} MiB，index.html {2}" -f $want.Count, ($total / 1MB), $want["index.html"]) "Green"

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
  Log "恢复未执行，设备没有任何改动" "Yellow"
  Read-Host "回车退出" | Out-Null
  exit 1
}
$SER = ($devline.Trim() -split "\s+")[0]
Log ("设备号：" + $SER) "Green"
$imeiBefore = ((Adb @("shell", "nv get imei")) -replace "[^0-9A-Za-z]", "")
Log ("恢复前 IMEI：" + $imeiBefore) "Yellow"

# [3/8] 机型校验
Stage "[3/8] 机型校验"
$kern = (Adb @("shell", "uname -r")).Trim()
$arch = (Adb @("shell", "uname -m")).Trim()
Log ("内核：" + $kern + "   架构：" + $arch)
if ($arch -notmatch "armv7") {
  Log ("目标不是 ARMv7 设备（架构 {0}），中止" -f $arch) "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ((Adb @("shell", "[ -d /etc_ro/web ] && echo YES")) -notmatch "YES") {
  Log "目标设备没有 /etc_ro/web，不是本包适配的后台，中止" "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($kern -notmatch "3\.4\.110") {
  Log ("内核 {0} 与适配版本 3.4.110 不同，请确认是本机同代固件" -f $kern) "Yellow"
  $ans = Read-Host "确认继续请输入 1（直接回车 = 取消）"
  if ($ans -ne "1") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
}
Log "机型校验通过：armv7 / /etc_ro/web" "Green"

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

# [5/8] 删除旧 web 并上传原厂 web（1 倍空间流程）
Stage "[5/8] 删除旧 web 并上传原厂 web"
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
# smsims 运行时会把这些页面 bind mount 到 /etc_ro/web，先停服务并卸载补丁，避免删除/还原 web 时被占用
$st = 'if [ -x /mnt/userdata/smsims/stop.sh ]; then sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1; fi; for M in /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js; do umount $M 2>/dev/null; done; killall -9 smswebhook zxct-ims 2>/dev/null; sleep 1; grep -e smslist -e statusBar -e device_info /proc/mounts; echo PATCH_DONE'
$stopOut = Adb @("shell", $st)
if ($stopOut -match "smslist|statusBar|device_info") { Log ("  页面补丁仍被挂载：" + (($stopOut -replace "\s+", " ").Trim())) "Yellow" }
else { Log "  已停止 smsims 并卸载页面补丁挂载" "Green" }
Adb @("shell", "rm -rf /etc_ro/web_new") | Out-Null
$del = Adb @("shell", "rm -rf /etc_ro/web && echo WEB_DELETED")
if ($del -notmatch "WEB_DELETED") {
  Log "删除旧 web 失败，已中止（请检查挂载状态）" "Red"
  Adb @("shell", "mount -o remount,ro / 2>/dev/null") | Out-Null
  Read-Host "回车退出" | Out-Null; exit 1
}
Adb @("push", $StockWeb, "/etc_ro/web") | Out-Null
$cnt = @(((Adb @("shell", "find /etc_ro/web -type f")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
Log ("  web 上传完成：设备 {0} 个文件 / 本地 {1} 个" -f $cnt, $want.Count)
if ($cnt -ne "$($want.Count)") {
  Log "web 文件数不一致，上传不完整，开始回灌备份" "Red"
  RestoreWeb $bkWeb
  Read-Host "回车退出" | Out-Null; exit 1
}
$devMap = DevWebMd5 "/etc_ro/web"
$vbad = 0
foreach ($k in $want.Keys) {
  if ($devMap[$k] -ne $want[$k]) { Log ("  [不一致] " + $k) "Red"; $vbad++ }
}
if ($vbad -gt 0) {
  Log ("上传校验失败（{0} 个文件不一致），开始回灌备份" -f $vbad) "Red"
  RestoreWeb $bkWeb
  Read-Host "回车退出" | Out-Null; exit 1
}
Log "  上传校验通过：原厂 web 全部一致" "Green"

# [6/8] 权限设置与回读校验
Stage "[6/8] 设置权限并回读校验"
Adb @("shell", "find /etc_ro/web -type d -exec chmod 755 {} \; ; find /etc_ro/web -type f -exec chmod 644 {} \; ; sync") | Out-Null
$devMap2 = DevWebMd5 "/etc_ro/web"
$rbad = 0
foreach ($k in $want.Keys) {
  if ($devMap2[$k] -ne $want[$k]) { Log ("  [回读不一致] " + $k) "Red"; $rbad++ }
}
$imeiAfter = ((Adb @("shell", "nv get imei")) -replace "[^0-9A-Za-z]", "")
Log ("恢复后 IMEI：" + $imeiAfter) "Yellow"
if ($imeiAfter -ne $imeiBefore) { Log "IMEI 发生变化！请立即停止并检查" "Red"; $rbad++ }
Adb @("shell", "mount -o remount,ro / 2>/dev/null; sync") | Out-Null
Log "  rootfs 已恢复只读" "Green"
if ($rbad -ne 0) { Log ("回读校验失败：{0} 项不一致" -f $rbad) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
Log ("  回读校验通过：{0} 个原厂文件已落盘" -f $want.Count) "Green"

# [7/8] 卸载 smsims
Stage "[7/8] 卸载 smsims 服务（短信转发 / IMS）"
$smsPs = Join-Path $SELF "..\zxic-smsims\uninstall-device.ps1"
if (Test-Path $smsPs) {
  Log ("调用 " + $smsPs + " -Auto -Purge")
  $smsOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $smsPs -Auto -Purge 2>&1
  $smsRc = $LASTEXITCODE
  foreach ($l in @($smsOut)) { if (("$l").Trim() -ne "") { Log ("  " + ("$l").TrimEnd()) } }
  if ($smsRc -eq 0) { Log "smsims 卸载完成" "Green" }
  else { Log ("smsims 卸载未完全通过（exit={0}），可稍后单独重跑 ..\zxic-smsims\uninstall-device.ps1" -f $smsRc) "Yellow" }
} else {
  Log "未找到 ..\zxic-smsims\uninstall-device.ps1，跳过 smsims 卸载" "Yellow"
}

# [8/8] 重启与验收
Stage "[8/8] 重启与验收"
if ($NoReboot) {
  Log "已跳过重启（-NoReboot），请手动重启后生效" "Yellow"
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
  Log "180 秒内 adb 未回连：拔插一次 USB 即可，后台一般开机 30~40 秒后可用" "Yellow"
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
  Log ("后台 :80 -> {0}，原厂界面已恢复，Ctrl+F5 强刷页面" -f $w) "Green"
} catch {
  Log "后台 :80 暂未响应，等 30 秒后再刷新 / Ctrl+F5" "Yellow"
}
$p32095 = (Adb @("shell", "netstat -lnt 2>/dev/null | grep ':32095 '")) -replace "\s+", " "
if ($p32095 -match ":32095") { Log "短信转发 :32095 仍在监听，卸载可能未完成" "Red" }
else { Log "短信转发 :32095 已不再监听" "Green" }
Stage "恢复完成"
Log ("完整日志：" + $LOG) "Cyan"
