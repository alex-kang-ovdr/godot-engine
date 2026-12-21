param(
    [string] $ZipPath = 'F:\FabSamples\CiciToonCharacterShader\CiciToonCharacterShader.zip',
    [string] $UnrealCmd = 'C:\Epic Games\UE_5.6\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
foreach ($folder in 'results','demo/npr/private') {
    $localDir = Join-Path $projectRoot $folder
    New-Item -ItemType Directory -Force -Path $localDir | Out-Null
    $marker = Join-Path $localDir '.gdignore'
    if (!(Test-Path -LiteralPath $marker)) { New-Item -ItemType File -Path $marker | Out-Null }
}

$workRoot = Join-Path $projectRoot 'results\cici_work'
$outputRoot = Join-Path $projectRoot 'demo\npr\private\cici'
$contentRoot = Join-Path $workRoot 'Content'
$projectFile = Join-Path $workRoot 'CiciExport.uproject'
$pythonScript = Join-Path $PSScriptRoot 'export_hayakawa.py'
$prefix = 'Content/CiciToonCharacterShaderPak/'

foreach ($requiredPath in @($ZipPath, $UnrealCmd, $pythonScript)) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
        throw "Required export input does not exist: $requiredPath"
    }
}

New-Item -ItemType Directory -Force -Path $contentRoot, $outputRoot | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
try {
    foreach ($entry in $archive.Entries) {
        if (-not $entry.FullName.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -or $entry.FullName.EndsWith('/')) {
            continue
        }
        $relativePath = $entry.FullName.Substring('Content/'.Length).Replace('/', '\')
        $destination = [System.IO.Path]::GetFullPath((Join-Path $contentRoot $relativePath))
        $safeRoot = [System.IO.Path]::GetFullPath($contentRoot) + [System.IO.Path]::DirectorySeparatorChar
        if (-not $destination.StartsWith($safeRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Archive entry escaped the isolated project: $($entry.FullName)"
        }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destination, $true)
    }
} finally {
    $archive.Dispose()
}

@'
{
  "FileVersion": 3,
  "EngineAssociation": "5.6",
  "Category": "",
  "Description": "Isolated Hayakawa asset inspection and export project",
  "Plugins": [
    { "Name": "PythonScriptPlugin", "Enabled": true },
    { "Name": "GLTFExporter", "Enabled": true }
  ]
}
'@ | Set-Content -LiteralPath $projectFile -Encoding utf8

$originalCiciExportRoot = $env:CICI_EXPORT_ROOT
$env:CICI_EXPORT_ROOT = $outputRoot
Push-Location $workRoot
try {
    & $UnrealCmd $projectFile -run=pythonscript "-script=$pythonScript" -unattended -nop4 -nosplash -stdout -FullStdOutLogOutput
    $exitCode = $LASTEXITCODE
} finally {
    Pop-Location
    if ($null -eq $originalCiciExportRoot) {
        Remove-Item Env:CICI_EXPORT_ROOT -ErrorAction SilentlyContinue
    } else {
        $env:CICI_EXPORT_ROOT = $originalCiciExportRoot
    }
}

if ($exitCode -ne 0) {
    throw "Unreal export failed with exit code $exitCode"
}
Get-ChildItem -LiteralPath $outputRoot -Recurse -File | Select-Object FullName, Length
