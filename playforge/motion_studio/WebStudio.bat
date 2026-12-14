@echo off
setlocal
cd /d "%~dp0"
title Forge Motion Studio - Web Studio (http://127.0.0.1:8745)

echo ============================================================================
echo  Forge Motion Studio · Web Studio (HAS/HAT 2015.1 + PIE Live Link)
echo  URL: http://127.0.0.1:8745/
echo ============================================================================
start "" http://127.0.0.1:8745/
node "%~dp0web_studio\server.mjs" --port 8745 --host 0.0.0.0
exit /b %errorlevel%
