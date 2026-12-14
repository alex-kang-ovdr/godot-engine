@echo off
setlocal
cd /d "%~dp0"
if not exist "test-results" mkdir "test-results"
title MotionStudio - PIE Multi-Instance x Dual MotionStudio Live Demo

set "GODOT=%~dp0engine\Godot_v4.8-stable_win64_console.exe"
if not exist "%GODOT%" (
    echo [ERROR] Godot binary not found: %GODOT%
    pause
    exit /b 1
)

for /f "usebackq tokens=1-8" %%a in (`powershell -NoLogo -NoProfile -Command "Add-Type -AssemblyName System.Windows.Forms; $wa=[System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $hw=[int][Math]::Floor($wa.Width/2); $rw=$wa.Width-$hw; $gx=$wa.Left+[int][Math]::Floor(($wa.Width-960)/2); $gy=$wa.Top+16; Write-Output ($wa.Left,$wa.Top,$hw,$wa.Height,($wa.Left+$hw),$rw,$gx,$gy)"`) do (
    set "L_X=%%a"
    set "L_Y=%%b"
    set "L_W=%%c"
    set "L_H=%%d"
    set "R_X=%%e"
    set "R_W=%%f"
    set "G_X=%%g"
    set "G_Y=%%h"
)
if not defined L_W (
    set "L_X=0" & set "L_Y=0" & set "L_W=960" & set "L_H=1040"
    set "R_X=960" & set "R_W=960" & set "G_X=480" & set "G_Y=40"
)

echo ============================================================================
echo  Launching PIE Multi-Instance x Dual 2x MotionStudio (Zero-Margin Tile)
echo   Left  MotionStudio #1 : %L_X%,%L_Y% %L_W%x%L_H% (PIE: RallyPlayer_YOU)
echo   Right MotionStudio #2 : %R_X%,%L_Y% %R_W%x%L_H% (PIE: RallyPlayer_CPU)
echo ============================================================================
echo.

start "MotionStudio #1 (PIE: RallyPlayer_YOU)" "%GODOT%" --path "%~dp0." --position %L_X%,%L_Y% --resolution %L_W%x%L_H% --script res://tools/open_history.gd -- RallyPlayer.json --pie-target=RallyPlayer_YOU --title="MotionStudio #1 - PIE: RallyPlayer_YOU"
start "MotionStudio #2 (PIE: RallyPlayer_CPU)" "%GODOT%" --path "%~dp0." --position %R_X%,%L_Y% --resolution %R_W%x%L_H% --script res://tools/open_history.gd -- RallyPlayer.json --pie-target=RallyPlayer_CPU --title="MotionStudio #2 - PIE: RallyPlayer_CPU"
timeout /t 2 /nobreak >nul
start "Rally On - PIE Game" "%GODOT%" --path "%~dp0." --position %G_X%,%G_Y% --resolution 960x560

echo Launched Dual 2x MotionStudio edge-to-edge + PIE Game.
exit /b 0
