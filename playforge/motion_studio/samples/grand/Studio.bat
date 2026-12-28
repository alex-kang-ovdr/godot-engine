@echo off
setlocal
cd /d "%~dp0"
if not exist ".local-assets" mkdir ".local-assets"
if not exist ".local-assets\Hero" mklink /J ".local-assets\Hero" "..\hero\.local-assets\Hero" >nul 2>&1
python "..\..\tools\link_samples_addon.py" >nul 2>&1
if not exist "test-results" mkdir "test-results"
title MotionStudio Sample - Grand - MotionStudio
"..\..\engine\Godot_v4.8-stable_win64_console.exe" --editor --path . -- --motion=Grand.json
exit /b %errorlevel%
