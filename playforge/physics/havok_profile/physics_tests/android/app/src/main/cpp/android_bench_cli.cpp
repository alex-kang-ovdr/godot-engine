// PlayForge PhysicsTests ARM64 Android Headless CLI Profiler
// Dynamically loads libpb_havok2025.so, libpb_jolt_forge.so, libpb_jolt_stock.so + Bullet 2.76
// Runs identical headless benchmark & --verify checks on physical Android devices via adb shell.

#include <fw.h>
#include <Physics/pbWorld.h>
#include <Benchmarks/pbClock.h>
#include "pbJoltBridge.h"
#include "pbHavokBridge.h"
#include "pbBullet276World.h"

#ifndef _MSC_VER
#include <cstdio>
#define sprintf_s sprintf
#endif
#include "pbBenchmarkRegistry.h"

#include <dlfcn.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <numeric>
#include <sstream>
#include <string>
#include <vector>

// Headless stubs for Lib_Framework symbols referenced by pbBenchmark.cpp
void fwSetViewLocation( float, float, float, float, float ) {}
void fwEnableGrid( bool ) {}
void fwSetViewSpeed( float ) {}
void fwDrawText( int, int, const float[4], const char*, ... ) {}
void fwDrawPoint( const float[4], const float* ) {}
void fwDrawLine( const float[4], const float*, const float* ) {}
void fwDrawPlane( const float[16], const float[4], float ) {}
void fwDrawBox( const float[16], const float[4], float, float, float ) {}
void fwDrawSphere( const float[16], const float[4], float ) {}
void fwDrawCapsule( const float[16], const float[4], float, float ) {}
void fwDrawCylinder( const float[16], const float[4], float, float ) {}
void fwDrawCone( const float[16], const float[4], float, float ) {}
void fwDrawMesh( const float[16], const float[4], int, const float*, const float*, int, const unsigned int* ) {}
void fwDrawCircle( const float[16], const float[4], float ) {}
void fwDrawWedge( const float[16], const float[4], float, float, float ) {}
void fwMatrixIdentity( float out[16] ) { std::memset( out, 0, sizeof(float) * 16 ); out[0] = out[5] = out[10] = out[15] = 1.0f; }
void fwMatrixMult( float out[16], const float*, const float* ) { fwMatrixIdentity( out ); }

namespace
{
static const float kColorJoltForge[4] = { 0.0f, 0.85f, 1.0f, 1.0f };
static const float kColorJoltStock[4] = { 0.2f, 0.45f, 1.0f, 1.0f };
static constexpr float kTimestep = 1.0f / 60.0f;

struct pbBenchmarkAccessor : public pbBenchmark
{
	const std::vector<pbBody*>& getBodies() const { return mBodies; }
};

struct JoltSo
{
	void* handle = nullptr;
	PbCreateJoltWorldFn createFn = nullptr;
	PbDestroyJoltWorldFn destroyFn = nullptr;
	PbSetJoltConfigFn configFn = nullptr;
	PbSetJoltStageFlagsFn stageFlagsFn = nullptr;
	PbSetJoltSolverIterationsFn solverIterFn = nullptr;

	bool load(const std::string& libDir, const char* soName)
	{
		if (handle) return true;
		std::string full = libDir + "/" + soName;
		handle = dlopen(full.c_str(), RTLD_NOW | RTLD_LOCAL);
		if (!handle) handle = dlopen(soName, RTLD_NOW | RTLD_LOCAL);
		if (!handle)
		{
			std::fprintf(stderr, "ERROR: dlopen(%s) failed: %s\n", full.c_str(), dlerror());
			return false;
		}
		createFn = reinterpret_cast<PbCreateJoltWorldFn>(dlsym(handle, "CreatePbJoltWorld"));
		destroyFn = reinterpret_cast<PbDestroyJoltWorldFn>(dlsym(handle, "DestroyPbJoltWorld"));
		configFn = reinterpret_cast<PbSetJoltConfigFn>(dlsym(handle, "SetPbJoltConfig"));
		stageFlagsFn = reinterpret_cast<PbSetJoltStageFlagsFn>(dlsym(handle, "SetPbJoltStageFlags"));
		solverIterFn = reinterpret_cast<PbSetJoltSolverIterationsFn>(dlsym(handle, "SetPbJoltSolverIterations"));
		return (createFn != nullptr && destroyFn != nullptr);
	}
};

struct HavokSo
{
	void* handle = nullptr;
	PbCreateHavokWorldFn createFn = nullptr;
	PbDestroyHavokWorldFn destroyFn = nullptr;
	PbSetHavokConfigFn configFn = nullptr;
	PbSetHavokSolverIterationsFn solverIterFn = nullptr;
	PbShutdownHavokGlobalFn shutdownFn = nullptr;

