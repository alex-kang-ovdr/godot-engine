param(
    [string]$PhysicsTestsRoot = "",
    [string]$HavokRoot = "",
    [string]$GodotEngineRepo = "",
    [string]$JoltStockCommit = "ed003ce5",
    [string]$JoltForgeCommit = "HEAD",
    [string]$VsVars = "",
    [switch]$UseWorkingTree,
    [switch]$ForgeOnly,
    [switch]$WebWorkerOnly,
    [switch]$NoHavok,
    [switch]$UsePrebuiltHavok,
    [switch]$UpdatePrebuilt,
    [switch]$ForceRebuildLibs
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

function Find-VsVars64([string]$Explicit) {
    if (-not [string]::IsNullOrWhiteSpace($Explicit) -and (Test-Path $Explicit)) {
        return (Resolve-Path $Explicit).Path
    }
    if (-not [string]::IsNullOrWhiteSpace($env:VCVARS64) -and (Test-Path $env:VCVARS64)) {
        return (Resolve-Path $env:VCVARS64).Path
    }
    $vswhereCandidates = @(
        "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe",
        "$env:ProgramFiles\Microsoft Visual Studio\Installer\vswhere.exe"
    )
    $vswhere = Resolve-FirstExisting $vswhereCandidates
    if ($vswhere) {
        $inst = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1)
        if ($inst) {
            $cand = Join-Path $inst.Trim() "VC\Auxiliary\Build\vcvars64.bat"
            if (Test-Path $cand) { return $cand }
        }
    }
    $fallback = @()
    foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ([string]::IsNullOrWhiteSpace($pf)) { continue }
        foreach ($ver in @("2022", "18", "2019")) {
            foreach ($ed in @("Community", "Professional", "Enterprise", "BuildTools", "Preview")) {
                $fallback += "$pf\Microsoft Visual Studio\$ver\$ed\VC\Auxiliary\Build\vcvars64.bat"
            }
        }
    }
    return Resolve-FirstExisting $fallback
}

function Find-SdkDir([string]$Explicit, [string]$EnvVal, [string]$SubPath, [string]$AnchorRoot) {
    $candidates = @($Explicit, $EnvVal)
    if ($AnchorRoot) {
        $parent = Split-Path -Parent $AnchorRoot
        if ($parent) {
            $candidates += (Join-Path $parent $SubPath)
            $grand = Split-Path -Parent $parent
            if ($grand) { $candidates += (Join-Path $grand $SubPath) }
        }
    }
    if ($env:USERPROFILE) { $candidates += (Join-Path $env:USERPROFILE $SubPath) }
    foreach ($drv in @("C:", "D:", "E:", "F:")) {
        $candidates += "$drv\$SubPath"
    }
    return Resolve-FirstExisting $candidates
}

$Root = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($GodotEngineRepo)) {
    # Auto-detect godot-engine root (works inside playforge/physics/... or external HavokProfile/...)
    $probe4 = Join-Path $Root "..\..\..\.."
    if (Test-Path (Join-Path $probe4 "thirdparty\jolt_physics")) {
        $GodotEngineRepo = (Resolve-Path $probe4).Path
    } elseif ($env:GODOT_ENGINE_REPO -and (Test-Path (Join-Path $env:GODOT_ENGINE_REPO "thirdparty\jolt_physics"))) {
        $GodotEngineRepo = (Resolve-Path $env:GODOT_ENGINE_REPO).Path
    } else {
        $probeSub = Join-Path $Root "..\..\godot-engine"
        $probeSib = Join-Path $Root "..\..\..\GoDotProjects\godot-engine"
        $GodotEngineRepo = Resolve-FirstExisting @($probeSub, $probeSib)
    }
}
if ([string]::IsNullOrWhiteSpace($GodotEngineRepo) -or -not (Test-Path (Join-Path $GodotEngineRepo "thirdparty\jolt_physics"))) {
    throw "godot-engine repository not found. Pass -GodotEngineRepo <path> or set GODOT_ENGINE_REPO."
}
if ($JoltForgeCommit -eq "HEAD") {
    $JoltForgeCommit = (& git -C $GodotEngineRepo rev-parse --short=8 HEAD).Trim()
}

$VsVars = Find-VsVars64 $VsVars
if ([string]::IsNullOrWhiteSpace($VsVars)) {
    throw "MSVC vcvars64.bat not found. Install Visual Studio C++ Build Tools or set VCVARS64=<path-to-vcvars64.bat>."
}

