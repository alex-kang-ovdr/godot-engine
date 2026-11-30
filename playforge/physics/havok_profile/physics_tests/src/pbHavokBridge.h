#pragma once

#include <Physics/pbWorld.h>

// Original PhysicsTests benchmark headers use hkReal(...) as a float cast
#ifndef HK_BASE_TYPES_H
typedef float hkReal;
#endif

extern "C"
{
	typedef pbWorld* (__cdecl *PbCreateHavokWorldFn)(int threadCount);
	typedef void (__cdecl *PbDestroyHavokWorldFn)(pbWorld* pWorld);
	typedef void (__cdecl *PbSetHavokConfigFn)(int allowSleep);
	typedef void (__cdecl *PbShutdownHavokGlobalFn)(void);
}
