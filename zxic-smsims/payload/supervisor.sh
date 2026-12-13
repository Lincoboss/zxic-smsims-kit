#!/bin/sh
# smsims 守护进程：同时保证短信转发（smswebhook）与 IMS 收短信（zxct-ims）常驻
# 启动顺序固定为先短信转发、后 IMS，确保 IMS 新写入的短信不会被基线跳过
DIR=/mnt/userdata/smsims
CONF=/mnt/userdata/etc_rw/smswebhook.conf
CONF2=/mnt/userdata/smsims/smsims.conf
# 随包版：SQLite 3.45.1 放在安装目录 lib/，启动子进程前加入库搜索路径
if [ -f "$DIR/lib/libsqlite.so" ]; then
	LD_LIBRARY_PATH="$DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
	export LD_LIBRARY_PATH
fi
PIDF=/tmp/smsims.pid
LOG=/tmp/smsims.log
SW_DAEMON_PID=/tmp/smswebhook.daemon.pid
SW_PID=/tmp/smswebhook.pid
IMS_PID=/tmp/zxct-ims.pid

# 安装模式：full=转发+IMS，ims=仅 IMS（不启动、不依赖 smswebhook）
MODE=full
if [ -f "$CONF2" ]; then
	M=$(sed -n 's/^mode=//p' "$CONF2" 2>/dev/null | head -n 1 | tr -d ' \r\n')
	[ -n "$M" ] && MODE=$M
fi

NV=/bin/nv
[ -x "$NV" ] || NV=/sbin/nv
IP=/bin/ip
[ -x "$IP" ] || IP=/sbin/ip

LOG_MAX=65536

log() {
	# /tmp 是内存盘，日志超过 64KB 就清空重写，避免长期运行无限增长
	if [ -f "$LOG" ]; then
		SZ=$(wc -c < "$LOG" 2>/dev/null | tr -d ' \r\n')
		case "$SZ" in
		''|*[!0-9]*) ;;
		*) [ "$SZ" -gt "$LOG_MAX" ] && echo "$(date '+%Y-%m-%d %H:%M:%S') 日志超过 64KB，已清空重写" > "$LOG" ;;
		esac
	fi
	echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"
}

pid_alive() {
	[ -n "$1" ] || return 1
	kill -0 "$1" 2>/dev/null
}

file_pid_alive() {
	[ -f "$1" ] || return 1
	pid_alive "$(cat "$1" 2>/dev/null | tr -d '\r\n ')"
}

# 是否配置了任何可用的推送目标（与 smswebhook 的 has_configured_target 判定一致）
has_push_target() {
	_hpt=0
	if grep -q '^mail_enabled=1' "$CONF" 2>/dev/null &&
		grep -q '^mail_host=.' "$CONF" 2>/dev/null &&
		grep -q '^mail_from=.' "$CONF" 2>/dev/null &&
		grep -q '^mail_to=.' "$CONF" 2>/dev/null; then
		return 0
	fi
	while [ "$_hpt" -le 3 ]; do
		if grep -q "^t${_hpt}_enabled=1" "$CONF" 2>/dev/null &&
			grep -q "^t${_hpt}_webhook=." "$CONF" 2>/dev/null; then
			return 0
		fi
		_hpt=$(expr "$_hpt" + 1)
	done
	return 1
}

# 短信转发已确定转发进度：首次安装时 smswebhook 会写回 baseline_done
baseline_ready() {
	# 配置文件尚未生成说明还没有任何推送目标（smswebhook 只在首次检查后写回配置），
	# 按“无目标”处理，否则首次安装会一直卡在等待基线
	[ -f "$CONF" ] || return 0
	grep -q '^baseline_done=1' "$CONF" 2>/dev/null && return 0
	grep -q '^last_id=[1-9]' "$CONF" 2>/dev/null && return 0
	# 未配置推送目标时 smswebhook 不抓取短信，也就不存在“新短信被基线跳过”的问题，
	# 此时不必等待基线，否则首次安装（尚未配置邮箱/平台）会一直卡住不启动 IMS
	has_push_target || return 0
	return 1
}

route_ready() {
	"$IP" route 2>/dev/null | grep -q '^default'
}

advance_delay() {
	case "$1" in
	3) DELAY=6 ;;
	6) DELAY=12 ;;
	12) DELAY=24 ;;
	24) DELAY=48 ;;
	*) DELAY=60 ;;
	esac
}

# 单例：已有守护在运行就直接退出
if [ -f "$PIDF" ]; then
	OLD=$(cat "$PIDF" 2>/dev/null | tr -d '\r\n ')
	case "$OLD" in
	''|*[!0-9]*) ;;
	*)
		# 确认该 PID 仍是守护进程本身，避免 PID 复用后误判
		if pid_alive "$OLD" && grep -q supervisor.sh "/proc/$OLD/cmdline" 2>/dev/null; then
			exit 0
		fi
		;;
	esac
