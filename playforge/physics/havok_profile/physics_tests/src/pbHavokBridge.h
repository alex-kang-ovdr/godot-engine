#pragma once

#include <Physics/pbWorld.h>

// Original PhysicsTests benchmark headers use hkReal(...) as a float cast
#ifndef HK_BASE_TYPES_H
typedef float hkReal;
#endif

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
	typedef pbWorld* (PB_CDECL *PbCreateHavokWorldFn)(int threadCount);
	typedef void (PB_CDECL *PbDestroyHavokWorldFn)(pbWorld* pWorld);
	typedef void (PB_CDECL *PbSetHavokConfigFn)(int allowSleep);
	typedef void (PB_CDECL *PbSetHavokSolverIterationsFn)(int iters);
	typedef void (PB_CDECL *PbShutdownHavokGlobalFn)(void);
	typedef uint32_t (PB_CDECL *PbGetHavokSleepingBodyCountFn)(pbWorld* pWorld);
	typedef uint32_t (PB_CDECL *PbApplyHavokExplosionFn)(pbWorld* pWorld, float cx, float cy, float cz, float radius, float strength, float upward);
	typedef uint32_t (PB_CDECL *PbGetHavokWorkerTidsFn)(pbWorld* pWorld, int32_t* outTids, uint32_t maxTids);
}
