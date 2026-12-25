param([switch]$Repair,[switch]$Studio)
$ErrorActionPreference = 'Stop'
$sample = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$studioRoot = (Resolve-Path (Join-Path $sample '..\..')).Path
$engine = Join-Path $studioRoot 'engine\Godot_v4.8-stable_win64_console.exe'
$destination = Join-Path $studioRoot 'test-results\tearing\cutting'
if ($Repair) { $destination = Join-Path $studioRoot 'test-results\tearing\repair' }
if ($Studio) { $destination = Join-Path $studioRoot 'test-results\tearing\studio' }
New-Item -ItemType Directory -Path $destination -Force | Out-Null
$log = Join-Path $destination 'gpu.log'
$stderr = Join-Path $destination 'gpu.stderr.log'
$ffmpeg = (Get-Command 'ffmpeg.exe' -ErrorAction Stop).Source

$arguments = '--path . --rendering-method forward_plus --display-driver windows --position -18000,-18000 --resolution 1440x900 --script res://tests/cutting_lab_test.gd -- movie'
if ($Repair) { $arguments = $arguments.Replace('cutting_lab_test.gd','repair_view.gd') }
if ($Studio) { $arguments = $arguments.Replace('cutting_lab_test.gd','studio_view.gd') }
$process = Start-Process -FilePath $engine -WorkingDirectory $sample -ArgumentList $arguments -Wait -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $stderr
$report = Get-Content -Raw -LiteralPath $log
if ($process.ExitCode -ne 0 -or (Get-Item -LiteralPath $stderr).Length -or $report -notmatch 'CUTTING LAB frames=([1-9][0-9]*) errors=0') {
    throw "Check $log and $stderr"
}
$frames = [int]$Matches[1]
$video = Start-Process -FilePath $ffmpeg -WorkingDirectory $destination -WindowStyle Hidden -Wait -PassThru -ArgumentList "-nostdin -hide_banner -loglevel error -y -framerate 24 -start_number 0 -i frames/%04d.jpg -frames:v $frames -vf scale=in_range=full:out_range=tv:out_color_matrix=bt709 -c:v libx264 -preset medium -crf 16 -pix_fmt yuv420p -colorspace bt709 -color_trc bt709 -color_primaries bt709 -movflags +faststart EzCloth-Cutting.mp4" -RedirectStandardError (Join-Path $destination 'encode.log')
if ($video.ExitCode -ne 0) { throw "Encoding failed in $destination" }
Write-Output $report
Get-Item -LiteralPath (Join-Path $destination 'EzCloth-Cutting.mp4') | Select-Object FullName,Length
