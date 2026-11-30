@echo off
setlocal
cd /d "%~dp0"
set NODE_EXE=D:\SDK\emsdk\node\24.19.0_64bit\node.exe
if not exist "%NODE_EXE%" set NODE_EXE=node
if not exist "bin\PhysicsWebWorker_x64.exe" (
    echo [Build] PhysicsWebWorker_x64.exe not found. Running build.ps1...
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1"
    if errorlevel 1 exit /b 1
)
set PORT=%1
if "%PORT%"=="" set PORT=18140
echo Starting PhysicsTests Live 3D Web Server on http://127.0.0.1:%PORT%/
"%NODE_EXE%" "%~dp0web_server.mjs" %PORT%
