$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ptRoot = Split-Path -Parent $scriptDir
$toolsRoot = Join-Path $ptRoot "build_staging\tools"
$nodeDir = Join-Path $toolsRoot "node24"
$nodeExe = Join-Path $nodeDir "node.exe"
$npmCmd = Join-Path $nodeDir "npm.cmd"
$faPrefix = Join-Path $toolsRoot "fast-anything"
$faCli = Join-Path $faPrefix "node_modules\@el4cteo\fast-anything\dist\cli.js"

$nodeVersion = "v24.24.0"
$nodeSha256 = "97CDE0E6F2BFC44422CDB37EA507CA06F257B8BD70852EE532D44684E46561FC"
$nodeUrl = "https://nodejs.org/dist/$nodeVersion/node-$nodeVersion-win-x64.zip"
$faVersion = "4.0.1"

if (-not (Test-Path $nodeExe)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Force $toolsRoot | Out-Null
    $zipPath = Join-Path $toolsRoot "node-$nodeVersion-win-x64.zip"
    Write-Host "[fast-anything] Downloading portable Node $nodeVersion..."
    Invoke-WebRequest -Uri $nodeUrl -OutFile $zipPath -UseBasicParsing
    $actual = (Get-FileHash $zipPath -Algorithm SHA256).Hash
    if ($actual -ne $nodeSha256) {
        Remove-Item -Force $zipPath -ErrorAction SilentlyContinue
        throw "SHA256 mismatch for Node $nodeVersion : expected $nodeSha256 got $actual"
    }
    $extractTmp = Join-Path $toolsRoot "node_extract_tmp"
    if (Test-Path $extractTmp) { Remove-Item -Recurse -Force $extractTmp }
    Expand-Archive -Path $zipPath -DestinationPath $extractTmp -Force
    $inner = Join-Path $extractTmp "node-$nodeVersion-win-x64"
    Move-Item -Path $inner -Destination $nodeDir -Force
    Remove-Item -Recurse -Force $extractTmp -ErrorAction SilentlyContinue
    Remove-Item -Force $zipPath -ErrorAction SilentlyContinue
}

$env:PATH = "$nodeDir;$env:PATH"

if (-not (Test-Path $faCli)) {
    New-Item -ItemType Directory -Force $faPrefix | Out-Null
    Write-Host "[fast-anything] Installing @el4cteo/fast-anything@$faVersion..."
    & $npmCmd install --prefix $faPrefix --no-audit --no-fund "@el4cteo/fast-anything@$faVersion"
    if ($LASTEXITCODE -ne 0) {
        throw "npm install @el4cteo/fast-anything@$faVersion failed with exit code $LASTEXITCODE"
    }
}

& $nodeExe $faCli @args
exit $LASTEXITCODE
