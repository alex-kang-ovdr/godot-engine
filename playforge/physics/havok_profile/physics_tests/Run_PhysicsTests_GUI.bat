@echo off
setlocal
cd /d "%~dp0"

set "BIN="
for /f "usebackq delims=" %%I in (`powershell -NoProfile -Command "$r = '%~dp0'.TrimEnd('\'); $bExe = Join-Path $r 'bin\PhysicsBench_x64.exe'; $bDll = Join-Path $r 'bin\pb_jolt_forge.dll'; $bStk = Join-Path $r 'bin\pb_jolt_stock.dll'; $pExe = Join-Path $r 'prebuilt\PhysicsBench_x64.exe'; $pDll = Join-Path $r 'prebuilt\pb_jolt_forge.dll'; $pStk = Join-Path $r 'prebuilt\pb_jolt_stock.dll'; $hasB = (Test-Path $bExe) -and (Test-Path $bDll) -and (Test-Path $bStk); $hasP = (Test-Path $pExe) -and (Test-Path $pDll) -and (Test-Path $pStk); if ($hasB -and $hasP) { $tb = [Math]::Max((Get-Item $bExe).LastWriteTimeUtc.Ticks, (Get-Item $bDll).LastWriteTimeUtc.Ticks); $tp = [Math]::Max((Get-Item $pExe).LastWriteTimeUtc.Ticks, (Get-Item $pDll).LastWriteTimeUtc.Ticks); if ($tp -gt $tb) { Write-Output $pExe } else { Write-Output $bExe } } elseif ($hasB) { Write-Output $bExe } elseif ($hasP) { Write-Output $pExe }"`) do set "BIN=%%I"

if not defined BIN (
    echo [Build] Neither bin\ nor prebuilt\ GUI binary found. Running build.ps1 -UseWorkingTree...
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" -UseWorkingTree
    if errorlevel 1 (
        echo [ERROR] Build failed. Check Visual Studio C++ Build Tools installation or set VCVARS64.
        pause
        exit /b 1
    )
    set "BIN=%~dp0bin\PhysicsBench_x64.exe"
)

for %%F in ("%BIN%") do set "BIN_DIR=%%~dpF"
echo [Latest] Running: %BIN%
for %%F in ("%BIN%" "%BIN_DIR%pb_jolt_forge.dll") do if exist "%%~F" echo          %%~nxF  ^(%%~tF, %%~zF bytes^)
echo Launching PhysicsTests 4-Engine GUI (F1=Havok2025, F2=Jolt-Forge, F3=Jolt-Stock, F4=Bullet2.76)...
if "%~1"=="" (
    "%BIN%" --engine jolt-forge --threads 4 -demo 41
) else (
    "%BIN%" %*
)
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
    echo [ERROR] PhysicsBench_x64.exe exited with code %EXIT_CODE%.
    pause
)
endlocal & exit /b %EXIT_CODE%
