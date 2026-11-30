@echo off
setlocal
cd /d "%~dp0"

set "BIN="
if exist "%~dp0bin\PhysicsBench_x64.exe" if exist "%~dp0bin\pb_jolt_forge.dll" if exist "%~dp0bin\pb_jolt_stock.dll" set "BIN=%~dp0bin\PhysicsBench_x64.exe"
if not defined BIN if exist "%~dp0prebuilt\PhysicsBench_x64.exe" if exist "%~dp0prebuilt\pb_jolt_forge.dll" if exist "%~dp0prebuilt\pb_jolt_stock.dll" set "BIN=%~dp0prebuilt\PhysicsBench_x64.exe"
if not defined BIN (
    echo [Build] Neither bin\ nor prebuilt\ GUI binary found. Running build.ps1...
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1"
    if errorlevel 1 (
        echo [ERROR] Build failed. Check Visual Studio C++ Build Tools installation or set VCVARS64.
        pause
        exit /b 1
    )
    set "BIN=%~dp0bin\PhysicsBench_x64.exe"
)

echo Launching PhysicsTests 4-Engine GUI (F1=Havok2025, F2=Jolt-Forge, F3=Jolt-Stock, F4=Bullet2.76)...
if "%~1"=="" (
    "%BIN%" --engine jolt-forge --threads 4 -demo 41
) else (
    "%BIN%" %*
)
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo [ERROR] PhysicsBench_x64.exe exited with code %EXIT_CODE%.
    pause
)
endlocal & exit /b %EXIT_CODE%
