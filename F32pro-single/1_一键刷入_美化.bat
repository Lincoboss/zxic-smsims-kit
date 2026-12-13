@echo off
chcp 936 >nul
title F32 Pro Single - 刷入美化版后台
cd /d "%~dp0"
echo ============================================================
echo   F32 Pro Single  一键刷入「美化版后台」
echo   - 可直接在原厂系统上刷入：载荷含 goahead / atweb / 自启脚本等核心文件
echo   - 文件级写入：不擦 mtd、不改 IMEI
echo   - 刷写期间不要拔线、不要断电
echo ============================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Flash-F32proSingle.ps1"
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo [失败] 脚本退出码 %RC%，请查看上方输出与 backup 目录日志
) else (
  echo [完成] 刷入流程结束，按脚本提示重启并 Ctrl+F5 强刷页面
)
echo.
pause
