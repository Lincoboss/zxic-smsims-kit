#!/bin/bash
# 在 WSL 中交叉编译 zxct-ims（F32 Pro / U10L：armv7 + uClibc）
# 用法：wsl -d Ubuntu -- bash /mnt/d/AI/Trae/workspaces/短信转发/smsims/build-ims.sh
#
# 产出通用安装包 dist/smsims：内置版/精简版二进制与随包库，安装时通过 smsims.conf 选择
#   mode=full|ims|web        完整版（转发+IMS）、仅 IMS 或仅转发
#   operators=telecom|telecom,unicom
#   sqlite=static|bundle|system  内置版（SQLite 编入）/ 随包版（自带 lib）/ 精简版（设备库）
# 同时复制到 output/zxct-ims 兼容旧用法。
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
IMS="$ROOT/src/ims"
SQLITE="$ROOT/../smswebhook/third_party/sqlite"
TC="${ZXIC_TOOLCHAIN:-$ROOT/../ref/alice-pusher-bot-zxic-main/toolchain}"
CC="$TC/host/usr/bin/arm-buildroot-linux-uclibcgnueabi-gcc"
STRIP="$TC/host/usr/bin/arm-buildroot-linux-uclibcgnueabi-strip"
BUILD="$ROOT/.build/ims"
HOSTLIB="$ROOT/.build/hostlib"
LIBS="$IMS/compat/libs"
OUT="$ROOT/output"
DIST="$ROOT/dist"

[ -x "$CC" ] || { echo "找不到工具链: $CC" >&2; exit 1; }
[ -f "$SQLITE/sqlite3.c" ] || { echo "缺少 sqlite3.c: $SQLITE" >&2; exit 1; }
[ -f "$IMS/third_party/mbedtls/library/md5.c" ] || { echo "缺少 mbedtls 源码: $IMS/third_party/mbedtls" >&2; exit 1; }

mkdir -p "$BUILD" "$HOSTLIB" "$OUT" "$DIST"
# 工具链自带 gcc 依赖的主机库缺少版本化软链，先补齐再运行
cp -f "$TC/host/usr/lib/libmpc.so.3.0.0" "$HOSTLIB/libmpc.so.3"
cp -f "$TC/host/usr/lib/libmpfr.so.4.1.3" "$HOSTLIB/libmpfr.so.4"
cp -f "$TC/host/usr/lib/libgmp.so.10.2.0" "$HOSTLIB/libgmp.so.10"
export LD_LIBRARY_PATH="$HOSTLIB:$TC/host/usr/lib:${LD_LIBRARY_PATH:-}"

COMMON="-I$IMS -I$IMS/compat -I$SQLITE -I$IMS/third_party/mbedtls/include -I$IMS/third_party/mbedtls/library -std=c99 -Os -march=armv7-a -mfloat-abi=soft -fno-tree-vectorize -ffunction-sections -fdata-sections -fno-use-linker-plugin -static-libgcc"
CRYPTO="-DMBEDTLS_CONFIG_FILE=\"zxct_mbedtls_config.h\" -DUSIM_STATE_PATH=\"/mnt/userdata/smsims/aka.state\""
if [ "${ZXIC_DEBUG:-0}" = "1" ]; then
	COMMON="$COMMON -DAT_HTTP_DEBUG -DUSIM_DEBUG"
fi
SQLITE_DEFS="-DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_OMIT_DEPRECATED -DSQLITE_DEFAULT_MEMSTATUS=0"

SOURCES="main ims_runtime ims_app operator_gate operator_plmn modem_info ims_pdn ims_pdn_interface ims_activate at_http usim ims_identity sip_message sip_identity sip_transaction ims_register ims_registration ims_challenge ims_security ims_transport ims_socket ims_digest esp_null udp6 sms_incoming sms_report sms_receipt sms_pdu sms_store sms_submit sms_api webpatch"
PKG="install.sh uninstall.sh supervisor.sh start.sh stop.sh global.sh install-device.ps1 uninstall-device.ps1 smsims.bat"

# 与运营商无关的公共目标文件只编译一次
"$CC" $COMMON $SQLITE_DEFS -c "$SQLITE/sqlite3.c" -o "$BUILD/sqlite3.o"

# 随包版 SQLite 运行库：两个精简版程序共用，安装时放到 smsims/lib/
# 目标设备是 uClibc，显式链接 libc.so.0 与 libgcc_s.so.1，避免带入工具链静态库
"$CC" -shared -fPIC -Os -march=armv7-a -mfloat-abi=soft -fno-use-linker-plugin \
	$SQLITE_DEFS -I"$SQLITE" "$SQLITE/sqlite3.c" -o "$BUILD/libsqlite.so" \
	-nodefaultlibs -L"$LIBS" -Wl,-rpath-link,"$LIBS" -Wl,-soname,libsqlite.so \
	-l:libc.so.0 -l:libgcc_s.so.1
