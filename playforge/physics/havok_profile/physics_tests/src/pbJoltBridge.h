#pragma once

#include <Physics/pbWorld.h>

enum PbBenchEngine
{
	PB_ENGINE_HAVOK2025 = 0,
	PB_ENGINE_JOLT_FORGE = 1,
	PB_ENGINE_JOLT_STOCK = 2,
	PB_ENGINE_BULLET276 = 3,
	PB_ENGINE_COUNT = 4
};

#include <cstdint>

#ifndef PB_CDECL
#ifdef _WIN32
#define PB_CDECL __cdecl
#define PB_EXPORT __declspec(dllexport)
#else
#define PB_CDECL
#define PB_EXPORT __attribute__((visibility("default")))
#endif
#endif

extern "C"
{
	typedef pbWorld* (PB_CDECL *PbCreateJoltWorldFn)(int threadCount, const char* customName, const float* colorRgba);
	typedef void (PB_CDECL *PbDestroyJoltWorldFn)(pbWorld* pWorld);
	typedef void (PB_CDECL *PbSetJoltConfigFn)(int allowSleep, int stage4Flags);
	typedef void (PB_CDECL *PbSetJoltStageFlagsFn)(int stage4Flags, int stage5Flags, int stage6Flags);
	typedef void (PB_CDECL *PbSetJoltPerfProfileFn)(const char* profileName);
	typedef void (PB_CDECL *PbSetJoltSolverIterationsFn)(int velSteps, int posSteps);
	typedef uint32_t (PB_CDECL *PbGetJoltSleepingBodyCountFn)(pbWorld* pWorld);
	typedef uint32_t (PB_CDECL *PbApplyJoltExplosionFn)(pbWorld* pWorld, float cx, float cy, float cz, float radius, float strength, float upward);
	typedef uint32_t (PB_CDECL *PbGetJoltWorkerTidsFn)(pbWorld* pWorld, int32_t* outTids, uint32_t maxTids);
}
