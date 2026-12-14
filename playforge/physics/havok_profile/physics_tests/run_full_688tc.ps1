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
$thCfg = if ($prof.android.PSObject.Properties.Name -contains "thermal_gate") { $prof.android.thermal_gate } else { $null }
$thMinCpu4 = if ($thCfg) { [int]$thCfg.min_cpu4_mhz } else { 2400 }
$thMinCpu7 = if ($thCfg) { [int]$thCfg.min_cpu7_mhz } else { 2800 }
$thMaxStatus = if ($thCfg) { [int]$thCfg.max_status } else { 0 }
$thMaxSkinC = if ($thCfg) { [double]$thCfg.max_skin_c } else { 36.5 }
$thMaxWaitSec = if ($thCfg) { [int]$thCfg.max_wait_sec } else { 420 }
$thPollSec = if ($thCfg) { [int]$thCfg.poll_interval_sec } else { 15 }
$thMinBright = if ($thCfg) { [int]$thCfg.min_brightness } else { 90 }
$perEngineSplit = if ($prof.android.PSObject.Properties.Name -contains "per_engine_split_chunks") { @($prof.android.per_engine_split_chunks) } else { @("90", "91") }

function Get-AndroidThermal([string]$adbExe, [string]$serial) {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $status = -1; $skin = $null; $bat = $null; $cpu4 = 0; $cpu7 = 0
    try {
        $out = (& $adbExe -s $serial shell "cat /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq /sys/devices/system/cpu/cpu7/cpufreq/scaling_max_freq 2>/dev/null; dumpsys thermalservice" 2>&1) -join "`n"
        $lines = $out -split "`r?`n"
        if ($lines.Count -ge 2 -and $lines[0].Trim() -match '^\d+$' -and $lines[1].Trim() -match '^\d+$') {
            $cpu4 = [int]([int64]$lines[0].Trim() / 1000)
            $cpu7 = [int]([int64]$lines[1].Trim() / 1000)
        }
        if ($out -match 'Thermal Status:\s*(\d+)') { $status = [int]$Matches[1] }
        if ($out -match 'mValue=([\d.]+).*mName=SKIN') { $skin = [double]$Matches[1] }
        if ($out -match 'mValue=([\d.]+).*mName=BAT') { $bat = [double]$Matches[1] }
        if ($null -eq $bat) {
            $bout = (& $adbExe -s $serial shell "dumpsys battery" 2>&1) -join "`n"
            if ($bout -match '(?m)^\s*temperature:\s*(\d+)') { $bat = ([double]$Matches[1] / 10.0) }
        }
    } catch { }
    finally {
        $ErrorActionPreference = $prevPref
    }
    return @{ Status = $status; SkinC = $skin; BatC = $bat; Cpu4MHz = $cpu4; Cpu7MHz = $cpu7 }
}

function Set-AndroidAwakeDim([string]$adbExe, [string]$serial) {
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    # Keep brightness >= 35% (90/255) per user rule (never dim below 30%)
    & $adbExe -s $serial shell "settings put system screen_brightness $thMinBright; svc power stayon usb; input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
}

