@echo off
chcp 936 >nul
title F32 Pro - 一键刷入美化高级后台 + 短信转发
cd /d "%~dp0"
echo ============================================================
echo   F32 Pro 一键刷入「美化高级后台」+ 短信转发
echo ============================================================
echo.
echo   安全说明：文件级写入，不擦 mtd、不改 IMEI、去控会追加 /etc/rc 持久 kill。
echo   脚本会自动完成：载荷自检、机型校验、清理工具箱残留、备份、
echo   写入校验、去控、安装 smsims（短信转发 / IMS，可按提示自选组件），最后一起重启。
echo.
echo   备份与日志：%~dp0backup\
echo.
pause
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Flash-F32Pro.ps1"
set RC=%ERRORLEVEL%
echo.
echo ============================================================
echo   流程结束。请 Ctrl+F5 强刷后台查看新界面。
echo   原厂风后台：运行 2_一键刷入_原厂风.bat
echo   恢复原厂：运行 3_一键恢复原厂.bat
echo ============================================================
pause
