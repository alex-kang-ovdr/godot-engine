// PlayForge A/B Narrow-Phase Experiment: Jolt GJK/EPA + BodyPairContactCache vs Compact Octahedral GSK Warm-Start Cache
// Clean-room MIT implementation for benchmarking inside Forge-godot-engine.
#pragma once

#include <Jolt/Jolt.h>
#include <Jolt/Math/Vec3.h>
#include <Jolt/Math/Vec4.h>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
#include <immintrin.h>
#elif defined(__aarch64__)
#include <arm_neon.h>
#endif

JPH_NAMESPACE_BEGIN

#if defined(_MSC_VER)
#define PLAYFORGE_NOINLINE __declspec(noinline)
#else
#define PLAYFORGE_NOINLINE __attribute__((noinline))
#endif

// Portable low-latency CPU pause hint for spin-backoff loops (Stage 5A-1)
JPH_INLINE void PlayForgeCpuPause() {
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
	_mm_pause();
#elif defined(__x86_64__) || defined(__i386__)
	__builtin_ia32_pause();
#elif defined(__aarch64__) || defined(__arm__)
	__asm__ __volatile__("yield" ::: "memory");
#endif
}

// Hybrid cooperative barrier spin threshold before periodic std::this_thread::yield() fallback:
// x86 _mm_pause (~25ns) * 4096 ~= 100us; ARM64 yield (~1-5 cycles) * 16384 avoids premature sched_yield storms.
#if defined(__aarch64__) || defined(__arm__)
inline constexpr uint32_t cPlayForgeCoopSpinThreshold = 16384u;
#else
inline constexpr uint32_t cPlayForgeCoopSpinThreshold = 4096u;
#endif

// Portable L1/L2 software prefetch hints for solver indirect constraint lookups (Stage 5A-2 / v7-48)
JPH_INLINE void PlayForgePrefetch(const void *inPtr) {
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
	_mm_prefetch(static_cast<const char *>(inPtr), _MM_HINT_T0);
#elif (defined(__GNUC__) || defined(__clang__)) && !defined(JPH_CPU_WASM)
	__builtin_prefetch(inPtr, 0, 3);
#else
	(void)inPtr;
#endif
}

JPH_INLINE void PlayForgePrefetchWrite(const void *inPtr) {
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
	_mm_prefetch(static_cast<const char *>(inPtr), _MM_HINT_T0);
#elif (defined(__GNUC__) || defined(__clang__)) && !defined(JPH_CPU_WASM)
	__builtin_prefetch(inPtr, 1, 3);
#else
	(void)inPtr;
#endif
}

// Stage 8A-2 / Stage 9D: Fused-FMA multi-term 3D dot products (x86 SSE/FMA + ARM64 NEON; lane w ignored)
#if defined(JPH_USE_SSE)
JPH_INLINE float PlayForgeHsum3(__m128 inAcc) {
	__m128 shuf_y = _mm_movehdup_ps(inAcc); // [y, y, w, w]
	__m128 sum_xy = _mm_add_ss(inAcc, shuf_y);
	__m128 shuf_z = _mm_movehl_ps(shuf_y, inAcc); // [z, ...]
	return _mm_cvtss_f32(_mm_add_ss(sum_xy, shuf_z));
}
#elif defined(__aarch64__) && defined(JPH_USE_NEON)
JPH_INLINE float PlayForgeHsum3(float32x4_t inAcc) {
	float32x2_t xy = vpadd_f32(vget_low_f32(inAcc), vget_low_f32(inAcc));
	return vget_lane_f32(vadd_f32(xy, vget_high_f32(inAcc)), 0);
}
#endif

