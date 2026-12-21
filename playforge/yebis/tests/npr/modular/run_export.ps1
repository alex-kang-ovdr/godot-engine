$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$work = Join-Path $projectRoot 'results\modular_work'
$source = 'F:\FabSamples\MarketplaceSamples\Content\StylizedModularChar'
$engine = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$out = Join-Path $projectRoot 'demo\npr\private\modular'

if (!(Test-Path -LiteralPath $source)) { throw "Missing source content: $source" }
if (!(Test-Path -LiteralPath $engine)) { throw "Missing UE 5.6 commandlet: $engine" }
New-Item -ItemType Directory -Force -Path (Join-Path $work 'Content'), (Join-Path $work 'Config'), $out | Out-Null
foreach ($dir in "$projectRoot/results","$projectRoot/demo/npr/private") {
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
Get-ChildItem $source -File -Recurse -Filter *.uasset | ForEach-Object {
    $dest = Join-Path "$work/Content/StylizedModularChar" $_.FullName.Substring($source.Length + 1)
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
}

$uproject = @'
{
  "FileVersion": 3,
  "EngineAssociation": "5.6",
  "Category": "",
  "Description": "Isolated Stylized Modular Character export project",
  "Modules": [],
  "Plugins": [
    { "Name": "PythonScriptPlugin", "Enabled": true },
    { "Name": "GLTFExporter", "Enabled": true },
    { "Name": "EditorScriptingUtilities", "Enabled": true }
  ]
}
'@
Set-Content -Encoding utf8 (Join-Path $work 'ModularExport.uproject') $uproject

$script = Join-Path $PSScriptRoot 'export_modular.py'
& $engine (Join-Path $work 'ModularExport.uproject') -run=pythonscript "-script=$script" -unattended -nullrhi
if ($LASTEXITCODE -ne 0) { throw "Unreal export commandlet failed with exit code $LASTEXITCODE" }
foreach ($name in @('face.glb','shirt_a.glb','shirt_b.glb','legs.glb','legs_b.glb','hands.glb','hair_a.glb','hair_b.glb',
                     'T_Body_C.png','T_Casual_C.png','T_Soldier_C.png','T_HairSet01_C.png','T_HairSet03_C.png')) {
    if (!(Test-Path "$out/$name") -or (Get-Item "$out/$name").Length -eq 0) { throw "Missing export $name" }
}
