// PlayForge v7-43: Runtime CPUID AVX2+FMA+TZCNT Auto-Dispatch Find Kernels (BroadPhase QuadTree + BoxShape DirectQuat SAT).
// Compiled ONLY with /arch:AVX2 (MSVC) or -mavx2 -mfma -mf16c -msse4.2 -mlzcnt -mbmi (GCC/Clang) in portable x86_64 builds,
// and invoked exclusively when PlayForgeCpuHasAvx2() returns true (zero SIGILL on pre-AVX2 CPUs).
#include <Jolt/Jolt.h>

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && (defined(_M_X64) || defined(__x86_64__))

#include <Jolt/Physics/Collision/BroadPhase/QuadTree.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseQuadTree.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/SortReverseAndStore.h>
#include <Jolt/Physics/Collision/ManifoldBetweenTwoFaces.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Physics/Body/BodyPair.h>
#include <Jolt/Geometry/AABox4.h>
#include <Jolt/Geometry/RayAABox.h>
#include <Jolt/AABBTree/TriangleCodec/TriangleCodecIndexed8BitPackSOA4Flags.h>
#include <Jolt/AABBTree/NodeCodec/NodeCodecQuadTreeHalfFloat.h>
#include <Jolt/Core/STLLocalAllocator.h>
#include <Jolt/Core/Profiler.h>

JPH_NAMESPACE_BEGIN

static inline void sQuadTreePerformanceWarning()
{
#ifdef JPH_ENABLE_ASSERTS
	static atomic<bool> triggered_report { false };
	bool expected = false;
	if (triggered_report.compare_exchange_strong(expected, true))
		Trace("QuadTree: Performance warning: Stack full!\n");
#endif
}

// Ericson §5.1.9 simultaneous closest points on unit-direction segments
static JPH_INLINE void sClosestPointsSegmentSegment(float inDot12, float inB1, float inB2, float inH1, float inH2, float &outS, float &outW)
{
	const float denom = 1.0f - inDot12 * inDot12;
	float s = 0.0f;
	if (denom > 1.0e-6f)
		s = Clamp((inDot12 * inB2 - inB1) / denom, -inH1, inH1);
	float w = inDot12 * s + inB2;
	if (w < -inH2)
	{
		w = -inH2;
		s = Clamp(inDot12 * w - inB1, -inH1, inH1);
	}
	else if (w > inH2)
	{
		w = inH2;
		s = Clamp(inDot12 * w - inB1, -inH1, inH1);
	}
	outS = s;
	outW = w;
}

#define PF_QT_FIND_PAIRS_FN QuadTree::FindCollidingPairsAvx2
#define PF_QT_FIND_ALL_ACTIVE_FN QuadTree::FindCollidingPairsAllActiveDynamicAvx2
#include <Jolt/Physics/Collision/BroadPhase/QuadTreeFindPairsImpl.inl>
#undef PF_QT_FIND_PAIRS_FN
#undef PF_QT_FIND_ALL_ACTIVE_FN

#define PF_BOX_DIRECT_QUAT_FN BoxShape::sCollideBoxVsBoxDirectQuatAvx2
#include <Jolt/Physics/Collision/Shape/BoxVsBoxDirectQuatImpl.inl>
#undef PF_BOX_DIRECT_QUAT_FN

#define PF_MESH_CAST_RAY_FN MeshShape::CastRayAvx2
#include <Jolt/Physics/Collision/Shape/MeshCastRayImpl.inl>
#undef PF_MESH_CAST_RAY_FN

JPH_NAMESPACE_END

#endif // defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && (defined(_M_X64) || defined(__x86_64__))
