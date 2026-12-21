param([string]$Source = 'F:\FabSamples\MarketplaceSamples\Content',
      [string]$Editor = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../../..").Path
$work = "$root/results/environment_work"
New-Item -ItemType Directory -Force "$work/Config" | Out-Null
foreach ($dir in "$root/results","$root/demo/npr/private") {
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}
foreach ($pack in '_StylizedLowPolyEnvironment','HandPaintedEnvironment') {
    Get-ChildItem "$Source/$pack" -File -Recurse -Filter *.uasset | ForEach-Object {
        if ($pack -eq 'HandPaintedEnvironment' -and $_.BaseName -notmatch '^(Small_house|Barrel|Well|Fence|Rock_1|Rocks_1_2)(_|$)') { return }
        $target = Join-Path "$work/Content" $_.FullName.Substring($Source.TrimEnd('\').Length + 1)
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath $_.FullName -Destination $target -Force
    }
}
$project = "$work/EnvironmentExport.uproject"
'{"FileVersion":3,"EngineAssociation":"5.6","Plugins":[{"Name":"PythonScriptPlugin","Enabled":true},{"Name":"GLTFExporter","Enabled":true}]}' | Set-Content -Encoding ascii $project
& $Editor $project -run=pythonscript "-script=$PSScriptRoot/export_environment.py" -unattended -nullrhi -stdout -FullStdOutLogOutput *> "$work/export.log"
if ($LASTEXITCODE -ne 0 -or !(Select-String -Quiet -Path "$work/export.log" -Pattern 'NPR_ENV_OK')) { throw "See $work/export.log" }
