param(
    [string]$GodotExe = 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe',
    [switch]$Full,
    [switch]$LocalSamples
)
$ErrorActionPreference = 'Stop'
Push-Location (Resolve-Path (Join-Path $PSScriptRoot '../..'))
function Invoke-NprCheck([string]$Name, [string]$Marker, [string[]]$Arguments) {
    $log = "results/$Name.log"
    & $GodotExe --path . @Arguments *> $log
    if ($LASTEXITCODE -ne 0 -or (Select-String -Path $log -Pattern 'ERROR:|WARNING:|NPR_CAPTURE_FAILED') -or
        !(Select-String -Path $log -SimpleMatch $Marker)) {
        throw "Check failed in $log"
    }
    Write-Output "PASS $Name"
}
try {
    New-Item -ItemType Directory -Force results | Out-Null
    New-Item -ItemType File -Force results/.gdignore | Out-Null
    Invoke-NprCheck 'contracts' 'ALL_CONTRACTS_PASSED' @('--headless','-s','res://tests/test_yebis_zone_a_contracts.gd')
    foreach ($method in 'mobile','gl_compatibility','forward_plus') {
        $base = @('--rendering-method',$method,'--disable-vsync','--quit-after','500','-s')
        Invoke-NprCheck $method 'NPR_CAPTURE_OK' ($base + 'res://tests/npr/capture.gd')
        Invoke-NprCheck "features_$method" 'NPR_FEATURE_FAILURES=0' ($base + 'res://tests/npr/features.gd')
    }
    Invoke-NprCheck 'furnace' 'NPR_FURNACE PASS' @('--rendering-method','mobile','--quit-after','120','-s','res://tests/npr/furnace.gd')
    if ($LocalSamples) {
        Invoke-NprCheck 'luts' 'failures=0' @('--headless','-s','res://tests/npr/luts.gd')
        Invoke-NprCheck 'ports' 'NPR_PORTS_DONE errors=0' @('--rendering-method','mobile','-s','res://tests/npr/ports.gd','--quit-after','350')
        Invoke-NprCheck 'next_mobile' 'NPR_NEXT_DONE errors=0' @('--rendering-method','mobile','-s','res://tests/npr/next_ports.gd','--quit-after','250')
        foreach ($method in 'gl_compatibility','forward_plus','mobile') {
            Invoke-NprCheck "final_$method" 'NPR_FINAL_DONE errors=0' @('--rendering-method',$method,'--disable-vsync','-s','res://tests/npr/final_ports.gd','--quit-after','360')
        }
        Invoke-NprCheck 'local' 'NPR_LOCAL_DONE errors=0' @('--rendering-method','mobile','-s','res://tests/npr/local.gd','--quit-after','320')
        if (Select-String -Path results/local.log -Pattern 'NPR_LOCAL_SKIP') { throw 'Missing local GLB' }
    }
    $run = if ($Full) { 'full_mobile' } else { 'bench_mobile' }
    $options = @('--rendering-method','mobile','--disable-vsync','-s','res://tests/npr/bench.gd','--','--out',"res://results/$run.json")
    if (!$Full) { $options += '--quick' }
    Invoke-NprCheck $run 'NPR_BENCH_SAVED' $options
    $report = Get-Content "results/$run.json" -Raw | ConvertFrom-Json
    if ($report.results.Count -ne 28) { throw 'Expected 28 results' }
    foreach ($case in $report.results) {
        if ($case.sample_count -ne ($report.settings.sample_frames_per_repeat * $report.settings.repeats) -or $case.wall_ms.median -le 0) {
            throw "Invalid samples in $($case.case)"
        }
    }
} finally {
    Pop-Location
}