$BundledPt = Join-Path $Root "thirdparty\physicstests"
$PrebuiltDir = Join-Path $Root "prebuilt"
if ([string]::IsNullOrWhiteSpace($PhysicsTestsRoot) -and (Test-Path (Join-Path $BundledPt "Application\App_Testsuite\Src"))) {
    $PhysicsTestsRoot = (Resolve-Path $BundledPt).Path
} else {
    $PhysicsTestsRoot = Find-SdkDir $PhysicsTestsRoot $env:PHYSICSTESTS_ROOT "HavokSDK\PhysicsTests" $GodotEngineRepo
}
if ([string]::IsNullOrWhiteSpace($PhysicsTestsRoot)) {
    throw "PhysicsTests source not found. Expected bundled thirdparty\physicstests or set PHYSICSTESTS_ROOT."
}

$BuildHavokFromSdk = $false
$HavokInc = ""
$HavokLib = ""
if (-not $NoHavok -and -not $UsePrebuiltHavok) {
    $HavokRoot = Find-SdkDir $HavokRoot $env:HAVOK_ROOT "HavokSDK\hk2025_1_1_r1" $GodotEngineRepo
    if (-not [string]::IsNullOrWhiteSpace($HavokRoot)) {
        $candInc = Join-Path $HavokRoot "Public\HavokSDK"
        $candLib = Join-Path $HavokRoot "Lib\x64_vs2022\release"
        if ((Test-Path $candInc) -and (Test-Path $candLib)) {
            $BuildHavokFromSdk = $true
            $HavokInc = $candInc
            $HavokLib = $candLib
        }
    }
}

$SrcDir = Join-Path $Root "src"
$StagingDir = Join-Path $Root "build_staging"
$ObjDir = Join-Path $Root "build_obj"
$BinDir = Join-Path $Root "bin"

New-Item -ItemType Directory -Force $StagingDir, $ObjDir, $BinDir | Out-Null

$PtSrc = Join-Path $PhysicsTestsRoot "Application\App_Testsuite\Src"
$FwSrc = Join-Path $PhysicsTestsRoot "libraries\Lib_Framework\Src"
$BulletSrc = Join-Path $PhysicsTestsRoot "Externals\Bullet\bullet-2.76\src"

foreach ($p in @($PtSrc, $FwSrc, $BulletSrc)) {
    if (-not (Test-Path $p)) { throw "Required path not found: $p" }
}
$PrebuiltHavokDll = Join-Path $PrebuiltDir "pb_havok2025.dll"
$havokModeDesc = if ($BuildHavokFromSdk) { "BUILD FROM SDK ($HavokRoot)" } elseif ((Test-Path $PrebuiltHavokDll) -and -not $NoHavok) { "USE PREBUILT ($PrebuiltHavokDll)" } else { "DISABLED (3-engine mode)" }
Write-Host "[Config] VsVars=$VsVars"
Write-Host "[Config] GodotEngineRepo=$GodotEngineRepo (Forge=$JoltForgeCommit, Stock=$JoltStockCommit)"
Write-Host "[Config] PhysicsTestsRoot=$PhysicsTestsRoot"
Write-Host "[Config] Havok2025=$havokModeDesc"

# 1. Extract read-only Jolt snapshots via git archive (never touches godot-engine working tree)
function Extract-JoltSnapshot([string]$Commit, [string]$DestDir) {
    $marker = Join-Path $DestDir ".commit"
    if ((Test-Path $marker) -and ((Get-Content $marker -Raw).Trim() -eq $Commit)) {
        Write-Host "[OK] Jolt snapshot $Commit already extracted at $DestDir"
        return
    }
    if (Test-Path $DestDir) { Remove-Item -Recurse -Force $DestDir }
    New-Item -ItemType Directory -Force $DestDir | Out-Null
    $tarPath = Join-Path $StagingDir "jolt_$Commit.tar"
    Write-Host "[Extract] git archive $Commit thirdparty/jolt_physics -> $DestDir"
    & git -C $GodotEngineRepo archive --format=tar -o $tarPath $Commit thirdparty/jolt_physics
    if ($LASTEXITCODE -ne 0) { throw "git archive failed for commit $Commit" }
    & tar -xf $tarPath -C $DestDir
    if ($LASTEXITCODE -ne 0) { throw "tar extract failed for $tarPath" }
    Remove-Item -Force $tarPath
    Set-Content -Path $marker -Value $Commit -Encoding ASCII
}

