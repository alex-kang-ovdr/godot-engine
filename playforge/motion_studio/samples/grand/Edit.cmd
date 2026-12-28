@echo off
setlocal
cd /d "%~dp0"
if not exist ".local-assets" mkdir ".local-assets"
if not exist ".local-assets\Hero" mklink /J ".local-assets\Hero" "..\hero\.local-assets\Hero" >nul 2>&1
python "..\..\tools\link_samples_addon.py" >nul 2>&1
title MotionStudio Sample - Grand - Edit
"..\..\engine\Godot_v4.8-stable_win64_console.exe" --path . --script res://addons/motion_studio/tools/open_history.gd -- Grand.json
exit /b %errorlevel%
