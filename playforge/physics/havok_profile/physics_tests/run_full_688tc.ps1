<#
.SYNOPSIS
  PlayForge vs Havok 2025.1 — Single Canonical 688-TC (4 Targets x 2 Engines x 86 Demos) Benchmark Runner.
  Reads bench_profile.json (SSOT) so CLI flags, thread affinity/priority, fps/frames, and row-count checks
  are never hand-typed or accidentally omitted.
#>
param(
    [string]$OutDir = "C:\Users\taru0\.gemini\antigravity\brain\9796b4d4-4d32-4fe4-bad2-4c355e15c9e6\scratch\full_86tc",
    [string[]]$Targets = @("pw", "pa", "gw", "ga"),
    [int]$AndroidCooldownSec = -1,
    [switch]$SkipAndroidApkInstall
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$profPath = Join-Path $scriptDir "bench_profile.json"
$prof = Get-Content $profPath -Raw -Encoding utf8 | ConvertFrom-Json

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$expectedDemos = [int]$prof.demo_count
$gaCooldownSec = if ($AndroidCooldownSec -ge 0) { $AndroidCooldownSec } elseif ($prof.android.PSObject.Properties.Name -contains "ga_cooldown_sec") { [int]$prof.android.ga_cooldown_sec } else { 20 }

function Get-AndroidThermal([string]$adbExe, [string]$serial) {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $status = 0; $skin = $null; $bat = $null
    try {
        $out = (& $adbExe -s $serial shell "dumpsys thermalservice" 2>&1) -join "`n"
        if ($out -match 'Thermal Status:\s*(\d+)') { $status = [int]$Matches[1] }
        if ($out -match 'mValue=([\d.]+),\s*mType=3,\s*mName=SKIN') { $skin = [double]$Matches[1] }
        if ($out -match 'mValue=([\d.]+),\s*mType=2,\s*mName=BAT') { $bat = [double]$Matches[1] }
        if ($null -eq $bat) {
            $bout = (& $adbExe -s $serial shell "dumpsys battery" 2>&1) -join "`n"
            if ($bout -match '(?m)^\s*temperature:\s*(\d+)') { $bat = ([double]$Matches[1] / 10.0) }
        }
    } catch { }
    finally {
        $ErrorActionPreference = $prevPref
    }
    return @{ Status = $status; SkinC = $skin; BatC = $bat }
}

function Set-AndroidAwakeDim([string]$adbExe, [string]$serial) {
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adbExe -s $serial shell "settings put system screen_brightness 5; svc power stayon usb; input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
}

function Invoke-AndroidThermalCooldown([string]$adbExe, [string]$serial, [int]$seconds, [string]$label, [double]$targetSkinC = 34.8, [int]$maxWaitSec = 90) {
    # Never send KEYCODE_SLEEP (which locks keyguard on PIN-protected devices); dim brightness to minimum while keeping USB awake.
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adbExe -s $serial shell "settings put system screen_brightness 1; svc power stayon usb" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
    $t0 = Get-AndroidThermal $adbExe $serial
    $s0 = if ($null -ne $t0.SkinC) { "skin={0:F1}C bat={1:F1}C st={2}" -f $t0.SkinC, $t0.BatC, $t0.Status } else { "n/a" }
    $slept = 0
    if ($seconds -gt 0) {
        Write-Host "  [Thermal Cooldown] $label : sleeping ${seconds}s ($s0)..." -ForegroundColor DarkCyan
        Start-Sleep -Seconds $seconds
        $slept += $seconds
    }
    $t1 = Get-AndroidThermal $adbExe $serial
    while (($slept -lt $maxWaitSec) -and (($t1.Status -gt 0) -or (($null -ne $t1.SkinC) -and ($t1.SkinC -gt $targetSkinC)))) {
        Write-Host ("  [Thermal Cooldown] $label : waiting for ThermalStatus=0 & skin<=${targetSkinC}C (cur skin={0:F1}C bat={1:F1}C st={2}, +10s)..." -f $t1.SkinC, $t1.BatC, $t1.Status) -ForegroundColor DarkCyan
        Start-Sleep -Seconds 10
        $slept += 10
        $t1 = Get-AndroidThermal $adbExe $serial
    }
    $s1 = if ($null -ne $t1.SkinC) { "skin={0:F1}C bat={1:F1}C st={2}" -f $t1.SkinC, $t1.BatC, $t1.Status } else { "n/a" }
    Write-Host "  [Thermal Cooldown] $label done (${slept}s: $s0 -> $s1)" -ForegroundColor DarkCyan
}

function Expand-RangeList([string]$spec) {
    $ids = @()
    foreach ($tok in $spec.Split(",")) {
        if ($tok -match '^(\d+)-(\d+)$') {
            $ids += ([int]$Matches[1]..[int]$Matches[2])
        } elseif ($tok -match '^\d+$') {
            $ids += [int]$tok
        } else {
            throw "Invalid demo range token: $tok"
        }
    }
    return ($ids -join ",")
}

function Assert-Count([string]$label, [int]$actual, [int]$expected) {
    if ($actual -ne $expected) {
        throw "[FAIL-FAST] $label row count mismatch: actual=$actual, expected=$expected"
    }
    Write-Host "[OK] $label rows=$actual/$expected" -ForegroundColor Green
}

# 1. PhysicsTests Windows (16T, 60fps*480f, --priority high --affinity 0xFFFF)
if ($Targets -contains "pw") {
    Write-Host "=== [PW] PhysicsTests Windows ($($prof.windows.threads)T, $($prof.windows.fps)fps*$($prof.windows.frames)f, prio=$($prof.windows.priority), aff=$($prof.windows.affinity)) ==="
    $ptExe = $prof.windows.pt_exe
    $ptBin = Split-Path -Parent $ptExe
    $csvPath = Join-Path $OutDir "physicstests_win_86tc.csv"
    $outLog  = Join-Path $OutDir "physicstests_win_86tc_stdout.log"
    $errLog  = Join-Path $OutDir "physicstests_win_86tc_stderr.log"

    Push-Location $ptBin
    try {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        & $ptExe --headless --demos all --engines jolt-forge,havok2025 `
            --threads $prof.windows.threads --fps $prof.windows.fps --frames $prof.windows.frames `
            --repeats 1 --allow-sleep $prof.allow_sleep `
            --priority $prof.windows.priority --affinity $prof.windows.affinity `
            --verify --csv $csvPath 2> $errLog | Out-File -FilePath $outLog -Encoding utf8
        $code = $LASTEXITCODE
        $ErrorActionPreference = $prevPref
        if ($code -ne 0) { throw "PhysicsBench_x64 exited with code $code (see $errLog)" }
    } finally {
        Pop-Location
    }
    $rows = (Get-Content $csvPath).Count
    Assert-Count "PW CSV" $rows ($expectedDemos * 2 + 1)
}

# 2. PhysicsTests Android (4T, 30fps*240f, chunked with thermal-gated cooldown)
if ($Targets -contains "pa") {
    $adb = $prof.android.adb
    $ser = $prof.android.serial
    Invoke-AndroidThermalCooldown $adb $ser 0 "Pre-PA thermal gate"
    $paTh = Get-AndroidThermal $adb $ser
    $paTStr = if ($null -ne $paTh.SkinC) { "skin={0:F1}C bat={1:F1}C st={2}" -f $paTh.SkinC, $paTh.BatC, $paTh.Status } else { "n/a" }
    Write-Host "=== [PA] PhysicsTests Android ($($prof.android.threads)T, $($prof.android.fps)fps*$($prof.android.frames)f, $paTStr) ==="
    $rem = $prof.android.pt_remote_dir
    $outLog = Join-Path $OutDir "physicstests_android_86tc.log"
    Set-Content -Path $outLog -Value "" -Encoding utf8

    for ($ci = 0; $ci -lt $prof.android.pt_chunks.Count; $ci++) {
        $chunkSpec = $prof.android.pt_chunks[$ci]
        Set-AndroidAwakeDim $adb $ser
        Write-Host "  chunk $($ci+1)/$($prof.android.pt_chunks.Count): --demos $chunkSpec"
        $cmd = "cd $rem && LD_LIBRARY_PATH=. ./physicstests_cli --demos $chunkSpec --engines havok2025,jolt-forge --threads $($prof.android.threads) --fps $($prof.android.fps) --frames $($prof.android.frames) --repeats 1 --allow-sleep $($prof.allow_sleep) --verify"
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        $res = & $adb -s $ser shell $cmd 2>&1
        $code = $LASTEXITCODE
        $ErrorActionPreference = $prevPref
        $res | Add-Content -Path $outLog -Encoding utf8
        if ($code -ne 0) { throw "physicstests_cli chunk $chunkSpec exited with code $code" }
        if ($ci -lt ($prof.android.pt_chunks.Count - 1)) {
            Invoke-AndroidThermalCooldown $adb $ser ([int]$prof.android.chunk_cooldown_sec) "PA chunk $($ci+1)->$($ci+2)"
        }
    }
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adb -s $ser shell "settings put system screen_brightness 1; svc power stayon usb" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
    $rows = (Select-String -Path $outLog -Pattern '^\[[\s0-9]+\]\s+(havok2025|jolt-forge)').Count
    Assert-Count "PA Log" $rows ($expectedDemos * 2)
}

# 3. Godot Windows (16T, 60fps*480t, Forge + Havok)
if ($Targets -contains "gw") {
    Write-Host "=== [GW] Godot Windows ($($prof.windows.threads)T, $($prof.windows.fps)fps*$($prof.windows.frames)t) ==="
    $godotExe = $prof.windows.godot_exe
    $projDir  = $prof.windows.godot_project
    $forgeOut = Join-Path $OutDir "godot_win_GodotForge_stdout.log"
    $havokOut = Join-Path $OutDir "godot_win_GodotHavok_merged.log"
    $env:PLAYFORGE_ALLOW_SLEEP = "$($prof.allow_sleep)"

    # Pin Godot Windows process to same P-core affinity mask + High priority for fair comparison with PT Windows
    $affMask = [IntPtr]::new([Convert]::ToInt64($prof.windows.affinity, 16))
    function Invoke-GodotPinned([string[]]$argList, [string]$outFile) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $godotExe
        $psi.WorkingDirectory = $projDir
        $psi.Arguments = ($argList -join " ")
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $p = [System.Diagnostics.Process]::Start($psi)
        try {
            $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::High
            $p.ProcessorAffinity = $affMask
        } catch { }
        $stdout = $p.StandardOutput.ReadToEnd()
        $stderr = $p.StandardError.ReadToEnd()
        $p.WaitForExit()
        ($stdout + "`n" + $stderr) | Out-File -FilePath $outFile -Encoding utf8
        if ($p.ExitCode -ne 0) { throw "Godot exited with code $($p.ExitCode) (see $outFile)" }
    }

    # Forge 86/86
    Invoke-GodotPinned @("--headless", "--fixed-fps", "$($prof.windows.fps)", "--path", "`"$projDir`"", "--", "--bench", "--quit", "--demos=all", "--ticks=$($prof.windows.frames)", "--threads=$($prof.windows.threads)", "--sleep=$($prof.allow_sleep)", "--tag=Godot-Forge") $forgeOut
    $fRows = (Select-String -Path $forgeOut -Pattern '^\[GODOT_BENCH\] demo=').Count
    Assert-Count "GW Forge" $fRows $expectedDemos

    # Havok 86/86 (chunked cleanly via project_havok override)
    Set-Content -Path $havokOut -Value "" -Encoding utf8
    $projFile = Join-Path $projDir "project.godot"
    $origProj = Get-Content $projFile -Raw -Encoding utf8
    try {
        $havokProj = $origProj -replace '3d/physics_engine="Jolt Physics"', '3d/physics_engine="HavokPhysics"'
        [System.IO.File]::WriteAllText($projFile, $havokProj, [System.Text.UTF8Encoding]::new($false))
        foreach ($ch in $prof.windows.godot_havok_chunks) {
            $csvList = Expand-RangeList $ch
            $tmpOut = Join-Path $OutDir "godot_win_havok_chunk.tmp.log"
            Invoke-GodotPinned @("--headless", "--fixed-fps", "$($prof.windows.fps)", "--path", "`"$projDir`"", "--", "--bench", "--quit", "--demos=$csvList", "--ticks=$($prof.windows.frames)", "--threads=$($prof.windows.threads)", "--sleep=$($prof.allow_sleep)", "--tag=Godot-Havok") $tmpOut
            Get-Content $tmpOut | Add-Content -Path $havokOut -Encoding utf8
        }
    } finally {
        [System.IO.File]::WriteAllText($projFile, $origProj, [System.Text.UTF8Encoding]::new($false))
    }
    $hRows = (Select-String -Path $havokOut -Pattern '^\[GODOT_BENCH\] demo=').Count
    Assert-Count "GW Havok" $hRows $expectedDemos
}

