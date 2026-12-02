#include "android_gles_renderer.h"

#include <jni.h>
#include <android/log.h>
#include <dlfcn.h>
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
	PbShutdownHavokGlobalFn shutdownFn = nullptr;
	PbGetHavokSleepingBodyCountFn sleepCountFn = nullptr;
	PbApplyHavokExplosionFn explodeFn = nullptr;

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
		shutdownFn   = reinterpret_cast<PbShutdownHavokGlobalFn>(dlsym(handle, "ShutdownPbHavokGlobal"));
		sleepCountFn = reinterpret_cast<PbGetHavokSleepingBodyCountFn>(dlsym(handle, "GetPbHavokSleepingBodyCount"));
		explodeFn    = reinterpret_cast<PbApplyHavokExplosionFn>(dlsym(handle, "ApplyPbHavokExplosion"));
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
static EngineSlot gSlots[PB_ENGINE_COUNT];
static int gDemoIdx = 34; // Default: #34 10 pyramids of height 30
static int gThreads = 4;
static int gAllowSleep = 0;
static uint64_t gFrame = 0;
static int gMaxFrames = 600;
static bool gPlaying = true;
static bool gNeedRebuild = true;
static bool gResetViewOnRebuild = true;
static std::vector<AndroidBlastFx> gBlasts;
static float gLastBlastPct = 0.0f;
static int gLastBlastAffected = 0;
static double gLastBlastSec = -100.0;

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
	}

	void refreshSession(pbWorld* joltForgeWorld, int expectedWorkers)
	{
		init();
		if (!available) return;

		std::vector<int32_t> tids;
		int32_t selfTid = static_cast<int32_t>(syscall(SYS_gettid));
		if (selfTid > 0) tids.push_back(selfTid);

		uint32_t foundWorkers = 0;
		if (joltForgeWorld && gJoltForgeSo.workerTidsFn)
		{
			int32_t wtids[16] = {};
			foundWorkers = gJoltForgeSo.workerTidsFn(joltForgeWorld, wtids, 16);
			for (uint32_t i = 0; i < foundWorkers; ++i)
			{
				if (wtids[i] > 0 && std::find(tids.begin(), tids.end(), wtids[i]) == tids.end())
					tids.push_back(wtids[i]);
			}
		}

		needsRetryWorkers = (joltForgeWorld != nullptr && expectedWorkers > 0 && static_cast<int>(foundWorkers) < expectedWorkers);

		if (session && tids.size() == registeredThreads)
			return;

		if (session && closeSession)
		{
			closeSession(session);
			session = nullptr;
		}
		if (!tids.empty())
		{
			constexpr int64_t kTarget60HzNs = 16666667LL;
			session = createSession(manager, tids.data(), tids.size(), kTarget60HzNs);
			registeredThreads = session ? tids.size() : 0;
			if (session)
			{
				LOGI("ADPF session active: %zu threads (GL=%d + %u Jolt workers, target=16.67ms)",
					registeredThreads, selfTid, foundWorkers);
			}
		}
	}

	void reportWorkNs(int64_t durationNs)
	{
		if (session && reportDuration && durationNs > 0)
		{
			reportDuration(session, durationNs);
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
		return gHavokSo.createFn(threads);
	case PB_ENGINE_JOLT_FORGE:
		if (!gJoltForgeSo.load("libpb_jolt_forge.so")) return nullptr;
		if (gJoltForgeSo.configFn) gJoltForgeSo.configFn(gAllowSleep, 31);
		if (gJoltForgeSo.stageFlagsFn) gJoltForgeSo.stageFlagsFn(31, 63, 63);
		return gJoltForgeSo.createFn(threads, (threads > 1) ? "Jolt-Forge MT" : "Jolt-Forge ST", kColorJoltForge);
	case PB_ENGINE_JOLT_STOCK:
		if (!gJoltStockSo.load("libpb_jolt_stock.so")) return nullptr;
		if (gJoltStockSo.configFn) gJoltStockSo.configFn(gAllowSleep, 0);
		if (gJoltStockSo.stageFlagsFn) gJoltStockSo.stageFlagsFn(0, 0, 0);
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
	gAdpf.refreshSession(gSlots[PB_ENGINE_JOLT_FORGE].world, (gThreads > 1) ? (gThreads - 1) : 0);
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

	// Default active engines: Havok2025 (if arm64) + Jolt-Forge + Jolt-Stock simultaneously!
	gSlots[PB_ENGINE_HAVOK2025].enabled  = gSlots[PB_ENGINE_HAVOK2025].available;
	gSlots[PB_ENGINE_JOLT_FORGE].enabled = gSlots[PB_ENGINE_JOLT_FORGE].available;
	gSlots[PB_ENGINE_JOLT_STOCK].enabled = gSlots[PB_ENGINE_JOLT_STOCK].available;
	gSlots[PB_ENGINE_BULLET276].enabled  = (!gSlots[PB_ENGINE_HAVOK2025].available && !gSlots[PB_ENGINE_JOLT_FORGE].available);

	gNeedRebuild = true;
	gResetViewOnRebuild = true;
	LOGI("NativeInit complete: Havok=%d Forge=%d Stock=%d Bullet=%d demos=%d",
		gSlots[0].available, gSlots[1].available, gSlots[2].available, gSlots[3].available, kMaxEntries);
}

JNIEXPORT void JNICALL Java_com_playforge_physicstests_NativeBridge_nativeSurfaceCreated(JNIEnv*, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	androidGlesOnSurfaceCreated();
	if (gNeedRebuild)
	{
		shutdownWorldsLocked();
		startupWorldsLocked(gResetViewOnRebuild);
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
		gAdpf.refreshSession(gSlots[PB_ENGINE_JOLT_FORGE].world, (gThreads > 1) ? (gThreads - 1) : 0);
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
}

JNIEXPORT jstring JNICALL Java_com_playforge_physicstests_NativeBridge_nativeGetDemoCatalogJson(JNIEnv* env, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
	std::ostringstream oss;
	oss << "[";
	for (int i = 0; i < kMaxEntries; ++i)
	{
		if (i > 0) oss << ",";
		srand(0);
		pbWorld* tmpW = new pbBullet276World(1);
		pbBenchmark* tmpB = gBenchmarkEntries[i].mCreateFn(tmpW, false);
		std::string name = tmpB ? tmpB->getName() : ("Demo " + std::to_string(i));
		int frames = tmpB ? tmpB->getFrameCount() : 300;
		delete tmpB;
		delete tmpW;
		oss << "{\"id\":" << i
			<< ",\"category\":\"" << jsonEscape(gBenchmarkEntries[i].mCategory) << "\""
			<< ",\"name\":\"" << jsonEscape(name.c_str()) << "\""
			<< ",\"frames\":" << frames << "}";
	}
	oss << "]";
	return env->NewStringUTF(oss.str().c_str());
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

// Compact JSON HUD + Graph telemetry snapshot polled at ~15-20Hz by Java UI thread
JNIEXPORT jstring JNICALL Java_com_playforge_physicstests_NativeBridge_nativeGetHudStateJson(JNIEnv* env, jclass)
{
	std::lock_guard<std::mutex> lock(gSimMutex);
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
	return env->NewStringUTF(oss.str().c_str());
}

} // extern "C"
