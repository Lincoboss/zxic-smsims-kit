#!/bin/sh
# 卸载 smsims：支持整体卸载或只卸载其中一个组件
#   --component all|ims|web   all=全部（默认），ims=只卸载 IMS，web=只卸载短信转发
#   --purge                   同时删除转发配置文件（不适用于只卸载 IMS）
set -e

INSTALL_DIR="/mnt/userdata/smsims"
PKG_DIR="/mnt/userdata/smsims_pkg"
LEGACY_DIR="/mnt/userdata/smswebhook"
CONF_FILE="/mnt/userdata/etc_rw/smswebhook.conf"
CONFIG="$INSTALL_DIR/smsims.conf"
DEFAULT_WEB_JS="/etc_ro/web/js/sms/smslist.js"
STATUS_BAR_JS="/etc_ro/web/js/status/statusBar.js"
DEVICE_INFO_JS="/etc_ro/web/js/status/device_info.js"

COMPONENT=all
PURGE=0
while [ $# -gt 0 ]; do
	case "$1" in
	--component) COMPONENT="$2"; shift 2 ;;
	--component=*) COMPONENT="${1#--component=}"; shift ;;
	--purge) PURGE=1; shift ;;
	-h|--help)
		echo "用法: sh uninstall.sh [--component all|ims|web] [--purge]"
		exit 0
		;;
	*) shift ;;
	esac
done
case "$COMPONENT" in
all|ims|web) ;;
*) echo "错误：--component 只能是 all/ims/web" >&2; exit 1 ;;
esac

[ "$(id -u)" = "0" ] || { echo "错误：请用 root 运行" >&2; exit 1; }

# 要保留的组件并不存在时，实际等于全部卸载，避免残留 mode 和误导提示
if [ "$COMPONENT" = "web" ] && [ ! -f "$INSTALL_DIR/zxct-ims" ]; then
	echo "提示：未安装 IMS 程序，按全部卸载处理"
	COMPONENT=all
fi
if [ "$COMPONENT" = "ims" ] && [ ! -f "$INSTALL_DIR/smswebhook" ] && [ ! -d "$LEGACY_DIR" ]; then
	echo "提示：未安装短信转发程序，按全部卸载处理"
	COMPONENT=all
fi

stop_all() {
	if [ -x "$INSTALL_DIR/stop.sh" ]; then
		sh "$INSTALL_DIR/stop.sh" >/dev/null 2>&1 || true
	fi
	for PATTERN in "$INSTALL_DIR/supervisor.sh" "$INSTALL_DIR/smswebhook" "$INSTALL_DIR/zxct-ims" "$LEGACY_DIR/smswebhook"; do
		ps | grep -v grep | grep -F "$PATTERN" | while read PID REST; do
			kill "$PID" 2>/dev/null || true
		done
	done
	sleep 1
	for PATTERN in "$INSTALL_DIR/supervisor.sh" "$INSTALL_DIR/smswebhook" "$INSTALL_DIR/zxct-ims" "$LEGACY_DIR/smswebhook"; do
		ps | grep -v grep | grep -F "$PATTERN" | while read PID REST; do
			kill -9 "$PID" 2>/dev/null || true
		done
	done
}

restore_page() {
	WEB_JS=""
	if [ -f "$CONFIG" ]; then
		WEB_JS=$(grep -E '^web_(sms_)?js=' "$CONFIG" 2>/dev/null | head -n 1 | cut -d= -f2-)
	fi
	for M in "$DEFAULT_WEB_JS" "$STATUS_BAR_JS" "$DEVICE_INFO_JS" "$WEB_JS"; do
		[ -n "$M" ] || continue
		if grep -q " $M " /proc/mounts 2>/dev/null; then
			umount "$M" 2>/dev/null || true
			echo "    已卸载页面补丁挂载：$M"
		fi
	done
}

set_mode() {
	VALUE="$1"
	if [ -f "$CONFIG" ]; then
		if grep -q '^mode=' "$CONFIG"; then
			sed -i "s/^mode=.*/mode=$VALUE/" "$CONFIG"
		else
			echo "mode=$VALUE" >> "$CONFIG"
		fi
	fi
}

