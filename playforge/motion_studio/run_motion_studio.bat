@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul

set "PROJECT_DIR=%~dp0"
if "%PROJECT_DIR:~-1%"=="\" set "PROJECT_DIR=%PROJECT_DIR:~0,-1%"

set "MODE=editor"
set "PORT=4795"
set "DRY_RUN=0"

:parse_args
if "%~1"=="" goto :args_done
if /I "%~1"=="--editor"  (set "MODE=editor"  & shift & goto :parse_args)
if /I "%~1"=="--hero"    (set "MODE=hero"    & shift & goto :parse_args)
if /I "%~1"=="--compare" (set "MODE=compare" & shift & goto :parse_args)
if /I "%~1"=="--runtime" (set "MODE=runtime" & shift & goto :parse_args)
if /I "%~1"=="--web"     (set "MODE=web"     & shift & goto :parse_args)
if /I "%~1"=="--test"    (set "MODE=test"    & shift & goto :parse_args)
if /I "%~1"=="--dry-run" (set "DRY_RUN=1"    & shift & goto :parse_args)
if /I "%~1"=="--port"    (set "PORT=%~2"     & shift & shift & goto :parse_args)
if /I "%~1"=="--help"    goto :show_help
if /I "%~1"=="-h"        goto :show_help
shift
goto :parse_args

:args_done
if /I "%MODE%"=="web" goto :launch_web

rem Resolve Godot 4.7.2 Editor executable (GUI / Console)
set "GODOT_EXE="
set "GODOT_CONSOLE="

if defined GODOT_BIN if exist "%GODOT_BIN%" set "GODOT_EXE=%GODOT_BIN%"

for %%P in (
  "%PROJECT_DIR%\..\..\..\Godot-Refactoring-Multiplayer\bin\godot.windows.editor.x86_64.exe"
  "%PROJECT_DIR%\..\..\bin\godot.windows.editor.x86_64.exe"
  "%PROJECT_DIR%\..\..\..\Forge-Refactoring-engine\bin\godot.windows.editor.x86_64.exe"
  "%PROJECT_DIR%\..\..\..\..\GoDotProjects\Godot_v4.7.2-stable_win64.exe"
) do (
  if not defined GODOT_EXE if exist "%%~fP" set "GODOT_EXE=%%~fP"
)

for %%C in (
  "%PROJECT_DIR%\..\..\..\Godot-Refactoring-Multiplayer\bin\godot.windows.editor.x86_64.console.exe"
  "%PROJECT_DIR%\..\..\bin\godot.windows.editor.x86_64.console.exe"
  "%PROJECT_DIR%\..\..\..\Forge-Refactoring-engine\bin\godot.windows.editor.x86_64.console.exe"
  "%PROJECT_DIR%\..\..\..\..\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe"
) do (
  if not defined GODOT_CONSOLE if exist "%%~fC" set "GODOT_CONSOLE=%%~fC"
)

if not defined GODOT_EXE (
  for /f "delims=" %%W in ('where godot 2^>nul') do (
    if not defined GODOT_EXE set "GODOT_EXE=%%W"
  )
)

if not defined GODOT_CONSOLE set "GODOT_CONSOLE=%GODOT_EXE%"

if not defined GODOT_EXE (
  echo [ERROR] Godot 4.7.2 binary not found.
  echo         Set GODOT_BIN environment variable to your Godot 4.7.2 .exe path.
  exit /b 1
)

if /I "%MODE%"=="test" goto :run_tests

set "SCENE=res://motion_workspace_3d.tscn"
set "EXTRA_ARGS=--editor"
if /I "%MODE%"=="hero"    (set "SCENE=res://hero_demo.tscn"        & set "EXTRA_ARGS=")
if /I "%MODE%"=="compare" (set "SCENE=res://havok_47_compare.tscn" & set "EXTRA_ARGS=")
if /I "%MODE%"=="runtime" (set "SCENE=res://runtime_demo.tscn"     & set "EXTRA_ARGS=")

echo [PlayForge Motion Studio] Mode: %MODE%
echo [PlayForge Motion Studio] Godot: %GODOT_EXE%
echo [PlayForge Motion Studio] Project: %PROJECT_DIR%
echo [PlayForge Motion Studio] Scene: %SCENE%

if "%DRY_RUN%"=="1" (
  echo [DRY-RUN] "%GODOT_EXE%" %EXTRA_ARGS% --rendering-driver opengl3 --path "%PROJECT_DIR%" "%SCENE%"
  exit /b 0
)

start "PlayForge Motion Studio" "%GODOT_EXE%" %EXTRA_ARGS% --rendering-driver opengl3 --path "%PROJECT_DIR%" "%SCENE%"
exit /b 0

:run_tests
echo [PlayForge Motion Studio] Running headless verification suite...
if "%DRY_RUN%"=="1" (
  echo [DRY-RUN] "%GODOT_CONSOLE%" --headless --path "%PROJECT_DIR%" -s res://tests/test_editor_docks_split.gd
  exit /b 0
)
"%GODOT_CONSOLE%" --headless --path "%PROJECT_DIR%" -s res://tests/test_editor_docks_split.gd
if errorlevel 1 exit /b %errorlevel%
"%GODOT_CONSOLE%" --headless --path "%PROJECT_DIR%" -s res://tests/test_studio_v03.gd
if errorlevel 1 exit /b %errorlevel%
"%GODOT_CONSOLE%" --headless --path "%PROJECT_DIR%" -s res://tests/test_hero_demo.gd
if errorlevel 1 exit /b %errorlevel%
"%GODOT_CONSOLE%" --headless --path "%PROJECT_DIR%" -s res://tests/test_havok_47_compare.gd
exit /b %errorlevel%

:launch_web
where node >nul 2>&1
if errorlevel 1 (
  echo [ERROR] Node.js not found in PATH. Install Node.js to run Web Editor server.
  exit /b 1
)
echo [PlayForge Motion Studio] Starting Web Editor + Gallery + Havok 47 Dashboard on http://127.0.0.1:%PORT%
if "%DRY_RUN%"=="1" (
  echo [DRY-RUN] node "%PROJECT_DIR%\web_editor\serve_web_editor.cjs" --host 127.0.0.1 --port %PORT%
  exit /b 0
)
start "" "http://127.0.0.1:%PORT%/"
node "%PROJECT_DIR%\web_editor\serve_web_editor.cjs" --host 127.0.0.1 --port %PORT%
exit /b %errorlevel%

:show_help
echo Usage: run_motion_studio.bat [--editor^|--hero^|--compare^|--runtime^|--web^|--test] [--port 4795] [--dry-run]
echo   (default)  Launch Godot 4.7.2 Editor with 3D Viewport + 6 split docks + Script main viewport
echo   --hero     Launch 85-bone Hero Demo ^& 9-Step Authoring Replay (native GPU 3D)
echo   --compare  Launch Havok 47-Demo 1:1 Interactive 3D Comparison Viewer
echo   --runtime  Launch standalone Animation Runtime Demo
echo   --web      Start local Web Editor / Gallery / Havok 47 Dashboard server (port 4795)
echo   --test     Run headless Godot verification suites
exit /b 0