fi
echo $$ > "$PIDF"
trap '' HUP

WEB_DELAY=3
IMS_HOLD=0
WEB_TICKS=0
LAST_NOTE=""

while :; do
	NOW=$(date +%s)

	# ---- 短信转发（mode=ims 时完全不启动）----
	WEB_OK=0
	if [ "$MODE" = "ims" ]; then
		WEB_OK=1
	elif file_pid_alive "$SW_DAEMON_PID" && file_pid_alive "$SW_PID"; then
		WEB_OK=1
		WEB_DELAY=3
		WEB_TICKS=$(expr "$WEB_TICKS" + 1)
	elif ps 2>/dev/null | grep "/mnt/userdata/smsims/smswebhook" | grep -v grep >/dev/null; then
		# 进程还在但 PID 文件丢失：不重复启动，等它退出后再接管
		WEB_OK=1
		WEB_TICKS=$(expr "$WEB_TICKS" + 1)
	else
		log "smswebhook 未运行，${WEB_DELAY} 秒后启动"
		LAST_NOTE="web_down"
		sleep "$WEB_DELAY"
		"$DIR/smswebhook" -d -c "$CONF" >> /tmp/smswebhook.stdout 2>&1
		sleep 2
		if file_pid_alive "$SW_DAEMON_PID"; then
			WEB_OK=1
			log "smswebhook 已启动"
			WEB_DELAY=3
			WEB_TICKS=0
			LAST_NOTE=""
		else
			log "smswebhook 启动失败，${WEB_DELAY} 秒后重试"
			advance_delay "$WEB_DELAY"
			WEB_DELAY=$DELAY
		fi
	fi

	# ---- IMS 收短信（mode=web 时不启动）----
	if [ "$MODE" != "web" ]; then
	# PID 文件丢失时接管已在运行的实例，避免重复启动
	if ! file_pid_alive "$IMS_PID"; then
		REAL_PID=$(ps 2>/dev/null | grep "smsims/zxct-ims" | grep -v grep | head -n 1 | awk '{print $1}')
		case "$REAL_PID" in
		''|*[!0-9]*) ;;
		*)
			echo "$REAL_PID" > "$IMS_PID"
			log "接管已在运行的 zxct-ims (pid=$REAL_PID)"
			;;
		esac
	fi
	if file_pid_alive "$IMS_PID"; then
		:
	else
		if [ "$NOW" -lt "$IMS_HOLD" ]; then
			:
		elif [ "$WEB_OK" != "1" ]; then
			# 转发服务未就绪时先不启动 IMS，避免新短信无人转发
			if [ "$LAST_NOTE" != "wait_web" ]; then
				log "等待短信转发服务就绪后再启动 zxct-ims"
				LAST_NOTE="wait_web"
			fi
		elif [ "$MODE" = "full" ] && ! baseline_ready && [ "$WEB_TICKS" -lt 9 ]; then
			if [ "$LAST_NOTE" != "wait_baseline" ]; then
				log "等待短信转发基线就绪"
				LAST_NOTE="wait_baseline"
			fi
		elif ! route_ready; then
			if [ "$LAST_NOTE" != "wait_route" ]; then
				log "网络未就绪，等待默认路由"
				LAST_NOTE="wait_route"
			fi
		else
			log "启动 zxct-ims"
			"$NV" get admin_Password 2>/dev/null | "$DIR/zxct-ims" --daemon >> /tmp/zxct-ims.log 2>&1
			code=$?
			if [ "$code" -eq 3 ]; then
				# SIM 运营商暂不支持：不进入快速重启循环
				IMS_HOLD=$(expr "$NOW" + 600)
				log "zxct-ims: 当前 SIM 运营商不受支持，10 分钟后重试"
			elif [ "$code" -eq 1 ]; then
				# 内部通道不可用：拉长重试间隔，避免频繁重试
				IMS_HOLD=$(expr "$NOW" + 60)
				log "zxct-ims: 内部通道不可用，60 秒后重试"
			else
				# 后台进程写 PID 文件略晚于父进程返回，稍等再判定
				WAIT=0
				while [ "$WAIT" -lt 5 ] && ! file_pid_alive "$IMS_PID"; do
					sleep 1
					WAIT=$(expr "$WAIT" + 1)
				done
				if file_pid_alive "$IMS_PID"; then
					log "zxct-ims 已启动"
					LAST_NOTE=""
				else
					log "zxct-ims 启动失败(code=$code)，稍后重试"
				fi
			fi
		fi
	fi
	fi

	sleep 10
done