$JoltStockDir = Join-Path $StagingDir "jolt_stock"
$JoltForgeDir = Join-Path $StagingDir "jolt_forge"
Extract-JoltSnapshot -Commit $JoltStockCommit -DestDir $JoltStockDir
if ($UseWorkingTree) {
    $JoltForgeInc = Join-Path $GodotEngineRepo "thirdparty\jolt_physics"
    Write-Host "[WorkingTree] Building pb_jolt_forge.dll directly from $JoltForgeInc"
} else {
    Extract-JoltSnapshot -Commit $JoltForgeCommit -DestDir $JoltForgeDir
    $JoltForgeInc = Join-Path $JoltForgeDir "thirdparty\jolt_physics"
}

$JoltStockInc = Join-Path $JoltStockDir "thirdparty\jolt_physics"

function Invoke-MsvcBatch([string]$Name, [string]$Body) {
    $batPath = Join-Path $ObjDir "build_$Name.bat"
    $full = "@echo off`r`ncall `"$VsVars`" >nul`r`nif errorlevel 1 exit /b 1`r`n$Body"
    Set-Content -Path $batPath -Value $full -Encoding ASCII
    Write-Host "=== Building $Name ==="
    & cmd.exe /c $batPath
    if ($LASTEXITCODE -ne 0) {
        throw "Build step '$Name' failed with exit code $LASTEXITCODE"
    }
}

# Helper to collect Jolt source files matching modules/jolt_physics/SCsub
$JoltRelSources = @(
    "Jolt/RegisterTypes.cpp",
    "Jolt/AABBTree/AABBTreeBuilder.cpp",
    "Jolt/Core/Color.cpp",
    "Jolt/Core/Factory.cpp",
    "Jolt/Core/IssueReporting.cpp",
    "Jolt/Core/JobSystemSingleThreaded.cpp",
    "Jolt/Core/JobSystemThreadPool.cpp",
    "Jolt/Core/JobSystemWithBarrier.cpp",
    "Jolt/Core/LinearCurve.cpp",
    "Jolt/Core/Memory.cpp",
    "Jolt/Core/Profiler.cpp",
    "Jolt/Core/RTTI.cpp",
    "Jolt/Core/Semaphore.cpp",
    "Jolt/Core/StringTools.cpp",
    "Jolt/Core/TickCounter.cpp",
    "Jolt/Geometry/ConvexHullBuilder.cpp",
    "Jolt/Geometry/ConvexHullBuilder2D.cpp",
    "Jolt/Geometry/Indexify.cpp",
    "Jolt/Geometry/OrientedBox.cpp",
    "Jolt/Math/Vec3.cpp",
    "Jolt/ObjectStream/SerializableObject.cpp",
    "Jolt/Physics/DeterminismLog.cpp",
    "Jolt/Physics/IslandBuilder.cpp",
    "Jolt/Physics/LargeIslandSplitter.cpp",
    "Jolt/Physics/PhysicsScene.cpp",
    "Jolt/Physics/PhysicsSystem.cpp",
    "Jolt/Physics/PhysicsUpdateContext.cpp",
    "Jolt/Physics/StateRecorderImpl.cpp",
    "Jolt/Physics/Body/Body.cpp",
    "Jolt/Physics/Body/BodyCreationSettings.cpp",
    "Jolt/Physics/Body/BodyInterface.cpp",
    "Jolt/Physics/Body/BodyManager.cpp",
    "Jolt/Physics/Body/MassProperties.cpp",
    "Jolt/Physics/Body/MotionProperties.cpp",
    "Jolt/Physics/Character/Character.cpp",
    "Jolt/Physics/Character/CharacterBase.cpp",
    "Jolt/Physics/Character/CharacterVirtual.cpp",
    "Jolt/Physics/Collision/CastConvexVsTriangles.cpp",
    "Jolt/Physics/Collision/CastSphereVsTriangles.cpp",
    "Jolt/Physics/Collision/CollideConvexVsTriangles.cpp",
    "Jolt/Physics/Collision/CollideSphereVsTriangles.cpp",
    "Jolt/Physics/Collision/CollisionDispatch.cpp",
    "Jolt/Physics/Collision/CollisionGroup.cpp",
    "Jolt/Physics/Collision/EstimateCollisionResponse.cpp",
    "Jolt/Physics/Collision/GroupFilter.cpp",
    "Jolt/Physics/Collision/GroupFilterTable.cpp",
    "Jolt/Physics/Collision/ManifoldBetweenTwoFaces.cpp",
    "Jolt/Physics/Collision/NarrowPhaseQuery.cpp",
    "Jolt/Physics/Collision/NarrowPhaseStats.cpp",
    "Jolt/Physics/Collision/PhysicsMaterial.cpp",
    "Jolt/Physics/Collision/PhysicsMaterialSimple.cpp",
    "Jolt/Physics/Collision/TransformedShape.cpp",
    "Jolt/Physics/Collision/BroadPhase/BroadPhase.cpp",
    "Jolt/Physics/Collision/BroadPhase/BroadPhaseBruteForce.cpp",
    "Jolt/Physics/Collision/BroadPhase/BroadPhaseQuadTree.cpp",
    "Jolt/Physics/Collision/BroadPhase/QuadTree.cpp",
    "Jolt/Physics/Collision/Shape/BoxShape.cpp",
    "Jolt/Physics/Collision/Shape/CapsuleShape.cpp",
    "Jolt/Physics/Collision/Shape/CompoundShape.cpp",
    "Jolt/Physics/Collision/Shape/ConvexHullShape.cpp",
    "Jolt/Physics/Collision/Shape/ConvexShape.cpp",
    "Jolt/Physics/Collision/Shape/CylinderShape.cpp",
    "Jolt/Physics/Collision/Shape/DecoratedShape.cpp",
    "Jolt/Physics/Collision/Shape/EmptyShape.cpp",
    "Jolt/Physics/Collision/Shape/HeightFieldShape.cpp",
    "Jolt/Physics/Collision/Shape/MeshShape.cpp",
    "Jolt/Physics/Collision/Shape/MutableCompoundShape.cpp",
    "Jolt/Physics/Collision/Shape/OffsetCenterOfMassShape.cpp",
    "Jolt/Physics/Collision/Shape/PlaneShape.cpp",
    "Jolt/Physics/Collision/Shape/RotatedTranslatedShape.cpp",
    "Jolt/Physics/Collision/Shape/ScaledShape.cpp",
    "Jolt/Physics/Collision/Shape/Shape.cpp",
    "Jolt/Physics/Collision/Shape/SphereShape.cpp",
    "Jolt/Physics/Collision/Shape/StaticCompoundShape.cpp",
    "Jolt/Physics/Collision/Shape/TaperedCapsuleShape.cpp",
    "Jolt/Physics/Collision/Shape/TaperedCylinderShape.cpp",
    "Jolt/Physics/Collision/Shape/TriangleShape.cpp",
    "Jolt/Physics/Constraints/ConeConstraint.cpp",
    "Jolt/Physics/Constraints/Constraint.cpp",
    "Jolt/Physics/Constraints/ConstraintManager.cpp",
    "Jolt/Physics/Constraints/ContactConstraintManager.cpp",
    "Jolt/Physics/Constraints/DistanceConstraint.cpp",
    "Jolt/Physics/Constraints/FixedConstraint.cpp",
    "Jolt/Physics/Constraints/GearConstraint.cpp",
    "Jolt/Physics/Constraints/HingeConstraint.cpp",
    "Jolt/Physics/Constraints/MotorSettings.cpp",
    "Jolt/Physics/Constraints/PathConstraint.cpp",
    "Jolt/Physics/Constraints/PathConstraintPath.cpp",
    "Jolt/Physics/Constraints/PathConstraintPathHermite.cpp",
    "Jolt/Physics/Constraints/PointConstraint.cpp",
    "Jolt/Physics/Constraints/PulleyConstraint.cpp",
    "Jolt/Physics/Constraints/RackAndPinionConstraint.cpp",
    "Jolt/Physics/Constraints/SixDOFConstraint.cpp",
    "Jolt/Physics/Constraints/SliderConstraint.cpp",
    "Jolt/Physics/Constraints/SpringSettings.cpp",
    "Jolt/Physics/Constraints/SwingTwistConstraint.cpp",
    "Jolt/Physics/Constraints/TwoBodyConstraint.cpp",
    "Jolt/Physics/Ragdoll/Ragdoll.cpp",
    "Jolt/Physics/SoftBody/SoftBodyCreationSettings.cpp",
    "Jolt/Physics/SoftBody/SoftBodyMotionProperties.cpp",
    "Jolt/Physics/SoftBody/SoftBodyShape.cpp",
    "Jolt/Physics/SoftBody/SoftBodySharedSettings.cpp",
    "Jolt/Physics/Vehicle/MotorcycleController.cpp",
    "Jolt/Physics/Vehicle/TrackedVehicleController.cpp",
    "Jolt/Physics/Vehicle/VehicleAntiRollBar.cpp",
    "Jolt/Physics/Vehicle/VehicleCollisionTester.cpp",
    "Jolt/Physics/Vehicle/VehicleConstraint.cpp",
    "Jolt/Physics/Vehicle/VehicleController.cpp",
    "Jolt/Physics/Vehicle/VehicleDifferential.cpp",
    "Jolt/Physics/Vehicle/VehicleEngine.cpp",
    "Jolt/Physics/Vehicle/VehicleTrack.cpp",
    "Jolt/Physics/Vehicle/VehicleTransmission.cpp",
    "Jolt/Physics/Vehicle/Wheel.cpp",
    "Jolt/Physics/Vehicle/WheeledVehicleController.cpp",
    "Jolt/Skeleton/SkeletalAnimation.cpp",
    "Jolt/Skeleton/Skeleton.cpp",
    "Jolt/Skeleton/SkeletonMapper.cpp",
    "Jolt/Skeleton/SkeletonPose.cpp",
    "Jolt/TriangleSplitter/TriangleSplitter.cpp",
    "Jolt/TriangleSplitter/TriangleSplitterBinning.cpp",
    "Jolt/TriangleSplitter/TriangleSplitterMean.cpp"
)

# 2. Build Lib_Framework.lib (x64)
$FwLib = Join-Path $ObjDir "Lib_Framework.lib"
$FwObjDir = Join-Path $ObjDir "fw"
if ($ForceRebuildLibs -or -not (Test-Path $FwLib)) {
    New-Item -ItemType Directory -Force $FwObjDir | Out-Null
    $fwFiles = Get-ChildItem -Path $FwSrc -Recurse -Filter "*.cpp" | ForEach-Object { "`"$($_.FullName)`"" }
    $rspFw = Join-Path $ObjDir "fw_compile.rsp"
    Set-Content -Path $rspFw -Encoding ASCII -Value @(
        "/nologo /c /MP /O2 /MD /W1 /DWIN32 /DNDEBUG /D_CRT_SECURE_NO_WARNINGS"
        "/I`"$FwSrc`""
        "/Fo`"$($FwObjDir -replace '\\','/')/`""
        $fwFiles
    )
    Invoke-MsvcBatch "Lib_Framework" @"
cl.exe @"$rspFw"
if errorlevel 1 exit /b 1
lib.exe /nologo /OUT:"$FwLib" "$FwObjDir\*.obj"
"@
} else {
    Write-Host "[OK] Cached $FwLib"
}

