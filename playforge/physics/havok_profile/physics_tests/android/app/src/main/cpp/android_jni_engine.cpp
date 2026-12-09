#include "android_gles_renderer.h"

#include <jni.h>
#include <android/log.h>
#include <climits>
#include <dlfcn.h>
#include <sched.h>
#include <unistd.h>
#include <sys/syscall.h>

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

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <sstream>
#include <string>
#include <vector>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "PT_JNI", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "PT_JNI", __VA_ARGS__)

namespace
{
static constexpr float kTimestep = 1.0f / 60.0f;
static constexpr size_t kHistoryMax = 240;

struct pbBenchmarkAccessor : public pbBenchmark
{
	const std::vector<pbBody*>& getBodies() const { return mBodies; }
};

static std::string gNativeLibDir;

struct JoltSoHandle
{
	void* handle = nullptr;
	bool tried = false;
	PbCreateJoltWorldFn createFn = nullptr;
	PbDestroyJoltWorldFn destroyFn = nullptr;
	PbSetJoltConfigFn configFn = nullptr;
	PbSetJoltStageFlagsFn stageFlagsFn = nullptr;
	PbSetJoltSolverIterationsFn solverIterFn = nullptr;
	PbGetJoltSleepingBodyCountFn sleepCountFn = nullptr;
	PbApplyJoltExplosionFn explodeFn = nullptr;
	PbGetJoltWorkerTidsFn workerTidsFn = nullptr;

	bool load(const char* soName)
	{
		if (handle) return true;
		if (tried) return false;
		tried = true;
		std::string full = gNativeLibDir.empty() ? std::string(soName) : (gNativeLibDir + "/" + soName);
		handle = dlopen(full.c_str(), RTLD_NOW | RTLD_LOCAL);
		if (!handle) handle = dlopen(soName, RTLD_NOW | RTLD_LOCAL);
		if (!handle)
		{
			LOGE("dlopen(%s) failed: %s", soName, dlerror());
			return false;
		}
		createFn     = reinterpret_cast<PbCreateJoltWorldFn>(dlsym(handle, "CreatePbJoltWorld"));
		destroyFn    = reinterpret_cast<PbDestroyJoltWorldFn>(dlsym(handle, "DestroyPbJoltWorld"));
		configFn     = reinterpret_cast<PbSetJoltConfigFn>(dlsym(handle, "SetPbJoltConfig"));
		stageFlagsFn = reinterpret_cast<PbSetJoltStageFlagsFn>(dlsym(handle, "SetPbJoltStageFlags"));
		solverIterFn = reinterpret_cast<PbSetJoltSolverIterationsFn>(dlsym(handle, "SetPbJoltSolverIterations"));
		sleepCountFn = reinterpret_cast<PbGetJoltSleepingBodyCountFn>(dlsym(handle, "GetPbJoltSleepingBodyCount"));
		explodeFn    = reinterpret_cast<PbApplyJoltExplosionFn>(dlsym(handle, "ApplyPbJoltExplosion"));
		workerTidsFn = reinterpret_cast<PbGetJoltWorkerTidsFn>(dlsym(handle, "GetPbJoltWorkerTids"));
		if (!createFn || !destroyFn)
		{
			LOGE("Missing Jolt C-ABI exports in %s", soName);
			dlclose(handle);
			handle = nullptr;
			return false;
		}
		LOGI("Loaded %s successfully", soName);
		return true;
	}
};

struct HavokSoHandle
{
	void* handle = nullptr;
	bool tried = false;
	PbCreateHavokWorldFn createFn = nullptr;
	PbDestroyHavokWorldFn destroyFn = nullptr;
	PbSetHavokConfigFn configFn = nullptr;
	PbSetHavokSolverIterationsFn solverIterFn = nullptr;
	PbShutdownHavokGlobalFn shutdownFn = nullptr;
	PbGetHavokSleepingBodyCountFn sleepCountFn = nullptr;
	PbApplyHavokExplosionFn explodeFn = nullptr;
	PbGetHavokWorkerTidsFn workerTidsFn = nullptr;

