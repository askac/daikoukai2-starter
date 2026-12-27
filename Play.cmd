@echo off
setlocal DisableDelayedExpansion
pushd "%~dp0" || exit /b 1
if exist "Play.exe" (
    if /i "%~1"=="-PrepareOnly" (
        start "" /wait "%~dp0Play.exe" -Check
    ) else (
        start "" "%~dp0Play.exe"
    )
    popd
    exit /b
)
if not exist "project.godot" (
    cd /d "app" || exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ".\tools\start.ps1" %*
set "result=%errorlevel%"
popd
if not "%result%"=="0" (
    echo Startup failed. Check the message above and try again.
    if "%~1"=="" pause
)
exit /b %result%
