@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

REM --- Locate godot_physicstest\dist (repo SSOT first, then legacy sibling Godot-PhysicsTest\dist) ---
set "DIST_DIR="
if defined GODOT_PHYSICSTEST_DIR if exist "%GODOT_PHYSICSTEST_DIR%\dist\GodotForge.exe" set "DIST_DIR=%GODOT_PHYSICSTEST_DIR%\dist"
if not defined DIST_DIR if exist "%~dp0..\..\godot_physicstest\dist\GodotForge.exe" (
    for %%D in ("%~dp0..\..\godot_physicstest\dist") do set "DIST_DIR=%%~fD"
)
if not defined DIST_DIR if exist "%~dp0..\..\..\..\..\GoDotProjects\Godot-PhysicsTest\dist\GodotForge.exe" (
    for %%D in ("%~dp0..\..\..\..\..\GoDotProjects\Godot-PhysicsTest\dist") do set "DIST_DIR=%%~fD"
)
if not defined DIST_DIR if exist "D:\Github\GoDotProjects\Godot-PhysicsTest\dist\GodotForge.exe" (
    set "DIST_DIR=D:\Github\GoDotProjects\Godot-PhysicsTest\dist"
)
if not defined DIST_DIR (
    echo [ERROR] Could not locate Godot-PhysicsTest\dist\GodotForge.exe.
    echo         Set GODOT_PHYSICSTEST_DIR=^<path-to-Godot-PhysicsTest^> and try again.
    pause
    exit /b 1
)

REM --- Auto-sync latest freshly built Godot-Forge binary from this worktree's bin\ if newer ---
set "REPO_FORGE_EXE="
if exist "%~dp0..\..\..\..\bin\godot.windows.template_release.x86_64.exe" (
    for %%F in ("%~dp0..\..\..\..\bin\godot.windows.template_release.x86_64.exe") do set "REPO_FORGE_EXE=%%~fF"
)
if defined REPO_FORGE_EXE (
    powershell -NoProfile -Command "$s='%REPO_FORGE_EXE%'; $d='%DIST_DIR%\GodotForge.exe'; if ((Test-Path $s) -and ((-not (Test-Path $d)) -or ((Get-Item $s).LastWriteTimeUtc -gt (Get-Item $d).LastWriteTimeUtc))) { Copy-Item -Force $s $d; Write-Host '[Sync] Updated dist\GodotForge.exe from worktree bin\' }"
)

set "CHOICE=%~1"
set "EXTRA_ARGS="
if "%CHOICE%"=="" goto :menu

REM Preserve '=' in remaining arguments (cmd.exe treats '=' as a delimiter in shift/%1 loops)
for /f "tokens=1,* delims= " %%A in ("%*") do set "EXTRA_ARGS= %%B"
goto :args_done

:menu
echo ====================================================================
echo   Godot-PhysicsTest 3-Engine Manual Launcher (Windows x64)
echo ====================================================================
echo   Dist: %DIST_DIR%
echo.
echo   [1] Godot-Forge (P0+P1+MemOpt, 16T, Solver 10/2 Default) [Default]
echo   [2] Godot-Forge (P0+P1+MemOpt, 16T, Solver  6/1 Fast)
echo   [3] Godot-Havok 2025 (GDExtension, 16T)
echo   [4] Godot-Stock 4.7.2 (16T)
echo.
echo   Tip: You can also run from CLI:
echo        Run_Godot_PhysicsTest.bat forge ^| forge-fast ^| havok ^| stock [args]
echo        In-app toolbar supports live Demo / Threads / Sleep / Solver(10/2-6/1) toggles.
echo ====================================================================
set /p "CHOICE=Select engine [1-4, Enter=1]: "
if "%CHOICE%"=="" set "CHOICE=1"

:args_done
set "EXE="
set "ENGINE_NAME="
set "LAUNCH_ARGS="

if /i "%CHOICE%"=="1" set "CHOICE=forge"
if /i "%CHOICE%"=="2" set "CHOICE=forge-fast"
if /i "%CHOICE%"=="3" set "CHOICE=havok"
if /i "%CHOICE%"=="4" set "CHOICE=stock"

if /i "%CHOICE%"=="forge" (
    set "EXE=%DIST_DIR%\GodotForge.exe"
    set "ENGINE_NAME=Godot-Forge (16T, Solver 10/2)"
    set "PLAYFORGE_PHYSICS_THREADS=16"
    set "LAUNCH_ARGS=-- --threads=16 --sleep=0 --vel-steps=10 --pos-steps=2"
) else if /i "%CHOICE%"=="forge-fast" (
    set "EXE=%DIST_DIR%\GodotForge.exe"
    set "ENGINE_NAME=Godot-Forge (16T, Solver 6/1 Fast)"
    set "PLAYFORGE_PHYSICS_THREADS=16"
    set "LAUNCH_ARGS=-- --threads=16 --sleep=0 --vel-steps=6 --pos-steps=1"
) else if /i "%CHOICE%"=="havok" (
    set "EXE=%DIST_DIR%\GodotHavok.exe"
    set "ENGINE_NAME=Godot-Havok 2025 (16T)"
    set "LAUNCH_ARGS=-- --threads=16 --sleep=0"
) else if /i "%CHOICE%"=="stock" (
    set "EXE=%DIST_DIR%\GodotStock.exe"
    set "ENGINE_NAME=Godot-Stock 4.7.2 (16T)"
    if exist "%DIST_DIR%\GodotStock_16T.pck" copy /y "%DIST_DIR%\GodotStock_16T.pck" "%DIST_DIR%\GodotStock.pck" >nul
    set "LAUNCH_ARGS=-- --threads=16 --sleep=0"
) else (
    echo [ERROR] Unknown option: %CHOICE%
    echo         Use: 1^|forge, 2^|forge-fast, 3^|havok, 4^|stock
    pause
    exit /b 1
)

if not exist "%EXE%" (
    echo [ERROR] Binary not found: %EXE%
    pause
    exit /b 1
)

echo.
echo [Launch] %ENGINE_NAME%
for %%F in ("%EXE%") do echo          %%~fF  ^(%%~tF, %%~zF bytes^)
echo          Args: %LAUNCH_ARGS%%EXTRA_ARGS%
echo.
"%EXE%" %LAUNCH_ARGS%%EXTRA_ARGS%
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo [ERROR] !ENGINE_NAME! exited with code !EXIT_CODE!.
    pause
)
endlocal & exit /b %EXIT_CODE%
