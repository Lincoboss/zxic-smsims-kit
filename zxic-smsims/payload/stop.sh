#!/bin/sh
# 停止 smsims 全部服务
# 先发 TERM，让 zxct-ims 有机会卸载短信页面补丁；随后强杀残留
for F in /tmp/smsims.pid /tmp/zxct-ims.pid /tmp/smswebhook.daemon.pid /tmp/smswebhook.pid; do
	[ -f "$F" ] || continue
	PID=$(cat "$F" 2>/dev/null | tr -d '\r\n ')
	case "$PID" in
	''|*[!0-9]*) continue ;;
	esac
	kill "$PID" 2>/dev/null || true
done
sleep 2

# 兜底：旧版本被强杀或异常退出时可能残留 bind 挂载
# 配置了 web_sms_js（美化版指向 smsforward.js）时一并卸载
WEB_SMS_JS=$(sed -n 's/^web_sms_js=//p' /mnt/userdata/smsims/smsims.conf 2>/dev/null | head -n 1 | tr -d ' \r')
for M in /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js $WEB_SMS_JS; do
	if grep -q " $M " /proc/mounts 2>/dev/null; then
		umount "$M" 2>/dev/null || true
	fi
done

# 守护进程被强杀后可能残留子进程
ps | grep -v grep | grep '/mnt/userdata/smsims/supervisor.sh' | while read PID REST; do
	kill -9 "$PID" 2>/dev/null || true
done
ps | grep -v grep | grep '/mnt/userdata/smsims/smswebhook' | while read PID REST; do
	kill -9 "$PID" 2>/dev/null || true
done
ps | grep -v grep | grep '/mnt/userdata/smsims/zxct-ims' | while read PID REST; do
	kill -9 "$PID" 2>/dev/null || true
done

rm -f /tmp/smsims.pid /tmp/zxct-ims.pid /tmp/zxct-ims.status
rm -f /tmp/smswebhook.daemon.pid /tmp/smswebhook.pid /tmp/smswebhook.child.pid
