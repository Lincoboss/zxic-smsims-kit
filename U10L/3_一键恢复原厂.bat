@echo off
chcp 936 >nul
title U10L - 恢复干净原厂后台
cd /d "%~dp0"
echo ============================================================
echo   恢复U10L原厂后台（按本机 sys_files 基线还原 web/goahead/rc/脚本）
echo ============================================================
echo.
echo   说明：还原原厂后台后，会自动卸载 smsims（短信转发 / IMS，含配置）。
echo   安全说明：本操作不会修改 IMEI/IMSI/ICCID 串号。
echo   去控状态（解除锁卡限速）保留，与原厂基线一致。
echo.
echo   恢复完成后脚本会自动重启设备。
echo   备份与日志：%~dp0backup\
echo.
pause
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Restore-U10L.ps1"
set RC=%ERRORLEVEL%
echo.
echo ============================================================
echo   恢复流程结束。设备已自动重启，稍等 30~60 秒后访问 http://192.168.0.1
echo ============================================================
pause
