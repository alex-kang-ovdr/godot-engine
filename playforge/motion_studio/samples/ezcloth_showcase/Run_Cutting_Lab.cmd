@echo off
setlocal
set "engine=%~dp0..\..\engine\Godot_v4.8-stable_win64.exe"
if not exist "%engine%" goto missing
if not exist "%~dp0addons\motion_studio_ezcloth" (
    if not exist "%~dp0..\..\addons\motion_studio_ezcloth\plugin.cfg" goto missing
    mklink /J "%~dp0addons\motion_studio_ezcloth" "%~dp0..\..\addons\motion_studio_ezcloth" >nul || exit /b 1
)
if not exist "%~dp0addons\motion_studio_ezcloth\bin\ezcloth.dll" (
    echo Build the EzCloth native addon before running the showcase.
    exit /b 1
)
if not exist "%~dp0local\nm\eve.glb" goto missing
if not exist "%~dp0local\nm\tachy.glb" goto missing
if not exist "%~dp0local\cutting_idle.json" node "%~dp0tools\extract_cutting_idle.mjs"
if not exist "%~dp0local\cutting_idle.json" goto missing
start "EzCloth" "%engine%" --path "%~dp0." --resolution 1440x900 res://demo/cutting_lab.tscn
exit /b 0
:missing
echo Check Godot 4.8, Node.js and local/nm GLBs and fighter_motions.json
pause
exit /b 1
