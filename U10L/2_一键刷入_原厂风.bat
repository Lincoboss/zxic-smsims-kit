@echo off
chcp 936 >nul
title U10L - 一键刷入原厂风后台 + 短信转发
cd /d "%~dp0"
echo ============================================================
echo   U10L 一键刷入「原厂风后台」+ 短信转发
echo ============================================================
echo.
echo   说明：原厂 web 界面 + 顶部一级菜单「高级设置」（桥接 :9090）
echo         + 短信菜单二级「短信转发」（位于短信设置之上），
echo         并配套写入关闭 CSP 的 goahead 与 atweb 自启脚本。
echo   安全说明：文件级写入，不擦 mtd、不改 IMEI、去控会追加 /etc/rc 持久 kill。
echo   脚本会自动完成：载荷自检、机型校验、备份、上传替换、回读校验、
echo   安装 smsims（短信转发 / IMS，可按提示自选组件），最后一起重启。
echo.
echo   备份与日志：%~dp0backup\
echo.
pause
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Flash-U10L-Stock.ps1"
set RC=%ERRORLEVEL%
echo.
echo ============================================================
echo   流程结束。请 Ctrl+F5 强刷后台查看原厂风界面。
echo   恢复原厂：运行 3_一键恢复原厂.bat
echo   美化版后台：运行 1_一键刷入_美化.bat
echo ============================================================
pause
