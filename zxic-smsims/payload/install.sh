#!/bin/sh
# smsims 安装脚本：短信转发（smswebhook）+ 中国电信 IMS 收短信（zxct-ims）
# 适用：中兴微 MF936 平台（F32 Pro / U10L 等），armv7 + uClibc
set -e

INSTALL_DIR="/mnt/userdata/smsims"
CONF_DIR="/mnt/userdata/etc_rw"
CONF_FILE="$CONF_DIR/smswebhook.conf"
CONF2="$INSTALL_DIR/smsims.conf"
OLD_DIR="/mnt/userdata/smswebhook"
DEFAULT_PORT=32095
FILES="supervisor.sh start.sh stop.sh global.sh"

NO_AUTOSTART=0
AUTOSTART_ONLY=0
for arg in "$@"; do
	case "$arg" in
	--no-autostart) NO_AUTOSTART=1 ;;
	--autostart-only) AUTOSTART_ONLY=1 ;;
	-h|--help)
		echo "用法: sh install.sh [--no-autostart | --autostart-only]"
		exit 0
		;;
	esac
done

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

# 写入 NV 开机自启；仅在允许且设备存在 path_sh 钩子时执行
enable_autostart() {
	AUTOSTART_MODE="none"
	AUTOSTART_ERROR=""
	[ "$NO_AUTOSTART" = "0" ] || return 0
	# adb shell 的 PATH 常常不含 /sbin，nv 要用绝对路径兜底
	NV_BIN=""
	if command -v nv >/dev/null 2>&1; then
		NV_BIN=$(command -v nv)
	elif [ -x /sbin/nv ]; then
		NV_BIN=/sbin/nv
	elif [ -x /usr/sbin/nv ]; then
		NV_BIN=/usr/sbin/nv
	fi
	if [ ! -f /sbin/global.sh ]; then
		AUTOSTART_ERROR="/sbin/global.sh 不存在，设备没有 path_sh 钩子"
		return 0
	fi
	if [ -z "$NV_BIN" ]; then
		AUTOSTART_ERROR="找不到 nv 命令（/sbin/nv 也不存在）"
		return 0
	fi
	if true; then
		PREV=$("$NV_BIN" get path_sh 2>/dev/null | tr -d '\r\n ')
		if [ "$PREV" = "$INSTALL_DIR" ]; then
			# 重复安装：沿用首次记录的原始值
			if [ -s "$INSTALL_DIR/previous_path_sh" ]; then
				PREV=$(cat "$INSTALL_DIR/previous_path_sh" 2>/dev/null)
			else
				PREV="/sbin"
			fi
		else
			[ -n "$PREV" ] && echo "$PREV" > "$INSTALL_DIR/previous_path_sh"
		fi
		if "$NV_BIN" set path_sh="$INSTALL_DIR" >/dev/null 2>&1 \
			&& "$NV_BIN" save >/dev/null 2>&1 \
			&& [ "$("$NV_BIN" get path_sh 2>/dev/null | tr -d '\r\n ')" = "$INSTALL_DIR" ]; then
			AUTOSTART_MODE="nv"
		else
			AUTOSTART_ERROR="nv set/nv save 执行失败或回读不一致"
			[ -n "$PREV" ] && "$NV_BIN" set path_sh="$PREV" >/dev/null 2>&1 && "$NV_BIN" save >/dev/null 2>&1 || true
		fi
	fi
}

# 仅启用开机自启：不改程序文件，供隔离测试通过后单独调用
if [ "$AUTOSTART_ONLY" = "1" ]; then
	[ -x "$INSTALL_DIR/start.sh" ] || {
		echo "错误：$INSTALL_DIR/start.sh 不存在，请先完成安装" >&2
		exit 1
	}
	enable_autostart
	if [ "$AUTOSTART_MODE" = "nv" ]; then
		echo "开机自启已启用：$INSTALL_DIR"
		exit 0
	fi
	echo "错误：无法启用开机自启：${AUTOSTART_ERROR:-未知原因}" >&2
	exit 1
fi

# 安装选项：可由安装器用环境变量传入，未传则沿用设备上已有配置
MODE=${SMSIMS_MODE:-}
OPERATORS=${SMSIMS_OPERATORS:-}
if [ -f "$CONF2" ]; then
	[ -n "$MODE" ] || MODE=$(sed -n 's/^mode=//p' "$CONF2" 2>/dev/null | head -n 1 | tr -d ' \r\n')
	[ -n "$OPERATORS" ] || OPERATORS=$(sed -n 's/^operators=//p' "$CONF2" 2>/dev/null | head -n 1 | tr -d ' \r\n')