	bool load(const char* soName = "libpb_havok2025.so")
	{
		if (handle) return true;
		if (tried) return false;
		tried = true;
		std::string full = gNativeLibDir.empty() ? std::string(soName) : (gNativeLibDir + "/" + soName);
		handle = dlopen(full.c_str(), RTLD_NOW | RTLD_LOCAL);
		if (!handle) handle = dlopen(soName, RTLD_NOW | RTLD_LOCAL);
		if (!handle)
		{
			LOGI("Havok2025 optional SO not available on this ABI (%s): %s", soName, dlerror());
			return false;
		}
		createFn     = reinterpret_cast<PbCreateHavokWorldFn>(dlsym(handle, "CreatePbHavokWorld"));
		destroyFn    = reinterpret_cast<PbDestroyHavokWorldFn>(dlsym(handle, "DestroyPbHavokWorld"));
		configFn     = reinterpret_cast<PbSetHavokConfigFn>(dlsym(handle, "SetPbHavokConfig"));
		solverIterFn = reinterpret_cast<PbSetHavokSolverIterationsFn>(dlsym(handle, "SetPbHavokSolverIterations"));
		shutdownFn   = reinterpret_cast<PbShutdownHavokGlobalFn>(dlsym(handle, "ShutdownPbHavokGlobal"));
		sleepCountFn = reinterpret_cast<PbGetHavokSleepingBodyCountFn>(dlsym(handle, "GetPbHavokSleepingBodyCount"));
		explodeFn    = reinterpret_cast<PbApplyHavokExplosionFn>(dlsym(handle, "ApplyPbHavokExplosion"));
		workerTidsFn = reinterpret_cast<PbGetHavokWorkerTidsFn>(dlsym(handle, "GetPbHavokWorkerTids"));
		if (!createFn || !destroyFn)
		{
			LOGE("Missing Havok C-ABI exports in %s", soName);
			dlclose(handle);
			handle = nullptr;
			return false;
		}
		LOGI("Loaded %s successfully", soName);
		return true;
	}
};

static JoltSoHandle gJoltForgeSo;
static JoltSoHandle gJoltStockSo;
static HavokSoHandle gHavokSo;

static const float kColorJoltForge[4] = { 0.04f, 0.85f, 0.98f, 1.0f };
static const float kColorJoltStock[4] = { 0.24f, 0.50f, 1.00f, 1.0f };

struct EngineSlot
{
	bool available = false;
	bool enabled = false;
	pbWorld* world = nullptr;
	pbBenchmark* bench = nullptr;
	double stepMs = 0.0;
	double stepSumMs = 0.0;
	uint64_t stepCount = 0;
	double startupMs = 0.0;
	uint32_t bodyCount = 0;
	uint32_t sleepCount = 0;
	std::vector<float> history;
	std::vector<double> samples;
};

static std::mutex gSimMutex;
static std::mutex gHudMutex;
static std::string gCachedHudJson = "{\"demoIdx\":34,\"frame\":0,\"maxFrames\":600,\"threads\":4,\"sleep\":false,\"playing\":true,\"blastRecent\":false,\"blastPct\":0,\"blastAffected\":0,\"engines\":[]}";
static double gLastHudSnapSec = -10.0;
static EngineSlot gSlots[PB_ENGINE_COUNT];
static int gDemoIdx = 34; // Default: #34 10 pyramids of height 30
static int gThreads = 4;
static int gAllowSleep = 0;
static int gJoltVelSteps = 10;
static int gJoltPosSteps = 2;
static int gHavokSolverIters = 4;
static uint64_t gFrame = 0;
static int gMaxFrames = 600;
static bool gPlaying = true;
static bool gNeedRebuild = true;
static bool gResetViewOnRebuild = true;
static std::vector<AndroidBlastFx> gBlasts;
static float gLastBlastPct = 0.0f;
static int gLastBlastAffected = 0;
static double gLastBlastSec = -100.0;

static void pinCurrentThreadBigPrime()
{
	static bool sInited = false;
	static cpu_set_t sMask;
	if (!sInited)
	{
		CPU_ZERO(&sMask);
		int ncpu = static_cast<int>(sysconf(_SC_NPROCESSORS_CONF));
		if (ncpu < 1) ncpu = 1;
		if (ncpu > CPU_SETSIZE) ncpu = CPU_SETSIZE;
		std::vector<long> freqs(ncpu, 0);
		long minF = LONG_MAX, maxF = 0;
		for (int i = 0; i < ncpu; ++i)
		{
			char path[128];
			std::snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/cpufreq/cpuinfo_max_freq", i);
			long f = 0;
			if (FILE* fp = std::fopen(path, "r"))
			{
				if (std::fscanf(fp, "%ld", &f) == 1 && f > 0)
				{
					freqs[i] = f;
					if (f < minF) minF = f;
					if (f > maxF) maxF = f;
				}
				std::fclose(fp);
			}
		}
		int bigCnt = 0;
		if (maxF > minF && minF > 0)
		{
			for (int i = 0; i < ncpu; ++i)
			{
				if (freqs[i] > minF) { CPU_SET(i, &sMask); ++bigCnt; }
			}
		}
		if (bigCnt == 0)
		{
			for (int i = 0; i < ncpu; ++i) CPU_SET(i, &sMask);
		}
		sInited = true;
	}
	sched_setaffinity(0, sizeof(cpu_set_t), &sMask);
}

// ---------------------------------------------------------------------------
// Android ADPF (APerformanceHintManager, API 31+ runtime dynamic loading)
// ---------------------------------------------------------------------------
struct AdpfController
{
	using GetManagerFn = void* (*)();
	using CreateSessionFn = void* (*)(void*, const int32_t*, size_t, int64_t);
	using ReportDurationFn = int (*)(void*, int64_t);
	using CloseSessionFn = void (*)(void*);

	bool probed = false;
	bool available = false;
	void* manager = nullptr;
	void* session = nullptr;
	size_t registeredThreads = 0;
	bool needsRetryWorkers = false;
	int64_t lastReportNs = 0;
	int64_t windowMaxNs = 0;

	GetManagerFn getManager = nullptr;
	CreateSessionFn createSession = nullptr;
	ReportDurationFn reportDuration = nullptr;
	CloseSessionFn closeSession = nullptr;

	void init()
	{
		if (probed) return;
		probed = true;
		void* lib = dlopen("libandroid.so", RTLD_NOW | RTLD_LOCAL);
		if (!lib) return;
		getManager     = reinterpret_cast<GetManagerFn>(dlsym(lib, "APerformanceHint_getManager"));
		createSession  = reinterpret_cast<CreateSessionFn>(dlsym(lib, "APerformanceHint_createSession"));
		reportDuration = reinterpret_cast<ReportDurationFn>(dlsym(lib, "APerformanceHint_reportActualWorkDuration"));
		closeSession   = reinterpret_cast<CloseSessionFn>(dlsym(lib, "APerformanceHint_closeSession"));
		if (getManager && createSession && reportDuration && closeSession)
		{
			manager = getManager();
			available = (manager != nullptr);
			LOGI("ADPF APerformanceHintManager %s", available ? "AVAILABLE (API 31+)" : "unavailable");
		}
	}

