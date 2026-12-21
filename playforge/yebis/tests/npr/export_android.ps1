param(
    [string] $GodotExe = 'D:\Github\GoDotProjects\Godot_v4.7.2-stable_win64_console.exe',
    [string] $AndroidSdk = 'D:\SDK\AndroidSDK',
    [string] $JavaHome = 'D:\SDK\jdk-17.0.15.6-hotspot',
    [string] $TemplateVersion = '4.7.2.stable',
    [string] $OutputPath
)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
if (-not $OutputPath) {
    $OutputPath = Join-Path $projectRoot 'results\npr.apk'
}
$OutputPath = [System.IO.Path]::GetFullPath($OutputPath)
$presetPath = Join-Path $projectRoot 'export_presets.cfg'

foreach ($requiredPath in @($GodotExe, $AndroidSdk, $JavaHome, $presetPath)) {
    if (-not (Test-Path -LiteralPath $requiredPath)) {
        throw "Required export path does not exist: $requiredPath"
    }
}

$profileRoot = Join-Path $env:TEMP 'GodotNprAndroidExportProfile'
$appDataRoot = Join-Path $profileRoot 'Roaming'
$localDataRoot = Join-Path $profileRoot 'Local'
$settingsDir = Join-Path $appDataRoot 'Godot'
New-Item -ItemType Directory -Force -Path $settingsDir, $localDataRoot | Out-Null
$settingsFile = Join-Path $settingsDir 'editor_settings-4.7.tres'
$templateSource = Join-Path (Join-Path $env:APPDATA "Godot\export_templates\$TemplateVersion") ''
$templateTarget = Join-Path $settingsDir "export_templates\$TemplateVersion"
New-Item -ItemType Directory -Force -Path $templateTarget | Out-Null
foreach ($templateName in @('android_debug.apk', 'android_release.apk')) {
    $sourceTemplate = Join-Path $templateSource $templateName
    if (-not (Test-Path -LiteralPath $sourceTemplate)) {
        throw "Godot Android export template is missing: $sourceTemplate"
    }
    Copy-Item -LiteralPath $sourceTemplate -Destination (Join-Path $templateTarget $templateName) -Force
}
$sdkSetting = $AndroidSdk.Replace('\', '/')
$javaSetting = $JavaHome.Replace('\', '/')
@"
[gd_resource type="EditorSettings" format=3]

[resource]
export/android/android_sdk_path = "$sdkSetting"
export/android/java_sdk_path = "$javaSetting"
"@ | Set-Content -LiteralPath $settingsFile -Encoding utf8

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutputPath) | Out-Null
$originalAndroidHome = $env:ANDROID_HOME
$originalAndroidSdkRoot = $env:ANDROID_SDK_ROOT
$originalJavaHome = $env:JAVA_HOME
$originalPath = $env:PATH
$originalAppData = $env:APPDATA
$originalLocalAppData = $env:LOCALAPPDATA
$env:ANDROID_HOME = $AndroidSdk
$env:ANDROID_SDK_ROOT = $AndroidSdk
$env:JAVA_HOME = $JavaHome
$env:PATH = (Join-Path $JavaHome 'bin') + ';' + (Join-Path $AndroidSdk 'platform-tools') + ';' + $env:PATH
$env:APPDATA = $appDataRoot
$env:LOCALAPPDATA = $localDataRoot

try {
    Push-Location $projectRoot
    try {
        $relativeOutputPath = [System.IO.Path]::GetRelativePath($projectRoot, $OutputPath)
        & $GodotExe --headless --path . --export-debug 'Android ARM64 Debug' $relativeOutputPath
        $exitCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }
} finally {
    $env:APPDATA = $originalAppData
    $env:LOCALAPPDATA = $originalLocalAppData
    $env:ANDROID_HOME = $originalAndroidHome
    $env:ANDROID_SDK_ROOT = $originalAndroidSdkRoot
    $env:JAVA_HOME = $originalJavaHome
    $env:PATH = $originalPath
}

if ($exitCode -ne 0) {
    throw "Godot Android export failed with exit code $exitCode"
}
if (-not (Test-Path -LiteralPath $OutputPath)) {
    throw "Godot exited successfully but did not create the APK: $OutputPath"
}
$apk = [IO.Compression.ZipFile]::OpenRead($OutputPath)
try {
    if ($apk.Entries.FullName -match '(^|/)(private|results)/|hayakawa|owl[.]glb|npr_colorama_luts') {
        throw 'Local samples or test output found in APK'
    }
    foreach ($shader in Get-ChildItem "$projectRoot/addons/playforge_yebis/shaders" -Filter '*.glsl') {
        $entry = $apk.GetEntry("assets/addons/playforge_yebis/shaders/$($shader.Name)")
        if (!$entry -or $entry.Length -ne $shader.Length) { throw "Missing shader source $($shader.Name)" }
    }
} finally {
    $apk.Dispose()
}
Get-Item -LiteralPath $OutputPath | Select-Object FullName, Length, LastWriteTime
