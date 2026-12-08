@echo off
chcp 936 >nul
title U10L - 刷入 U10L 高级后台
cd /d "%~dp0"
echo ============================================================
echo   刷入 U10L 高级后台（美化界面 + AT控制台）
echo   新增：后台右下角“眼睛”按钮 = 一键隐藏隐私信息（截图用）
echo ============================================================
echo.
echo   安全说明：本操作仅写入后台文件，不会修改 IMEI/IMSI/ICCID 串号。
echo   脚本会自动完成：本地校验、备份原文件、刷入、回读校验、安装 smsims（短信转发 / IMS，可按提示自选组件），最后一起重启。
echo.
echo   重启后开机约 30 秒，AT控制台(9090)会自动启动。
echo   备份与日志：%~dp0backup\
echo.
pause
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Flash-U10L.ps1"
set RC=%ERRORLEVEL%
echo.
echo ============================================================
echo   流程结束。设备已自动重启，稍等 30~60 秒后访问 http://192.168.0.1
echo   AT控制台：http://192.168.0.1/at.html
echo.
echo   截图分享时，记得点右下角“眼睛”按钮隐藏隐私信息。
echo   *** 请勿使用 AT控制台里的“修改IMEI”功能，会封卡！***
echo   如需恢复原厂：运行 3_一键恢复原厂.bat
echo ============================================================
pause
