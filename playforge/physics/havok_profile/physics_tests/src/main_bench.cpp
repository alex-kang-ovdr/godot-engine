// PlayForge PhysicsTests 4-Engine x64 Benchmark Harness
// Engines: Havok 2025.1.1 (hknp) | Jolt (Forge-Refactoring-Physics) | Jolt (Godot 4.7.2 Stock) | Bullet 2.76
// Supports both Headless CLI benchmarking (CSV/JSON) and Interactive OpenGL GUI (F1-F4).

#include <fw.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <Windows.h>
#include <psapi.h>
#include <GL/gl.h>
#include <GL/glu.h>

#if defined(min)
#undef min
#endif
#if defined(max)
#undef max
#endif

#include <Physics/pbWorld.h>
#include "pbJoltBridge.h"
#include "pbHavokBridge.h"
#include "pbBullet276World.h"

#include <Benchmarks/pbClock.h>
#include <Benchmarks/pbBenchmark.h>

#include <Benchmarks/Basic/pbFallingBox.h>
#include <Benchmarks/Basic/pbFallingConvexShapes.h>
#include <Benchmarks/Basic/pbVaryingFriction.h>
#include <Benchmarks/Basic/pbVaryingRestitution.h>
#include <Benchmarks/Basic/pbFrictionTest.h>
#include <Benchmarks/Basic/pbFrictionApplicationPoint.h>
#include <Benchmarks/Basic/pbFrictionOnVaryingSlopes.h>
#include <Benchmarks/Basic/pbSlidingBoxOnInclinedBox.h>
#include <Benchmarks/Basic/pbSlidingBoxOnInclinedPlane.h>
#include <Benchmarks/Basic/pbSlidingBoxOnWedgeWelding.h>
#include <Benchmarks/Basic/pbSmallPyramids.h>
#include <Benchmarks/Basic/pbPenetrationRecovery.h>
#include <Benchmarks/Basic/pbPlunger.h>

#include <Benchmarks/Joints/pb30LinkChain.h>
#include <Benchmarks/Joints/pb30LinkBridge.h>
#include <Benchmarks/Joints/pbSliderCrank.h>
#include <Benchmarks/Joints/pbHeavyBoxOnLightRope.h>
#include <Benchmarks/Joints/pbContinuousPhysicsTest.h>
#include <Benchmarks/Joints/pbHeavyBoxSwingingOnLightRope.h>

#include <Benchmarks/Performance/pbPyramidBenchmark.h>
#include <Benchmarks/Performance/pb3200FallingBoxes.h>
#include <Benchmarks/Performance/pb3200FallingBoxesInBasket.h>
#include <Benchmarks/Performance/pb1024ToothpicksInBasket.h>
#include <Benchmarks/Performance/pb1024FallingConvexShapesInBasket.h>
#include <Benchmarks/Performance/pb1024FallingCapsulesInBasket.h>
#include <Benchmarks/Performance/pb1024ConvexMeshesInBasket.h>
#include <Benchmarks/Performance/pbConvexShapesFallingRandomlyOnMesh.h>
#include <Benchmarks/Performance/pbHeavyBoxesDroppedOnConvexShapes.h>
#include <Benchmarks/Performance/pbConvexShapesFallingOnIrregularMesh.h>
#include <Benchmarks/Performance/pbConvexShapesFallingRegularlyOnMesh.h>
#include <Benchmarks/Performance/pbRevoluteJointChains.h>
#include <Benchmarks/Performance/pbSphericalJointChains.h>
#include <Benchmarks/Performance/pbCompoundAsteroid.h>
#include <Benchmarks/Performance/pb1024RandomConvexMeshesInBasket.h>
#include <Benchmarks/Performance/pbDebrisOnUnevenMesh.h>
#include <Benchmarks/Performance/pbAabbTest.h>
#include <Benchmarks/Performance/pbConvexShapesInTriangleSoup.h>

#include <Benchmarks/Compounds/pbSimpleCompoundShapeFalling.h>
#include <Benchmarks/Compounds/pb1024SimpleCompoundShapesFalling.h>
#include <Benchmarks/Compounds/pb1024ComplicatedCompoundShapesFalling.h>

#include <Benchmarks/Raycast/pb200RaysOnConvexShapes.h>
#include <Benchmarks/Raycast/pb1000RaysMovingOverMesh.h>
#include <Benchmarks/Raycast/pb1000RaysShootingAcrossMesh.h>
#include <Benchmarks/Raycast/pb1000RaysShootingAcrossMeshAndCylinders.h>
#include <Benchmarks/Raycast/pb1000RaysMovingOverMatrixOfBoxes.h>
#include <Benchmarks/Raycast/pb1000RaysShootingIntoMatrixOfBoxes.h>

#include <Benchmarks/Particle/pbParticlesOnInclinedPlanes.h>

#include "pbTeamProfileCollideTest.h"
#include "pbTeamProfileOverlapTest.h"
#include "pbHavokRagdollCrowd.h"
#include "pbHavokFastCarRagdollStairs.h"
#include "pbHavokVehicleFleet.h"
#include "pbHavokArticulatedTrucks.h"
#include "pbHavokCharacterCrowd.h"
#include "pbHavokCharacterStairsAndPushed.h"
#include "pbContractTests.h"
#include "pbHavokBreakableWalls.h"
#include "pbHavokStructuralBuildingCollapse.h"
#include "pbHavokShatterTowerAndBridge.h"
#include "pbISMProfileVoxel.h"
#include "pbTheoJansenStrandbeest.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <numeric>
#include <string>
#include <vector>

#define VIEW_SPEED      1.0f
#define VIEW_ZOOM       30.0f
#define VIEW_AZIMUTH    45.0f
#define VIEW_ELEVATION  25.0f
#define WORLD_TIMESTEP  (1.0f / 60.0f)

static char gCubes[] = "on cubes";
static char gSlabs[] = "on slabs";
static char gPoles[] = "on poles";

typedef pbBenchmark* (*pbCreateBenchmarkFn)(pbWorld* pWorld, bool bResetView);

struct pbBenchmarkEntry
{
	const char* mCategory;
	pbCreateBenchmarkFn mCreateFn;
};

static pbBenchmarkEntry gBenchmarkEntries[] =
{
	// Basic (0..14)
	{ "Basic", pbFallingBox::create },
	{ "Basic", pbFallingConvexShapes::create },
	{ "Basic", pbVaryingRestitution::create },
	{ "Basic", pbVaryingFriction::create< 50, 50, 50,   0, gCubes > },
	{ "Basic", pbVaryingFriction::create< 50,  5, 50,   0, gSlabs > },
	{ "Basic", pbVaryingFriction::create< 20, 80, 20, 200, gPoles > },
	{ "Basic", pbFrictionTest::create },
	{ "Basic", pbFrictionApplicationPoint::create },
	{ "Basic", pbFrictionOnVaryingSlopes::create },
	{ "Basic", pbSlidingBoxOnInclinedBox::create },
	{ "Basic", pbSlidingBoxOnInclinedPlane::create },
	{ "Basic", pbSlidingBoxOnWedgeWelding::create },
	{ "Basic", pbPenetrationRecovery::create },
	{ "Basic", pbPlunger::create<false> },
	{ "Basic", pbPlunger::create<true> },

	// Joints (15..19)
	{ "Joints", pb30LinkChain::create },
	{ "Joints", pb30LinkBridge::create },
	{ "Joints", pbSliderCrank::create },
	{ "Joints", pbHeavyBoxOnLightRope::create<500> },
	{ "Joints", pbHeavyBoxSwingingOnLightRope::create },

	// Performance (20..64)
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  1, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  2, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  3, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  1, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  2, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  3, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  1, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  2, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  3, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 20,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 30,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 50,  5 > },
	{ "Performance-Boxes",   pb3200FallingBoxes::create },
	{ "Performance-Boxes",   pb3200FallingBoxesInBasket::create },
	{ "Performance-Convex",  pb1024ToothpicksInBasket::create<false> },
	{ "Performance-Convex",  pb1024ToothpicksInBasket::create<true> },
	{ "Performance-Convex",  pb1024FallingConvexShapesInBasket::create },
	{ "Performance-Convex",  pb1024FallingCapsulesInBasket::create },
	{ "Performance-Convex",  pb1024ConvexMeshesInBasket::create },
	{ "Performance-Convex",  pb1024RandomConvexMeshesInBasket::create },
	{ "Performance-Mesh",    pbConvexShapesFallingRandomlyOnMesh::create },
	{ "Performance-Mesh",    pbHeavyBoxesDroppedOnConvexShapes::create<false> },
	{ "Performance-Mesh",    pbHeavyBoxesDroppedOnConvexShapes::create<true> },
	{ "Performance-Mesh",    pbConvexShapesFallingOnIrregularMesh::create },
	{ "Performance-Mesh",    pbConvexShapesFallingRegularlyOnMesh::create },
	{ "Performance-Joints",  pbRevoluteJointChains::create<10, 5> },
	{ "Performance-Joints",  pbRevoluteJointChains::create<20, 5> },
	{ "Performance-Joints",  pbRevoluteJointChains::create<20, 10> },
	{ "Performance-Joints",  pbSphericalJointChains::create<10, 5> },
	{ "Performance-Joints",  pbSphericalJointChains::create<20, 5> },
	{ "Performance-Joints",  pbSphericalJointChains::create<20, 10> },
	{ "Performance-Compound", pbCompoundAsteroids::create },
	{ "Performance-Mesh",    pbDebrisOnUnevenMesh::create<PB_WELDING_QUALITY> },
	{ "Performance-Mesh",    pbDebrisOnUnevenMesh::create<PB_DEBRIS_QUALITY> },
	{ "Performance-Mesh",    pbAabbTest::create },
	{ "Performance-Mesh",    pbConvexShapesInTriangleSoup::create<false> },
	{ "Performance-Mesh",    pbConvexShapesInTriangleSoup::create<true> },

	// Particle (65)
	{ "Particle", pbParticlesOnInclinedPlanes::create<500, 1, 4> },

	// Compounds (66..68)
	{ "Compounds", pbSimpleCompoundShapeFalling::create },
	{ "Compounds", pb1024SimpleCompoundShapesFalling::create },
	{ "Compounds", pb1024ComplicatedCompoundShapesFalling::create },

	// Raycast (69..74)
	{ "Raycast", pb200RaysOnConvexShapes::create },
	{ "Raycast", pb1000RaysMovingOverMesh::create },
	{ "Raycast", pb1000RaysShootingAcrossMesh::create },
	{ "Raycast", pb1000RaysShootingAcrossMeshAndCylinders::create },
	{ "Raycast", pb1000RaysMovingOverMatrixOfBoxes::create },
	{ "Raycast", pb1000RaysShootingIntoMatrixOfBoxes::create },

	// CollisionProfile (75..76)
	{ "CollisionProfile", pbTeamProfileCollideTest::create },
	{ "CollisionProfile", pbTeamProfileOverlapTest::create },

	// Havok SDK Ported Stress & Performance Demos (77..85)
	{ "Havok-Ragdoll",     pbHavokRagdollCrowd::create },
	{ "Havok-Ragdoll",     pbHavokFastCarRagdollStairs::create },
	{ "Havok-Vehicle",     pbHavokVehicleFleet::create },
	{ "Havok-Vehicle",     pbHavokArticulatedTrucks::create },
	{ "Havok-Character",   pbHavokCharacterCrowd::create },
	{ "Havok-Character",   pbHavokCharacterStairsAndPushed::create },
	{ "Havok-Destruction", pbHavokBreakableWalls::create },
	{ "Havok-Destruction", pbHavokStructuralBuildingCollapse::create },
	{ "Havok-Destruction", pbHavokShatterTowerAndBridge::create },

	// ISMProfile Voxel Terrain Drop & Blast Stress Demos (86..91)
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<24,  false>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<24,  true>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<64,  false>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<64,  true>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<144, false>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<144, true>::create },

	// Theo Jansen Strandbeest Closed-Loop Linkage (92)
	{ "Joints",            pbTheoJansenStrandbeest::create },
};

