@echo off
setlocal
cd /d "%~dp0"
python "..\..\tools\link_samples_addon.py" >nul 2>&1
rem Usage: Play.cmd [--count=2500] [--mode=track|random] [--closeup]
"..\..\engine\Godot_v4.8-stable_win64.exe" --path . -- %*
exit /b %errorlevel%
