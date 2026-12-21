$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$work = Join-Path $projectRoot 'results\polyart_work'
$source = 'F:\FabSamples\MarketplaceSamples\Content\ModularRPGHeroesPolyart'
$engine = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$out = Join-Path $projectRoot 'demo\npr\private\polyart'
$content = Join-Path $work 'Content\ModularRPGHeroesPolyart'
New-Item -ItemType Directory -Force -Path (Join-Path $work 'Config'), $out | Out-Null
foreach ($dir in "$projectRoot/results","$projectRoot/demo/npr/private") {
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
$meshFolder = Join-Path $content 'Meshes\ModularBodyParts'
New-Item -ItemType Directory -Force -Path $meshFolder | Out-Null
foreach ($name in 'UE4_Mannequin_Skeleton','RPGHeroes_PhysicsAsset') {
    Copy-Item "$source/Meshes/$name.uasset" "$content/Meshes" -Force
}
foreach ($name in @('Cloth06SK','ShoulderPad04SK','Shoe04SK','Glove04SK','Face01SK' ,'Cloth02SK','Glove01SK','Shoe01SK','Belt01SK','ShoulderPad01SK','Helm01SK','Helm04SK')) {
  Copy-Item (Join-Path $source ('Meshes\ModularBodyParts\' + $name + '.uasset')) $meshFolder -Force
}
$materials = Join-Path $content 'Materials'
New-Item -ItemType Directory -Force -Path $materials | Out-Null
Copy-Item (Join-Path $source 'Materials\*.uasset') $materials -Force
$textures = Join-Path $content 'Textures'
New-Item -ItemType Directory -Force -Path $textures | Out-Null
foreach ($name in @('BaseColorTex')) {
  Copy-Item (Join-Path $source ('Textures\' + $name + '.uasset')) $textures -Force
}
$uproject = @'
{
  "FileVersion": 3,
  "EngineAssociation": "5.6",
  "Category": "",
  "Description": "Temporary isolated Polyart modular hero export project",
  "Modules": [],
  "Plugins": [
    { "Name": "PythonScriptPlugin", "Enabled": true },
    { "Name": "GLTFExporter", "Enabled": true },
    { "Name": "EditorScriptingUtilities", "Enabled": true }
  ]
}
'@
Set-Content -Encoding utf8 (Join-Path $work 'PolyartExport.uproject') $uproject
$script = Join-Path $PSScriptRoot 'export_polyart.py'
& $engine (Join-Path $work 'PolyartExport.uproject') -run=pythonscript "-script=$script" -unattended -nullrhi
if ($LASTEXITCODE -ne 0) { throw "Unreal export failed with exit code $LASTEXITCODE" }
$expected = @('face','cloth','glove','shoe','belt','shoulder','helm_a','helm_b','cloth_b','shoulder_b','shoe_b','glove_b')
foreach ($name in $expected) {
  $path = Join-Path $out ($name + '.glb')
  if (!(Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -eq 0) { throw "Missing export: $path" }
}
Write-Host "Polyart modular export complete: $out"