	void close()
	{
		if (session && closeSession)
		{
			closeSession(session);
		}
		session = nullptr;
		registeredThreads = 0;
		needsRetryWorkers = false;
		lastReportNs = 0;
		windowMaxNs = 0;
	}

	// Symmetric ADPF registration: registers GL thread + worker TIDs of ALL active engines (Havok + Jolt-Forge + Jolt-Stock) equally.
	void refreshSessionAll(int expectedPerEngine)
	{
		init();
		if (!available) return;

		std::vector<int32_t> tids;
		int32_t selfTid = static_cast<int32_t>(syscall(SYS_gettid));
		if (selfTid > 0) tids.push_back(selfTid);

		auto addTids = [&](const int32_t* arr, uint32_t n) {
			for (uint32_t i = 0; i < n; ++i)
			{
				if (arr[i] > 0 && std::find(tids.begin(), tids.end(), arr[i]) == tids.end())
					tids.push_back(arr[i]);
			}
		};

		bool missingWorkers = false;
		int32_t wtids[16] = {};
		if (gSlots[PB_ENGINE_HAVOK2025].enabled && gSlots[PB_ENGINE_HAVOK2025].world && gHavokSo.workerTidsFn)
		{
			uint32_t nw = gHavokSo.workerTidsFn(gSlots[PB_ENGINE_HAVOK2025].world, wtids, 16);
			addTids(wtids, nw);
			if (expectedPerEngine > 0 && static_cast<int>(nw) < expectedPerEngine) missingWorkers = true;
		}
		if (gSlots[PB_ENGINE_JOLT_FORGE].enabled && gSlots[PB_ENGINE_JOLT_FORGE].world && gJoltForgeSo.workerTidsFn)
		{
			uint32_t nw = gJoltForgeSo.workerTidsFn(gSlots[PB_ENGINE_JOLT_FORGE].world, wtids, 16);
			addTids(wtids, nw);
			if (expectedPerEngine > 0 && static_cast<int>(nw) < expectedPerEngine) missingWorkers = true;
		}
		if (gSlots[PB_ENGINE_JOLT_STOCK].enabled && gSlots[PB_ENGINE_JOLT_STOCK].world && gJoltStockSo.workerTidsFn)
		{
			uint32_t nw = gJoltStockSo.workerTidsFn(gSlots[PB_ENGINE_JOLT_STOCK].world, wtids, 16);
			addTids(wtids, nw);
			if (expectedPerEngine > 0 && static_cast<int>(nw) < expectedPerEngine) missingWorkers = true;
		}

		needsRetryWorkers = missingWorkers;

		if (session && tids.size() == registeredThreads)
			return;

		if (session && closeSession)
		{
			closeSession(session);
			session = nullptr;
		}
		if (!tids.empty())
		{
			constexpr int64_t kTargetNs = 1500000LL; // 1.5ms physics budget (never report actual < target -> prevents PowerHAL downclocking)
			session = createSession(manager, tids.data(), tids.size(), kTargetNs);
			registeredThreads = session ? tids.size() : 0;
			if (session)
			{
				reportDuration(session, kTargetNs);
				lastReportNs = std::chrono::duration_cast<std::chrono::nanoseconds>(
					std::chrono::steady_clock::now().time_since_epoch()).count();
				windowMaxNs = 0;
				LOGI("ADPF symmetric session active: %zu threads (GL=%d + all active engine workers, target=1.50ms)",
					registeredThreads, selfTid);
			}
		}
	}