static const int kMaxEntries = static_cast<int>(sizeof(gBenchmarkEntries) / sizeof(pbBenchmarkEntry));

// ---------------------------------------------------------------------------
// Dynamic Jolt DLL loader (isolates Stock Jolt vs Forge-Refactoring-Physics Jolt)
// ---------------------------------------------------------------------------
struct JoltDllHandle
{
	HMODULE hMod = nullptr;
	PbCreateJoltWorldFn createFn = nullptr;
	PbDestroyJoltWorldFn destroyFn = nullptr;
	PbSetJoltConfigFn configFn = nullptr;
	PbSetJoltSolverIterationsFn solverIterFn = nullptr;
	PbGetJoltSleepingBodyCountFn sleepCountFn = nullptr;
	PbApplyJoltExplosionFn explodeFn = nullptr;

	bool load(const char* dllName)
	{
		if (hMod) return true;
		char exePath[MAX_PATH] = {};
		GetModuleFileNameA(nullptr, exePath, MAX_PATH);
		std::string dir(exePath);
		size_t slash = dir.find_last_of("\\/");
		if (slash != std::string::npos) dir = dir.substr(0, slash + 1);
		else dir.clear();

		std::string fullPath = dir + dllName;
		hMod = LoadLibraryA(fullPath.c_str());
		if (!hMod)
		{
			hMod = LoadLibraryA(dllName);
		}
		if (!hMod)
		{
			std::fprintf(stderr, "ERROR: Failed to load %s (err=%lu)\n", fullPath.c_str(), GetLastError());
			return false;
		}
		createFn = reinterpret_cast<PbCreateJoltWorldFn>(GetProcAddress(hMod, "CreatePbJoltWorld"));
		destroyFn = reinterpret_cast<PbDestroyJoltWorldFn>(GetProcAddress(hMod, "DestroyPbJoltWorld"));
		configFn = reinterpret_cast<PbSetJoltConfigFn>(GetProcAddress(hMod, "SetPbJoltConfig"));
		solverIterFn = reinterpret_cast<PbSetJoltSolverIterationsFn>(GetProcAddress(hMod, "SetPbJoltSolverIterations"));
		sleepCountFn = reinterpret_cast<PbGetJoltSleepingBodyCountFn>(GetProcAddress(hMod, "GetPbJoltSleepingBodyCount"));
		explodeFn = reinterpret_cast<PbApplyJoltExplosionFn>(GetProcAddress(hMod, "ApplyPbJoltExplosion"));
		if (!createFn || !destroyFn)
		{
			std::fprintf(stderr, "ERROR: Missing exports in %s\n", dllName);
			FreeLibrary(hMod);
			hMod = nullptr;
			return false;
		}
		return true;
	}
};

static JoltDllHandle gJoltForgeDll;
static JoltDllHandle gJoltStockDll;

struct HavokDllHandle
{
	HMODULE hMod = nullptr;
	PbCreateHavokWorldFn createFn = nullptr;
	PbDestroyHavokWorldFn destroyFn = nullptr;
	PbSetHavokConfigFn configFn = nullptr;
	PbSetHavokSolverIterationsFn solverIterFn = nullptr;
	PbShutdownHavokGlobalFn shutdownFn = nullptr;
	PbGetHavokSleepingBodyCountFn sleepCountFn = nullptr;
	PbApplyHavokExplosionFn explodeFn = nullptr;

	bool load(const char* dllName = "pb_havok2025.dll")
	{
		if (hMod) return true;
		char exePath[MAX_PATH] = {};
		GetModuleFileNameA(nullptr, exePath, MAX_PATH);
		std::string dir(exePath);
		size_t slash = dir.find_last_of("\\/");
		if (slash != std::string::npos) dir = dir.substr(0, slash + 1);
		else dir.clear();

		std::string fullPath = dir + dllName;
		hMod = LoadLibraryA(fullPath.c_str());
		if (!hMod) hMod = LoadLibraryA(dllName);
		if (!hMod)
		{
			std::fprintf(stderr, "ERROR: Failed to load %s (err=%lu)\n", fullPath.c_str(), GetLastError());
			return false;
		}
		createFn = reinterpret_cast<PbCreateHavokWorldFn>(GetProcAddress(hMod, "CreatePbHavokWorld"));
		destroyFn = reinterpret_cast<PbDestroyHavokWorldFn>(GetProcAddress(hMod, "DestroyPbHavokWorld"));
		configFn = reinterpret_cast<PbSetHavokConfigFn>(GetProcAddress(hMod, "SetPbHavokConfig"));
		solverIterFn = reinterpret_cast<PbSetHavokSolverIterationsFn>(GetProcAddress(hMod, "SetPbHavokSolverIterations"));
		shutdownFn = reinterpret_cast<PbShutdownHavokGlobalFn>(GetProcAddress(hMod, "ShutdownPbHavokGlobal"));
		sleepCountFn = reinterpret_cast<PbGetHavokSleepingBodyCountFn>(GetProcAddress(hMod, "GetPbHavokSleepingBodyCount"));
		explodeFn = reinterpret_cast<PbApplyHavokExplosionFn>(GetProcAddress(hMod, "ApplyPbHavokExplosion"));
		if (!createFn || !destroyFn)
		{
			std::fprintf(stderr, "ERROR: Missing exports in %s\n", dllName);
			FreeLibrary(hMod);
			hMod = nullptr;
			return false;
		}
		return true;
	}
};

static HavokDllHandle gHavok2025Dll;

static const float kColorJoltForge[4] = { 0.0f, 0.85f, 1.0f, 1.0f };
static const float kColorJoltStock[4] = { 0.2f, 0.45f, 1.0f, 1.0f };

static const char* engineIdStr(PbBenchEngine e)
{
	switch (e)
	{
	case PB_ENGINE_HAVOK2025:  return "havok2025";
	case PB_ENGINE_JOLT_FORGE: return "jolt-forge";
	case PB_ENGINE_JOLT_STOCK: return "jolt-stock";
	case PB_ENGINE_BULLET276:  return "bullet276";
	default:                   return "unknown";
	}
}

static bool parseEngineId(const std::string& s, PbBenchEngine& out)
{
	if (s == "havok" || s == "havok2025") { out = PB_ENGINE_HAVOK2025; return true; }
	if (s == "jolt-forge" || s == "forge" || s == "jolt_forge") { out = PB_ENGINE_JOLT_FORGE; return true; }
	if (s == "jolt-stock" || s == "stock" || s == "jolt_stock") { out = PB_ENGINE_JOLT_STOCK; return true; }
	if (s == "bullet" || s == "bullet276") { out = PB_ENGINE_BULLET276; return true; }
	return false;
}

static int gAllowSleep = 0;
static int gStage4Flags = 31;
static int gJoltVelSteps = 10;
static int gJoltPosSteps = 2;
static int gHavokSolverIters = 4;
static bool gVerifyPhysics = false;

struct pbBenchmarkAccessor : public pbBenchmark
{
	const std::vector<pbBody*>& getBodies() const { return mBodies; }
};

static pbWorld* createEngineWorld(PbBenchEngine engine, int threadCount)
{
	switch (engine)
	{
	case PB_ENGINE_HAVOK2025:
		if (!gHavok2025Dll.load()) return nullptr;
		if (gHavok2025Dll.configFn) gHavok2025Dll.configFn(gAllowSleep);
		if (gHavok2025Dll.solverIterFn) gHavok2025Dll.solverIterFn(gHavokSolverIters);
		return gHavok2025Dll.createFn(threadCount);
	case PB_ENGINE_JOLT_FORGE:
		if (!gJoltForgeDll.load("pb_jolt_forge.dll")) return nullptr;
		if (gJoltForgeDll.configFn) gJoltForgeDll.configFn(gAllowSleep, gStage4Flags);
		if (gJoltForgeDll.solverIterFn) gJoltForgeDll.solverIterFn(gJoltVelSteps, gJoltPosSteps);
		return gJoltForgeDll.createFn(threadCount, (threadCount > 1) ? "Jolt-Forge MT" : "Jolt-Forge ST", kColorJoltForge);
	case PB_ENGINE_JOLT_STOCK:
		if (!gJoltStockDll.load("pb_jolt_stock.dll")) return nullptr;
		if (gJoltStockDll.configFn) gJoltStockDll.configFn(gAllowSleep, 0);
		if (gJoltStockDll.solverIterFn) gJoltStockDll.solverIterFn(gJoltVelSteps, gJoltPosSteps);
		return gJoltStockDll.createFn(threadCount, (threadCount > 1) ? "Jolt-Stock MT" : "Jolt-Stock ST", kColorJoltStock);
	case PB_ENGINE_BULLET276:
		pbBullet276SetAllowSleep(gAllowSleep);
		return new pbBullet276World(threadCount);
	default:
		return nullptr;
	}
}

static void destroyEngineWorld(PbBenchEngine engine, pbWorld* pWorld)
{
	if (!pWorld) return;
	if (engine == PB_ENGINE_HAVOK2025 && gHavok2025Dll.destroyFn)
	{
		gHavok2025Dll.destroyFn(pWorld);
		return;
	}
	if (engine == PB_ENGINE_JOLT_FORGE && gJoltForgeDll.destroyFn)
	{
		gJoltForgeDll.destroyFn(pWorld);
		return;
	}
	if (engine == PB_ENGINE_JOLT_STOCK && gJoltStockDll.destroyFn)
	{
		gJoltStockDll.destroyFn(pWorld);
		return;
	}
	delete pWorld;
}

static uint32_t getEngineSleepingCount(PbBenchEngine engine, pbWorld* pWorld)
{
	if (!pWorld) return 0u;
	if (engine == PB_ENGINE_HAVOK2025 && gHavok2025Dll.sleepCountFn)
		return gHavok2025Dll.sleepCountFn(pWorld);
	if (engine == PB_ENGINE_JOLT_FORGE && gJoltForgeDll.sleepCountFn)
		return gJoltForgeDll.sleepCountFn(pWorld);
	if (engine == PB_ENGINE_JOLT_STOCK && gJoltStockDll.sleepCountFn)
		return gJoltStockDll.sleepCountFn(pWorld);
	if (engine == PB_ENGINE_BULLET276)
		return static_cast<pbBullet276World*>(pWorld)->getSleepingBodyCount();
	return 0u;
}

