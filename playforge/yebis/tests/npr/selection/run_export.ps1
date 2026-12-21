param([string]$Source = 'F:\FabSamples\MarketplaceSamples\Content',
      [string]$Editor = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../../..").Path
$work = "$root/results/selection_work"
foreach ($dir in "$root/results","$root/demo/npr/private") {
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
New-Item -ItemType Directory -Force "$work/Config" | Out-Null
foreach ($relative in 'Chameleon/Materials/M_CustomDepthHighlighter','Chameleon/Materials/M_CustomDepthHighlighterClip',
    'Chameleon/MaterialFunctions/MF_SetBlending','Chameleon/MaterialFunctions/MF_DepthOnlyMasking',
    'TS_PostProcess/PostProcess/Functions/MF_TS_CustomDepthMask','TS_PostProcess/PostProcess/PPM_TS_Crosshatch',
    'TS_PostProcess/PostProcess/PPM_TS_Crosshatch_CustomDepth','TS_PostProcess/PostProcess/Instances/PPM_TS_Crosshatch_Inst',
    'TS_PostProcess/PostProcess/Instances/PPM_TS_Crosshatch_Larger','TS_PostProcess/PostProcess/Instances/PPM_TS_Crosshatch_Shadows') {
    $target = "$work/Content/$relative.uasset"
    New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
    Copy-Item -LiteralPath "$Source/$relative.uasset" -Destination $target -Force
}
$project = "$work/Selection.uproject"
'{"FileVersion":3,"EngineAssociation":"5.6","Plugins":[{"Name":"PythonScriptPlugin","Enabled":true}]}' | Set-Content -Encoding ascii $project
& $Editor $project -run=pythonscript "-script=$PSScriptRoot/export_selection.py" -unattended -nullrhi -stdout -FullStdOutLogOutput *> "$work/export.log"
if ($LASTEXITCODE -ne 0 -or !(Select-String -Quiet -Path "$work/export.log" -Pattern 'NPR_SELECTION_OK')) { throw "See $work/export.log" }