function Invoke-AndroidThermalCooldown([string]$adbExe, [string]$serial, [int]$seconds, [string]$label, [double]$targetSkinC = -1, [int]$maxWaitSec = -1) {
    if ($targetSkinC -lt 0) { $targetSkinC = $thMaxSkinC }
    if ($maxWaitSec -lt 0) { $maxWaitSec = $thMaxWaitSec }
    # Never send KEYCODE_SLEEP (locks keyguard) and never dim brightness below 30% (keep >= 90/255 = 35%).
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adbExe -s $serial shell "settings put system screen_brightness $thMinBright; svc power stayon usb" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
    $t0 = Get-AndroidThermal $adbExe $serial
    $s0 = if ($null -ne $t0.SkinC) { "cpu4=$($t0.Cpu4MHz)MHz cpu7=$($t0.Cpu7MHz)MHz skin={0:F1}C bat={1:F1}C st={2}" -f $t0.SkinC, $t0.BatC, $t0.Status } else { "n/a" }
    $slept = 0
    if ($seconds -gt 0) {
        Write-Host "  [Thermal Cooldown] $label : sleeping ${seconds}s ($s0)..." -ForegroundColor DarkCyan
        Start-Sleep -Seconds $seconds
        $slept += $seconds
    }
    $t1 = Get-AndroidThermal $adbExe $serial
    while ($true) {
        $clkOk = ($t1.Cpu4MHz -eq 0 -or $t1.Cpu4MHz -ge $thMinCpu4) -and ($t1.Cpu7MHz -eq 0 -or $t1.Cpu7MHz -ge $thMinCpu7)
        $stOk = ($t1.Status -ge 0 -and $t1.Status -le $thMaxStatus)
        $skinOk = ($null -eq $t1.SkinC) -or ($t1.SkinC -le $targetSkinC)
        if ($clkOk -and $stOk -and $skinOk) { break }
        if ($slept -ge $maxWaitSec) {
            if ($clkOk -and $t1.Status -le 1) {
                Write-Host ("  [Thermal WARN-FULLCLK] $label : cpu4=$($t1.Cpu4MHz)MHz cpu7=$($t1.Cpu7MHz)MHz skin={0:F1}C st={1}" -f $t1.SkinC, $t1.Status) -ForegroundColor Yellow
                break
            }
            throw "[THERMAL FAIL] $label still throttled after ${maxWaitSec}s: cpu4=$($t1.Cpu4MHz)MHz cpu7=$($t1.Cpu7MHz)MHz skin=$($t1.SkinC)C st=$($t1.Status)"
        }
        Write-Host ("  [Thermal Cooldown] $label : waiting >=${thMinCpu4}/${thMinCpu7}MHz st<=$thMaxStatus skin<=${targetSkinC}C (cur cpu4=$($t1.Cpu4MHz) cpu7=$($t1.Cpu7MHz) skin={0:F1}C st={1}, +${thPollSec}s)..." -f $t1.SkinC, $t1.Status) -ForegroundColor DarkCyan
        Start-Sleep -Seconds $thPollSec
        $slept += $thPollSec
        $t1 = Get-AndroidThermal $adbExe $serial
    }
    $s1 = if ($null -ne $t1.SkinC) { "cpu4=$($t1.Cpu4MHz)MHz cpu7=$($t1.Cpu7MHz)MHz skin={0:F1}C bat={1:F1}C st={2}" -f $t1.SkinC, $t1.BatC, $t1.Status } else { "n/a" }
    Write-Host "  [Thermal OK] $label (${slept}s: $s0 -> $s1)" -ForegroundColor DarkCyan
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

function Save-AndroidThermalTelemetry([string]$outDir, [string]$targetKey, [string]$chunkSpec, $startTh, $endTh) {
    $thFile = Join-Path $outDir "android_thermal.json"
    $root = @{}
    if (Test-Path $thFile) {
        $parsed = Get-Content $thFile -Raw -Encoding utf8 | ConvertFrom-Json
        foreach ($prop in $parsed.PSObject.Properties) {
            $root[$prop.Name] = @($prop.Value)
        }
    }
    if (-not $root.ContainsKey($targetKey) -or $null -eq $root[$targetKey] -or $root[$targetKey].Count -lt $expectedDemos) {
        $root[$targetKey] = New-Object object[] $expectedDemos
    }
    $s0 = if ($null -ne $startTh.SkinC) { [Math]::Round([double]$startTh.SkinC, 1) } else { 0.0 }
    $s1 = if ($null -ne $endTh.SkinC) { [Math]::Round([double]$endTh.SkinC, 1) } else { $s0 }
    $rec = @($s0, $s1, [int]$endTh.Status, [int]$endTh.Cpu4MHz, [int]$endTh.Cpu7MHz, $chunkSpec)
    foreach ($tok in (Expand-RangeList $chunkSpec).Split(",")) {
        $di = [int]$tok
        if ($di -ge 0 -and $di -lt $expectedDemos) { $root[$targetKey][$di] = $rec }
    }
    ($root | ConvertTo-Json -Depth 5 -Compress) | Set-Content -Path $thFile -Encoding utf8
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
        $enginePasses = if ($perEngineSplit -contains $chunkSpec) { @("havok2025", "jolt-forge") } else { @("havok2025,jolt-forge") }
        foreach ($engSpec in $enginePasses) {
            Invoke-AndroidThermalCooldown $adb $ser 0 "PA chunk $chunkSpec ($engSpec)"
            $thStart = Get-AndroidThermal $adb $ser
            Set-AndroidAwakeDim $adb $ser
            Write-Host "  chunk $($ci+1)/$($prof.android.pt_chunks.Count): --demos $chunkSpec --engines $engSpec"
            $cmd = "cd $rem && LD_LIBRARY_PATH=. ./physicstests_cli --demos $chunkSpec --engines $engSpec --threads $($prof.android.threads) --fps $($prof.android.fps) --frames $($prof.android.frames) --repeats 1 --allow-sleep $($prof.allow_sleep) --verify"
            $prevPref = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            $res = & $adb -s $ser shell $cmd 2>&1
            $code = $LASTEXITCODE
            $ErrorActionPreference = $prevPref
            $res | Add-Content -Path $outLog -Encoding utf8
            if ($code -ne 0) { throw "physicstests_cli chunk $chunkSpec ($engSpec) exited with code $code" }
            $thEnd = Get-AndroidThermal $adb $ser
            if ($engSpec -match 'jolt-forge') {
                Save-AndroidThermalTelemetry $OutDir "pa" $chunkSpec $thStart $thEnd
            }
        }
    }
    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adb -s $ser shell "settings put system screen_brightness 90; svc power stayon usb" 2>&1 | Out-Null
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

    # Forge 92/92 (same chunking as Havok for 1:1 process & thermal symmetry)
    Set-Content -Path $forgeOut -Value "" -Encoding utf8
    foreach ($ch in $prof.windows.godot_havok_chunks) {
        $csvList = Expand-RangeList $ch
        $tmpOut = Join-Path $OutDir "godot_win_forge_chunk.tmp.log"
        Invoke-GodotPinned @("--headless", "--fixed-fps", "$($prof.windows.fps)", "--physics-engine", "forge", "--path", "`"$projDir`"", "--", "--bench", "--quit", "--demos=$csvList", "--ticks=$($prof.windows.frames)", "--threads=$($prof.windows.threads)", "--sleep=$($prof.allow_sleep)", "--tag=Godot-Forge") $tmpOut
        Get-Content $tmpOut | Add-Content -Path $forgeOut -Encoding utf8
    }
    $fRows = (Select-String -Path $forgeOut -Pattern '^\[GODOT_BENCH\] demo=').Count
    Assert-Count "GW Forge" $fRows $expectedDemos

    # Havok 86/86 (chunked cleanly via --physics-engine havok CLI arg, zero project.godot mutation)
    Set-Content -Path $havokOut -Value "" -Encoding utf8
    foreach ($ch in $prof.windows.godot_havok_chunks) {
        $csvList = Expand-RangeList $ch
        $tmpOut = Join-Path $OutDir "godot_win_havok_chunk.tmp.log"
        Invoke-GodotPinned @("--headless", "--fixed-fps", "$($prof.windows.fps)", "--physics-engine", "havok", "--path", "`"$projDir`"", "--", "--bench", "--quit", "--demos=$csvList", "--ticks=$($prof.windows.frames)", "--threads=$($prof.windows.threads)", "--sleep=$($prof.allow_sleep)", "--tag=Godot-Havok") $tmpOut
        Get-Content $tmpOut | Add-Content -Path $havokOut -Encoding utf8
    }
    $hRows = (Select-String -Path $havokOut -Pattern '^\[GODOT_BENCH\] demo=').Count
    Assert-Count "GW Havok" $hRows $expectedDemos
}

# 4. Godot Android (4T, 30fps*240t, Single Unified APK controlled via Intent extra pf_args)
if ($Targets -contains "ga") {
    Write-Host "=== [GA] Godot Android ($($prof.android.threads)T, $($prof.android.fps)fps*$($prof.android.frames)t, Single Unified APK + pf_args) ==="
    $adb = $prof.android.adb
    $ser = $prof.android.serial
    $apkDir = Join-Path $prof.windows.godot_project "dist"
    $unifiedApk = Join-Path $apkDir "GodotPhysicsTest.apk"
    $pkg = "com.godot.game"
    $component = "com.godot.game/com.godot.game.GodotAppLauncher"

    if (-not $SkipAndroidApkInstall) {
        $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        $instOut = (& $adb -s $ser install -r $unifiedApk 2>&1) -join "`n"
        $instCode = $LASTEXITCODE
        $ErrorActionPreference = $prevPref
        if ($instCode -ne 0 -or $instOut -match 'Failure') {
            throw "ADB install failed for $unifiedApk : $instOut"
        }
    }

    function Run-GodotAndroidBench([string]$engineArg, [string]$tagName, [string]$outLog) {
        $prevPref = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            Set-Content -Path $outLog -Value "" -Encoding utf8
            $chunks = if ($prof.android.PSObject.Properties.Name -contains "ga_chunks") { @($prof.android.ga_chunks) } else { @("0-19", "20-34", "35-49", "50-67", "68-85", "86-89", "90", "91") }
            $batchSteps = [Math]::Max(4, [int]$prof.android.fps)
            for ($ci = 0; $ci -lt $chunks.Count; $ci++) {
                $ch = $chunks[$ci]
                $csvList = Expand-RangeList $ch
                Invoke-AndroidThermalCooldown $adb $ser 0 "GA $engineArg chunk $($ci+1)/$($chunks.Count) ($ch)"
                $cth = Get-AndroidThermal $adb $ser
                $cstr = if ($null -ne $cth.SkinC) { "skin={0:F1}C bat={1:F1}C st={2}" -f $cth.SkinC, $cth.BatC, $cth.Status } else { "n/a" }
                Write-Host "    GA $engineArg chunk $($ci+1)/$($chunks.Count) ($ch, $cstr)" -ForegroundColor DarkGray
                Set-AndroidAwakeDim $adb $ser
                & $adb -s $ser logcat -c 2>&1 | Out-Null
                & $adb -s $ser shell am force-stop $pkg 2>&1 | Out-Null
                $pfArgs = "args: --fixed-fps 1 --physics-engine $engineArg -- --bench --demos=$csvList --ticks=$($prof.android.frames) --physics-fps=$($prof.android.fps) --max-physics-steps=$batchSteps --threads=$($prof.android.threads) --sleep=$($prof.allow_sleep) --tag=$tagName"
                $amOut = (& $adb -s $ser shell "am start -W -n $component --es pf_args '$pfArgs'" 2>&1) -join "`n"
                if ($LASTEXITCODE -ne 0 -or $amOut -match 'Error:|Exception|does not exist') {
                    throw "ADB am start failed for $component ($engineArg, $ch) : $amOut"
                }
                $done = $false
                $deadline = (Get-Date).AddMinutes(4)
                while ((Get-Date) -lt $deadline) {
                    Start-Sleep -Seconds 2
                    $log = & $adb -s $ser logcat -d -s godot:I 2>&1
                    if ($log -match '\[GODOT_BENCH_DONE\]') {
                        $log | Add-Content -Path $outLog -Encoding utf8
                        & $adb -s $ser shell am force-stop $pkg 2>&1 | Out-Null
                        $done = $true
                        break
                    }
                }
                if (-not $done) {
                    throw "Timeout waiting for [GODOT_BENCH_DONE] from $pkg ($engineArg, $ch)"
                }
                $thEnd = Get-AndroidThermal $adb $ser
                if ($engineArg -eq "forge") {
                    Save-AndroidThermalTelemetry $OutDir "ga" $ch $cth $thEnd
                }
            }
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
    $gaFTStr = if ($null -ne $gaFTh.SkinC) { "cpu4=$($gaFTh.Cpu4MHz)MHz cpu7=$($gaFTh.Cpu7MHz)MHz skin={0:F1}C bat={1:F1}C st={2}" -f $gaFTh.SkinC, $gaFTh.BatC, $gaFTh.Status } else { "n/a" }
    Write-Host "  [GA Forge] starting ($gaFTStr)" -ForegroundColor Cyan
    $gaForgeLog = Join-Path $OutDir "godot_android_Forge_86tc.log"
    Run-GodotAndroidBench "forge" "Godot-Forge-Android-4T" $gaForgeLog
    $fRows = (Select-String -Path $gaForgeLog -Pattern '\[GODOT_BENCH\] demo=').Count
    Assert-Count "GA Forge" $fRows $expectedDemos

    Invoke-AndroidThermalCooldown $adb $ser $gaCooldownSec "GA Forge -> GA Havok"
    $gaHTh = Get-AndroidThermal $adb $ser
    $gaHTStr = if ($null -ne $gaHTh.SkinC) { "cpu4=$($gaHTh.Cpu4MHz)MHz cpu7=$($gaHTh.Cpu7MHz)MHz skin={0:F1}C bat={1:F1}C st={2}" -f $gaHTh.SkinC, $gaHTh.BatC, $gaHTh.Status } else { "n/a" }
    Write-Host "  [GA Havok] starting ($gaHTStr)" -ForegroundColor Cyan
    $gaHavokLog = Join-Path $OutDir "godot_android_Havok_86tc_merged.log"
    Run-GodotAndroidBench "havok" "Godot-Havok-Android-4T" $gaHavokLog
    $hRows = (Select-String -Path $gaHavokLog -Pattern '\[GODOT_BENCH\] demo=').Count
    Assert-Count "GA Havok" $hRows $expectedDemos

    $prevPref = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $adb -s $ser shell "settings put system screen_brightness 99; svc power stayon false" 2>&1 | Out-Null
    $ErrorActionPreference = $prevPref
}

Write-Host "=== ALL REQUESTED TARGETS COMPLETED & ROW-VERIFIED ===" -ForegroundColor Cyan
