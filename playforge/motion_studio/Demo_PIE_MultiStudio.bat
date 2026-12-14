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

echo ============================================================================
echo  Launching PIE Multi-Instance x Dual MotionStudio Live Link Demo
echo   1. Rally On PIE Game (advertises RallyPlayer_YOU + RallyPlayer_CPU via TCP)
echo   2. MotionStudio #1 -> auto-attaches to RallyPlayer_YOU
echo   3. MotionStudio #2 -> auto-attaches to RallyPlayer_CPU
echo ============================================================================
echo.

start "Rally On - PIE Game" "%GODOT%" --path "%~dp0." --position 420,40 --resolution 1040x620
timeout /t 2 /nobreak >nul
start "MotionStudio #1 (PIE: RallyPlayer_YOU)" "%GODOT%" --path "%~dp0." --position 10,80 --resolution 940x920 --script res://tools/open_history.gd -- RallyPlayer.json --pie-target=RallyPlayer_YOU --title="MotionStudio #1 - PIE: RallyPlayer_YOU"
start "MotionStudio #2 (PIE: RallyPlayer_CPU)" "%GODOT%" --path "%~dp0." --position 965,80 --resolution 940x920 --script res://tools/open_history.gd -- RallyPlayer.json --pie-target=RallyPlayer_CPU --title="MotionStudio #2 - PIE: RallyPlayer_CPU"

echo Launched PIE Game + 2 simultaneous MotionStudio windows.
echo Tip: Press Shift+N in either MotionStudio to inspect/switch PIE instances or click "+ Studio" for more windows.
exit /b 0
