param([string]$Source = 'F:\FabSamples\AssetPacks\CartoonHe6895c3da8bfV5\Content',
      [string]$Editor = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../../..").Path
$work = "$root/results/house_work"
New-Item -ItemType Directory -Force "$work/Config" | Out-Null
foreach ($dir in "$root/results","$root/demo/npr/private") {
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (!(Test-Path "$dir/.gdignore")) { New-Item -ItemType File "$dir/.gdignore" | Out-Null }
}

# A single building mesh needs its material and texture references to resolve.
$sourceRoot = Join-Path $Source 'Cartoon_house'
$paths = @(
    'Meshes/Exterior/SM_CH_Exterior_House.uasset',
    'Materials',
    'Textures'
)
foreach ($relative in $paths) {
    $from = Join-Path $sourceRoot $relative
    if (Test-Path $from -PathType Container) {
        Get-ChildItem $from -File -Recurse -Filter *.uasset | ForEach-Object {
            $rel = $_.FullName.Substring($Source.TrimEnd('\').Length + 1)
            $target = Join-Path "$work/Content" $rel
            New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
            Copy-Item -LiteralPath $_.FullName -Destination $target -Force
        }
    } else {
        $rel = $from.Substring($Source.TrimEnd('\').Length + 1)
        $target = Join-Path "$work/Content" $rel
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath $from -Destination $target -Force
    }
}

$project = "$work/HouseExport.uproject"
'{"FileVersion":3,"EngineAssociation":"5.6","Plugins":[{"Name":"PythonScriptPlugin","Enabled":true},{"Name":"GLTFExporter","Enabled":true}]}' | Set-Content -Encoding ascii $project
& $Editor $project -run=pythonscript "-script=$PSScriptRoot/export_house.py" -unattended -nullrhi -stdout -FullStdOutLogOutput *> "$work/export.log"
if ($LASTEXITCODE -ne 0 -or !(Select-String -Quiet -Path "$work/export.log" -Pattern 'NPR_HOUSE_OK')) { throw "See $work/export.log" }
