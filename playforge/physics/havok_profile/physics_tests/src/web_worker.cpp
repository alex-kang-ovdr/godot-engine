// PlayForge PhysicsTests Headless Web Streaming Worker
// Streams live 3D physics frames for all 75 original PhysicsTests demos across:
//   - Jolt Forge Stage 6 (AVX2 + Stage 3/4/4B/5/6, configurable per-stage flags)
//   - Jolt Stock (Godot 4.7.2 SSE2 baseline)
//   - Havok 2025.1.1 r1 (hknp)
//   - Bullet 2.76
// Supports Single Mode and Side-by-Side Dual Compare Mode via binary stdin/stdout IPC.

#include "fw_web_capture.h"
#include <fw.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <Windows.h>
#include <fcntl.h>
#include <io.h>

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
#include "pbBenchmarkRegistry.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

static constexpr float kTimestep = 1.0f / 60.0f;
static constexpr uint8_t kMsgJson = 1;
static constexpr uint8_t kMsgMesh = 2;
static constexpr uint8_t kMsgFrame = 3;
static constexpr uint32_t kFrameMagic = 0x32464250u; // 'PBF2'

// ---------------------------------------------------------------------------
// Dynamic Jolt DLL Loader
// ---------------------------------------------------------------------------
struct JoltDllHandle
{
	HMODULE hMod = nullptr;
	PbCreateJoltWorldFn createFn = nullptr;
	PbDestroyJoltWorldFn destroyFn = nullptr;
	PbSetJoltConfigFn configFn = nullptr;
	PbSetJoltStageFlagsFn stageFlagsFn = nullptr;
	PbSetJoltPerfProfileFn perfProfileFn = nullptr;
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
		if (!hMod) hMod = LoadLibraryA(dllName);
		if (!hMod)
		{
			std::fprintf(stderr, "[WebWorker] Failed to load %s (err=%lu)\n", fullPath.c_str(), GetLastError());
			return false;
		}
		createFn = reinterpret_cast<PbCreateJoltWorldFn>(GetProcAddress(hMod, "CreatePbJoltWorld"));
		destroyFn = reinterpret_cast<PbDestroyJoltWorldFn>(GetProcAddress(hMod, "DestroyPbJoltWorld"));
		configFn = reinterpret_cast<PbSetJoltConfigFn>(GetProcAddress(hMod, "SetPbJoltConfig"));
		stageFlagsFn = reinterpret_cast<PbSetJoltStageFlagsFn>(GetProcAddress(hMod, "SetPbJoltStageFlags"));
		perfProfileFn = reinterpret_cast<PbSetJoltPerfProfileFn>(GetProcAddress(hMod, "SetPbJoltPerfProfile"));
		solverIterFn = reinterpret_cast<PbSetJoltSolverIterationsFn>(GetProcAddress(hMod, "SetPbJoltSolverIterations"));
		sleepCountFn = reinterpret_cast<PbGetJoltSleepingBodyCountFn>(GetProcAddress(hMod, "GetPbJoltSleepingBodyCount"));
		explodeFn = reinterpret_cast<PbApplyJoltExplosionFn>(GetProcAddress(hMod, "ApplyPbJoltExplosion"));
		if (!createFn || !destroyFn)
		{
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
			std::fprintf(stderr, "[WebWorker] Failed to load %s (err=%lu)\n", fullPath.c_str(), GetLastError());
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
			FreeLibrary(hMod);
			hMod = nullptr;
			return false;
		}
		return true;
	}
};

static HavokDllHandle gHavok2025Dll;

// Distinct crisp world colors per engine so side-by-side comparison is visually clear
static const float kColorForge[4]  = { 0.08f, 0.78f, 0.96f, 1.0f };
static const float kColorStock[4]  = { 0.36f, 0.54f, 0.98f, 1.0f };
static const float kColorForgeAlt[4] = { 0.96f, 0.62f, 0.14f, 1.0f };

// ---------------------------------------------------------------------------
// Binary stdout writer
// ---------------------------------------------------------------------------
static void writeAll(const void* data, size_t bytes)
{
	const uint8_t* p = static_cast<const uint8_t*>(data);
	while (bytes > 0)
	{
		size_t written = std::fwrite(p, 1, bytes, stdout);
		if (written == 0)
			std::exit(0);
		p += written;
		bytes -= written;
	}
}

