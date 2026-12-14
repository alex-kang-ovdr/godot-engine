@echo off
setlocal
pushd "%~dp0..\.."
set "root=%CD%"
set "out=%root%\test-results\ball-sdk"
if not exist "%out%" mkdir "%out%"
if not defined GODOT set "GODOT=D:\Tools\Godot\Godot_v4.8-stable_win64_console.exe"
if not defined VSINSTALLDIR (
  for /f "usebackq tokens=*" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSINSTALLDIR=%%i"
)
set "VSROOT=%VSINSTALLDIR%"
call "%VSROOT%\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
set /p VCVERSION=<"%VSROOT%\VC\Auxiliary\Build\Microsoft.VCToolsVersion.default.txt"
set "VC=%VSROOT%\VC\Tools\MSVC\%VCVERSION%"
set "PATH=%VC%\bin\Hostx64\x64;%PATH%"
set "INCLUDE=%VC%\include;%INCLUDE%"
set "LIB=%VC%\lib\x64;%LIB%"
pushd "%out%"
"%GODOT%" --headless --dump-gdextension-interface || exit /b 1
"%VC%\bin\Hostx64\x64\cl.exe" /nologo /std:c++17 /EHsc /utf-8 /MT /O2 /LD /I"%out%" "%~dp0extension.cpp" "%~dp0ball_simulator.cpp" /link /OUT:"%~dp0ball_simulator.windows.x86_64.dll" /IMPLIB:"%out%\ball_simulator.lib"
if errorlevel 1 exit /b 1
if not defined ZIG set "ZIG=%out%\ziglang\zig.exe"
if not exist "%ZIG%" python -m pip install --only-binary=:all: --target "%out%" ziglang==0.13.0
"%ZIG%" c++ -target wasm32-freestanding -O3 -ffp-contract=off -nostdlib -Wl,--no-entry -Wl,--export=ball_path -Wl,--export=ball_buffer -Wl,--export-memory "%~dp0ball_simulator.cpp" -o "%~dp0ball_simulator.wasm"
set "rc=%ERRORLEVEL%"
popd
popd
exit /b %rc%
