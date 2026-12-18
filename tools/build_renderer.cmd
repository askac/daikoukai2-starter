@echo off
setlocal
pushd "%~dp0.." || exit /b 1
set "YMFM=third_party\ymfm\src"
where cl.exe >nul 2>&1
if errorlevel 1 (
    echo Use an x64 Native Tools Command Prompt for Visual Studio.
    exit /b 1
)
if not exist build\ mkdir build
cl.exe /nologo /std:c++17 /O2 /MT /EHsc /Brepro /I"%YMFM%" tools\ym2203_render.cpp "%YMFM%\ymfm_opn.cpp" "%YMFM%\ymfm_adpcm.cpp" "%YMFM%\ymfm_ssg.cpp" /Fo:build\ /Fe:build\ym2203-render.exe /link /Brepro
if errorlevel 1 exit /b 1
echo Built build\ym2203-render.exe
popd
