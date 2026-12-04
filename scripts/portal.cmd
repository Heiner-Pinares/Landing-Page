@echo off
setlocal

if "%~2" NEQ "" goto :usage

if /I "%~1"=="start" goto :run
if /I "%~1"=="stop" goto :run
if /I "%~1"=="restart" goto :run
if /I "%~1"=="status" goto :run
if /I "%~1"=="logs" goto :run
goto :usage

:run
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0gestionar_portal_windows.ps1" "%~1"
exit /b %ERRORLEVEL%

:usage
echo Uso:
echo   portal.cmd start
echo   portal.cmd stop
echo   portal.cmd restart
echo   portal.cmd status
echo   portal.cmd logs
exit /b 2
