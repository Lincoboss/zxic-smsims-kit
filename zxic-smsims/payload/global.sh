#!/bin/sh
# 开机自启钩子：固件网络脚本会 . $path_sh/global.sh
# 先把 path_sh 交回 /sbin，确保后续固件脚本始终拿到系统路径
path_sh=/sbin
# 后台拉起服务：即使启动失败或异常卡住，也不会阻塞固件启动流程
[ -x /mnt/userdata/smsims/start.sh ] && ( /mnt/userdata/smsims/start.sh >/dev/null 2>&1 & ) || true
# 最后加载原厂全局脚本，保持固件原有初始化逻辑
if [ -f /sbin/global.sh ]; then . /sbin/global.sh || true; fi