static void sendPacket(uint8_t msgType, const void* payload, uint32_t payloadLen)
{
	uint8_t hdr[5];
	std::memcpy(hdr, &payloadLen, 4);
	hdr[4] = msgType;
	writeAll(hdr, 5);
	if (payloadLen > 0)
		writeAll(payload, payloadLen);
	std::fflush(stdout);
}

static std::string jsonEscape(const std::string& s)
{
	std::string out;
	out.reserve(s.size() + 8);
	for (char c : s)
	{
		switch (c)
		{
		case '"':  out += "\\\""; break;
		case '\\': out += "\\\\"; break;
		case '\n': out += "\\n"; break;
		case '\r': out += "\\r"; break;
		case '\t': out += "\\t"; break;
		default:   out += c; break;
		}
	}
	return out;
}

static void sendJson(const std::string& json)
{
	sendPacket(kMsgJson, json.data(), static_cast<uint32_t>(json.size()));
}

static void sendError(const std::string& msg)
{
	sendJson(std::string("{\"type\":\"error\",\"message\":\"") + jsonEscape(msg) + "\"}");
}

static void flushPendingMeshes()
{
	std::vector<WebMeshAsset> meshes = fwWebTakePendingMeshes();
	for (const WebMeshAsset& m : meshes)
	{
		const uint32_t vBytes = m.vCount * 3 * sizeof(float);
		const uint32_t nBytes = m.vCount * 3 * sizeof(float);
		const uint32_t iBytes = m.iCount * sizeof(uint32_t);
		const uint32_t total = 12u + vBytes + nBytes + iBytes;
		std::vector<uint8_t> buf(total);
		uint8_t* dst = buf.data();
		std::memcpy(dst + 0, &m.meshId, 4);
		std::memcpy(dst + 4, &m.vCount, 4);
		std::memcpy(dst + 8, &m.iCount, 4);
		dst += 12;
		std::memcpy(dst, m.vertices.data(), vBytes); dst += vBytes;
		std::memcpy(dst, m.normals.data(), nBytes); dst += nBytes;
		std::memcpy(dst, m.indices.data(), iBytes);
		sendPacket(kMsgMesh, buf.data(), total);
	}
}

#pragma pack(push, 1)
struct FramePacketHeader
{
	uint32_t magic;
	uint32_t pane;
	uint32_t demoIdx;
	uint32_t frame;
	uint32_t maxFrames;
	uint32_t bodyCount;
	uint32_t sleepCount;
	uint32_t primCount;
	uint32_t meshInstCount;
	uint32_t lineCount;
	uint32_t pointCount;
	float stepMs;
	float meanMs;
	float p50Ms;
	float p95Ms;
};
#pragma pack(pop)

static_assert(sizeof(FramePacketHeader) == 60, "FramePacketHeader must be 60 bytes");

struct pbBenchmarkAccessor : public pbBenchmark
{
	const std::vector<pbBody*>& getBodies() const { return mBodies; }
};

// ---------------------------------------------------------------------------
// Per-pane Simulation State
// ---------------------------------------------------------------------------
struct PaneSpec
{
	PbBenchEngine engine = PB_ENGINE_JOLT_FORGE;
	std::string engineId = "jolt-forge";
	std::string profile = "default";
	int s4 = 31;
	int s5 = 63;
	int s6 = 63;
	int threads = 4;
	int allowSleep = 0;
	int joltVelSteps = 10;
	int joltPosSteps = 2;
	int havokIters = 4;
};

struct SimPane
{
	PaneSpec spec;
	pbWorld* world = nullptr;
	pbBenchmark* bench = nullptr;
	int demoIdx = 0;
	int frame = 0;
	int maxFrames = 300;
	float lastStepMs = 0.0f;
	std::vector<float> stepHistory;
	double stepSum = 0.0;
	bool active = false;

