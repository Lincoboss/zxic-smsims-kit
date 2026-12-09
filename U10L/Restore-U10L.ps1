# ============================================================================
#  U10L(MF936) 一键恢复原厂后台
#  基线来源：本机 sys_files 快照（stock\ 目录）
#  范围：/etc_ro/web、/bin/goahead、/etc/rc、/sbin/internet.sh、/sbin/rm_dev.sh
#  后台还原完成后，自动调用 ..\zxic-smsims\uninstall-device.ps1 卸载短信转发 / IMS
#  日志与设备文件备份统一存放在 backup\
#  不改 IMEI/IMSI/ICCID，不写 mtd0~mtd4
# ============================================================================
param(
  [switch]$NoReboot
)
$ErrorActionPreference = "Continue"
$SELF = Split-Path -Parent $MyInvocation.MyCommand.Path
$ADB = Join-Path $SELF "..\adb\adb.exe"
$StockDir = Join-Path $SELF "stock"
$WebDir = Join-Path $StockDir "web"
$LogDir = Join-Path $SELF "backup"
if (-not (Test-Path $LogDir)) {
  try { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
  catch { $LogDir = $env:TEMP }
}
$LOG = Join-Path $LogDir ("restore-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

# 设备路径 -> stock\ 下的原厂文件
$files = [ordered]@{
  "/bin/goahead"      = (Join-Path $StockDir "bin_goahead")
  "/etc/rc"           = (Join-Path $StockDir "etc_rc")
  "/sbin/internet.sh" = (Join-Path $StockDir "sbin_internet.sh")
  "/sbin/rm_dev.sh"   = (Join-Path $StockDir "sbin_rm_dev.sh")
}

function Adb([string[]]$a){ return (& $script:ADB @a 2>&1 | Out-String) }
# adb pull 无法在含中文的本地路径下建目录：失败时改走 <项目盘>\u10l-tmp 中转，再复制回目标
function PullSafe([string]$remote, [string]$local) {
  & $ADB -s $SER pull $remote $local 2>&1 | Out-Null
  if (Test-Path $local) { return $true }
  try {
    $root = Join-Path ([IO.Path]::GetPathRoot($SELF)) "u10l-tmp"
    if (-not (Test-Path $root)) { New-Item -ItemType Directory -Force -Path $root -ErrorAction Stop | Out-Null }
    Get-ChildItem $root -Directory -Filter "pull-*" -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    $stage = Join-Path $root ("pull-" + [guid]::NewGuid().ToString("N").Substring(0,8))
    & $ADB -s $SER pull $remote $stage 2>&1 | Out-Null
    if (-not (Test-Path $stage)) { return $false }
    $parent = Split-Path $local -Parent
    if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent -ErrorAction Stop | Out-Null }
    try { Move-Item $stage $local -Force -ErrorAction Stop } catch { Copy-Item $stage $local -Recurse -Force -ErrorAction SilentlyContinue; Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue }
    return (Test-Path $local)
  } catch { return $false }
}
function Md5p([string]$p){ return ([BitConverter]::ToString(([Security.Cryptography.MD5]::Create()).ComputeHash([IO.File]::ReadAllBytes($p))).Replace("-","")).ToLower() }
function Log([string]$msg, [string]$color = "Gray") {
  $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $msg
  Write-Host $line -ForegroundColor $color
  try { Add-Content -Path $script:LOG -Value $line -Encoding UTF8 -ErrorAction Stop }
  catch { $script:LOG = Join-Path $env:TEMP (Split-Path -Leaf $script:LOG) }
}
function Stage([string]$msg) {
  $bar = "=" * 62
  Log $bar "DarkGray"
  Log $msg "Cyan"
  Log $bar "DarkGray"
}

Stage "U10L 一键恢复原厂后台  开始"
Log ("脚本目录 : " + $SELF)
Log ("基线目录 : " + $StockDir)
Log ("日志文件 : " + $LOG)
Log ("模式     : " + $(if ($NoReboot) { "不自动重启" } else { "完成后自动重启" }))

# [1/8] 本地基线自检
Stage "[1/8] 本地基线自检"
if (-not (Test-Path $WebDir)) { Log "缺少 stock\web，包不完整，中止" "Red"; exit 1 }
foreach ($k in $files.Keys) {
  if (-not (Test-Path $files[$k])) { Log ("缺少基线文件：" + $files[$k]) "Red"; exit 1 }
  if ((Get-Item $files[$k]).Length -lt 1) { Log ("基线文件为空（0 字节）：" + $files[$k]) "Red"; exit 1 }
}
$webCount = @(Get-ChildItem -Path $WebDir -Recurse -File).Count
if ($webCount -lt 500) { Log ("stock\web 只有 {0} 个文件，包不完整，中止" -f $webCount) "Red"; exit 1 }
$want = @{}
foreach ($k in $files.Keys) {
  $want[$k] = (Md5p $files[$k])
  Log ("  基线 {0}  {1} 字节  {2}" -f $k, (Get-Item $files[$k]).Length, $want[$k])
}
foreach ($r in @("index.html","version")) {
  $rp = Join-Path $WebDir $r
  if ((Get-Item $rp).Length -lt 1) { Log ("基线 /etc_ro/web/{0} 为空（0 字节）" -f $r) "Red"; exit 1 }
  $want["/etc_ro/web/" + $r] = (Md5p $rp)
  Log ("  基线 /etc_ro/web/{0}  {1} 字节  {2}" -f $r, (Get-Item $rp).Length, $want["/etc_ro/web/" + $r])
}
Log ("本地基线 OK：web {0} 个文件，goahead {1} 字节" -f $webCount, (Get-Item $files["/bin/goahead"]).Length) "Green"

# [2/8] 连接设备 + 机型校验
Stage "[2/8] 连接设备与机型校验"
if (-not (Test-Path $ADB)) { $ADB = "adb" }
$script:ADB = $ADB
Log ("使用 adb：" + $ADB)
Adb @("start-server") | Out-Null
Start-Sleep -Seconds 2
$dev = Adb @("devices")
$devline = @($dev -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | Select-Object -First 1
if (-not $devline) {
  Log "未检测到设备：请开启 高级设置-调试模式 并重新插拔 USB" "Red"
  Log "恢复未执行，设备没有任何改动" "Yellow"
  Read-Host "回车退出" | Out-Null
  exit 1
}
$SER = ($devline.Trim() -split "\s+")[0]
Log ("设备号：" + $SER) "Green"
$kern = (Adb @("shell","uname -r")).Trim()
$arch = (Adb @("shell","uname -m")).Trim()
$mtd  = Adb @("shell","cat /proc/mtd")
Log ("内核：" + $kern + "   架构：" + $arch)
if ($arch -notmatch "armv7") {
  Log ("目标不是本包适配的机型（架构 {0}，需要 armv7 / MF936），已中止" -f $arch) "Red"
  Read-Host "回车退出" | Out-Null
  exit 1
}
if ($mtd -notmatch "rootfs") {
  Log "目标不是本包适配的机型（/proc/mtd 无 rootfs 分区），已中止" "Red"
  Read-Host "回车退出" | Out-Null
  exit 1
}
if ($kern -notmatch "3\.4\.110") {
  Log ("内核 {0} 与适配版本 3.4.110 不同，请确认是本机同代固件" -f $kern) "Yellow"
  $ans = Read-Host "确认继续请输入 1（直接回车 = 取消）"
  if ($ans -ne "1") { Log "已取消，设备未做任何修改" "Yellow"; Read-Host "回车退出" | Out-Null; exit 0 }
} else {
  Log "机型校验通过：armv7 / rootfs / 内核 3.4.110" "Green"
}
$imeiBefore = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Log ("恢复前 IMEI：" + $imeiBefore) "Yellow"

# [3/8] 备份设备当前将被覆盖的核心文件
Stage "[3/8] 备份设备当前文件"
$bk = Join-Path $LogDir ("backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Force -Path $bk | Out-Null
$bn = 0
foreach ($k in $files.Keys) {
  $r = Adb @("shell", ("if [ -f {0} ]; then echo YES; fi" -f $k))
  if ($r -match "YES") {
    $dst = Join-Path $bk ($k.TrimStart("/") -replace "/","\")
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    PullSafe $k $dst | Out-Null
    if (Test-Path $dst) {
      $bn++
      Log ("  已备份 {0} -> {1}  {2}" -f $k, (Split-Path -Leaf $bk), (Md5p $dst))
    }
  } else {
    Log ("  [提示] 设备上没有 {0}，跳过备份" -f $k) "Yellow"
  }
}
Log ("已备份 {0} 个文件 -> {1}" -f $bn, (Split-Path -Leaf $bk)) "Green"

# [4/8] remount rw + 停止扩展服务
Stage "[4/8] 挂载可写并停止扩展服务"
$r0 = Adb @("shell","mount -o remount,rw / 2>/dev/null; mount | grep ' / '")
Log ("  " + (($r0 -replace "\s+"," ").Trim()))
$r1 = Adb @("shell","killall -9 atweb sysstatd 2>/dev/null; echo STOPPED")
Log ("  停止 atweb / sysstatd：" + (($r1 -replace "\s+"," ").Trim()))
# smsims 运行时会把这些页面 bind mount 到 /etc_ro/web，先停服务并卸载补丁，避免还原 web 时被占用
$st = 'if [ -x /mnt/userdata/smsims/stop.sh ]; then sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1; fi; for M in /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js; do umount $M 2>/dev/null; done; killall -9 smswebhook zxct-ims 2>/dev/null; sleep 1; grep -e smslist -e statusBar -e device_info /proc/mounts; echo PATCH_DONE'
$stopOut = Adb @("shell",$st)
if ($stopOut -match "smslist|statusBar|device_info") { Log ("  页面补丁仍被挂载：" + (($stopOut -replace "\s+"," ").Trim())) "Yellow" }
else { Log "  已停止 smsims 并卸载页面补丁挂载" "Green" }

# [5/8] 上传原厂基线
Stage "[5/8] 上传原厂基线到设备"
Adb @("shell","rm -rf /etc_ro/web_new") | Out-Null
$up = Adb @("push",$WebDir,"/etc_ro/web_new")
$cnt = ((Adb @("shell","find /etc_ro/web_new -type f | wc -l")) -replace "[^0-9]","")
Log ("  web 上传完成：设备 {0} 个文件 / 本地 {1} 个" -f $cnt, $webCount)
if ($cnt -ne "$webCount") {
  Log "web 文件数不一致，上传不完整，已中止（设备未替换任何文件）" "Red"
  Read-Host "回车退出" | Out-Null
  exit 1
}
$tmpNames = @{
  "/bin/goahead"      = "/tmp/_goahead"
  "/etc/rc"           = "/tmp/_rc"
  "/sbin/internet.sh" = "/tmp/_internet.sh"
  "/sbin/rm_dev.sh"   = "/tmp/_rm_dev.sh"
}
foreach ($k in $files.Keys) {
  Adb @("push",$files[$k],$tmpNames[$k]) | Out-Null
  Log ("  上传 {0} -> {1}" -f $k, $tmpNames[$k])
}

# [6/8] 设备端替换
Stage "[6/8] 设备端替换（删除新增文件 -> 还原核心 -> 换 web）"
$devsh = @'
set -e
# 删除高级后台包新增的文件
rm -f /sbin/atweb /sbin/sysstat.sh /sbin/sysstat.sh.new /sbin/sysstatd
rm -f /sbin/firewall_dns_redirect.sh /sbin/lan_access_internet_drop.sh
rm -f /bin/cwmpd.off /bin/zte_dm.off /bin/zte_log_agent.off /bin/ztedm_timer.off
rm -f /etc_ro/cgi-bin/test.cgi /etc_ro/cgi-bin/test2.cgi
rmdir /etc_ro/cgi-bin 2>/dev/null || true
rm -f /mnt/userdata/smsdb_trim
echo DEL_EXTRA_DONE
# 还原核心文件
cp /tmp/_goahead /bin/goahead;            chmod 755 /bin/goahead
cp /tmp/_rc /etc/rc;                      chmod 755 /etc/rc
cp /tmp/_internet.sh /sbin/internet.sh;   chmod 755 /sbin/internet.sh
cp /tmp/_rm_dev.sh /sbin/rm_dev.sh;       chmod 755 /sbin/rm_dev.sh
echo CORE_RESTORED
# 保留去控：恢复原厂 /etc/rc 后补回去控持久 kill，避免恢复流程把去控配置清掉
grep -q "decontrol-rc" /etc/rc || { echo "killall -9 zte_dm cwmpd ztedm_timer zte_log_agent zte_de ztede_timer zte_mqtt_sdk 2>/dev/null" >> /etc/rc; echo "# decontrol-rc" >> /etc/rc; }
# 确保 /etc_ro/web 存在且是目录（可能被刷入脚本整目录删除，或残留为文件）
if [ -e /etc_ro/web ] && [ ! -d /etc_ro/web ]; then rm -f /etc_ro/web; fi
mkdir -p /etc_ro/web 2>/dev/null || { echo "WEB_MKDIR_FAILED"; exit 1; }
[ -f /etc_ro/web_new/index.html ] || { echo "WEB_NEW_INVALID"; exit 1; }
# 清空 web（保留 sysstat.json 挂载点）后换入原厂 web
for f in /etc_ro/web/*; do
  [ -e "$f" ] || continue
  b=$(basename "$f")
  [ "$b" = "sysstat.json" ] || rm -rf "$f"
done
cp -a /etc_ro/web_new/. /etc_ro/web/
[ -f /etc_ro/web/index.html ] || { echo "WEB_COPY_FAILED"; exit 1; }
# 统一权限：目录 755、文件 644（adb push 过来的权限不可靠）
find /etc_ro/web -type d -exec chmod 755 {} \;
find /etc_ro/web -type f -exec chmod 644 {} \;
echo WEB_PERM_DONE
rm -rf /etc_ro/web_new
rm -f /tmp/_goahead /tmp/_rc /tmp/_internet.sh /tmp/_rm_dev.sh
sync
echo RESTORE_DEV_DONE
'@
$tmp = Join-Path $env:TEMP "restore_stock_dev.sh"
[IO.File]::WriteAllText($tmp, ($devsh -replace "`r`n","`n"), (New-Object System.Text.UTF8Encoding($false)))
Adb @("push",$tmp,"/tmp/restore_stock.sh") | Out-Null
$r2 = Adb @("shell","sed -i 's/\r$//' /tmp/restore_stock.sh; sh /tmp/restore_stock.sh")
foreach ($l in @(($r2 -split "`r?`n") | Where-Object { $_.Trim() -ne "" })) {
  Log ("  设备: " + $l.Trim())
}
if ($r2 -notmatch "RESTORE_DEV_DONE") {
  Log "设备端替换失败（看上面的输出定位），可重跑本脚本" "Red"
  Read-Host "回车退出" | Out-Null
  exit 1
}

# [7/8] 回读校验
Stage "[7/8] 回读校验"
Adb @("shell","mount -o remount,ro / 2>/dev/null; sync") | Out-Null
$ls = Adb @("shell","ls -l /bin/goahead /etc/rc /sbin/internet.sh /sbin/rm_dev.sh 2>/dev/null")
foreach ($l in @(($ls -split "`r?`n") | Where-Object { $_.Trim() -ne "" })) { Log ("  权限 " + $l.Trim()) }
$bad = 0
foreach ($k in $want.Keys) {
  if ($k -eq "/etc/rc") { Log "  [跳过] /etc/rc（保留 decontrol 标记，不参与原厂校验）" "Yellow"; continue }
  $got = ((Adb @("shell",("md5sum {0} 2>/dev/null" -f $k))) -split "\s+")[0]
  if ($got -ne $want[$k]) {
    Log ("  [不一致] {0}  设备={1}  期望={2}" -f $k, $got, $want[$k]) "Red"
    $bad++
  } else {
    Log ("  [一致] {0}" -f $k) "Green"
  }
}
$imeiAfter = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Log ("恢复后 IMEI：" + $imeiAfter) "Yellow"
if ($imeiAfter -ne $imeiBefore) {
  Log ("IMEI 发生变化！恢复前 {0} / 恢复后 {1}" -f $imeiBefore, $imeiAfter) "Red"
  $bad++
}
if ($bad -ne 0) {
  Log ("校验失败：{0} 项不一致，可重跑本脚本" -f $bad) "Red"
  Read-Host "回车退出" | Out-Null
  exit 1
}
Log "校验通过：原厂后台文件已全部落盘" "Green"

# [顺序] 后台还原完成后自动卸载 smsims 服务（全部组件 + 配置 purge）
Stage "卸载 smsims 服务（短信转发 / IMS）"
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
  Log "已跳过重启（-NoReboot），请手动断电重启后生效" "Yellow"
  Log ("完整日志：" + $LOG) "Cyan"
  exit 0
}
Adb @("shell","sync; reboot") | Out-Null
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
  $p80 = (Adb @("shell","netstat -lnt 2>/dev/null | grep ':80 '")) -replace "\s+"," "
  if ($p80 -match ":80\b") { $ready = $true; break }
  Start-Sleep -Seconds 3
}
if ($ready) { Log "  goahead 已监听 :80" "Green" } else { Log "  90 秒内 :80 未监听，稍后刷新 / Ctrl+F5 重试" "Yellow" }
# 重启后 sysstat.json 已不再被 bind mount，可安全删除，做到与原厂完全一致
$sg = Adb @("shell","mount -o remount,rw / 2>/dev/null; rm -f /etc_ro/web/sysstat.json; sync; mount -o remount,ro / 2>/dev/null; [ -f /etc_ro/web/sysstat.json ] || echo GONE")
if ($sg -match "GONE") { Log "  已清理运行时残留 /etc_ro/web/sysstat.json" "Green" }
else { Log ("  残留文件未删除：" + (($sg -replace "\s+"," ").Trim())) "Yellow" }
try {
  $w = (Invoke-WebRequest -Uri "http://192.168.0.1/index.html" -TimeoutSec 8 -UseBasicParsing).StatusCode
  Log ("后台 :80 -> {0}，原厂界面已恢复，Ctrl+F5 强刷页面" -f $w) "Green"
} catch {
  Log "后台 :80 暂未响应，等 30 秒后再刷新 / Ctrl+F5" "Yellow"
}
$p32095 = (Adb @("shell","netstat -lnt 2>/dev/null | grep ':32095 '")) -replace "\s+"," "
if ($p32095 -match ":32095") { Log "短信转发 :32095 仍在监听，卸载可能未完成" "Red" }
else { Log "短信转发 :32095 已不再监听" "Green" }
Stage "恢复完成"
Log ("完整日志：" + $LOG) "Cyan"