# 3. Build Bullet276.lib (x64)
$BulletLib = Join-Path $ObjDir "Bullet276.lib"
$BulletObjDir = Join-Path $ObjDir "bullet"
if ($ForceRebuildLibs -or -not (Test-Path $BulletLib)) {
    New-Item -ItemType Directory -Force $BulletObjDir | Out-Null
    $btFiles = @()
    foreach ($sub in @("LinearMath", "BulletCollision", "BulletDynamics")) {
        $btFiles += Get-ChildItem -Path (Join-Path $BulletSrc $sub) -Recurse -Filter "*.cpp" | ForEach-Object { "`"$($_.FullName)`"" }
    }
    $rspBt = Join-Path $ObjDir "bullet_compile.rsp"
    Set-Content -Path $rspBt -Encoding ASCII -Value @(
        "/nologo /c /MP /O2 /Oi /Ot /MD /W1 /EHsc /DWIN32 /DNDEBUG /D_CRT_SECURE_NO_WARNINGS"
        "/I`"$BulletSrc`""
        "/Fo`"$($BulletObjDir -replace '\\','/')/`""
        $btFiles
    )
    Invoke-MsvcBatch "Bullet276" @"
cl.exe @"$rspBt"
if errorlevel 1 exit /b 1
lib.exe /nologo /OUT:"$BulletLib" "$BulletObjDir\*.obj"
"@
} else {
    Write-Host "[OK] Cached $BulletLib"
}

# 4. Build Jolt DLL helper (compiles Jolt static lib once per commit, then links DLL with pbJoltWorld.cpp)
function Build-JoltDll([string]$Tag, [string]$JoltInc, [string]$ExtraFlags, [string]$OutDll, [string]$CommitTag = "") {
    $joltLib = Join-Path $ObjDir "jolt_$Tag.lib"
    $joltLibStamp = Join-Path $ObjDir "jolt_$Tag.lib.commit"
    $joltObj = Join-Path $ObjDir "jolt_$Tag"
    $stampMatches = ($CommitTag -ne "") -and (Test-Path $joltLibStamp) -and ((Get-Content $joltLibStamp -Raw).Trim() -eq $CommitTag)
    if ($ForceRebuildLibs -or -not (Test-Path $joltLib) -or ($CommitTag -eq "WORKING_TREE") -or -not $stampMatches) {
        if (Test-Path $joltObj) { Remove-Item -Recurse -Force $joltObj }
        New-Item -ItemType Directory -Force $joltObj | Out-Null
        $jFiles = @()
        foreach ($rel in $JoltRelSources) {
            $fp = Join-Path $JoltInc ($rel -replace "/", "\")
            if (Test-Path $fp) { $jFiles += "`"$fp`"" }
        }
        $rspJ = Join-Path $ObjDir "jolt_${Tag}_lib.rsp"
        Set-Content -Path $rspJ -Encoding ASCII -Value @(
            "/nologo /c /MP /O2 /Oi /Ot /MD /GR /EHsc /std:c++17 /W1 $ExtraFlags"
            "/DWIN32 /DNDEBUG /DNOMINMAX /D_CRT_SECURE_NO_WARNINGS"
            "/I`"$JoltInc`""
            "/Fo`"$($joltObj -replace '\\','/')/`""
            $jFiles
        )
        Invoke-MsvcBatch "jolt_${Tag}_lib" @"
cl.exe @"$rspJ"
if errorlevel 1 exit /b 1
lib.exe /nologo /OUT:"$joltLib" "$joltObj\*.obj"
"@
        Set-Content -Path $joltLibStamp -Value $CommitTag -Encoding ASCII
    } else {
        Write-Host "[OK] Cached $joltLib ($CommitTag)"
    }

    $wrapObj = Join-Path $ObjDir "jolt_${Tag}_wrap"
    New-Item -ItemType Directory -Force $wrapObj | Out-Null
    $rspWrap = Join-Path $ObjDir "jolt_${Tag}_dll.rsp"
    Set-Content -Path $rspWrap -Encoding ASCII -Value @(
        "/nologo /LD /MP /O2 /Oi /Ot /MD /GR /EHsc /std:c++17 /W2 $ExtraFlags"
        "/DWIN32 /DNDEBUG /DNOMINMAX /D_CRT_SECURE_NO_WARNINGS"
        "/I`"$SrcDir`" /I`"$PtSrc`" /I`"$FwSrc`" /I`"$JoltInc`""
        "/Fo`"$($wrapObj -replace '\\','/')/`""
        "/Fe`"$OutDll`""
        "`"$(Join-Path $SrcDir 'pbJoltWorld.cpp')`""
        "`"$(Join-Path $PtSrc 'Physics\pbWorld.cpp')`""
        "`"$(Join-Path $PtSrc 'Physics\pbHull.cpp')`""
        "`"$joltLib`""
        "/link psapi.lib /OPT:REF /OPT:ICF /ignore:4221"
    )
    Invoke-MsvcBatch "pb_jolt_$Tag" "cl.exe @`"$rspWrap`""
}

# Stock Jolt (Godot 4.7.2 baseline: SSE2/x64 default without AVX2)
$StockDll = Join-Path $BinDir "pb_jolt_stock.dll"
$ForgeDll = Join-Path $BinDir "pb_jolt_forge.dll"
$HavokDll = Join-Path $BinDir "pb_havok2025.dll"
$ExeObjDir = Join-Path $ObjDir "exe"
$OutExe = Join-Path $BinDir "PhysicsBench_x64.exe"
$OutWebExe = Join-Path $BinDir "PhysicsWebWorker_x64.exe"

if (-not $WebWorkerOnly) {
    if (-not $ForgeOnly -or -not (Test-Path $StockDll)) {
        Build-JoltDll -Tag "stock" -JoltInc $JoltStockInc -ExtraFlags "" -OutDll $StockDll -CommitTag $JoltStockCommit
    }

    # Forge-Refactoring-Physics Jolt (/arch:AVX2 + Stage 3/4/4B/5/6)
    $forgeStamp = if ($UseWorkingTree) { "WORKING_TREE" } else { $JoltForgeCommit }
    Build-JoltDll -Tag "forge" -JoltInc $JoltForgeInc -ExtraFlags "/arch:AVX2 /DPB_JOLT_FORGE" -OutDll $ForgeDll -CommitTag $forgeStamp

    # 4B. Build pb_havok2025.dll (from Havok 2025 SDK if installed, else copy embedded prebuilt DLL)
    if (-not $NoHavok) {
        if ($BuildHavokFromSdk) {
            $HkObjDir = Join-Path $ObjDir "havok2025_dll"
            New-Item -ItemType Directory -Force $HkObjDir | Out-Null

            $rspHkObj = Join-Path $ObjDir "havok2025_obj.rsp"
            Set-Content -Path $rspHkObj -Encoding ASCII -Value @(
                "/nologo /c /O2 /Oi /Ot /MD /GR /EHs-c- /fp:strict /std:c++17 /W2"
                "/DHK_SET_FP_CONTRACT_OFF /D_WIN32 /DWIN32 /D_WINDOWS /DNDEBUG /D_HAS_EXCEPTIONS=0 /D_CRT_SECURE_NO_WARNINGS"
                "/D_ALLOW_ITERATOR_DEBUG_LEVEL_MISMATCH /DHK_FORCE_INLINE_DEPTH_TO_ZERO /DHK_TARGET_NAME=X64Vs2022"
                "/I`"$SrcDir`" /I`"$PtSrc`" /I`"$FwSrc`" /I`"$HavokInc`""
                "/Fo`"$HkObjDir\pbHavok2025World.obj`""
                "`"$(Join-Path $SrcDir 'pbHavok2025World.cpp')`""
            )
            Invoke-MsvcBatch "pbHavok2025World_obj" "cl.exe @`"$rspHkObj`""

            $rspHkBase = Join-Path $ObjDir "havok2025_base.rsp"
            Set-Content -Path $rspHkBase -Encoding ASCII -Value @(
                "/nologo /c /MP /O2 /Oi /Ot /MD /GR /EHsc /std:c++17 /W2"
                "/D_WIN32 /DWIN32 /DNOMINMAX /DNDEBUG /D_CRT_SECURE_NO_WARNINGS"
                "/I`"$SrcDir`" /I`"$PtSrc`" /I`"$FwSrc`""
                "/Fo`"$($HkObjDir -replace '\\','/')/`""
                "`"$(Join-Path $PtSrc 'Physics\pbWorld.cpp')`""
                "`"$(Join-Path $PtSrc 'Physics\pbHull.cpp')`""
            )
            Invoke-MsvcBatch "pbHavok2025_base" "cl.exe @`"$rspHkBase`""

            $rspHkLink = Join-Path $ObjDir "havok2025_dll_link.rsp"
            Set-Content -Path $rspHkLink -Encoding ASCII -Value @(
                "/nologo /DLL /OPT:REF /OPT:ICF /ignore:4221 /ignore:4049 /ignore:4099"
                "/OUT:`"$HavokDll`""
                "/LIBPATH:`"$HavokLib`""
                "`"$HkObjDir\pbHavok2025World.obj`""
                "`"$HkObjDir\pbWorld.obj`""
                "`"$HkObjDir\pbHull.obj`""
                "hkBase.lib hkSerialize.lib hkVisualize.lib hkGeometryUtilities.lib hkcdCollide.lib hkInternal.lib hknpPhysics.lib"
                "user32.lib advapi32.lib ws2_32.lib psapi.lib"
            )
            Invoke-MsvcBatch "pb_havok2025" "link.exe @`"$rspHkLink`""
        } elseif (Test-Path $PrebuiltHavokDll) {
            Copy-Item -Force $PrebuiltHavokDll $HavokDll
            Write-Host "[Prebuilt] Copied $PrebuiltHavokDll -> $HavokDll"
        }
    }

    if ($ForgeOnly -and (Test-Path $OutExe)) {
        Write-Host ""
        Write-Host "=== ForgeOnly Build Complete ==="
        Get-Item $ForgeDll | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize
        exit 0
    }

    # 5. Build PhysicsBench_x64.exe (Zero Havok SDK compile dependency - dynamically loads pb_havok2025.dll + pb_jolt_*.dll)
    New-Item -ItemType Directory -Force $ExeObjDir | Out-Null

    $rspMain = Join-Path $ObjDir "main_bench_obj.rsp"
    Set-Content -Path $rspMain -Encoding ASCII -Value @(
        "/nologo /c /MP /O2 /Oi /Ot /MD /GR /EHa /std:c++17 /W2"
        "/D_WIN32 /DWIN32 /DNOMINMAX /DNDEBUG /D_CRT_SECURE_NO_WARNINGS"
        "/I`"$SrcDir`" /I`"$PtSrc`" /I`"$FwSrc`" /I`"$BulletSrc`""
        "/Fo`"$($ExeObjDir -replace '\\','/')/`""
        "`"$(Join-Path $SrcDir 'main_bench.cpp')`""
        "`"$(Join-Path $SrcDir 'pbBullet276World.cpp')`""
        "`"$(Join-Path $SrcDir 'pbClock64.cpp')`""
        "`"$(Join-Path $PtSrc 'Physics\pbWorld.cpp')`""
        "`"$(Join-Path $PtSrc 'Physics\pbHull.cpp')`""
        "`"$(Join-Path $PtSrc 'Benchmarks\pbBenchmark.cpp')`""
    )
    Invoke-MsvcBatch "main_bench_objs" "cl.exe @`"$rspMain`""

    $rspLink = Join-Path $ObjDir "link_exe.rsp"
    Set-Content -Path $rspLink -Encoding ASCII -Value @(
        "/nologo /SUBSYSTEM:CONSOLE /OPT:REF /OPT:ICF /ignore:4221 /ignore:4049 /ignore:4099"
        "/OUT:`"$OutExe`""
        "`"$ExeObjDir\main_bench.obj`""
        "`"$ExeObjDir\pbBullet276World.obj`""
        "`"$ExeObjDir\pbClock64.obj`""
        "`"$ExeObjDir\pbWorld.obj`""
        "`"$ExeObjDir\pbHull.obj`""
        "`"$ExeObjDir\pbBenchmark.obj`""
        "`"$FwLib`""
        "`"$BulletLib`""
        "opengl32.lib glu32.lib user32.lib gdi32.lib advapi32.lib ws2_32.lib psapi.lib"
    )
    Invoke-MsvcBatch "PhysicsBench_x64" "link.exe @`"$rspLink`""
}

# 6. Build PhysicsWebWorker_x64.exe (Headless live 3D web streaming worker: zero OpenGL/Win32/Havok compile deps)
$WebObjDir = Join-Path $ObjDir "web_worker"
New-Item -ItemType Directory -Force $WebObjDir | Out-Null

$rspWebObj = Join-Path $ObjDir "web_worker_obj.rsp"
Set-Content -Path $rspWebObj -Encoding ASCII -Value @(
    "/nologo /c /MP /O2 /Oi /Ot /MD /GR /EHa /std:c++17 /W2"
    "/D_WIN32 /DWIN32 /DNOMINMAX /DNDEBUG /D_CRT_SECURE_NO_WARNINGS"
    "/I`"$SrcDir`" /I`"$PtSrc`" /I`"$FwSrc`" /I`"$BulletSrc`""
    "/Fo`"$($WebObjDir -replace '\\','/')/`""
    "`"$(Join-Path $SrcDir 'web_worker.cpp')`""
    "`"$(Join-Path $SrcDir 'fw_web_capture.cpp')`""
    "`"$(Join-Path $FwSrc 'fwMatrix.cpp')`""
)
Invoke-MsvcBatch "web_worker_objs" "cl.exe @`"$rspWebObj`""

$rspWebLink = Join-Path $ObjDir "link_web_worker.rsp"
Set-Content -Path $rspWebLink -Encoding ASCII -Value @(
    "/nologo /SUBSYSTEM:CONSOLE /OPT:REF /OPT:ICF /ignore:4221 /ignore:4049 /ignore:4099"
    "/OUT:`"$OutWebExe`""
    "`"$WebObjDir\web_worker.obj`""
    "`"$WebObjDir\fw_web_capture.obj`""
    "`"$WebObjDir\fwMatrix.obj`""
    "`"$ExeObjDir\pbBullet276World.obj`""
    "`"$ExeObjDir\pbClock64.obj`""
    "`"$ExeObjDir\pbWorld.obj`""
    "`"$ExeObjDir\pbHull.obj`""
    "`"$ExeObjDir\pbBenchmark.obj`""
    "`"$BulletLib`""
    "advapi32.lib ws2_32.lib psapi.lib"
)
Invoke-MsvcBatch "PhysicsWebWorker_x64" "link.exe @`"$rspWebLink`""

if ($UpdatePrebuilt) {
    New-Item -ItemType Directory -Force $PrebuiltDir | Out-Null
    foreach ($f in @($OutExe, $OutWebExe, $HavokDll, $ForgeDll, $StockDll)) {
        if (Test-Path $f) {
            Copy-Item -Force $f (Join-Path $PrebuiltDir (Split-Path -Leaf $f))
        }
    }
    Write-Host "[Prebuilt] Updated $PrebuiltDir"
}

Write-Host ""
Write-Host "=== Build Complete ==="
@($OutExe, $OutWebExe, $HavokDll, $ForgeDll, $StockDll) | Where-Object { Test-Path $_ } | Get-Item | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize
