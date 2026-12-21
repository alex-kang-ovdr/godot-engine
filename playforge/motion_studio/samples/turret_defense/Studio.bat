@echo off
setlocal
cd /d "%~dp0"
python "..\..\tools\link_samples_addon.py" >nul 2>&1
"..\..\engine\Godot_v4.8-stable_win64.exe" --editor --path .
exit /b %errorlevel%