	void destroy()
	{
		if (bench)
		{
			delete bench;
			bench = nullptr;
		}
		if (world)
		{
			if (spec.engine == PB_ENGINE_HAVOK2025 && gHavok2025Dll.destroyFn)
				gHavok2025Dll.destroyFn(world);
			else if (spec.engine == PB_ENGINE_JOLT_FORGE && gJoltForgeDll.destroyFn)
				gJoltForgeDll.destroyFn(world);
			else if (spec.engine == PB_ENGINE_JOLT_STOCK && gJoltStockDll.destroyFn)
				gJoltStockDll.destroyFn(world);
			else
				delete world;
			world = nullptr;
		}
		frame = 0;
		lastStepMs = 0.0f;
		stepHistory.clear();
		stepSum = 0.0;
		active = false;
	}

	void applyJoltStageFlags() const
	{
		if (spec.engine != PB_ENGINE_JOLT_FORGE) return;
		if (!spec.profile.empty() && spec.profile != "ablation" && spec.profile != "default")
		{
			if (gJoltForgeDll.perfProfileFn)
				gJoltForgeDll.perfProfileFn(spec.profile.c_str());
		}
		else if (gJoltForgeDll.stageFlagsFn)
		{
			gJoltForgeDll.stageFlagsFn(spec.s4, spec.s5, spec.s6);
		}
	}

	uint32_t getSleepingBodyCount() const
	{
		if (!world) return 0;
		switch (spec.engine)
		{
		case PB_ENGINE_JOLT_FORGE:
			return gJoltForgeDll.sleepCountFn ? gJoltForgeDll.sleepCountFn(world) : 0;
		case PB_ENGINE_JOLT_STOCK:
			return gJoltStockDll.sleepCountFn ? gJoltStockDll.sleepCountFn(world) : 0;
		case PB_ENGINE_HAVOK2025:
			return gHavok2025Dll.sleepCountFn ? gHavok2025Dll.sleepCountFn(world) : 0;
		case PB_ENGINE_BULLET276:
			return static_cast<pbBullet276World*>(world)->getSleepingBodyCount();
		default:
			return 0;
		}
	}

