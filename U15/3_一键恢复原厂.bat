@echo off
chcp 936 >nul
title U15 - 一键恢复原厂后台
cd /d "%~dp0"
echo ============================================================
echo   U15 一键恢复原厂后台（删除 smsims）
echo ============================================================
echo.
echo   说明：还原 /etc_ro/web 为原厂 356 个文件，并自动卸载
echo         smsims（短信转发 / IMS 均停用）。
echo   安全说明：不写 flash、不改 IMEI、不改 goahead。
echo   恢复完成后脚本会自动重启设备。
echo.
echo   日志目录：%~dp0backup\
echo.
pause
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Restore-U15.ps1"
set RC=%ERRORLEVEL%
echo.
echo ============================================================
echo   恢复流程结束，设备会自动重启，请等待 30~60 秒后访问 http://192.168.0.1
echo ============================================================
pause
