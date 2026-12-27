@echo off
setlocal
rem Run from the build folder with the Python 3.12 Windows venv active.
if not defined VIRTUAL_ENV exit /b 1
set "source=https://files.pythonhosted.org/packages/4e/3a/8770c288c47f0b5c2a786d3c20e79f66fd245f2d42cd232d7cd5e00e83e5/numpy-2.5.5.tar.gz#sha256=5cddc243c75114ba845f01b1f87aca1572dbf7b6c2d88636ed3e1d2bccd7f1bf"
"%VIRTUAL_ENV%\Scripts\python.exe" -I -B -m pip --disable-pip-version-check wheel ^
    --no-deps --wheel-dir numpy-lite --config-settings=setup-args=-Dallow-noblas=true ^
    --config-settings=setup-args=-Dcpu-dispatch=none "%source%"
exit /b %errorlevel%