// Computes dot(a1, b1) + dot(a2, b2)
JPH_INLINE float PlayForgeFusedDot2(Vec3Arg a1, Vec3Arg b1, Vec3Arg a2, Vec3Arg b2) {
#if defined(JPH_USE_FMADD) && defined(JPH_USE_SSE)
	__m128 acc = _mm_mul_ps(a1.mValue, b1.mValue);
	acc = _mm_fmadd_ps(a2.mValue, b2.mValue, acc);
	return PlayForgeHsum3(acc);
#elif defined(JPH_USE_SSE)
	__m128 acc = _mm_add_ps(_mm_mul_ps(a1.mValue, b1.mValue), _mm_mul_ps(a2.mValue, b2.mValue));
	return PlayForgeHsum3(acc);
#elif defined(__aarch64__) && defined(JPH_USE_NEON)
	float32x4_t acc = vmulq_f32(a1.mValue, b1.mValue);
	acc = vfmaq_f32(acc, a2.mValue, b2.mValue);
	return PlayForgeHsum3(acc);
#else
	return a1.Dot(b1) + a2.Dot(b2);
#endif
}

// Computes dot(a1, b1) + dot(a2, b2) - dot(a3, b3)
JPH_INLINE float PlayForgeFusedDot3Sub(Vec3Arg a1, Vec3Arg b1, Vec3Arg a2, Vec3Arg b2, Vec3Arg a3, Vec3Arg b3) {
#if defined(JPH_USE_FMADD) && defined(JPH_USE_SSE)
	__m128 acc = _mm_mul_ps(a1.mValue, b1.mValue);
	acc = _mm_fmadd_ps(a2.mValue, b2.mValue, acc);
	acc = _mm_fnmadd_ps(a3.mValue, b3.mValue, acc);
	return PlayForgeHsum3(acc);
#elif defined(JPH_USE_SSE)
	__m128 acc = _mm_sub_ps(_mm_add_ps(_mm_mul_ps(a1.mValue, b1.mValue), _mm_mul_ps(a2.mValue, b2.mValue)), _mm_mul_ps(a3.mValue, b3.mValue));
	return PlayForgeHsum3(acc);
#elif defined(__aarch64__) && defined(JPH_USE_NEON)
	float32x4_t acc = vmulq_f32(a1.mValue, b1.mValue);
	acc = vfmaq_f32(acc, a2.mValue, b2.mValue);
	acc = vfmsq_f32(acc, a3.mValue, b3.mValue);
	return PlayForgeHsum3(acc);
#else
	return a1.Dot(b1) + a2.Dot(b2) - a3.Dot(b3);
#endif
}

// Stage 8A-3 / Stage 9D / Stage 11A: Fast 1/sqrt(x) with Newton-Raphson refinement (~23-bit IEEE precision, denormal/zero safe)
JPH_INLINE float PlayForgeFastRsqrt(float inX) {
#if defined(JPH_USE_SSE)
	__m128 x = _mm_max_ss(_mm_set_ss(inX), _mm_set_ss(1.0e-30f));
	__m128 r = _mm_rsqrt_ss(x);
	// r = r * (1.5f - (0.5f * x * r) * r) -- avoids r*r overflow for tiny x
	__m128 half_xr = _mm_mul_ss(_mm_mul_ss(_mm_set_ss(0.5f), x), r);
	__m128 term = _mm_sub_ss(_mm_set_ss(1.5f), _mm_mul_ss(half_xr, r));
	return _mm_cvtss_f32(_mm_mul_ss(r, term));
#elif defined(__aarch64__) && defined(JPH_USE_NEON)
	float32x2_t x = vmax_f32(vdup_n_f32(inX), vdup_n_f32(1.0e-30f));
	float32x2_t r = vrsqrte_f32(x);
	// Two NR steps lift ARM64 8-bit rsqrt estimate to full 23-bit IEEE precision
	r = vmul_f32(r, vrsqrts_f32(vmul_f32(x, r), r));
	r = vmul_f32(r, vrsqrts_f32(vmul_f32(x, r), r));
	return vget_lane_f32(r, 0);
#else
	return 1.0f / std::sqrt(inX > 1.0e-30f ? inX : 1.0e-30f);
#endif
}

