@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "PORT=%~1"
if "%PORT%"=="" set "PORT=18140"
set "MODE=%~2"

REM --- 1. Auto-detect Node.js (env -> repo local-runtime -> standard installs -> PATH -> EMSDK) ---
if defined NODE_EXE if not exist "!NODE_EXE!" set "NODE_EXE="
if not defined NODE_EXE if exist "%~dp0..\..\artifacts\local-runtime\node24\node.exe" for %%F in ("%~dp0..\..\artifacts\local-runtime\node24\node.exe") do set "NODE_EXE=%%~fF"
if not defined NODE_EXE if exist "%~dp0..\..\..\..\artifacts\local-runtime\node24\node.exe" for %%F in ("%~dp0..\..\..\..\artifacts\local-runtime\node24\node.exe") do set "NODE_EXE=%%~fF"
if not defined NODE_EXE if exist "%~dp0..\..\..\..\..\artifacts\local-runtime\node24\node.exe" for %%F in ("%~dp0..\..\..\..\..\artifacts\local-runtime\node24\node.exe") do set "NODE_EXE=%%~fF"
if not defined NODE_EXE if exist "!ProgramFiles!\nodejs\node.exe" set "NODE_EXE=!ProgramFiles!\nodejs\node.exe"
if not defined NODE_EXE if exist "!LOCALAPPDATA!\Programs\nodejs\node.exe" set "NODE_EXE=!LOCALAPPDATA!\Programs\nodejs\node.exe"
if not defined NODE_EXE if exist "!ProgramFiles(x86)!\nodejs\node.exe" set "NODE_EXE=!ProgramFiles(x86)!\nodejs\node.exe"
if not defined NODE_EXE if defined NVM_SYMLINK if exist "!NVM_SYMLINK!\node.exe" set "NODE_EXE=!NVM_SYMLINK!\node.exe"
if not defined NODE_EXE if exist "!USERPROFILE!\.volta\bin\node.exe" set "NODE_EXE=!USERPROFILE!\.volta\bin\node.exe"
if not defined NODE_EXE if exist "!USERPROFILE!\scoop\shims\node.exe" set "NODE_EXE=!USERPROFILE!\scoop\shims\node.exe"
if not defined NODE_EXE (
    for /f "delims=" %%N in ('where node.exe 2^>nul') do (
        if not defined NODE_EXE set "NODE_EXE=%%N"
    )
)
if not defined NODE_EXE if defined EMSDK (
    for /d %%D in ("!EMSDK!\node\*") do (
        if not defined NODE_EXE if exist "%%~D\node.exe" set "NODE_EXE=%%~D\node.exe"
    )
)
for %%E in ("C:\emsdk\node" "C:\SDK\emsdk\node" "D:\emsdk\node" "D:\SDK\emsdk\node") do (
    if not defined NODE_EXE if exist "%%~E" (
        for /d %%D in ("%%~E\*") do (
            if not defined NODE_EXE if exist "%%~D\node.exe" set "NODE_EXE=%%~D\node.exe"
        )
    )
)
if not defined NODE_EXE (
    echo [ERROR] Node.js not found.
    echo         Install Node.js 20+ from https://nodejs.org/ or set NODE_EXE=^<path-to-node.exe^>.
    pause
    exit /b 1
)

REM --- 2. Use local bin\ if built, else bundled prebuilt\; build only if neither exists ---
set "RUNTIME_DIR="
if exist "%~dp0bin\PhysicsWebWorker_x64.exe" if exist "%~dp0bin\pb_jolt_forge.dll" if exist "%~dp0bin\pb_jolt_stock.dll" set "RUNTIME_DIR=%~dp0bin"
if not defined RUNTIME_DIR if exist "%~dp0prebuilt\PhysicsWebWorker_x64.exe" if exist "%~dp0prebuilt\pb_jolt_forge.dll" if exist "%~dp0prebuilt\pb_jolt_stock.dll" set "RUNTIME_DIR=%~dp0prebuilt"
if not defined RUNTIME_DIR (
    echo [Build] Neither bin\ nor prebuilt\ worker found. Running build.ps1...
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1"
    if errorlevel 1 (
        echo [ERROR] Build failed. Check Visual Studio C++ Build Tools installation or set VCVARS64.
        pause
        exit /b 1
    )
    set "RUNTIME_DIR=%~dp0bin"
)

REM --- 3. Optional external HTTPS tunnel: Run_PhysicsTests_Web.bat 18140 tunnel ---
if /i "%MODE%"=="tunnel" call :LaunchTunnel "%PORT%"

echo ====================================================================
echo   PlayForge PhysicsTests Live 3D Web Server
echo ====================================================================
echo   Node:    !NODE_EXE!
echo   Runtime: !RUNTIME_DIR!
echo   Local:   http://127.0.0.1:%PORT%/
echo   Report:  http://127.0.0.1:%PORT%/dashboard
echo   Press Ctrl+C to stop.
echo ====================================================================
"!NODE_EXE!" "%~dp0web_server.mjs" %PORT%
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo [ERROR] Web server exited with code %EXIT_CODE%.
    pause
)
endlocal & exit /b %EXIT_CODE%

:LaunchTunnel
set "CF_EXE="
if exist "%~dp0..\..\artifacts\local-runtime\cloudflared\cloudflared.exe" for %%C in ("%~dp0..\..\artifacts\local-runtime\cloudflared\cloudflared.exe") do set "CF_EXE=%%~fC"
if not defined CF_EXE if exist "%~dp0..\..\..\..\artifacts\local-runtime\cloudflared\cloudflared.exe" for %%C in ("%~dp0..\..\..\..\artifacts\local-runtime\cloudflared\cloudflared.exe") do set "CF_EXE=%%~fC"
if not defined CF_EXE if exist "%~dp0..\..\..\..\..\artifacts\local-runtime\cloudflared\cloudflared.exe" for %%C in ("%~dp0..\..\..\..\..\artifacts\local-runtime\cloudflared\cloudflared.exe") do set "CF_EXE=%%~fC"
if not defined CF_EXE (
    for /f "delims=" %%C in ('where cloudflared.exe 2^>nul') do (
        if not defined CF_EXE set "CF_EXE=%%C"
    )
)
if defined CF_EXE (
    echo [Tunnel] Launching cloudflared HTTPS tunnel in a new window...
    start "PhysicsTests Cloudflare Tunnel" "!CF_EXE!" tunnel --url http://127.0.0.1:%~1 --no-autoupdate
) else (
    echo [WARN] cloudflared.exe not found on PATH or artifacts/local-runtime/cloudflared. Running local-only.
)
exit /b 0