	// Throttled ADPF reporting (<= 4 Hz / 250ms, only when actual >= target 1.5ms) — prevents Binder overhead & under-budget PowerHAL downclocking!
	void reportWorkNs(int64_t durationNs)
	{
		if (!session || !reportDuration || durationNs <= 0)
			return;
		if (durationNs > windowMaxNs)
			windowMaxNs = durationNs;
		const int64_t nowNs = std::chrono::duration_cast<std::chrono::nanoseconds>(
			std::chrono::steady_clock::now().time_since_epoch()).count();
		constexpr int64_t kReportIntervalNs = 250000000LL; // 250 ms
		constexpr int64_t kTargetNs         = 1500000LL;   // 1.5 ms
		if ((nowNs - lastReportNs) >= kReportIntervalNs)
		{
			lastReportNs = nowNs;
			const int64_t toReport = windowMaxNs;
			windowMaxNs = 0;
			if (toReport >= kTargetNs)
			{
				reportDuration(session, toReport);
			}
		}
	}
};

static AdpfController gAdpf;

static double nowSeconds()
{
	return pbSystemClock::ticksToSeconds(pbSystemClock::getTicks());
}

static double calcPercentile(std::vector<double> v, double p)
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

static pbWorld* createEngineWorld(PbBenchEngine eng, int threads)
{
	switch (eng)
	{
	case PB_ENGINE_HAVOK2025:
		if (!gHavokSo.load()) return nullptr;
		if (gHavokSo.configFn) gHavokSo.configFn(gAllowSleep);
		if (gHavokSo.solverIterFn) gHavokSo.solverIterFn(gHavokSolverIters);
		return gHavokSo.createFn(threads);
	case PB_ENGINE_JOLT_FORGE:
		if (!gJoltForgeSo.load("libpb_jolt_forge.so")) return nullptr;
		if (gJoltForgeSo.configFn) gJoltForgeSo.configFn(gAllowSleep, 31);
		if (gJoltForgeSo.stageFlagsFn) gJoltForgeSo.stageFlagsFn(31, 63, 63);
		if (gJoltForgeSo.solverIterFn) gJoltForgeSo.solverIterFn(gJoltVelSteps, gJoltPosSteps);
		return gJoltForgeSo.createFn(threads, (threads > 1) ? "Jolt-Forge MT" : "Jolt-Forge ST", kColorJoltForge);
	case PB_ENGINE_JOLT_STOCK:
		if (!gJoltStockSo.load("libpb_jolt_stock.so")) return nullptr;
		if (gJoltStockSo.configFn) gJoltStockSo.configFn(gAllowSleep, 0);
		if (gJoltStockSo.stageFlagsFn) gJoltStockSo.stageFlagsFn(0, 0, 0);
		if (gJoltStockSo.solverIterFn) gJoltStockSo.solverIterFn(gJoltVelSteps, gJoltPosSteps);
		return gJoltStockSo.createFn(threads, (threads > 1) ? "Jolt-Stock MT" : "Jolt-Stock ST", kColorJoltStock);
	case PB_ENGINE_BULLET276:
		pbBullet276SetAllowSleep(gAllowSleep);
		return new pbBullet276World(1);
	default:
		return nullptr;
	}
}

static void destroyEngineWorld(PbBenchEngine eng, pbWorld* w)
{
	if (!w) return;
	if (eng == PB_ENGINE_HAVOK2025 && gHavokSo.destroyFn) { gHavokSo.destroyFn(w); return; }
	if (eng == PB_ENGINE_JOLT_FORGE && gJoltForgeSo.destroyFn) { gJoltForgeSo.destroyFn(w); return; }
	if (eng == PB_ENGINE_JOLT_STOCK && gJoltStockSo.destroyFn) { gJoltStockSo.destroyFn(w); return; }
	delete w;
}

static uint32_t getSleepingCount(PbBenchEngine eng, pbWorld* w)
{
	if (!w) return 0u;
	if (eng == PB_ENGINE_HAVOK2025 && gHavokSo.sleepCountFn) return gHavokSo.sleepCountFn(w);
	if (eng == PB_ENGINE_JOLT_FORGE && gJoltForgeSo.sleepCountFn) return gJoltForgeSo.sleepCountFn(w);
	if (eng == PB_ENGINE_JOLT_STOCK && gJoltStockSo.sleepCountFn) return gJoltStockSo.sleepCountFn(w);
	if (eng == PB_ENGINE_BULLET276) return static_cast<pbBullet276World*>(w)->getSleepingBodyCount();
	return 0u;
}

static uint32_t applyExplosion(PbBenchEngine eng, pbWorld* w, float cx, float cy, float cz, float r, float s, float u)
{
	if (!w) return 0u;
	if (eng == PB_ENGINE_HAVOK2025 && gHavokSo.explodeFn) return gHavokSo.explodeFn(w, cx, cy, cz, r, s, u);
	if (eng == PB_ENGINE_JOLT_FORGE && gJoltForgeSo.explodeFn) return gJoltForgeSo.explodeFn(w, cx, cy, cz, r, s, u);
	if (eng == PB_ENGINE_JOLT_STOCK && gJoltStockSo.explodeFn) return gJoltStockSo.explodeFn(w, cx, cy, cz, r, s, u);
	if (eng == PB_ENGINE_BULLET276) return static_cast<pbBullet276World*>(w)->applyExplosion(cx, cy, cz, r, s, u);
	return 0u;
}

static int countEnabledLocked()
{
	int c = 0;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
		if (gSlots[i].enabled && gSlots[i].available) ++c;
	return c;
}

static void shutdownWorldsLocked()
{
	gAdpf.close();
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		EngineSlot& s = gSlots[i];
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
		s.bodyCount = 0;
		s.sleepCount = 0;
		s.history.clear();
		s.samples.clear();
	}
	gFrame = 0;
	gBlasts.clear();
}

static void startupWorldsLocked(bool resetView)
{
	androidGlesClearMeshCache();

	if (countEnabledLocked() == 0)
	{
		if (gSlots[PB_ENGINE_JOLT_FORGE].available) gSlots[PB_ENGINE_JOLT_FORGE].enabled = true;
		else gSlots[PB_ENGINE_BULLET276].enabled = true;
	}

	bool firstReset = resetView;
	gMaxFrames = 600;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		EngineSlot& s = gSlots[i];
		if (!s.enabled || !s.available) continue;
		srand(0);
		const PbBenchEngine eng = static_cast<PbBenchEngine>(i);
		const int effT = (eng == PB_ENGINE_BULLET276) ? 1 : gThreads;
		pbTicks t0 = pbSystemClock::getTicks();
		s.world = createEngineWorld(eng, effT);
		s.bench = s.world ? gBenchmarkEntries[gDemoIdx].mCreateFn(s.world, firstReset) : nullptr;
		pbTicks t1 = pbSystemClock::getTicks();
		s.startupMs = pbSystemClock::ticksToMilliSeconds(t1 - t0);
		if (s.bench)
		{
			s.bodyCount = static_cast<uint32_t>(static_cast<const pbBenchmarkAccessor*>(s.bench)->getBodies().size());
			s.sleepCount = getSleepingCount(eng, s.world);
			gMaxFrames = s.bench->getFrameCount();
		}
		firstReset = false;
	}
	gFrame = 0;
	gNeedRebuild = false;
	gResetViewOnRebuild = false;
	pinCurrentThreadBigPrime();
	gAdpf.refreshSessionAll((gThreads > 1) ? (gThreads - 1) : 0);
	gLastHudSnapSec = -10.0;
}

