@echo off
setlocal
cd /d "%~dp0"
if not exist "test-results" mkdir "test-results"
title Rally On - MotionStudio
powershell.exe -NoLogo -NoProfile -Command "& '.\engine\Godot_v4.8-stable_win64_console.exe' --editor --path . -- --replay-history --play-after-replay 2>&1 | Tee-Object -FilePath 'test-results\Studio.log'; $code=$LASTEXITCODE; Set-Content 'test-results\Studio.exit' $code; exit $code"
exit /b %errorlevel%
