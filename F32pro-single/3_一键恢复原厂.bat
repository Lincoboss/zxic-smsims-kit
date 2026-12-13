@echo off
chcp 936 >nul
title F32 Pro Single - 恢复原厂后台
cd /d "%~dp0"
echo ============================================================
echo   F32 Pro Single  一键恢复原厂后台
echo   - 覆盖核心文件 + 整目录还原原厂 web
echo   - 不写 mtd0~mtd4，不改 IMEI / IMSI / ICCID
echo   - 恢复期间不要拔线、不要断电
echo ============================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Restore-F32proSingle.ps1"
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo [失败] 脚本退出码 %RC%，请查看上方输出与 backup 目录日志
) else (
  echo [完成] 恢复流程结束，设备会自动重启
)
echo.
pause