fi
[ -n "$MODE" ] || MODE=full
[ -n "$OPERATORS" ] || OPERATORS=telecom
# 安装内容：full=转发+IMS，ims=仅 IMS，web=仅短信转发
case "$MODE" in
full|ims|web) ;;
*)
	echo "错误：mode 只能为 full、ims 或 web（当前：$MODE）" >&2
	exit 1
	;;
esac
# SQLite 方式：
#   static=内置版（SQLite 编进程序，默认）
#   bundle=随包版（精简版程序 + 安装包自带 libsqlite.so，装到 lib/ 共用）
#   system=精简版（精简版程序 + 设备 /lib/libsqlite.so）
SQLITE=${SMSIMS_SQLITE:-}
if [ -f "$CONF2" ]; then
	[ -n "$SQLITE" ] || SQLITE=$(sed -n 's/^sqlite=//p' "$CONF2" 2>/dev/null | head -n 1 | tr -d ' \r\n')
fi
[ -n "$SQLITE" ] || SQLITE=static
BUNDLE_LIB=0
case "$SQLITE" in
static)
	BIN_SRC="zxct-ims"
	WEB_SRC="smswebhook"
	;;
bundle)
	BIN_SRC="zxct-ims-slim"
	WEB_SRC="smswebhook-slim"
	BUNDLE_LIB=1
	;;
system)
	BIN_SRC="zxct-ims-slim"
	WEB_SRC="smswebhook-slim"
	;;
*)
	echo "错误：sqlite 只能为 static、bundle 或 system（当前：$SQLITE）" >&2
	exit 1
	;;
esac

CHECK_FILES="$FILES"
[ "$MODE" != "web" ] && CHECK_FILES="$CHECK_FILES $BIN_SRC"
[ "$MODE" != "ims" ] && CHECK_FILES="$CHECK_FILES $WEB_SRC"
[ "$BUNDLE_LIB" = "1" ] && CHECK_FILES="$CHECK_FILES libsqlite.so"
for f in $CHECK_FILES; do
	if [ ! -f "$SCRIPT_DIR/$f" ]; then
		echo "错误：安装包缺少 $f" >&2
		exit 1
	fi
done

if [ "$(id -u)" != "0" ]; then
	echo "错误：请用 root 运行（设备上通常是 root）" >&2
	exit 1
fi

echo "==> 停止已有服务"
if [ -x "$INSTALL_DIR/stop.sh" ]; then
	sh "$INSTALL_DIR/stop.sh" >/dev/null 2>&1 || true
fi
# 兼容旧版单独安装的 smswebhook
for F in /tmp/smswebhook.daemon.pid /tmp/smswebhook.pid /tmp/smswebhook.child.pid; do
	if [ -f "$F" ]; then
		OLD_PID=$(cat "$F" 2>/dev/null)
		[ -n "$OLD_PID" ] && kill -9 "$OLD_PID" 2>/dev/null || true
	fi
done
sleep 1
ps | grep -v grep | grep "$OLD_DIR/smswebhook" | while read PID REST; do
	kill -9 "$PID" 2>/dev/null || true
done
sleep 1
# 旧版 stop.sh 用强杀，可能残留页面补丁挂载；升级/卸载前先还原
for M in /etc_ro/web/js/sms/smslist.js /etc_ro/web/js/status/statusBar.js /etc_ro/web/js/status/device_info.js; do
	if grep -q " $M " /proc/mounts 2>/dev/null; then
		umount "$M" 2>/dev/null || true
	fi
done

echo "==> 安装目录: $INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
mkdir -p "$CONF_DIR"
# userdata 分区很小（部分机型只有 1.3 MB），临时安装包也在同一个分区。
# 用 mv 直接改名而不是 cp，避免“安装包 + 目标文件”同时占用导致空间不足。
for f in $FILES; do
	rm -f "$INSTALL_DIR/$f"
	mv -f "$SCRIPT_DIR/$f" "$INSTALL_DIR/$f" || {
		echo "错误：写入 $INSTALL_DIR/$f 失败，设备 /mnt/userdata 空间不足" >&2
		df -k /mnt/userdata >&2
		exit 1
	}
	chmod 755 "$INSTALL_DIR/$f"
done
# 主程序按所选的 SQLite 方式安装，统一命名为 zxct-ims
# 单独模式只更新自己的组件，另一个组件保留（卸载请用 uninstall.sh）
if [ "$MODE" = "ims" ] || [ "$MODE" = "full" ]; then
	rm -f "$INSTALL_DIR/zxct-ims" "$INSTALL_DIR/zxct-ims-slim"
	mv -f "$SCRIPT_DIR/$BIN_SRC" "$INSTALL_DIR/zxct-ims" || {
		echo "错误：写入 $INSTALL_DIR/zxct-ims 失败，设备 /mnt/userdata 空间不足" >&2
		df -k /mnt/userdata >&2
		exit 1
	}
	chmod 755 "$INSTALL_DIR/zxct-ims"
