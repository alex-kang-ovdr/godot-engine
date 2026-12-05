param(
    [string]$HavokRoot = "",
    [string]$VsVars = ""
)
$ErrorActionPreference = "Stop"

function Resolve-FirstExisting([string[]]$Candidates) {
    foreach ($c in $Candidates) {
        if (-not [string]::IsNullOrWhiteSpace($c) -and (Test-Path $c)) {
            return (Resolve-Path $c).Path
        }
    }
    return ""
}

if ([string]::IsNullOrWhiteSpace($HavokRoot)) {
    $cands = @($env:HAVOK_ROOT)
    if ($env:USERPROFILE) { $cands += (Join-Path $env:USERPROFILE "HavokSDK\hk2025_1_1_r1") }
    foreach ($drv in @("C:", "D:", "E:", "F:")) { $cands += "$drv\HavokSDK\hk2025_1_1_r1" }
    $HavokRoot = Resolve-FirstExisting $cands
}
if ([string]::IsNullOrWhiteSpace($VsVars)) {
    if (-not [string]::IsNullOrWhiteSpace($env:VCVARS64) -and (Test-Path $env:VCVARS64)) {
        $VsVars = (Resolve-Path $env:VCVARS64).Path
    } else {
        $vswhere = Resolve-FirstExisting @(
            "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe",
            "$env:ProgramFiles\Microsoft Visual Studio\Installer\vswhere.exe"
        )
        if ($vswhere) {
            $inst = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1)
            if ($inst) {
                $cand = Join-Path $inst.Trim() "VC\Auxiliary\Build\vcvars64.bat"
                if (Test-Path $cand) { $VsVars = $cand }
            }
        }
        if ([string]::IsNullOrWhiteSpace($VsVars)) {
            $fb = @()
            foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
                if ([string]::IsNullOrWhiteSpace($pf)) { continue }
                foreach ($ver in @("2022", "18", "2019")) {
                    foreach ($ed in @("Community", "Professional", "Enterprise", "BuildTools", "Preview")) {
                        $fb += "$pf\Microsoft Visual Studio\$ver\$ed\VC\Auxiliary\Build\vcvars64.bat"
                    }
                }
            }
            $VsVars = Resolve-FirstExisting $fb
        }
    }
}
if ([string]::IsNullOrWhiteSpace($HavokRoot)) { throw "Havok SDK not found. Pass -HavokRoot <path> or set HAVOK_ROOT." }
if ([string]::IsNullOrWhiteSpace($VsVars)) { throw "MSVC vcvars64.bat not found. Install Visual Studio C++ Build Tools or set VCVARS64." }

$AddonRoot = $PSScriptRoot
$SrcDir = Join-Path $AddonRoot "src"
$BinDir = Join-Path $AddonRoot "bin"
$ObjDir = Join-Path $AddonRoot "build_obj"
New-Item -ItemType Directory -Force $BinDir | Out-Null
New-Item -ItemType Directory -Force $ObjDir | Out-Null

$OutDll = Join-Path $BinDir "libplayforge_havok_physics.windows.template_release.x86_64.dll"
$SrcFile = Join-Path $SrcDir "havok_physics_server_3d.cpp"
$HavokInc = Join-Path $HavokRoot "Public\HavokSDK"
$HavokLib = Join-Path $HavokRoot "Lib\x64_vs2022\release"

if (-not (Test-Path $HavokInc)) { throw "Havok include directory not found: $HavokInc" }
if (-not (Test-Path $HavokLib)) { throw "Havok lib directory not found: $HavokLib" }
if (-not (Test-Path $VsVars)) { throw "vcvars64.bat not found: $VsVars" }

$cmd = @"
call "$VsVars" >nul
cl.exe /nologo /LD /O2 /Oi /Ot /MD /GR /EHs-c- /fp:strict /std:c++17 /W3 ^
  /DHK_SET_FP_CONTRACT_OFF /D_WIN32 /DWIN32 /D_WINDOWS /DNDEBUG /D_HAS_EXCEPTIONS=0 ^
  /D_ALLOW_ITERATOR_DEBUG_LEVEL_MISMATCH /DHK_FORCE_INLINE_DEPTH_TO_ZERO /DHK_TARGET_NAME=X64Vs2022 ^
  /I"$SrcDir" /I"$HavokInc" ^
  /Fo"$ObjDir\\" /Fe"$OutDll" ^
  "$SrcFile" ^
  /link /LIBPATH:"$HavokLib" ^
  hkBase.lib hkSerialize.lib hkVisualize.lib hkGeometryUtilities.lib hkcdCollide.lib hkInternal.lib hknpPhysics.lib ^
  ws2_32.lib user32.lib advapi32.lib psapi.lib ^
  /OPT:REF /OPT:ICF /ignore:4221 /ignore:4049 /ignore:4099
"@

$batPath = Join-Path $ObjDir "compile_havok_gdext.bat"
Set-Content -Path $batPath -Value $cmd -Encoding ASCII
& cmd.exe /c $batPath
if ($LASTEXITCODE -ne 0) {
    throw "MSVC build failed with exit code $LASTEXITCODE"
}

Write-Host "Built Havok GDExtension successfully: $OutDll"
Get-Item $OutDll | Select-Object FullName, Length, LastWriteTime