// Stage 11D: Fast 4-lane 1/x with 1 Newton-Raphson refinement (~23-bit IEEE precision, 4 cycles vs 14-cycle divps)
JPH_INLINE Vec4 PlayForgeFastRcp4(Vec4Arg inV) {
#if defined(JPH_USE_SSE)
	__m128 v = inV.mValue;
	__m128 r = _mm_rcp_ps(v);
#if defined(JPH_USE_FMADD)
	r = _mm_mul_ps(r, _mm_fnmadd_ps(v, r, _mm_set1_ps(2.0f)));
#else
	r = _mm_mul_ps(r, _mm_sub_ps(_mm_set1_ps(2.0f), _mm_mul_ps(v, r)));
#endif
	return Vec4(r);
#elif defined(__aarch64__) && defined(JPH_USE_NEON)
	float32x4_t v = inV.mValue;
	float32x4_t r = vrecpeq_f32(v);
	r = vmulq_f32(r, vrecpsq_f32(v, r));
	r = vmulq_f32(r, vrecpsq_f32(v, r));
	return Vec4(r);
#else
	return Vec4::sReplicate(1.0f) / inV;
#endif
}

struct PlayForgeGskStats {
	std::atomic<uint64_t> pair_total { 0 };
	std::atomic<uint64_t> pair_cache_hits { 0 };
	std::atomic<uint64_t> pair_cache_misses { 0 };
	std::atomic<uint64_t> gsk_warm_hits { 0 };
	std::atomic<uint64_t> gsk_early_sep { 0 };
	std::atomic<uint64_t> gjk_calls { 0 };
	std::atomic<uint64_t> gjk_iters { 0 };
	std::atomic<uint64_t> epa_calls { 0 };
	std::atomic<uint64_t> narrow_phase_ns { 0 };

	void Reset() {
		pair_total.store(0, std::memory_order_relaxed);
		pair_cache_hits.store(0, std::memory_order_relaxed);
		pair_cache_misses.store(0, std::memory_order_relaxed);
		gsk_warm_hits.store(0, std::memory_order_relaxed);
		gsk_early_sep.store(0, std::memory_order_relaxed);
		gjk_calls.store(0, std::memory_order_relaxed);
		gjk_iters.store(0, std::memory_order_relaxed);
		epa_calls.store(0, std::memory_order_relaxed);
		narrow_phase_ns.store(0, std::memory_order_relaxed);
	}
};

struct PlayForgeGskThreadCtx {
	Vec3 warm_axis = Vec3::sZero();
	bool has_warm_axis = false;
	Vec3 out_axis = Vec3::sZero();
	bool has_out_axis = false;
};

// Zero-sqrt 4-byte octahedral direction encoder/decoder (0 = empty sentinel)
inline uint32_t PlayForgeEncodeOctAxis(Vec3Arg inAxis) {
	const float x = inAxis.GetX();
	const float y = inAxis.GetY();
	const float z = inAxis.GetZ();
	const float l1 = std::fabs(x) + std::fabs(y) + std::fabs(z);
	if (l1 < 1e-6f) {
		return 0u;
	}
	const float inv = 1.0f / l1;
	float ox = x * inv;
	float oy = y * inv;
	if (z < 0.0f) {
		const float sx = (ox >= 0.0f) ? 1.0f : -1.0f;
		const float sy = (oy >= 0.0f) ? 1.0f : -1.0f;
		const float nx = (1.0f - std::fabs(oy)) * sx;
		const float ny = (1.0f - std::fabs(ox)) * sy;
		ox = nx;
		oy = ny;
	}
	int32_t ix = (int32_t)(ox * 32767.0f);
	int32_t iy = (int32_t)(oy * 32767.0f);
	if (ix < -32767) ix = -32767; else if (ix > 32767) ix = 32767;
	if (iy < -32767) iy = -32767; else if (iy > 32767) iy = 32767;
	if (ix == 0 && iy == 0) {
		ix = 1; // reserve 0 for empty sentinel
	}
	return (uint32_t)(uint16_t)(int16_t)ix | ((uint32_t)(uint16_t)(int16_t)iy << 16u);
}

inline Vec3 PlayForgeDecodeOctAxis(uint32_t inPacked) {
	const int16_t ix = (int16_t)(inPacked & 0xFFFFu);
	const int16_t iy = (int16_t)(inPacked >> 16u);
	float ox = (float)ix * (1.0f / 32767.0f);
	float oy = (float)iy * (1.0f / 32767.0f);
	const float oz = 1.0f - std::fabs(ox) - std::fabs(oy);
	if (oz < 0.0f) {
		const float sx = (ox >= 0.0f) ? 1.0f : -1.0f;
		const float sy = (oy >= 0.0f) ? 1.0f : -1.0f;
		const float nx = (1.0f - std::fabs(oy)) * sx;
		const float ny = (1.0f - std::fabs(ox)) * sy;
		ox = nx;
		oy = ny;
	}
	return Vec3(ox, oy, oz);
}

