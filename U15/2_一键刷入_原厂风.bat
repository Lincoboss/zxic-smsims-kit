@echo off
chcp 936 >nul
title U15 - 一键刷入原厂风后台 + 短信转发
cd /d "%~dp0"
echo ============================================================
echo   U15 一键刷入原厂风后台 + 短信转发
echo ============================================================
echo.
echo   安全说明：只替换 /etc_ro/web 后台文件，不写 flash、不改 IMEI、不改 goahead。
echo   脚本会自动完成：备份、上传替换、回读校验，并安装 短信转发 / IMS。
echo.
echo   日志目录：%~dp0backup\
echo.
pause
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Flash-U15-Stock.ps1"
set RC=%ERRORLEVEL%
echo.
echo ============================================================
echo   刷新完成后请按 Ctrl+F5 强刷后台查看新界面。
echo   如需恢复原厂后台，请运行 3_一键恢复原厂.bat
echo ============================================================
pause