static uint32_t applyEngineExplosion(
	PbBenchEngine engine,
	pbWorld* pWorld,
	float cx, float cy, float cz,
	float radius, float strength, float upward)
{
	if (!pWorld) return 0u;
	if (engine == PB_ENGINE_HAVOK2025 && gHavok2025Dll.explodeFn)
		return gHavok2025Dll.explodeFn(pWorld, cx, cy, cz, radius, strength, upward);
	if (engine == PB_ENGINE_JOLT_FORGE && gJoltForgeDll.explodeFn)
		return gJoltForgeDll.explodeFn(pWorld, cx, cy, cz, radius, strength, upward);
	if (engine == PB_ENGINE_JOLT_STOCK && gJoltStockDll.explodeFn)
		return gJoltStockDll.explodeFn(pWorld, cx, cy, cz, radius, strength, upward);
	if (engine == PB_ENGINE_BULLET276)
		return static_cast<pbBullet276World*>(pWorld)->applyExplosion(cx, cy, cz, radius, strength, upward);
	return 0u;
}

// ---------------------------------------------------------------------------
// Headless CLI Benchmark Execution
// ---------------------------------------------------------------------------
struct SingleRunResult
{
	bool ok = false;
	DWORD crashCode = 0;
	int frames = 0;
	double startupMs = 0.0;
	double meanMs = 0.0;
	double p50Ms = 0.0;
	double p95Ms = 0.0;
	double p99Ms = 0.0;
	double peakMs = 0.0;
	double totalMs = 0.0;
	double privateMb = 0.0;
	std::string demoName;
};

static double gCleanProcessBaseMb = 0.0;

static double getProcessPrivateMb()
{
	PROCESS_MEMORY_COUNTERS_EX pmc{};
	if (GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc)))
	{
		return static_cast<double>(pmc.PrivateUsage) / (1024.0 * 1024.0);
	}
	return 0.0;
}

static double percentile(std::vector<double> v, double p)
{
	if (v.empty()) return 0.0;
	std::sort(v.begin(), v.end());
	double idx = p * static_cast<double>(v.size() - 1);
	size_t lo = static_cast<size_t>(std::floor(idx));
	size_t hi = static_cast<size_t>(std::ceil(idx));
	if (hi >= v.size()) hi = v.size() - 1;
	double frac = idx - static_cast<double>(lo);
	return v[lo] * (1.0 - frac) + v[hi] * frac;
}

static int gExactFrames = 0;
static float gSimFps = 60.0f;

static void runOneBenchmarkInner(
	int demoIdx,
	PbBenchEngine engine,
	int threads,
	int maxFrames,
	bool clearCache,
	int* cacheBuf,
	int cacheBufInts,
	SingleRunResult* out)
{
	srand(0);
	if (gCleanProcessBaseMb <= 0.0)
		gCleanProcessBaseMb = getProcessPrivateMb();
	const double preWorldPrivMb = getProcessPrivateMb();
	pbTicks t0 = pbSystemClock::getTicks();
	pbWorld* pWorld = createEngineWorld(engine, threads);
	if (!pWorld)
	{
		out->ok = false;
		return;
	}
	pbBenchmark* pBench = gBenchmarkEntries[demoIdx].mCreateFn(pWorld, false);
	pbTicks t1 = pbSystemClock::getTicks();
	out->startupMs = pbSystemClock::ticksToMilliSeconds(t1 - t0);
	out->demoName = pBench->getName();

	int nFrames = (gExactFrames > 0) ? gExactFrames : pBench->getFrameCount();
	if (gExactFrames == 0 && maxFrames > 0 && nFrames > maxFrames) nFrames = maxFrames;
	out->frames = nFrames;
	const float stepDt = (gSimFps > 0.0f) ? (1.0f / gSimFps) : WORLD_TIMESTEP;

	std::vector<double> samples;
	samples.reserve(nFrames);

	double sumMs = 0.0;
	double peakMs = 0.0;

	std::vector<pbVector> initPos;
	if (gVerifyPhysics)
	{
		const auto& bodies = static_cast<const pbBenchmarkAccessor*>(pBench)->getBodies();
		initPos.resize(bodies.size());
		for (size_t i = 0; i < bodies.size(); ++i)
			bodies[i]->getPosition(initPos[i]);
	}

	for (int f = 0; f < nFrames; ++f)
	{
		if (clearCache && cacheBuf)
		{
			for (int k = 0; k < cacheBufInts; k += 16)
			{
				cacheBuf[k] ^= 0x4566;
			}
		}
		pbTicks s0 = pbSystemClock::getTicks();
		pBench->step(stepDt);
		pbTicks s1 = pbSystemClock::getTicks();
		double ms = pbSystemClock::ticksToMilliSeconds(s1 - s0);
		samples.push_back(ms);
		sumMs += ms;
		if (ms > peakMs) peakMs = ms;
	}

	if (gVerifyPhysics)
	{
		const auto& bodies = static_cast<const pbBenchmarkAccessor*>(pBench)->getBodies();
		int moved = 0, fellBelow = 0, nanCount = 0;
		double sumY0 = 0.0, sumY1 = 0.0, sumLin = 0.0, sumAng = 0.0;
		float minY = 1e30f, maxY = -1e30f, maxAng = 0.0f;
		for (size_t i = 0; i < initPos.size(); ++i)
		{
			if (std::isfinite(initPos[i].y)) sumY0 += initPos[i].y;
		}
		for (size_t i = 0; i < bodies.size(); ++i)
		{
			pbVector p1, v1, w1;
			bodies[i]->getPosition(p1);
			bodies[i]->getLinearVelocity(v1);
			bodies[i]->getAngularVelocity(w1);
			if (!std::isfinite(p1.x) || !std::isfinite(p1.y) || !std::isfinite(p1.z)) { ++nanCount; continue; }
			sumY1 += p1.y;
			sumLin += pbVecLength(v1);
			float wMag = pbVecLength(w1);
			sumAng += wMag;
			if (wMag > maxAng) maxAng = wMag;
			if (p1.y < minY) minY = p1.y;
			if (p1.y > maxY) maxY = p1.y;
			if (p1.y < -10.0f) ++fellBelow;
			if (i >= initPos.size() || pbVecDistance(initPos[i], p1) > 0.01f) ++moved;
		}
		double invN0 = initPos.empty() ? 0.0 : (1.0 / static_cast<double>(initPos.size()));
		double invN = bodies.empty() ? 0.0 : (1.0 / static_cast<double>(bodies.size()));
		std::printf("   [VERIFY] demo=%2d %-10s n=%zu moved=%d nan=%d below-10=%d meanY=%.2f->%.2f minY=%.2f maxY=%.2f meanV=%.3f meanW=%.3f maxW=%.2f\n",
			demoIdx, engineIdStr(engine), bodies.size(), moved, nanCount, fellBelow,
			sumY0 * invN0, sumY1 * invN, minY, maxY, sumLin * invN, sumAng * invN, maxAng);
		std::fflush(stdout);
	}

	// PlayForge v7-32: Isolate cross-engine retained heap (e.g. Havok hkMemorySystem does not VirtualFree between demos)
	// Non-Havok engines cleanly free their world on destroyEngineWorld(), so subtracting retained pre-world heap yields exact isolated private_mb.
	const double rawPrivMb = getProcessPrivateMb();
	if (engine != PB_ENGINE_HAVOK2025 && preWorldPrivMb > gCleanProcessBaseMb)
	{
		const double deltaMb = std::max(0.0, rawPrivMb - preWorldPrivMb);
		out->privateMb = gCleanProcessBaseMb + deltaMb;
	}
	else
	{
		out->privateMb = rawPrivMb;
	}
	out->totalMs = sumMs;
	out->meanMs = (nFrames > 0) ? (sumMs / static_cast<double>(nFrames)) : 0.0;
	out->p50Ms = percentile(samples, 0.50);
	out->p95Ms = percentile(samples, 0.95);
	out->p99Ms = percentile(samples, 0.99);
	out->peakMs = peakMs;
	out->ok = true;

	delete pBench;
	destroyEngineWorld(engine, pWorld);
}

static bool runOneBenchmarkSEH(
	int demoIdx,
	PbBenchEngine engine,
	int threads,
	int maxFrames,
	bool clearCache,
	int* cacheBuf,
	int cacheBufInts,
	SingleRunResult* out)
{
	__try
	{
		runOneBenchmarkInner(demoIdx, engine, threads, maxFrames, clearCache, cacheBuf, cacheBufInts, out);
		return out->ok;
	}
	__except (EXCEPTION_EXECUTE_HANDLER)
	{
		out->ok = false;
		out->crashCode = GetExceptionCode();
		return false;
	}
}

static std::string csvEscape(const std::string& s)
{
	std::string r = "\"";
	for (char c : s)
	{
		if (c == '"') r += "\"\"";
		else r += c;
	}
	r += "\"";
	return r;
}

static std::vector<int> parseDemoList(const std::string& spec)
{
	std::vector<int> out;
	if (spec == "all" || spec.empty())
	{
		for (int i = 0; i < kMaxEntries; ++i) out.push_back(i);
		return out;
	}
	size_t pos = 0;
	while (pos < spec.size())
	{
		size_t comma = spec.find(',', pos);
		std::string tok = (comma == std::string::npos) ? spec.substr(pos) : spec.substr(pos, comma - pos);
		size_t dash = tok.find('-');
		if (dash != std::string::npos)
		{
			int a = std::atoi(tok.substr(0, dash).c_str());
			int b = std::atoi(tok.substr(dash + 1).c_str());
			for (int i = std::max(0, a); i <= std::min(kMaxEntries - 1, b); ++i)
				out.push_back(i);
		}
		else if (!tok.empty())
		{
			int idx = std::atoi(tok.c_str());
			if (idx >= 0 && idx < kMaxEntries) out.push_back(idx);
		}
		if (comma == std::string::npos) break;
		pos = comma + 1;
	}
	return out;
}

// ---------------------------------------------------------------------------
// Interactive OpenGL GUI State (Multi-Engine Simultaneous Toggle Simulation)
// ---------------------------------------------------------------------------
struct GuiEngineSlot
{
	bool enabled = false;
	pbWorld* world = nullptr;
	pbBenchmark* bench = nullptr;
	double stepMs = 0.0;
	double stepSumMs = 0.0;
	uint64_t stepCount = 0;
	double startupMs = 0.0;
	std::vector<double> stepHistory;
	std::vector<double> stepSamples;
};

struct GuiBlastFx
{
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
	float radius = 15.0f;
	float charge = 0.1f;
	pbTicks startTicks = 0;
	double durMs = 550.0;
};

static constexpr double kGuiChargeMin = 0.10;
static constexpr double kGuiChargeMaxMs = 2000.0;

static int gGuiThreads = 1;
static int gGuiMaxThreads = 32;
static int gGuiDemoIdx = 0;
static int gGuiBenchSelect = -1;
static bool gGuiCtrlDown = false;
static bool gGuiShowGraph = true;
static constexpr size_t kGuiGraphMaxSamples = 240;
static uint64_t gGuiFrame = 0;
static std::string gGuiScreenshotDir;
static bool gGuiCapturePending = false;
static int gGuiCaptureSeq = 0;
static GuiEngineSlot gGuiSlots[PB_ENGINE_COUNT];

