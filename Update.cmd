@echo off
setlocal DisableDelayedExpansion
pushd "%~dp0" || exit /b 1
if not exist "app\tools\update.ps1" (
    echo Run Update.cmd from a fully extracted Windows player ZIP.
    popd
    if "%~1"=="" pause
    exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File ".\app\tools\update.ps1" %*
set "result=%errorlevel%"
popd
if "%~1"=="" pause
exit /b %result%
