@echo off
setlocal
cd /d "%~dp0"
title RallyOn - Replay
powershell.exe -NoLogo -NoProfile -Command "& '.\engine\Godot_v4.8-stable_win64_console.exe' --path . --script res://tools/replay_history.gd -- RallyPlayer.json 2>&1 | Tee-Object -FilePath 'test-results\Replay.log'; $status=$LASTEXITCODE; Set-Content 'test-results\Replay.exit' $status; exit $status"
exit /b %errorlevel%