restore_autostart() {
	if command -v nv >/dev/null 2>&1; then
		CURRENT=$(nv get path_sh 2>/dev/null | tr -d '\r\n ')
		if [ "$CURRENT" = "$INSTALL_DIR" ] || [ "$CURRENT" = "$LEGACY_DIR" ]; then
			PREV=""
			[ -f "$INSTALL_DIR/previous_path_sh" ] && PREV=$(cat "$INSTALL_DIR/previous_path_sh" 2>/dev/null | tr -d '\r\n ')
			case "$PREV" in
			"$INSTALL_DIR"|"$INSTALL_DIR"/*|"$LEGACY_DIR"|"$LEGACY_DIR"/*) PREV="" ;;
			esac
			if [ -n "$PREV" ]; then
				nv set path_sh="$PREV" >/dev/null 2>&1 && nv save >/dev/null 2>&1 || true
				echo "    已恢复为原值：$PREV"
			else
				nv set path_sh=/sbin >/dev/null 2>&1 && nv save >/dev/null 2>&1 || true
				echo "    已恢复为默认：/sbin"
			fi
		else
			echo "    当前 path_sh=${CURRENT:-空}，无需修改"
		fi
	fi
}

echo "==> 停止服务"
stop_all

if [ "$COMPONENT" = "all" ]; then
	echo "==> 还原短信页面"
	restore_page
	echo "==> 移除 NV path_sh 自启动"
	restore_autostart
	echo "==> 删除程序目录"
	rm -rf "$INSTALL_DIR" "$PKG_DIR"
	if [ -d "$LEGACY_DIR" ]; then
		rm -rf "$LEGACY_DIR"
		echo "    已删除旧版目录：$LEGACY_DIR"
	fi
	echo "==> 清理临时文件"
	rm -rf /mnt/userdata/zxct-ims-start
	rm -f /tmp/zxct-ims.mo
	rm -f /tmp/smsims.pid /tmp/smsims.log
	rm -f /tmp/zxct-ims.pid /tmp/zxct-ims.status /tmp/zxct-ims.log
	rm -f /tmp/smswebhook.pid /tmp/smswebhook.daemon.pid /tmp/smswebhook.child.pid
	rm -f /tmp/smswebhook.log /tmp/smswebhook.stdout /tmp/smswebhook.boot.log
	if [ "$PURGE" = "1" ]; then
		echo "==> 删除配置文件"
		rm -f "$CONF_FILE" "$CONF_FILE.tmp"
		echo "已彻底卸载（含配置）"
	else
		echo "已卸载，配置文件保留：$CONF_FILE"
		echo "需要一并删除请执行: sh uninstall.sh --purge"
	fi
	echo "短信数据库 /mnt/userdata/etc_rw/sms.db 未改动。"
	exit 0
fi

if [ "$COMPONENT" = "ims" ]; then
	echo "==> 删除 IMS 程序"
	restore_page
	rm -f "$INSTALL_DIR/zxct-ims" "$INSTALL_DIR/zxct-ims-slim"
	rm -rf "$INSTALL_DIR/web"
	rm -rf /mnt/userdata/zxct-ims-start
	rm -f /tmp/zxct-ims.mo
	set_mode web
	echo "    短信转发保留，模式改为 web"
else
	echo "==> 删除短信转发程序"
	rm -f "$INSTALL_DIR/smswebhook"
	if [ -d "$LEGACY_DIR" ]; then
		rm -rf "$LEGACY_DIR"
		echo "    已删除旧版目录：$LEGACY_DIR"
	fi
	set_mode ims
	if [ "$PURGE" = "1" ]; then
		rm -f "$CONF_FILE" "$CONF_FILE.tmp"
		echo "    转发配置已删除"
	fi
	echo "    IMS 保留，模式改为 ims"
fi

if [ -x "$INSTALL_DIR/start.sh" ]; then
	echo "==> 启动保留的组件"
	sh "$INSTALL_DIR/start.sh" >/dev/null 2>&1 || true
	# 等守护进程写 PID 并挂好 HUP 忽略后再退出，避免 adb shell 结束时被一起带走
	WAIT=0
	while [ "$WAIT" -lt 5 ] && [ ! -f /tmp/smsims.pid ]; do
		sleep 1
		WAIT=$(expr "$WAIT" + 1)
	done
	sleep 2
fi
rm -rf "$PKG_DIR"
echo "短信数据库 /mnt/userdata/etc_rw/sms.db 未改动。"
echo "组件卸载完成。"
