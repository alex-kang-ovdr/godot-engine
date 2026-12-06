param(
    [string]$ForgeGodot = "",
    [string]$StockGodot = "$env:APPDATA\Godot\export_templates\4.7.2.stable\windows_release_x86_64_console.exe",
    [string]$Demos = "34,41,42,45,46,71,77,81,83,85",
    [int]$Ticks = 180,
    [switch]$Headless,
    [switch]$Shots
)

$ErrorActionPreference = "Stop"
$projDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ForgeGodot)) {
    $candidateRepo = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $projDir))
    $candBin = Join-Path $candidateRepo "bin\godot.windows.template_release.x86_64.console.exe"
    $ForgeGodot = if (Test-Path $candBin) { $candBin } else { "D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics\bin\godot.windows.template_release.x86_64.console.exe" }
}
$resRoot = Join-Path $projDir "results"
New-Item -ItemType Directory -Force $resRoot | Out-Null

$runs = @(
    @{ Tag = "Godot-Forge-Win-4T"; Bin = $ForgeGodot; Threads = "4" },
    @{ Tag = "Godot-Forge-Win-Max"; Bin = $ForgeGodot; Threads = "" },
    @{ Tag = "Godot-Stock-Win"; Bin = $StockGodot; Threads = "" }
)

foreach ($r in $runs) {
    if (-not (Test-Path $r.Bin)) {
        Write-Warning "Skipping $($r.Tag): binary not found at $($r.Bin)"
        continue
    }
    $outDir = Join-Path $resRoot $r.Tag
    New-Item -ItemType Directory -Force $outDir | Out-Null

    if ($r.Threads -ne "") { $env:PLAYFORGE_PHYSICS_THREADS = $r.Threads } else { Remove-Item Env:PLAYFORGE_PHYSICS_THREADS -ErrorAction SilentlyContinue }

    Push-Location $projDir
    $args = @()
    if ($Headless) { $args += "--headless" }
    $args += @("--", "--bench", "--quit", "--tag=$($r.Tag)", "--demos=$Demos", "--ticks=$Ticks", "--out=$outDir")
    if ($Shots -and -not $Headless) { $args += "--shots" }

    Write-Host "=== Running $($r.Tag) ==="
    & $r.Bin @args 2>&1 | Tee-Object -FilePath (Join-Path $outDir "console.log") | Select-String -Pattern "GODOT_BENCH|ERROR"
    Pop-Location
}
Remove-Item Env:PLAYFORGE_PHYSICS_THREADS -ErrorAction SilentlyContinue
