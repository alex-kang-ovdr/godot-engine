param([string]$Water = 'F:\FabSamples\AssetPacks\CartoonW5aeeba5c4308V5\Content\CartoonWaterShader',
      [string]$Cel = 'F:\FabSamples\MarketplaceSamples\Content\AdvancedCelShader',
      [string]$Editor = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../../..").Path
$work = "$root/results/coast_work"
foreach ($dir in "$root/results","$root/demo/npr/private") {
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
New-Item -ItemType Directory -Force "$work/Config" | Out-Null
foreach ($pack in $Water,$Cel) {
    $names = if ($pack -eq $Cel) { 'PrintDots','watercolour_texture' } else {
        'SM_Rowboat','SM_Dock','SM_Rock','T_Rock_BC','T_FantasyHouse_BC','T_CartoonFoam_M','T_StylizedWater_Ocean_DP','T_WaterCaustic_M'
    }
    Get-ChildItem $pack -Recurse -File -Filter *.uasset | Where-Object BaseName -in $names | ForEach-Object {
        $target = Join-Path "$work/Content" $_.FullName.Substring((Split-Path $pack).Length + 1)
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $target -Force
    }
}
$project = "$work/CoastExport.uproject"
'{"FileVersion":3,"EngineAssociation":"5.6","Plugins":[{"Name":"PythonScriptPlugin","Enabled":true},{"Name":"GLTFExporter","Enabled":true}]}' | Set-Content -Encoding ascii $project
& $Editor $project -run=pythonscript "-script=$PSScriptRoot/export_coast.py" -unattended -nullrhi -stdout -FullStdOutLogOutput *> "$work/export.log"
if ($LASTEXITCODE -ne 0 -or !(Select-String -Quiet -Path "$work/export.log" -Pattern 'NPR_COAST_OK')) { throw "See $work/export.log" }

