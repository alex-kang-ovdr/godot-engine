@echo off
setlocal
cd /d "%~dp0"
python "..\..\tools\link_samples_addon.py" >nul 2>&1
if not exist "test-results" mkdir "test-results"
title MotionStudio Sample - Havok Demos - MotionStudio
"..\..\engine\Godot_v4.8-stable_win64_console.exe" --editor --path . -- --motion=Orcs_Captain.json
exit /b %errorlevel%
