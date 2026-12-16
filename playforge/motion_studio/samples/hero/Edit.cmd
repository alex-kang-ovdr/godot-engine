@echo off
setlocal
cd /d "%~dp0"
python "..\..\tools\link_samples_addon.py" >nul 2>&1
title MotionStudio Sample - Hero - Edit
"..\..\engine\Godot_v4.8-stable_win64_console.exe" --path . --script res://addons/motion_studio/tools/open_history.gd -- Hero.json
exit /b %errorlevel%
