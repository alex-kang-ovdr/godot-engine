param(
    [string]$Source = 'F:\FabSamples\AssetPacks\CartoonFc5614564db6dV1',
    [string]$Editor = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../../..").Path
$work = Join-Path $root 'results/fairy_work'
foreach ($dir in "$root/results","$root/demo/npr/private") {
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
$content = Join-Path $work 'Content' 
$marker = Join-Path $work '.source-ready'
New-Item -ItemType Directory -Force (Join-Path $work 'Config'), $content, (Join-Path $root 'demo/npr/private/fairy') | Out-Null
if (!(Test-Path (Join-Path $Source 'Content/CartoonFairyKingdom'))) { throw "CartoonFairyKingdom source not found under $Source" }
if (!(Test-Path $marker)) {
    Copy-Item -LiteralPath (Join-Path $Source 'Content/CartoonFairyKingdom') -Destination $content -Recurse -Force
    New-Item -ItemType File -Path $marker | Out-Null
}
$project = Join-Path $work 'FairyExport.uproject'
'{"FileVersion":3,"EngineAssociation":"5.6","Plugins":[{"Name":"PythonScriptPlugin","Enabled":true},{"Name":"GLTFExporter","Enabled":true}]}' | Set-Content -Encoding ascii $project
if (!(Test-Path $Editor)) { throw "UE 5.6 commandlet not found: $Editor" }
& $Editor $project -run=pythonscript "-script=$PSScriptRoot/export_fairy.py" -unattended -nullrhi -stdout -FullStdOutLogOutput *> (Join-Path $work 'export.log')
if ($LASTEXITCODE -ne 0 -or !(Select-String -Quiet -Path (Join-Path $work 'export.log') -Pattern 'NPR_FAIRY_OK')) { throw "See $(Join-Path $work 'export.log')" }
