@echo off
setlocal
cd /d "%~dp0"
if not exist ".local-assets" mkdir ".local-assets"
if not exist ".local-assets\Hero" mklink /J ".local-assets\Hero" "..\hero\.local-assets\Hero" >nul 2>&1
python "..\..\tools\link_samples_addon.py" >nul 2>&1
title MotionStudio Sample - Grand GTA Arena (PlayerBot vs NPC AI)
"..\..\engine\Godot_v4.8-stable_win64_console.exe" --path . --windowed --resolution 1280x720 -s res://tools/run_gta_arena.gd
exit /b %errorlevel%