	bool load(const std::string& libDir, const char* soName = "libpb_havok2025.so")
	{
		if (handle) return true;
		std::string full = libDir + "/" + soName;
		handle = dlopen(full.c_str(), RTLD_NOW | RTLD_LOCAL);
		if (!handle) handle = dlopen(soName, RTLD_NOW | RTLD_LOCAL);
		if (!handle)
		{
			std::fprintf(stderr, "ERROR: dlopen(%s) failed: %s\n", full.c_str(), dlerror());
			return false;
		}
		createFn = reinterpret_cast<PbCreateHavokWorldFn>(dlsym(handle, "CreatePbHavokWorld"));
		destroyFn = reinterpret_cast<PbDestroyHavokWorldFn>(dlsym(handle, "DestroyPbHavokWorld"));
		configFn = reinterpret_cast<PbSetHavokConfigFn>(dlsym(handle, "SetPbHavokConfig"));
		solverIterFn = reinterpret_cast<PbSetHavokSolverIterationsFn>(dlsym(handle, "SetPbHavokSolverIterations"));
		shutdownFn = reinterpret_cast<PbShutdownHavokGlobalFn>(dlsym(handle, "ShutdownPbHavokGlobal"));
		return (createFn != nullptr && destroyFn != nullptr);
	}
};

static JoltSo gForgeSo;
static JoltSo gStockSo;
static HavokSo gHavokSo;
static std::string gLibDir = ".";
static int gAllowSleep = 0;
static int gJoltVelSteps = 10;
static int gJoltPosSteps = 2;
static int gHavokSolverIters = 4;

static const char* engineName(PbBenchEngine e)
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

static bool parseEngine(const std::string& s, PbBenchEngine& out)
{
	if (s == "havok" || s == "havok2025") { out = PB_ENGINE_HAVOK2025; return true; }
	if (s == "jolt-forge" || s == "forge") { out = PB_ENGINE_JOLT_FORGE; return true; }
	if (s == "jolt-stock" || s == "stock") { out = PB_ENGINE_JOLT_STOCK; return true; }
	if (s == "bullet" || s == "bullet276") { out = PB_ENGINE_BULLET276; return true; }
	return false;
}

static pbWorld* createWorld(PbBenchEngine e, int threads)
{
	switch (e)
	{
	case PB_ENGINE_HAVOK2025:
		if (!gHavokSo.load(gLibDir)) return nullptr;
		if (gHavokSo.configFn) gHavokSo.configFn(gAllowSleep);
		if (gHavokSo.solverIterFn) gHavokSo.solverIterFn(gHavokSolverIters);
		return gHavokSo.createFn(threads);
	case PB_ENGINE_JOLT_FORGE:
		if (!gForgeSo.load(gLibDir, "libpb_jolt_forge.so")) return nullptr;
		if (gForgeSo.configFn) gForgeSo.configFn(gAllowSleep, 31);
		if (gForgeSo.stageFlagsFn) gForgeSo.stageFlagsFn(31, 63, 63);
		if (gForgeSo.solverIterFn) gForgeSo.solverIterFn(gJoltVelSteps, gJoltPosSteps);
		return gForgeSo.createFn(threads, "Jolt (Forge)", kColorJoltForge);
	case PB_ENGINE_JOLT_STOCK:
		if (!gStockSo.load(gLibDir, "libpb_jolt_stock.so")) return nullptr;
		if (gStockSo.configFn) gStockSo.configFn(gAllowSleep, 0);
		if (gStockSo.stageFlagsFn) gStockSo.stageFlagsFn(0, 0, 0);
		if (gStockSo.solverIterFn) gStockSo.solverIterFn(gJoltVelSteps, gJoltPosSteps);
		return gStockSo.createFn(threads, "Jolt (Stock)", kColorJoltStock);
	case PB_ENGINE_BULLET276:
		return new pbBullet276World(1);
	default:
		return nullptr;
	}
}

static void destroyWorld(PbBenchEngine e, pbWorld* w)
{
	if (!w) return;
	switch (e)
	{
	case PB_ENGINE_HAVOK2025:
		if (gHavokSo.destroyFn) gHavokSo.destroyFn(w);
		break;
	case PB_ENGINE_JOLT_FORGE:
		if (gForgeSo.destroyFn) gForgeSo.destroyFn(w);
		break;
	case PB_ENGINE_JOLT_STOCK:
		if (gStockSo.destroyFn) gStockSo.destroyFn(w);
		break;
	case PB_ENGINE_BULLET276:
		delete w;
		break;
	default:
		break;
	}
}

static double percentile(std::vector<double> v, double p)
{
	if (v.empty()) return 0.0;
	std::sort(v.begin(), v.end());
	size_t idx = static_cast<size_t>(std::floor((p / 100.0) * static_cast<double>(v.size() - 1)));
	if (idx >= v.size()) idx = v.size() - 1;
	return v[idx];
}

} // namespace