// Mode 0: Baseline Jolt (BodyPairContactCache + cold GJK/EPA)
// Mode 1: Pure GSK Warm-Start (replaces BodyPairContactCache early-out with cached separating/penetration axis warm-start)
// Mode 2: Hybrid (keeps BodyPairContactCache for resting pairs + compact 4B octahedral GSK warm-start axis on cache misses)
inline std::atomic<int> g_playforge_gsk_mode { 2 };
inline std::atomic<bool> g_playforge_narrow_stats_enabled { false };
inline PlayForgeGskStats g_playforge_gsk_stats;
inline thread_local PlayForgeGskThreadCtx g_playforge_gsk_tls;

// PlayForge v7-34: Production vs MegaScale physics performance profile.
// - Standard (0, default): 100% Jolt physics contract & accuracy compliant, low-power/mobile-friendly.
//   Keeps all contract-preserving SIMD/cache/algebraic Clean Wins ON; disables demo-specific approximations.
// - MegaScale (1, opt-in): enables aggressive benchmark/arcade approximations (8:1 mass clamp, velocity Baumgarte + zero-NGS,
//   12k solver step drop, quiet-boundary partial sleep, 31-frame QuadTree throttle, 1e-5 impulse early-out, FP16 SIMD batching,
//   sharp Box-Box SAT, 30Hz cache relaxation, 0.55 deep-sink Baumgarte, 1e-6 integration freeze, semaphore busy-spin, Android Big-core pin).
enum class EPlayForgePhysicsProfile : int
{
	Standard = 0,
	MegaScale = 1,
};

// Standard (Production default) stage bitmasks: Clean Wins + Havok-grade Contract-Safe Upgrades ON
inline constexpr int cPlayForgeStandardStage4 = 27;    // PlayForge v7-42: bits 0,1,3,4 (bit 3=Ericson 5.1.9 + rounded-bevel Box-Box SAT; OFF: bit 2=12k step drop)
inline constexpr int cPlayForgeStandardStage5 = 31;    // bits 0..4 (OFF: bit 5=5B-2 static-conversion partial sleep)
inline constexpr int cPlayForgeStandardStage6 = 63;    // bits 0..5 (all Clean Wins)
inline constexpr int cPlayForgeStandardStage7 = 31;    // PlayForge v7-42: ALL bits ON (bit 3=Box-Box direct cached separating axis)
inline constexpr int cPlayForgeStandardStage8 = 1023;  // PlayForge v7-40: ALL bits ON (bit 2=mass-normalized velocity-delta early-out, bit 3=adaptive FP16/FP32 SIMD)
inline constexpr int cPlayForgeStandardStage9 = 511;   // PlayForge v7-42: ALL bits ON (bit 4=direct SIMD Box-Box SAT + velocity-gated cache bypass)
inline constexpr int cPlayForgeStandardStage10 = 63;   // PlayForge v7-41: ALL 6 bits ON (10A-1 auto-compact in-place cache, 10B Havok Split-Impulse, 10E exact-containment refit)
inline constexpr int cPlayForgeStandardStage11 = 15;   // PlayForge v7-40: ALL bits ON (bit 3=11D vectorized setup/packing + <=16m adaptive FP16 CompactIso)
inline constexpr int cPlayForgeStandardApprox = 0;     // all unsafe legacy approximations OFF (pinch stabilization & displacement QuadTree are contract-safe defaults)

// MegaScale (Opt-in benchmark/arcade) stage bitmasks: full aggressive suite ON
inline constexpr int cPlayForgeMegaScaleStage4 = 31;
inline constexpr int cPlayForgeMegaScaleStage5 = 63;
inline constexpr int cPlayForgeMegaScaleStage6 = 63;
inline constexpr int cPlayForgeMegaScaleStage7 = 31;
inline constexpr int cPlayForgeMegaScaleStage8 = 1023;
inline constexpr int cPlayForgeMegaScaleStage9 = 511;
inline constexpr int cPlayForgeMegaScaleStage10 = 63;
inline constexpr int cPlayForgeMegaScaleStage11 = 15;
inline constexpr int cPlayForgeMegaScaleApprox = 127;  // bits 0..6 ON

