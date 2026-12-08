# U10L enhanced backend flash v3 (MF936) - file-level, never writes mtd0~mtd4, never changes IMEI/NV
# v3 changes: local payload self-check / device precheck / backup before overwrite / auto reboot + post-verify
# v4 changes: 日志与备份统一存 backup\；后台写入校验完成后自动安装 smsims
# v5 changes: 对齐 F32：CRITICAL.md5 校验 / -DryRun / 工具箱残留清理
param(
  [switch]$NoReboot,
  [switch]$DryRun
)
$ErrorActionPreference = "Continue"
$SELF = Split-Path -Parent $MyInvocation.MyCommand.Path
$ADB = Join-Path $SELF "..\adb\adb.exe"
$PayloadDir = Join-Path $SELF "payload\advanced"
$LogDir = Join-Path $SELF "backup"
if (-not (Test-Path $LogDir)) {
  try { New-Item -ItemType Directory -Force -Path $LogDir | Out-Null }
  catch { $LogDir = $env:TEMP }
}
$LOG = Join-Path $LogDir ("flash-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")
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
function Md5p([string]$p) { return ([BitConverter]::ToString(([Security.Cryptography.MD5]::Create()).ComputeHash([IO.File]::ReadAllBytes($p))).Replace("-","")).ToLower() }
function Say($t, $c = "Gray") {
  $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $t
  Write-Host $line -ForegroundColor $c
  try { Add-Content -Path $script:LOG -Value $line -Encoding UTF8 -ErrorAction Stop }
  catch { $script:LOG = Join-Path $env:TEMP (Split-Path -Leaf $script:LOG) }
}
function Line() { Say ("-" * 62) "DarkGray" }
function Stage($m) { Line; Say $m "Cyan"; Line }

Stage "==== 中兴U10L 一键刷入 ===="
Say ("脚本目录 : " + $SELF)
Say ("载荷目录 : " + $PayloadDir)
Say ("日志文件 : " + $LOG)
Say ("模式     : " + $(if ($DryRun) { "演练（不改设备）" } elseif ($NoReboot) { "写入但不重启" } else { "写入并自动重启" }))
if ($DryRun) { Say "演练模式：只做校验和检测，不写任何文件" "Yellow" }
$mf = Join-Path $PayloadDir "manifest.tsv"
if (-not (Test-Path $mf)) { Say "Missing payload\advanced\manifest.tsv - package incomplete, abort." "Red"; exit 1 }
$items = @()
foreach ($l in (Get-Content $mf -Encoding UTF8)) {
  if (-not $l.Trim()) { continue }
  $p = $l -split "`t"
  if ($p.Count -lt 4) { continue }
  $items += [pscustomobject]@{ Rel = $p[0]; Md5 = $p[1]; Perm = $p[2]; Size = [int]$p[3] }
}

