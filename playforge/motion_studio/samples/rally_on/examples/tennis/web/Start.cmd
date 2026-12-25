@echo off
cd /d "%~dp0"
title RallyOn Web - Ctrl+C to stop
powershell.exe -NoProfile -Command "python -u serve.py 2>&1 | Tee-Object -FilePath (Join-Path $env:TEMP 'RallyOn-Web.log'); exit $LASTEXITCODE"
