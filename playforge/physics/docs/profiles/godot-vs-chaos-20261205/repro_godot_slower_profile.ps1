<#
.SYNOPSIS
  Godot-Forge(Jolt) vs UE 5.6.1 Chaos Engine-Opt 열위 케이스 재현 프로파일러.
  P-Core(0xFFFF) 고정, 1280x800, Seed=1337, Size 144(21,319블록) 동일 조건으로
  1T Drop/Blast, 16T Blast Sleep OFF, vel_steps(2/4/6/10) 선형 분해를 자동 계측한다.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\repro_godot_slower_profile.ps1 -Mode Quick
  powershell -NoProfile -ExecutionPolicy Bypass -File .\repro_godot_slower_profile.ps1 -Mode Full
  powershell -NoProfile -ExecutionPolicy Bypass -File .\repro_godot_slower_profile.ps1 -Mode Decomp
#>
param(
    [ValidateSet("Quick", "Full", "Decomp")]
    [string]$Mode = "Quick",
    [string]$GodotExe = "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics\bin\godot.windows.template_release.x86_64.console.exe",
    [string]$ProjectDir = "D:\Github\GoDotProjects-worktrees\Forge-ISM-profile\ISMProfile\godot",
    [string]$OutDir = "C:\Temp\GodotSlowerRepro",
    [int]$AffinityMask = 0xFFFF,
    [double]$MeasureSeconds = 5.0
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $GodotExe)) {
    throw "Godot executable not found: $GodotExe"
}
if (-not (Test-Path (Join-Path $ProjectDir "project.godot"))) {
    throw "ISMProfile Godot project not found: $ProjectDir"
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$cases = @()
if ($Mode -eq "Quick") {
    $cases = @(
        @{ Name = "1t-drop-on-noprof";      Threads = 1;  Sleep = 1; Exp = 0.0; Vel = 0;  Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "16t-blast-off-noprof";   Threads = 16; Sleep = 0; Exp = 1.5; Vel = 0;  Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "16t-blast-off-joltprof"; Threads = 16; Sleep = 0; Exp = 1.5; Vel = 0;  Pos = 0; Prof = 1; Warmup = 0.5; Sec = $MeasureSeconds }
    )
} elseif ($Mode -eq "Decomp") {
    $cases = @(
        @{ Name = "16t-bloff-s2";  Threads = 16; Sleep = 0; Exp = 1.5; Vel = 2;  Pos = 1; Prof = 1; Warmup = 0.5; Sec = 4.5 },
        @{ Name = "16t-bloff-s4";  Threads = 16; Sleep = 0; Exp = 1.5; Vel = 4;  Pos = 1; Prof = 1; Warmup = 0.5; Sec = 4.5 },
        @{ Name = "16t-bloff-s6";  Threads = 16; Sleep = 0; Exp = 1.5; Vel = 6;  Pos = 1; Prof = 1; Warmup = 0.5; Sec = 4.5 },
        @{ Name = "16t-bloff-s10"; Threads = 16; Sleep = 0; Exp = 1.5; Vel = 10; Pos = 2; Prof = 1; Warmup = 0.5; Sec = 4.5 },
        @{ Name = "1t-bloff-s2";   Threads = 1;  Sleep = 0; Exp = 1.5; Vel = 2;  Pos = 1; Prof = 1; Warmup = 0.5; Sec = 4.5 },
        @{ Name = "1t-bloff-s6";   Threads = 1;  Sleep = 0; Exp = 1.5; Vel = 6;  Pos = 1; Prof = 1; Warmup = 0.5; Sec = 4.5 }
    )
} else {
    $cases = @(
        @{ Name = "16t-drop-on-noprof";     Threads = 16; Sleep = 1; Exp = 0.0; Vel = 0; Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "16t-blast-on-noprof";    Threads = 16; Sleep = 1; Exp = 1.5; Vel = 0; Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "16t-blast-off-noprof";   Threads = 16; Sleep = 0; Exp = 1.5; Vel = 0; Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "1t-drop-on-noprof";      Threads = 1;  Sleep = 1; Exp = 0.0; Vel = 0; Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "1t-blast-on-noprof";     Threads = 1;  Sleep = 1; Exp = 1.5; Vel = 0; Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "1t-blast-off-noprof";    Threads = 1;  Sleep = 0; Exp = 1.5; Vel = 0; Pos = 0; Prof = 0; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "16t-blast-off-joltprof"; Threads = 16; Sleep = 0; Exp = 1.5; Vel = 0; Pos = 0; Prof = 1; Warmup = 0.5; Sec = $MeasureSeconds },
        @{ Name = "1t-drop-on-joltprof";    Threads = 1;  Sleep = 1; Exp = 0.0; Vel = 0; Pos = 0; Prof = 1; Warmup = 0.5; Sec = $MeasureSeconds }
    )
}

$results = @()
$prevProf = $env:PLAYFORGE_JOLT_PROFILE
try {
    foreach ($c in $cases) {
        $caseOut = Join-Path $OutDir $c.Name
        New-Item -ItemType Directory -Force -Path $caseOut | Out-Null
        $stdoutPath = Join-Path $caseOut "stdout.log"
        $stderrPath = Join-Path $caseOut "stderr.log"

        $env:PLAYFORGE_JOLT_PROFILE = if ($c.Prof -eq 1) { "1" } else { "" }

        $argList = @(
            "--path", $ProjectDir, "--",
            "--modes=ISM", "--physics=dynamic", "--sync=batch",
            "--sizes=144", "--repeats=1",
            "--warmup=$($c.Warmup)", "--seconds=$($c.Sec)",
            "--seed=1337", "--width=1280", "--height=800",
            "--threads=$($c.Threads)", "--sleep=$($c.Sleep)",
            "--out=$caseOut"
        )
        if ($c.Exp -gt 0.0) {
            $argList += @("--explode-at=$($c.Exp)", "--explode-vel=25")
        }
        if ($c.Vel -gt 0) {
            $argList += @("--vel-steps=$($c.Vel)", "--pos-steps=$($c.Pos)")
        }

        Write-Host "[RUN] $($c.Name) (threads=$($c.Threads), sleep=$($c.Sleep), exp=$($c.Exp), prof=$($c.Prof))"
        $p = Start-Process -FilePath $GodotExe -ArgumentList $argList -NoNewWindow -PassThru `
            -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
        try { $p.ProcessorAffinity = [IntPtr]$AffinityMask } catch {}
        $p.WaitForExit()

        $csvPath = Join-Path $caseOut "summary.csv"
        if (Test-Path $csvPath) {
            $row = Import-Csv $csvPath | Select-Object -First 1
            $results += [PSCustomObject]@{
                Case        = $c.Name
                Threads     = $c.Threads
                Prof        = $c.Prof
                BuildMs     = [math]::Round([double]$row.build_submit_ms, 1)
                FrameP50    = [math]::Round([double]$row.frame_p50_ms, 2)
                FrameMean   = [math]::Round([double]$row.frame_mean_ms, 2)
                FrameP95    = [math]::Round([double]$row.frame_p95_ms, 2)
                Hitches50   = [int]$row.hitches_over_50ms
                PhysTicks   = [int]$row.physics_ticks
                StepP50     = [math]::Round([double]$row.physics_step_p50_ms, 2)
                StepP95     = [math]::Round([double]$row.physics_step_p95_ms, 2)
                VisSyncP50  = [math]::Round([double]$row.visual_sync_p50_ms, 3)
                VisSyncTot  = [math]::Round([double]$row.visual_sync_total_ms, 1)
                MemMB       = [math]::Round([double]$row.process_memory_mb, 1)
            }
        }
        if ($c.Prof -eq 1 -and (Test-Path $stdoutPath)) {
            Write-Host "  --- JOLT_PROF samples ($($c.Name)) ---"
            Get-Content $stdoutPath | Select-String -Pattern "JOLT_PROF tick=(10|60|100|110|150|160|170|180)\b" | ForEach-Object { Write-Host "  $_" }
        }
    }
} finally {
    $env:PLAYFORGE_JOLT_PROFILE = $prevProf
}

Write-Host "`n=== Repro Summary ($Mode) ==="
$results | Format-Table -AutoSize
$summaryOut = Join-Path $OutDir "repro_summary_$Mode.csv"
$results | Export-Csv -NoTypeInformation -Encoding UTF8 -Path $summaryOut
Write-Host "Saved summary: $summaryOut"
