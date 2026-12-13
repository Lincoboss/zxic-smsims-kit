# ============================================================================
#  F32 Pro Single（MF936 / 内核 3.4.110 / armv7）一键刷入「原厂风后台」
#  基线：本机 sys_files + web 快照（stock\）
#  载荷：payload\stock（原厂 web 全量 + 原厂风改造 + 核心文件，逐项 MD5 自检）
#  改造内容：新增高级设置/AT 控制台/短信转发页；goahead 关闭 CSP；
#            internet.sh / rm_dev.sh 增加 atweb 自启；开启短信菜单
#  文件级写入：不擦 mtd、不改 IMEI、不写 mtd0~mtd4
#  写入校验完成后，可选调用 ..\zxic-smsims\install-device.ps1
#  日志与备份统一存放在 backup\
# ============================================================================
param(
  [switch]$NoReboot,
  [switch]$DryRun
)
$ErrorActionPreference = "Continue"
$SELF = Split-Path -Parent $MyInvocation.MyCommand.Path
$ADB = Join-Path $SELF "..\adb\adb.exe"
$PayloadDir = Join-Path $SELF "payload\stock"
$LogDir = Join-Path $SELF "backup"
if (-not (Test-Path $LogDir)) {
  try { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
  catch { $LogDir = $env:TEMP }
}
$LOG = Join-Path $LogDir ("flash-stock-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
$VENDOR = @("/bin/smsfwd","/sbin/smsfwd_start.sh","/sbin/tls_verify_set.sh","/sbin/time_sync_once.sh","/sbin/tz_detect.sh",
            "/etc_ro/web/js/sms/sms_forward.js","/etc_ro/web/tmpl/sms/sms_forward.html",
            "/mnt/userdata/smsfwd","/mnt/userdata/smsfwd.conf","/mnt/userdata/smsfwd.lastid","/mnt/userdata/smsfwd.log","/mnt/userdata/smsdb_trim")
$NVFIX = @("sim_switch","alk_sim_mode","alk_sim_select","alk_sim_current","alk_esim_lock_net",
           "alk_esim_lock_netflag","internal_card_flag","card_switching","sim_auto_switch_enable",
           "sim_current_type","fl_autoswitchsim")
$FIXF = @("/var/tiny","/mnt/userdata/var/tiny","/etc_rw/sim_esim","/etc_rw/cust_sim_esim","/etc_ro/web/web.zip")
$GLOBS = @("/mnt/userdata/alice-pusher-bot*","/mnt/userdata/strace*","/mnt/userdata/tiny*",
           "/mnt/userdata/var/tiny*","/mnt/userdata/atweb","/mnt/userdata/web.zip",
           "/sbin/alice-pusher-bot*","/sbin/strace*","/sbin/tiny*","/sbin/atpx*")

function Adb([string[]]$a) { return (& $script:ADB @a 2>&1 | Out-String) }
# adb pull 无法在含中文的本地路径下建目录：失败时改走 <项目盘>\f32single-tmp 中转
function PullSafe([string]$remote, [string]$local) {
  & $ADB pull $remote $local 2>&1 | Out-Null
  if (Test-Path $local) { return $true }
  try {
    $root = Join-Path ([IO.Path]::GetPathRoot($SELF)) "f32single-tmp"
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
# 本地把 web 载荷打成 zip（条目路径统一用 "/"）；失败返回 $null
function BuildWebZip {
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    $tmpDir = Join-Path $SELF "tmp"
    if (-not (Test-Path $tmpDir)) { New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null }
    Get-ChildItem $tmpDir -Filter "sw_web_*.zip" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    $zip = Join-Path $tmpDir ("sw_web_" + [Guid]::NewGuid().ToString("N") + ".zip")
    $zs = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
    try {
      foreach ($it in $webItems) {
        $src = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
        $entry = $it.Rel.Substring("/etc_ro/web/".Length)
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zs, $src, $entry, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
      }
    } finally { $zs.Dispose() }
    return $zip
  } catch { return $null }
}

Stage "F32 Pro Single 一键刷入「原厂风后台」  开始"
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
foreach ($it in $items) {
  $f = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
  if (-not (Test-Path $f)) { Log ("  缺失 " + $it.Rel) "Red"; $bad++; continue }
  if ((Get-Item $f).Length -ne $it.Size) { Log ("  大小不符 " + $it.Rel) "Red"; $bad++; continue }
  if ((Md5p $f) -ne $it.Md5) { Log ("  MD5 不符 " + $it.Rel) "Red"; $bad++ }
}
if ($bad -gt 0) { Log ("载荷自检失败（{0} 处），中止" -f $bad) "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
$webItems = @($items | Where-Object { $_.Rel -like "/etc_ro/web/*" })
Log ("  载荷 OK：{0} 个文件（web {1} 个）/ {2:N2} MiB" -f $items.Count, $webItems.Count, (($items | Measure-Object -Property Size -Sum).Sum / 1MB)) "Green"
$cmf = Join-Path $PayloadDir "CRITICAL.md5"
if (Test-Path $cmf) {
  foreach ($cl in (Get-Content $cmf -Encoding UTF8)) {
    if (-not $cl.Trim()) { continue }
    $cp = $cl -split "`t"
    $cf = Join-Path $PayloadDir ($cp[0].TrimStart("/") -replace "/","\")
    if (-not (Test-Path $cf)) { Log ("  [关键] 缺失 " + $cp[0]) "Red"; $bad++; continue }
    if ((Md5p $cf) -ne $cp[1]) { Log ("  [关键] 指纹不符 " + $cp[0]) "Red"; $bad++ }
  }
  if ($bad -gt 0) { Log "关键文件校验失败，载荷已损坏，中止" "Red"; Read-Host "回车退出" | Out-Null; exit 1 }
  Log "  关键文件指纹 OK" "Green"
}

# [2/8] 连接设备
Stage "[2/8] 连接设备"
if (-not (Test-Path $ADB)) { $ADB = "adb" }
$script:ADB = $ADB
Log ("使用 adb：" + $ADB)
Adb @("start-server") | Out-Null
Start-Sleep -Seconds 2
$dev = Adb @("devices")
$devline = @($dev -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | Select-Object -First 1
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
if ($mtd -notmatch "mtd5:" -or $mtd -notmatch "rootfs") {
  Log "不是本机型（/proc/mtd 没有 mtd5 rootfs），中止" "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($arch -notmatch "armv7") {
  Log ("架构 {0} 不是 armv7，中止" -f $arch) "Red"
  Read-Host "回车退出" | Out-Null; exit 1
}
if ($kern -notmatch "3\.4\.110") {
  Log ("内核 {0} 与适配版本 3.4.110 不同，确认是同代固件后再继续" -f $kern) "Yellow"
  $ans = Read-Host "确认继续请输入 1（直接回车 = 取消）"
  if ($ans -ne "1") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
}
Log "机型校验通过：mtd5 rootfs / armv7" "Green"

# [3/8-2] 根分区空间预检（防止上传途中写满）
$dfRaw = (Adb @("shell","df / 2>/dev/null | tail -1")) -replace "\s+"," "
$dfRaw = $dfRaw.Trim()
$availKb = 0
if ($dfRaw -match '\d+') {
  $cols = $dfRaw -split " "
  if ($cols.Count -ge 4 -and $cols[3] -match '^\d+$') { $availKb = [int64]$cols[3] }
}
$needKb = [int64]((($items | Measure-Object -Property Size -Sum).Sum / 1KB) * 2)
Log ("  根分区可用约 {0} KB，本次写入约需 {1} KB（含余量）" -f $availKb, $needKb)
if ($availKb -gt 0 -and $availKb -lt $needKb) {
  Log "根分区剩余空间不足，已中止（设备未做任何修改），请清理设备后重试" "Red"
  Read-Host "回车退出" | Out-Null
  exit 1
}

# [4/8] 清理工具箱残留（NV 与文件）
Stage "[4/8] 清理工具箱残留（NV 与文件）"
$hitNv = 0; $hitFi = 0
foreach ($k in $NVFIX) {
  $v = ((Adb @("shell","nv get " + $k)) -replace "[^0-9A-Za-z._-]","")
  if ($v -ne "") {
    if ($DryRun) { Log ("  [演练] NV {0} = {1}（未修改）" -f $k, $v) "Yellow" }
    else {
      Adb @("shell","nv set $k=") | Out-Null
      $after = ((Adb @("shell","nv get " + $k)) -replace "[^0-9A-Za-z._-]","")
      Log ("  NV {0}: {1} -> {2}" -f $k, $v, $(if ($after -eq "") { "已还原" } else { "仍为 " + $after })) "Yellow"
      $hitNv++
    }
  }
}
foreach ($fx in $FIXF) {
  if ((Adb @("shell",("if [ -e {0} ]; then echo YES; fi" -f $fx))) -match "YES") {
    if ($DryRun) { Log ("  [演练] 文件 {0}（未删除）" -f $fx) "Yellow" }
    else { Adb @("shell","rm -rf $fx") | Out-Null; Log ("  已删除 {0}" -f $fx) "Yellow"; $hitFi++ }
  }
}
foreach ($g in $GLOBS) {
  $ls = ((Adb @("shell",("ls -d {0} 2>/dev/null" -f $g))) -replace "[\r\n]+"," ").Trim()
  if ($ls -ne "") {
    if ($DryRun) { Log ("  [演练] 发现 {0}（未删除）" -f $ls) "Yellow" }
    else { Adb @("shell",("rm -rf {0} 2>/dev/null" -f $g)) | Out-Null; Log ("  已删除 {0}" -f $ls) "Yellow"; $hitFi++ }
  }
}
$atw = ((Adb @("shell","wc -c < /sbin/atweb 2>/dev/null")) -replace "[^0-9]","")
if ($atw -eq "99011") { Log "  检测到工具箱版 /sbin/atweb（将被本包覆盖）" "Yellow" }
if ($hitNv -eq 0 -and $hitFi -eq 0) { Log "  未发现残留" "Green" } else { Log ("  已清理：NV {0} 项 / 文件 {1} 项" -f $hitNv, $hitFi) "Green" }

# [4/8] 备份将被覆盖的文件
if ($DryRun) {
  Stage "[5/8] 备份（演练跳过）"
} else {
  Stage "[5/8] 备份将被覆盖的设备文件"
  $bk = Join-Path $LogDir ("backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
  New-Item -ItemType Directory -Force -Path $bk | Out-Null
  $bn = 0
  foreach ($it in $items) {
    if ((Adb @("shell",("if [ -f {0} ]; then echo YES; fi" -f $it.Rel))) -match "YES") {
      $dst = Join-Path $bk ($it.Rel.TrimStart("/") -replace "/","\")
      New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
      PullSafe $it.Rel $dst | Out-Null
      if (Test-Path $dst) { $bn++ }
    }
  }
  Log ("  已备份 {0} 个文件 -> {1}" -f $bn, (Split-Path -Leaf $bk)) "Green"
}

# [5/8] 写入
Stage "[6/8] 写入设备"
if ($DryRun) {
  Log "  演练结束：未 remount、未 push、未删除" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  exit 0
}
$r0 = Adb @("shell","mount -o remount,rw / 2>/dev/null; mount | grep ' / '")
Log ("  " + (($r0 -replace "\s+"," ").Trim()))
# 写 web 前先停扩展服务并卸载页面补丁，避免写穿 bind mount
Adb @("shell","killall -9 atweb sysstatd smswebhook zxct-ims 2>/dev/null; if [ -x /mnt/userdata/smsims/stop.sh ]; then sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1; fi; for M in /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js /etc_ro/web/sysstat.json; do umount $M 2>/dev/null; done; true") | Out-Null
Log "  已停止扩展服务并卸载页面补丁挂载" "Green"
# 优先整包写入：设备有 unzip 时推一个 zip 解压，失败或没有 unzip 则回退逐文件
$useZip = $false; $webZip = $null
$uz = Adb @("shell","if command -v unzip >/dev/null 2>&1 || busybox 2>&1 | grep -qw unzip; then echo UNZIP_OK; else echo UNZIP_NO; fi")
$useZip = ($uz -match "UNZIP_OK")
if ($useZip) {
  $webZip = BuildWebZip
  if (-not $webZip) { Log "  本地打包失败，退回逐文件写入" "Yellow"; $useZip = $false }
  else { Log ("  载荷已打包完成：{0:N2} MiB，开始上传整包" -f ((Get-Item $webZip).Length / 1MB)) "Green" }
}
if ($useZip) {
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
# 先卸载 /etc_ro/web 下的残留挂载（美化版的 sysstat.json tmpfs 等），否则 rm -rf 删不掉会多出文件
Adb @("shell",'grep /etc_ro/web /proc/mounts | while read d m x; do umount "$m" 2>/dev/null || umount -l "$m" 2>/dev/null; done') | Out-Null
Adb @("shell","rm -rf /etc_ro/web") | Out-Null
$still = (Adb @("shell","if [ -d /etc_ro/web ]; then echo WEB_STILL; fi")) -join ""
if ($still -match "WEB_STILL") {
  Log "  删除旧 /etc_ro/web 未彻底（可能仍有挂载），已中止，请检查挂载状态" "Red"
  if ($webZip -and (Test-Path $webZip)) { Remove-Item $webZip -Force -ErrorAction SilentlyContinue }
  Read-Host "回车退出" | Out-Null; exit 1
}
Log ("  已删除旧 /etc_ro/web（备份：" + $bk + "）") "Yellow"
if ($useZip) {
  $uzOut = Adb @("shell","mkdir -p /etc_ro/web; unzip -o -q /tmp/sw_web.zip -d /etc_ro/web 2>/dev/null || busybox unzip -o -q /tmp/sw_web.zip -d /etc_ro/web; find /etc_ro/web -type f | wc -l")
  $uzCnt = ((@($uzOut -split "`r?`n") | Where-Object { $_.Trim() -match "^\d+$" } | Select-Object -Last 1) -replace "[^0-9]","")
  if ($uzCnt -eq "$($webItems.Count)") {
    Log ("  整包写入完成：解压 {0} 个文件" -f $uzCnt) "Green"
  } else {
    Log ("  整包解压文件数不符（{0} / 期望 {1}），退回逐文件写入" -f $uzCnt, $webItems.Count) "Yellow"; $useZip = $false
  }
}
$okc = 0; $failc = 0
$failed = @()
$webOk = 0; $webFail = 0; $coreOk = 0; $coreFail = 0
foreach ($it in $items) {
  $isWeb = $it.Rel -like "/etc_ro/web/*"
  $src = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
  $okf = $false; $got = ""
  # 整包已写入的文件：只核对大小，不再重复 push
  if ($useZip -and $isWeb) {
    $got = ((Adb @("shell",("wc -c < {0} 2>/dev/null" -f $it.Rel))) -replace "[^0-9]","")
    if ($got -eq "$($it.Size)") { $okf = $true }
  }
  for ($try = 1; -not $okf -and $try -le 3; $try++) {
    Adb @("-s",$SER,"push",$src,$it.Rel) | Out-Null
    $got = ((Adb @("shell",("wc -c < {0}" -f $it.Rel))) -replace "[^0-9]","")
    if ($got -eq "$($it.Size)") { $okf = $true; break }
    Start-Sleep -Milliseconds 800
  }
  if ($okf) {
    Adb @("shell",("chmod {0} {1}" -f $it.Perm,$it.Rel)) | Out-Null
    $okc++
    if ($isWeb) { $webOk++ } else { $coreOk++ }
  } else {
    Log ("  写入失败：" + $it.Rel + " 设备=" + $got + " 期望=" + $it.Size) "Red"
    $failc++
    if ($isWeb) { $webFail++ } else { $coreFail++ }
    $failed += $it
  }
}
if ($webZip) {
  Adb @("shell","rm -f /tmp/sw_web.zip") | Out-Null
  Remove-Item $webZip -Force -ErrorAction SilentlyContinue
}
$devWeb = @(((Adb @("shell","find /etc_ro/web -type f 2>/dev/null")) -split "`r?`n") | Where-Object { $_.Trim() -ne "" }).Count
Log ("  web 上传完成：设备 {0} 个 / 本地 {1} 个（成功 {2} / 失败 {3}）" -f $devWeb, $webItems.Count, $webOk, $webFail) $(if ($webFail -eq 0) { "Green" } else { "Yellow" })
if ($devWeb -gt $webItems.Count) { Log ("  设备多出 {0} 个文件（不参与校验，按 MD5 逐项核对）" -f ($devWeb - $webItems.Count)) "Yellow" }
elseif ($devWeb -lt $webItems.Count) { Log ("  web 文件数不足（设备 {0} < 本地 {1}），上传不完整" -f $devWeb, $webItems.Count) "Red" }
Log ("  核心文件写入完成：成功 {0} / 失败 {1}" -f $coreOk, $coreFail) $(if ($coreFail -eq 0) { "Green" } else { "Yellow" })
Log ("  写入完成：成功 {0} / 失败 {1}" -f $okc, $failc) $(if ($failc -eq 0) { "Green" } else { "Yellow" })

# [6/8-2] 写入失败自动回灌：用 [5/8] 的 PC 备份把失败项恢复为刷入前版本
$reverted = @{}
if ($failed.Count -gt 0) {
  Stage ("[6/8-2] 自动回灌 {0} 个写入失败的文件（从 PC 备份恢复）" -f $failed.Count)
  if (-not (Test-Path $bk)) {
    Log "  备份目录不存在（[5/8] 备份未完成），无法回灌，请运行 Restore-F32proSingle.ps1" "Red"
  } else {
    $restored = 0; $left = @(); $rbIdx = 0
    foreach ($it in $failed) {
      $bkp = Join-Path $bk ($it.Rel.TrimStart("/") -replace "/","\")
      if (-not (Test-Path $bkp)) { Log ("  无备份，跳过：" + $it.Rel) "Yellow"; $left += $it; continue }
      $rbIdx++
      $tmpPath = "/tmp/_f32s_rb$rbIdx"
      $bOk = $false; $bWant = (Md5p $bkp)
      for ($try = 1; $try -le 3; $try++) {
        Adb @("-s",$SER,"push",$bkp,$tmpPath) | Out-Null
        $bGot = ((Adb @("shell",("md5sum {0} 2>/dev/null" -f $tmpPath))) -split "\s+")[0]
        if ($bGot -eq $bWant) { $bOk = $true; break }
        Start-Sleep -Milliseconds 800
      }
      if ($bOk) {
        $mv = Adb @("shell",("cp {0} {1} && chmod {2} {1} && rm -f {0} && echo RB_DONE" -f $tmpPath,$it.Rel,$it.Perm))
        if ($mv -match "RB_DONE") { $reverted[$it.Rel] = $true; $restored++; Log ("  已回灌 " + $it.Rel) "Green" }
        else { Log ("  覆盖失败 " + $it.Rel) "Red"; $left += $it }
      } else {
        Adb @("shell",("rm -f {0}" -f $tmpPath)) | Out-Null
        Log ("  回灌失败 " + $it.Rel) "Red"; $left += $it
      }
    }
    if ($rbIdx -gt 0) { Adb @("shell","rm -f /tmp/_f32s_rb*") | Out-Null }
    $failc = $left.Count
    if ($left.Count -eq 0) { Log ("  回灌完成：{0} 个文件已恢复为刷入前版本" -f $restored) "Green" }
    else {
      Log ("  仍有 {0} 个文件未恢复：请检查设备空间 / USB 连接后重跑本脚本，或运行 Restore-F32proSingle.ps1" -f $left.Count) "Red"
      foreach ($it in $left) { Log ("    未恢复: " + $it.Rel) "Red" }
    }
  }
}
foreach ($v in $VENDOR) { Adb @("shell",("if [ -e {0} ]; then rm -rf {0}; fi" -f $v)) | Out-Null }
Adb @("shell","rm -f /etc_ro/web/smsforward_frame.html 2>/dev/null; sync") | Out-Null
# 清理美化包新增的非原厂文件（本机型原厂无这些脚本）
Adb @("shell","rm -f /sbin/sysstat.sh /sbin/sysstat.sh.new /sbin/sysstatd /sbin/firewall_dns_redirect.sh /sbin/lan_access_internet_drop.sh /bin/cwmpd.off /bin/zte_dm.off /bin/zte_log_agent.off /bin/ztedm_timer.off /etc_ro/cgi-bin/test.cgi /etc_ro/cgi-bin/test2.cgi 2>/dev/null; rmdir /etc_ro/cgi-bin 2>/dev/null; sync") | Out-Null

# [7/8] 回读校验
Stage "[7/8] 回读校验（逐文件 MD5）"
$allOk = $true; $kept = 0
foreach ($it in $items) {
  $got = ((Adb @("shell",("md5sum {0} 2>/dev/null" -f $it.Rel))) -split "\s+")[0]
  if ($got -ne $it.Md5) {
    if ($reverted.ContainsKey($it.Rel)) {
      Log ("  [已回灌] " + $it.Rel) "Yellow"; $kept++; continue
    }
    $allOk = $false; Log ("  不一致：{0}  设备={1}" -f $it.Rel, $got) "Red"
  }
}
if ($kept -gt 0) { Log ("  其中 {0} 个文件保留刷入前版本（自动回灌，属预期）" -f $kept) "Yellow" }
if (-not $allOk) { Log "  有文件不一致，建议重跑本脚本" "Red" }
elseif ($kept -gt 0) { Log ("  上传校验通过：{0} 个文件 MD5 一致，{1} 个已回灌" -f ($items.Count - $kept), $kept) "Yellow" }
else { Log ("  上传校验通过：全部 {0} 个文件 MD5 一致" -f $items.Count) "Green" }
$imeiAfter = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Log ("刷入后 IMEI：" + $imeiAfter) "Yellow"
if ($imeiAfter -ne $imeiBefore) { Log "IMEI 发生变化！请立即停止并检查" "Red"; $allOk = $false }
Adb @("shell","mount -o remount,ro / 2>/dev/null; sync") | Out-Null
Log "  rootfs 已恢复只读" "Green"

# [去控] 可选：ZTE 本家优化（NV / hosts / 停远程管理）
$dcAns = Read-Host "是否执行去控（NV / hosts / 升级程序 / 停远程管理）？去过控的设备无需重复执行 [y/N]"
$doDecontrol = $dcAns.Trim() -match '^(y|yes)$'
if ($doDecontrol) {
  Stage "去控：ZTE 本家优化 (SZXK)"
  $dcNv = @('dm_enable=0','mqtt_enable=0','mqtt_syslog_level=0','tc_enable=0','tc_downlink=','tc_uplink=','tr069_enable=0','fota_updateMode=0','fota_version_delta_id=','fota_version_delta_url=','fota_version_name=','fota_upgrade_result_internal=')
  foreach ($kv in $dcNv) { Adb @("shell",("nv set " + $kv)) | Out-Null }
  Adb @("shell","nv save") | Out-Null
  Adb @("shell","killall -9 zte_dm cwmpd ztedm_timer zte_log_agent zte_de ztede_timer zte_mqtt_sdk fota_Update fota_upi 2>/dev/null; sync") | Out-Null
  Adb @("shell","mount -o remount,rw / 2>/dev/null") | Out-Null
  $hostsCmd = 'mount -o remount,rw / 2>/dev/null; rm -f /sbin/start_update_app.sh /bin/fota_Update /bin/fota_upi /bin/miniupnp 2>/dev/null; [ -f /mnt/userdata/.hosts.bak ] || cp -f /etc/hosts /mnt/userdata/.hosts.bak 2>/dev/null; for h in mwifi.icu www.mwifi.icu zte.cn zte.com zte.com.cn www.zte.com.cn www.zte.com www.zte.cn; do grep -q " $h" /etc/hosts || echo "127.0.0.1 $h" >> /etc/hosts; done; grep -q "decontrol-rc" /etc/rc || { echo "killall -9 zte_dm cwmpd ztedm_timer zte_log_agent zte_de ztede_timer zte_mqtt_sdk 2>/dev/null" >> /etc/rc; echo "# decontrol-rc" >> /etc/rc; }; sync; mount -o remount,ro / 2>/dev/null'
  Adb @("shell",$hostsCmd) | Out-Null
  Log "  去控已应用（NV / hosts / 升级程序清理，/etc/rc 追加持久 kill）" "Green"
} else {
  Log "已跳过去控（去过控的设备无需重复执行）" "Yellow"
}

# [7/8-2] 可选安装短信转发 / IMS
Stage "[7/8-2] 安装 smsims 服务（短信转发 / IMS）"
$smsPs = Join-Path $SELF "..\zxic-smsims\install-device.ps1"
$smsAns = Read-Host "是否安装 短信转发 / IMS注册 [Y/n]"
$doInstall = -not ($smsAns.Trim() -match '^(n|no)$')
if (-not $doInstall) {
  Log "已跳过 smsims 安装（后台已刷好，可稍后运行 ..\zxic-smsims\install-device.ps1）" "Yellow"
} elseif (Test-Path $smsPs) {
  Log ("调用 " + $smsPs + " -NoReboot")
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $smsPs -NoReboot
  $smsRc = $LASTEXITCODE
  if ($smsRc -eq 0) { Log "smsims 安装完成" "Green" }
  else { Log ("smsims 安装未通过（exit={0}），后台已刷好，可稍后单独重跑" -f $smsRc) "Yellow" }
} else {
  Log "未找到 ..\zxic-smsims\install-device.ps1，跳过" "Yellow"
}

# [8/8] 重启与验收
Stage "[8/8] 重启与验收"
if ($NoReboot) {
  Log "已跳过重启（-NoReboot），请手动重启后生效" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  exit 0
}
$rbAns = Read-Host "是否立即重启设备使配置生效？[Y/n]"
if ($rbAns.Trim() -match '^(n|no)$') {
  Log "已跳过重启：请手动重启设备后生效" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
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
    Log ("  设备序列号已变化：" + $SER + " -> " + $devs[0]) "Yellow"; $SER = $devs[0]; $up = $true; break
  }
}
if (-not $up) {
  Log "180 秒内 adb 未回连：拔插一次 USB 即可；后台一般 30~40 秒后可用" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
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
# PC 端确认后台能出页面：刚重启时 goahead 已监听但还没出页面，重试 3 次避免误报
$httpCode = 0
for ($try = 1; $try -le 3; $try++) {
  try {
    $httpCode = (Invoke-WebRequest -Uri "http://192.168.0.1/index.html" -TimeoutSec 8 -UseBasicParsing).StatusCode
    if ($httpCode -eq 200) { break }
  } catch { $httpCode = 0 }
  if ($try -lt 3) { Log ("  后台暂未响应（第 {0} 次），5 秒后重试..." -f $try) "Yellow"; Start-Sleep -Seconds 5 }
}
if ($httpCode -eq 200) { Log "后台 :80 -> 200，Ctrl+F5 后顶部菜单应出现「高级设置」" "Green" }
else { Log "后台 :80 暂未响应，等 30 秒后刷新；仍不通请检查 goahead 进程与 /etc_ro/web" "Yellow" }
if ($readyAt) { Log "AT 通道 :9090 已监听（高级设置页面可用）" "Green" }
else { Log "AT 通道 :9090 未监听：atweb 未启动，可重启后再看（或检查 /sbin/atweb）" "Yellow" }
$p32095 = (Adb @("shell","netstat -lnt 2>/dev/null | grep ':32095 '")) -replace "\s+"," "
if ($p32095 -match ":32095") { Log "  短信转发 :32095 已监听，内嵌页面可用" "Green" }
else { Log "  短信转发 :32095 未监听：可重跑 ..\zxic-smsims\install-device.ps1 单独安装" "Yellow" }
$vc = ((Adb @("shell","ps | grep -c -E '[z]te_dm|[c]wmpd|[z]tedm_timer|[z]te_log_agent|[s]msfwd|[s]ms_monitor'")) -replace "\D", "")
Log ("  远程管理/原厂转发进程残留 = {0}（期望 0）" -f $vc) $(if ($vc -eq "0") { "Green" } else { "Yellow" })
Stage "刷入完成（原厂风后台）"
Log ("完整日志：" + $LOG) "Cyan"
