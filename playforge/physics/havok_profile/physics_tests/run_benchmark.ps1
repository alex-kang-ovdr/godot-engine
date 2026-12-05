param(
    [ValidateSet("all", "1t", "4t", "ablation")]
    [string]$Suite = "all",
    [int]$Repeats = 3,
    [string]$Demos = "all",
    [int]$MaxFrames = 0,
    [int]$AllowSleep = 0,
    [string]$Affinity1T = "0x40",
    [string]$Affinity4T = "0x3C0",
    [string]$Priority = "high",
    [switch]$Rebuild
)

$ErrorActionPreference = "Stop"

$Root = $PSScriptRoot
$Exe = Join-Path $Root "bin\PhysicsBench_x64.exe"
$PrebuiltExe = Join-Path $Root "prebuilt\PhysicsBench_x64.exe"
$ResultsRoot = Join-Path $Root "results"

if ($Rebuild -or (-not (Test-Path $Exe) -and -not (Test-Path $PrebuiltExe))) {
    Write-Host "=== Building PhysicsBench_x64 ==="
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "build.ps1")
    if ($LASTEXITCODE -ne 0) { throw "build.ps1 failed with exit code $LASTEXITCODE" }
}
if (-not (Test-Path $Exe) -and (Test-Path $PrebuiltExe)) {
    $Exe = $PrebuiltExe
}

New-Item -ItemType Directory -Force $ResultsRoot | Out-Null

# Record hardware & build provenance (instant registry lookup, avoids WMI stall)
$cpuName = try { (Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction Stop).ProcessorNameString.Trim() } catch { $env:PROCESSOR_IDENTIFIER }
$osCaption = try {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    "$($cv.ProductName) (Build $($cv.CurrentBuildNumber))"
} catch { [System.Environment]::OSVersion.VersionString }
$stockCommit = if (Test-Path "$Root\build_staging\jolt_stock\.commit") { (Get-Content "$Root\build_staging\jolt_stock\.commit" -Raw).Trim() } else { "ed003ce5" }
$forgeCommit = if (Test-Path "$Root\build_staging\jolt_forge\.commit") { (Get-Content "$Root\build_staging\jolt_forge\.commit" -Raw).Trim() } else { "2ae083f3" }

$envMeta = [ordered]@{
    timestamp_utc    = (Get-Date).ToUniversalTime().ToString("o")
    cpu              = $cpuName
    logical_threads  = [Environment]::ProcessorCount
    os               = $osCaption
    affinity_1t      = $Affinity1T
    affinity_4t      = $Affinity4T
    priority         = $Priority
    repeats          = $Repeats
    aggregation      = if ($Repeats -ge 3) { "median" } else { "mean" }
    allow_sleep      = $AllowSleep
    max_frames       = $MaxFrames
    demos            = $Demos
    engines          = [ordered]@{
        havok2025  = "Havok Physics 2025.1.1 r1 (hknp, SOLVER_TYPE_4ITERS_MEDIUM, VS2022 x64 Release)"
        jolt_forge = "Jolt Physics Forge-Refactoring ($forgeCommit, /arch:AVX2, Stage 3-6: stage4=31 stage5=63 stage6=63)"
        jolt_stock = "Jolt Physics Godot 4.7.2 Stock ($stockCommit, x64 SSE2 default, no AVX2)"
        bullet276  = "Bullet 2.76 (PhysicsTests/Externals/Bullet/bullet-2.76, VS2022 x64 Release, 1T)"
    }
}
$envMeta | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $ResultsRoot "environment.json") -Encoding UTF8

$medianArgs = if ($Repeats -ge 3) { @("--median-repeats") } else { @() }

function Invoke-BenchRun([string]$OutSubDir, [string]$Engines, [int]$Threads, [string]$Affinity, [string]$DemoSpec, [int]$Stage4, [int]$Stage5 = 63, [int]$Stage6 = 63, [switch]$Append) {
    $dir = Join-Path $ResultsRoot $OutSubDir
    New-Item -ItemType Directory -Force $dir | Out-Null
    $csv = Join-Path $dir "summary.csv"
    $args = @(
        "--headless",
        "--engines", $Engines,
        "--threads", $Threads,
        "--affinity", $Affinity,
        "--priority", $Priority,
        "--repeats", $Repeats,
        "--demos", $DemoSpec,
        "--allow-sleep", $AllowSleep,
        "--stage4", $Stage4,
        "--csv", $csv
    ) + $medianArgs
    if ($MaxFrames -gt 0) { $args += @("--max-frames", $MaxFrames) }
    if ($Append) { $args += @("--append-csv") }

    $env:PLAYFORGE_JOLT_STAGE5 = "$Stage5"
    $env:PLAYFORGE_JOLT_STAGE6 = "$Stage6"
    $env:PLAYFORGE_JOLT_PROFILE = "0"

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Write-Host ("=== Running {0} | engines={1} threads={2} affinity={3} s4={4} s5={5} s6={6} repeats={7} ===" -f $OutSubDir, $Engines, $Threads, $Affinity, $Stage4, $Stage5, $Stage6, $Repeats)
    & $Exe @args
    $ec = $LASTEXITCODE
    $sw.Stop()
    Write-Host ("=== Finished {0} in {1:F1}s (exit={2}) ===" -f $OutSubDir, $sw.Elapsed.TotalSeconds, $ec)
    if ($ec -ne 0) { throw "Benchmark run '$OutSubDir' had failures (exit=$ec)" }
}

