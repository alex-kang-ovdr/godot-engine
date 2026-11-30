// PlayForge PhysicsTests 4-Engine x64 Benchmark Harness
// Engines: Havok 2025.1.1 (hknp) | Jolt (Forge-Refactoring-Physics) | Jolt (Godot 4.7.2 Stock) | Bullet 2.76
// Supports both Headless CLI benchmarking (CSV/JSON) and Interactive OpenGL GUI (F1-F4).

#include <fw.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <Windows.h>
#include <psapi.h>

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
	PbShutdownHavokGlobalFn shutdownFn = nullptr;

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
		shutdownFn = reinterpret_cast<PbShutdownHavokGlobalFn>(GetProcAddress(hMod, "ShutdownPbHavokGlobal"));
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
		return gHavok2025Dll.createFn(threadCount);
	case PB_ENGINE_JOLT_FORGE:
		if (!gJoltForgeDll.load("pb_jolt_forge.dll")) return nullptr;
		if (gJoltForgeDll.configFn) gJoltForgeDll.configFn(gAllowSleep, gStage4Flags);
		return gJoltForgeDll.createFn(threadCount, (threadCount > 1) ? "Jolt-Forge MT" : "Jolt-Forge ST", kColorJoltForge);
	case PB_ENGINE_JOLT_STOCK:
		if (!gJoltStockDll.load("pb_jolt_stock.dll")) return nullptr;
		if (gJoltStockDll.configFn) gJoltStockDll.configFn(gAllowSleep, 0);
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

	int nFrames = pBench->getFrameCount();
	if (maxFrames > 0 && nFrames > maxFrames) nFrames = maxFrames;
	out->frames = nFrames;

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
		pBench->step(WORLD_TIMESTEP);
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
		double sumY0 = 0.0, sumY1 = 0.0;
		float minY = 1e30f, maxY = -1e30f;
		for (size_t i = 0; i < bodies.size(); ++i)
		{
			pbVector p1;
			bodies[i]->getPosition(p1);
			if (!std::isfinite(p1.x) || !std::isfinite(p1.y) || !std::isfinite(p1.z)) { ++nanCount; continue; }
			sumY0 += initPos[i].y;
			sumY1 += p1.y;
			if (p1.y < minY) minY = p1.y;
			if (p1.y > maxY) maxY = p1.y;
			if (p1.y < -10.0f) ++fellBelow;
			if (pbVecDistance(initPos[i], p1) > 0.01f) ++moved;
		}
		double invN = bodies.empty() ? 0.0 : (1.0 / static_cast<double>(bodies.size()));
		std::printf("   [VERIFY] demo=%2d %-10s n=%zu moved=%d nan=%d below-10=%d meanY=%.2f->%.2f minY=%.2f maxY=%.2f\n",
			demoIdx, engineIdStr(engine), bodies.size(), moved, nanCount, fellBelow,
			sumY0 * invN, sumY1 * invN, minY, maxY);
		std::fflush(stdout);
	}

	out->privateMb = getProcessPrivateMb();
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
// Interactive OpenGL GUI State
// ---------------------------------------------------------------------------
static int gGuiThreads = 1;
static int gGuiMaxThreads = 8;
static int gGuiDemoIdx = 0;
static int gGuiBenchSelect = -1;
static bool gGuiCtrlDown = false;
static PbBenchEngine gGuiEngine = PB_ENGINE_JOLT_FORGE;
static pbWorld* gpGuiWorld = nullptr;
static pbBenchmark* gpGuiBench = nullptr;
static double gGuiStepMs = 0.0;
static double gGuiStartupMs = 0.0;

static void GuiStartup(bool resetView = true)
{
	srand(0);
	pbTicks t0 = pbSystemClock::getTicks();
	gpGuiWorld = createEngineWorld(gGuiEngine, gGuiThreads);
	gpGuiBench = gBenchmarkEntries[gGuiDemoIdx].mCreateFn(gpGuiWorld, resetView);
	pbTicks t1 = pbSystemClock::getTicks();
	gGuiStartupMs = pbSystemClock::ticksToMilliSeconds(t1 - t0);
}