	uint32_t applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward)
	{
		if (!world) return 0;
		switch (spec.engine)
		{
		case PB_ENGINE_JOLT_FORGE:
			return gJoltForgeDll.explodeFn ? gJoltForgeDll.explodeFn(world, cx, cy, cz, radius, strength, upward) : 0;
		case PB_ENGINE_JOLT_STOCK:
			return gJoltStockDll.explodeFn ? gJoltStockDll.explodeFn(world, cx, cy, cz, radius, strength, upward) : 0;
		case PB_ENGINE_HAVOK2025:
			return gHavok2025Dll.explodeFn ? gHavok2025Dll.explodeFn(world, cx, cy, cz, radius, strength, upward) : 0;
		case PB_ENGINE_BULLET276:
			return static_cast<pbBullet276World*>(world)->applyExplosion(cx, cy, cz, radius, strength, upward);
		default:
			return 0;
		}
	}

	bool init(int idx, const PaneSpec& ps, bool captureCam, bool useAltForgeColor)
	{
		destroy();
		spec = ps;
		demoIdx = idx;

		switch (spec.engine)
		{
		case PB_ENGINE_HAVOK2025:
			if (!gHavok2025Dll.load()) return false;
			if (gHavok2025Dll.configFn) gHavok2025Dll.configFn(spec.allowSleep);
			if (gHavok2025Dll.solverIterFn) gHavok2025Dll.solverIterFn(spec.havokIters);
			world = gHavok2025Dll.createFn(spec.threads);
			break;
		case PB_ENGINE_JOLT_FORGE:
			if (!gJoltForgeDll.load("pb_jolt_forge.dll")) return false;
			if (gJoltForgeDll.configFn) gJoltForgeDll.configFn(spec.allowSleep, spec.s4);
			applyJoltStageFlags();
			if (gJoltForgeDll.solverIterFn) gJoltForgeDll.solverIterFn(spec.joltVelSteps, spec.joltPosSteps);
			world = gJoltForgeDll.createFn(
				spec.threads,
				(spec.threads > 1) ? "Jolt-Forge MT" : "Jolt-Forge ST",
				useAltForgeColor ? kColorForgeAlt : kColorForge);
			break;
		case PB_ENGINE_JOLT_STOCK:
			if (!gJoltStockDll.load("pb_jolt_stock.dll")) return false;
			if (gJoltStockDll.configFn) gJoltStockDll.configFn(spec.allowSleep, 0);
			if (gJoltStockDll.solverIterFn) gJoltStockDll.solverIterFn(spec.joltVelSteps, spec.joltPosSteps);
			world = gJoltStockDll.createFn(
				spec.threads,
				(spec.threads > 1) ? "Jolt-Stock MT" : "Jolt-Stock ST",
				kColorStock);
			break;
		case PB_ENGINE_BULLET276:
			pbBullet276SetAllowSleep(spec.allowSleep);
			world = new pbBullet276World(spec.threads);
			break;
		default:
			return false;
		}
		if (!world) return false;

		if (captureCam) fwWebResetCamera();
		bench = gBenchmarkEntries[idx].mCreateFn(world, captureCam);
		if (!bench)
		{
			destroy();
			return false;
		}
		maxFrames = std::max(1, bench->getFrameCount());
		frame = 0;
		stepHistory.reserve(static_cast<size_t>(maxFrames));
		active = true;
		return true;
	}

	void computeStats(float& meanMs, float& p50Ms, float& p95Ms) const
	{
		if (stepHistory.empty())
		{
			meanMs = p50Ms = p95Ms = 0.0f;
			return;
		}
		meanMs = static_cast<float>(stepSum / static_cast<double>(stepHistory.size()));
		std::vector<float> sorted = stepHistory;
		std::sort(sorted.begin(), sorted.end());
		auto pct = [&](double p) -> float {
			double idx = p * static_cast<double>(sorted.size() - 1);
			size_t lo = static_cast<size_t>(std::floor(idx));
			size_t hi = std::min(sorted.size() - 1, lo + 1);
			double f = idx - static_cast<double>(lo);
			return static_cast<float>(sorted[lo] * (1.0 - f) + sorted[hi] * f);
		};
		p50Ms = pct(0.50);
		p95Ms = pct(0.95);
	}
};

static double gQpcFreqMs = 0.0;

static void initQpc()
{
	LARGE_INTEGER f{};
	QueryPerformanceFrequency(&f);
	gQpcFreqMs = 1000.0 / static_cast<double>(f.QuadPart);
}

static bool safeInitPane(SimPane& pane, int idx, const PaneSpec& ps, bool captureCam, bool altColor, unsigned long& sehCode)
{
	sehCode = 0;
	__try
	{
		return pane.init(idx, ps, captureCam, altColor);
	}
	__except (EXCEPTION_EXECUTE_HANDLER)
	{
		sehCode = GetExceptionCode();
		pane.bench = nullptr;
		pane.world = nullptr;
		pane.active = false;
		return false;
	}
}

static bool safeStepPane(SimPane& pane, int count, unsigned long& sehCode)
{
	sehCode = 0;
	__try
	{
		pane.applyJoltStageFlags();
		for (int s = 0; s < count; ++s)
		{
			LARGE_INTEGER t0{}, t1{};
			QueryPerformanceCounter(&t0);
			pane.bench->step(kTimestep);
			QueryPerformanceCounter(&t1);
			const float dtMs = static_cast<float>(static_cast<double>(t1.QuadPart - t0.QuadPart) * gQpcFreqMs);
			pane.lastStepMs = dtMs;
			pane.stepSum += static_cast<double>(dtMs);
			pane.stepHistory.push_back(dtMs);
			pane.frame++;
		}
		return true;
	}
	__except (EXCEPTION_EXECUTE_HANDLER)
	{
		sehCode = GetExceptionCode();
		return false;
	}
}