"$STRIP" --strip-unneeded "$BUILD/libsqlite.so"
MBED=""
for module in md md5 sha1 platform_util base64 constant_time; do
	"$CC" $COMMON $CRYPTO -c "$IMS/third_party/mbedtls/library/$module.c" -o "$BUILD/mbedtls_$module.o"
	MBED="$MBED $BUILD/mbedtls_$module.o"
done

build_variant() {
	target="$1"
	mkdir -p "$target" "$BUILD/obj"
	objs=""
	for source in $SOURCES; do
		object="$BUILD/obj/$source.o"
		"$CC" $COMMON $CRYPTO -c "$IMS/$source.c" -o "$object"
		objs="$objs $object"
	done
	# 设备运行库只用于链接期解析符号，运行时仍使用设备自带的 libc/libdl
	# -nodefaultlibs：工具链 sysroot 只有静态 libc.a，必须显式用设备同款动态 libc
	# 内置版：SQLite 静态编进二进制，换机型也能跑
	"$CC" $objs "$BUILD/sqlite3.o" $MBED -fno-use-linker-plugin -fno-lto -nodefaultlibs \
		-L"$LIBS" -Wl,-rpath-link,"$LIBS" -Wl,--dynamic-linker=/lib/ld-uClibc.so.0 \
		-Wl,--no-as-needed -l:libdl.so.0 -l:libc.so.0 -Wl,--as-needed -Wl,--gc-sections \
		-lgcc -o "$target/zxct-ims"
	# 精简版：SQLite 动态链接设备 /lib/libsqlite.so，体积小（随包版共用该二进制）
	# libsqlite.so 依赖设备上的 libpthread/libgcc_s，链接期一起解析
	"$CC" $objs $MBED -fno-use-linker-plugin -fno-lto -nodefaultlibs \
		-L"$LIBS" -Wl,-rpath-link,"$LIBS" -Wl,--dynamic-linker=/lib/ld-uClibc.so.0 \
		-Wl,--no-as-needed -l:libsqlite.so -l:libpthread.so.0 -l:libgcc_s.so.1 -l:libdl.so.0 -l:libc.so.0 \
		-Wl,--as-needed -Wl,--gc-sections -lgcc -o "$target/zxct-ims-slim"
	"$STRIP" "$target/zxct-ims" "$target/zxct-ims-slim"
	cp -f "$BUILD/libsqlite.so" "$target/libsqlite.so"
	# 设备库没有 SONAME，链接器会把绝对路径写进 DT_NEEDED；
	# 改回库名，否则设备上找不到 /mnt/d/... 这个路径
	if command -v python3 >/dev/null 2>&1; then
		python3 - "$target/zxct-ims-slim" "$LIBS/libsqlite.so" <<'PY'
import sys
path, old = sys.argv[1], sys.argv[2].encode()
data = open(path, 'rb').read()
i = data.find(old)
if i >= 0:
    data = data[:i] + b'libsqlite.so' + b'\0' * (len(old) - 12) + data[i + len(old):]
    open(path, 'wb').write(data)
PY
	fi
	# 短信转发程序沿用 smswebhook 工程已构建好的 ARM 产物（内置版 + 精简版）
	cp -f "$ROOT/../smswebhook/output/smswebhook" "$target/smswebhook"
	if [ -f "$ROOT/../smswebhook/output/smswebhook-slim" ]; then
		cp -f "$ROOT/../smswebhook/output/smswebhook-slim" "$target/smswebhook-slim"
	fi
	for f in $PKG; do
		cp -f "$ROOT/$f" "$target/$f"
	done
	chmod 755 "$target/zxct-ims" "$target/zxct-ims-slim" "$target/libsqlite.so" "$target/smswebhook" "$target"/*.sh
	ls -l "$target/zxct-ims" "$target/zxct-ims-slim" "$target/libsqlite.so" "$target/smswebhook"
}

build_variant "$DIST/smsims"

cp -f "$DIST/smsims/zxct-ims" "$OUT/zxct-ims"
cp -f "$DIST/smsims/zxct-ims-slim" "$OUT/zxct-ims-slim"
cp -f "$DIST/smsims/smswebhook" "$OUT/smswebhook"
cp -f "$DIST/smsims/smswebhook-slim" "$OUT/smswebhook-slim"
cp -f "$DIST/smsims/libsqlite.so" "$OUT/libsqlite.so"
chmod 755 "$OUT/zxct-ims" "$OUT/zxct-ims-slim" "$OUT/libsqlite.so" "$OUT/smswebhook" "$OUT/smswebhook-slim"
echo "已生成通用安装包：$DIST/smsims（含内置版 / 随包版 / 精简版）"
