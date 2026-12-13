@echo off
chcp 936 >nul
title F32 Pro Single - 刷入原厂风后台
cd /d "%~dp0"
echo ============================================================
echo   F32 Pro Single  一键刷入「原厂风后台」
echo   - 原厂 web 全量 + 高级设置 / AT 控制台 / 短信转发页
echo   - 文件级写入：不擦 mtd、不改 IMEI
echo   - 刷写期间不要拔线、不要断电
echo ============================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Flash-F32proSingle-Stock.ps1"
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo [失败] 脚本退出码 %RC%，请查看上方输出与 backup 目录日志
) else (
  echo ============================================================
  echo   流程结束。请 Ctrl+F5 强刷后台查看原厂风界面。
  echo   恢复原厂：运行 3_一键恢复原厂.bat
  echo   美化版后台：运行 1_一键刷入_美化.bat
  echo ============================================================
)
echo.
pause
