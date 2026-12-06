param(
    [string]$SdkRoot = "D:\SDK\AndroidSDK",
    [string]$NdkVersion = "25.2.9519653",
    [string]$BuildToolsVersion = "35.0.1",
    [string]$CompileSdk = "android-35",
    [string]$JavaHome = "D:\SDK\jdk-17.0.15.6-hotspot",
    [string[]]$Abis = @("arm64-v8a", "x86_64"),
    [switch]$SkipNative
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$appDir    = Join-Path $scriptDir "app"
$mainDir   = Join-Path $appDir "src\main"
$cppDir    = Join-Path $mainDir "cpp"
$javaDir   = Join-Path $mainDir "java"
$manifest  = Join-Path $mainDir "AndroidManifest.xml"
$outDir    = Join-Path $scriptDir "dist"
$stageDir  = Join-Path $scriptDir "build_apk"

$cmake     = Join-Path $SdkRoot "cmake\3.22.1\bin\cmake.exe"
$ninja     = Join-Path $SdkRoot "cmake\3.22.1\bin\ninja.exe"
$ndkDir    = Join-Path $SdkRoot "ndk\$NdkVersion"
$btDir     = Join-Path $SdkRoot "build-tools\$BuildToolsVersion"
$androidJar= Join-Path $SdkRoot "platforms\$CompileSdk\android.jar"
$javac     = Join-Path $JavaHome "bin\javac.exe"
$keytool   = Join-Path $JavaHome "bin\keytool.exe"
$env:JAVA_HOME = $JavaHome
$env:PATH = "$JavaHome\bin;$env:PATH"

New-Item -ItemType Directory -Force -Path $outDir, $stageDir | Out-Null

# 1. Build Native C++ .so Libraries per ABI
if (-not $SkipNative) {
    foreach ($abi in $Abis) {
        Write-Host "=== [1/4] Building Native C++ ($abi) ==="
        $bldDir = Join-Path $scriptDir "build_cmake\$abi"
        & $cmake -S $cppDir -B $bldDir -G Ninja `
            "-DCMAKE_TOOLCHAIN_FILE=$ndkDir\build\cmake\android.toolchain.cmake" `
            "-DCMAKE_MAKE_PROGRAM=$ninja" `
            "-DANDROID_ABI=$abi" `
            "-DANDROID_PLATFORM=android-26" `
            "-DANDROID_STL=c++_shared" `
            "-DCMAKE_BUILD_TYPE=Release"
        if ($LASTEXITCODE -ne 0) { throw "CMake configure failed for $abi" }
        & $cmake --build $bldDir -j 16
        if ($LASTEXITCODE -ne 0) { throw "CMake build failed for $abi" }
    }
}

# 2. Compile Java -> classes -> DEX
Write-Host "=== [2/4] Compiling Java + DEX ==="
$classesDir = Join-Path $stageDir "classes"
$dexDir     = Join-Path $stageDir "dex"
Remove-Item -Recurse -Force $classesDir, $dexDir -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $classesDir, $dexDir | Out-Null

$javaFiles = Get-ChildItem -Path $javaDir -Recurse -Filter "*.java" | Select-Object -ExpandProperty FullName
& $javac -source 11 -target 11 -encoding UTF-8 -classpath $androidJar -d $classesDir @javaFiles
if ($LASTEXITCODE -ne 0) { throw "javac failed" }

$classFiles = Get-ChildItem -Path $classesDir -Recurse -Filter "*.class" | Select-Object -ExpandProperty FullName
$classArgs = ($classFiles | ForEach-Object { '"' + $_ + '"' }) -join ' '
& cmd.exe /c ('"' + "$btDir\d8.bat" + '" --min-api 26 --lib "' + $androidJar + '" --output "' + $dexDir + '" ' + $classArgs)
if ($LASTEXITCODE -ne 0) { throw "d8 failed" }

# 3. Package APK via aapt2 + native libs (.so + libc++_shared.so)
Write-Host "=== [3/4] Packaging APK with aapt2 + native libs ==="
$baseApk   = Join-Path $stageDir "base.apk"
$alignedApk= Join-Path $stageDir "aligned.apk"
$finalApk  = Join-Path $outDir "PhysicsTests_Android.apk"
Remove-Item -Force $baseApk, $alignedApk, $finalApk -ErrorAction SilentlyContinue

& "$btDir\aapt2.exe" link -o $baseApk --manifest $manifest -I $androidJar --min-sdk-version 26 --target-sdk-version 35 --version-code 20261207 --version-name "2.92-v7.30"
if ($LASTEXITCODE -ne 0) { throw "aapt2 link failed" }

# Stage classes.dex + lib/<abi>/*.so into zip staging dir and inject into APK
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$zip = [System.IO.Compression.ZipFile]::Open($baseApk, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    # Add classes.dex
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, (Join-Path $dexDir "classes.dex"), "classes.dex", [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null

    # Add native .so + libc++_shared.so per ABI (uncompressed / Store for modern Android extractNativeLibs compatibility + fast mmap)
    $stlTriples = @{
        "arm64-v8a" = "aarch64-linux-android"
        "x86_64"    = "x86_64-linux-android"
    }
    foreach ($abi in $Abis) {
        $bldDir = Join-Path $scriptDir "build_cmake\$abi"
        if (-not (Test-Path $bldDir)) { continue }
        $sos = Get-ChildItem -Path $bldDir -Filter "*.so"
        foreach ($so in $sos) {
            $entryName = "lib/$abi/$($so.Name)"
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $so.FullName, $entryName, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
            Write-Host "  + $entryName ($([math]::Round($so.Length / 1MB, 2)) MB)"
        }
        $triple = $stlTriples[$abi]
        if ($triple) {
            $stlSo = Join-Path $ndkDir "toolchains\llvm\prebuilt\windows-x86_64\sysroot\usr\lib\$triple\libc++_shared.so"
            if (Test-Path $stlSo) {
                $entryName = "lib/$abi/libc++_shared.so"
                [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $stlSo, $entryName, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
                Write-Host "  + $entryName"
            }
        }
    }
} finally {
    $zip.Dispose()
}

# 4. zipalign + apksigner (debug keystore)
Write-Host "=== [4/4] Aligning & Signing APK ==="
& "$btDir\zipalign.exe" -f -p 4 $baseApk $alignedApk
if ($LASTEXITCODE -ne 0) { throw "zipalign failed" }

$keystore = Join-Path $stageDir "debug.keystore"
if (-not (Test-Path $keystore)) {
    & $keytool -genkeypair -v -keystore $keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=PlayForge Debug,O=PlayForge,C=KR"
    if ($LASTEXITCODE -ne 0) { throw "keytool failed" }
}

& cmd.exe /c "`"$btDir\apksigner.bat`" sign --ks `"$keystore`" --ks-key-alias androiddebugkey --ks-pass pass:android --key-pass pass:android --out `"$finalApk`" `"$alignedApk`""
if ($LASTEXITCODE -ne 0) { throw "apksigner failed" }

& cmd.exe /c "`"$btDir\apksigner.bat`" verify --print-certs `"$finalApk`""
if ($LASTEXITCODE -ne 0) { throw "apksigner verify failed" }

$fi = Get-Item $finalApk
Write-Host "=== APK READY: $($fi.FullName) ($([math]::Round($fi.Length / 1MB, 2)) MB) ==="