fi
# 短信转发统一命名为 smswebhook，动态链接版运行时用 SQLite 运行库
if [ "$MODE" != "ims" ]; then
	rm -f "$INSTALL_DIR/smswebhook"
	mv -f "$SCRIPT_DIR/$WEB_SRC" "$INSTALL_DIR/smswebhook" || {
		echo "错误：写入 $INSTALL_DIR/smswebhook 失败，设备 /mnt/userdata 空间不足" >&2
		df -k /mnt/userdata >&2
		exit 1
	}
	chmod 755 "$INSTALL_DIR/smswebhook"
fi

# 随包版：安装包自带的 SQLite 3.45.1 放到安装目录 lib/，两个程序共用；
# 其他方式删除旧目录，避免残留的库被误加载
if [ "$BUNDLE_LIB" = "1" ]; then
	mkdir -p "$INSTALL_DIR/lib"
	rm -f "$INSTALL_DIR/lib/libsqlite.so"
	mv -f "$SCRIPT_DIR/libsqlite.so" "$INSTALL_DIR/lib/libsqlite.so" || {
		echo "错误：写入 $INSTALL_DIR/lib/libsqlite.so 失败，设备 /mnt/userdata 空间不足" >&2
		df -k /mnt/userdata >&2
		exit 1
	}
	chmod 755 "$INSTALL_DIR/lib/libsqlite.so"
else
	rm -rf "$INSTALL_DIR/lib"
fi

# 定位设备短信数据库：安装器可传入 SMS_DB；否则优先常见位置，再全盘查找，最后用默认路径
DETECT_DB=""
if [ -n "${SMS_DB:-}" ]; then
	DETECT_DB="$SMS_DB"
	[ -f "$DETECT_DB" ] || echo "警告：指定的短信数据库不存在：$DETECT_DB" >&2
elif [ -f /mnt/userdata/etc_rw/sms.db ]; then
	DETECT_DB="/mnt/userdata/etc_rw/sms.db"
else
	# 只查常见挂载点；查不到交给安装器询问，不做全盘搜索
	DETECT_DB=$(find /mnt /data /var /etc /etc_rw /opt /usr/local -name sms.db 2>/dev/null | head -n 1 || true)
fi
[ -n "$DETECT_DB" ] || DETECT_DB="/mnt/userdata/etc_rw/sms.db"

echo "==> 写入配置: mode=$MODE operators=$OPERATORS sqlite=$SQLITE sms_db=$DETECT_DB"
{
	if [ -f "$CONF2" ]; then
		grep -v -E '^(mode|operators|sqlite|sms_db)=' "$CONF2" 2>/dev/null || true
	fi
	echo "mode=$MODE"
	echo "operators=$OPERATORS"
	echo "sqlite=$SQLITE"
	echo "sms_db=$DETECT_DB"
} > "$CONF2.tmp" && mv -f "$CONF2.tmp" "$CONF2"

AUTOSTART_MODE="none"
enable_autostart

echo "==> 启动服务"
"$INSTALL_DIR/start.sh"
sleep 3

PORT=$DEFAULT_PORT
if [ -f "$CONF_FILE" ]; then
	P=$(sed -n 's/^listen_port=\([0-9]*\).*/\1/p' "$CONF_FILE" | head -n 1)
	[ -n "$P" ] && PORT=$P
fi

DETECT_CAP=""
DETECT_KEEP=""
if [ "$MODE" != "ims" ]; then
echo "==> 检测设备短信参数"
if command -v nv >/dev/null 2>&1; then
	DETECT_CAP=$(nv get sms_nv_capability 2>/dev/null | tr -cd '0-9')
fi
if [ -n "$DETECT_CAP" ] && [ "$DETECT_CAP" -gt 0 ] 2>/dev/null; then
	# 页面显示“存储数”= 配置 keep_sms + 1，所以这里按 容量/2+1 得出显示值，再减 1 写入。
	# 设备的 busybox 未启用 $(( )) 运算，用 awk 计算。
	DETECT_STORE=$(awk -v c="$DETECT_CAP" 'BEGIN { print int(c / 2) + 1 }')
	DETECT_KEEP=$(awk -v s="$DETECT_STORE" 'BEGIN { print s - 1 }')
	echo "  短信容量 : $DETECT_CAP 条，存储数建议 $DETECT_STORE（保留 $DETECT_KEEP 条）"
