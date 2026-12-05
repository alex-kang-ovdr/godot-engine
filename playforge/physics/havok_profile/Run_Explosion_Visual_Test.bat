@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "SCRIPT_DIR=%~dp0"
set "PROJ_DIR=%SCRIPT_DIR%godot"
set "OVERRIDE_FILE=%PROJ_DIR%\override.cfg"

REM --- Auto-detect Godot executable (env -> local fork bin -> sibling submodule -> PATH -> common dirs) ---
set "GODOT_EXE="
if defined GODOT_BIN if exist "%GODOT_BIN%" set "GODOT_EXE=%GODOT_BIN%"
if not defined GODOT_EXE if defined GODOT_EXE_PATH if exist "%GODOT_EXE_PATH%" set "GODOT_EXE=%GODOT_EXE_PATH%"

if not defined GODOT_EXE (
    for %%G in (
        "%SCRIPT_DIR%..\..\..\bin\godot.windows.template_release.x86_64.console.exe"
        "%SCRIPT_DIR%..\..\..\bin\godot.windows.editor.x86_64.console.exe"
        "%SCRIPT_DIR%..\..\..\bin\godot.windows.template_release.x86_64.exe"
        "%SCRIPT_DIR%..\..\..\bin\godot.windows.editor.x86_64.exe"
        "%SCRIPT_DIR%..\godot-engine\bin\godot.windows.template_release.x86_64.console.exe"
        "%SCRIPT_DIR%..\godot-engine\bin\godot.windows.editor.x86_64.console.exe"
        "%SCRIPT_DIR%..\godot-engine\bin\godot.windows.template_release.x86_64.exe"
        "%SCRIPT_DIR%..\godot-engine\bin\godot.windows.editor.x86_64.exe"
    ) do (
        if not defined GODOT_EXE if exist "%%~G" set "GODOT_EXE=%%~fG"
    )
)
if not defined GODOT_EXE (
    for %%N in (godot.exe godot4.exe Godot_v4.7.2-stable_win64_console.exe Godot_v4.7.2-stable_win64.exe) do (
        if not defined GODOT_EXE (
            for /f "delims=" %%P in ('where %%N 2^>nul') do (
                if not defined GODOT_EXE set "GODOT_EXE=%%P"
            )
        )
    )
)
if not defined GODOT_EXE (
    for %%G in (
        "%USERPROFILE%\Godot\Godot_v4.7.2-stable_win64_console.exe"
        "C:\Godot\Godot_v4.7.2-stable_win64_console.exe"
        "D:\Godot\Godot_v4.7.2-stable_win64_console.exe"
        "D:\Github\GoDot-Engine\Godot_v4.7.2-stable_win64_console.exe"
    ) do (
        if not defined GODOT_EXE if exist "%%~G" set "GODOT_EXE=%%~fG"
    )
)

if not defined GODOT_EXE (
    echo [ERROR] Godot executable not found.
    echo         Build godot-engine into bin\, add godot.exe to PATH, or set GODOT_BIN=^<path-to-godot.exe^>.
    pause
    exit /b 1
)

echo ====================================================================
echo   PlayForge Large-Scale Explosion Visual Render Test
echo ====================================================================
echo   Engine: %GODOT_EXE%
echo.
echo   [1] Select Physics Engine:
echo     1 - Jolt Physics (Stage 6: AVX2 + Lock-Free + 4B GSK + S4B-S6) [default]
echo     2 - Havok Physics 2025.1.1 (GDExtension)
set "ENG_CHOICE=1"
set /p "ENG_CHOICE=Choice [1/2, Enter=1]: "
if "%ENG_CHOICE%"=="2" (
    set "PHYS_ENGINE=HavokPhysics"
) else (
    set "PHYS_ENGINE=Jolt Physics"
)

echo.
echo   [2] Select Block Scale:
echo     1 - 21,319 blocks (size=144, Large Explosion) [default]
echo     2 -  9,428 blocks (size=96)
echo     3 -  2,410 blocks (size=48)
set "SZ_CHOICE=1"
set /p "SZ_CHOICE=Choice [1/2/3, Enter=1]: "
if "%SZ_CHOICE%"=="2" (
    set "TEST_SIZE=96"
) else if "%SZ_CHOICE%"=="3" (
    set "TEST_SIZE=48"
) else (
    set "TEST_SIZE=144"
)

echo.
echo   [3] Select Collision Shape:
echo     1 - Box (default voxel) [default]
echo     2 - 32-vertex ConvexHull
set "SH_CHOICE=1"
set /p "SH_CHOICE=Choice [1/2, Enter=1]: "
if "%SH_CHOICE%"=="2" (
    set "TEST_SHAPE=convex"
) else (
    set "TEST_SHAPE=box"
)

echo.
echo [LAUNCH] engine=%PHYS_ENGINE%  size=%TEST_SIZE%  shape=%TEST_SHAPE%  ticks=420
echo          Close the Godot window to exit.
echo.

> "%OVERRIDE_FILE%" echo [physics]
>> "%OVERRIDE_FILE%" echo 3d/physics_engine="%PHYS_ENGINE%"

set "OUT_DIR=%TEMP%\playforge_explosion_manual"
"%GODOT_EXE%" --path "%PROJ_DIR%" -- --sizes=%TEST_SIZE% --repeats=1 --ticks=420 --seed=1337 --tag=manual-visual --out="%OUT_DIR%" --batch-sync --shape=%TEST_SHAPE% --jolt-gsk-mode=2 --no-quit
set "EXIT_CODE=%ERRORLEVEL%"

if exist "%OVERRIDE_FILE%" del /f /q "%OVERRIDE_FILE%" >nul 2>&1
echo.
echo Visual test finished (exit=%EXIT_CODE%).
pause
endlocal & exit /b %EXIT_CODE%