// Right-click hold-to-charge explosion state
static bool gGuiRmbDown = false;
static bool gGuiCharging = false;
static pbTicks gGuiChargeStartTicks = 0;
static int gGuiChargeX = 0;
static int gGuiChargeY = 0;
static double gGuiLastBlastPct = 0.0;
static uint32_t gGuiLastBlastAffected = 0;
static pbTicks gGuiLastBlastTicks = 0;
static std::vector<GuiBlastFx> gGuiBlastEffects;

// Cached OpenGL view/projection matrices for exact screen->world ray unprojection
static double gGuiModelView[16] = {};
static double gGuiProjection[16] = {};
static GLint gGuiViewport[4] = {};
static bool gGuiMatricesValid = false;

static double GuiComputeChargeRatio(double holdMs)
{
	const double raw = std::max(0.0, std::min(1.0, holdMs / kGuiChargeMaxMs));
	return kGuiChargeMin + (1.0 - kGuiChargeMin) * raw;
}

static int GuiCountEnabled()
{
	int count = 0;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
		if (gGuiSlots[i].enabled) ++count;
	return count;
}

static void GuiShutdown()
{
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		GuiEngineSlot& s = gGuiSlots[i];
		delete s.bench;
		s.bench = nullptr;
		if (s.world)
		{
			destroyEngineWorld(static_cast<PbBenchEngine>(i), s.world);
			s.world = nullptr;
		}
		s.stepMs = 0.0;
		s.stepSumMs = 0.0;
		s.stepCount = 0;
		s.startupMs = 0.0;
		s.stepHistory.clear();
		s.stepSamples.clear();
	}
	gGuiFrame = 0;
	gGuiCharging = false;
	gGuiBlastEffects.clear();
}

static void GuiStartup(bool resetView = true)
{
	if (GuiCountEnabled() == 0)
		gGuiSlots[PB_ENGINE_JOLT_FORGE].enabled = true;

	bool firstReset = resetView;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled) continue;
		srand(0);
		const PbBenchEngine eng = static_cast<PbBenchEngine>(i);
		const int effThreads = (eng == PB_ENGINE_BULLET276) ? 1 : gGuiThreads;
		pbTicks t0 = pbSystemClock::getTicks();
		s.world = createEngineWorld(eng, effThreads);
		s.bench = s.world ? gBenchmarkEntries[gGuiDemoIdx].mCreateFn(s.world, firstReset) : nullptr;
		pbTicks t1 = pbSystemClock::getTicks();
		s.startupMs = pbSystemClock::ticksToMilliSeconds(t1 - t0);
		s.stepMs = 0.0;
		s.stepSumMs = 0.0;
		s.stepCount = 0;
		firstReset = false;
	}
	gGuiFrame = 0;
}

static void GuiToggleEngine(PbBenchEngine eng)
{
	const int idx = static_cast<int>(eng);
	if (idx < 0 || idx >= PB_ENGINE_COUNT) return;
	// Keep at least 1 engine enabled so viewport never goes empty
	if (gGuiSlots[idx].enabled && GuiCountEnabled() <= 1)
		return;
	GuiShutdown();
	gGuiSlots[idx].enabled = !gGuiSlots[idx].enabled;
	GuiStartup(false);
}

static void GuiTriggerExplosionAtScreen(int screenX, int screenY, double charge)
{
	if (!gGuiMatricesValid || gGuiViewport[2] <= 0 || gGuiViewport[3] <= 0)
		return;

	pbWorld* pickWorld = nullptr;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		if (gGuiSlots[i].enabled && gGuiSlots[i].world)
		{
			pickWorld = gGuiSlots[i].world;
			break;
		}
	}
	if (!pickWorld) return;

	const double winX = static_cast<double>(screenX);
	const double winY = static_cast<double>(gGuiViewport[3] - screenY);

	double nx = 0.0, ny = 0.0, nz = 0.0;
	double fx = 0.0, fy = 0.0, fz = 0.0;
	if (!gluUnProject(winX, winY, 0.0, gGuiModelView, gGuiProjection, gGuiViewport, &nx, &ny, &nz))
		return;
	if (!gluUnProject(winX, winY, 1.0, gGuiModelView, gGuiProjection, gGuiViewport, &fx, &fy, &fz))
		return;

	float ox = static_cast<float>(nx);
	float oy = static_cast<float>(ny);
	float oz = static_cast<float>(nz);
	float dx = static_cast<float>(fx - nx);
	float dy = static_cast<float>(fy - ny);
	float dz = static_cast<float>(fz - nz);
	const float dLen = std::sqrt(dx * dx + dy * dy + dz * dz);
	if (dLen > 1e-6f) { dx /= dLen; dy /= dLen; dz /= dLen; }
	else { dx = 0.0f; dy = -1.0f; dz = 0.0f; }

	const pbVector p0(ox, oy, oz);
	const pbVector p1(ox + dx * 2000.0f, oy + dy * 2000.0f, oz + dz * 2000.0f);
	pbWorldRayCastResult hit{};
	hit.mpBody = nullptr;
	pickWorld->castRay(hit, p0, p1);

	pbVector center;
	if (hit.mpBody != nullptr)
	{
		center = hit.mHitPosition;
	}
	else if (std::fabs(dy) > 1e-4f && (-oy / dy) > 0.5f && (-oy / dy) < 1500.0f)
	{
		const float tPlane = -oy / dy;
		center = pbVector(ox + dx * tPlane, 1.0f, oz + dz * tPlane);
	}
	else
	{
		center = pbVector(ox + dx * 40.0f, oy + dy * 40.0f, oz + dz * 40.0f);
	}

	const float camDist = pbVecDistance(p0, center);
	const float maxRadius = std::max(10.0f, std::min(45.0f, camDist * 0.25f));
	const float c = static_cast<float>(charge);
	const float radius = maxRadius * (0.35f + 0.65f * c);
	const float strength = 28.0f * c;
	const float upward = 9.0f * c;

	uint32_t maxAffected = 0;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled || !s.world) continue;
		uint32_t aff = applyEngineExplosion(
			static_cast<PbBenchEngine>(i), s.world,
			center.x, center.y, center.z,
			radius, strength, upward);
		if (s.bench)
		{
			aff += s.bench->onUserExplosion(center.x, center.y, center.z, radius, strength, upward);
		}
		if (aff > maxAffected) maxAffected = aff;
	}

	const pbTicks nowTicks = pbSystemClock::getTicks();
	gGuiLastBlastPct = charge * 100.0;
	gGuiLastBlastAffected = maxAffected;
	gGuiLastBlastTicks = nowTicks;

	GuiBlastFx fxObj;
	fxObj.x = center.x;
	fxObj.y = center.y;
	fxObj.z = center.z;
	fxObj.radius = radius;
	fxObj.charge = c;
	fxObj.startTicks = nowTicks;
	fxObj.durMs = 550.0;
	gGuiBlastEffects.push_back(fxObj);
	if (gGuiBlastEffects.size() > 16)
		gGuiBlastEffects.erase(gGuiBlastEffects.begin());

	if (fwIsTimerStopped())
		fwStepTimer(WORLD_TIMESTEP);
}

static void GuiDrawBlastEffects3D()
{
	if (gGuiBlastEffects.empty()) return;

	const pbTicks nowTicks = pbSystemClock::getTicks();
	gGuiBlastEffects.erase(
		std::remove_if(gGuiBlastEffects.begin(), gGuiBlastEffects.end(), [&](const GuiBlastFx& fx) {
			return pbSystemClock::ticksToMilliSeconds(nowTicks - fx.startTicks) >= fx.durMs;
		}),
		gGuiBlastEffects.end());

	if (gGuiBlastEffects.empty()) return;

	glPushAttrib(GL_ENABLE_BIT | GL_LINE_BIT | GL_CURRENT_BIT | GL_COLOR_BUFFER_BIT);
	glDisable(GL_LIGHTING);
	glDisable(GL_TEXTURE_2D);
	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
	glLineWidth(2.5f);

	const int kSegs = 40;
	for (const GuiBlastFx& fx : gGuiBlastEffects)
	{
		const double elapsedMs = pbSystemClock::ticksToMilliSeconds(nowTicks - fx.startTicks);
		const float t = std::max(0.0f, std::min(1.0f, static_cast<float>(elapsedMs / fx.durMs)));
		const float easeOut = 1.0f - (1.0f - t) * (1.0f - t);
		const float curR = fx.radius * (0.15f + 0.85f * easeOut);
		const float alpha = (1.0f - t) * 0.90f;

		const float rCol = 1.0f;
		const float gCol = (fx.charge > 0.75f) ? (0.35f * (1.0f - t)) : (0.65f * (1.0f - t * 0.5f));
		const float bCol = 0.12f;

		glColor4f(rCol, gCol, bCol, alpha);
		// Horizontal shockwave ring
		glBegin(GL_LINE_LOOP);
		for (int s = 0; s < kSegs; ++s)
		{
			const float ang = (2.0f * 3.14159265f * s) / kSegs;
			glVertex3f(fx.x + std::cos(ang) * curR, fx.y, fx.z + std::sin(ang) * curR);
		}
		glEnd();

		// Two vertical shockwave meridian rings
		glColor4f(rCol, gCol + 0.15f, 0.25f, alpha * 0.7f);
		glBegin(GL_LINE_LOOP);
		for (int s = 0; s < kSegs; ++s)
		{
			const float ang = (2.0f * 3.14159265f * s) / kSegs;
			glVertex3f(fx.x + std::cos(ang) * curR, fx.y + std::sin(ang) * curR, fx.z);
		}
		glEnd();

		glBegin(GL_LINE_LOOP);
		for (int s = 0; s < kSegs; ++s)
		{
			const float ang = (2.0f * 3.14159265f * s) / kSegs;
			glVertex3f(fx.x, fx.y + std::sin(ang) * curR, fx.z + std::cos(ang) * curR);
		}
		glEnd();
	}

	glPopAttrib();
}

static void GuiDrawOverlayBox2D(
	float x0, float y0, float x1, float y1,
	const float bgRgba[4], const float borderRgba[4], float borderWidth = 2.0f)
{
	GLint vp[4];
	glGetIntegerv(GL_VIEWPORT, vp);
	if (vp[2] <= 0 || vp[3] <= 0) return;

	glPushAttrib(GL_ENABLE_BIT | GL_LINE_BIT | GL_CURRENT_BIT | GL_COLOR_BUFFER_BIT);
	glMatrixMode(GL_PROJECTION);
	glPushMatrix();
	glLoadIdentity();
	glOrtho(0.0, static_cast<double>(vp[2]), static_cast<double>(vp[3]), 0.0, -1.0, 1.0);
	glMatrixMode(GL_MODELVIEW);
	glPushMatrix();
	glLoadIdentity();

	glDisable(GL_DEPTH_TEST);
	glDisable(GL_LIGHTING);
	glDisable(GL_TEXTURE_2D);
	glDisable(GL_CULL_FACE);
	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);

	glColor4fv(bgRgba);
	glBegin(GL_QUADS);
	glVertex2f(x0, y0);
	glVertex2f(x1, y0);
	glVertex2f(x1, y1);
	glVertex2f(x0, y1);
	glEnd();

	glLineWidth(borderWidth);
	glColor4fv(borderRgba);
	glBegin(GL_LINE_LOOP);
	glVertex2f(x0, y0);
	glVertex2f(x1, y0);
	glVertex2f(x1, y1);
	glVertex2f(x0, y1);
	glEnd();

	glPopMatrix();
	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	glMatrixMode(GL_MODELVIEW);
	glPopAttrib();
}

