@echo off
setlocal
rem The builder writes player_config.h in the temporary output directory.
set "vswhere=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
for /f "usebackq tokens=*" %%i in (`"%vswhere%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "vs=%%i"
if not defined vs exit /b 1
call "%vs%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
rc /nologo /fo Play.res "%~dp0Play.rc" || exit /b 1
cl /nologo /std:c++17 /EHsc /MT /O1 /utf-8 /W4 /WX /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 ^
  /I. "%~dp0Play.cpp" Play.res /Fe:Play.exe /link /SUBSYSTEM:WINDOWS /Brepro user32.lib bcrypt.lib shell32.lib advapi32.lib
exit /b %errorlevel%
