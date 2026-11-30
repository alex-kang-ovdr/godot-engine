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

extern "C"
{
	typedef pbWorld* (__cdecl *PbCreateJoltWorldFn)(int threadCount, const char* customName, const float* colorRgba);
	typedef void (__cdecl *PbDestroyJoltWorldFn)(pbWorld* pWorld);
	typedef void (__cdecl *PbSetJoltConfigFn)(int allowSleep, int stage4Flags);
	typedef void (__cdecl *PbSetJoltStageFlagsFn)(int stage4Flags, int stage5Flags, int stage6Flags);
}