static void GuiDrawChargeRing2D(int cx, int cy, double charge, double holdMs)
{
	GLint vp[4];
	glGetIntegerv(GL_VIEWPORT, vp);
	if (vp[2] <= 0 || vp[3] <= 0) return;

	const bool isFull = (charge >= 0.999);
	const float rOuter = isFull ? 32.0f : 28.0f;
	const float rInner = rOuter - 6.0f;

	float arcCol[4];
	if (isFull) { arcCol[0] = 0.94f; arcCol[1] = 0.27f; arcCol[2] = 0.27f; arcCol[3] = 0.98f; }
	else if (charge > 0.55) { arcCol[0] = 0.98f; arcCol[1] = 0.45f; arcCol[2] = 0.09f; arcCol[3] = 0.95f; }
	else if (charge > 0.25) { arcCol[0] = 0.96f; arcCol[1] = 0.62f; arcCol[2] = 0.04f; arcCol[3] = 0.95f; }
	else { arcCol[0] = 0.22f; arcCol[1] = 0.74f; arcCol[2] = 0.97f; arcCol[3] = 0.95f; }

	glPushAttrib(GL_ENABLE_BIT | GL_LINE_BIT | GL_CURRENT_BIT | GL_COLOR_BUFFER_BIT);
	glMatrixMode(GL_PROJECTION);
	glPushMatrix();
	glLoadIdentity();
	glOrtho(0.0, static_cast<double>(vp[2]), static_cast<double>(vp[3]), 0.0, -1.0, 1.0);
	glMatrixMode(GL_MODELVIEW);
	glPushMatrix();
	glLoadIdentity();

	glDisable(GL_DEPTH_TEST);
	glDisable(GL_LIGHTING);
	glDisable(GL_TEXTURE_2D);
	glDisable(GL_CULL_FACE);
	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);

	const int kSegs = 48;
	const float fCx = static_cast<float>(cx);
	const float fCy = static_cast<float>(cy);

	// Background dark translucent ring track
	glColor4f(0.05f, 0.08f, 0.14f, 0.78f);
	glBegin(GL_QUAD_STRIP);
	for (int i = 0; i <= kSegs; ++i)
	{
		const float ang = -3.14159265f * 0.5f + (2.0f * 3.14159265f * i) / kSegs;
		const float ca = std::cos(ang), sa = std::sin(ang);
		glVertex2f(fCx + ca * rInner, fCy + sa * rInner);
		glVertex2f(fCx + ca * rOuter, fCy + sa * rOuter);
	}
	glEnd();

	// Filled charge arc (starts at 12 o'clock clockwise, 10%..100%)
	const int fillSegs = std::max(2, static_cast<int>(std::round(charge * kSegs)));
	glColor4fv(arcCol);
	glBegin(GL_QUAD_STRIP);
	for (int i = 0; i <= fillSegs; ++i)
	{
		const float ang = -3.14159265f * 0.5f + (2.0f * 3.14159265f * i) / kSegs;
		const float ca = std::cos(ang), sa = std::sin(ang);
		glVertex2f(fCx + ca * (rInner + 0.8f), fCy + sa * (rInner + 0.8f));
		glVertex2f(fCx + ca * (rOuter - 0.8f), fCy + sa * (rOuter - 0.8f));
	}
	glEnd();

	// Center crosshair dot
	glColor4f(1.0f, 1.0f, 1.0f, 0.90f);
	glLineWidth(1.5f);
	glBegin(GL_LINES);
	glVertex2f(fCx - 5.0f, fCy); glVertex2f(fCx + 5.0f, fCy);
	glVertex2f(fCx, fCy - 5.0f); glVertex2f(fCx, fCy + 5.0f);
	glEnd();

	glPopMatrix();
	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	glMatrixMode(GL_MODELVIEW);
	glPopAttrib();

	// Label pill above cursor ring
	char label[64];
	const int pct = static_cast<int>(std::round(charge * 100.0));
	if (isFull)
		std::snprintf(label, sizeof(label), "BLAST MAX 100%% (%.1fs)", holdMs / 1000.0);
	else
		std::snprintf(label, sizeof(label), "BLAST %d%% (%.1fs)", pct, holdMs / 1000.0);

	const int textW = static_cast<int>(std::strlen(label)) * 8 + 14;
	const int boxX = std::max(6, std::min(vp[2] - textW - 6, cx - textW / 2));
	const int boxY = std::max(6, cy - static_cast<int>(rOuter) - 28);
	const float pillBg[4] = { 0.04f, 0.07f, 0.13f, 0.88f };
	GuiDrawOverlayBox2D(
		static_cast<float>(boxX), static_cast<float>(boxY),
		static_cast<float>(boxX + textW), static_cast<float>(boxY + 20),
		pillBg, arcCol, 1.5f);
	fwDrawText(boxX + 7, boxY + 15, arcCol, "%s", label);
}

static void GuiOnUpdate(float dt, float)
{
	if (dt <= 0.0f) return;
	bool steppedAny = false;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled || !s.bench) continue;
		pbTicks s0 = pbSystemClock::getTicks();
		s.bench->step(WORLD_TIMESTEP);
		pbTicks s1 = pbSystemClock::getTicks();
		s.stepMs = pbSystemClock::ticksToMilliSeconds(s1 - s0);
		s.stepSumMs += s.stepMs;
		s.stepCount++;
		s.stepHistory.push_back(s.stepMs);
		if (s.stepHistory.size() > kGuiGraphMaxSamples)
			s.stepHistory.erase(s.stepHistory.begin());
		s.stepSamples.push_back(s.stepMs);
		if (s.stepSamples.size() > 600)
			s.stepSamples.erase(s.stepSamples.begin());
		steppedAny = true;
	}
	if (steppedAny) gGuiFrame++;
}

static void GuiDrawPerfGraph2D()
{
	if (!gGuiShowGraph || !gGuiMatricesValid) return;

	const int vpW = gGuiViewport[2];
	const int vpH = gGuiViewport[3];
	if (vpW < 240 || vpH < 260) return;

	const int graphH = std::max(120, std::min(190, vpH / 4));
	const int x0 = 10;
	const int x1 = vpW - 10;
	const int y1 = vpH - 10;
	const int y0 = y1 - graphH;

	const float panelBg[4] = { 0.03f, 0.05f, 0.10f, 0.84f };
	const float panelBorder[4] = { 0.35f, 0.45f, 0.58f, 0.65f };
	GuiDrawOverlayBox2D(
		static_cast<float>(x0), static_cast<float>(y0),
		static_cast<float>(x1), static_cast<float>(y1),
		panelBg, panelBorder, 1.5f);

	double maxVal = 0.25;
	size_t maxLen = 0;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		const GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled) continue;
		if (s.stepHistory.size() > maxLen) maxLen = s.stepHistory.size();
		for (double v : s.stepHistory)
			if (v > maxVal) maxVal = v;
	}
	maxVal *= 1.15;

	const float plotX0 = static_cast<float>(x0 + 10);
	const float plotX1 = static_cast<float>(x1 - 66);
	const float plotY0 = static_cast<float>(y0 + 26);
	const float plotY1 = static_cast<float>(y1 - 10);
	const float plotW = std::max(10.0f, plotX1 - plotX0);
	const float plotH = std::max(10.0f, plotY1 - plotY0);

	glPushAttrib(GL_ENABLE_BIT | GL_LINE_BIT | GL_CURRENT_BIT | GL_COLOR_BUFFER_BIT);
	glMatrixMode(GL_PROJECTION);
	glPushMatrix();
	glLoadIdentity();
	glOrtho(0.0, static_cast<double>(vpW), static_cast<double>(vpH), 0.0, -1.0, 1.0);
	glMatrixMode(GL_MODELVIEW);
	glPushMatrix();
	glLoadIdentity();

	glDisable(GL_DEPTH_TEST);
	glDisable(GL_LIGHTING);
	glDisable(GL_TEXTURE_2D);
	glDisable(GL_CULL_FACE);
	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);

	// Horizontal Y-axis gridlines (0%, 25%, 50%, 75%, 100%)
	glLineWidth(1.0f);
	glColor4f(0.58f, 0.64f, 0.72f, 0.24f);
	static const double kFracs[5] = { 0.0, 0.25, 0.50, 0.75, 1.0 };
	glBegin(GL_LINES);
	for (int g = 0; g < 5; ++g)
	{
		const float gy = plotY1 - static_cast<float>(kFracs[g]) * plotH;
		glVertex2f(plotX0, gy);
		glVertex2f(plotX1, gy);
	}
	glEnd();

	// Per-engine step-time polylines in matching engine colors
	if (maxLen >= 2)
	{
		glLineWidth(2.2f);
		for (int i = 0; i < PB_ENGINE_COUNT; ++i)
		{
			const GuiEngineSlot& s = gGuiSlots[i];
			if (!s.enabled || !s.world || s.stepHistory.size() < 2) continue;
			const float* col = s.world->getWorldColor();
			glColor4f(col[0], col[1], col[2], 0.96f);
			const size_t n = s.stepHistory.size();
			glBegin(GL_LINE_STRIP);
			for (size_t k = 0; k < n; ++k)
			{
				const float fx = plotX0 + (static_cast<float>(k) / static_cast<float>(std::max<size_t>(1, maxLen - 1))) * plotW;
				const float fy = plotY1 - static_cast<float>(s.stepHistory[k] / maxVal) * plotH;
				glVertex2f(fx, std::max(plotY0, std::min(plotY1, fy)));
			}
			glEnd();
		}
	}

	glPopMatrix();
	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	glMatrixMode(GL_MODELVIEW);
	glPopAttrib();

	// Right-side Y-axis tick labels
	const float tickCol[4] = { 0.65f, 0.74f, 0.84f, 1.0f };
	for (int g = 0; g < 5; ++g)
	{
		const int gy = static_cast<int>(plotY1 - static_cast<float>(kFracs[g]) * plotH);
		const double val = maxVal * kFracs[g];
		if (val < 1.0)
			fwDrawText(static_cast<int>(plotX1) + 6, gy + 4, tickCol, "%.2fms", val);
		else
			fwDrawText(static_cast<int>(plotX1) + 6, gy + 4, tickCol, "%.1fms", val);
	}

	// Graph header & inline color-coded legend
	const float hdrCol[4] = { 0.82f, 0.88f, 0.95f, 1.0f };
	fwDrawText(x0 + 10, y0 + 17, hdrCol, "Step Time Graph (max %.2f ms | last %zuf | G:Toggle)", maxVal, maxLen);

	int legX = x0 + 360;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		const GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled || !s.world) continue;
		if (legX + 150 > x1 - 70) break;
		char seg[64];
		std::snprintf(seg, sizeof(seg), "[%s: %.2fms]", s.world->getName(), s.stepMs);
		fwDrawText(legX, y0 + 17, s.world->getWorldColor(), "%s", seg);
		legX += static_cast<int>(std::strlen(seg)) * 7 + 16;
	}
}

