<#
.SYNOPSIS
  Single canonical build & deploy script for all PlayForge vs Havok benchmark targets:
    1) Havok GDExtension Windows (.dll) + Android ARM64 (.so) -> Godot-PhysicsTest/addons
    2) PhysicsTests Windows (PhysicsBench_x64.exe + pb_jolt_forge.dll + pb_havok2025.dll)
    3) PhysicsTests Android ARM64 (PhysicsTests_Android.apk + physicstests_cli + .so -> adb push + install)
    4) Godot-PhysicsTest 4 APKs (Interactive Forge/Havok + AutoBench 30fps*240t Forge/Havok -> evidence_gallery)
#>
param(
    [string]$HavokRoot = "D:\SDK\hk2025_1_1_r1",
    [string]$AndroidSerial = "R3CRA0EJG1H",
    [switch]$SkipDeviceDeploy
)

$ErrorActionPreference = "Stop"
$ptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo   = (Resolve-Path (Join-Path $ptDir "..\..\..\..")).Path
$addon  = Join-Path $repo "playforge\physics\addons\playforge_havok_physics"
$gptDir = Join-Path $repo "playforge\physics\godot_physicstest"
$gptAddonBin = Join-Path $gptDir "addons\playforge_havok_physics\bin"
New-Item -ItemType Directory -Force -Path $gptAddonBin | Out-Null
$galDir = "C:\Users\taru0\.gemini\antigravity\brain\9796b4d4-4d32-4fe4-bad2-4c355e15c9e6\evidence_gallery"
$adb    = "D:\SDK\AndroidSDK\platform-tools\adb.exe"

Write-Host "=== [1/5] Build Havok GDExtension Windows .dll ==="
& "$addon\build.ps1" -HavokRoot $HavokRoot
if ($LASTEXITCODE -ne 0) { throw "Havok GDExt Win build failed" }
Copy-Item -Force "$addon\bin\libplayforge_havok_physics.windows.template_release.x86_64.dll" "$gptDir\addons\playforge_havok_physics\bin\libplayforge_havok_physics.windows.template_release.x86_64.dll"

Write-Host "=== [2/5] Build Havok GDExtension Android .so ==="
$ndkClang = "D:\SDK\AndroidSDK\ndk\25.2.9519653\toolchains\llvm\prebuilt\windows-x86_64\bin\aarch64-linux-android26-clang++.cmd"
$outSo = "$addon\bin\libplayforge_havok_physics.android.template_release.arm64.so"
& $ndkClang -shared -fPIC -O2 -std=c++17 -fno-exceptions -fvisibility=hidden `
    -D__ANDROID__ -DANDROID -DNDEBUG -DHK_SET_FP_CONTRACT_OFF -DHK_FORCE_INLINE_DEPTH_TO_ZERO -DHK_TARGET_NAME=AndroidArm64Vs2022 `
    "-I$addon\src" "-I$HavokRoot\Public\HavokSDK" `
    "$addon\src\havok_physics_server_3d.cpp" `
    "-L$HavokRoot\Lib\android_arm64_vs2022\release" `
    "-Wl,--start-group" -lhknpPhysics -lhkInternal -lhkcdCollide -lhkGeometryUtilities -lhkVisualize -lhkSerialize -lhkBase "-Wl,--end-group" `
    -llog -landroid -ldl -lm -static-libstdc++ `
    "-Wl,--gc-sections" "-Wl,-s" `
    -o $outSo
if ($LASTEXITCODE -ne 0) { throw "Havok GDExt Android build failed" }
Copy-Item -Force $outSo "$gptDir\addons\playforge_havok_physics\bin\libplayforge_havok_physics.android.template_release.arm64.so"

Write-Host "=== [3/5] Build PhysicsTests Windows ==="
Get-Process | Where-Object { $_.Name -like "*Physics*" } | Stop-Process -Force -ErrorAction SilentlyContinue
Push-Location $ptDir
& ".\build.ps1" -UseWorkingTree -HavokRoot $HavokRoot -UpdatePrebuilt
if ($LASTEXITCODE -ne 0) { throw "PhysicsTests Win build failed" }
Pop-Location

Write-Host "=== [4/5] Build PhysicsTests Android (arm64-v8a) ==="
Push-Location "$ptDir\android"
& ".\build_android.ps1" -Abis @("arm64-v8a")
if ($LASTEXITCODE -ne 0) { throw "PhysicsTests Android build failed" }
Copy-Item -Force "$ptDir\android\dist\PhysicsTests_Android.apk" "$galDir\PhysicsTests_Android.apk"
Pop-Location

if (-not $SkipDeviceDeploy) {
    Write-Host "=== [4.5/5] Deploy PhysicsTests CLI + APK to Android ($AndroidSerial) ==="
    $armOut = "$ptDir\android\build_cmake\arm64-v8a"
    & $adb -s $AndroidSerial shell "mkdir -p /data/local/tmp/pt_bench"
    & $adb -s $AndroidSerial push "$armOut\physicstests_cli" /data/local/tmp/pt_bench/physicstests_cli
    & $adb -s $AndroidSerial push "$armOut\libpb_havok2025.so" /data/local/tmp/pt_bench/libpb_havok2025.so
    & $adb -s $AndroidSerial push "$armOut\libpb_jolt_forge.so" /data/local/tmp/pt_bench/libpb_jolt_forge.so
    & $adb -s $AndroidSerial push "$armOut\libpb_jolt_stock.so" /data/local/tmp/pt_bench/libpb_jolt_stock.so
    & $adb -s $AndroidSerial shell "chmod +x /data/local/tmp/pt_bench/physicstests_cli"
    & $adb -s $AndroidSerial install -r "$ptDir\android\dist\PhysicsTests_Android.apk"
}

Write-Host "=== [5/5] Export Single Unified Godot-PhysicsTest APK (Forge + Havok, runtime launch args) ==="
Push-Location $gptDir
& ".\export_android_apk.ps1" -Variant unified -OutputName "GodotPhysicsTest.apk"
Copy-Item -Force "$gptDir\dist\GodotPhysicsTest.apk" "$galDir\GodotPhysicsTest.apk"
Copy-Item -Force "$gptDir\dist\GodotPhysicsTest.apk" "$galDir\GodotPhysicsTest_Forge.apk"
Pop-Location
if (-not $SkipDeviceDeploy) {
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adb -s $AndroidSerial install -r "$gptDir\dist\GodotPhysicsTest.apk"
    $ErrorActionPreference = $prevPref
}

Write-Host "=== ALL BUILDS & DEVICE DEPLOY COMPLETE ===" -ForegroundColor Green
