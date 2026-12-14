// PlayForge v7-35: Runtime CPUID AVX2+FMA Auto-Dispatch Kernels (x86_64 portable single binary).
// Clean-room MIT implementation. All structs here are layout-verified via static_assert in ContactConstraintManager.cpp.
#pragma once

#include <cstdint>
#include <cstdlib>

#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
#include <intrin.h>
#elif (defined(__x86_64__) || defined(__i386__)) && (defined(__GNUC__) || defined(__clang__))
#include <cpuid.h>
#endif

namespace JPH {

// Runtime CPUID + OSXSAVE/XCR0 detection for AVX2 + FMA.
// Safe to execute on ANY x86_64 CPU (uses zero AVX/AVX2 instructions).
// Set PLAYFORGE_JOLT_FORCE_SSE=1 in the environment to force the SSE2/SSE4.2 fallback path for testing.
inline bool PlayForgeDetectCpuAvx2Fma()
{
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && (defined(_M_X64) || defined(__x86_64__))
#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable: 4996)
#endif
	const char *force_sse = std::getenv("PLAYFORGE_JOLT_FORCE_SSE");
#if defined(_MSC_VER)
#pragma warning(pop)
#endif
	if (force_sse != nullptr && (force_sse[0] == '1' || force_sse[0] == 't' || force_sse[0] == 'T'))
		return false;

	uint32_t max_leaf = 0;
	uint32_t leaf1_ecx = 0;
	uint32_t leaf7_ebx = 0;
	uint64_t xcr0 = 0;

#if defined(_MSC_VER)
	int regs[4] = { 0, 0, 0, 0 };
	__cpuid(regs, 0);
	max_leaf = uint32_t(regs[0]);
	if (max_leaf < 7u)
		return false;
	__cpuid(regs, 1);
	leaf1_ecx = uint32_t(regs[2]);
	// Require OSXSAVE (bit 27), AVX (bit 28), FMA (bit 12), F16C (bit 29)
	constexpr uint32_t kNeedLeaf1 = (1u << 27) | (1u << 28) | (1u << 12) | (1u << 29);
	if ((leaf1_ecx & kNeedLeaf1) != kNeedLeaf1)
		return false;
	xcr0 = _xgetbv(0);
	if ((xcr0 & 0x6ull) != 0x6ull)
		return false;
	__cpuidex(regs, 7, 0);
	leaf7_ebx = uint32_t(regs[1]);
	// Require AVX2 (bit 5)
	return (leaf7_ebx & (1u << 5)) != 0u;
#elif defined(__GNUC__) || defined(__clang__)
	unsigned int eax = 0, ebx = 0, ecx = 0, edx = 0;
	if (!__get_cpuid(0, &eax, &ebx, &ecx, &edx))
		return false;
	max_leaf = eax;
	if (max_leaf < 7u)
		return false;
	if (!__get_cpuid(1, &eax, &ebx, &ecx, &edx))
		return false;
	leaf1_ecx = ecx;
	constexpr uint32_t kNeedLeaf1 = (1u << 27) | (1u << 28) | (1u << 12) | (1u << 29);
	if ((leaf1_ecx & kNeedLeaf1) != kNeedLeaf1)
		return false;
	unsigned int xcr_lo = 0, xcr_hi = 0;
	__asm__ __volatile__("xgetbv" : "=a"(xcr_lo), "=d"(xcr_hi) : "c"(0));
	xcr0 = (uint64_t(xcr_hi) << 32) | uint64_t(xcr_lo);
	if ((xcr0 & 0x6ull) != 0x6ull)
		return false;
	__cpuid_count(7, 0, eax, ebx, ecx, edx);
	leaf7_ebx = ebx;
	return (leaf7_ebx & (1u << 5)) != 0u;
#else
	return false;
#endif
#else
	return false;
#endif
}

inline bool PlayForgeCpuHasAvx2()
{
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && (defined(_M_X64) || defined(__x86_64__))
	static const bool s_has_avx2 = PlayForgeDetectCpuAvx2Fma();
	return s_has_avx2;
#else
	return false;
#endif
}

// Layout-identical POD mirrors of ContactConstraintManager::SolverBodyVel and 4-wide FP32 SIMD batches/points.
struct alignas(64) PlayForgeAvx2SolverBody
{
	alignas(16) float linVel[4];
	alignas(16) float angVel[4];
	float isoInvI;
	float maxInvI;
	uint32_t lastActiveStamp;
	uint8_t pad[20];
};
static_assert(sizeof(PlayForgeAvx2SolverBody) == 64, "PlayForgeAvx2SolverBody must be 64 bytes");

struct alignas(16) PlayForgeAvx2Point4Iso
{
	float effMassN[4];
	float biasN[4];
	float lambdaN[4];
	float effMassF1[4];
	float lambdaF1[4];
	float effMassF2[4];
	float lambdaF2[4];
	float r1xN_x[4], r1xN_y[4], r1xN_z[4];
	float r2xN_x[4], r2xN_y[4], r2xN_z[4];
	float r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
	float r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
	float r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
	float r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
};
static_assert(sizeof(PlayForgeAvx2Point4Iso) == 400, "PlayForgeAvx2Point4Iso must be 400 bytes");

// PlayForge v7-37: Compact 256B FP16 4-wide isotropic SoA contact point for MegaScale AVX2+F16C runtime auto-dispatch (-36% L1/L2/L3 traffic)
struct alignas(64) PlayForgeAvx2Point4IsoFp16
{
	float effMassN[4];
	float biasN[4];
	float lambdaN[4];
	float effMassF1[4];
	float lambdaF1[4];
	float effMassF2[4];
	float lambdaF2[4];
	uint16_t r1xN_x[4], r1xN_y[4], r1xN_z[4];
	uint16_t r2xN_x[4], r2xN_y[4], r2xN_z[4];
	uint16_t r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
	uint16_t r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
	uint16_t r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
	uint16_t r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
};
static_assert(sizeof(PlayForgeAvx2Point4IsoFp16) == 256, "PlayForgeAvx2Point4IsoFp16 must be 256 bytes (4 cache lines)");

struct alignas(16) PlayForgeAvx2Batch4Iso
{
	uint32_t bodyIdx1[4];
	uint32_t bodyIdx2[4];
	void *cachedPtBase[4];
	float nx[4], ny[4], nz[4];
	float t1x[4], t1y[4], t1z[4];
	float t2x[4], t2y[4], t2z[4];
	float invM1[4], invM2[4];
	float invI1[4], invI2[4];
	float mu[4];
	uint8_t laneNumPoints[4];
	uint8_t dynMask1;
	uint8_t dynMask2;
	uint8_t numPoints;
	uint8_t hasFriction;
	uint32_t firstPoint;
	uint32_t lastConvStamp;
	uint8_t dirtyLaneMask;
	uint8_t allZeroBias;
	uint8_t allPoseStatic;
	uint8_t allNoActiveBias;
};

struct alignas(16) PlayForgeAvx2Point4Gen
{
	float effMassN[4];
	float biasN[4];
	float lambdaN[4];
	float effMassF1[4];
	float lambdaF1[4];
	float effMassF2[4];
	float lambdaF2[4];
	float r1xN_x[4], r1xN_y[4], r1xN_z[4];
	float r2xN_x[4], r2xN_y[4], r2xN_z[4];
	float invI1_r1xN_x[4], invI1_r1xN_y[4], invI1_r1xN_z[4];
	float invI2_r2xN_x[4], invI2_r2xN_y[4], invI2_r2xN_z[4];
	float r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
	float r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
	float invI1_r1xT1_x[4], invI1_r1xT1_y[4], invI1_r1xT1_z[4];
	float invI2_r2xT1_x[4], invI2_r2xT1_y[4], invI2_r2xT1_z[4];
	float r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
	float r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
	float invI1_r1xT2_x[4], invI1_r1xT2_y[4], invI1_r1xT2_z[4];
	float invI2_r2xT2_x[4], invI2_r2xT2_y[4], invI2_r2xT2_z[4];
};
static_assert(sizeof(PlayForgeAvx2Point4Gen) == 688, "PlayForgeAvx2Point4Gen must be 688 bytes");

struct alignas(16) PlayForgeAvx2Batch4Gen
{
	uint32_t bodyIdx1[4];
	uint32_t bodyIdx2[4];
	void *cachedPtBase[4];
	float nx[4], ny[4], nz[4];
	float t1x[4], t1y[4], t1z[4];
	float t2x[4], t2y[4], t2z[4];
	float invM1[4], invM2[4];
	float invI1Scale[4], invI2Scale[4];
	float mu[4];
	uint8_t laneNumPoints[4];
	uint8_t dynMask1;
	uint8_t dynMask2;
	uint8_t numPoints;
	uint8_t hasFriction;
	uint32_t firstPoint;
};

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
using PlayForgeAvx2MaterializeFn = void (*)(const void *inCtx, PlayForgeAvx2Batch4Iso &ioBatch, PlayForgeAvx2Point4IsoFp16 *ioPts);

// F16C conversion helpers (invoked only when PlayForgeCpuHasAvx2() is true)
void PlayForgeAvx2Store4F16(const float in4[4], uint16_t out4[4]);
void PlayForgeAvx2Load4F16(const uint16_t in4[4], float out4[4]);
void PlayForgeAvx2WarmStartIso4Fp16(
	PlayForgeAvx2Batch4Iso &ioBatch,
	PlayForgeAvx2Point4IsoFp16 *ioPts,
	PlayForgeAvx2SolverBody *ioBodies,
	float inWarmStartImpulseRatio,
	bool inAnyNormal,
	bool inAnyFriction);

bool PlayForgeAvx2SolveIsoRangeFp16(
	PlayForgeAvx2Batch4Iso *ioBatches,
	PlayForgeAvx2Point4IsoFp16 *ioPts,
	uint32_t inBegin,
	uint32_t inEnd,
	bool inIsBodyDisjoint,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp,
	bool inAllowSkip,
	bool inPrefetch,
	PlayForgeAvx2MaterializeFn inMaterializeFn,
	const void *inMaterializeCtx);

// Contact batch velocity solver AVX2+FMA kernels (compiled with /arch:AVX2 or -mavx2 -mfma -mf16c in PlayForgeAvx2Kernels.cpp)
bool PlayForgeAvx2SolveIsoRange(
	PlayForgeAvx2Batch4Iso *ioBatches,
	PlayForgeAvx2Point4Iso *ioPts,
	uint32_t inBegin,
	uint32_t inEnd,
	bool inIsBodyDisjoint,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp,
	bool inAllowSkip,
	bool inPrefetch);

bool PlayForgeAvx2SolveGenRange(
	const PlayForgeAvx2Batch4Gen *inBatches,
	PlayForgeAvx2Point4Gen *ioPts,
	uint32_t inBegin,
	uint32_t inEnd,
	bool inIsBodyDisjoint,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp,
	bool inPrefetch);

// ConvexHullShape 8-wide AVX2+FMA SoA kernels
void PlayForgeAvx2ConvexHullSupportSoA(
	const float *inX, const float *inY, const float *inZ, uint32_t inPaddedCount,
	float inDx, float inDy, float inDz, float outXYZ[3]);

float PlayForgeAvx2ConvexHullMaxDotSoA(
	const float *inX, const float *inY, const float *inZ, uint32_t inPaddedCount,
	float inDx, float inDy, float inDz);

bool PlayForgeAvx2TriangleOutsideHullPlanesSoA(
	const float *inNX, const float *inNY, const float *inNZ, const float *inC, uint32_t inPaddedCount,
	const float inV0[3], const float inV1[3], const float inV2[3], float inMaxSep);

uint32_t PlayForgeAvx2FindMinPlaneDotSoA(
	const float *inNX, const float *inNY, const float *inNZ, uint32_t inNumPlanes, uint32_t inPaddedCount,
	float inDx, float inDy, float inDz);
#endif

} // namespace JPH
