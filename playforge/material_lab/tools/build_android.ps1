[CmdletBinding()]
param(
    [switch]$Benchmark,
    [string]$GodotConsole = $(if ($env:GODOT_4_7_2_CONSOLE) { $env:GODOT_4_7_2_CONSOLE } else { 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe' })
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$outputRoot = Join-Path $projectRoot 'results'
$outputApk = Join-Path $outputRoot $(if ($Benchmark) { 'MaterialLab-Benchmark.apk' } else { 'MaterialLab.apk' })
$sdkRoot = if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } elseif ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { 'D:\SDK\AndroidSDK' }
$javaRoot = if ($env:JAVA_HOME) { $env:JAVA_HOME } else { 'D:\SDK\jdk-17.0.15.6-hotspot' }

if (-not (Test-Path -LiteralPath $GodotConsole -PathType Leaf)) {
    throw "Godot 4.7.2 console executable not found: $GodotConsole"
}
if (-not (Test-Path -LiteralPath (Join-Path $sdkRoot 'platform-tools\adb.exe') -PathType Leaf)) {
    throw "Android SDK not found at $sdkRoot"
}
if (-not (Test-Path -LiteralPath (Join-Path $javaRoot 'bin\java.exe') -PathType Leaf)) {
    throw "Java 17 not found at $javaRoot"
}
$templateRoot = Join-Path $env:APPDATA 'Godot\export_templates\4.7.2.stable'
foreach ($template in @('android_debug.apk', 'android_release.apk')) {
    if (-not (Test-Path -LiteralPath (Join-Path $templateRoot $template) -PathType Leaf)) {
        throw "Godot 4.7.2 Android export template missing: $(Join-Path $templateRoot $template)"
    }
}

$tempRoot = Join-Path $env:TEMP ('material-lab-android-' + [guid]::NewGuid().ToString('N'))
$stageRoot = Join-Path $tempRoot 'project'
$tempOutput = Join-Path $stageRoot 'results\MaterialLab.apk'
$logRoot = Join-Path $tempRoot 'logs'
$oldAndroidHome = $env:ANDROID_HOME
$oldAndroidSdkRoot = $env:ANDROID_SDK_ROOT
$oldJavaHome = $env:JAVA_HOME
New-Item -ItemType Directory -Force -Path $stageRoot, $logRoot | Out-Null

function Invoke-GodotHeadless([string[]]$Arguments, [string]$LogName) {
    $stdout = Join-Path $logRoot ($LogName + '.out.log')
    $stderr = Join-Path $logRoot ($LogName + '.err.log')
    $argumentLine = ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '
    $process = Start-Process -FilePath $GodotConsole -ArgumentList $argumentLine -WindowStyle Hidden -Wait -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    if ($process.ExitCode -ne 0) {
        $tail = @()
        if (Test-Path -LiteralPath $stderr) { $tail += Get-Content -LiteralPath $stderr -Tail 40 }
        if (Test-Path -LiteralPath $stdout) { $tail += Get-Content -LiteralPath $stdout -Tail 40 }
        throw "Godot $LogName failed with exit code $($process.ExitCode).`n$($tail -join "`n")"
    }
}

try {
    foreach ($directory in @('addons', 'demo', 'samples', 'shaders')) {
        Copy-Item -LiteralPath (Join-Path $projectRoot $directory) -Destination $stageRoot -Recurse
    }
    Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Filter '*.md' | Remove-Item -Force
    Copy-Item -LiteralPath (Join-Path $projectRoot 'export_presets.cfg') -Destination $stageRoot

    if ($Benchmark) {
        $preset = Join-Path $stageRoot 'export_presets.cfg'
        (Get-Content -LiteralPath $preset -Raw).Replace('custom_features="gallery"', 'custom_features="gallery,lab_benchmark"').Replace('com.playforge.material_lab"', 'com.playforge.material_lab.benchmark"') | Set-Content -LiteralPath $preset -Encoding utf8
    }
    $projectText = Get-Content -LiteralPath (Join-Path $projectRoot 'project.godot') -Raw
    $projectText = [regex]::Replace($projectText, '(?m)^run/main_scene=.*$', 'run/main_scene="res://demo/gallery.tscn"')
    if ($projectText -notmatch 'run/main_scene="res://demo/gallery\.tscn"') {
        throw 'Could not set the staged gallery scene as the project entry scene.'
    }
    $projectText = $projectText -replace '(?m)^(\[display\]\r?\n)', ('$1window/handheld/orientation=0' + "`n" + 'window/stretch/aspect="expand"' + "`n")
    Set-Content -LiteralPath (Join-Path $stageRoot 'project.godot') -Value $projectText -Encoding utf8NoBOM
    New-Item -ItemType Directory -Force -Path (Split-Path $tempOutput -Parent) | Out-Null

    $env:ANDROID_HOME = $sdkRoot
    $env:ANDROID_SDK_ROOT = $sdkRoot
    $env:JAVA_HOME = $javaRoot
    Invoke-GodotHeadless @('--headless', '--editor', '--path', $stageRoot, '--import', '--quit') 'import'
    Invoke-GodotHeadless @('--headless', '--path', $stageRoot, '--export-debug', 'MaterialLab Android ARM64', $tempOutput) 'export'

    if (-not (Test-Path -LiteralPath $tempOutput -PathType Leaf)) {
        throw "Godot export completed without producing $tempOutput"
    }
    if ((Get-Item -LiteralPath $tempOutput).Length -lt 1MB) {
        throw 'Exported APK is unexpectedly small.'
    }
    New-Item -ItemType Directory -Force -Path $outputRoot | Out-Null
    Copy-Item -LiteralPath $tempOutput -Destination $outputApk -Force
    $apk = Get-Item -LiteralPath $outputApk
    Write-Output "Built $($apk.FullName) ($([math]::Round($apk.Length / 1MB, 1)) MiB)"
}
finally {
    $env:ANDROID_HOME = $oldAndroidHome
    $env:ANDROID_SDK_ROOT = $oldAndroidSdkRoot
    $env:JAVA_HOME = $oldJavaHome
    $resolvedTemp = [System.IO.Path]::GetFullPath($tempRoot)
    $resolvedBase = [System.IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') + '\'
    if ($resolvedTemp.StartsWith($resolvedBase, [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolvedTemp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