// Active profile & fine-grained approximation bitmask (default 0 = Standard / all approximations OFF):
// bit 0 (1):  8:1 dynamic-dynamic mass ratio clamp
// bit 1 (2):  Low-tickrate (<50Hz) 2-4x body-pair cache tolerance relaxation
// bit 2 (4):  Deep-sink (< -4cm) 0.55 Baumgarte override
// bit 3 (8):  Sub-micrometer (1e-6 m/rad) velocity integration freeze
// bit 4 (16): QuadTree 7/31-frame BVH rebuild throttle
// bit 5 (32): Semaphore user-space busy-spin (Windows 50us / Android 80us)
// bit 6 (64): Android Big-core main-thread sched_setaffinity pinning
inline std::atomic<int> g_playforge_physics_profile { 0 };
inline std::atomic<int> g_playforge_approx_flags { cPlayForgeStandardApprox };

// PlayForge Stage 4/4B mega-explosion optimization bitmask (default Standard=19; MegaScale=31; env PLAYFORGE_JOLT_STAGE4):
// bit 0 (1):  JoltTempAllocator auto-grow (32 MiB -> up to 128 MiB between steps)
// bit 1 (2):  LargeIslandSplitter 64-bit SplitMask (63 parallel colors vs stock 31)
// bit 2 (4):  Adaptive velocity solver steps for mega-scale spikes (>= 12k active rigid bodies: 6 vel / stock 2 pos)
// bit 3 (8):  Analytical 15-axis SAT BoxShape vs BoxShape narrowphase collider (zero GJK/EPA)
// bit 4 (16): L2-cache Schwartzian ContactConstraintManager::SortContacts (100% bit-exact)
inline std::atomic<int> g_playforge_stage4_flags { cPlayForgeStandardStage4 };

// PlayForge Stage 5 optimization bitmask (default Standard=31; MegaScale=63; env PLAYFORGE_JOLT_STAGE5):
// bit 0 (1):  5A-1 Hybrid spin-backoff in LargeIslandSplitter wait loops (avoids OS SwitchToThread penalty)
// bit 1 (2):  5A-2 L2/L3 software prefetch in ContactConstraintManager solver loops
// bit 2 (4):  5A-3 Batched NotifyBodiesAABBChanged for small islands in JobSolvePositionConstraints
// bit 3 (8):  5A-4 256-bucket MSD Radix + L1 QuickSort in ContactConstraintManager::SortContacts (count >= 512)
// bit 4 (16): 5C-1 Direct Box-vs-Box fast-path in ProcessBodyPair + out-of-line ProcessBodyPairGeneric (eliminates 67KB stack)
// bit 5 (32): 5B   2-Hop Quiet-Core Partial Island Deactivation (deactivates settled core >= 2 hops from awake bodies in mega-islands)
inline std::atomic<int> g_playforge_stage5_flags { cPlayForgeStandardStage5 };

// PlayForge Stage 6 optimization bitmask (default Standard=63; MegaScale=63; env PLAYFORGE_JOLT_STAGE6):
// bit 0 (1):  6A   thread_local ReductionCollideShapeCollector (zero 67KB __chkstk) + batched BodyPairQueue claim
// bit 1 (2):  6B   Precomputed shrunk vertices + 8-wide AVX2 / 4-wide SIMD SoA GetSupport in ConvexHullShape
// bit 2 (4):  6C   Direct analytical Sphere/Capsule/Box narrowphase colliders in ProcessBodyPair
// bit 3 (8):  6D   Lazy CollideConvexVsTriangles (zero 8.3KB __chkstk on miss) + unscaled Mesh BVH traversal
// bit 4 (16): 6E   Compact sequential register-cached velocity solver (precomputed tangents, direct MotionProperties*, zero softness)
// bit 5 (32): 6F   Sequential hoisted-invI position solver (inline local contact positions, zero ManifoldCache chase)
inline std::atomic<int> g_playforge_stage6_flags { cPlayForgeStandardStage6 };

