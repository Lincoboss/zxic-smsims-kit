#!/bin/sh
# 启动 smsims 守护（已运行则直接返回）
DIR=/mnt/userdata/smsims
PIDF=/tmp/smsims.pid

supervisor_alive() {
	[ -f "$PIDF" ] || return 1
	PID=$(cat "$PIDF" 2>/dev/null | tr -d '\r\n ')
	case "$PID" in
	''|*[!0-9]*) return 1 ;;
	esac
	kill -0 "$PID" 2>/dev/null || return 1
	# 防止 PID 被其它进程复用导致误判为“已在运行”
	grep -q supervisor.sh "/proc/$PID/cmdline" 2>/dev/null
}

supervisor_alive && exit 0
"$DIR/supervisor.sh" >/dev/null 2>&1 &
exit 0