static void GuiDrawEngineSummaryCards2D(int startY, int fastestIdx, int slowestIdx, int activeMeasured, int* outBottomY)
{
	if (!gGuiMatricesValid)
	{
		if (outBottomY) *outBottomY = startY;
		return;
	}

	static const char* kKeyTags[PB_ENGINE_COUNT] = { "F1", "F2", "F3", "F4" };
	static const char* kShortSub[PB_ENGINE_COUNT] = { "hknp 4-iter", "Stage6/7 AVX2", "Stock Baseline", "1T Legacy SI" };

	const int vpW = gGuiViewport[2];
	const int cardW = 286;
	const int cardH = 72;
	const int gapX = 10;
	const int gapY = 8;

	int curX = 8;
	int curY = startY;
	int maxBottom = startY;

	const float cardBg[4] = { 0.04f, 0.06f, 0.11f, 0.86f };
	const float mutedCol[4] = { 0.58f, 0.66f, 0.76f, 1.0f };
	const float subCol[4] = { 0.75f, 0.82f, 0.90f, 1.0f };
	const float fastCol[4] = { 0.20f, 0.95f, 0.68f, 1.0f };
	const float slowCol[4] = { 0.98f, 0.48f, 0.40f, 1.0f };

	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		const GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled || !s.world) continue;

		if (curX + cardW > vpW - 8 && curX > 8)
		{
			curX = 8;
			curY += cardH + gapY;
		}

		const float* engCol = s.world->getWorldColor();
		const float borderCol[4] = { engCol[0], engCol[1], engCol[2], 0.92f };
		GuiDrawOverlayBox2D(
			static_cast<float>(curX), static_cast<float>(curY),
			static_cast<float>(curX + cardW), static_cast<float>(curY + cardH),
			cardBg, borderCol, (activeMeasured >= 2 && i == fastestIdx) ? 2.4f : 1.5f);

		// Small color indicator square inside card top-left
		const float dotBorder[4] = { engCol[0], engCol[1], engCol[2], 1.0f };
		GuiDrawOverlayBox2D(
			static_cast<float>(curX + 9), static_cast<float>(curY + 8),
			static_cast<float>(curX + 19), static_cast<float>(curY + 18),
			engCol, dotBorder, 1.0f);

		const int effT = (i == PB_ENGINE_BULLET276) ? 1 : gGuiThreads;
		fwDrawText(curX + 25, curY + 18, engCol, "[%s] %s (%dT)", kKeyTags[i], s.world->getName(), effT);

		if (activeMeasured >= 2 && i == fastestIdx)
			fwDrawText(curX + cardW - 68, curY + 18, fastCol, "FASTEST");
		else if (activeMeasured >= 2 && i == slowestIdx)
			fwDrawText(curX + cardW - 68, curY + 18, slowCol, "SLOWEST");
		else
			fwDrawText(curX + cardW - 96, curY + 18, mutedCol, "%s", kShortSub[i]);

		const double meanMs = (s.stepCount > 0) ? (s.stepSumMs / static_cast<double>(s.stepCount)) : 0.0;
		const double p50Ms = s.stepSamples.empty() ? 0.0 : percentile(s.stepSamples, 0.50);
		const double p95Ms = s.stepSamples.empty() ? 0.0 : percentile(s.stepSamples, 0.95);
		const size_t bodyCnt = s.bench ? static_cast<const pbBenchmarkAccessor*>(s.bench)->getBodies().size() : 0;
		const uint32_t sleepCnt = getEngineSleepingCount(static_cast<PbBenchEngine>(i), s.world);

		fwDrawText(curX + 10, curY + 34, mutedCol, "STEP       MEAN       P50        P95");
		fwDrawText(curX + 10, curY + 50, FW_COLOR_WHITE,
			"%-9.3f  %-9.3f  %-9.3f  %-9.3f",
			s.stepMs, meanMs, p50Ms, p95Ms);
		fwDrawText(curX + 10, curY + 66, subCol,
			"Bodies: %zu   Sleep: %u   Start: %.1fms",
			bodyCnt, sleepCnt, s.startupMs);

		maxBottom = std::max(maxBottom, curY + cardH);
		curX += cardW + gapX;
	}

	if (outBottomY) *outBottomY = maxBottom;
}

static void GuiOnRender(float, float)
{
	// Capture live 3D camera matrices before any 2D overlay changes GL state
	glGetDoublev(GL_MODELVIEW_MATRIX, gGuiModelView);
	glGetDoublev(GL_PROJECTION_MATRIX, gGuiProjection);
	glGetIntegerv(GL_VIEWPORT, gGuiViewport);
	gGuiMatricesValid = (gGuiViewport[2] > 0 && gGuiViewport[3] > 0);

	const char* demoName = "";
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		GuiEngineSlot& s = gGuiSlots[i];
		if (s.enabled && s.bench && s.world)
		{
			s.bench->draw(WORLD_TIMESTEP);
			if (demoName[0] == '\0')
				demoName = s.bench->getName();
		}
	}

	// Render 3D expanding shockwave rings
	GuiDrawBlastEffects3D();

	// Find fastest vs slowest among active engines (when >= 2 engines enabled)
	int fastestIdx = -1;
	int slowestIdx = -1;
	double fastestMean = 1e30;
	double slowestMean = -1.0;
	int activeMeasured = 0;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		const GuiEngineSlot& s = gGuiSlots[i];
		if (!s.enabled || !s.world || s.stepCount == 0) continue;
		const double m = s.stepSumMs / static_cast<double>(s.stepCount);
		if (m <= 0.0) continue;
		++activeMeasured;
		if (m < fastestMean) { fastestMean = m; fastestIdx = i; }
		if (m > slowestMean) { slowestMean = m; slowestIdx = i; }
	}

	// Top-right / top-center Fastest vs Slowest comparison pill banner (never overlaps fw's top-left text)
	if (activeMeasured >= 2 && fastestIdx >= 0 && slowestIdx >= 0 && fastestIdx != slowestIdx && gGuiMatricesValid)
	{
		const double ratio = slowestMean / fastestMean;
		const double pctFaster = (1.0 - fastestMean / slowestMean) * 100.0;
		char banner[256];
		if (ratio >= 1.02)
		{
			std::snprintf(banner, sizeof(banner),
				"FASTEST vs SLOWEST: %s %.2fx faster than %s (-%.1f%% mean ms | %.2f vs %.2f ms)",
				gGuiSlots[fastestIdx].world->getName(),
				ratio,
				gGuiSlots[slowestIdx].world->getName(),
				pctFaster,
				fastestMean,
				slowestMean);
		}
		else
		{
			std::snprintf(banner, sizeof(banner),
				"FASTEST vs SLOWEST: ~TIE (%s %.2f ms vs %s %.2f ms)",
				gGuiSlots[fastestIdx].world->getName(), fastestMean,
				gGuiSlots[slowestIdx].world->getName(), slowestMean);
		}

		const int textPx = static_cast<int>(std::strlen(banner)) * 7 + 26;
		const int maxRightW = std::max(280, gGuiViewport[2] - 335);
		const int pillW = std::min(maxRightW, std::max(340, textPx));
		const int pillX = std::max(325, std::min(gGuiViewport[2] - pillW - 10, (gGuiViewport[2] - pillW) / 2));
		const int pillY = 10;
		const float bgRgba[4] = { 0.04f, 0.11f, 0.14f, 0.90f };
		const float borderRgba[4] = { 0.06f, 0.73f, 0.51f, 0.96f };
		const float textRgba[4] = { 0.20f, 0.95f, 0.68f, 1.0f };
		GuiDrawOverlayBox2D(
			static_cast<float>(pillX), static_cast<float>(pillY),
			static_cast<float>(pillX + pillW), static_cast<float>(pillY + 26),
			bgRgba, borderRgba, 2.0f);
		fwDrawText(pillX + 12, pillY + 18, textRgba, "%s", banner);
	}

	fwDrawText(5, 60, FW_COLOR_WHITE,
		"Demo %d/%d [%s]: %s | frame: %llu | %dT | Iter: J%d/%d H%d | Sleep: %s | Active Engines: %d",
		gGuiDemoIdx, kMaxEntries - 1,
		gBenchmarkEntries[gGuiDemoIdx].mCategory,
		demoName,
		static_cast<unsigned long long>(gGuiFrame),
		gGuiThreads,
		gJoltVelSteps, gJoltPosSteps, gHavokSolverIters,
		gAllowSleep ? "ON" : "OFF",
		GuiCountEnabled());

	fwDrawText(5, 76, FW_COLOR_YELLOW,
		"Toggle: [F1:%s Havok] [F2:%s Forge] [F3:%s Stock] [F4:%s Bullet] | 1-9,0=16T | [/]:Iter | L:Sleep | G:Graph | RMB:Blast",
		gGuiSlots[PB_ENGINE_HAVOK2025].enabled ? "ON " : "OFF",
		gGuiSlots[PB_ENGINE_JOLT_FORGE].enabled ? "ON " : "OFF",
		gGuiSlots[PB_ENGINE_JOLT_STOCK].enabled ? "ON " : "OFF",
		gGuiSlots[PB_ENGINE_BULLET276].enabled ? "ON " : "OFF");

	// Per-engine summary cards (STEP / MEAN / P50 / P95 / Bodies / Sleep / Start)
	int cardsBottomY = 86;
	GuiDrawEngineSummaryCards2D(86, fastestIdx, slowestIdx, activeMeasured, &cardsBottomY);

	// Brief confirmation line after firing a blast
	if (gGuiLastBlastTicks != 0)
	{
		const double sinceMs = pbSystemClock::ticksToMilliSeconds(pbSystemClock::getTicks() - gGuiLastBlastTicks);
		if (sinceMs < 2500.0)
		{
			const float orangeCol[4] = { 1.0f, 0.65f, 0.20f, 1.0f };
			fwDrawText(10, cardsBottomY + 18, orangeCol,
				"[BLAST] Power: %.0f%% | Max affected bodies/engine: %u (applied to all %d active engines)",
				gGuiLastBlastPct, gGuiLastBlastAffected, GuiCountEnabled());
		}
	}

	// Bottom real-time performance graph (ON by default, toggle with G)
	GuiDrawPerfGraph2D();

	// 2D cursor charge ring gauge while holding right mouse button
	if (gGuiCharging)
	{
		const double holdMs = pbSystemClock::ticksToMilliSeconds(pbSystemClock::getTicks() - gGuiChargeStartTicks);
		const double charge = GuiComputeChargeRatio(holdMs);
		GuiDrawChargeRing2D(gGuiChargeX, gGuiChargeY, charge, holdMs);
	}

	// Built-in F12 GPU framebuffer capture (glReadPixels -> 24-bit BMP)
	if (gGuiCapturePending && gGuiMatricesValid && gGuiViewport[2] > 0 && gGuiViewport[3] > 0)
	{
		gGuiCapturePending = false;
		const int w = gGuiViewport[2];
		const int h = gGuiViewport[3];
		const int rowStride = ((w * 3 + 3) / 4) * 4;
		std::vector<uint8_t> pixels(static_cast<size_t>(rowStride) * static_cast<size_t>(h), 0);
		glFinish();
		glReadBuffer(GL_BACK);
		glPixelStorei(GL_PACK_ALIGNMENT, 4);
		glReadPixels(0, 0, w, h, GL_BGR_EXT, GL_UNSIGNED_BYTE, pixels.data());

		++gGuiCaptureSeq;
		char fname[512];
		if (!gGuiScreenshotDir.empty())
			std::snprintf(fname, sizeof(fname), "%s\\gui_shot_%02d.bmp", gGuiScreenshotDir.c_str(), gGuiCaptureSeq);
		else
			std::snprintf(fname, sizeof(fname), "gui_shot_%02d.bmp", gGuiCaptureSeq);

		FILE* fp = std::fopen(fname, "wb");
		if (fp)
		{
			BITMAPFILEHEADER bfh{};
			BITMAPINFOHEADER bih{};
			const uint32_t imgBytes = static_cast<uint32_t>(pixels.size());
			bfh.bfType = 0x4D42; // 'BM'
			bfh.bfOffBits = sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER);
			bfh.bfSize = bfh.bfOffBits + imgBytes;
			bih.biSize = sizeof(BITMAPINFOHEADER);
			bih.biWidth = w;
			bih.biHeight = h;
			bih.biPlanes = 1;
			bih.biBitCount = 24;
			bih.biCompression = BI_RGB;
			bih.biSizeImage = imgBytes;
			std::fwrite(&bfh, sizeof(bfh), 1, fp);
			std::fwrite(&bih, sizeof(bih), 1, fp);
			std::fwrite(pixels.data(), 1, pixels.size(), fp);
			std::fclose(fp);
		}
	}
}