if ($Suite -eq "all" -or $Suite -eq "1t") {
    Invoke-BenchRun -OutSubDir "1t_pcore" -Engines "havok2025,jolt-forge,jolt-stock,bullet276" -Threads 1 -Affinity $Affinity1T -DemoSpec $Demos -Stage4 31 -Stage5 63 -Stage6 63
}

if ($Suite -eq "all" -or $Suite -eq "4t") {
    Invoke-BenchRun -OutSubDir "4t_4pcore" -Engines "havok2025,jolt-forge,jolt-stock" -Threads 4 -Affinity $Affinity4T -DemoSpec $Demos -Stage4 31 -Stage5 63 -Stage6 63
}

if ($Suite -eq "all" -or $Suite -eq "ablation") {
    $ablationDemos = "24,29,34,40,41,44,46,47,48,55,58,62,67,68,70,71,73,74"
    $abDir = Join-Path $ResultsRoot "ablation"
    New-Item -ItemType Directory -Force $abDir | Out-Null
    $abCsv = Join-Path $abDir "summary.csv"
    if (Test-Path $abCsv) { Remove-Item -Force $abCsv }

    # 1T ablation: Stock SSE2 -> Stage 3 -> Stage 4B -> Stage 5 -> Stage 6
    Invoke-BenchRun -OutSubDir "ablation"         -Engines "jolt-stock" -Threads 1 -Affinity $Affinity1T -DemoSpec $ablationDemos -Stage4 0  -Stage5 0  -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s3_1t"   -Engines "jolt-forge" -Threads 1 -Affinity $Affinity1T -DemoSpec $ablationDemos -Stage4 0  -Stage5 0  -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s4b_1t"  -Engines "jolt-forge" -Threads 1 -Affinity $Affinity1T -DemoSpec $ablationDemos -Stage4 31 -Stage5 0  -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s5_1t"   -Engines "jolt-forge" -Threads 1 -Affinity $Affinity1T -DemoSpec $ablationDemos -Stage4 31 -Stage5 63 -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s6_1t"   -Engines "jolt-forge" -Threads 1 -Affinity $Affinity1T -DemoSpec $ablationDemos -Stage4 31 -Stage5 63 -Stage6 63

    # 4T ablation (4 P-cores 0x3C0)
    Invoke-BenchRun -OutSubDir "ablation_stock_4t" -Engines "jolt-stock" -Threads 4 -Affinity $Affinity4T -DemoSpec $ablationDemos -Stage4 0  -Stage5 0  -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s3_4t"    -Engines "jolt-forge" -Threads 4 -Affinity $Affinity4T -DemoSpec $ablationDemos -Stage4 0  -Stage5 0  -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s4b_4t"   -Engines "jolt-forge" -Threads 4 -Affinity $Affinity4T -DemoSpec $ablationDemos -Stage4 31 -Stage5 0  -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s5_4t"    -Engines "jolt-forge" -Threads 4 -Affinity $Affinity4T -DemoSpec $ablationDemos -Stage4 31 -Stage5 63 -Stage6 0
    Invoke-BenchRun -OutSubDir "ablation_s6_4t"    -Engines "jolt-forge" -Threads 4 -Affinity $Affinity4T -DemoSpec $ablationDemos -Stage4 31 -Stage5 63 -Stage6 63

    # Merge into unified results/ablation/summary.csv with explicit config column
    $merged = @()
    $map = @(
        @{ Path = "$ResultsRoot\ablation\summary.csv";          Config = "jolt-stock-sse2";    Threads = 1 },
        @{ Path = "$ResultsRoot\ablation_s3_1t\summary.csv";    Config = "jolt-forge-stage3";  Threads = 1 },
        @{ Path = "$ResultsRoot\ablation_s4b_1t\summary.csv";   Config = "jolt-forge-stage4b"; Threads = 1 },
        @{ Path = "$ResultsRoot\ablation_s5_1t\summary.csv";    Config = "jolt-forge-stage5";  Threads = 1 },
        @{ Path = "$ResultsRoot\ablation_s6_1t\summary.csv";    Config = "jolt-forge-stage6";  Threads = 1 },
        @{ Path = "$ResultsRoot\ablation_stock_4t\summary.csv"; Config = "jolt-stock-sse2";    Threads = 4 },
        @{ Path = "$ResultsRoot\ablation_s3_4t\summary.csv";    Config = "jolt-forge-stage3";  Threads = 4 },
        @{ Path = "$ResultsRoot\ablation_s4b_4t\summary.csv";   Config = "jolt-forge-stage4b"; Threads = 4 },
        @{ Path = "$ResultsRoot\ablation_s5_4t\summary.csv";    Config = "jolt-forge-stage5";  Threads = 4 },
        @{ Path = "$ResultsRoot\ablation_s6_4t\summary.csv";    Config = "jolt-forge-stage6";  Threads = 4 }
    )
    foreach ($item in $map) {
        if (Test-Path $item.Path) {
            foreach ($row in (Import-Csv $item.Path)) {
                $row.engine = $item.Config
                $merged += $row
            }
        }
    }
    $merged | Export-Csv -NoTypeInformation -Path $abCsv
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue `
        "$ResultsRoot\ablation_s3_1t", "$ResultsRoot\ablation_s4b_1t", "$ResultsRoot\ablation_s5_1t", "$ResultsRoot\ablation_s6_1t", `
        "$ResultsRoot\ablation_stock_4t", "$ResultsRoot\ablation_s3_4t", "$ResultsRoot\ablation_s4b_4t", "$ResultsRoot\ablation_s5_4t", "$ResultsRoot\ablation_s6_4t"
}

Write-Host ""
Write-Host "All requested benchmark suites completed. Outputs in: $ResultsRoot"
