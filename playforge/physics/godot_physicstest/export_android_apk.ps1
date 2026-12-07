param(
    [string]$TemplateApk = "$env:APPDATA\Godot\export_templates\4.7.2.stable\android_release.apk",
    [string]$ForgeLibSo = "",
    [string]$ForgeLibCxx = "",
    [string]$HavokAddonDir = "",
    [string]$SdkRoot = "D:\SDK\AndroidSDK",
    [string]$BuildToolsVersion = "35.0.1",
    [string]$JavaHome = "D:\SDK\jdk-17.0.15.6-hotspot",
    [ValidateSet("unified", "forge", "stock", "havok")]
    [string]$Variant = "unified",
    [switch]$AutoBench,
    [string]$BenchDemos = "34,41,42,45,46,71,77,81,83,85",
    [int]$BenchTicks = 150,
    [int]$MaxThreads = 0,
    [int]$AllowSleep = 0,
    [int]$VelSteps = 0,
    [int]$PosSteps = 0,
    [switch]$Stability,
    [int]$FixedFps = -1,
    [int]$PhysicsFps = 60,
    [string]$OutputName = "",
    [string]$AppLabel = "",
    [int]$VersionCode = 202612071
)

$ErrorActionPreference = "Stop"
$projDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$candidateRepo = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $projDir))
$repoRoot = if (Test-Path (Join-Path $candidateRepo "playforge\physics\addons\playforge_havok_physics")) {
    $candidateRepo
} else {
    "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics"
}
if ([string]::IsNullOrWhiteSpace($ForgeLibSo)) {
    $ForgeLibSo = Join-Path $repoRoot "platform\android\java\lib\libs\release\arm64-v8a\libgodot_android.so"
}
if ([string]::IsNullOrWhiteSpace($ForgeLibCxx)) {
    $ForgeLibCxx = Join-Path $repoRoot "platform\android\java\lib\libs\release\arm64-v8a\libc++_shared.so"
}
if ([string]::IsNullOrWhiteSpace($HavokAddonDir)) {
    $HavokAddonDir = Join-Path $repoRoot "playforge\physics\addons\playforge_havok_physics"
}
$distDir = Join-Path $projDir "dist"
$stageDir = Join-Path $projDir "build_apk_$Variant"
$btDir = Join-Path $SdkRoot "build-tools\$BuildToolsVersion"
$keytool = Join-Path $JavaHome "bin\keytool.exe"
$env:JAVA_HOME = $JavaHome
$env:PATH = "$JavaHome\bin;$env:PATH"

New-Item -ItemType Directory -Force -Path $distDir, $stageDir | Out-Null

if (-not (Test-Path $TemplateApk)) { throw "Template APK not found: $TemplateApk" }
if (($Variant -eq "forge" -or $Variant -eq "unified") -and -not (Test-Path $ForgeLibSo)) { throw "Forge libgodot_android.so not found: $ForgeLibSo" }
$havokArm64So = Join-Path $HavokAddonDir "bin\libplayforge_havok_physics.android.template_release.arm64.so"
if (($Variant -eq "havok" -or $Variant -eq "unified") -and -not (Test-Path $havokArm64So)) { throw "Havok ARM64 .so not found: $havokArm64So" }

if ([string]::IsNullOrWhiteSpace($OutputName)) {
    $suffix = if ($AutoBench) { "_AutoBench" } else { "" }
    if ($Variant -eq "unified") {
        $OutputName = "GodotPhysicsTest${suffix}.apk"
    } else {
        $vTitle = if ($Variant -eq "forge") { "Forge" } elseif ($Variant -eq "havok") { "Havok" } else { "Stock" }
        $OutputName = "GodotPhysicsTest_${vTitle}${suffix}.apk"
    }
}
if ([string]::IsNullOrWhiteSpace($AppLabel)) {
    if ($Variant -eq "unified") {
        $AppLabel = "Godot Physics"
    } elseif ($Variant -eq "havok") {
        $AppLabel = "Godot Havok"
    } elseif ($Variant -eq "forge") {
        $AppLabel = "Godot Forge"
    } else {
        $AppLabel = "Godot Stock"
    }
}