static void drawAndSendInner(SimPane& pane, uint32_t paneIdx)
{
	fwWebBeginCapture();
	pane.bench->draw(kTimestep);
	flushPendingMeshes();

	const WebFrameCapture& cap = fwWebGetCapture();
	float meanMs = 0.0f, p50Ms = 0.0f, p95Ms = 0.0f;
	pane.computeStats(meanMs, p50Ms, p95Ms);

	FramePacketHeader hdr{};
	hdr.magic = kFrameMagic;
	hdr.pane = paneIdx;
	hdr.demoIdx = static_cast<uint32_t>(pane.demoIdx);
	hdr.frame = static_cast<uint32_t>(pane.frame);
	hdr.maxFrames = static_cast<uint32_t>(pane.maxFrames);
	hdr.bodyCount = static_cast<uint32_t>(static_cast<const pbBenchmarkAccessor*>(pane.bench)->getBodies().size());
	hdr.sleepCount = pane.getSleepingBodyCount();
	hdr.primCount = static_cast<uint32_t>(cap.prims.size());
	hdr.meshInstCount = static_cast<uint32_t>(cap.meshInsts.size());
	hdr.lineCount = static_cast<uint32_t>(cap.lines.size());
	hdr.pointCount = static_cast<uint32_t>(cap.points.size());
	hdr.stepMs = pane.lastStepMs;
	hdr.meanMs = meanMs;
	hdr.p50Ms = p50Ms;
	hdr.p95Ms = p95Ms;

	const uint32_t primBytes = hdr.primCount * sizeof(WebPrimInst);
	const uint32_t meshBytes = hdr.meshInstCount * sizeof(WebMeshInst);
	const uint32_t lineBytes = hdr.lineCount * sizeof(WebLineSeg);
	const uint32_t ptBytes = hdr.pointCount * sizeof(WebPointVert);
	const uint32_t total = static_cast<uint32_t>(sizeof(FramePacketHeader)) + primBytes + meshBytes + lineBytes + ptBytes;

	std::vector<uint8_t> buf(total);
	uint8_t* dst = buf.data();
	std::memcpy(dst, &hdr, sizeof(hdr)); dst += sizeof(hdr);
	if (primBytes) { std::memcpy(dst, cap.prims.data(), primBytes); dst += primBytes; }
	if (meshBytes) { std::memcpy(dst, cap.meshInsts.data(), meshBytes); dst += meshBytes; }
	if (lineBytes) { std::memcpy(dst, cap.lines.data(), lineBytes); dst += lineBytes; }
	if (ptBytes)   { std::memcpy(dst, cap.points.data(), ptBytes); }

	sendPacket(kMsgFrame, buf.data(), total);
}

static bool safeDrawAndSend(SimPane& pane, uint32_t paneIdx, unsigned long& sehCode)
{
	sehCode = 0;
	__try
	{
		drawAndSendInner(pane, paneIdx);
		return true;
	}
	__except (EXCEPTION_EXECUTE_HANDLER)
	{
		sehCode = GetExceptionCode();
		return false;
	}
}

static bool parseEngine(const std::string& s, PbBenchEngine& out)
{
	if (s == "havok" || s == "havok2025") { out = PB_ENGINE_HAVOK2025; return true; }
	if (s == "jolt-forge" || s == "forge" || s == "jolt_forge") { out = PB_ENGINE_JOLT_FORGE; return true; }
	if (s == "jolt-stock" || s == "stock" || s == "jolt_stock") { out = PB_ENGINE_JOLT_STOCK; return true; }
	if (s == "bullet" || s == "bullet276") { out = PB_ENGINE_BULLET276; return true; }
	return false;
}

static void applyAffinityForThreads(int threads)
{
	// Match benchmark P-core pinning for 1T (0x40) / 4T (0x3C0) / 16T (0xFFFF); unlock all cores otherwise
	DWORD_PTR procMask = 0, sysMask = 0;
	if (!GetProcessAffinityMask(GetCurrentProcess(), &procMask, &sysMask))
		return;
	DWORD_PTR desired = sysMask;
	if (threads <= 1)
		desired = static_cast<DWORD_PTR>(0x40ull);
	else if (threads <= 4)
		desired = static_cast<DWORD_PTR>(0x3C0ull);
	else if (threads == 16)
		desired = static_cast<DWORD_PTR>(0xFFFFull);

	if ((desired & sysMask) == desired)
	{
		SetProcessAffinityMask(GetCurrentProcess(), desired);
	}
	else
	{
		SetProcessAffinityMask(GetCurrentProcess(), sysMask);
	}
}