static void GuiOnKeyboard(int key, bool bKeyDown, bool)
{
	static const int kF1 = 0x70, kF2 = 0x71, kF3 = 0x72, kF4 = 0x73;
	static const int kCtrl = 0x11, kLeft = 0x25, kUp = 0x26, kRight = 0x27, kDown = 0x28;
	static const int kPause = 0x13, kSpace = 0x20;

	if (gGuiCtrlDown)
	{
		if (bKeyDown && key >= '0' && key <= '9')
		{
			gGuiBenchSelect = (gGuiBenchSelect < 0) ? (key - '0') : (gGuiBenchSelect * 10 + (key - '0'));
		}
		else if (!bKeyDown && key == kCtrl)
		{
			if (gGuiBenchSelect >= 0 && gGuiBenchSelect < kMaxEntries)
			{
				GuiShutdown();
				gGuiDemoIdx = gGuiBenchSelect;
				GuiStartup(true);
			}
			gGuiBenchSelect = -1;
			gGuiCtrlDown = false;
		}
		return;
	}

	if (key == kCtrl && bKeyDown)
	{
		gGuiBenchSelect = -1;
		gGuiCtrlDown = true;
		return;
	}

	if (!bKeyDown) return;

	if ((key >= '1' && key <= '9') || key == '0')
	{
		int req = (key == '0') ? 16 : (key - '0');
		if (req <= gGuiMaxThreads)
		{
			GuiShutdown();
			gGuiThreads = req;
			GuiStartup(false);
		}
		return;
	}
	if (key == '[' || key == ']' || key == 0xDB || key == 0xDD)
	{
		static const int kPresets[][3] = {
			{2, 1, 1}, {4, 1, 2}, {6, 1, 3}, {8, 2, 4},
			{10, 2, 4}, {12, 3, 6}, {16, 4, 8}, {20, 4, 12}
		};
		static constexpr int kNumPresets = static_cast<int>(sizeof(kPresets) / sizeof(kPresets[0]));
		int curIdx = 4;
		for (int pi = 0; pi < kNumPresets; ++pi)
		{
			if (kPresets[pi][0] == gJoltVelSteps && kPresets[pi][1] == gJoltPosSteps && kPresets[pi][2] == gHavokSolverIters)
			{
				curIdx = pi;
				break;
			}
		}
		const bool dec = (key == '[' || key == 0xDB);
		const int nextIdx = (curIdx + (dec ? (kNumPresets - 1) : 1)) % kNumPresets;
		gJoltVelSteps = kPresets[nextIdx][0];
		gJoltPosSteps = kPresets[nextIdx][1];
		gHavokSolverIters = kPresets[nextIdx][2];
		GuiShutdown();
		GuiStartup(false);
		return;
	}
	if (key == kF1) { GuiToggleEngine(PB_ENGINE_HAVOK2025); return; }
	if (key == kF2) { GuiToggleEngine(PB_ENGINE_JOLT_FORGE); return; }
	if (key == kF3) { GuiToggleEngine(PB_ENGINE_JOLT_STOCK); return; }
	if (key == kF4) { GuiToggleEngine(PB_ENGINE_BULLET276); return; }
	if (key == 'L') { GuiShutdown(); gAllowSleep = gAllowSleep ? 0 : 1; GuiStartup(false); return; }
	if (key == 'G') { gGuiShowGraph = !gGuiShowGraph; return; }
	if (key == 0x7B) { gGuiCapturePending = true; return; } // VK_F12 screenshot
	if (key == kDown) { GuiShutdown(); gGuiDemoIdx = (gGuiDemoIdx + 1) % kMaxEntries; GuiStartup(true); return; }
	if (key == kUp) { GuiShutdown(); gGuiDemoIdx = (gGuiDemoIdx - 1 + kMaxEntries) % kMaxEntries; GuiStartup(true); return; }
	if (key == kRight) { GuiShutdown(); gGuiDemoIdx = (gGuiDemoIdx + 10) % kMaxEntries; GuiStartup(true); return; }
	if (key == kLeft) { GuiShutdown(); gGuiDemoIdx = (gGuiDemoIdx - 10 + kMaxEntries) % kMaxEntries; GuiStartup(true); return; }
	if (key == 'R') { GuiShutdown(); GuiStartup(false); return; }
	if (key == 'P' || key == kPause)
	{
		if (fwIsTimerStopped()) fwStartTimer(); else fwStopTimer();
		return;
	}
	if (key == kSpace && fwIsTimerStopped())
	{
		fwStepTimer(WORLD_TIMESTEP);
	}
}

static void GuiOnMouse(bool, bool, bool bRButtonDown, int, int xPos, int yPos)
{
	const bool altDown = (GetKeyState(VK_MENU) & 0x8000) != 0;
	if (!gGuiRmbDown && bRButtonDown)
	{
		if (!altDown)
		{
			gGuiCharging = true;
			gGuiChargeStartTicks = pbSystemClock::getTicks();
			gGuiChargeX = xPos;
			gGuiChargeY = yPos;
		}
	}
	else if (bRButtonDown && gGuiCharging)
	{
		if (altDown)
		{
			gGuiCharging = false;
		}
		else
		{
			gGuiChargeX = xPos;
			gGuiChargeY = yPos;
		}
	}
	else if (gGuiRmbDown && !bRButtonDown)
	{
		if (gGuiCharging && !altDown)
		{
			const double holdMs = pbSystemClock::ticksToMilliSeconds(pbSystemClock::getTicks() - gGuiChargeStartTicks);
			const double charge = GuiComputeChargeRatio(holdMs);
			GuiTriggerExplosionAtScreen(xPos, yPos, charge);
		}
		gGuiCharging = false;
	}
	gGuiRmbDown = bRButtonDown;
}

