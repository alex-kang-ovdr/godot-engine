@echo off
setlocal
set "BIN=%~dp0bin\PhysicsBench_x64.exe"
if not exist "%BIN%" (
    echo PhysicsBench_x64.exe not found. Building first...
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1"
    if errorlevel 1 exit /b 1
)
echo Launching PhysicsTests 4-Engine GUI (F1=Havok2025, F2=Jolt-Forge, F3=Jolt-Stock, F4=Bullet2.76)...
"%BIN%" --engine jolt-forge --threads 4 -demo 41
endlocal
