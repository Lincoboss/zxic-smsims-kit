@echo off
rem smsims 一键脚本：1=安装/升级，2=卸载
rem 带参数时保持原行为，直接交给安装脚本，例如：
rem   smsims.bat -Auto -Mode full
rem   smsims.bat -Auto -Mode ims -Operators telecom,unicom
rem   smsims.bat -Auto -Mode web
rem 交互安装时运营商可多选：1=电信 2=联通 3=移动 4=广电（如 1,3）
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" set "PS=powershell.exe"

if not "%~1"=="" goto install_args

echo ============================================================
echo   smsims 一键脚本
echo ============================================================
echo   1. 安装 / 升级
echo   2. 卸载
echo.
set "CH="
set /p CH=请输入 1 或 2：
if "%CH%"=="1" goto install
if "%CH%"=="2" goto uninstall
echo 无效选择。
set "RC=1"
goto done

:install
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-device.ps1"
set "RC=%ERRORLEVEL%"
goto done

:uninstall
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall-device.ps1"
set "RC=%ERRORLEVEL%"
goto done

:install_args
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-device.ps1" %*
set "RC=%ERRORLEVEL%"
goto done

:done
echo.
if not "%RC%"=="0" echo 脚本退出码：%RC%
echo 按回车键退出...
pause >nul
endlocal