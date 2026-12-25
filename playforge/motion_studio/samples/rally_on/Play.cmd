@echo off
setlocal
cd /d "%~dp0"
python "..\..\tools\link_samples_addon.py" >nul 2>&1
title Rally On - Play
"..\..\engine\Godot_v4.8-stable_win64_console.exe" --path .
exit /b %errorlevel%