static void stepOnceLocked()
{
	bool any = false;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		EngineSlot& s = gSlots[i];
		if (!s.enabled || !s.bench || !s.world) continue;
		pbTicks s0 = pbSystemClock::getTicks();
		s.bench->step(kTimestep);
		pbTicks s1 = pbSystemClock::getTicks();
		s.stepMs = pbSystemClock::ticksToMilliSeconds(s1 - s0);
		s.stepSumMs += s.stepMs;
		s.stepCount++;
		s.bodyCount = static_cast<uint32_t>(static_cast<const pbBenchmarkAccessor*>(s.bench)->getBodies().size());
		s.sleepCount = getSleepingCount(static_cast<PbBenchEngine>(i), s.world);
		s.history.push_back(static_cast<float>(s.stepMs));
		if (s.history.size() > kHistoryMax) s.history.erase(s.history.begin());
		s.samples.push_back(s.stepMs);
		if (s.samples.size() > 600) s.samples.erase(s.samples.begin());
		any = true;
	}
	if (any) gFrame++;
}

static std::string jsonEscape(const char* s)
{
	std::string out;
	if (!s) return out;
	for (const char* p = s; *p; ++p)
	{
		if (*p == '"') out += "\\\"";
		else if (*p == '\\') out += "\\\\";
		else out += *p;
	}
	return out;
}

static void publishHudSnapshotLocked()
{
	std::ostringstream oss;
	oss << "{\"demoIdx\":" << gDemoIdx
		<< ",\"frame\":" << gFrame
		<< ",\"maxFrames\":" << gMaxFrames
		<< ",\"threads\":" << gThreads
		<< ",\"sleep\":" << (gAllowSleep ? "true" : "false")
		<< ",\"playing\":" << (gPlaying ? "true" : "false")
		<< ",\"blastRecent\":" << ((nowSeconds() - gLastBlastSec) < 2.5 ? "true" : "false")
		<< ",\"blastPct\":" << static_cast<int>(std::round(gLastBlastPct))
		<< ",\"blastAffected\":" << gLastBlastAffected
		<< ",\"engines\":[";

	static const char* kNames[PB_ENGINE_COUNT] = { "Havok 2025", "Jolt-Forge", "Jolt-Stock", "Bullet 2.76" };
	static const char* kSubs[PB_ENGINE_COUNT]  = { "hknp arm64", "Stage 11D NEON", "Godot Baseline", "1T Legacy SI" };

	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		const EngineSlot& s = gSlots[i];
		const double mean = (s.stepCount > 0) ? (s.stepSumMs / static_cast<double>(s.stepCount)) : 0.0;
		const double p50  = s.samples.empty() ? 0.0 : calcPercentile(s.samples, 0.50);
		const double p95  = s.samples.empty() ? 0.0 : calcPercentile(s.samples, 0.95);
		if (i > 0) oss << ",";
		oss << "{\"id\":" << i
			<< ",\"name\":\"" << kNames[i] << "\""
			<< ",\"sub\":\"" << kSubs[i] << "\""
			<< ",\"available\":" << (s.available ? "true" : "false")
			<< ",\"enabled\":" << (s.enabled ? "true" : "false")
			<< ",\"step\":" << s.stepMs
			<< ",\"mean\":" << mean
			<< ",\"p50\":" << p50
			<< ",\"p95\":" << p95
			<< ",\"start\":" << s.startupMs
			<< ",\"bodies\":" << s.bodyCount
			<< ",\"sleep\":" << s.sleepCount
			<< ",\"hist\":[";
		for (size_t k = 0; k < s.history.size(); ++k)
		{
			if (k > 0) oss << ",";
			char buf[24];
			std::snprintf(buf, sizeof(buf), "%.2f", s.history[k]);
			oss << buf;
		}
		oss << "]}";
	}
	oss << "]}";
	std::string snap = oss.str();
	std::lock_guard<std::mutex> hlock(gHudMutex);
	gCachedHudJson = std::move(snap);
}
} // namespace

