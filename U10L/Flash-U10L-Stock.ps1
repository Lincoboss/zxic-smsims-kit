# ============================================================================
#  U10L（MF936 / 内核 3.4.110 / armv7）一键刷入「原厂风后台」
#  原厂 web + 顶部一级菜单「高级设置」（桥接 :9090 at_console）
#  + 短信菜单新增二级「短信转发」（内嵌 :32095/embed），位于「短信设置」之上
#  配套写入：关闭 CSP 的 goahead、atweb、带 atweb 自启的 internet.sh / rm_dev.sh
#  文件级写入：不擦 mtd、不改 IMEI/NV；去控会追加 /etc/rc 持久 kill
#  载荷：payload\stock\manifest.tsv（web 全量 + 核心文件，逐项 MD5 自检）
#  写入并校验完成后，自动调用 ..\zxic-smsims\install-device.ps1 安装短信转发 / IMS
# ============================================================================
param(
  [switch]$NoReboot,
  [switch]$DryRun
)
$ErrorActionPreference = "Continue"
$SELF = Split-Path -Parent $MyInvocation.MyCommand.Path
$ADB = Join-Path $SELF "..\adb\adb.exe"
$PayloadDir = Join-Path $SELF "payload\stock"
$PayloadWeb = Join-Path $PayloadDir "etc_ro\web"
$LogDir = Join-Path $SELF "backup"
if (-not (Test-Path $LogDir)) {
  try { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
  catch { $LogDir = $env:TEMP }
}
$LOG = Join-Path $LogDir ("flash-stockweb-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
$VENDOR = @("/bin/smsfwd","/sbin/smsfwd_start.sh","/sbin/tls_verify_set.sh","/sbin/time_sync_once.sh","/sbin/tz_detect.sh",
            "/etc_ro/web/js/sms/sms_forward.js","/etc_ro/web/tmpl/sms/sms_forward.html",
            "/mnt/userdata/smsfwd","/mnt/userdata/smsfwd.conf","/mnt/userdata/smsfwd.lastid","/mnt/userdata/smsfwd.log","/mnt/userdata/smsdb_trim")
$CORE = @{
  "/bin/goahead"     = "bin\goahead"
  "/sbin/atweb"      = "sbin\atweb"
  "/sbin/internet.sh" = "sbin\internet.sh"
  "/sbin/rm_dev.sh"  = "sbin\rm_dev.sh"
}

function Adb([string[]]$a) { return (& $script:ADB @a 2>&1 | Out-String) }
# adb pull 无法在含中文的本地路径下建目录：失败时改走 <项目盘>\u10l-tmp 中转，再复制回目标
function PullSafe([string]$remote, [string]$local) {
  & $ADB pull $remote $local 2>&1 | Out-Null
  if (Test-Path $local) { return $true }
  try {
    $root = Join-Path ([IO.Path]::GetPathRoot($SELF)) "u10l-tmp"
    if (-not (Test-Path $root)) { New-Item -ItemType Directory -Force -Path $root -ErrorAction Stop | Out-Null }
    Get-ChildItem $root -Directory -Filter "pull-*" -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    $stage = Join-Path $root ("pull-" + [guid]::NewGuid().ToString("N").Substring(0,8))
    & $ADB pull $remote $stage 2>&1 | Out-Null
    if (-not (Test-Path $stage)) { return $false }
    $parent = Split-Path $local -Parent
    if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent -ErrorAction Stop | Out-Null }
    try { Move-Item $stage $local -Force -ErrorAction Stop } catch { Copy-Item $stage $local -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue }
    return (Test-Path $local)
  } catch { return $false }
}
function Md5p([string]$p) { return ([BitConverter]::ToString(([Security.Cryptography.MD5]::Create()).ComputeHash([IO.File]::ReadAllBytes($p))).Replace("-","")).ToLower() }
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
  $cmd = "cd " + $root + " 2>/dev/null && find . -type f -exec md5sum {} \;"
  $raw = Adb @("shell", $cmd)
  $map = @{}
  foreach ($l in @($raw -split "`r?`n")) {
    $t = $l.Trim()
    if ($t -match "^([0-9a-f]{32})\s+\./(.+)$") { $map[$Matches[2]] = $Matches[1] }
  }
  return $map
}
# 打包 web 目录成 zip（只做本地打包，不碰设备）；条目路径统一用 "/"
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
# 把已打好的 zip 推到设备并解压（调用前请先完成打包，避免删了设备 web 才打包失败）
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
# 打包 + 上传一步完成（打包失败时不会动设备）
function PushWebDir([string]$src, [string]$dst) {
  $zip = BuildWebZip $src
  PushWebZip $zip $dst
}
# 上传失败时用 PC 端备份回灌原 web（删除旧 web 后再上传，失败兜底）
function RestoreWeb([string]$bkWeb, [int]$bkCount) {
  # 优先用完整备份；备份不完整（设备本来就是残缺状态）时改用载荷原厂 web 回灌
  $src = $null; $srcCount = 0
  if ($bkCount -ge 400 -and (Test-Path $bkWeb)) { $src = $bkWeb; $srcCount = $bkCount }
  elseif (Test-Path $PayloadWeb) { $src = $PayloadWeb; $srcCount = @(Get-ChildItem $PayloadWeb -Recurse -File).Count }
  if (-not $src) {
    Log "  没有可回灌的来源，请运行 3_一键恢复原厂.bat 恢复后台" "Red"
    Adb @("shell","mount -o remount,ro / 2>/dev/null") | Out-Null
    return
  }
  Log ("  上传未通过，用{0}（{1} 个文件）回灌 ..." -f $(if ($src -eq $bkWeb) { "本地备份" } else { "载荷原厂 web" }), $srcCount) "Yellow"
  $rzip = BuildWebZip $src
  Adb @("shell",'grep /etc_ro/web /proc/mounts | while read d m x; do umount "$m" 2>/dev/null || umount -l "$m" 2>/dev/null; done') | Out-Null
  Adb @("shell","rm -rf /etc_ro/web") | Out-Null
  PushWebZip $rzip "/etc_ro/web"
  $rc = @(((Adb @("shell","find /etc_ro/web -type f")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
  if ($rc -ge $srcCount) { Log ("  已回灌 {0} 个文件，后台可正常使用" -f $rc) "Yellow" }
  else { Log ("  回灌后文件数 {0} < {1}，请立即运行 3_一键恢复原厂.bat" -f $rc, $srcCount) "Red" }
  Adb @("shell","mount -o remount,ro / 2>/dev/null") | Out-Null
}

Stage "U10L 一键刷入「原厂风后台」  开始"
Log ("脚本目录 : " + $SELF)
Log ("载荷目录 : " + $PayloadDir)
Log ("日志文件 : " + $LOG)
Log ("模式     : " + $(if ($DryRun) { "演练（不改设备）" } elseif ($NoReboot) { "写入但不重启" } else { "写入并自动重启" }))

# [1/8] 载荷自检
Stage "[1/8] 载荷自检（大小 + MD5 + 关键文件指纹）"
$mf = Join-Path $PayloadDir "manifest.tsv"
if (-not (Test-Path $mf)) { Log "缺少 payload\stock\manifest.tsv，包不完整，中止" "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
$items = @()
foreach ($l in (Get-Content $mf -Encoding UTF8)) {
  if (-not $l.Trim()) { continue }
  $p = $l -split "`t"
  if ($p.Count -lt 4) { continue }
  $items += [pscustomobject]@{ Rel = $p[0]; Md5 = $p[1]; Perm = $p[2]; Size = [int]$p[3] }
}
if ($items.Count -lt 500) { Log ("载荷条目异常（{0} 条），中止" -f $items.Count) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
$bad = 0
$fails = @()
foreach ($it in $items) {
  $f = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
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
$webItems = @($items | Where-Object { $_.Rel -like "/etc_ro/web/*" })
Log ("  载荷 OK：{0} 个文件（web {1} 个）/ {2:N2} MiB" -f $items.Count, $webItems.Count, (($items | Measure-Object -Property Size -Sum).Sum / 1MB)) "Green"
$cmf = Join-Path $PayloadDir "CRITICAL.md5"
if (Test-Path $cmf) {
  $bad = 0
  $cfails = @()
  foreach ($cl in (Get-Content $cmf -Encoding UTF8)) {
    if (-not $cl.Trim()) { continue }
    $cp = $cl -split "`t"
    $cf = Join-Path $PayloadDir ($cp[0].TrimStart("/") -replace "/","\")
    if (-not (Test-Path $cf)) { Log ("  [关键] 缺失 " + $cp[0]) "Red"; $bad++; $cfails += ("缺失      " + $cp[0]); continue }
    if ((Md5p $cf) -ne $cp[1]) { Log ("  [关键] 指纹不符 " + $cp[0]) "Red"; $bad++; $cfails += ("指纹不符  " + $cp[0]) }
  }
  if ($bad -gt 0) {
    Log ("关键文件校验失败（{0} 处）：" -f $bad) "Red"
    foreach ($x in $cfails) { Log ("    " + $x) "Red" }
    Log "  关键文件损坏会导致后台/服务无法启动，建议先修复载荷" "Yellow"
    $ans = Read-Host "是否仍继续覆盖？输入 y 继续（直接回车 = 取消）"
    if ($ans -notmatch "^[yY]$") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
    Log "  已选择继续（忽略关键文件校验失败）" "Yellow"
  } else {
    Log "  关键文件指纹 OK（goahead / atweb / 菜单 / AT 页 / 短信转发页）" "Green"
  }
}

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
$imeiBefore = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Log ("刷入前 IMEI：" + $imeiBefore) "Yellow"

# [3/8] 机型校验
Stage "[3/8] 机型校验"
$mtd  = Adb @("shell","cat /proc/mtd")
$kern = (Adb @("shell","uname -r")).Trim()
$arch = (Adb @("shell","uname -m")).Trim()
Log ("内核：" + $kern + "   架构：" + $arch)
if ($mtd -notmatch "rootfs") {
  Log "不是本机型（/proc/mtd 没有 rootfs），中止" "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($arch -notmatch "armv7") {
  Log ("架构 {0} 不是 armv7，中止" -f $arch) "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($kern -notmatch "3\.4\.110") {
  Log ("内核 {0} 与适配版本 3.4.110 不同，确认是本机同代固件后再继续" -f $kern) "Yellow"
  $ans = Read-Host "确认继续请输入 1（直接回车 = 取消）"
  if ($ans -ne "1") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
}
Log "机型校验通过：rootfs + armv7" "Green"

# [3/8-2] 空间预检：先备份到 PC、再删除设备旧 web 后上传，需约 1 份 web 空间 + 核心 + 余量
Stage "[3/8-2] 根分区空间预检（防止上传途中写满）"
$webKB  = [int][Math]::Ceiling((($webItems | Measure-Object -Property Size -Sum).Sum) / 1024)
$coreKB = [int][Math]::Ceiling((($items | Where-Object { $_.Rel -notlike "/etc_ro/web/*" } | Measure-Object -Property Size -Sum).Sum) / 1024)
$needKB = $webKB + $coreKB + 1024
$dfRaw = Adb @("shell","df -k / 2>/dev/null")
Log ("  df: " + (($dfRaw -replace "\s+"," ").Trim()))
$availKB = -1
foreach ($l in @($dfRaw -split "`r?`n")) {
  if ($l -match '^\s*(\S+)\s+\d+\s+\d+\s+(\d+)\s+\d+%\s+/\s*$') {
    $fsn = $Matches[1]; $av = [int]$Matches[2]
    if ($fsn -like "*dev/root*") { $availKB = $av; break }
    if ($availKB -lt 0) { $availKB = $av }
  }
}
if ($availKB -lt 0) {
  Log "  df 解析失败，跳过空间预检（上传后仍会逐文件校验，不完整会自动回灌）" "Yellow"
} elseif ($availKB -lt $needKB) {
  Log ("  可用 {0} KB（{1:N2} MiB） < 需要 {2} KB（{3:N2} MiB）" -f $availKB, ($availKB/1024), $needKB, ($needKB/1024)) "Red"
  Log "  流程为：备份到 PC → 删除设备旧 web → 上传新 web，需 1 份 web 空间" "Yellow"
  Log "  未对设备做任何修改。请先删除 /etc_ro 下无用文件（或运行 3_一键恢复原厂.bat）后重试" "Yellow"
  Read-Host "回车退出" | Out-Null
  exit 1
} else {
  Log ("  可用 {0} KB，需要 {1} KB（web {2} + 核心 {3} + 1 MiB 余量），空间预检通过" -f $availKB, $needKB, $webKB, $coreKB) "Green"
}

# [4/8] 停止扩展服务
if ($DryRun) {
  Stage "[4/8] 停止 atweb / sysstatd（演练跳过）"
} else {
  Stage "[4/8] 停止扩展服务（atweb / sysstatd / sysstat 挂载）"
  Adb @("shell","killall -9 atweb sysstatd 2>/dev/null; sleep 1; umount /etc_ro/web/sysstat.json 2>/dev/null; true") | Out-Null
  Log "  已停止 atweb / sysstatd，并卸载 sysstat.json 挂载点（如有）" "Green"
}

# [5/8] 备份
if ($DryRun) {
  Stage "[5/8] 备份（演练跳过）"
} else {
  Stage "[5/8] 备份设备当前后台文件"
  $bk = Join-Path $LogDir ("backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
  New-Item -ItemType Directory -Force -Path $bk | Out-Null
  $bkWeb = Join-Path $bk "web"
  PullSafe "/etc_ro/web" $bkWeb | Out-Null
  $bkCount = 0
  if (Test-Path $bkWeb) { $bkCount = @(Get-ChildItem $bkWeb -Recurse -File).Count }
  if ($bkCount -gt 0) { Log ("  web 已备份 {0} 个文件 -> {1}" -f $bkCount, $bkWeb) "Green" }
  else { Log "  web 备份失败（后续不会删除设备 web）" "Red" }
  foreach ($k in $CORE.Keys) {
    $dst = Join-Path $bk ("core" + ($k -replace "/","\"))
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    PullSafe $k $dst | Out-Null
  }
  Log "  核心文件已备份（goahead / atweb / internet.sh / rm_dev.sh）" "Green"
}

# [6/8] 上传并校验（先删除旧 web，失败用 PC 备份回灌）
Stage "[6/8] 上传原厂风 web 到 /etc_ro/web"
if ($DryRun) {
  Log "  演练结束：未 remount、未 push、未删除" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  Read-Host "回车退出" | Out-Null
  exit 0
}
$devNow = @(((Adb @("shell","find /etc_ro/web -type f 2>/dev/null")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
if ($devNow -lt 1) {
  Log "  设备当前 /etc_ro/web 为空（上次中断残留），无内容可备份，直接上传新 web" "Yellow"
} elseif ($bkCount -lt 1 -or -not (Test-Path $bkWeb)) {
  Log "没有可用的本地 web 备份，删除旧 web 后若上传失败将无法自动回灌" "Red"
  Log "  仍可继续：失败时请运行 3_一键恢复原厂.bat 恢复后台" "Yellow"
  $ans = Read-Host "是否继续覆盖？输入 y 继续（直接回车 = 取消）"
  if ($ans -notmatch "^[yY]$") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
  Log "  已选择继续（无本地备份）" "Yellow"
} elseif ($bkCount -lt 400) {
  Log ("设备当前 web 仅 {0} 个文件（疑似上次上传中断的残留），不能作为完整回灌源" -f $bkCount) "Red"
  Log "  仍可继续：失败时可用更早的 backup-*\web 或 3_一键恢复原厂.bat 回灌" "Yellow"
  $ans = Read-Host "是否继续覆盖？输入 y 继续（直接回车 = 取消）"
  if ($ans -notmatch "^[yY]$") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
  Log "  已选择继续（回灌源不完整）" "Yellow"
}
Adb @("shell","mount -o remount,rw / 2>/dev/null; mount | grep ' / '") | ForEach-Object { Log ("  " + (($_ -replace "\s+"," ").Trim())) }
# 写 web 前先停 smsims 并卸载页面补丁，避免写穿 bind mount
Adb @("shell","if [ -x /mnt/userdata/smsims/stop.sh ]; then sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1; fi; for M in /etc_ro/web /etc_ro/web/js /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js; do umount $M 2>/dev/null; done; killall -9 smswebhook zxct-ims 2>/dev/null; true") | Out-Null
Log "  已停止 smsims 并卸载页面补丁挂载" "Green"
# 优先整包写入：设备有 unzip 时推一个 zip 解压，失败或没有 unzip 则回退逐文件
$useZip = $false
$uz = Adb @("shell","if command -v unzip >/dev/null 2>&1 || busybox 2>&1 | grep -qw unzip; then echo UNZIP_OK; else echo UNZIP_NO; fi")
$useZip = ($uz -match "UNZIP_OK")
$webZip = $null
if ($useZip) {
  # 先在本机打好包，打包成功后再删设备 web，避免打包失败导致设备 web 为空
  $webZip = BuildWebZip $PayloadWeb
  if (-not $webZip) { Log "  本地打包失败，退回逐文件写入" "Yellow"; $useZip = $false }
  else {
    Log "  载荷已打包完成，开始上传整包" "Green"
    $zSize = (Get-Item $webZip).Length
    $zpOk = $false
    for ($try = 1; $try -le 3; $try++) {
      Adb @("-s",$SER,"push",$webZip,"/tmp/sw_web.zip") | Out-Null
      $zGot = ((Adb @("shell","wc -c < /tmp/sw_web.zip 2>/dev/null")) -replace "[^0-9]","")
      if ($zGot -eq "$zSize") { $zpOk = $true; break }
      Start-Sleep -Milliseconds 800
    }
    if (-not $zpOk) { Log "  整包上传失败，退回逐文件写入" "Yellow"; $useZip = $false }
  }
} else {
  Log "  设备无 unzip，直接逐文件写入" "Yellow"
}
Adb @("shell","rm -rf /etc_ro/web_new") | Out-Null
# 先卸载 /etc_ro/web 下的残留挂载（美化版的 sysstat.json tmpfs 等），否则 rm -rf 删不掉会导致删除校验失败
Adb @("shell",'grep /etc_ro/web /proc/mounts | while read d m x; do umount "$m" 2>/dev/null || umount -l "$m" 2>/dev/null; done') | Out-Null
Adb @("shell","rm -rf /etc_ro/web") | Out-Null
$still = (Adb @("shell","if [ -d /etc_ro/web ]; then echo WEB_STILL; fi")) -join ""
if ($still -match "WEB_STILL") {
  Log "删除旧 /etc_ro/web 未彻底（可能仍有挂载），已中止，请检查挂载状态" "Red"
  if ($webZip -and (Test-Path $webZip)) { Remove-Item $webZip -Force -ErrorAction SilentlyContinue }
  Read-Host "回车退出" | Out-Null; exit 1
}
Log ("  已删除旧 /etc_ro/web（备份：" + $bkWeb + "）") "Yellow"
if ($useZip) {
  $uzOut = Adb @("shell","mkdir -p /etc_ro/web; unzip -o -q /tmp/sw_web.zip -d /etc_ro/web 2>/dev/null || busybox unzip -o -q /tmp/sw_web.zip -d /etc_ro/web; find /etc_ro/web -type f | wc -l")
  $uzCnt = ((@($uzOut -split "`r?`n") | Where-Object { $_.Trim() -match "^\d+$" } | Select-Object -Last 1) -replace "[^0-9]","")
  if ($uzCnt -eq "$($webItems.Count)") {
    Log ("  整包写入完成：解压 {0} 个文件" -f $uzCnt) "Green"
  } else {
    Log ("  整包解压文件数不符（{0} / 期望 {1}），退回逐文件写入" -f $uzCnt, $webItems.Count) "Yellow"
    $useZip = $false
  }
}
if (-not $useZip) {
  # 逐文件写入 web（整包不可用、上传失败或解压不完整时），每项重试 3 次
  $wCount = 0; $wFail = 0
  foreach ($it in $webItems) {
    $wsrc = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
    $wok = $false; $wgot = ""
    for ($try = 1; -not $wok -and $try -le 3; $try++) {
      Adb @("-s",$SER,"push",$wsrc,$it.Rel) | Out-Null
      $wgot = ((Adb @("shell",("wc -c < {0} 2>/dev/null" -f $it.Rel))) -replace "[^0-9]","")
      if ($wgot -eq "$($it.Size)") { $wok = $true; break }
      Start-Sleep -Milliseconds 800
    }
    if ($wok) { Adb @("shell",("chmod {0} {1}" -f $it.Perm,$it.Rel)) | Out-Null; $wCount++ }
    else { Log ("  写入失败：" + $it.Rel + " 设备=" + $wgot + " 期望=" + $it.Size) "Red"; $wFail++ }
  }
  Log ("  逐文件写入完成：成功 {0} / 失败 {1}" -f $wCount, $wFail) $(if ($wFail -eq 0) { "Green" } else { "Yellow" })
  if ($wFail -gt 0) {
    Log "  逐文件写入有失败项，用备份回灌 /etc_ro/web" "Red"
    RestoreWeb $bkWeb $bkCount
    Read-Host "回车退出" | Out-Null; exit 1
  }
}
if ($webZip -and (Test-Path $webZip)) { Remove-Item $webZip -Force -ErrorAction SilentlyContinue }
Adb @("shell","rm -f /tmp/sw_web.zip") | Out-Null
$cnt = @(((Adb @("shell","find /etc_ro/web -type f")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
Log ("  web 上传完成：设备 {0} 个 / 本地 {1} 个" -f $cnt, $webItems.Count)
if ($cnt -lt $webItems.Count) {
  Log ("web 文件数不足（设备 {0} < 本地 {1}），上传不完整" -f $cnt, $webItems.Count) "Red"
  RestoreWeb $bkWeb $bkCount
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($cnt -gt $webItems.Count) {
  Log ("  设备多出 {0} 个文件（不参与校验，按 MD5 逐项核对）" -f ($cnt - $webItems.Count)) "Yellow"
}
$devMap = DevWebMd5 "/etc_ro/web"
$vbad = 0
foreach ($it in $webItems) {
  $rel = $it.Rel -replace "^/etc_ro/web/", ""
  if ($devMap[$rel] -ne $it.Md5) { Log ("  [不一致] " + $it.Rel) "Red"; $vbad++ }
}
if ($vbad -gt 0) {
  Log ("上传校验失败（{0} 个文件不一致）" -f $vbad) "Red"
  RestoreWeb $bkWeb $bkCount
  Read-Host "回车退出" | Out-Null; exit 1
}
Log "  上传校验通过：web 全部 MD5 一致" "Green"
foreach ($k in $CORE.Keys) {
  & $ADB push (Join-Path $PayloadDir $CORE[$k]) ("/tmp/_" + (Split-Path $k -Leaf)) 2>&1 | Out-Null
}
Log "  核心文件已上传到 /tmp" "Green"

# [7/8] 写入核心文件并回读
Stage "[7/8] 写入核心文件、权限并回读校验"
$devsh = @"
set -e
find /etc_ro/web -type d -exec chmod 755 {} \;
find /etc_ro/web -type f -exec chmod 644 {} \;
cp /tmp/_goahead /bin/goahead && chmod 755 /bin/goahead
cp /tmp/_atweb /sbin/atweb && chmod 755 /sbin/atweb
cp /tmp/_internet.sh /sbin/internet.sh && chmod 755 /sbin/internet.sh
cp /tmp/_rm_dev.sh /sbin/rm_dev.sh && chmod 755 /sbin/rm_dev.sh
rm -f /etc_ro/web/smsforward_frame.html
sync
echo WRITE_DONE
"@
$tmp = Join-Path $env:TEMP "u10l_stock_web_write.sh"
[IO.File]::WriteAllText($tmp, ($devsh -replace "`r`n","`n"), (New-Object System.Text.UTF8Encoding($false)))
Adb @("push",$tmp,"/tmp/u10l_stock_write.sh") | Out-Null
$r = Adb @("shell","sh /tmp/u10l_stock_write.sh")
foreach ($l in @(($r -split "`r?`n") | Where-Object { $_.Trim() -ne "" })) { Log ("  设备: " + $l.Trim()) }
if ($r -notmatch "WRITE_DONE") {
  Log "权限/核心文件写入失败（看上面的输出定位），web 已上传，可重跑本脚本补齐" "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
$devMap2 = DevWebMd5 "/etc_ro/web"
$rbad = 0
foreach ($it in $webItems) {
  $rel = $it.Rel -replace "^/etc_ro/web/", ""
  if ($devMap2[$rel] -ne $it.Md5) { Log ("  [回读不一致] " + $it.Rel) "Red"; $rbad++ }
}
foreach ($k in $CORE.Keys) {
  $dev = ((Adb @("shell",("md5sum {0} 2>/dev/null" -f $k))) -split "\s+")[0]
  $want = (Md5p (Join-Path $PayloadDir $CORE[$k]))
  if ($dev -ne $want) { Log ("  [回读不一致] " + $k) "Red"; $rbad++ }
}
$imeiAfter = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Log ("刷入后 IMEI：" + $imeiAfter) "Yellow"
if ($imeiAfter -ne $imeiBefore) { Log "IMEI 发生变化！请立即停止并检查" "Red"; $rbad++ }
$dcAns = Read-Host "是否执行去控（NV / hosts / 升级程序 / 停远程管理）？去过控的设备无需重复执行 [y/N]"
$doDecontrol = $dcAns.Trim() -match '^(y|yes)$'
if ($doDecontrol) {
# 去控：停止原厂远程管理代理（不删除程序文件）
foreach ($p in $VENDOR) { Adb @("shell",("if [ -f {0} ]; then rm -f {0}; fi" -f $p)) | Out-Null }
Adb @("shell","killall -9 zte_dm cwmpd ztedm_timer zte_log_agent smsfwd sms_monitor 2>/dev/null; sync") | Out-Null
Log "  已停止远程管理代理（zte_dm / cwmpd / ztedm_timer / zte_log_agent，保留文件）" "Green"
} else {
  Log "已跳过去控（去过控的设备无需重复执行）" "Yellow"
}
# 清理美化包历史遗留（.off 副本 / 测试 CGI / 0 字节占位）
Adb @("shell","rm -f /bin/cwmpd.off /bin/zte_dm.off /bin/zte_log_agent.off /bin/ztedm_timer.off /etc_ro/cgi-bin/test.cgi /etc_ro/cgi-bin/test2.cgi /sbin/sysstat.sh /sbin/sysstat.sh.new /sbin/sysstatd /sbin/firewall_dns_redirect.sh /sbin/lan_access_internet_drop.sh 2>/dev/null; rmdir /etc_ro/cgi-bin 2>/dev/null; true") | Out-Null
Adb @("shell","mount -o remount,ro / 2>/dev/null; sync") | Out-Null
Log "  rootfs 已恢复只读" "Green"
if ($rbad -ne 0) { Log ("回读校验失败：{0} 项不一致" -f $rbad) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
Log ("  回读校验通过：web {0} 个文件 + 4 个核心文件" -f $webItems.Count) "Green"

if ($doDecontrol) {
# [去控] 企鹅助手 SZXK 全套（不含水印）：NV + 停进程 + tc_tbf + hosts + 升级程序清理
Stage "去控：ZTE 本家优化 (SZXK)"
$dcNv = @('dm_enable=0','mqtt_enable=0','mqtt_syslog_level=0','tc_enable=0','tc_downlink=','tc_uplink=','tr069_enable=0','fota_updateMode=0','fota_version_delta_id=','fota_version_delta_url=','fota_version_name=','fota_upgrade_result_internal=')
foreach ($kv in $dcNv) { Adb @("shell",("nv set " + $kv)) | Out-Null }
Adb @("shell","nv save") | Out-Null
Adb @("shell","killall -9 zte_dm cwmpd ztedm_timer zte_log_agent zte_de ztede_timer zte_mqtt_sdk fota_Update fota_upi 2>/dev/null; sync") | Out-Null
Adb @("shell","mount -o remount,rw / 2>/dev/null") | Out-Null
$hostsCmd = 'mount -o remount,rw / 2>/dev/null; rm -f /sbin/start_update_app.sh /bin/fota_Update /bin/fota_upi /bin/miniupnp 2>/dev/null; [ -f /mnt/userdata/.hosts.bak ] || cp -f /etc/hosts /mnt/userdata/.hosts.bak 2>/dev/null; for h in mwifi.icu www.mwifi.icu zte.cn zte.com zte.com.cn www.zte.com.cn www.zte.com www.zte.cn; do grep -q " $h" /etc/hosts || echo "127.0.0.1 $h" >> /etc/hosts; done; grep -q "decontrol-rc" /etc/rc || { echo "killall -9 zte_dm cwmpd ztedm_timer zte_log_agent zte_de ztede_timer zte_mqtt_sdk 2>/dev/null" >> /etc/rc; echo "# decontrol-rc" >> /etc/rc; }; sync; mount -o remount,ro / 2>/dev/null'
Adb @("shell",$hostsCmd) | Out-Null
Log "  已执行企鹅 SZXK 全套去控（NV / hosts / 升级程序）" "Green"
}

# 安装 smsims（短信转发 / IMS）
Stage "[7/8-2] 安装 smsims 服务（短信转发 / IMS）"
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
Adb @("shell","sync; reboot") | Out-Null
Log "已发出重启，等待设备回连（最多 180 秒）..." "Cyan"
$up = $false
$dl = (Get-Date).AddSeconds(180)
while ((Get-Date) -lt $dl) {
  Start-Sleep -Seconds 3
  $devs = @(((Adb @("devices")) -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | ForEach-Object { ($_.Trim() -split "\s+")[0] })
  if ($devs -contains $SER) { $up = $true; break }
  if ($devs.Count -eq 1) {
    # 重启后 adbd 可能换了序列号，接管新号，避免死等旧号
    Log ("  设备序列号已变化：" + $SER + " -> " + $devs[0]) "Yellow"; $SER = $devs[0]; $up = $true; break
  }
}
if (-not $up) {
  Log "180 秒内 adb 未回连：拔插一次 USB 即可，后台一般 30~40 秒后可用" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  Read-Host "回车退出" | Out-Null
  exit 0
}
Log "adb 已回连，轮询 :80 / :9090（最多 90 秒）..." "Cyan"
$ready = $false; $readyAt = $false
$dl = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $dl) {
  $p = (Adb @("shell","netstat -lnt 2>/dev/null | grep -E ':(80|9090) '")) -replace "\s+"," "
  if ($p -match ":80\b") { $ready = $true }
  if ($p -match ":9090\b") { $readyAt = $true }
  if ($ready -and $readyAt) { break }
  Start-Sleep -Seconds 3
}
if ($ready) { Log "  goahead 已监听 :80" "Green" } else { Log "  90 秒内 :80 未监听，稍后刷新 / Ctrl+F5 重试" "Yellow" }
try {
  $w = (Invoke-WebRequest -Uri "http://192.168.0.1/index.html" -TimeoutSec 8 -UseBasicParsing).StatusCode
  Log ("后台 :80 -> {0}，Ctrl+F5 后顶部菜单应出现「高级设置」" -f $w) "Green"
} catch { Log "后台 :80 暂未响应，等 30 秒后刷新" "Yellow" }
if ($readyAt) { Log "AT 通道 :9090 已监听（高级设置页面可用）" "Green" }
else { Log "AT 通道 :9090 未监听：atweb 未启动，可重启后再看" "Yellow" }
$vc = ((Adb @("shell","ps | grep -c -E '[z]te_dm|[c]wmpd|[z]tedm_timer|[z]te_log_agent|[s]msfwd|[s]ms_monitor'")) -replace "\D", "")
Log ("  远程管理/原厂转发进程残留 = {0}（期望 0）" -f $vc) $(if ($vc -eq "0") { "Green" } else { "Yellow" })
Stage "刷入完成（原厂风后台）"
Log ("完整日志：" + $LOG) "Cyan"
