$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
foreach ($folder in 'results','demo/npr/private') {
    $localDir = Join-Path $projectRoot $folder
    New-Item -ItemType Directory -Force -Path $localDir | Out-Null
    $marker = Join-Path $localDir '.gdignore'
    if (!(Test-Path -LiteralPath $marker)) { New-Item -ItemType File -Path $marker | Out-Null }
}

$work = Join-Path $projectRoot 'results\owl_work'
$source = 'F:\FabSamples\AssetPacks\CartoonOe5f80e759b79V1\Content\Cartoon_Owl_Animated_3D_Model'
$engine = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
$out = Join-Path $projectRoot 'demo\npr\private\owl'

New-Item -ItemType Directory -Force -Path `
  (Join-Path $work 'Content\Cartoon_Owl_Animated_3D_Model\Objects'), `
  (Join-Path $work 'Content\Cartoon_Owl_Animated_3D_Model\Materials'), `
  (Join-Path $work 'Content\Cartoon_Owl_Animated_3D_Model\Textures'), `
  (Join-Path $work 'Config'), $out | Out-Null
Copy-Item (Join-Path $source 'Objects\*.uasset') (Join-Path $work 'Content\Cartoon_Owl_Animated_3D_Model\Objects') -Force
Copy-Item (Join-Path $source 'Materials\*.uasset') (Join-Path $work 'Content\Cartoon_Owl_Animated_3D_Model\Materials') -Force
Copy-Item (Join-Path $source 'Textures\*.uasset') (Join-Path $work 'Content\Cartoon_Owl_Animated_3D_Model\Textures') -Force

$uproject = @'
{
  "FileVersion": 3,
  "EngineAssociation": "5.6",
  "Category": "",
  "Description": "Temporary isolated owl asset export project",
  "Modules": [],
  "Plugins": [
    { "Name": "PythonScriptPlugin", "Enabled": true },
    { "Name": "GLTFExporter", "Enabled": true },
    { "Name": "EditorScriptingUtilities", "Enabled": true }
  ]
}
'@
Set-Content -Encoding utf8 (Join-Path $work 'OwlExport.uproject') $uproject

$script = Join-Path $PSScriptRoot 'export_owl.py'
& $engine (Join-Path $work 'OwlExport.uproject') -run=pythonscript "-script=$script" -unattended -nullrhi
if ($LASTEXITCODE -ne 0) { throw "Unreal export commandlet failed with exit code $LASTEXITCODE" }
foreach ($file in @('owl.glb', 'albedo.png')) {
  $path = Join-Path $out $file
  if (!(Test-Path $path) -or (Get-Item $path).Length -eq 0) { throw "Missing export: $path" }
}
Write-Host "Owl export complete: $out"
