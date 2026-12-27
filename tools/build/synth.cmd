@echo off
setlocal
rem Run from the dependency build folder in an x64 VS 2022 developer prompt.
if not defined VCToolsRedistDir exit /b 1
set "prefix=%CD%\synth"
set "crt=%VCToolsRedistDir%x64\Microsoft.VC143.CRT"
cmake -E tar xf gcem.zip || exit /b 1
cmake -S libsndfile-1.2.2 -B snd-obj -G Ninja -DCMAKE_BUILD_TYPE=MinSizeRel ^
  "-DCMAKE_INSTALL_PREFIX=%prefix%" -DBUILD_SHARED_LIBS=ON -DENABLE_STATIC_RUNTIME=ON -DENABLE_EXTERNAL_LIBS=OFF ^
  -DENABLE_MPEG=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF || exit /b 1
cmake --build snd-obj --target install || exit /b 1
cmake -S fluidsynth-2.6.4 -B synth-obj -G Ninja -DCMAKE_BUILD_TYPE=Release ^
  -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded -DNO_GUI=1 ^
  "-DCMAKE_INSTALL_PREFIX=%prefix%" "-DCMAKE_PREFIX_PATH=%prefix%" ^
  "-DGCEM_INCLUDE_DIR=%CD%\gcem-012ae73c6d0a2cb09ffe86475f5c6fba3926e200\include" ^
  -Denable-floats=ON -Denable-signalsmith=OFF -DBUILD_SHARED_LIBS=ON -Dosal=cpp11 -Denable-libsndfile=ON -Denable-aufile=ON ^
  -Denable-sdl3=OFF -Denable-network=OFF -Denable-openmp=OFF -Denable-dsound=OFF ^
  -Denable-waveout=OFF -Denable-wasapi=OFF -Denable-winmidi=OFF -Denable-ladspa=OFF ^
  -Denable-jack=OFF -Denable-readline=OFF || exit /b 1
cmake --build synth-obj --target install || exit /b 1
copy /y "%crt%\msvcp140.dll" "%prefix%\bin\" >nul || exit /b 1
