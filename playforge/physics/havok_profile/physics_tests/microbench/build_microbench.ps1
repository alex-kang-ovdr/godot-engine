$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ptRoot = Split-Path -Parent $scriptDir
$repoRoot = (Resolve-Path (Join-Path $ptRoot "..\..\..\..")).Path
$joltRoot = Join-Path $repoRoot "thirdparty\jolt_physics"
$gbSrc = Join-Path $ptRoot "build_staging\google_benchmark"
$gbBld = Join-Path $ptRoot "build_staging\google_benchmark_build"
$gbLib = Join-Path $gbBld "src\Release\benchmark.lib"
$joltLib = Join-Path $ptRoot "build_obj\jolt_forge.lib"
$outDir = Join-Path $scriptDir "build"
$outExe = Join-Path $ptRoot "bin\PhysicsMicroBench_x64.exe"

if (-not (Test-Path $gbLib)) {
    Write-Host "[microbench] Bootstrapping Google Benchmark v1.10.0..."
    New-Item -ItemType Directory -Force (Join-Path $ptRoot "build_staging") | Out-Null
    if (-not (Test-Path (Join-Path $gbSrc "CMakeLists.txt"))) {
        git clone --branch v1.10.0 --depth 1 https://github.com/google/benchmark.git $gbSrc
        if ($LASTEXITCODE -ne 0) { throw "git clone google/benchmark failed" }
    }
    cmake -S $gbSrc -B $gbBld -G "Visual Studio 17 2022" -A x64 `
        -DBENCHMARK_ENABLE_TESTING=OFF `
        -DBENCHMARK_ENABLE_GTEST_TESTS=OFF `
        -DBENCHMARK_USE_BUNDLED_GTEST=OFF `
        -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL
    if ($LASTEXITCODE -ne 0) { throw "cmake configure google/benchmark failed" }
    cmake --build $gbBld --config Release --parallel
    if ($LASTEXITCODE -ne 0) { throw "cmake build google/benchmark failed" }
}

if (-not (Test-Path $joltLib)) {
    throw "Missing $joltLib. Build jolt_forge.lib first."
}

New-Item -ItemType Directory -Force $outDir | Out-Null
New-Item -ItemType Directory -Force (Join-Path $ptRoot "bin") | Out-Null

$mbSrc = Join-Path $scriptDir "pf_physics_microbench.cpp"
$avxSrc = Join-Path $joltRoot "Jolt\Physics\Constraints\PlayForgeAvx2Kernels.cpp"
$cmdBat = Join-Path $outDir "build_microbench.bat"

$bat = @"
@echo off
call "C:\Program Files\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat" >nul
if errorlevel 1 exit /b 1
cl.exe /nologo /O2 /Oi /Ot /MD /GR /EHsc /std:c++17 /W2 /arch:AVX2 ^
  /DPB_JOLT_FORGE /DPLAYFORGE_RUNTIME_AVX2_DISPATCH /DBENCHMARK_STATIC_DEFINE ^
  /DWIN32 /DNDEBUG /DNOMINMAX /D_CRT_SECURE_NO_WARNINGS ^
  /I"$joltRoot" ^
  /I"$gbSrc\include" ^
  /Fo"$outDir\\" ^
  /Fe"$outExe" ^
  "$mbSrc" "$avxSrc" ^
  "$joltLib" "$gbLib" shlwapi.lib ^
  /link /OPT:REF /OPT:ICF /ignore:4221
"@
[System.IO.File]::WriteAllText($cmdBat, $bat, (New-Object System.Text.ASCIIEncoding))
cmd /c "`"$cmdBat`""
if ($LASTEXITCODE -ne 0) { throw "PhysicsMicroBench_x64 build failed ($LASTEXITCODE)" }
Write-Host "[microbench] Built $outExe"
