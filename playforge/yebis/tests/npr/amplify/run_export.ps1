$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
foreach ($folder in 'results','demo/npr/private') {
    $dir = Join-Path $projectRoot $folder
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
$work = Join-Path $projectRoot 'results\amplify_work'
$source = 'F:\FabSamples\MarketplaceSamples\Content\AmplifyLUTPack'
$engine = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$out = Join-Path $projectRoot 'demo\npr\private\amplify'

if (!(Test-Path -LiteralPath $source)) { throw "Missing AmplifyLUTPack source: $source" }
New-Item -ItemType Directory -Force -Path (Join-Path $work 'Content\AmplifyLUTPack'), (Join-Path $work 'Config'), $out | Out-Null
Get-ChildItem $source -Directory | ForEach-Object {
    $destination = Join-Path $work ('Content\AmplifyLUTPack\' + $_.Name)
    New-Item -ItemType Directory -Force -Path $destination | Out-Null
    Copy-Item (Join-Path $_.FullName '*.uasset') $destination -Force
}

$uproject = @'
{
  "FileVersion": 3,
  "EngineAssociation": "5.6",
  "Category": "",
  "Description": "Temporary isolated Amplify LUT export project",
  "Modules": [],
  "Plugins": [ { "Name": "PythonScriptPlugin", "Enabled": true } ]
}
'@
Set-Content -Encoding utf8 (Join-Path $work 'AmplifyLUTExport.uproject') $uproject
& $engine (Join-Path $work 'AmplifyLUTExport.uproject') -run=pythonscript "-script=$((Join-Path $PSScriptRoot 'export_amplify.py'))" -unattended -nullrhi
if ($LASTEXITCODE -ne 0) { throw "Unreal export commandlet failed with exit code $LASTEXITCODE" }
$pngs = @(Get-ChildItem $out -Recurse -Filter '*.png' -File)
if ($pngs.Count -eq 0) { throw "No LUT PNGs were exported: $out" }
if (!(Test-Path (Join-Path $out 'manifest.json'))) { throw 'Missing Amplify LUT manifest' }
Write-Host "Amplify LUT export complete: count=$($pngs.Count) path=$out"