// ---------------------------------------------------------------------------
// JNI Entry Points (com.playforge.physicstests.NativeBridge)
// ---------------------------------------------------------------------------
extern "C" {

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeInit(
	JNIEnv* env, jclass, jstring jLibDir)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	if (jLibDir)
	{
		const char* str = env->GetStringUTFChars(jLibDir, nullptr);
		if (str)
		{
			gNativeLibDir = str;
			env->ReleaseStringUTFChars(jLibDir, str);
		}
	}
	gSlots[PB_ENGINE_HAVOK2025].available  = gHavokSo.load();
	gSlots[PB_ENGINE_JOLT_FORGE].available = gJoltForgeSo.load("libpb_jolt_forge.so");
	gSlots[PB_ENGINE_JOLT_STOCK].available = gJoltStockSo.load("libpb_jolt_stock.so");
	gSlots[PB_ENGINE_BULLET276].available  = true;

	// Default active engines: Havok2025 + Jolt-Forge (2 engines = fair 1v1 without 12-thread Big-core saturation; Stock/Bullet remain 1-tap toggleable)
	gSlots[PB_ENGINE_HAVOK2025].enabled  = gSlots[PB_ENGINE_HAVOK2025].available;
	gSlots[PB_ENGINE_JOLT_FORGE].enabled = gSlots[PB_ENGINE_JOLT_FORGE].available;
	gSlots[PB_ENGINE_JOLT_STOCK].enabled = (!gSlots[PB_ENGINE_HAVOK2025].available && gSlots[PB_ENGINE_JOLT_STOCK].available);
	gSlots[PB_ENGINE_BULLET276].enabled  = (!gSlots[PB_ENGINE_HAVOK2025].available && !gSlots[PB_ENGINE_JOLT_FORGE].available);

	gNeedRebuild = true;
	gResetViewOnRebuild = true;
	LOGI("NativeInit complete: Havok=%d Forge=%d Stock=%d Bullet=%d demos=%d",
		gSlots[0].available, gSlots[1].available, gSlots[2].available, gSlots[3].available, kMaxEntries);
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSurfaceCreated(JNIEnv*, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	pinCurrentThreadBigPrime();
	androidGlesOnSurfaceCreated();
	if (gNeedRebuild)
	{
		shutdownWorldsLocked();
		startupWorldsLocked(gResetViewOnRebuild);
		publishHudSnapshotLocked();
	}
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSurfaceChanged(JNIEnv*, jclass, jint w, jint h)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	androidGlesOnSurfaceChanged(w, h);
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeRenderFrame(JNIEnv*, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	if (gNeedRebuild)
	{
		shutdownWorldsLocked();
		startupWorldsLocked(gResetViewOnRebuild);
	}
	else if (gAdpf.needsRetryWorkers)
	{
		gAdpf.refreshSessionAll((gThreads > 1) ? (gThreads - 1) : 0);
	}

	const pbTicks frameT0 = pbSystemClock::getTicks();

	if (gPlaying)
	{
		stepOnceLocked();
	}

	androidGlesBeginFrame();
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		EngineSlot& s = gSlots[i];
		if (s.enabled && s.bench && s.world)
		{
			s.bench->draw(kTimestep);
		}
	}

	const double now = nowSeconds();
	gBlasts.erase(
		std::remove_if(gBlasts.begin(), gBlasts.end(), [&](const AndroidBlastFx& fx) {
			return (now - fx.startSec) >= fx.durSec;
		}),
		gBlasts.end());
	androidGlesEndFrame(gBlasts, now);

	const pbTicks frameT1 = pbSystemClock::getTicks();
	const int64_t workNs = static_cast<int64_t>(pbSystemClock::ticksToSeconds(frameT1 - frameT0) * 1.0e9);
	gAdpf.reportWorkNs(workNs);

	// Publish HUD snapshot at <= 5 Hz OUTSIDE physics timing so UI polling never blocks gSimMutex
	if ((now - gLastHudSnapSec) >= 0.19)
	{
		gLastHudSnapSec = now;
		publishHudSnapshotLocked();
	}
}

JNIEXPORT jstring JNICALL Java_com_playforge_physicstests_NativeBridge_nativeGetDemoCatalogJson(JNIEnv* env, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	// Instant zero-allocation 92-demo SSOT catalog (1:1 with pbBenchmarkRegistry.h; avoids 86x Bullet world creation on Android UI thread)
	struct DemoCatalogMeta { const char* name; int frames; };
	static const DemoCatalogMeta kCatalogMeta[] = {
		{ "A falling box", 200 },
		{ "Falling convex shapes on triangle mesh plane", 300 },
		{ "Varying restitution", 400 },
		{ "Varying friction on cubes", 400 },
		{ "Varying friction on slabs", 400 },
		{ "Varying friction on poles", 400 },
		{ "Friction test", 250 },
		{ "A tilted box moving along the tilted axis", 200 },
		{ "Friction on varying slopes", 250 },
		{ "Sliding box on inclined box", 600 },
		{ "Sliding box on inclined plane", 600 },
		{ "Box sliding on wedge on triangle mesh plane", 600 },
		{ "Penetration recovery", 400 },
		{ "Plunger Normal quality", 1000 },
		{ "Plunger Critical quality-Continuous Physics", 1000 },
		{ "A 30 links chain", 600 },
		{ "A 30 links suspension bridge", 600 },
		{ "A slider crank", 600 },
		{ "A heavy box with mass 500 hanging on a lighter rope", 300 },
		{ "A heavy box swinging by spherical constraints", 300 },
		{ "1 pyramids of height 10", 400 },
		{ "2 pyramids of height 10", 400 },
		{ "3 pyramids of height 10", 400 },
		{ "5 pyramids of height 10", 400 },
		{ "10 pyramids of height 10", 400 },
		{ "1 pyramids of height 20", 400 },
		{ "2 pyramids of height 20", 400 },
		{ "3 pyramids of height 20", 400 },
		{ "5 pyramids of height 20", 400 },
		{ "10 pyramids of height 20", 400 },
		{ "1 pyramids of height 30", 400 },
		{ "2 pyramids of height 30", 400 },
		{ "3 pyramids of height 30", 400 },
		{ "5 pyramids of height 30", 400 },
		{ "10 pyramids of height 30", 400 },
		{ "5 pyramids of height 5", 400 },
		{ "10 pyramids of height 5", 400 },
		{ "20 pyramids of height 5", 400 },
		{ "30 pyramids of height 5", 400 },
		{ "50 pyramids of height 5", 400 },
		{ "3200 falling boxes", 600 },
		{ "3200 falling boxes into a basket", 600 },
		{ "1024 toothpicks into a basket Normal quality", 500 },
		{ "1024 toothpicks into a basket Critical quality-Continuous physics", 500 },
		{ "1024 falling convex shapes into a basket", 500 },
		{ "1024 falling capsules in a basket", 500 },
		{ "1024 falling convex meshes", 500 },
		{ "1024 random falling convex meshes", 500 },
		{ "Convex shapes falling Randomly on mesh", 500 },
		{ "Convex shapes falling on mesh with heavy boxes falling on them Normal quality", 500 },
		{ "Convex shapes falling on mesh with heavy boxes falling on them Critical quality-Continuous physics", 500 },
		{ "Convex shapes falling on irregular mesh", 500 },
		{ "Convex shapes falling regularly on mesh", 500 },
		{ "100 revolute joint chains of length 5", 400 },
		{ "400 revolute joint chains of length 5", 400 },
		{ "400 revolute joint chains of length 10", 400 },
		{ "100 spherical joint chains of length 5", 400 },
		{ "400 spherical joint chains of length 5", 400 },
		{ "400 spherical joint chains of length 10", 400 },
		{ "Compound asteroids in space near a planet", 600 },
		{ "Convex object falling of bumpy plane Welding quality", 500 },
		{ "Convex object falling of bumpy plane Debris quality", 500 },
		{ "Convex objects falling in the aabb of other objects without collision", 200 },
		{ "Convex shapes dropped in triangle soup", 500 },
		{ "Convex shapes dropped in triangle soup (continuous)", 500 },
		{ "Particle Test", 1000 },
		{ "Simple compound shape falling", 200 },
		{ "1024 simple compound shapes falling into a basket", 400 },
		{ "1024 complicated compound shapes falling into a basket", 400 },
		{ "200 rays on some shapes", 800 },
		{ "1000 rays moving over a mesh", 800 },
		{ "1000 rays shooting across a mesh", 800 },
		{ "1000 rays shooting across a mesh and some cylinders", 800 },
		{ "1000 rays moving over a matrix of boxes", 800 },
		{ "1000 rays shooting into a matrix of boxes", 800 },
		{ "TeamProfileCollideTest", 1800 },
		{ "TeamProfileOverlapTest", 1200 },
		{ "Havok Ragdoll Crowd (200 Ragdolls, 2200 Bodies)", 600 },
		{ "Havok Fast Car Hitting Ragdolls & Stairs (CCD/Mass-Ratio)", 600 },
		{ "Havok Raycast Vehicle Fleet (64 Cars on 3200-Tri Mesh)", 600 },
		{ "Havok Articulated 10-Wheel Trucks (16 Tractor-Trailers)", 600 },
		{ "Havok Character Crowd (1024 Capsule RBs on 4802-Tri Terrain)", 600 },
		{ "Havok Character Stairs, Slopes & Pushed Stress (48 RBs)", 600 },
		{ "Havok Breakable Anchored Walls (3-Wall Connectivity BFS, 720 Bricks)", 600 },
		{ "Havok Structural Building Collapse (8-Floor Connectivity Tower, 608 Parts)", 600 },
		{ "Havok Breakable Arch Bridge & Voronoi Shatter Pillars (256 Convex Shards)", 600 },
		{ "ISMProfile Size 24 Voxel Drop (629 Boxes)", 480 },
		{ "ISMProfile Size 24 Voxel Blast (629 Boxes, t=1.5s)", 480 },
		{ "ISMProfile Size 64 Voxel Drop (4,149 Boxes)", 480 },
		{ "ISMProfile Size 64 Voxel Blast (4,149 Boxes, t=1.5s)", 480 },
		{ "ISMProfile Size 144 Voxel Drop (21,319 Boxes)", 480 },
		{ "ISMProfile Size 144 Voxel Blast (21,319 Boxes, t=1.5s)", 480 },
	};
	static constexpr int kCatalogMetaCount = static_cast<int>(sizeof(kCatalogMeta) / sizeof(kCatalogMeta[0]));
	static_assert(kCatalogMetaCount == 92, "kCatalogMeta must stay in 1:1 SSOT sync with pbBenchmarkRegistry.h");

	std::ostringstream oss;
	oss << "[";
	for (int i = 0; i < kMaxEntries; ++i)
	{
		if (i > 0) oss << ",";
		std::string name;
		int frames = 300;
		if (i < kCatalogMetaCount)
		{
			name = kCatalogMeta[i].name;
			frames = kCatalogMeta[i].frames;
		}
		else
		{
			name = "Demo " + std::to_string(i);
		}
		oss << "{\"id\":" << i
			<< ",\"category\":\"" << jsonEscape(gBenchmarkEntries[i].mCategory) << "\""
			<< ",\"name\":\"" << jsonEscape(name.c_str()) << "\""
			<< ",\"frames\":" << frames << "}";
	}
	oss << "]";
	const std::string json = oss.str();
	LOGI("Demo catalog JSON ready: %d demos (%zu bytes)", kMaxEntries, json.size());
	return env->NewStringUTF(json.c_str());
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSetDemo(JNIEnv*, jclass, jint demoIdx)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	if (demoIdx < 0 || demoIdx >= kMaxEntries) return;
	gDemoIdx = demoIdx;
	gNeedRebuild = true;
	gResetViewOnRebuild = true;
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeToggleEngine(JNIEnv*, jclass, jint engIdx)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	if (engIdx < 0 || engIdx >= PB_ENGINE_COUNT) return;
	if (!gSlots[engIdx].available) return;
	if (gSlots[engIdx].enabled && countEnabledLocked() <= 1) return;
	gSlots[engIdx].enabled = !gSlots[engIdx].enabled;
	gNeedRebuild = true;
	gResetViewOnRebuild = false;
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSetThreads(JNIEnv*, jclass, jint threads)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	gThreads = std::max(1, std::min(4, static_cast<int>(threads)));
	gNeedRebuild = true;
	gResetViewOnRebuild = false;
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSetSleep(JNIEnv*, jclass, jboolean allow)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	gAllowSleep = allow ? 1 : 0;
	gNeedRebuild = true;
	gResetViewOnRebuild = false;
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSetSolverIterations(JNIEnv*, jclass, jint joltVel, jint joltPos, jint havokIters)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	gJoltVelSteps = std::max(1, std::min(32, static_cast<int>(joltVel)));
	gJoltPosSteps = std::max(1, std::min(16, static_cast<int>(joltPos)));
	gHavokSolverIters = std::max(1, std::min(16, static_cast<int>(havokIters)));
	gNeedRebuild = true;
	gResetViewOnRebuild = false;
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSetPlaying(JNIEnv*, jclass, jboolean playing)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	gPlaying = (playing != JNI_FALSE);
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeReset(JNIEnv*, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	gNeedRebuild = true;
	gResetViewOnRebuild = false;
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeStepOnce(JNIEnv*, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	gPlaying = false;
	if (gNeedRebuild)
	{
		shutdownWorldsLocked();
		startupWorldsLocked(gResetViewOnRebuild);
	}
	stepOnceLocked();
	publishHudSnapshotLocked();
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeResetCamera(JNIEnv*, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	androidGlesResetCameraToDefault();
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeCameraLook(JNIEnv*, jclass, jfloat dx, jfloat dy)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	androidGlesCameraLook(dx, dy);
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeCameraFly(JNIEnv*, jclass, jfloat fwd, jfloat right, jfloat up, jfloat dt)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	androidGlesCameraFly(fwd, right, up, dt);
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeCameraZoom(JNIEnv*, jclass, jfloat delta)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	androidGlesCameraZoom(delta);
}

JNIEXPORT jint JNICALL Java_com_playforge_physicstests_NativeBridge_nativeTriggerBlast(
	JNIEnv*, jclass, jfloat screenX, jfloat screenY, jfloat charge)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	float org[3], dir[3];
	if (!androidGlesUnprojectRay(screenX, screenY, org, dir))
		return 0;

	pbWorld* pickWorld = nullptr;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		if (gSlots[i].enabled && gSlots[i].world) { pickWorld = gSlots[i].world; break; }
	}
	if (!pickWorld) return 0;

	const pbVector p0(org[0], org[1], org[2]);
	const pbVector p1(org[0] + dir[0] * 2000.0f, org[1] + dir[1] * 2000.0f, org[2] + dir[2] * 2000.0f);
	pbWorldRayCastResult hit{};
	hit.mpBody = nullptr;
	pickWorld->castRay(hit, p0, p1);

	pbVector center;
	if (hit.mpBody != nullptr)
	{
		center = hit.mHitPosition;
	}
	else if (std::fabs(dir[1]) > 1e-4f && (-org[1] / dir[1]) > 0.5f && (-org[1] / dir[1]) < 1500.0f)
	{
		const float tPlane = -org[1] / dir[1];
		center = pbVector(org[0] + dir[0] * tPlane, 1.0f, org[2] + dir[2] * tPlane);
	}
	else
	{
		center = pbVector(org[0] + dir[0] * 40.0f, org[1] + dir[1] * 40.0f, org[2] + dir[2] * 40.0f);
	}

	const float c = std::max(0.10f, std::min(1.0f, static_cast<float>(charge)));
	const float dist = pbVecDistance(p0, center);
	const float maxRadius = std::max(10.0f, std::min(45.0f, dist * 0.25f));
	const float radius = maxRadius * (0.35f + 0.65f * c);
	const float strength = 28.0f * c;
	const float upward = 9.0f * c;

	uint32_t maxAff = 0;
	for (int i = 0; i < PB_ENGINE_COUNT; ++i)
	{
		if (!gSlots[i].enabled || !gSlots[i].world) continue;
		uint32_t aff = applyExplosion(static_cast<PbBenchEngine>(i), gSlots[i].world,
			center.x, center.y, center.z, radius, strength, upward);
		if (gSlots[i].bench)
		{
			aff += gSlots[i].bench->onUserExplosion(center.x, center.y, center.z, radius, strength, upward);
		}
		if (aff > maxAff) maxAff = aff;
	}

	const double now = nowSeconds();
	gLastBlastPct = c * 100.0f;
	gLastBlastAffected = static_cast<int>(maxAff);
	gLastBlastSec = now;

	AndroidBlastFx fx;
	fx.x = center.x; fx.y = center.y; fx.z = center.z;
	fx.radius = radius; fx.charge = c; fx.startSec = now; fx.durSec = 0.55;
	gBlasts.push_back(fx);
	if (gBlasts.size() > 16) gBlasts.erase(gBlasts.begin());

	if (!gPlaying) stepOnceLocked();
	return static_cast<jint>(maxAff);
}

// Lock-free-from-physics HUD snapshot read (~1 us mutex copy; never contends with gSimMutex!)
JNIEXPORT jstring JNICALL Java_com_playforge_physicstests_NativeBridge_nativeGetHudStateJson(JNIEnv* env, jclass)
{
	std::string copy;
	{
		std::lock_guard<std::mutex> hlock(gHudMutex);
		copy = gCachedHudJson;
	}
	return env->NewStringUTF(copy.c_str());
}

} // extern "C"
