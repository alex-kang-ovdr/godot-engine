@echo off
setlocal
cd /d "%~dp0"
title RallyOn - Play
powershell.exe -NoLogo -NoProfile -Command "& '.\engine\Godot_v4.8-stable_win64_console.exe' --path .  2>&1 | Tee-Object -FilePath 'test-results\Play.log'; $status=$LASTEXITCODE; Set-Content 'test-results\Play.exit' $status; exit $status"
exit /b %errorlevel%