else
	echo "  短信容量 : 未检测到，保持默认"
fi
if [ -n "$DETECT_DB" ] && [ -f "$DETECT_DB" ]; then
	echo "  数据库   : $DETECT_DB"
else
	echo "  数据库   : $DETECT_DB（文件不存在）"
fi

if [ -f "$CONF_FILE" ] && { [ -n "$DETECT_KEEP" ] || [ -n "$DETECT_DB" ]; }; then
	CHANGED=0
	if [ -n "$DETECT_KEEP" ] && grep -q '^keep_sms=' "$CONF_FILE"; then
		CUR_KEEP=$(sed -n 's/^keep_sms=//p' "$CONF_FILE" | head -n 1 | tr -d ' \r')
		# 值没变就不重写配置，避免安装时多做一次重启
		if [ "$CUR_KEEP" != "$DETECT_KEEP" ]; then
			sed "s/^keep_sms=.*/keep_sms=$DETECT_KEEP/" "$CONF_FILE" > "$CONF_FILE.tmp" \
				&& cat "$CONF_FILE.tmp" > "$CONF_FILE" && CHANGED=1
			rm -f "$CONF_FILE.tmp"
		fi
	fi
	if [ -n "$DETECT_DB" ]; then
		CUR_DB=$(sed -n 's/^sms_db=//p' "$CONF_FILE" | head -n 1 | tr -d ' \r')
		if [ "$CUR_DB" != "$DETECT_DB" ]; then
			if grep -q '^sms_db=' "$CONF_FILE"; then
				sed "s|^sms_db=.*|sms_db=$DETECT_DB|" "$CONF_FILE" > "$CONF_FILE.tmp" \
					&& cat "$CONF_FILE.tmp" > "$CONF_FILE" && CHANGED=1
				rm -f "$CONF_FILE.tmp"
			else
				echo "sms_db=$DETECT_DB" >> "$CONF_FILE" && CHANGED=1
			fi
		fi
	fi
	if [ "$CHANGED" = "1" ]; then
		echo "  已写入配置，重启服务生效"
		sh "$INSTALL_DIR/stop.sh" >/dev/null 2>&1 || true
		sleep 1
		"$INSTALL_DIR/start.sh"
		sleep 3
	fi
fi
fi

echo ""
echo "安装完成"
echo "  程序目录 : $INSTALL_DIR"
MODE_TEXT="完整版（转发 + IMS 收发）"
[ "$MODE" = "ims" ] && MODE_TEXT="仅 IMS（设备收发短信）"
[ "$MODE" = "web" ] && MODE_TEXT="仅短信转发（不启动 IMS）"
OPS_TEXT=""
for op in mobile unicom telecom broadnet; do
	case ",$OPERATORS," in
	*",$op,"*)
		case "$op" in
		telecom) LABEL="电信" ;;
		unicom) LABEL="联通" ;;
		mobile) LABEL="移动" ;;
		broadnet) LABEL="广电" ;;
		esac
		[ -n "$OPS_TEXT" ] && OPS_TEXT="$OPS_TEXT + "
		OPS_TEXT="$OPS_TEXT$LABEL"
		;;
	esac
done
[ -z "$OPS_TEXT" ] && OPS_TEXT="未选择"
echo "  安装模式 : $MODE_TEXT"
[ "$MODE" != "web" ] && echo "  运营商   : $OPS_TEXT"
[ "$MODE" != "ims" ] && echo "  配置文件 : $CONF_FILE"
[ "$MODE" != "ims" ] && echo "  访问地址 : http://设备IP:$PORT"
[ -n "$DETECT_STORE" ] && echo "  短信存储数: $DETECT_STORE（保留 $DETECT_KEEP 条，按容量 $DETECT_CAP 条自动计算）"
[ -n "$DETECT_DB" ] && echo "  短信数据库: $DETECT_DB"
case "$AUTOSTART_MODE" in
nv) echo "  开机自启 : 已写入 NV path_sh（未修改 /etc/rc）" ;;
*)
	if [ "$NO_AUTOSTART" = "1" ]; then
		echo "  开机自启 : 未启用（隔离安装，未写 NV）"
	else
		echo "  开机自启 : 未安装（本设备没有 NV path_sh 钩子机制）"
	fi
	echo "  手动启动 : $INSTALL_DIR/start.sh"
	;;
esac
if [ "$MODE" != "web" ]; then
	echo "  IMS 状态 : /tmp/zxct-ims.status（registered 表示已注册）"
fi