$workApk = Join-Path $stageDir "work.apk"
$alignedApk = Join-Path $stageDir "aligned.apk"
$finalApk = Join-Path $distDir $OutputName
Remove-Item -Force $workApk, $alignedApk, $finalApk -ErrorAction SilentlyContinue
Copy-Item -Force $TemplateApk $workApk

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$zip = [System.IO.Compression.ZipFile]::Open($workApk, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    $toDelete = @()
    foreach ($e in $zip.Entries) {
        if ($e.FullName.StartsWith("META-INF/") -or
            $e.FullName.StartsWith("lib/armeabi-v7a/") -or
            $e.FullName.StartsWith("lib/x86/") -or
            $e.FullName.StartsWith("lib/x86_64/")) {
            $toDelete += $e
        }
        if (($Variant -eq "forge" -or $Variant -eq "unified") -and ($e.FullName -eq "lib/arm64-v8a/libgodot_android.so" -or $e.FullName -eq "lib/arm64-v8a/libc++_shared.so")) {
            $toDelete += $e
        }
    }
    foreach ($e in $toDelete) { $e.Delete() }

    if ($Variant -eq "forge" -or $Variant -eq "unified") {
        Write-Host "  + Replacing libgodot_android.so + libc++_shared.so (Forge + CLI pf_args + --physics-engine)..."
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $ForgeLibSo, "lib/arm64-v8a/libgodot_android.so", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        if (Test-Path $ForgeLibCxx) {
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $ForgeLibCxx, "lib/arm64-v8a/libc++_shared.so", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    }
    if ($Variant -eq "havok" -or $Variant -eq "unified") {
        Write-Host "  + Adding libplayforge_havok_physics.android.template_release.arm64.so (Optimal compression)..."
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $havokArm64So, "lib/arm64-v8a/libplayforge_havok_physics.android.template_release.arm64.so", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }

    $projFiles = @(
        "project.godot",
        "main.tscn",
        ".godot/global_script_class_cache.cfg",
        "scripts/demo_builder.gd",
        "scripts/demos_basic_joints.gd",
        "scripts/demos_perf.gd",
        "scripts/demos_ray_havok.gd",
        "scripts/perf_graph.gd",
        "scripts/touch_overlay.gd",
        "scripts/physics_bench_main.gd"
    )
    foreach ($rel in $projFiles) {
        $src = Join-Path $projDir $rel
        if (-not (Test-Path $src)) { throw "Missing project file: $src" }
        if ($rel -eq "project.godot") {
            $tmpPg = Join-Path $stageDir "project.godot"
            $pgText = [System.IO.File]::ReadAllText($src)
            if ($Variant -eq "havok") {
                $pgText = $pgText -replace '3d/physics_engine="Jolt Physics"', '3d/physics_engine="HavokPhysics"'
            }
            if ($MaxThreads -gt 0 -and $Variant -eq "forge") {
                $pgText = $pgText -replace '(\[physics\]\r?\n)', "`$1jolt_physics_3d/simulation/max_threads=$MaxThreads`n"
            }
            if ($PhysicsFps -gt 0 -and $PhysicsFps -ne 60) {
                if ($pgText -match 'common/physics_ticks_per_second=\d+') {
                    $pgText = $pgText -replace 'common/physics_ticks_per_second=\d+', "common/physics_ticks_per_second=$PhysicsFps"
                } else {
                    $pgText = $pgText -replace '(\[physics\]\r?\n)', "`$1common/physics_ticks_per_second=$PhysicsFps`n"
                }
            }
            $effFixedFpsPreview = if ($FixedFps -gt 0) { $FixedFps } elseif ($FixedFps -eq 0) { 0 } else { 1 }
            if ($AutoBench -and $effFixedFpsPreview -eq 1) {
                $batchSteps = [Math]::Max(4, $PhysicsFps)
                if ($pgText -match 'common/max_physics_steps_per_frame=\d+') {
                    $pgText = $pgText -replace 'common/max_physics_steps_per_frame=\d+', "common/max_physics_steps_per_frame=$batchSteps"
                } else {
                    $pgText = $pgText -replace '(\[physics\]\r?\n)', "`$1common/max_physics_steps_per_frame=$batchSteps`n"
                }
            }
            if ($MaxThreads -gt 0 -and $Variant -eq "stock") {
                $pgText += "`n[threading]`nworker_pool/max_threads=$MaxThreads`n"
            }
            [System.IO.File]::WriteAllText($tmpPg, $pgText, (New-Object System.Text.UTF8Encoding($false)))
            $src = $tmpPg
        }
        $entryName = "assets/$rel"
        $old = $zip.GetEntry($entryName)
        if ($old) { $old.Delete() }
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $src, $entryName, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        Write-Host "  + $entryName"
    }

    if ($Variant -eq "havok" -or $Variant -eq "unified") {
        $extListPath = Join-Path $stageDir "extension_list.cfg"
        [System.IO.File]::WriteAllText($extListPath, "res://addons/playforge_havok_physics/playforge_havok_physics.gdextension`n", (New-Object System.Text.UTF8Encoding($false)))
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $extListPath, "assets/.godot/extension_list.cfg", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        $gdextSrc = Join-Path $HavokAddonDir "playforge_havok_physics.gdextension"
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $gdextSrc, "assets/addons/playforge_havok_physics/playforge_havok_physics.gdextension", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        Write-Host "  + assets/.godot/extension_list.cfg + playforge_havok_physics.gdextension"
    }

    if ($AutoBench) {
        $cfgPath = Join-Path $stageDir "autobench.cfg"
        $tSuffix = if ($MaxThreads -gt 0) { "-${MaxThreads}T" } else { "" }
        $vLabel = if ($Variant -eq "forge") { "Godot-Forge-Android" } elseif ($Variant -eq "havok") { "Godot-Havok-Android" } else { "Godot-Stock-Android" }
        $tagName = "${vLabel}${tSuffix}"
        $cfgContent = "bench=1`nquit=0`nshots=0`ntag=$tagName`nticks=$BenchTicks`ndemos=$BenchDemos`nsleep=$AllowSleep`n"
        if ($MaxThreads -gt 0) { $cfgContent += "threads=$MaxThreads`n" }
        if ($VelSteps -gt 0) { $cfgContent += "vel_steps=$VelSteps`n" }
        if ($PosSteps -gt 0) { $cfgContent += "pos_steps=$PosSteps`n" }
        if ($Stability) { $cfgContent += "stability=1`n" }
        [System.IO.File]::WriteAllText($cfgPath, $cfgContent, (New-Object System.Text.UTF8Encoding($false)))
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $cfgPath, "assets/autobench.cfg", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        Write-Host "  + assets/autobench.cfg (tag=$tagName, ticks=$BenchTicks, threads=$MaxThreads)"

        # Deterministic accelerated mode for unattended AutoBench (--fixed-fps N via assets/_cl_)
        $effFixedFps = if ($FixedFps -gt 0) { $FixedFps } elseif ($FixedFps -eq 0) { 0 } else { 1 }
        if ($effFixedFps -gt 0) {
            $clArgs = @("--xr_mode_regular", "--use_immersive", "--fixed-fps", "$effFixedFps")
            $ms = New-Object System.IO.MemoryStream
            $bw = New-Object System.IO.BinaryWriter($ms)
            $bw.Write([UInt32]$clArgs.Count)
            foreach ($a in $clArgs) {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($a)
                $bw.Write([UInt32]$bytes.Length)
                $bw.Write($bytes)
            }
            $bw.Flush()
            $clPath = Join-Path $stageDir "_cl_"
            [System.IO.File]::WriteAllBytes($clPath, $ms.ToArray())
            $bw.Dispose(); $ms.Dispose()
            $oldCl = $zip.GetEntry("assets/_cl_")
            if ($oldCl) { $oldCl.Delete() }
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $clPath, "assets/_cl_", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
            Write-Host "  + assets/_cl_ (deterministic accelerated: --fixed-fps $effFixedFps)"
        }
    }
} finally {
    $zip.Dispose()
}

$arscPatcher = Join-Path $projDir "patch_arsc_label.py"
if (Test-Path $arscPatcher) {
    python $arscPatcher $workApk $AppLabel $VersionCode
    if ($LASTEXITCODE -ne 0) { throw "patch_arsc_label.py failed" }
}

& "$btDir\zipalign.exe" -f -p 4 $workApk $alignedApk
if ($LASTEXITCODE -ne 0) { throw "zipalign failed" }

$keystore = Join-Path $distDir "debug.keystore"
$legacyKeystore = "D:\Github\GoDotProjects\Godot-PhysicsTest\dist\debug.keystore"
if (-not (Test-Path $keystore) -and (Test-Path $legacyKeystore)) {
    Copy-Item -Force $legacyKeystore $keystore
}
if (-not (Test-Path $keystore)) {
    & $keytool -genkeypair -v -keystore $keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=PlayForge Debug,O=PlayForge,C=KR"
    if ($LASTEXITCODE -ne 0) { throw "keytool failed" }
}

& cmd.exe /c ('"' + "$btDir\apksigner.bat" + '" sign --ks "' + $keystore + '" --ks-pass pass:android --key-pass pass:android --out "' + $finalApk + '" "' + $alignedApk + '"')
if ($LASTEXITCODE -ne 0) { throw "apksigner failed" }

Write-Host "=== APK READY: $finalApk ($([math]::Round((Get-Item $finalApk).Length / 1MB, 2)) MB) ==="
