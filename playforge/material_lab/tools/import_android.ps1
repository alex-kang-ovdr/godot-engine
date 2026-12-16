param([string]$Adb = "D:/SDK/AndroidSDK/platform-tools/adb.exe")
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot
$ids = foreach ($path in "samples/ids.gd","addons/playforge_material_lab/ids.gd") {
    foreach ($line in Get-Content (Join-Path $root $path)) {
        if ($line -match '^\s*"([^"]+)"') { $Matches[1] }
    }
}
if ($ids.Count -ne 73) { throw "Unexpected gallery catalog" }
$reports = @{}
foreach ($mode in "baseline","optimized") {
    $json = (& $Adb exec-out run-as com.playforge.material_lab.benchmark cat "files/$mode.json") -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "Device unavailable or benchmark incomplete" }
    $report = $json | ConvertFrom-Json
    if ($report.device -notlike "Android*" -or $report.instanced -ne ($mode -eq "optimized") -or
        $report.frames -ne 48 -or (Compare-Object $ids $report.items.PSObject.Properties.Name)) {
        throw "Invalid $mode report"
    }
    if ($report.run_id -notmatch '^[a-f0-9]{32}$') { throw "Missing benchmark run ID" }
    if ($mode -eq "baseline") {
        $baseline = $report
    } elseif ($baseline.run_id -ne $report.run_id -or $baseline.device -ne $report.device -or
              ($baseline.resolution -join 'x') -ne ($report.resolution -join 'x')) {
        throw "Incomplete benchmark pair"
    }
    foreach ($id in $ids) {
        $row = $report.items.$id
        if ($row.fps -le 0 -or $row.draw_calls -le 0 -or ($row.gpu_samples -gt 0 -and $row.gpu_ms -le 0)) {
            throw "Invalid measurement for $id"
        }
    }
    $reports[$mode] = $json
}
$directory = New-Item -ItemType Directory -Force -Path (Join-Path $root "results")
foreach ($mode in "baseline","optimized") {
    $path = Join-Path $directory.FullName "android-$mode.json"
    [IO.File]::WriteAllText("$path.tmp", $reports[$mode], [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath "$path.tmp" -Destination $path -Force
    Write-Output $path
}