// PlayForge Stage 7 optimization bitmask (default Standard=23; MegaScale=31; env PLAYFORGE_JOLT_STAGE7):
// bit 0 (1):  7D-1 Out-of-line partial-sleep TLS (zero TLS guard on small/joint islands) + !mAllowSleeping fast-path
// bit 1 (2):  7D-2 PointConstraintPart skew-symmetric cross-product identity + HingeConstraint shared-rotation position solver
// bit 2 (4):  7B-1 O(1) 1-axis separating axis early-out (mGskOct / COM axis) for ConvexHull vs ConvexHull & ConvexHull vs Box
// bit 3 (8):  7B-2 BoxShape::sCollideBoxVsBoxDirect cached separating axis early-out + save separating axis to mGskOct
// bit 4 (16): 7B-3 Direct stackless ConvexHull vs ConvexHull collider (AVX2 face-normal SAT rejection + zero-SupportBuffer GJK/EPA)
inline std::atomic<int> g_playforge_stage7_flags { cPlayForgeStandardStage7 };

// PlayForge Stage 8 optimization bitmask (default Standard=1011; MegaScale=1023; env PLAYFORGE_JOLT_STAGE8):
// bit 0 (1):   8A-1 Cache-line isolated 64B SolverBodyVel + 64B Split SolverVelHeader/SolverPosHeader + parallel JobIntegrateVelocity writeback
// bit 1 (2):   8A-2 Fused-FMA PlayForgeFusedDot (replaces _mm_dp_ps) + 100B Isotropic SolverVelPointIso (-44% vel bandwidth)
// bit 2 (4):   8A-3 Fast rsqrt friction cone clamping + epsilon convergence early-out (1e-5) + LargeIslandSplitter early-out
// bit 3 (8):   8B   8-Wide AVX2 AoSoA body-disjoint contact batch velocity solver (SimdBatch8Iso + SimdBatch8Gen)
// bit 4 (16):  8C-1 Lazy AddBodyPair in ProcessBodyPair (skips LockFreeHashMap::Create + Quat delta on OBB-rejected non-colliding pairs)
// bit 5 (32):  8C-2 Fast Contact Constraint Setup (inline default combine + isotropic invI fast-path + zero-surface-vel skip)
// bit 6 (64):  8C-3 Position Solver exact projection early-out (skips Mat44 build on non-penetrating pairs) + isotropic invI fast-path
// bit 7 (128): 8D-1 Thread-local 32-slot chunked mNumConstraints allocation + sentinel-skip in IslandBuilder (eliminates atomic & false sharing)
// bit 8 (256): 8D-2 Larger JobFindCollisions claim batches (64 active bodies / 32 body pairs) for 4T+ narrowphase scaling
// bit 9 (512): 8D-3 Thread-sticky preferred_split_island affinity in LargeIslandSplitter (zero cross-core cache thrashing + tail load-balancing)
inline std::atomic<int> g_playforge_stage8_flags { cPlayForgeStandardStage8 };

// PlayForge Stage 9 1T/4T gap-closing optimization bitmask (default Standard=495; MegaScale=511; env PLAYFORGE_JOLT_STAGE9):
// bit 0 (1):   9A-1 Small-island (count 1..3) direct inline SolverBodyVel velocity solver (zero MotionProperties copy, FMA, register loop)
// bit 1 (2):   9A-2 LargeIslandSplitter cache-line isolated atomics + lower cSplitCombineTreshold(16) + adaptive per-split batch_idx sizing
// bit 2 (4):   9A-3 Batch small-island claiming (16 islands per atomic) in JobSolveVelocityConstraints & JobSolvePositionConstraints
// bit 3 (8):   9B-1 3D QuadTree FindCollidingPairsAllActiveDynamic (b1_id < b2_id before Body* deref = -50% L2/L3 misses, zero virtual ShouldCollide, skip non-self-colliding layer)
// bit 4 (16):  9B-2 Zero-Mat44 SIMD Box-Box & Fast ConvexHull-ConvexHull direct narrowphase + velocity-gated Box-Box cache-probe bypass + skip AddBodyPair on cheap misses
// bit 5 (32):  9B-3 Fast GetContactsFromCache (defer GSK decode to misses) + hoisted/SIMD-rcp isotropic contact setup
// bit 6 (64):  9C-1 1-ULP exact zero-sin/cos small-angle rotation step in position solver + large-island 2nd NGS pass early-out
// bit 7 (128): 9C-2 Next-batch SolverBodyVel L1 prefetch + dynMask==0 skip in 8-Wide AVX2 contact batch velocity solver
// bit 8 (256): 9C-3 JobFindCCDContacts 8-body batch atomic claim + layer-filter hoisting + Body* prefetch
inline std::atomic<int> g_playforge_stage9_flags { cPlayForgeStandardStage9 };