int main(int argc, char** argv)
{
	std::vector<int> demos;
	std::vector<PbBenchEngine> engines = { PB_ENGINE_HAVOK2025, PB_ENGINE_JOLT_FORGE, PB_ENGINE_JOLT_STOCK };
	int threads = 4;
	int repeats = 1;
	int maxFrames = 0;
	int exactFrames = 0;
	float simFps = 60.0f;
	bool verify = false;

	for (int i = 1; i < argc; ++i)
	{
		std::string a = argv[i];
		if (a == "--help" || a == "-h")
		{
			std::printf(
				"physicstests_cli usage:\n"
				"  [--lib-dir DIR] [--demos all|0-91|0,1,...] [--engines havok2025,jolt-forge]\n"
				"  [--threads N] [--fps F] [--frames N] [--max-frames N] [--repeats N]\n"
				"  [--allow-sleep 0|1 | --sleep 0|1] [--verify]\n");
			return 0;
		}
		else if (a == "--lib-dir" && i + 1 < argc) { gLibDir = argv[++i]; }
		else if (a == "--threads" && i + 1 < argc) { threads = std::max(1, std::atoi(argv[++i])); }
		else if (a == "--repeats" && i + 1 < argc) { repeats = std::max(1, std::atoi(argv[++i])); }
		else if (a == "--max-frames" && i + 1 < argc) { maxFrames = std::max(0, std::atoi(argv[++i])); }
		else if (a == "--frames" && i + 1 < argc) { exactFrames = std::max(0, std::atoi(argv[++i])); }
		else if (a == "--fps" && i + 1 < argc) { simFps = std::max(1.0f, static_cast<float>(std::atof(argv[++i]))); }
		else if ((a == "--sleep" || a == "--allow-sleep") && i + 1 < argc) { gAllowSleep = std::atoi(argv[++i]) != 0 ? 1 : 0; }
		else if (a == "--vel-steps" && i + 1 < argc) { gJoltVelSteps = std::max(1, std::min(32, std::atoi(argv[++i]))); }
		else if (a == "--pos-steps" && i + 1 < argc) { gJoltPosSteps = std::max(1, std::min(16, std::atoi(argv[++i]))); }
		else if (a == "--havok-iters" && i + 1 < argc) { gHavokSolverIters = std::max(1, std::min(16, std::atoi(argv[++i]))); }
		else if (a == "--verify") { verify = true; }
		else if (a == "--demos" && i + 1 < argc)
		{
			demos.clear();
			std::string spec = argv[++i];
			if (spec == "all")
			{
				for (int id = 0; id < kMaxEntries; ++id) demos.push_back(id);
			}
			else
			{
				std::stringstream ss(spec);
				std::string tok;
				while (std::getline(ss, tok, ','))
				{
					size_t dash = tok.find('-');
					if (dash != std::string::npos)
					{
						int lo = std::atoi(tok.substr(0, dash).c_str());
						int hi = std::atoi(tok.substr(dash + 1).c_str());
						if (lo < 0 || hi >= kMaxEntries || lo > hi)
						{
							std::fprintf(stderr, "ERROR: Invalid --demos range '%s' (valid 0-%d)\n", tok.c_str(), kMaxEntries - 1);
							return 2;
						}
						for (int id = lo; id <= hi; ++id) demos.push_back(id);
					}
					else if (!tok.empty())
					{
						int id = std::atoi(tok.c_str());
						if (id < 0 || id >= kMaxEntries)
						{
							std::fprintf(stderr, "ERROR: Invalid demo id '%s' (valid 0-%d)\n", tok.c_str(), kMaxEntries - 1);
							return 2;
						}
						demos.push_back(id);
					}
				}
			}
			if (demos.empty())
			{
				std::fprintf(stderr, "ERROR: --demos '%s' resolved to 0 demos.\n", spec.c_str());
				return 2;
			}
		}
		else if ((a == "--engines" || a == "--engine") && i + 1 < argc)
		{
			engines.clear();
			std::string spec = argv[++i];
			std::stringstream ss(spec);
			std::string tok;
			while (std::getline(ss, tok, ','))
			{
				PbBenchEngine e;
				if (!parseEngine(tok, e))
				{
					std::fprintf(stderr, "ERROR: Unknown engine '%s'\n", tok.c_str());
					return 2;
				}
				engines.push_back(e);
			}
		}
		else
		{
			std::fprintf(stderr, "ERROR: Unknown or incomplete CLI argument '%s'. Use --help for valid options.\n", a.c_str());
			return 2;
		}
	}

	if (demos.empty())
	{
		demos = { 34, 41, 42, 44, 77, 78, 79, 80, 81, 82, 83, 84, 85 };
	}

	const float stepDt = 1.0f / simFps;
	std::printf("PhysicsTests Android ARM64 CLI | demos=%zu engines=%zu threads=%d repeats=%d sleep=%d fps=%.1f frames=%d max_frames=%d\n",
		demos.size(), engines.size(), threads, repeats, gAllowSleep, simFps, exactFrames, maxFrames);
	std::fflush(stdout);

	for (int demoIdx : demos)
	{
		for (PbBenchEngine eng : engines)
		{
			const int runThreads = (eng == PB_ENGINE_BULLET276) ? 1 : threads;
			std::vector<double> allFrames;
			double totalStartMs = 0.0;
			std::string dName;

			for (int rep = 0; rep < repeats; ++rep)
			{
				pbWorld* pWorld = createWorld(eng, runThreads);
				if (!pWorld)
				{
					std::fprintf(stderr, "SKIP demo=%d engine=%s (failed to create world)\n", demoIdx, engineName(eng));
					break;
				}

				const pbTicks t0 = pbSystemClock::getTicks();
				pbBenchmark* pBench = gBenchmarkEntries[demoIdx].mCreateFn(pWorld, false);
				const pbTicks t1 = pbSystemClock::getTicks();
				totalStartMs += pbSystemClock::ticksToMilliSeconds(t1 - t0);
				dName = pBench->getName();
				int frames = (exactFrames > 0) ? exactFrames : pBench->getFrameCount();
				if (exactFrames == 0 && maxFrames > 0 && frames > maxFrames) frames = maxFrames;

				std::vector<pbVector> initPos;
				if (verify)
				{
					const auto& bodies = static_cast<pbBenchmarkAccessor*>(pBench)->getBodies();
					initPos.resize(bodies.size());
					for (size_t b = 0; b < bodies.size(); ++b)
						bodies[b]->getPosition(initPos[b]);
				}

				for (int f = 0; f < frames; ++f)
				{
					const pbTicks s0 = pbSystemClock::getTicks();
					pBench->step(stepDt);
					const pbTicks s1 = pbSystemClock::getTicks();
					allFrames.push_back(pbSystemClock::ticksToMilliSeconds(s1 - s0));
				}

				if (verify)
				{
					const auto& bodies = static_cast<pbBenchmarkAccessor*>(pBench)->getBodies();
					int moved = 0, nanCnt = 0, below10 = 0;
					double meanY0 = 0.0, meanY1 = 0.0;
					float minY = 1e9f, maxY = -1e9f;
					for (size_t b = 0; b < initPos.size(); ++b)
					{
						if (std::isfinite(initPos[b].y)) meanY0 += initPos[b].y;
					}
					for (size_t b = 0; b < bodies.size(); ++b)
					{
						pbVector p;
						bodies[b]->getPosition(p);
						if (!std::isfinite(p.x) || !std::isfinite(p.y) || !std::isfinite(p.z))
						{
							++nanCnt;
							continue;
						}
						meanY1 += p.y;
						if (p.y < minY) minY = p.y;
						if (p.y > maxY) maxY = p.y;
						if (p.y < -10.0f) ++below10;
						if (b >= initPos.size() || pbVecDistance(p, initPos[b]) > 0.01f) ++moved;
					}
					const double invN0 = initPos.empty() ? 0.0 : (1.0 / static_cast<double>(initPos.size()));
					const double invN1 = bodies.empty() ? 0.0 : (1.0 / static_cast<double>(bodies.size()));
					std::printf("   [VERIFY] demo=%d %-10s n=%zu moved=%d nan=%d below-10=%d meanY=%.2f->%.2f minY=%.2f maxY=%.2f\n",
						demoIdx, engineName(eng), bodies.size(), moved, nanCnt, below10,
						meanY0 * invN0, meanY1 * invN1, minY, maxY);
				}

				delete pBench;
				destroyWorld(eng, pWorld);
			}

			if (!allFrames.empty())
			{
				const double mean = std::accumulate(allFrames.begin(), allFrames.end(), 0.0) / static_cast<double>(allFrames.size());
				const double p50 = percentile(allFrames, 50.0);
				const double p95 = percentile(allFrames, 95.0);
				const double peak = *std::max_element(allFrames.begin(), allFrames.end());
				std::printf("[%2d] %-10s %2dT | mean=%7.4f p50=%7.4f p95=%7.4f peak=%7.4f ms | start=%6.2f ms | %s\n",
					demoIdx, engineName(eng), runThreads, mean, p50, p95, peak,
					totalStartMs / static_cast<double>(repeats), dName.c_str());
				std::fflush(stdout);
			}
		}
	}

	if (gHavokSo.shutdownFn) gHavokSo.shutdownFn();
	return 0;
}
