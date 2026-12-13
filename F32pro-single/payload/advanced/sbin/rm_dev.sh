#!/bin/sh

rm /dev/loop*
rm /dev/ram*
rm /dev/cpu*
rm /dev/kmsg
rm /dev/full
rm /dev/mem
rm /dev/network*
rm /dev/rfkill
rm /dev/ttyp*
rm /dev/ptyp*
rm /dev/tty


# ===== beautify: staggered start (keeps /etc/rc untouched) =====
(
  trap '' 1
  sleep 20
  if ! ps | grep -q '[s]ysstat'; then /sbin/sysstat.sh >/dev/null 2>&1 & fi
) &
(
  trap '' 1
  sleep 25
  if ! ps | grep -q '[a]tweb'; then /sbin/atweb >/dev/null 2>&1 & fi
) &
# ===== beautify: keep vendor remote-management agents dead (DM / TR-069 / log upload) =====
(
  trap '' 1
  sleep 28
  killall -9 zte_dm cwmpd ztedm_timer zte_log_agent 2>/dev/null
) &
# BEAUTIFY_NVHARD
nv set mqtt_host=baidu.com
nv set os_url=baidu.com
nv set lpa_trigger_host=baidu.com
nv set safecare_hostname=http://baidu.com
nv set safecare_mobsite=http://baidu.com
nv set tr069_func_enable=0
nv set dm_enable=0
nv set tw_fota_dm=0
nv set fota_dm_enable=0
nv set FOTA_SERVER_URL=baidu.com
nv set pwron_auto_check=0
nv set fota_updateMode=0
nv set dm_update_mode=0
nv set remo_dm_switch=0
nv set remo_dm_main_enable=0
nv set remo_mqtt_enable=0
nv set remo_mqtt_app_enable=0
nv set remo_ctiot_enable=0
nv set terminal_mgmt_enable=0
nv set aliyunthing_mode=0