struct LastLoadConfig
{
	int demoIdx = 34;
	bool compare = true;
	PaneSpec left;
	PaneSpec right;
	bool valid = false;
};

int main(int argc, char** argv)
{
	// Binary stdout so Windows CRLF translation never corrupts frames
	_setmode(_fileno(stdout), _O_BINARY);
	initQpc();

	// Optional CLI mode: --dump-catalog prints JSON of all 75 demos and exits
	if (argc >= 2 && std::strcmp(argv[1], "--dump-catalog") == 0)
	{
		pbBullet276SetAllowSleep(0);
		std::ostringstream oss;
		oss << "[\n";
		for (int i = 0; i < kMaxEntries; ++i)
		{
			pbWorld* w = new pbBullet276World(1);
			fwWebResetCamera();
			pbBenchmark* b = gBenchmarkEntries[i].mCreateFn(w, true);
			WebCameraView cam = fwWebGetCamera();
			const size_t bodies = b ? static_cast<const pbBenchmarkAccessor*>(b)->getBodies().size() : 0;
			const char* nm = b ? b->getName() : "Unknown";
			const int frames = b ? b->getFrameCount() : 300;
			oss << "  {\"id\":" << i
				<< ",\"category\":\"" << jsonEscape(gBenchmarkEntries[i].mCategory)
				<< "\",\"name\":\"" << jsonEscape(nm)
				<< "\",\"maxFrames\":" << frames
				<< ",\"bodies\":" << bodies
				<< ",\"cam\":[" << cam.zoom << "," << cam.azimuth << "," << cam.elevation << "," << cam.dx << "," << cam.dy << "]}"
				<< ((i + 1 < kMaxEntries) ? ",\n" : "\n");
			delete b;
			delete w;
		}
		oss << "]\n";
		std::string s = oss.str();
		writeAll(s.data(), s.size());
		std::fflush(stdout);
		return 0;
	}

	SimPane paneL;
	SimPane paneR;
	LastLoadConfig lastCfg;

	auto doLoad = [&](const LastLoadConfig& cfg) {
		paneL.destroy();
		paneR.destroy();
		fwWebResetDemoCaches();

		if (cfg.demoIdx < 0 || cfg.demoIdx >= kMaxEntries)
		{
			sendError("Invalid demo index");
			return;
		}
		applyAffinityForThreads(cfg.left.threads);

		unsigned long seh = 0;
		const bool bothForge = cfg.compare && cfg.left.engine == PB_ENGINE_JOLT_FORGE && cfg.right.engine == PB_ENGINE_JOLT_FORGE;
		if (!safeInitPane(paneL, cfg.demoIdx, cfg.left, true, bothForge, seh))
		{
			std::ostringstream oss;
			oss << "Failed to load left pane (SEH=0x" << std::hex << seh << ")";
			sendError(oss.str());
			return;
		}
		WebCameraView cam = fwWebGetCamera();

		if (cfg.compare)
		{
			if (!safeInitPane(paneR, cfg.demoIdx, cfg.right, false, false, seh))
			{
				std::ostringstream oss;
				oss << "Failed to load right pane (SEH=0x" << std::hex << seh << ")";
				sendError(oss.str());
				paneL.destroy();
				return;
			}
		}

		// Send loaded metadata JSON first
		{
			std::ostringstream oss;
			oss << "{\"type\":\"loaded\""
				<< ",\"demoIdx\":" << cfg.demoIdx
				<< ",\"category\":\"" << jsonEscape(gBenchmarkEntries[cfg.demoIdx].mCategory) << "\""
				<< ",\"name\":\"" << jsonEscape(paneL.bench->getName()) << "\""
				<< ",\"maxFrames\":" << paneL.maxFrames
				<< ",\"mode\":\"" << (cfg.compare ? "compare" : "single") << "\""
				<< ",\"threads\":" << cfg.left.threads
				<< ",\"sleep\":" << cfg.left.allowSleep
				<< ",\"leftEngine\":\"" << jsonEscape(cfg.left.engineId) << "\""
				<< ",\"leftProfile\":\"" << jsonEscape(cfg.left.profile) << "\""
				<< ",\"leftWorld\":\"" << jsonEscape(paneL.world->getName()) << "\""
				<< ",\"rightEngine\":\"" << (cfg.compare ? jsonEscape(cfg.right.engineId) : "") << "\""
				<< ",\"rightProfile\":\"" << (cfg.compare ? jsonEscape(cfg.right.profile) : "") << "\""
				<< ",\"rightWorld\":\"" << (cfg.compare && paneR.world ? jsonEscape(paneR.world->getName()) : "") << "\""
				<< ",\"cam\":{\"zoom\":" << cam.zoom
				<< ",\"azimuth\":" << cam.azimuth
				<< ",\"elevation\":" << cam.elevation
				<< ",\"dx\":" << cam.dx
				<< ",\"dy\":" << cam.dy << "}}";
			sendJson(oss.str());
		}

		// Stream initial frame 0
		if (!safeDrawAndSend(paneL, 0, seh))
		{
			sendError("Left initial draw crashed");
			return;
		}
		if (cfg.compare && paneR.active)
		{
			if (!safeDrawAndSend(paneR, 1, seh))
			{
				sendError("Right initial draw crashed");
				return;
			}
		}
		lastCfg = cfg;
		lastCfg.valid = true;
	};

	sendJson(std::string("{\"type\":\"ready\",\"demoCount\":") + std::to_string(kMaxEntries) + "}");

	std::string line;
	while (std::getline(std::cin, line))
	{
		if (!line.empty() && line.back() == '\r') line.pop_back();
		if (line.empty()) continue;

		std::istringstream iss(line);
		std::string cmd;
		iss >> cmd;

		if (cmd == "QUIT")
		{
			break;
		}
		else if (cmd == "PING")
		{
			sendJson("{\"type\":\"pong\"}");
		}
		else if (cmd == "LOAD")
		{
			// LOAD <demoIdx> <mode> <leftEng> <lS4> <lS5> <lS6> <rightEng> <rS4> <rS5> <rS6> <threads> <sleep> [joltVel joltPos havokIters]
			LastLoadConfig cfg;
			std::string modeStr, leftStr, rightStr;
			int threads = 4, allowSleep = 0;
			int joltVel = 10, joltPos = 2, havokIters = 4;
			if (!(iss >> cfg.demoIdx >> modeStr
				>> leftStr >> cfg.left.s4 >> cfg.left.s5 >> cfg.left.s6
				>> rightStr >> cfg.right.s4 >> cfg.right.s5 >> cfg.right.s6
				>> threads >> allowSleep))
			{
				sendError("Malformed LOAD command");
				continue;
			}
			if (iss >> joltVel) { /* optional */ }
			if (iss >> joltPos) { /* optional */ }
			if (iss >> havokIters) { /* optional */ }
			std::string lProf, rProf;
			if (iss >> lProf) cfg.left.profile = lProf;
			if (iss >> rProf) cfg.right.profile = rProf;
			cfg.compare = (modeStr == "compare");
			cfg.left.engineId = leftStr;
			cfg.right.engineId = rightStr;
			if (cfg.left.profile.empty() || cfg.left.profile == "default")
				cfg.left.profile = (cfg.left.s4 == 31 && cfg.left.s5 == 63 && cfg.left.s6 == 63) ? "megascale" : "ablation";
			if (cfg.right.profile.empty() || cfg.right.profile == "default")
				cfg.right.profile = (cfg.right.s4 == 31 && cfg.right.s5 == 63 && cfg.right.s6 == 63) ? "megascale" : "ablation";
			cfg.left.threads = std::max(1, std::min(16, threads));
			cfg.right.threads = cfg.left.threads;
			cfg.left.allowSleep = allowSleep ? 1 : 0;
			cfg.right.allowSleep = cfg.left.allowSleep;
			cfg.left.joltVelSteps = std::max(1, std::min(32, joltVel));
			cfg.right.joltVelSteps = cfg.left.joltVelSteps;
			cfg.left.joltPosSteps = std::max(1, std::min(16, joltPos));
			cfg.right.joltPosSteps = cfg.left.joltPosSteps;
			cfg.left.havokIters = std::max(1, std::min(16, havokIters));
			cfg.right.havokIters = cfg.left.havokIters;

			if (!parseEngine(leftStr, cfg.left.engine))
			{
				sendError("Unknown left engine: " + leftStr);
				continue;
			}
			if (cfg.compare && !parseEngine(rightStr, cfg.right.engine))
			{
				sendError("Unknown right engine: " + rightStr);
				continue;
			}
			doLoad(cfg);
		}
		else if (cmd == "RESET")
		{
			if (lastCfg.valid)
				doLoad(lastCfg);
		}
		else if (cmd == "EXPLODE")
		{
			float ox = 0.0f, oy = 0.0f, oz = 0.0f;
			float dx = 0.0f, dy = -1.0f, dz = 0.0f;
			float radius = 18.0f, strength = 28.0f, upward = 9.0f;
			if (!(iss >> ox >> oy >> oz >> dx >> dy >> dz))
			{
				sendError("Malformed EXPLODE command");
				continue;
			}
			if (iss >> radius) { /* optional */ }
			if (iss >> strength) { /* optional */ }
			if (iss >> upward) { /* optional */ }
			radius = std::max(2.0f, std::min(150.0f, radius));
			strength = std::max(1.0f, std::min(150.0f, strength));
			upward = std::max(0.0f, std::min(80.0f, upward));

			if (!paneL.active || !paneL.world)
				continue;

			const float dLen = std::sqrt(dx * dx + dy * dy + dz * dz);
			if (dLen > 1e-6f) { dx /= dLen; dy /= dLen; dz /= dLen; }
			else { dx = 0.0f; dy = -1.0f; dz = 0.0f; }

			const pbVector p0(ox, oy, oz);
			const pbVector p1(ox + dx * 2000.0f, oy + dy * 2000.0f, oz + dz * 2000.0f);
			pbWorldRayCastResult hit{};
			hit.mpBody = nullptr;
			paneL.world->castRay(hit, p0, p1);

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

			uint32_t affL = paneL.applyExplosion(center.x, center.y, center.z, radius, strength, upward);
			if (paneL.bench)
				affL += paneL.bench->onUserExplosion(center.x, center.y, center.z, radius, strength, upward);
			uint32_t affR = 0u;
			if (paneR.active && paneR.world)
			{
				affR = paneR.applyExplosion(center.x, center.y, center.z, radius, strength, upward);
				if (paneR.bench)
					affR += paneR.bench->onUserExplosion(center.x, center.y, center.z, radius, strength, upward);
			}

			std::ostringstream oss;
			oss << "{\"type\":\"exploded\""
				<< ",\"x\":" << center.x
				<< ",\"y\":" << center.y
				<< ",\"z\":" << center.z
				<< ",\"radius\":" << radius
				<< ",\"affectedL\":" << affL
				<< ",\"affectedR\":" << affR << "}";
			sendJson(oss.str());
		}
		else if (cmd == "STEP")
		{
			int count = 1;
			iss >> count;
			count = std::max(1, std::min(8, count));
			if (!paneL.active)
			{
				sendError("No active demo");
				continue;
			}
			unsigned long seh = 0;
			if (!safeStepPane(paneL, count, seh))
			{
				std::ostringstream oss;
				oss << "Left step crashed (SEH=0x" << std::hex << seh << ")";
				sendError(oss.str());
				paneL.destroy();
				continue;
			}
			if (!safeDrawAndSend(paneL, 0, seh))
			{
				sendError("Left draw crashed");
				continue;
			}
			if (paneR.active)
			{
				if (!safeStepPane(paneR, count, seh))
				{
					std::ostringstream oss;
					oss << "Right step crashed (SEH=0x" << std::hex << seh << ")";
					sendError(oss.str());
					paneR.destroy();
					continue;
				}
				if (!safeDrawAndSend(paneR, 1, seh))
				{
					sendError("Right draw crashed");
					continue;
				}
			}
		}
		else
		{
			sendError("Unknown command: " + cmd);
		}
	}

	paneL.destroy();
	paneR.destroy();
	return 0;
}