int main(int argc, char* argv[])
{
	bool headless = false;
	bool listOnly = false;
	bool verifyContracts = false;
	bool clearCache = false;
	bool appendCsv = false;
	bool useMedianRepeats = false;
	int threads = 1;
	int repeats = 1;
	int maxFrames = 0;
	DWORD_PTR affinityMask = 0;
	std::string prioritySpec;
	std::string engineSpec = "all";
	std::string demoSpec = "all";
	std::string csvPath;

	SYSTEM_INFO sysInfo{};
	GetSystemInfo(&sysInfo);
	gGuiMaxThreads = std::max(1, std::min(static_cast<int>(sysInfo.dwNumberOfProcessors), 32));

	for (int i = 1; i < argc; ++i)
	{
		std::string arg = argv[i];
		if (arg == "--help" || arg == "-h")
		{
			std::printf(
				"PhysicsBench_x64 usage:\n"
				"  --headless [--demos all|0-85|0,1,...] [--engines jolt-forge,havok2025] [--threads N]\n"
				"  [--fps F] [--frames N] [--max-frames N] [--repeats N] [--allow-sleep 0|1 | --sleep 0|1]\n"
				"  [--vel-steps N] [--pos-steps N] [--havok-iters N]\n"
				"  [--priority above-normal|high] [--affinity HEX] [--verify] [--csv PATH] [--append-csv]\n");
			return 0;
		}
		else if (arg == "--headless") headless = true;
		else if (arg == "--list") listOnly = true;
		else if (arg == "--verify") gVerifyPhysics = true;
		else if (arg == "--verify-contracts") verifyContracts = true;
		else if (arg == "--clear-cache") clearCache = true;
		else if (arg == "--append-csv") appendCsv = true;
		else if (arg == "--median-repeats") useMedianRepeats = true;
		else if (arg == "--priority" && i + 1 < argc) prioritySpec = argv[++i];
		else if ((arg == "--engine" || arg == "--engines") && i + 1 < argc) engineSpec = argv[++i];
		else if (arg == "--threads" && i + 1 < argc) threads = std::max(1, std::min(32, std::atoi(argv[++i])));
		else if (arg == "--repeats" && i + 1 < argc) repeats = std::max(1, std::atoi(argv[++i]));
		else if (arg == "--max-frames" && i + 1 < argc) maxFrames = std::max(0, std::atoi(argv[++i]));
		else if (arg == "--frames" && i + 1 < argc) gExactFrames = std::max(0, std::atoi(argv[++i]));
		else if (arg == "--fps" && i + 1 < argc) gSimFps = std::max(1.0f, static_cast<float>(std::atof(argv[++i])));
		else if (arg == "--demos" && i + 1 < argc) demoSpec = argv[++i];
		else if (arg == "--csv" && i + 1 < argc) csvPath = argv[++i];
		else if ((arg == "--allow-sleep" || arg == "--sleep") && i + 1 < argc) gAllowSleep = std::atoi(argv[++i]);
		else if (arg == "--vel-steps" && i + 1 < argc) gJoltVelSteps = std::max(1, std::min(32, std::atoi(argv[++i])));
		else if (arg == "--pos-steps" && i + 1 < argc) gJoltPosSteps = std::max(1, std::min(16, std::atoi(argv[++i])));
		else if (arg == "--havok-iters" && i + 1 < argc) gHavokSolverIters = std::max(1, std::min(16, std::atoi(argv[++i])));
		else if (arg == "--stage4" && i + 1 < argc) gStage4Flags = std::atoi(argv[++i]);
		else if (arg == "--affinity" && i + 1 < argc)
		{
			affinityMask = static_cast<DWORD_PTR>(std::strtoull(argv[++i], nullptr, 0));
		}
		else if (arg == "-demo" && i + 1 < argc)
		{
			gGuiDemoIdx = std::max(0, std::min(std::atoi(argv[++i]), kMaxEntries - 1));
		}
		else if (arg == "-mt" && i + 1 < argc)
		{
			threads = std::max(1, std::min(32, std::atoi(argv[++i])));
		}
		else if (arg == "--screenshot-dir" && i + 1 < argc)
		{
			gGuiScreenshotDir = argv[++i];
		}
		else
		{
			std::fprintf(stderr, "ERROR: Unknown or incomplete CLI argument '%s'. Use --help for valid options (did you mean --headless?).\n", arg.c_str());
			return 2;
		}
	}

	if (prioritySpec == "above-normal")
	{
		SetPriorityClass(GetCurrentProcess(), ABOVE_NORMAL_PRIORITY_CLASS);
	}
	else if (prioritySpec == "high")
	{
		SetPriorityClass(GetCurrentProcess(), HIGH_PRIORITY_CLASS);
	}

	if (affinityMask != 0)
	{
		if (!SetProcessAffinityMask(GetCurrentProcess(), affinityMask))
		{
			std::fprintf(stderr, "WARN: SetProcessAffinityMask(0x%llx) failed (err=%lu)\n",
				static_cast<unsigned long long>(affinityMask), GetLastError());
		}
	}

	if (listOnly)
	{
		// Instantiate lightweight Bullet world briefly to read exact getName()/getFrameCount()
		for (int i = 0; i < kMaxEntries; ++i)
		{
			srand(0);
			pbWorld* w = createEngineWorld(PB_ENGINE_JOLT_FORGE, 1);
			pbBenchmark* b = gBenchmarkEntries[i].mCreateFn(w, false);
			std::printf("%2d | %-20s | %4d frames | %s\n", i, gBenchmarkEntries[i].mCategory, b->getFrameCount(), b->getName());
			delete b;
			destroyEngineWorld(PB_ENGINE_JOLT_FORGE, w);
		}
		return 0;
	}

	if (verifyContracts)
	{
		std::vector<PbBenchEngine> engs;
		if (engineSpec == "all")
		{
			engs.push_back(PB_ENGINE_JOLT_FORGE);
			engs.push_back(PB_ENGINE_HAVOK2025);
		}
		else
		{
			size_t pos = 0;
			while (pos < engineSpec.size())
			{
				size_t comma = engineSpec.find(',', pos);
				std::string tok = (comma == std::string::npos) ? engineSpec.substr(pos) : engineSpec.substr(pos, comma - pos);
				PbBenchEngine parsed;
				if (parseEngineId(tok, parsed))
					engs.push_back(parsed);
				if (comma == std::string::npos) break;
				pos = comma + 1;
			}
		}
		if (engs.empty()) engs.push_back(PB_ENGINE_JOLT_FORGE);
		int rc = 0;
		for (PbBenchEngine e : engs)
		{
			rc |= runPhysicsContractSuite(
				engineIdStr(e),
				[e](int t) { return createEngineWorld(e, t); },
				[e](pbWorld* w) { destroyEngineWorld(e, w); },
				threads);
		}
		return rc;
	}

	if (!headless)
	{
		gGuiThreads = std::max(1, std::min(gGuiMaxThreads, threads));
		for (int i = 0; i < PB_ENGINE_COUNT; ++i)
			gGuiSlots[i].enabled = false;
		if (engineSpec == "all")
		{
			for (int i = 0; i < PB_ENGINE_COUNT; ++i)
				gGuiSlots[i].enabled = true;
		}
		else
		{
			size_t pos = 0;
			while (pos < engineSpec.size())
			{
				size_t comma = engineSpec.find(',', pos);
				std::string tok = (comma == std::string::npos) ? engineSpec.substr(pos) : engineSpec.substr(pos, comma - pos);
				PbBenchEngine parsed;
				if (parseEngineId(tok, parsed))
					gGuiSlots[static_cast<int>(parsed)].enabled = true;
				if (comma == std::string::npos) break;
				pos = comma + 1;
			}
		}
		if (GuiCountEnabled() == 0)
			gGuiSlots[PB_ENGINE_JOLT_FORGE].enabled = true;

		fwInit();
		fwEnableGrid(true);
		fwSetViewSpeed(VIEW_SPEED);
		fwSetViewLocation(VIEW_ZOOM, VIEW_AZIMUTH, VIEW_ELEVATION);
		fwUpdateFunc(GuiOnUpdate);
		fwRenderFunc(GuiOnRender);
		fwKeyboardFunc(GuiOnKeyboard);
		fwMouseFunc(GuiOnMouse);
		GuiStartup(true);
		fwSimulationLoop();
		GuiShutdown();
		if (gHavok2025Dll.shutdownFn) gHavok2025Dll.shutdownFn();
		return 0;
	}

	// Parse engine list
	std::vector<PbBenchEngine> engines;
	if (engineSpec == "all")
	{
		engines = { PB_ENGINE_HAVOK2025, PB_ENGINE_JOLT_FORGE, PB_ENGINE_JOLT_STOCK, PB_ENGINE_BULLET276 };
	}
	else
	{
		size_t pos = 0;
		while (pos < engineSpec.size())
		{
			size_t comma = engineSpec.find(',', pos);
			std::string tok = (comma == std::string::npos) ? engineSpec.substr(pos) : engineSpec.substr(pos, comma - pos);
			PbBenchEngine e;
			if (parseEngineId(tok, e)) engines.push_back(e);
			if (comma == std::string::npos) break;
			pos = comma + 1;
		}
	}

	std::vector<int> demos = parseDemoList(demoSpec);

	// Optional cache flush buffer (32 MB)
	const int cacheBufInts = clearCache ? (32 * 1024 * 1024 / static_cast<int>(sizeof(int))) : 0;
	std::vector<int> cacheBuf;
	if (clearCache) cacheBuf.resize(cacheBufInts, 1);

	FILE* csvFile = nullptr;
	if (!csvPath.empty())
	{
		bool writeHeader = true;
		if (appendCsv)
		{
			FILE* probe = std::fopen(csvPath.c_str(), "r");
			if (probe)
			{
				writeHeader = false;
				std::fclose(probe);
			}
		}
		csvFile = std::fopen(csvPath.c_str(), appendCsv ? "a" : "w");
		if (csvFile && writeHeader)
		{
			std::fprintf(csvFile, "demo_idx,category,demo_name,engine,threads,affinity,allow_sleep,repeats,frames,status,startup_ms,mean_ms,p50_ms,p95_ms,p99_ms,peak_ms,total_ms,private_mb,rep_min_mean_ms,rep_max_mean_ms\n");
			std::fflush(csvFile);
		}
	}

	std::printf("PhysicsTests x64 Headless Benchmark | demos=%zu engines=%zu threads=%d repeats=%d affinity=0x%llx allow_sleep=%d stage4=%d\n",
		demos.size(), engines.size(), threads, repeats,
		static_cast<unsigned long long>(affinityMask), gAllowSleep, gStage4Flags);
	std::fflush(stdout);

	int failures = 0;
	for (int demoIdx : demos)
	{
		for (PbBenchEngine eng : engines)
		{
			// Bullet 2.76 is ST-only in x64 harness; still record requested thread count column cleanly
			const int effThreads = (eng == PB_ENGINE_BULLET276) ? 1 : threads;

			std::vector<SingleRunResult> okResults;
			okResults.reserve(repeats);
			int frames = 0;
			DWORD lastCrash = 0;
			std::string demoName;

			for (int r = 0; r < repeats; ++r)
			{
				SingleRunResult res;
				bool ok = runOneBenchmarkSEH(
					demoIdx, eng, effThreads, maxFrames, clearCache,
					clearCache ? cacheBuf.data() : nullptr, cacheBufInts, &res);
				if (demoName.empty() && !res.demoName.empty()) demoName = res.demoName;
				if (ok)
				{
					frames = res.frames;
					okResults.push_back(res);
				}
				else
				{
					lastCrash = res.crashCode;
				}
			}

			if (demoName.empty()) demoName = "demo_" + std::to_string(demoIdx);

			if (static_cast<int>(okResults.size()) == repeats)
			{
				double repMinMean = okResults[0].meanMs;
				double repMaxMean = okResults[0].meanMs;
				for (const auto& rr : okResults)
				{
					if (rr.meanMs < repMinMean) repMinMean = rr.meanMs;
					if (rr.meanMs > repMaxMean) repMaxMean = rr.meanMs;
				}

				double startup = 0.0, mean = 0.0, p50 = 0.0, p95 = 0.0, p99 = 0.0, peak = 0.0, total = 0.0, mem = 0.0;
				if (useMedianRepeats && okResults.size() >= 3)
				{
					std::sort(okResults.begin(), okResults.end(), [](const SingleRunResult& a, const SingleRunResult& b) {
						return a.meanMs < b.meanMs;
					});
					const SingleRunResult& med = okResults[okResults.size() / 2];
					startup = med.startupMs;
					mean = med.meanMs;
					p50 = med.p50Ms;
					p95 = med.p95Ms;
					p99 = med.p99Ms;
					peak = med.peakMs;
					total = med.totalMs;
					mem = med.privateMb;
				}
				else
				{
					double inv = 1.0 / static_cast<double>(okResults.size());
					for (const auto& rr : okResults)
					{
						startup += rr.startupMs;
						mean += rr.meanMs;
						p50 += rr.p50Ms;
						p95 += rr.p95Ms;
						p99 += rr.p99Ms;
						peak += rr.peakMs;
						total += rr.totalMs;
						mem += rr.privateMb;
					}
					startup *= inv; mean *= inv; p50 *= inv; p95 *= inv;
					p99 *= inv; peak *= inv; total *= inv; mem *= inv;
				}

				std::printf("[%2d] %-11s %dT | mean=%7.4f p50=%7.4f p95=%7.4f peak=%7.4f ms | start=%6.2f ms | %s\n",
					demoIdx, engineIdStr(eng), effThreads, mean, p50, p95, peak, startup, demoName.c_str());
				std::fflush(stdout);

				if (csvFile)
				{
					std::fprintf(csvFile, "%d,%s,%s,%s,%d,0x%llx,%d,%d,%d,OK,%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.4f,%.2f,%.5f,%.5f\n",
						demoIdx,
						csvEscape(gBenchmarkEntries[demoIdx].mCategory).c_str(),
						csvEscape(demoName).c_str(),
						engineIdStr(eng),
						threads,
						static_cast<unsigned long long>(affinityMask),
						gAllowSleep,
						repeats,
						frames,
						startup, mean, p50, p95, p99, peak, total, mem, repMinMean, repMaxMean);
					std::fflush(csvFile);
				}
			}
			else
			{
				++failures;
				std::printf("[%2d] %-11s %dT | FAILED (crash=0x%08lx) | %s\n",
					demoIdx, engineIdStr(eng), effThreads, lastCrash, demoName.c_str());
				std::fflush(stdout);
				if (csvFile)
				{
					std::fprintf(csvFile, "%d,%s,%s,%s,%d,0x%llx,%d,%d,%d,CRASH_0x%08lx,0,0,0,0,0,0,0,0,0,0\n",
						demoIdx,
						csvEscape(gBenchmarkEntries[demoIdx].mCategory).c_str(),
						csvEscape(demoName).c_str(),
						engineIdStr(eng),
						threads,
						static_cast<unsigned long long>(affinityMask),
						gAllowSleep,
						repeats,
						frames,
						lastCrash);
					std::fflush(csvFile);
				}
			}
		}
	}

	if (csvFile) std::fclose(csvFile);
	if (gHavok2025Dll.shutdownFn) gHavok2025Dll.shutdownFn();
	return (failures == 0) ? 0 : 1;
}