static void GuiShutdown()
{
	delete gpGuiBench;
	gpGuiBench = nullptr;
	destroyEngineWorld(gGuiEngine, gpGuiWorld);
	gpGuiWorld = nullptr;
}

static void GuiOnUpdate(float dt, float)
{
	if (dt > 0.0f && gpGuiBench)
	{
		pbTicks s0 = pbSystemClock::getTicks();
		gpGuiBench->step(WORLD_TIMESTEP);
		pbTicks s1 = pbSystemClock::getTicks();
		gGuiStepMs = pbSystemClock::ticksToMilliSeconds(s1 - s0);
	}
}

static void GuiOnRender(float, float)
{
	if (gpGuiBench && gpGuiWorld)
	{
		gpGuiBench->draw(WORLD_TIMESTEP);
		fwDrawText(5, 60, FW_COLOR_WHITE,
			"Demo %d/%d [%s] (%s): %s | step: %6.3f ms @ %dT | startup: %.1f ms",
			gGuiDemoIdx, kMaxEntries - 1,
			gBenchmarkEntries[gGuiDemoIdx].mCategory,
			gpGuiWorld->getName(),
			gpGuiBench->getName(),
			gGuiStepMs, gGuiThreads, gGuiStartupMs);
		fwDrawText(5, 76, FW_COLOR_CYAN,
			"F1: Havok 2025.1.1 | F2: Jolt Forge-Refactoring-Physics | F3: Jolt Stock 4.7.2 | F4: Bullet 2.76 | 1-8: Threads | Up/Down/Left/Right: Demo | R: Reset | P: Pause");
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

	if (key >= '1' && key <= '8')
	{
		int req = key - '0';
		if (req <= gGuiMaxThreads)
		{
			GuiShutdown();
			gGuiThreads = req;
			GuiStartup(false);
		}
		return;
	}
	if (key == kF1) { GuiShutdown(); gGuiEngine = PB_ENGINE_HAVOK2025; GuiStartup(false); return; }
	if (key == kF2) { GuiShutdown(); gGuiEngine = PB_ENGINE_JOLT_FORGE; GuiStartup(false); return; }
	if (key == kF3) { GuiShutdown(); gGuiEngine = PB_ENGINE_JOLT_STOCK; GuiStartup(false); return; }
	if (key == kF4) { GuiShutdown(); gGuiEngine = PB_ENGINE_BULLET276; GuiStartup(false); return; }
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

static void GuiOnMouse(bool, bool, bool, int, int, int) {}

int main(int argc, char* argv[])
{
	bool headless = false;
	bool listOnly = false;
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
	gGuiMaxThreads = std::max(1, std::min(static_cast<int>(sysInfo.dwNumberOfProcessors), 16));

	for (int i = 1; i < argc; ++i)
	{
		std::string arg = argv[i];
		if (arg == "--headless") headless = true;
		else if (arg == "--list") listOnly = true;
		else if (arg == "--verify") gVerifyPhysics = true;
		else if (arg == "--clear-cache") clearCache = true;
		else if (arg == "--append-csv") appendCsv = true;
		else if (arg == "--median-repeats") useMedianRepeats = true;
		else if (arg == "--priority" && i + 1 < argc) prioritySpec = argv[++i];
		else if ((arg == "--engine" || arg == "--engines") && i + 1 < argc) engineSpec = argv[++i];
		else if (arg == "--threads" && i + 1 < argc) threads = std::max(1, std::atoi(argv[++i]));
		else if (arg == "--repeats" && i + 1 < argc) repeats = std::max(1, std::atoi(argv[++i]));
		else if (arg == "--max-frames" && i + 1 < argc) maxFrames = std::max(0, std::atoi(argv[++i]));
		else if (arg == "--demos" && i + 1 < argc) demoSpec = argv[++i];
		else if (arg == "--csv" && i + 1 < argc) csvPath = argv[++i];
		else if (arg == "--allow-sleep" && i + 1 < argc) gAllowSleep = std::atoi(argv[++i]);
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
			threads = std::max(1, std::atoi(argv[++i]));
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

	if (!headless)
	{
		gGuiThreads = threads;
		if (engineSpec != "all")
		{
			PbBenchEngine parsed;
			if (parseEngineId(engineSpec, parsed)) gGuiEngine = parsed;
		}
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