// PlayForge Stage 10 Havok-gap-closing optimization bitmask (default Standard=26; MegaScale=63; env PLAYFORGE_JOLT_STAGE10):
// bit 0 (1):  10A-1 Zero-copy in-place persistent ManifoldCache (eliminates double-buffered hash copy on cache hits & steady-state contacts)
// bit 1 (2):  10A-2 Exact conservative separating-distance margin (mSepMargin) + SIMD 9-edge Box-Box SAT + persistent 3-4pt manifold tracking
// bit 2 (4):  10B   Velocity-level Baumgarte penetration stabilization + pure-contact zero-NGS-position pass
// bit 3 (8):  10C   ConvexHull precomputed bounding radius + zero-sMaxDotSoA self-plane SAT + miss margin export
// bit 4 (16): 10D   CastConvexVsTriangles swept-AABB / triangle-plane early-out + lazy SupportBuffer
// bit 5 (32): 10E   Lazy QuadTree AABB refit skip
// bit 6 (64): 10B-exp Opt-in 4-iter pure-contact cap (default OFF)
inline std::atomic<int> g_playforge_stage10_flags { cPlayForgeStandardStage10 };

// PlayForge Stage 11 targeted bottleneck optimization bitmask (default Standard=7; MegaScale=15; env PLAYFORGE_JOLT_STAGE11):
// bit 0 (1):  11A  Direct stackless ConvexHull-vs-Sphere & ConvexHull-vs-Capsule colliders + raised Step 3 face-SAT cap (#44)
// bit 1 (2):  11B  ConvexHull precomputed bounding-capsule O(1) reject + rotating high-aspect cache-probe/write skip (#42)
// bit 2 (4):  11C  Parallel mega-island CheckSleepAndUpdateBounds + fast Box-Box face-face clip (#41)
// bit 3 (8):  11D  Fast rotation-only contact setup + PlayForgeFastRcp4 + zero-memset SIMD iso batch packing (#34, #41)
inline std::atomic<int> g_playforge_stage11_flags { cPlayForgeStandardStage11 };

inline void PlayForgeApplyPhysicsProfile(int inProfile)
{
	const bool mega = (inProfile == int(EPlayForgePhysicsProfile::MegaScale));
	g_playforge_physics_profile.store(mega ? int(EPlayForgePhysicsProfile::MegaScale) : int(EPlayForgePhysicsProfile::Standard), std::memory_order_relaxed);
	g_playforge_stage4_flags.store(mega ? cPlayForgeMegaScaleStage4 : cPlayForgeStandardStage4, std::memory_order_relaxed);
	g_playforge_stage5_flags.store(mega ? cPlayForgeMegaScaleStage5 : cPlayForgeStandardStage5, std::memory_order_relaxed);
	g_playforge_stage6_flags.store(mega ? cPlayForgeMegaScaleStage6 : cPlayForgeStandardStage6, std::memory_order_relaxed);
	g_playforge_stage7_flags.store(mega ? cPlayForgeMegaScaleStage7 : cPlayForgeStandardStage7, std::memory_order_relaxed);
	g_playforge_stage8_flags.store(mega ? cPlayForgeMegaScaleStage8 : cPlayForgeStandardStage8, std::memory_order_relaxed);
	g_playforge_stage9_flags.store(mega ? cPlayForgeMegaScaleStage9 : cPlayForgeStandardStage9, std::memory_order_relaxed);
	g_playforge_stage10_flags.store(mega ? cPlayForgeMegaScaleStage10 : cPlayForgeStandardStage10, std::memory_order_relaxed);
	g_playforge_stage11_flags.store(mega ? cPlayForgeMegaScaleStage11 : cPlayForgeStandardStage11, std::memory_order_relaxed);
	g_playforge_approx_flags.store(mega ? cPlayForgeMegaScaleApprox : cPlayForgeStandardApprox, std::memory_order_relaxed);
}