# 4. Godot Android (4T, 30fps*240t, Forge + Havok via AutoBench APKs)
if ($Targets -contains "ga") {
    Write-Host "=== [GA] Godot Android ($($prof.android.threads)T, $($prof.android.fps)fps*$($prof.android.frames)t) ==="
    $adb = $prof.android.adb
    $ser = $prof.android.serial
    $gal = "C:\Users\taru0\.gemini\antigravity\brain\9796b4d4-4d32-4fe4-bad2-4c355e15c9e6\evidence_gallery"
    $apkDir = Join-Path $prof.windows.godot_project "dist"

    function Run-GodotAndroidApk([string]$apkPath, [string]$pkg, [string]$outLog) {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            if (-not $SkipAndroidApkInstall) {
                $instOut = (& $adb -s $ser install -r $apkPath 2>&1) -join "`n"
                if ($LASTEXITCODE -ne 0 -or $instOut -match 'Failure') {
                    throw "ADB install failed for $apkPath : $instOut"
                }
            }
            Set-AndroidAwakeDim $adb $ser
            & $adb -s $ser logcat -c 2>&1 | Out-Null
            & $adb -s $ser shell am force-stop $pkg 2>&1 | Out-Null
            $amOut = (& $adb -s $ser shell monkey -p $pkg -c android.intent.category.LAUNCHER 1 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0 -or $amOut -match 'No activities found|Error|Exception') {
                throw "ADB launch failed for $pkg : $amOut"
            }
            $deadline = (Get-Date).AddMinutes(6)
            while ((Get-Date) -lt $deadline) {
                Start-Sleep -Seconds 3
                $log = & $adb -s $ser logcat -d -s godot:I 2>&1
                if ($log -match '\[GODOT_BENCH_DONE\]') {
                    $log | Out-File -FilePath $outLog -Encoding utf8
                    & $adb -s $ser shell am force-stop $pkg 2>&1 | Out-Null
                    return
                }
            }
            throw "Timeout waiting for [GODOT_BENCH_DONE] from $pkg"
        } finally {
            $ErrorActionPreference = $prevPref
        }
    }

    if ($Targets -contains "pa") {
        Invoke-AndroidThermalCooldown $adb $ser $gaCooldownSec "PA -> GA Forge"
    } else {
        Invoke-AndroidThermalCooldown $adb $ser 0 "Pre-GA Forge thermal gate"
    }
    $gaFTh = Get-AndroidThermal $adb $ser
    $gaFTStr = if ($null -ne $gaFTh.SkinC) { "skin={0:F1}C bat={1:F1}C st={2}" -f $gaFTh.SkinC, $gaFTh.BatC, $gaFTh.Status } else { "n/a" }
    Write-Host "  [GA Forge] starting ($gaFTStr)" -ForegroundColor Cyan
    $gaForgeLog = Join-Path $OutDir "godot_android_Forge_86tc.log"
    Run-GodotAndroidApk (Join-Path $apkDir "FullTC86_godot_forge_30fps_240t.apk") "com.godot.game" $gaForgeLog
    $fRows = (Select-String -Path $gaForgeLog -Pattern '\[GODOT_BENCH\] demo=').Count
    Assert-Count "GA Forge" $fRows $expectedDemos

    Invoke-AndroidThermalCooldown $adb $ser $gaCooldownSec "GA Forge -> GA Havok"
    $gaHTh = Get-AndroidThermal $adb $ser
    $gaHTStr = if ($null -ne $gaHTh.SkinC) { "skin={0:F1}C bat={1:F1}C st={2}" -f $gaHTh.SkinC, $gaHTh.BatC, $gaHTh.Status } else { "n/a" }
    Write-Host "  [GA Havok] starting ($gaHTStr)" -ForegroundColor Cyan
    $gaHavokLog = Join-Path $OutDir "godot_android_Havok_86tc_merged.log"
    Run-GodotAndroidApk (Join-Path $apkDir "FullTC86_godot_havok_30fps_240t.apk") "com.godot.game" $gaHavokLog
    $hRows = (Select-String -Path $gaHavokLog -Pattern '\[GODOT_BENCH\] demo=').Count
    Assert-Count "GA Havok" $hRows $expectedDemos

    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adb -s $ser shell "settings put system screen_brightness 99; svc power stayon false" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
}

Write-Host "=== ALL REQUESTED TARGETS COMPLETED & ROW-VERIFIED ===" -ForegroundColor Cyan
