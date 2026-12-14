@echo off
setlocal
cd /d "%~dp0"
if not exist "test-results" mkdir "test-results"
title MotionStudio - Automated Regression Tests (11 Suites)

echo ============================================================================
echo  MotionStudio Automated Regression Tests (11 Suites)
echo   - ball_simulator / rally_tools / tennis / replay / hat_parity / has_pie_live_link / document_ssot / havok_demos_parity / hero_tutorials / havok_toolassets_full / v6_and_cook
echo ============================================================================
echo.

powershell.exe -NoLogo -NoProfile -Command "python '..\tests\run.py' --only motion_studio_ball_simulator,motion_studio_rally_tools,motion_studio_tennis,motion_studio_replay,motion_studio_hat_parity,motion_studio_has_pie_live_link,motion_studio_document_ssot,motion_studio_havok_demos_parity,motion_studio_hero_tutorials,motion_studio_havok_toolassets_full,motion_studio_v6_and_cook 2>&1 | Tee-Object -FilePath 'test-results\MotionStudio_Tests.log'; $code=$LASTEXITCODE; Set-Content 'test-results\MotionStudio_Tests.exit' $code; exit $code"
set "EXIT_CODE=%errorlevel%"

echo.
if "%EXIT_CODE%"=="0" (
    echo [RESULT] ALL 11 SUITES PASSED ^(exit=0^). Log: test-results\MotionStudio_Tests.log
) else (
    echo [RESULT] TESTS FAILED ^(exit=%EXIT_CODE%^). Log: test-results\MotionStudio_Tests.log
)

if /i not "%~1"=="--no-pause" pause
exit /b %EXIT_CODE%