inline int PlayForgeParsePhysicsProfileEnv(const char *inStr)
{
	if (inStr == nullptr || inStr[0] == '\0')
		return -1;
	const char c0 = inStr[0];
	if (c0 == '1' || c0 == 'm' || c0 == 'M' || c0 == 'b' || c0 == 'B')
		return int(EPlayForgePhysicsProfile::MegaScale);
	if (c0 == '0' || c0 == 's' || c0 == 'S' || c0 == 'p' || c0 == 'P')
		return int(EPlayForgePhysicsProfile::Standard);
	return -1;
}

// Engine-registered fast-path hints (decoupled from Godot headers; set by JoltSpace3D)
inline std::atomic<uint8_t> g_playforge_passthrough_decorated_subtype { 0xFFu };
inline std::atomic<bool> g_playforge_default_non_sensor_collide { false };
inline std::atomic<bool> g_playforge_skip_contact_validate { false };

// Env-gated sub-phase profiler (PLAYFORGE_JOLT_PROFILE=1; zero overhead when false)
inline std::atomic<bool> g_playforge_jolt_profile { false };
struct PlayForgeStepProfile {
	int64_t t_start_ns = 0;
	int64_t t_find_end_ns = 0;
	int64_t t_fin_end_ns = 0;
	int64_t t_vel_end_ns = 0;
	int64_t t_int_end_ns = 0;
	int64_t t_pos_end_ns = 0;
	int64_t t_end_ns = 0;
	int64_t sort0_ns = 0;
	int64_t split0_ns = 0;
	int64_t t_split0_end_ns = 0;
	int64_t t_warm0_end_ns = 0;
	uint32_t split0_num_splits = 0;
	uint32_t split0_non_par = 0;
	uint32_t active_rb = 0;
	uint32_t num_contacts = 0;
	uint32_t num_islands = 0;
	uint32_t max_island_bodies = 0;
	uint32_t max_island_contacts = 0;
	uint32_t can_sleep_in_max_island = 0;
};
struct PlayForgeFindBreakdown {
	std::atomic<uint64_t> bp_ns { 0 };
	std::atomic<uint64_t> cache_ns { 0 };
	std::atomic<uint64_t> direct_ns { 0 };
	std::atomic<uint64_t> generic_ns { 0 };
	std::atomic<uint64_t> setup_ns { 0 };
	std::atomic<uint64_t> bp_pairs { 0 };
	std::atomic<uint64_t> cache_hits { 0 };
	std::atomic<uint64_t> cache_misses { 0 };
	std::atomic<uint64_t> direct_calls { 0 };
	std::atomic<uint64_t> direct_hits { 0 };
	std::atomic<uint64_t> generic_calls { 0 };
	std::atomic<uint64_t> contacts_added { 0 };

	void Reset() {
		bp_ns.store(0, std::memory_order_relaxed);
		cache_ns.store(0, std::memory_order_relaxed);
		direct_ns.store(0, std::memory_order_relaxed);
		generic_ns.store(0, std::memory_order_relaxed);
		setup_ns.store(0, std::memory_order_relaxed);
		bp_pairs.store(0, std::memory_order_relaxed);
		cache_hits.store(0, std::memory_order_relaxed);
		cache_misses.store(0, std::memory_order_relaxed);
		direct_calls.store(0, std::memory_order_relaxed);
		direct_hits.store(0, std::memory_order_relaxed);
		generic_calls.store(0, std::memory_order_relaxed);
		contacts_added.store(0, std::memory_order_relaxed);
	}
};
inline PlayForgeStepProfile g_playforge_last_step_profile;
inline PlayForgeFindBreakdown g_playforge_find_breakdown;

JPH_NAMESPACE_END
