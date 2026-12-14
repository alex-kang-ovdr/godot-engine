@echo off
setlocal
cd /d "%~dp0"
title RallyOn - Edit
powershell.exe -NoLogo -NoProfile -Command "& '.\engine\Godot_v4.8-stable_win64_console.exe' --path . --script res://tools/open_history.gd -- RallyPlayer.json 2>&1 | Tee-Object -FilePath 'test-results\Edit.log'; $status=$LASTEXITCODE; Set-Content 'test-results\Edit.exit' $status; exit $status"
exit /b %errorlevel%