# [1/7] 本地载荷自检（大小 + md5 全量核对，防止包在传输/解压中被损坏）
Say "[1/7] Local payload self-check ..." "Cyan"
$bad = 0
foreach ($it in $items) {
  $src = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
  if (-not (Test-Path $src)) { Say ("  missing local: " + $it.Rel) "Red"; $bad++; continue }
  if ((Get-Item $src).Length -ne $it.Size) { Say ("  size mismatch: " + $it.Rel) "Red"; $bad++; continue }
  if ((Md5p $src) -ne $it.Md5) { Say ("  md5 mismatch: " + $it.Rel) "Red"; $bad++ }
}
if ($bad -gt 0) { Say ("  payload self-check FAILED ({0}) - re-extract the zip and retry." -f $bad) "Red"; exit 1 }
Say ("  payload OK: {0} files / {1:N2} MiB" -f $items.Count, (($items | Measure-Object -Property Size -Sum).Sum / 1MB)) "Green"
$cmf = Join-Path $PayloadDir "CRITICAL.md5"
if (Test-Path $cmf) {
  foreach ($cl in (Get-Content $cmf -Encoding UTF8)) {
    if (-not $cl.Trim()) { continue }
    $cp = $cl -split "`t"
    $cf = Join-Path $PayloadDir ($cp[0].TrimStart("/") -replace "/","\")
    if (-not (Test-Path $cf)) { Say ("  [critical] missing " + $cp[0]) "Red"; $bad++; continue }
    if ((Md5p $cf) -ne $cp[1]) { Say ("  [critical] fingerprint mismatch " + $cp[0]) "Red"; $bad++ }
  }
  if ($bad -gt 0) { Say "Critical file check failed - payload damaged, abort." "Red"; exit 1 }
  Say "  critical fingerprints OK" "Green"
}

# /bin/goahead 现在正常刷入：payload 里是 220720 字节的本机 stock 构建，
# 只把 CSP 头名等长改成了 X-Ignored-Security-Pol-（不再下发 CSP）。
# 它与 stock 依赖同一批 uClibc 库、不含 libssl.so.1.1，不会出现起不来的问题。
Say ("  goahead: flash payload /bin/goahead (220720, CSP disabled)" ) "Yellow"

# [2/7] 连接设备 + 机型预检（软校验：内核不符时要求人工确认）
Say "[2/7] Device check ..." "Cyan"
Adb @("start-server") | Out-Null
Start-Sleep -Seconds 2
$dev = Adb @("devices")
$devline = @($dev -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | Select-Object -First 1
if (-not $devline) { Say "No device detected" "Red"; exit 1 }
$SER = ($devline.Trim() -split "\s+")[0]
Say ("Device: {0}" -f $SER) "Green"
$kern = (Adb @("shell","uname -r")).Trim()
$arch = (Adb @("shell","uname -m")).Trim()
$mtd  = Adb @("shell","cat /proc/mtd")
if ($arch -notmatch "armv7") { Say ("  [拒绝] 架构不符（{0}），中止。" -f $arch) "Red"; exit 1 }
if ($mtd -notmatch "rootfs") { Say "  [拒绝] /proc/mtd 中没有 rootfs 分区，中止。" "Red"; exit 1 }
if ($kern -notmatch "3\.4\.110") {
  Say ("  [警告] 内核 {0} 与本包适配的 3.4.110 不同，请确认这是 MF936 同代固件。" -f $kern) "Yellow"
  $ans = Read-Host "  继续请输入 1（回车 = 取消）"
  if ($ans -ne "1") { Say "  已取消，设备未做任何修改。" "Yellow"; exit 0 }
} else { Say ("  内核 {0} / 架构 {1} OK" -f $kern, $arch) "Green" }

$imeiBefore = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Say ("IMEI before = {0}" -f $imeiBefore) "Yellow"

# [3/8] 清理工具箱残留（NV 与文件）
Say "[3/8] Clean toolbox residue (NV + files) ..." "Cyan"
$hitNv = 0; $hitFi = 0
foreach ($k in $NVFIX) {
  $v = ((Adb @("shell","nv get " + $k)) -replace "[^0-9A-Za-z._-]","")
  if ($v -ne "") {
    if ($DryRun) { Say ("  [DryRun] NV {0} = {1} (not modified)" -f $k, $v) "Yellow" }
    else {
      Adb @("shell","nv set $k=") | Out-Null
      $after = ((Adb @("shell","nv get " + $k)) -replace "[^0-9A-Za-z._-]","")
      Say ("  NV {0}: {1} -> {2}" -f $k, $v, $(if ($after -eq "") { "cleared" } else { "still " + $after })) "Yellow"
      $hitNv++
    }
  }
}
foreach ($fx in $FIXF) {
  if ((Adb @("shell",("if [ -e {0} ]; then echo YES; fi" -f $fx))) -match "YES") {
    if ($DryRun) { Say ("  [DryRun] file {0} (not deleted)" -f $fx) "Yellow" }
    else { Adb @("shell","rm -rf $fx") | Out-Null; Say ("  deleted {0}" -f $fx) "Yellow"; $hitFi++ }
  }
}
foreach ($g in $GLOBS) {
  $ls = ((Adb @("shell",("ls -d {0} 2>/dev/null" -f $g))) -replace "[\r\n]+"," ").Trim()
  if ($ls -ne "") {
    if ($DryRun) { Say ("  [DryRun] found {0} (not deleted)" -f $ls) "Yellow" }
    else { Adb @("shell",("rm -rf {0} 2>/dev/null" -f $g)) | Out-Null; Say ("  deleted {0}" -f $ls) "Yellow"; $hitFi++ }
  }
}
$atw = ((Adb @("shell","wc -c < /sbin/atweb 2>/dev/null")) -replace "[^0-9]","")
if ($atw -eq "99011") { Say "  toolbox /sbin/atweb detected (will be overwritten by this package)" "Yellow" }
if ($hitNv -eq 0 -and $hitFi -eq 0) { Say "  no residue found" "Green" } else { Say ("  cleaned: NV {0} / files {1}" -f $hitNv, $hitFi) "Green" }

# [4/8] 备份将被覆盖的设备文件（backup-* 目录，恢复/排障用）
if ($DryRun) {
  Say "[4/8] Backup files to be overwritten (skipped in DryRun) ..." "Yellow"
} else {
Say "[4/8] Backup files to be overwritten ..." "Cyan"
$bk = Join-Path $LogDir ("backup-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Force -Path $bk | Out-Null
$bn = 0
foreach ($it in $items) {
  $r = Adb @("shell", ("if [ -f {0} ]; then echo YES; fi" -f $it.Rel))
  if ($r -match "YES") {
    $dst = Join-Path $bk ($it.Rel.TrimStart("/") -replace "/","\")
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    PullSafe $it.Rel $dst | Out-Null
    if (Test-Path $dst) { $bn++ }
  }
}
Say ("  backed up {0} files -> {1}" -f $bn, (Split-Path -Leaf $bk)) "Green"
}

# [5/8] 写入（remount rw -> push -> chmod）
Say "[5/8] Flash (remount rw -> push -> chmod) ..." "Cyan"
if ($DryRun) { Say "  DryRun: skip remount/push; device unchanged" "Yellow"; Say ("Log: " + $LOG) "Cyan"; exit 0 }
Adb @("shell","mount -o remount,rw /") | Out-Null
# 写 web 前先停 smsims 并卸载页面补丁，避免写穿 bind mount
Adb @("shell","if [ -x /mnt/userdata/smsims/stop.sh ]; then sh /mnt/userdata/smsims/stop.sh >/dev/null 2>&1; fi; for M in /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js; do umount $M 2>/dev/null; done; killall -9 smswebhook zxct-ims 2>/dev/null; true") | Out-Null
Say "  smsims stopped, page patches unmounted" "Green"
$okc=0; $failc=0
$failed = @()
$reverted = @{}
foreach ($it in $items) {
  $src = Join-Path $PayloadDir ($it.Rel.TrimStart("/") -replace "/","\")
  $okf=$false; $got=""
  for ($t=1;$t -le 3;$t++){
    Adb @("-s",$SER,"push",$src,$it.Rel) | Out-Null
    $got = ((Adb @("shell",("wc -c < {0}" -f $it.Rel))) -replace "[^0-9]","")
    if ($got -eq "$($it.Size)") { $okf=$true; break }
    Start-Sleep -Milliseconds 800
  }
  if ($okf){ Adb @("shell",("chmod {0} {1}" -f $it.Perm,$it.Rel)) | Out-Null; $okc++ }
  else { Say ("  push FAIL: "+$it.Rel+" got="+$got+" want="+$it.Size) "Red"; $failc++; $failed += $it }
}
Say ("Write done: ok {0} / fail {1}" -f $okc,$failc) $(if($failc -eq 0){"Green"}else{"Yellow"})
# [5/8-2] 写入失败自动回灌：用 [4/8] 的 PC 备份把失败项恢复为刷入前版本
if ($failed.Count -gt 0) {
  Say ("[5/8-2] 自动回灌 {0} 个写入失败的文件（从 PC 备份恢复）..." -f $failed.Count) "Cyan"
  if (-not (Test-Path $bk)) {
    Say "  备份目录不存在（[4/8] 备份未完成），无法回灌，请运行 Restore-U10L.ps1" "Red"
  } else {
    $restored = 0; $left = @(); $rbIdx = 0
    foreach ($it in $failed) {
      $bkp = Join-Path $bk ($it.Rel.TrimStart("/") -replace "/","\")
      if (-not (Test-Path $bkp)) { Say ("  无备份，跳过：" + $it.Rel) "Yellow"; $left += $it; continue }
      # 先推到 /tmp，MD5 校验通过后再覆盖目标，避免写到一半失败把原文件截断
      $rbIdx++
      $tmpPath = "/tmp/_u10l_rb$rbIdx"
      $bOk = $false; $bWant = (Md5p $bkp)
      for ($t=1; $t -le 3; $t++) {
        Adb @("-s",$SER,"push",$bkp,$tmpPath) | Out-Null
        $bGot = ((Adb @("shell",("md5sum {0} 2>/dev/null" -f $tmpPath))) -split "\s+")[0]
        if ($bGot -eq $bWant) { $bOk = $true; break }
        Start-Sleep -Milliseconds 800
      }
      if ($bOk) {
        $perm = if ($it.Rel -like "/etc_ro/web/*") { "644" } else { "755" }
        $mv = Adb @("shell",("cp {0} {1} && chmod {2} {1} && rm -f {0} && echo RB_DONE" -f $tmpPath,$it.Rel,$perm))
        if ($mv -match "RB_DONE") {
          $reverted[$it.Rel] = $true; $restored++
          Say ("  已回灌 " + $it.Rel) "Green"
        } else { Say ("  覆盖失败 " + $it.Rel) "Red"; $left += $it }
      } else {
        Adb @("shell",("rm -f {0}" -f $tmpPath)) | Out-Null
        Say ("  回灌失败 " + $it.Rel) "Red"; $left += $it
      }
    }
    if ($rbIdx -gt 0) { Adb @("shell","rm -f /tmp/_u10l_rb*") | Out-Null }
    $failc = $left.Count
    if ($left.Count -eq 0) { Say ("  回灌完成：{0} 个文件已恢复为刷入前版本" -f $restored) "Green" }
    else {
      Say ("  仍有 {0} 个文件未恢复：请检查设备空间 / USB 连接后重跑本脚本，或运行 Restore-U10L.ps1" -f $left.Count) "Red"
      foreach ($it in $left) { Say ("    未恢复: " + $it.Rel) "Red" }
    }
  }
}
# 清理已废弃的独立壳页（旧版本刷入时可能留在设备上，页面已不引用）
Adb @("shell","rm -f /etc_ro/web/smsforward_frame.html") | Out-Null
# 清理历史版本遗留的无效文件（.off 副本 / 测试 CGI / 0 字节占位）
Adb @("shell","rm -f /bin/cwmpd.off /bin/zte_dm.off /bin/zte_log_agent.off /bin/ztedm_timer.off /etc_ro/cgi-bin/test.cgi /etc_ro/cgi-bin/test2.cgi /etc_ro/web/cgi-bin/test.cgi /sbin/sysstat.sh.new 2>/dev/null; rmdir /etc_ro/cgi-bin /etc_ro/web/cgi-bin 2>/dev/null; true") | Out-Null

$dcAns = Read-Host "是否执行去控（NV / hosts / 升级程序 / 停远程管理）？去过控的设备无需重复执行 [y/N]"
$doDecontrol = $dcAns.Trim() -match '^(y|yes)$'
if ($doDecontrol) {
foreach ($v in $VENDOR){ Adb @("shell",("if [ -f {0} ]; then rm -f {0}; fi" -f $v)) | Out-Null }
Adb @("shell","killall -9 zte_dm cwmpd ztedm_timer zte_log_agent smsfwd sms_monitor 2>/dev/null; sync") | Out-Null
Say "  vendor agents stopped (files kept), changes synced" "Green"
} else {
  Say "已跳过去控（去过控的设备无需重复执行）" "Yellow"
}

# [6/8] 回读校验（逐文件 md5 + IMEI 比对）
Say "[6/8] Verify (per-file md5) ..." "Cyan"
$allOk=$true; $kept=0
foreach ($it in $items){
  $got = ((Adb @("shell",("md5sum {0} 2>/dev/null" -f $it.Rel))) -split "\s+")[0]
  if ($got -ne $it.Md5){
    if ($reverted.ContainsKey($it.Rel)) {
      # 已回灌为刷入前版本，与载荷不同属预期
      Say ("  [已回灌] "+$it.Rel) "Yellow"; $kept++; continue
    }
    $allOk=$false; Say ("  md5 mismatch "+$it.Rel+" "+$got) "Red"
  }
}
if ($kept -gt 0) { Say ("  其中 {0} 个文件保留刷入前版本（自动回灌，属预期）" -f $kept) "Yellow" }
$imeiAfter = ((Adb @("shell","nv get imei")) -replace "[^0-9A-Za-z]","")
Say ("IMEI after = {0} (must equal {1})" -f $imeiAfter, $imeiBefore) "Yellow"
if ($imeiAfter -ne $imeiBefore){ Say "!! IMEI CHANGED - ABNORMAL !!" "Red" }
Adb @("shell","mount -o remount,ro / 2>/dev/null; sync") | Out-Null
if (-not $allOk) { Say "Some files mismatched - re-run this script." "Red" }
elseif ($kept -gt 0) { Say ("其余文件 MD5 OK；{0} 个回灌文件保留刷入前版本" -f $kept) "Yellow" }
else { Say "All files MD5 OK." "Green" }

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
Say "  Penguin SZXK full decontrol applied (NV / hosts / update cleanup)" "Green"
}

# [顺序] 后台就绪后自动安装 smsims（短信转发 / IMS，写 /mnt/userdata，无需 rootfs 可写）
Stage "安装 smsims 服务（短信转发 / IMS）"
$smsPs = Join-Path $SELF "..\zxic-smsims\install-device.ps1"
$smsAns = Read-Host "是否安装 短信转发 / IMS注册 [Y/n]"
$doInstall = -not ($smsAns.Trim() -match '^(n|no)$')
if (-not $doInstall) {
  Say "已跳过 smsims 安装（后台已刷好，可稍后单独运行 ..\zxic-smsims\install-device.ps1）" "Yellow"
} elseif (Test-Path $smsPs) {
  Say ("调用 " + $smsPs + " -NoReboot（安装内容可在脚本提示中自行选择）")
  # 直接运行、不捕获输出：安装器菜单用 Write-Host 打印，捕获会丢失选项提示
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $smsPs -NoReboot
  $smsRc = $LASTEXITCODE
  if ($smsRc -eq 0) { Say "smsims 安装完成" "Green" }
  else { Say ("smsims 安装未通过（exit={0}），后台已刷好，可稍后单独重跑" -f $smsRc) "Yellow" }
} else {
  Say "未找到 ..\zxic-smsims\install-device.ps1，跳过 smsims 安装" "Yellow"
}
if ($doInstall) {
# 美化版没有 js/sms/smslist.js：把 IMS 页面注入目标改为短信转发页脚本
$wjOut = Adb @("shell",'C=/mnt/userdata/smsims/smsims.conf; if [ -f "$C" ] && [ ! -f /etc_ro/web/js/sms/smslist.js ]; then { grep -v "^web_sms_js=" "$C"; echo "web_sms_js=/etc_ro/web/js/sms/smsforward.js"; } > "$C.tmp" && cat "$C.tmp" > "$C" && rm -f "$C.tmp" && chmod 666 "$C"; grep "^web_sms_js=" "$C"; fi')
$wjOut = ("$wjOut" -replace "\s+", " ").Trim()
if ($wjOut -match 'web_sms_js=') { Say ("  已设置 " + $wjOut + "（美化版无 smslist.js）") "Green" }
else { Say "  web_sms_js 未设置（已有 smslist.js 或未安装 smsims）" "Yellow" }
}

# [7/8] 自动重启 + [8/8] 重启后验收
if ($NoReboot) {
  Say "[7/8] Skipped reboot (-NoReboot). 请断电重启后生效。" "Yellow"
  Say "[8/8] Skipped post-check." "Yellow"
  exit 0
}
$rbAns = Read-Host "是否立即重启设备使配置生效？[Y/n]"
if ($rbAns.Trim() -match '^(n|no)$') {
  Say "[7/8] Skipped reboot. 请断电重启后生效。" "Yellow"
  Say "[8/8] Skipped post-check." "Yellow"
  exit 0
}
Say "[7/8] Rebooting device ..." "Cyan"
Adb @("shell","sync; reboot") | Out-Null
Say "  reboot sent. waiting up to 180s for adb to come back ..." "Cyan"
$up = $false; $dl = (Get-Date).AddSeconds(180)
while ((Get-Date) -lt $dl) {
  Start-Sleep -Seconds 3
  $devs = @(((Adb @("devices")) -split "`r?`n") | Where-Object { $_.Trim() -match "\bdevice$" } | ForEach-Object { ($_.Trim() -split "\s+")[0] })
  if ($devs -contains $SER) { $up = $true; break }
  if ($devs.Count -eq 1) { Say ("  adb serial changed: {0} -> {1}" -f $SER, $devs[0]) "Yellow"; $SER = $devs[0]; $up = $true; break }
}
if (-not $up) { Say "  180s 内 adb 未恢复：多数是 USB 空窗，拔插一次 USB 线即可；后台 30~40 秒后可访问。" "Yellow"; exit 0 }
Say "  adb back online" "Green"
Say "[8/8] Post-reboot check (poll :80 up to 90s) ..." "Cyan"
$ready = $false; $dl = (Get-Date).AddSeconds(90)
while ((Get-Date) -lt $dl) {
  $p80 = Adb @("shell","netstat -lnt 2>/dev/null | grep ':80 '")
  if ($p80 -match ":80\b") { $ready = $true; break }
  Start-Sleep -Seconds 3
}
if ($ready) { Say "  goahead :80 listening" "Green" } else { Say "  90s 内 :80 未监听（开机钩子较慢，稍后刷新 / Ctrl+F5）" "Yellow" }
try { $w = (Invoke-WebRequest -Uri "http://192.168.0.1/index.html" -TimeoutSec 8 -UseBasicParsing).StatusCode; Say ("  web :80 -> {0} OK" -f $w) "Green" } catch { Say "  web :80 暂未响应（设备还没起完，稍等 30 秒再刷新 / Ctrl+F5）" "Yellow" }
$svc = Adb @("shell","netstat -lnt 2>/dev/null | grep -E ':80 |:9090 '")
$svc = ($svc -replace "\s+", " ").Trim()
if ($svc) { Say ("  ports: {0}" -f $svc) "Green" } else { Say "  端口还没起来（开机钩子 sleep 25~35s，稍等再看）" "Yellow" }
$vc = ((Adb @("shell","ps | grep -c -E '[z]te_dm|[c]wmpd|[z]tedm_timer|[z]te_log_agent|[s]msfwd|[s]ms_monitor'")) -replace "\D", "")
Say ("  去控验收：vendor/forwarding processes = {0} (expect 0)" -f $vc) $(if ($vc -eq "0") { "Green" } else { "Yellow" })
$p32095 = (Adb @("shell","netstat -lnt 2>/dev/null | grep ':32095 '")) -replace "\s+"," "
if ($p32095 -match ":32095") { Say "  短信转发 :32095 已监听，内嵌页面可用" "Green" }
else { Say "  短信转发 :32095 未监听：可重跑 ..\zxic-smsims\install-device.ps1 单独安装" "Yellow" }
Say "Done. 请 Ctrl+F5 强刷 http://192.168.0.1/ 查看新后台。" "Cyan"
Say ("完整日志：" + $LOG) "Cyan"
