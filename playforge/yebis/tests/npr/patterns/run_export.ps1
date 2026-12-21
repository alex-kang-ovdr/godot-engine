$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
foreach ($folder in 'results','demo/npr/private') {
    $dir = Join-Path $projectRoot $folder
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
$work = Join-Path $projectRoot 'results\patterns_work'
$source = 'F:\FabSamples\MarketplaceSamples\Content\StylizedMaterials'
$engine = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$out = Join-Path $projectRoot 'demo\npr\private\patterns'

New-Item -ItemType Directory -Force -Path `
  (Join-Path $work 'Content\StylizedMaterials\Textures\Halftone_Dot_Textures'), `
  (Join-Path $work 'Content\StylizedMaterials\Textures\Halftone_Line_Textures'), `
  (Join-Path $work 'Content\StylizedMaterials\Textures\PencilSketches'), `
  (Join-Path $work 'Config'), $out | Out-Null
foreach ($relative in @(
  'Textures\Halftone_Dot_Textures\T_Dot_1024_25_BC.uasset',
  'Textures\Halftone_Line_Textures\T_Line_256_25_BC.uasset',
  'Textures\PencilSketches\T_PencilSketches_25_BC.uasset'
)) {
  Copy-Item -LiteralPath (Join-Path $source $relative) -Destination (Join-Path $work ('Content\StylizedMaterials\' + $relative)) -Force
}

$uproject = @'
{
  "FileVersion": 3,
  "EngineAssociation": "5.6",
  "Category": "",
  "Description": "Temporary isolated StylizedMaterials texture export project",
  "Modules": [],
  "Plugins": [
    { "Name": "PythonScriptPlugin", "Enabled": true },
    { "Name": "EditorScriptingUtilities", "Enabled": true }
  ]
}
'@
Set-Content -Encoding utf8 (Join-Path $work 'PatternsExport.uproject') $uproject

$script = Join-Path $PSScriptRoot 'export_patterns.py'
& $engine (Join-Path $work 'PatternsExport.uproject') -run=pythonscript "-script=$script" -unattended -nullrhi
if ($LASTEXITCODE -ne 0) { throw "Unreal export commandlet failed with exit code $LASTEXITCODE" }
foreach ($file in @('dot_25.png', 'line_25.png', 'pencil_25.png')) {
  $path = Join-Path $out $file
  if (!(Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -eq 0) { throw "Missing export: $path" }
}
Write-Host "StylizedMaterials export complete: $out"
