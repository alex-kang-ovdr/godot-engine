// PlayForge v7-35: Isolated AVX2+FMA kernel translation unit for runtime CPUID auto-dispatch.
// Compiled ONLY with /arch:AVX2 (MSVC) or -mavx2 -mfma (GCC/Clang); never invoked unless PlayForgeCpuHasAvx2() is true.
#include "PlayForgeAvx2Kernels.h"

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && (defined(_M_X64) || defined(__x86_64__))

#include <algorithm>
#include <cfloat>
#include <immintrin.h>
#if defined(_MSC_VER)
#include <intrin.h>
#endif

namespace JPH {
namespace {

inline uint32_t Ctz32(uint32_t inMask)
{
#if defined(_MSC_VER)
	unsigned long idx = 0;
	_BitScanForward(&idx, inMask);
	return uint32_t(idx);
#else
	return uint32_t(__builtin_ctz(inMask));
#endif
}

inline void PrefetchT0(const void *inPtr)
{
	_mm_prefetch(static_cast<const char *>(inPtr), _MM_HINT_T0);
}

inline void PrefetchWriteT0(const void *inPtr)
{
#if defined(_MSC_VER)
	_m_prefetchw(const_cast<void *>(inPtr));
#else
	__builtin_prefetch(inPtr, 1, 3);
#endif
}

inline __m256 Load8(const float *inLo4, const float *inHi4)
{
	return _mm256_insertf128_ps(_mm256_castps128_ps256(_mm_loadu_ps(inLo4)), _mm_loadu_ps(inHi4), 1);
}

inline __m128 LoadArm4(const float *inPtr)
{
	return _mm_loadu_ps(inPtr);
}

inline __m128 LoadArm4(const uint16_t *inPtr)
{
	return _mm_cvtph_ps(_mm_loadl_epi64(reinterpret_cast<const __m128i *>(inPtr)));
}

inline __m256 LoadArm8(const float *inLo4, const float *inHi4)
{
	return Load8(inLo4, inHi4);
}

inline __m256 LoadArm8(const uint16_t *inLo4, const uint16_t *inHi4)
{
	const __m128i lo = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(inLo4));
	const __m128i hi = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(inHi4));
	return _mm256_cvtph_ps(_mm_unpacklo_epi64(lo, hi));
}

inline void Store8(float *outLo4, float *outHi4, __m256 inV)
{
	_mm_storeu_ps(outLo4, _mm256_castps256_ps128(inV));
	_mm_storeu_ps(outHi4, _mm256_extractf128_ps(inV, 1));
}

inline __m128 Abs4(__m128 inV)
{
	return _mm_and_ps(inV, _mm_castsi128_ps(_mm_set1_epi32(0x7FFFFFFF)));
}

inline __m256 Abs8(__m256 inV)
{
	return _mm256_and_ps(inV, _mm256_castsi256_ps(_mm256_set1_epi32(0x7FFFFFFF)));
}

inline float HMax4(__m128 inV)
{
	const __m128 m1 = _mm_max_ps(inV, _mm_movehl_ps(inV, inV));
	const __m128 m2 = _mm_max_ss(m1, _mm_shuffle_ps(m1, m1, 1));
	return _mm_cvtss_f32(m2);
}

inline void Gather4(
	const PlayForgeAvx2SolverBody *inBodies,
	const uint32_t inIdx[4],
	__m128 &outVx, __m128 &outVy, __m128 &outVz,
	__m128 &outWx, __m128 &outWy, __m128 &outWz)
{
	const auto &b0 = inBodies[inIdx[0]];
	const auto &b1 = inBodies[inIdx[1]];
	const auto &b2 = inBodies[inIdx[2]];
	const auto &b3 = inBodies[inIdx[3]];

	__m128 v0 = _mm_load_ps(b0.linVel);
	__m128 v1 = _mm_load_ps(b1.linVel);
	__m128 v2 = _mm_load_ps(b2.linVel);
	__m128 v3 = _mm_load_ps(b3.linVel);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	outVx = v0; outVy = v1; outVz = v2;

	__m128 w0 = _mm_load_ps(b0.angVel);
	__m128 w1 = _mm_load_ps(b1.angVel);
	__m128 w2 = _mm_load_ps(b2.angVel);
	__m128 w3 = _mm_load_ps(b3.angVel);
	_MM_TRANSPOSE4_PS(w0, w1, w2, w3);
	outWx = w0; outWy = w1; outWz = w2;
}

inline void Scatter4(
	PlayForgeAvx2SolverBody *ioBodies,
	const uint32_t inIdx[4],
	uint8_t inDynMask,
	__m128 inVx, __m128 inVy, __m128 inVz,
	__m128 inWx, __m128 inWy, __m128 inWz)
{
	if (inDynMask == 0)
		return;
	__m128 v0 = inVx, v1 = inVy, v2 = inVz, v3 = inVz;
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	__m128 w0 = inWx, w1 = inWy, w2 = inWz, w3 = inWz;
	_MM_TRANSPOSE4_PS(w0, w1, w2, w3);

	if (inDynMask == 0x0Fu)
	{
		_mm_store_ps(ioBodies[inIdx[0]].linVel, v0); _mm_store_ps(ioBodies[inIdx[0]].angVel, w0);
		_mm_store_ps(ioBodies[inIdx[1]].linVel, v1); _mm_store_ps(ioBodies[inIdx[1]].angVel, w1);
		_mm_store_ps(ioBodies[inIdx[2]].linVel, v2); _mm_store_ps(ioBodies[inIdx[2]].angVel, w2);
		_mm_store_ps(ioBodies[inIdx[3]].linVel, v3); _mm_store_ps(ioBodies[inIdx[3]].angVel, w3);
	}
	else
	{
		if (inDynMask & 0x01u) { _mm_store_ps(ioBodies[inIdx[0]].linVel, v0); _mm_store_ps(ioBodies[inIdx[0]].angVel, w0); }
		if (inDynMask & 0x02u) { _mm_store_ps(ioBodies[inIdx[1]].linVel, v1); _mm_store_ps(ioBodies[inIdx[1]].angVel, w1); }
		if (inDynMask & 0x04u) { _mm_store_ps(ioBodies[inIdx[2]].linVel, v2); _mm_store_ps(ioBodies[inIdx[2]].angVel, w2); }
		if (inDynMask & 0x08u) { _mm_store_ps(ioBodies[inIdx[3]].linVel, v3); _mm_store_ps(ioBodies[inIdx[3]].angVel, w3); }
	}
}

inline void Gather8(
	const PlayForgeAvx2SolverBody *inBodies,
	const uint32_t inIdxA[4], uint8_t inMaskA,
	const uint32_t inIdxB[4], uint8_t inMaskB,
	__m256 &outVx, __m256 &outVy, __m256 &outVz,
	__m256 &outWx, __m256 &outWy, __m256 &outWz)
{
	__m128 vxA, vyA, vzA, wxA, wyA, wzA;
	__m128 vxB, vyB, vzB, wxB, wyB, wzB;
	if (inMaskA != 0)
		Gather4(inBodies, inIdxA, vxA, vyA, vzA, wxA, wyA, wzA);
	else
		vxA = vyA = vzA = wxA = wyA = wzA = _mm_setzero_ps();
	if (inMaskB != 0)
		Gather4(inBodies, inIdxB, vxB, vyB, vzB, wxB, wyB, wzB);
	else
		vxB = vyB = vzB = wxB = wyB = wzB = _mm_setzero_ps();

	outVx = _mm256_insertf128_ps(_mm256_castps128_ps256(vxA), vxB, 1);
	outVy = _mm256_insertf128_ps(_mm256_castps128_ps256(vyA), vyB, 1);
	outVz = _mm256_insertf128_ps(_mm256_castps128_ps256(vzA), vzB, 1);
	outWx = _mm256_insertf128_ps(_mm256_castps128_ps256(wxA), wxB, 1);
	outWy = _mm256_insertf128_ps(_mm256_castps128_ps256(wyA), wyB, 1);
	outWz = _mm256_insertf128_ps(_mm256_castps128_ps256(wzA), wzB, 1);
}

inline bool CanSkipIso(const PlayForgeAvx2Batch4Iso &inBatch, const PlayForgeAvx2SolverBody *inBodies, bool inAllowSkip)
{
	if (!inAllowSkip || inBatch.lastConvStamp == 0u)
		return false;
	const uint32_t conv = inBatch.lastConvStamp;
	uint32_t max_st = std::max(
		std::max(inBodies[inBatch.bodyIdx1[0]].lastActiveStamp, inBodies[inBatch.bodyIdx1[1]].lastActiveStamp),
		std::max(inBodies[inBatch.bodyIdx1[2]].lastActiveStamp, inBodies[inBatch.bodyIdx1[3]].lastActiveStamp));
	if (inBatch.dynMask2 != 0u)
	{
		const uint32_t max_st2 = std::max(
			std::max(inBodies[inBatch.bodyIdx2[0]].lastActiveStamp, inBodies[inBatch.bodyIdx2[1]].lastActiveStamp),
			std::max(inBodies[inBatch.bodyIdx2[2]].lastActiveStamp, inBodies[inBatch.bodyIdx2[3]].lastActiveStamp));
		max_st = std::max(max_st, max_st2);
	}
	return max_st <= conv;
}

inline void MarkActiveStamps4(PlayForgeAvx2SolverBody *ioBodies, const uint32_t inIdx[4], uint32_t inMask, uint32_t inStamp)
{
	if (inMask & 0x01u) ioBodies[inIdx[0]].lastActiveStamp = inStamp;
	if (inMask & 0x02u) ioBodies[inIdx[1]].lastActiveStamp = inStamp;
	if (inMask & 0x04u) ioBodies[inIdx[2]].lastActiveStamp = inStamp;
	if (inMask & 0x08u) ioBodies[inIdx[3]].lastActiveStamp = inStamp;
}

inline void ClampFriction4(__m128 &ioL1, __m128 &ioL2, __m128 inMu, __m128 inLambdaN, bool inUseEps)
{
	const __m128 sq = _mm_fmadd_ps(ioL1, ioL1, _mm_mul_ps(ioL2, ioL2));
	const __m128 max_f = _mm_mul_ps(inMu, inLambdaN);
	const __m128 max_f_sq = _mm_mul_ps(max_f, max_f);
	const __m128 clamp_mask = _mm_cmpgt_ps(sq, max_f_sq);
	if (_mm_movemask_ps(clamp_mask) != 0)
	{
		const __m128 safe_sq = _mm_max_ps(sq, _mm_set1_ps(1.0e-30f));
		__m128 scale;
		if (inUseEps)
		{
			__m128 r = _mm_rsqrt_ps(safe_sq);
			const __m128 half_xr = _mm_mul_ps(_mm_mul_ps(_mm_set1_ps(0.5f), safe_sq), r);
			r = _mm_mul_ps(r, _mm_fnmadd_ps(half_xr, r, _mm_set1_ps(1.5f)));
			scale = _mm_mul_ps(max_f, r);
		}
		else
		{
			scale = _mm_div_ps(max_f, _mm_sqrt_ps(safe_sq));
		}
		ioL1 = _mm_blendv_ps(ioL1, _mm_mul_ps(ioL1, scale), clamp_mask);
		ioL2 = _mm_blendv_ps(ioL2, _mm_mul_ps(ioL2, scale), clamp_mask);
	}
}

inline void ClampFriction8(__m256 &ioL1, __m256 &ioL2, __m256 inMu, __m256 inLambdaN, bool inUseEps)
{
	const __m256 sq = _mm256_fmadd_ps(ioL1, ioL1, _mm256_mul_ps(ioL2, ioL2));
	const __m256 max_f = _mm256_mul_ps(inMu, inLambdaN);
	const __m256 max_f_sq = _mm256_mul_ps(max_f, max_f);
	const __m256 clamp_mask = _mm256_cmp_ps(sq, max_f_sq, _CMP_GT_OQ);
	if (_mm256_movemask_ps(clamp_mask) != 0)
	{
		const __m256 safe_sq = _mm256_max_ps(sq, _mm256_set1_ps(1.0e-30f));
		__m256 scale;
		if (inUseEps)
		{
			__m256 r = _mm256_rsqrt_ps(safe_sq);
			const __m256 half_xr = _mm256_mul_ps(_mm256_mul_ps(_mm256_set1_ps(0.5f), safe_sq), r);
			r = _mm256_mul_ps(r, _mm256_fnmadd_ps(half_xr, r, _mm256_set1_ps(1.5f)));
			scale = _mm256_mul_ps(max_f, r);
		}
		else
		{
			scale = _mm256_div_ps(max_f, _mm256_sqrt_ps(safe_sq));
		}
		ioL1 = _mm256_blendv_ps(ioL1, _mm256_mul_ps(ioL1, scale), clamp_mask);
		ioL2 = _mm256_blendv_ps(ioL2, _mm256_mul_ps(ioL2, scale), clamp_mask);
	}
}

inline bool TrySkipDeferredIso4(
	PlayForgeAvx2Batch4Iso &ioBatch,
	const PlayForgeAvx2SolverBody *inBodies,
	bool inUseEps,
	uint32_t inSolveStamp,
	bool inAllowSkip)
{
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		if (CanSkipIso(ioBatch, inBodies, true))
			return true;
	}
	if (!inUseEps)
		return false;

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	Gather4(inBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	const __m128 invM1 = _mm_loadu_ps(ioBatch.invM1);
	const __m128 invI1 = _mm_loadu_ps(ioBatch.invI1);
	bool can_skip = false;
	if (ioBatch.dynMask2 != 0u)
	{
		__m128 v2x, v2y, v2z, w2x, w2y, w2z;
		Gather4(inBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
		const __m128 invM2 = _mm_loadu_ps(ioBatch.invM2);
		const __m128 invI2 = _mm_loadu_ps(ioBatch.invI2);
		const __m128 invM_sum = _mm_add_ps(invM1, invM2);
		const __m128 dvx = _mm_sub_ps(v1x, v2x), dvy = _mm_sub_ps(v1y, v2y), dvz = _mm_sub_ps(v1z, v2z);
		const __m128 dv_sq = _mm_fmadd_ps(dvx, dvx, _mm_fmadd_ps(dvy, dvy, _mm_mul_ps(dvz, dvz)));
		const __m128 w1_sq = _mm_fmadd_ps(w1x, w1x, _mm_fmadd_ps(w1y, w1y, _mm_mul_ps(w1z, w1z)));
		const __m128 w2_sq = _mm_fmadd_ps(w2x, w2x, _mm_fmadd_ps(w2y, w2y, _mm_mul_ps(w2z, w2z)));
		const __m128 one_v = _mm_set1_ps(1.0f);
		const __m128 eff_ims = _mm_min_ps(one_v, invM_sum);
		const __m128 v_lim_s = _mm_mul_ps(eff_ims, _mm_set1_ps(3.0e-6f));
		const __m128 fail = _mm_or_ps(
			_mm_cmpgt_ps(dv_sq, _mm_mul_ps(v_lim_s, v_lim_s)),
			_mm_or_ps(
				_mm_cmpgt_ps(w1_sq, _mm_mul_ps(_mm_mul_ps(eff_ims, _mm_min_ps(one_v, invI1)), _mm_set1_ps(3.6e-11f))),
				_mm_cmpgt_ps(w2_sq, _mm_mul_ps(_mm_mul_ps(eff_ims, _mm_min_ps(one_v, invI2)), _mm_set1_ps(3.6e-11f)))));
		can_skip = (_mm_movemask_ps(fail) == 0);
	}
	else
	{
		const __m128 v_sq = _mm_fmadd_ps(v1x, v1x, _mm_fmadd_ps(v1y, v1y, _mm_mul_ps(v1z, v1z)));
		const __m128 w_sq = _mm_fmadd_ps(w1x, w1x, _mm_fmadd_ps(w1y, w1y, _mm_mul_ps(w1z, w1z)));
		const __m128 one_v = _mm_set1_ps(1.0f);
		const __m128 eff_im1 = _mm_min_ps(one_v, invM1);
		const __m128 eff_ii1 = _mm_min_ps(one_v, invI1);
		const __m128 v_lim_s = _mm_mul_ps(eff_im1, _mm_set1_ps(3.0e-6f));
		const __m128 fail = _mm_or_ps(
			_mm_cmpgt_ps(v_sq, _mm_mul_ps(v_lim_s, v_lim_s)),
			_mm_cmpgt_ps(w_sq, _mm_mul_ps(_mm_mul_ps(eff_im1, eff_ii1), _mm_set1_ps(3.6e-11f))));
		can_skip = (_mm_movemask_ps(fail) == 0);
	}
	if (can_skip && inSolveStamp != 0u)
		ioBatch.lastConvStamp = inSolveStamp;
	return can_skip;
}

template <typename PointIsoT>
bool SolveIso4Fma(
	PlayForgeAvx2Batch4Iso &ioBatch,
	PointIsoT *ioPts,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp)
{
	const __m128 zero = _mm_setzero_ps();
	const __m128 invM1 = _mm_loadu_ps(ioBatch.invM1);
	const __m128 invI1 = _mm_loadu_ps(ioBatch.invI1);
	__m128 max_delta = zero;
	const uint32_t np = ioBatch.numPoints;

	if (ioBatch.dynMask2 == 0)
	{
		if (ioBatch.dynMask1 == 0)
			return false;
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		Gather4(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (ioBatch.hasFriction)
		{
			const __m128 t1x = _mm_loadu_ps(ioBatch.t1x), t1y = _mm_loadu_ps(ioBatch.t1y), t1z = _mm_loadu_ps(ioBatch.t1z);
			const __m128 t2x = _mm_loadu_ps(ioBatch.t2x), t2y = _mm_loadu_ps(ioBatch.t2y), t2z = _mm_loadu_ps(ioBatch.t2z);
			const __m128 mu = _mm_loadu_ps(ioBatch.mu);
			for (uint32_t i = 0; i < np; ++i)
			{
				PointIsoT &pt = ioPts[i];
				const __m128 r1xT1x = LoadArm4(pt.r1xT1_x), r1xT1y = LoadArm4(pt.r1xT1_y), r1xT1z = LoadArm4(pt.r1xT1_z);
				__m128 jv1 = _mm_fmadd_ps(r1xT1z, w1z, _mm_fmadd_ps(r1xT1y, w1y, _mm_fmadd_ps(r1xT1x, w1x,
					_mm_fmadd_ps(t1z, v1z, _mm_fmadd_ps(t1y, v1y, _mm_mul_ps(t1x, v1x))))));

				const __m128 r1xT2x = LoadArm4(pt.r1xT2_x), r1xT2y = LoadArm4(pt.r1xT2_y), r1xT2z = LoadArm4(pt.r1xT2_z);
				__m128 jv2 = _mm_fmadd_ps(r1xT2z, w1z, _mm_fmadd_ps(r1xT2y, w1y, _mm_fmadd_ps(r1xT2x, w1x,
					_mm_fmadd_ps(t2z, v1z, _mm_fmadd_ps(t2y, v1y, _mm_mul_ps(t2x, v1x))))));

				const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1), old_l2 = _mm_loadu_ps(pt.lambdaF2);
				__m128 l1 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
				__m128 l2 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);
				ClampFriction4(l1, l2, mu, _mm_loadu_ps(pt.lambdaN), inUseEps);

				const __m128 d1 = _mm_sub_ps(l1, old_l1), d2 = _mm_sub_ps(l2, old_l2);
				_mm_storeu_ps(pt.lambdaF1, l1); _mm_storeu_ps(pt.lambdaF2, l2);
				max_delta = _mm_max_ps(max_delta, _mm_max_ps(Abs4(d1), Abs4(d2)));

				v1x = _mm_fnmadd_ps(invM1, _mm_fmadd_ps(t1x, d1, _mm_mul_ps(t2x, d2)), v1x);
				v1y = _mm_fnmadd_ps(invM1, _mm_fmadd_ps(t1y, d1, _mm_mul_ps(t2y, d2)), v1y);
				v1z = _mm_fnmadd_ps(invM1, _mm_fmadd_ps(t1z, d1, _mm_mul_ps(t2z, d2)), v1z);
				const __m128 s1 = _mm_mul_ps(d1, invI1), s2 = _mm_mul_ps(d2, invI1);
				w1x = _mm_fnmadd_ps(s1, r1xT1x, _mm_fnmadd_ps(s2, r1xT2x, w1x));
				w1y = _mm_fnmadd_ps(s1, r1xT1y, _mm_fnmadd_ps(s2, r1xT2y, w1y));
				w1z = _mm_fnmadd_ps(s1, r1xT1z, _mm_fnmadd_ps(s2, r1xT2z, w1z));
			}
		}

		const __m128 nx = _mm_loadu_ps(ioBatch.nx), ny = _mm_loadu_ps(ioBatch.ny), nz = _mm_loadu_ps(ioBatch.nz);
		const __m128 nm1x = _mm_mul_ps(nx, invM1), nm1y = _mm_mul_ps(ny, invM1), nm1z = _mm_mul_ps(nz, invM1);
		const bool zero_bias = (ioBatch.allZeroBias != 0u);
		for (uint32_t i = 0; i < np; ++i)
		{
			PointIsoT &pt = ioPts[i];
			const __m128 r1x = LoadArm4(pt.r1xN_x), r1y = LoadArm4(pt.r1xN_y), r1z = LoadArm4(pt.r1xN_z);
			const __m128 jv = _mm_fmadd_ps(r1z, w1z, _mm_fmadd_ps(r1y, w1y, _mm_fmadd_ps(r1x, w1x,
				_mm_fmadd_ps(nz, v1z, _mm_fmadd_ps(ny, v1y, _mm_mul_ps(nx, v1x))))));
			const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
			const __m128 jv_b = zero_bias ? jv : _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN));
			const __m128 new_l = _mm_max_ps(zero, _mm_fmadd_ps(_mm_loadu_ps(pt.effMassN), jv_b, old_l));
			const __m128 dl = _mm_sub_ps(new_l, old_l);
			_mm_storeu_ps(pt.lambdaN, new_l);
			max_delta = _mm_max_ps(max_delta, Abs4(dl));
			v1x = _mm_fnmadd_ps(dl, nm1x, v1x); v1y = _mm_fnmadd_ps(dl, nm1y, v1y); v1z = _mm_fnmadd_ps(dl, nm1z, v1z);
			const __m128 s1 = _mm_mul_ps(dl, invI1);
			w1x = _mm_fnmadd_ps(s1, r1x, w1x); w1y = _mm_fnmadd_ps(s1, r1y, w1y); w1z = _mm_fnmadd_ps(s1, r1z, w1z);
		}

		const uint32_t chg_mask = uint32_t(_mm_movemask_ps(_mm_cmpgt_ps(max_delta, zero)));
		if (chg_mask != 0u)
		{
			ioBatch.dirtyLaneMask |= uint8_t(chg_mask);
			Scatter4(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		}
		const __m128 dv_scale1 = _mm_max_ps(_mm_set1_ps(1.0f), invM1);
		const uint32_t sig_mask = inUseEps ? uint32_t(_mm_movemask_ps(_mm_cmpgt_ps(_mm_mul_ps(max_delta, dv_scale1), _mm_set1_ps(1.0e-5f)))) : chg_mask;
		if (inSolveStamp != 0u)
		{
			if (sig_mask != 0u)
			{
				ioBatch.lastConvStamp = 0u;
				MarkActiveStamps4(ioBodies, ioBatch.bodyIdx1, sig_mask & ioBatch.dynMask1, inSolveStamp);
			}
			else
				ioBatch.lastConvStamp = inSolveStamp;
		}
		return sig_mask != 0u;
	}

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	__m128 v2x, v2y, v2z, w2x, w2y, w2z;
	if (ioBatch.dynMask1 != 0)
		Gather4(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	Gather4(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m128 invM2 = _mm_loadu_ps(ioBatch.invM2);
	const __m128 invI2 = _mm_loadu_ps(ioBatch.invI2);

	if (ioBatch.hasFriction)
	{
		const __m128 t1x = _mm_loadu_ps(ioBatch.t1x), t1y = _mm_loadu_ps(ioBatch.t1y), t1z = _mm_loadu_ps(ioBatch.t1z);
		const __m128 t2x = _mm_loadu_ps(ioBatch.t2x), t2y = _mm_loadu_ps(ioBatch.t2y), t2z = _mm_loadu_ps(ioBatch.t2z);
		const __m128 mu = _mm_loadu_ps(ioBatch.mu);
		for (uint32_t i = 0; i < np; ++i)
		{
			PointIsoT &pt = ioPts[i];
			const __m128 dvx = _mm_sub_ps(v1x, v2x), dvy = _mm_sub_ps(v1y, v2y), dvz = _mm_sub_ps(v1z, v2z);
			const __m128 r1xT1x = LoadArm4(pt.r1xT1_x), r1xT1y = LoadArm4(pt.r1xT1_y), r1xT1z = LoadArm4(pt.r1xT1_z);
			const __m128 r2xT1x = LoadArm4(pt.r2xT1_x), r2xT1y = LoadArm4(pt.r2xT1_y), r2xT1z = LoadArm4(pt.r2xT1_z);
			__m128 jv1 = _mm_fnmadd_ps(r2xT1z, w2z, _mm_fnmadd_ps(r2xT1y, w2y, _mm_fnmadd_ps(r2xT1x, w2x,
				_mm_fmadd_ps(r1xT1z, w1z, _mm_fmadd_ps(r1xT1y, w1y, _mm_fmadd_ps(r1xT1x, w1x,
					_mm_fmadd_ps(t1z, dvz, _mm_fmadd_ps(t1y, dvy, _mm_mul_ps(t1x, dvx)))))))));

			const __m128 r1xT2x = LoadArm4(pt.r1xT2_x), r1xT2y = LoadArm4(pt.r1xT2_y), r1xT2z = LoadArm4(pt.r1xT2_z);
			const __m128 r2xT2x = LoadArm4(pt.r2xT2_x), r2xT2y = LoadArm4(pt.r2xT2_y), r2xT2z = LoadArm4(pt.r2xT2_z);
			__m128 jv2 = _mm_fnmadd_ps(r2xT2z, w2z, _mm_fnmadd_ps(r2xT2y, w2y, _mm_fnmadd_ps(r2xT2x, w2x,
				_mm_fmadd_ps(r1xT2z, w1z, _mm_fmadd_ps(r1xT2y, w1y, _mm_fmadd_ps(r1xT2x, w1x,
					_mm_fmadd_ps(t2z, dvz, _mm_fmadd_ps(t2y, dvy, _mm_mul_ps(t2x, dvx)))))))));

			const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1), old_l2 = _mm_loadu_ps(pt.lambdaF2);
			__m128 l1 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
			__m128 l2 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);
			ClampFriction4(l1, l2, mu, _mm_loadu_ps(pt.lambdaN), inUseEps);

			const __m128 d1 = _mm_sub_ps(l1, old_l1), d2 = _mm_sub_ps(l2, old_l2);
			_mm_storeu_ps(pt.lambdaF1, l1); _mm_storeu_ps(pt.lambdaF2, l2);
			max_delta = _mm_max_ps(max_delta, _mm_max_ps(Abs4(d1), Abs4(d2)));

			const __m128 lix = _mm_fmadd_ps(t1x, d1, _mm_mul_ps(t2x, d2));
			const __m128 liy = _mm_fmadd_ps(t1y, d1, _mm_mul_ps(t2y, d2));
			const __m128 liz = _mm_fmadd_ps(t1z, d1, _mm_mul_ps(t2z, d2));
			v1x = _mm_fnmadd_ps(invM1, lix, v1x); v1y = _mm_fnmadd_ps(invM1, liy, v1y); v1z = _mm_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm_fmadd_ps(invM2, lix, v2x);  v2y = _mm_fmadd_ps(invM2, liy, v2y);  v2z = _mm_fmadd_ps(invM2, liz, v2z);

			const __m128 s1_d1 = _mm_mul_ps(d1, invI1), s1_d2 = _mm_mul_ps(d2, invI1);
			w1x = _mm_fnmadd_ps(s1_d1, r1xT1x, _mm_fnmadd_ps(s1_d2, r1xT2x, w1x));
			w1y = _mm_fnmadd_ps(s1_d1, r1xT1y, _mm_fnmadd_ps(s1_d2, r1xT2y, w1y));
			w1z = _mm_fnmadd_ps(s1_d1, r1xT1z, _mm_fnmadd_ps(s1_d2, r1xT2z, w1z));
			const __m128 s2_d1 = _mm_mul_ps(d1, invI2), s2_d2 = _mm_mul_ps(d2, invI2);
			w2x = _mm_fmadd_ps(s2_d1, r2xT1x, _mm_fmadd_ps(s2_d2, r2xT2x, w2x));
			w2y = _mm_fmadd_ps(s2_d1, r2xT1y, _mm_fmadd_ps(s2_d2, r2xT2y, w2y));
			w2z = _mm_fmadd_ps(s2_d1, r2xT1z, _mm_fmadd_ps(s2_d2, r2xT2z, w2z));
		}
	}

	const __m128 nx = _mm_loadu_ps(ioBatch.nx), ny = _mm_loadu_ps(ioBatch.ny), nz = _mm_loadu_ps(ioBatch.nz);
	const __m128 nm1x = _mm_mul_ps(nx, invM1), nm1y = _mm_mul_ps(ny, invM1), nm1z = _mm_mul_ps(nz, invM1);
	const __m128 nm2x = _mm_mul_ps(nx, invM2), nm2y = _mm_mul_ps(ny, invM2), nm2z = _mm_mul_ps(nz, invM2);
	const bool zero_bias = (ioBatch.allZeroBias != 0u);
	for (uint32_t i = 0; i < np; ++i)
	{
		PointIsoT &pt = ioPts[i];
		const __m128 r1x = LoadArm4(pt.r1xN_x), r1y = LoadArm4(pt.r1xN_y), r1z = LoadArm4(pt.r1xN_z);
		const __m128 r2x = LoadArm4(pt.r2xN_x), r2y = LoadArm4(pt.r2xN_y), r2z = LoadArm4(pt.r2xN_z);
		const __m128 jv = _mm_fnmadd_ps(r2z, w2z, _mm_fnmadd_ps(r2y, w2y, _mm_fnmadd_ps(r2x, w2x,
			_mm_fmadd_ps(r1z, w1z, _mm_fmadd_ps(r1y, w1y, _mm_fmadd_ps(r1x, w1x,
				_mm_fmadd_ps(nz, _mm_sub_ps(v1z, v2z), _mm_fmadd_ps(ny, _mm_sub_ps(v1y, v2y), _mm_mul_ps(nx, _mm_sub_ps(v1x, v2x))))))))));
		const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
		const __m128 jv_b = zero_bias ? jv : _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN));
		const __m128 new_l = _mm_max_ps(zero, _mm_fmadd_ps(_mm_loadu_ps(pt.effMassN), jv_b, old_l));
		const __m128 dl = _mm_sub_ps(new_l, old_l);
		_mm_storeu_ps(pt.lambdaN, new_l);
		max_delta = _mm_max_ps(max_delta, Abs4(dl));
		v1x = _mm_fnmadd_ps(dl, nm1x, v1x); v1y = _mm_fnmadd_ps(dl, nm1y, v1y); v1z = _mm_fnmadd_ps(dl, nm1z, v1z);
		v2x = _mm_fmadd_ps(dl, nm2x, v2x);  v2y = _mm_fmadd_ps(dl, nm2y, v2y);  v2z = _mm_fmadd_ps(dl, nm2z, v2z);
		const __m128 s1 = _mm_mul_ps(dl, invI1), s2 = _mm_mul_ps(dl, invI2);
		w1x = _mm_fnmadd_ps(s1, r1x, w1x); w1y = _mm_fnmadd_ps(s1, r1y, w1y); w1z = _mm_fnmadd_ps(s1, r1z, w1z);
		w2x = _mm_fmadd_ps(s2, r2x, w2x);  w2y = _mm_fmadd_ps(s2, r2y, w2y);  w2z = _mm_fmadd_ps(s2, r2z, w2z);
	}

	const uint32_t chg_mask = uint32_t(_mm_movemask_ps(_mm_cmpgt_ps(max_delta, zero)));
	if (chg_mask != 0u)
	{
		ioBatch.dirtyLaneMask |= uint8_t(chg_mask);
		Scatter4(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		Scatter4(ioBodies, ioBatch.bodyIdx2, ioBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}
	const __m128 dv_scale12 = _mm_max_ps(_mm_set1_ps(1.0f), _mm_add_ps(invM1, invM2));
	const uint32_t sig_mask = inUseEps ? uint32_t(_mm_movemask_ps(_mm_cmpgt_ps(_mm_mul_ps(max_delta, dv_scale12), _mm_set1_ps(1.0e-5f)))) : chg_mask;
	if (inSolveStamp != 0u)
	{
		if (sig_mask != 0u)
		{
			ioBatch.lastConvStamp = 0u;
			MarkActiveStamps4(ioBodies, ioBatch.bodyIdx1, sig_mask & ioBatch.dynMask1, inSolveStamp);
			MarkActiveStamps4(ioBodies, ioBatch.bodyIdx2, sig_mask & ioBatch.dynMask2, inSolveStamp);
		}
		else
			ioBatch.lastConvStamp = inSolveStamp;
	}
	return sig_mask != 0u;
}

// Fused 8-wide __m256 AVX2+FMA(+F16C) solve for two body-disjoint compatible 4-wide isotropic batches
template <typename PointIsoT>
bool SolveIso8Fused(
	PlayForgeAvx2Batch4Iso &ioA, PointIsoT *ioPtsA,
	PlayForgeAvx2Batch4Iso &ioB, PointIsoT *ioPtsB,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp)
{
	const __m256 zero = _mm256_setzero_ps();
	const __m256 invM1 = Load8(ioA.invM1, ioB.invM1);
	const __m256 invI1 = Load8(ioA.invI1, ioB.invI1);
	__m256 max_delta = zero;
	const uint32_t np = ioA.numPoints;
	const bool zero_bias = (ioA.allZeroBias != 0u && ioB.allZeroBias != 0u);

	if (ioA.dynMask2 == 0)
	{
		__m256 v1x, v1y, v1z, w1x, w1y, w1z;
		Gather8(ioBodies, ioA.bodyIdx1, ioA.dynMask1, ioB.bodyIdx1, ioB.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (ioA.hasFriction)
		{
			const __m256 t1x = Load8(ioA.t1x, ioB.t1x), t1y = Load8(ioA.t1y, ioB.t1y), t1z = Load8(ioA.t1z, ioB.t1z);
			const __m256 t2x = Load8(ioA.t2x, ioB.t2x), t2y = Load8(ioA.t2y, ioB.t2y), t2z = Load8(ioA.t2z, ioB.t2z);
			const __m256 mu = Load8(ioA.mu, ioB.mu);
			for (uint32_t i = 0; i < np; ++i)
			{
				PointIsoT &ptA = ioPtsA[i], &ptB = ioPtsB[i];
				const __m256 r1xT1x = LoadArm8(ptA.r1xT1_x, ptB.r1xT1_x), r1xT1y = LoadArm8(ptA.r1xT1_y, ptB.r1xT1_y), r1xT1z = LoadArm8(ptA.r1xT1_z, ptB.r1xT1_z);
				const __m256 jv1 = _mm256_fmadd_ps(r1xT1z, w1z, _mm256_fmadd_ps(r1xT1y, w1y, _mm256_fmadd_ps(r1xT1x, w1x,
					_mm256_fmadd_ps(t1z, v1z, _mm256_fmadd_ps(t1y, v1y, _mm256_mul_ps(t1x, v1x))))));

				const __m256 r1xT2x = LoadArm8(ptA.r1xT2_x, ptB.r1xT2_x), r1xT2y = LoadArm8(ptA.r1xT2_y, ptB.r1xT2_y), r1xT2z = LoadArm8(ptA.r1xT2_z, ptB.r1xT2_z);
				const __m256 jv2 = _mm256_fmadd_ps(r1xT2z, w1z, _mm256_fmadd_ps(r1xT2y, w1y, _mm256_fmadd_ps(r1xT2x, w1x,
					_mm256_fmadd_ps(t2z, v1z, _mm256_fmadd_ps(t2y, v1y, _mm256_mul_ps(t2x, v1x))))));

				const __m256 old_l1 = Load8(ptA.lambdaF1, ptB.lambdaF1), old_l2 = Load8(ptA.lambdaF2, ptB.lambdaF2);
				__m256 l1 = _mm256_fmadd_ps(Load8(ptA.effMassF1, ptB.effMassF1), jv1, old_l1);
				__m256 l2 = _mm256_fmadd_ps(Load8(ptA.effMassF2, ptB.effMassF2), jv2, old_l2);
				ClampFriction8(l1, l2, mu, Load8(ptA.lambdaN, ptB.lambdaN), inUseEps);

				const __m256 d1 = _mm256_sub_ps(l1, old_l1), d2 = _mm256_sub_ps(l2, old_l2);
				Store8(ptA.lambdaF1, ptB.lambdaF1, l1);
				Store8(ptA.lambdaF2, ptB.lambdaF2, l2);
				max_delta = _mm256_max_ps(max_delta, _mm256_max_ps(Abs8(d1), Abs8(d2)));

				v1x = _mm256_fnmadd_ps(invM1, _mm256_fmadd_ps(t1x, d1, _mm256_mul_ps(t2x, d2)), v1x);
				v1y = _mm256_fnmadd_ps(invM1, _mm256_fmadd_ps(t1y, d1, _mm256_mul_ps(t2y, d2)), v1y);
				v1z = _mm256_fnmadd_ps(invM1, _mm256_fmadd_ps(t1z, d1, _mm256_mul_ps(t2z, d2)), v1z);
				const __m256 s1 = _mm256_mul_ps(d1, invI1), s2 = _mm256_mul_ps(d2, invI1);
				w1x = _mm256_fnmadd_ps(s1, r1xT1x, _mm256_fnmadd_ps(s2, r1xT2x, w1x));
				w1y = _mm256_fnmadd_ps(s1, r1xT1y, _mm256_fnmadd_ps(s2, r1xT2y, w1y));
				w1z = _mm256_fnmadd_ps(s1, r1xT1z, _mm256_fnmadd_ps(s2, r1xT2z, w1z));
			}
		}

		const __m256 nx = Load8(ioA.nx, ioB.nx), ny = Load8(ioA.ny, ioB.ny), nz = Load8(ioA.nz, ioB.nz);
		const __m256 nm1x = _mm256_mul_ps(nx, invM1), nm1y = _mm256_mul_ps(ny, invM1), nm1z = _mm256_mul_ps(nz, invM1);
		for (uint32_t i = 0; i < np; ++i)
		{
			PointIsoT &ptA = ioPtsA[i], &ptB = ioPtsB[i];
			const __m256 r1x = LoadArm8(ptA.r1xN_x, ptB.r1xN_x), r1y = LoadArm8(ptA.r1xN_y, ptB.r1xN_y), r1z = LoadArm8(ptA.r1xN_z, ptB.r1xN_z);
			const __m256 jv = _mm256_fmadd_ps(r1z, w1z, _mm256_fmadd_ps(r1y, w1y, _mm256_fmadd_ps(r1x, w1x,
				_mm256_fmadd_ps(nz, v1z, _mm256_fmadd_ps(ny, v1y, _mm256_mul_ps(nx, v1x))))));
			const __m256 old_l = Load8(ptA.lambdaN, ptB.lambdaN);
			const __m256 jv_b = zero_bias ? jv : _mm256_sub_ps(jv, Load8(ptA.biasN, ptB.biasN));
			const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(Load8(ptA.effMassN, ptB.effMassN), jv_b, old_l));
			const __m256 dl = _mm256_sub_ps(new_l, old_l);
			Store8(ptA.lambdaN, ptB.lambdaN, new_l);
			max_delta = _mm256_max_ps(max_delta, Abs8(dl));
			v1x = _mm256_fnmadd_ps(dl, nm1x, v1x); v1y = _mm256_fnmadd_ps(dl, nm1y, v1y); v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);
			const __m256 s1 = _mm256_mul_ps(dl, invI1);
			w1x = _mm256_fnmadd_ps(s1, r1x, w1x); w1y = _mm256_fnmadd_ps(s1, r1y, w1y); w1z = _mm256_fnmadd_ps(s1, r1z, w1z);
		}

		const uint32_t chg = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ)));
		const uint32_t chgA = chg & 0x0Fu, chgB = (chg >> 4) & 0x0Fu;
		if (chgA != 0u)
		{
			ioA.dirtyLaneMask |= uint8_t(chgA);
			Scatter4(ioBodies, ioA.bodyIdx1, ioA.dynMask1,
				_mm256_castps256_ps128(v1x), _mm256_castps256_ps128(v1y), _mm256_castps256_ps128(v1z),
				_mm256_castps256_ps128(w1x), _mm256_castps256_ps128(w1y), _mm256_castps256_ps128(w1z));
		}
		if (chgB != 0u)
		{
			ioB.dirtyLaneMask |= uint8_t(chgB);
			Scatter4(ioBodies, ioB.bodyIdx1, ioB.dynMask1,
				_mm256_extractf128_ps(v1x, 1), _mm256_extractf128_ps(v1y, 1), _mm256_extractf128_ps(v1z, 1),
				_mm256_extractf128_ps(w1x, 1), _mm256_extractf128_ps(w1y, 1), _mm256_extractf128_ps(w1z, 1));
		}
		const __m256 dv_scale81 = _mm256_max_ps(_mm256_set1_ps(1.0f), invM1);
		const uint32_t sig = inUseEps ? uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale81), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ))) : chg;
		const uint32_t sigA = sig & 0x0Fu, sigB = (sig >> 4) & 0x0Fu;
		if (inSolveStamp != 0u)
		{
			if (sigA != 0u) { ioA.lastConvStamp = 0u; MarkActiveStamps4(ioBodies, ioA.bodyIdx1, sigA & ioA.dynMask1, inSolveStamp); }
			else ioA.lastConvStamp = inSolveStamp;
			if (sigB != 0u) { ioB.lastConvStamp = 0u; MarkActiveStamps4(ioBodies, ioB.bodyIdx1, sigB & ioB.dynMask1, inSolveStamp); }
			else ioB.lastConvStamp = inSolveStamp;
		}
		return sig != 0u;
	}

	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	Gather8(ioBodies, ioA.bodyIdx1, ioA.dynMask1, ioB.bodyIdx1, ioB.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	Gather8(ioBodies, ioA.bodyIdx2, ioA.dynMask2, ioB.bodyIdx2, ioB.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 invM2 = Load8(ioA.invM2, ioB.invM2);
	const __m256 invI2 = Load8(ioA.invI2, ioB.invI2);

	if (ioA.hasFriction)
	{
		const __m256 t1x = Load8(ioA.t1x, ioB.t1x), t1y = Load8(ioA.t1y, ioB.t1y), t1z = Load8(ioA.t1z, ioB.t1z);
		const __m256 t2x = Load8(ioA.t2x, ioB.t2x), t2y = Load8(ioA.t2y, ioB.t2y), t2z = Load8(ioA.t2z, ioB.t2z);
		const __m256 mu = Load8(ioA.mu, ioB.mu);
		for (uint32_t i = 0; i < np; ++i)
		{
			PointIsoT &ptA = ioPtsA[i], &ptB = ioPtsB[i];
			const __m256 dvx = _mm256_sub_ps(v1x, v2x), dvy = _mm256_sub_ps(v1y, v2y), dvz = _mm256_sub_ps(v1z, v2z);
			const __m256 r1xT1x = LoadArm8(ptA.r1xT1_x, ptB.r1xT1_x), r1xT1y = LoadArm8(ptA.r1xT1_y, ptB.r1xT1_y), r1xT1z = LoadArm8(ptA.r1xT1_z, ptB.r1xT1_z);
			const __m256 r2xT1x = LoadArm8(ptA.r2xT1_x, ptB.r2xT1_x), r2xT1y = LoadArm8(ptA.r2xT1_y, ptB.r2xT1_y), r2xT1z = LoadArm8(ptA.r2xT1_z, ptB.r2xT1_z);
			const __m256 jv1 = _mm256_fnmadd_ps(r2xT1z, w2z, _mm256_fnmadd_ps(r2xT1y, w2y, _mm256_fnmadd_ps(r2xT1x, w2x,
				_mm256_fmadd_ps(r1xT1z, w1z, _mm256_fmadd_ps(r1xT1y, w1y, _mm256_fmadd_ps(r1xT1x, w1x,
					_mm256_fmadd_ps(t1z, dvz, _mm256_fmadd_ps(t1y, dvy, _mm256_mul_ps(t1x, dvx)))))))));

			const __m256 r1xT2x = LoadArm8(ptA.r1xT2_x, ptB.r1xT2_x), r1xT2y = LoadArm8(ptA.r1xT2_y, ptB.r1xT2_y), r1xT2z = LoadArm8(ptA.r1xT2_z, ptB.r1xT2_z);
			const __m256 r2xT2x = LoadArm8(ptA.r2xT2_x, ptB.r2xT2_x), r2xT2y = LoadArm8(ptA.r2xT2_y, ptB.r2xT2_y), r2xT2z = LoadArm8(ptA.r2xT2_z, ptB.r2xT2_z);
			const __m256 jv2 = _mm256_fnmadd_ps(r2xT2z, w2z, _mm256_fnmadd_ps(r2xT2y, w2y, _mm256_fnmadd_ps(r2xT2x, w2x,
				_mm256_fmadd_ps(r1xT2z, w1z, _mm256_fmadd_ps(r1xT2y, w1y, _mm256_fmadd_ps(r1xT2x, w1x,
					_mm256_fmadd_ps(t2z, dvz, _mm256_fmadd_ps(t2y, dvy, _mm256_mul_ps(t2x, dvx)))))))));

			const __m256 old_l1 = Load8(ptA.lambdaF1, ptB.lambdaF1), old_l2 = Load8(ptA.lambdaF2, ptB.lambdaF2);
			__m256 l1 = _mm256_fmadd_ps(Load8(ptA.effMassF1, ptB.effMassF1), jv1, old_l1);
			__m256 l2 = _mm256_fmadd_ps(Load8(ptA.effMassF2, ptB.effMassF2), jv2, old_l2);
			ClampFriction8(l1, l2, mu, Load8(ptA.lambdaN, ptB.lambdaN), inUseEps);

			const __m256 d1 = _mm256_sub_ps(l1, old_l1), d2 = _mm256_sub_ps(l2, old_l2);
			Store8(ptA.lambdaF1, ptB.lambdaF1, l1);
			Store8(ptA.lambdaF2, ptB.lambdaF2, l2);
			max_delta = _mm256_max_ps(max_delta, _mm256_max_ps(Abs8(d1), Abs8(d2)));

			const __m256 lix = _mm256_fmadd_ps(t1x, d1, _mm256_mul_ps(t2x, d2));
			const __m256 liy = _mm256_fmadd_ps(t1y, d1, _mm256_mul_ps(t2y, d2));
			const __m256 liz = _mm256_fmadd_ps(t1z, d1, _mm256_mul_ps(t2z, d2));
			v1x = _mm256_fnmadd_ps(invM1, lix, v1x); v1y = _mm256_fnmadd_ps(invM1, liy, v1y); v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm256_fmadd_ps(invM2, lix, v2x);  v2y = _mm256_fmadd_ps(invM2, liy, v2y);  v2z = _mm256_fmadd_ps(invM2, liz, v2z);

			const __m256 s1_d1 = _mm256_mul_ps(d1, invI1), s1_d2 = _mm256_mul_ps(d2, invI1);
			w1x = _mm256_fnmadd_ps(s1_d1, r1xT1x, _mm256_fnmadd_ps(s1_d2, r1xT2x, w1x));
			w1y = _mm256_fnmadd_ps(s1_d1, r1xT1y, _mm256_fnmadd_ps(s1_d2, r1xT2y, w1y));
			w1z = _mm256_fnmadd_ps(s1_d1, r1xT1z, _mm256_fnmadd_ps(s1_d2, r1xT2z, w1z));
			const __m256 s2_d1 = _mm256_mul_ps(d1, invI2), s2_d2 = _mm256_mul_ps(d2, invI2);
			w2x = _mm256_fmadd_ps(s2_d1, r2xT1x, _mm256_fmadd_ps(s2_d2, r2xT2x, w2x));
			w2y = _mm256_fmadd_ps(s2_d1, r2xT1y, _mm256_fmadd_ps(s2_d2, r2xT2y, w2y));
			w2z = _mm256_fmadd_ps(s2_d1, r2xT1z, _mm256_fmadd_ps(s2_d2, r2xT2z, w2z));
		}
	}

	const __m256 nx = Load8(ioA.nx, ioB.nx), ny = Load8(ioA.ny, ioB.ny), nz = Load8(ioA.nz, ioB.nz);
	const __m256 nm1x = _mm256_mul_ps(nx, invM1), nm1y = _mm256_mul_ps(ny, invM1), nm1z = _mm256_mul_ps(nz, invM1);
	const __m256 nm2x = _mm256_mul_ps(nx, invM2), nm2y = _mm256_mul_ps(ny, invM2), nm2z = _mm256_mul_ps(nz, invM2);
	for (uint32_t i = 0; i < np; ++i)
	{
		PointIsoT &ptA = ioPtsA[i], &ptB = ioPtsB[i];
		const __m256 r1x = LoadArm8(ptA.r1xN_x, ptB.r1xN_x), r1y = LoadArm8(ptA.r1xN_y, ptB.r1xN_y), r1z = LoadArm8(ptA.r1xN_z, ptB.r1xN_z);
		const __m256 r2x = LoadArm8(ptA.r2xN_x, ptB.r2xN_x), r2y = LoadArm8(ptA.r2xN_y, ptB.r2xN_y), r2z = LoadArm8(ptA.r2xN_z, ptB.r2xN_z);
		const __m256 jv = _mm256_fnmadd_ps(r2z, w2z, _mm256_fnmadd_ps(r2y, w2y, _mm256_fnmadd_ps(r2x, w2x,
			_mm256_fmadd_ps(r1z, w1z, _mm256_fmadd_ps(r1y, w1y, _mm256_fmadd_ps(r1x, w1x,
				_mm256_fmadd_ps(nz, _mm256_sub_ps(v1z, v2z), _mm256_fmadd_ps(ny, _mm256_sub_ps(v1y, v2y), _mm256_mul_ps(nx, _mm256_sub_ps(v1x, v2x))))))))));
		const __m256 old_l = Load8(ptA.lambdaN, ptB.lambdaN);
		const __m256 jv_b = zero_bias ? jv : _mm256_sub_ps(jv, Load8(ptA.biasN, ptB.biasN));
		const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(Load8(ptA.effMassN, ptB.effMassN), jv_b, old_l));
		const __m256 dl = _mm256_sub_ps(new_l, old_l);
		Store8(ptA.lambdaN, ptB.lambdaN, new_l);
		max_delta = _mm256_max_ps(max_delta, Abs8(dl));
		v1x = _mm256_fnmadd_ps(dl, nm1x, v1x); v1y = _mm256_fnmadd_ps(dl, nm1y, v1y); v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);
		v2x = _mm256_fmadd_ps(dl, nm2x, v2x);  v2y = _mm256_fmadd_ps(dl, nm2y, v2y);  v2z = _mm256_fmadd_ps(dl, nm2z, v2z);
		const __m256 s1 = _mm256_mul_ps(dl, invI1), s2 = _mm256_mul_ps(dl, invI2);
		w1x = _mm256_fnmadd_ps(s1, r1x, w1x); w1y = _mm256_fnmadd_ps(s1, r1y, w1y); w1z = _mm256_fnmadd_ps(s1, r1z, w1z);
		w2x = _mm256_fmadd_ps(s2, r2x, w2x);  w2y = _mm256_fmadd_ps(s2, r2y, w2y);  w2z = _mm256_fmadd_ps(s2, r2z, w2z);
	}

	const uint32_t chg = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ)));
	const uint32_t chgA = chg & 0x0Fu, chgB = (chg >> 4) & 0x0Fu;
	if (chgA != 0u)
	{
		ioA.dirtyLaneMask |= uint8_t(chgA);
		Scatter4(ioBodies, ioA.bodyIdx1, ioA.dynMask1,
			_mm256_castps256_ps128(v1x), _mm256_castps256_ps128(v1y), _mm256_castps256_ps128(v1z),
			_mm256_castps256_ps128(w1x), _mm256_castps256_ps128(w1y), _mm256_castps256_ps128(w1z));
		Scatter4(ioBodies, ioA.bodyIdx2, ioA.dynMask2,
			_mm256_castps256_ps128(v2x), _mm256_castps256_ps128(v2y), _mm256_castps256_ps128(v2z),
			_mm256_castps256_ps128(w2x), _mm256_castps256_ps128(w2y), _mm256_castps256_ps128(w2z));
	}
	if (chgB != 0u)
	{
		ioB.dirtyLaneMask |= uint8_t(chgB);
		Scatter4(ioBodies, ioB.bodyIdx1, ioB.dynMask1,
			_mm256_extractf128_ps(v1x, 1), _mm256_extractf128_ps(v1y, 1), _mm256_extractf128_ps(v1z, 1),
			_mm256_extractf128_ps(w1x, 1), _mm256_extractf128_ps(w1y, 1), _mm256_extractf128_ps(w1z, 1));
		Scatter4(ioBodies, ioB.bodyIdx2, ioB.dynMask2,
			_mm256_extractf128_ps(v2x, 1), _mm256_extractf128_ps(v2y, 1), _mm256_extractf128_ps(v2z, 1),
			_mm256_extractf128_ps(w2x, 1), _mm256_extractf128_ps(w2y, 1), _mm256_extractf128_ps(w2z, 1));
	}

	const __m256 dv_scale812 = _mm256_max_ps(_mm256_set1_ps(1.0f), _mm256_add_ps(invM1, invM2));
	const uint32_t sig = inUseEps ? uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale812), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ))) : chg;
	const uint32_t sigA = sig & 0x0Fu, sigB = (sig >> 4) & 0x0Fu;
	if (inSolveStamp != 0u)
	{
		if (sigA != 0u)
		{
			ioA.lastConvStamp = 0u;
			MarkActiveStamps4(ioBodies, ioA.bodyIdx1, sigA & ioA.dynMask1, inSolveStamp);
			MarkActiveStamps4(ioBodies, ioA.bodyIdx2, sigA & ioA.dynMask2, inSolveStamp);
		}
		else ioA.lastConvStamp = inSolveStamp;
		if (sigB != 0u)
		{
			ioB.lastConvStamp = 0u;
			MarkActiveStamps4(ioBodies, ioB.bodyIdx1, sigB & ioB.dynMask1, inSolveStamp);
			MarkActiveStamps4(ioBodies, ioB.bodyIdx2, sigB & ioB.dynMask2, inSolveStamp);
		}
		else ioB.lastConvStamp = inSolveStamp;
	}
	return sig != 0u;
}

bool SolveGen4Fma(
	const PlayForgeAvx2Batch4Gen &inBatch,
	PlayForgeAvx2Point4Gen *ioPts,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp)
{
	const __m128 zero = _mm_setzero_ps();
	const __m128 invM1 = _mm_loadu_ps(inBatch.invM1);
	const __m128 invI1S = _mm_loadu_ps(inBatch.invI1Scale);
	__m128 max_delta = zero;
	const uint32_t np = inBatch.numPoints;

	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return false;
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		Gather4(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (inBatch.hasFriction)
		{
			const __m128 t1x = _mm_loadu_ps(inBatch.t1x), t1y = _mm_loadu_ps(inBatch.t1y), t1z = _mm_loadu_ps(inBatch.t1z);
			const __m128 t2x = _mm_loadu_ps(inBatch.t2x), t2y = _mm_loadu_ps(inBatch.t2y), t2z = _mm_loadu_ps(inBatch.t2z);
			const __m128 mu = _mm_loadu_ps(inBatch.mu);
			for (uint32_t i = 0; i < np; ++i)
			{
				PlayForgeAvx2Point4Gen &pt = ioPts[i];
				const __m128 jv1 = _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT1_z), w1z, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT1_y), w1y, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT1_x), w1x,
					_mm_fmadd_ps(t1z, v1z, _mm_fmadd_ps(t1y, v1y, _mm_mul_ps(t1x, v1x))))));
				const __m128 jv2 = _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT2_z), w1z, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT2_y), w1y, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT2_x), w1x,
					_mm_fmadd_ps(t2z, v1z, _mm_fmadd_ps(t2y, v1y, _mm_mul_ps(t2x, v1x))))));

				const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1), old_l2 = _mm_loadu_ps(pt.lambdaF2);
				__m128 l1 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
				__m128 l2 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);
				ClampFriction4(l1, l2, mu, _mm_loadu_ps(pt.lambdaN), inUseEps);

				const __m128 d1 = _mm_sub_ps(l1, old_l1), d2 = _mm_sub_ps(l2, old_l2);
				_mm_storeu_ps(pt.lambdaF1, l1); _mm_storeu_ps(pt.lambdaF2, l2);
				max_delta = _mm_max_ps(max_delta, _mm_max_ps(Abs4(d1), Abs4(d2)));

				v1x = _mm_fnmadd_ps(invM1, _mm_fmadd_ps(t1x, d1, _mm_mul_ps(t2x, d2)), v1x);
				v1y = _mm_fnmadd_ps(invM1, _mm_fmadd_ps(t1y, d1, _mm_mul_ps(t2y, d2)), v1y);
				v1z = _mm_fnmadd_ps(invM1, _mm_fmadd_ps(t1z, d1, _mm_mul_ps(t2z, d2)), v1z);
				const __m128 s1 = _mm_mul_ps(d1, invI1S), s2 = _mm_mul_ps(d2, invI1S);
				w1x = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xT1_x), _mm_fnmadd_ps(s2, _mm_loadu_ps(pt.invI1_r1xT2_x), w1x));
				w1y = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xT1_y), _mm_fnmadd_ps(s2, _mm_loadu_ps(pt.invI1_r1xT2_y), w1y));
				w1z = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xT1_z), _mm_fnmadd_ps(s2, _mm_loadu_ps(pt.invI1_r1xT2_z), w1z));
			}
		}

		const __m128 nx = _mm_loadu_ps(inBatch.nx), ny = _mm_loadu_ps(inBatch.ny), nz = _mm_loadu_ps(inBatch.nz);
		const __m128 nm1x = _mm_mul_ps(nx, invM1), nm1y = _mm_mul_ps(ny, invM1), nm1z = _mm_mul_ps(nz, invM1);
		for (uint32_t i = 0; i < np; ++i)
		{
			PlayForgeAvx2Point4Gen &pt = ioPts[i];
			const __m128 jv = _mm_fmadd_ps(_mm_loadu_ps(pt.r1xN_z), w1z, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xN_y), w1y, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xN_x), w1x,
				_mm_fmadd_ps(nz, v1z, _mm_fmadd_ps(ny, v1y, _mm_mul_ps(nx, v1x))))));
			const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
			const __m128 new_l = _mm_max_ps(zero, _mm_fmadd_ps(_mm_loadu_ps(pt.effMassN), _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN)), old_l));
			const __m128 dl = _mm_sub_ps(new_l, old_l);
			_mm_storeu_ps(pt.lambdaN, new_l);
			max_delta = _mm_max_ps(max_delta, Abs4(dl));
			v1x = _mm_fnmadd_ps(dl, nm1x, v1x); v1y = _mm_fnmadd_ps(dl, nm1y, v1y); v1z = _mm_fnmadd_ps(dl, nm1z, v1z);
			const __m128 s1 = _mm_mul_ps(dl, invI1S);
			w1x = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xN_x), w1x);
			w1y = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xN_y), w1y);
			w1z = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xN_z), w1z);
		}

		const float max_d = HMax4(max_delta);
		const bool any_changed = (max_d > 0.0f);
		if (any_changed)
			Scatter4(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		const float max_dv_g1 = HMax4(_mm_mul_ps(max_delta, _mm_max_ps(_mm_set1_ps(1.0f), invM1)));
		const bool sig = inUseEps ? (max_dv_g1 > 1.0e-5f) : any_changed;
		if (inSolveStamp != 0u && sig)
			MarkActiveStamps4(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, inSolveStamp);
		return sig;
	}

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	__m128 v2x, v2y, v2z, w2x, w2y, w2z;
	if (inBatch.dynMask1 != 0)
		Gather4(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	Gather4(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m128 invM2 = _mm_loadu_ps(inBatch.invM2);
	const __m128 invI2S = _mm_loadu_ps(inBatch.invI2Scale);

	if (inBatch.hasFriction)
	{
		const __m128 t1x = _mm_loadu_ps(inBatch.t1x), t1y = _mm_loadu_ps(inBatch.t1y), t1z = _mm_loadu_ps(inBatch.t1z);
		const __m128 t2x = _mm_loadu_ps(inBatch.t2x), t2y = _mm_loadu_ps(inBatch.t2y), t2z = _mm_loadu_ps(inBatch.t2z);
		const __m128 mu = _mm_loadu_ps(inBatch.mu);
		for (uint32_t i = 0; i < np; ++i)
		{
			PlayForgeAvx2Point4Gen &pt = ioPts[i];
			const __m128 dvx = _mm_sub_ps(v1x, v2x), dvy = _mm_sub_ps(v1y, v2y), dvz = _mm_sub_ps(v1z, v2z);
			const __m128 jv1 = _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xT1_z), w2z, _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xT1_y), w2y, _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xT1_x), w2x,
				_mm_fmadd_ps(_mm_loadu_ps(pt.r1xT1_z), w1z, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT1_y), w1y, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT1_x), w1x,
					_mm_fmadd_ps(t1z, dvz, _mm_fmadd_ps(t1y, dvy, _mm_mul_ps(t1x, dvx)))))))));
			const __m128 jv2 = _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xT2_z), w2z, _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xT2_y), w2y, _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xT2_x), w2x,
				_mm_fmadd_ps(_mm_loadu_ps(pt.r1xT2_z), w1z, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT2_y), w1y, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xT2_x), w1x,
					_mm_fmadd_ps(t2z, dvz, _mm_fmadd_ps(t2y, dvy, _mm_mul_ps(t2x, dvx)))))))));

			const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1), old_l2 = _mm_loadu_ps(pt.lambdaF2);
			__m128 l1 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
			__m128 l2 = _mm_fmadd_ps(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);
			ClampFriction4(l1, l2, mu, _mm_loadu_ps(pt.lambdaN), inUseEps);

			const __m128 d1 = _mm_sub_ps(l1, old_l1), d2 = _mm_sub_ps(l2, old_l2);
			_mm_storeu_ps(pt.lambdaF1, l1); _mm_storeu_ps(pt.lambdaF2, l2);
			max_delta = _mm_max_ps(max_delta, _mm_max_ps(Abs4(d1), Abs4(d2)));

			const __m128 lix = _mm_fmadd_ps(t1x, d1, _mm_mul_ps(t2x, d2));
			const __m128 liy = _mm_fmadd_ps(t1y, d1, _mm_mul_ps(t2y, d2));
			const __m128 liz = _mm_fmadd_ps(t1z, d1, _mm_mul_ps(t2z, d2));
			v1x = _mm_fnmadd_ps(invM1, lix, v1x); v1y = _mm_fnmadd_ps(invM1, liy, v1y); v1z = _mm_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm_fmadd_ps(invM2, lix, v2x);  v2y = _mm_fmadd_ps(invM2, liy, v2y);  v2z = _mm_fmadd_ps(invM2, liz, v2z);

			const __m128 s1_d1 = _mm_mul_ps(d1, invI1S), s1_d2 = _mm_mul_ps(d2, invI1S);
			w1x = _mm_fnmadd_ps(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_x), _mm_fnmadd_ps(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_x), w1x));
			w1y = _mm_fnmadd_ps(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_y), _mm_fnmadd_ps(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_y), w1y));
			w1z = _mm_fnmadd_ps(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_z), _mm_fnmadd_ps(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_z), w1z));
			const __m128 s2_d1 = _mm_mul_ps(d1, invI2S), s2_d2 = _mm_mul_ps(d2, invI2S);
			w2x = _mm_fmadd_ps(s2_d1, _mm_loadu_ps(pt.invI2_r2xT1_x), _mm_fmadd_ps(s2_d2, _mm_loadu_ps(pt.invI2_r2xT2_x), w2x));
			w2y = _mm_fmadd_ps(s2_d1, _mm_loadu_ps(pt.invI2_r2xT1_y), _mm_fmadd_ps(s2_d2, _mm_loadu_ps(pt.invI2_r2xT2_y), w2y));
			w2z = _mm_fmadd_ps(s2_d1, _mm_loadu_ps(pt.invI2_r2xT1_z), _mm_fmadd_ps(s2_d2, _mm_loadu_ps(pt.invI2_r2xT2_z), w2z));
		}
	}

	const __m128 nx = _mm_loadu_ps(inBatch.nx), ny = _mm_loadu_ps(inBatch.ny), nz = _mm_loadu_ps(inBatch.nz);
	const __m128 nm1x = _mm_mul_ps(nx, invM1), nm1y = _mm_mul_ps(ny, invM1), nm1z = _mm_mul_ps(nz, invM1);
	const __m128 nm2x = _mm_mul_ps(nx, invM2), nm2y = _mm_mul_ps(ny, invM2), nm2z = _mm_mul_ps(nz, invM2);
	for (uint32_t i = 0; i < np; ++i)
	{
		PlayForgeAvx2Point4Gen &pt = ioPts[i];
		const __m128 jv = _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xN_z), w2z, _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xN_y), w2y, _mm_fnmadd_ps(_mm_loadu_ps(pt.r2xN_x), w2x,
			_mm_fmadd_ps(_mm_loadu_ps(pt.r1xN_z), w1z, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xN_y), w1y, _mm_fmadd_ps(_mm_loadu_ps(pt.r1xN_x), w1x,
				_mm_fmadd_ps(nz, _mm_sub_ps(v1z, v2z), _mm_fmadd_ps(ny, _mm_sub_ps(v1y, v2y), _mm_mul_ps(nx, _mm_sub_ps(v1x, v2x))))))))));
		const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
		const __m128 new_l = _mm_max_ps(zero, _mm_fmadd_ps(_mm_loadu_ps(pt.effMassN), _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN)), old_l));
		const __m128 dl = _mm_sub_ps(new_l, old_l);
		_mm_storeu_ps(pt.lambdaN, new_l);
		max_delta = _mm_max_ps(max_delta, Abs4(dl));
		v1x = _mm_fnmadd_ps(dl, nm1x, v1x); v1y = _mm_fnmadd_ps(dl, nm1y, v1y); v1z = _mm_fnmadd_ps(dl, nm1z, v1z);
		v2x = _mm_fmadd_ps(dl, nm2x, v2x);  v2y = _mm_fmadd_ps(dl, nm2y, v2y);  v2z = _mm_fmadd_ps(dl, nm2z, v2z);
		const __m128 s1 = _mm_mul_ps(dl, invI1S), s2 = _mm_mul_ps(dl, invI2S);
		w1x = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xN_x), w1x);
		w1y = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xN_y), w1y);
		w1z = _mm_fnmadd_ps(s1, _mm_loadu_ps(pt.invI1_r1xN_z), w1z);
		w2x = _mm_fmadd_ps(s2, _mm_loadu_ps(pt.invI2_r2xN_x), w2x);
		w2y = _mm_fmadd_ps(s2, _mm_loadu_ps(pt.invI2_r2xN_y), w2y);
		w2z = _mm_fmadd_ps(s2, _mm_loadu_ps(pt.invI2_r2xN_z), w2z);
	}

	const float max_d = HMax4(max_delta);
	const bool any_changed = (max_d > 0.0f);
	if (any_changed)
	{
		Scatter4(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		Scatter4(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}
	const float max_dv_g12 = HMax4(_mm_mul_ps(max_delta, _mm_max_ps(_mm_set1_ps(1.0f), _mm_add_ps(invM1, invM2))));
	const bool sig = inUseEps ? (max_dv_g12 > 1.0e-5f) : any_changed;
	if (inSolveStamp != 0u && sig)
	{
		MarkActiveStamps4(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, inSolveStamp);
		MarkActiveStamps4(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, inSolveStamp);
	}
	return sig;
}

bool SolveGen8Fused(
	const PlayForgeAvx2Batch4Gen &inA, PlayForgeAvx2Point4Gen *ioPtsA,
	const PlayForgeAvx2Batch4Gen &inB, PlayForgeAvx2Point4Gen *ioPtsB,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp)
{
	const __m256 zero = _mm256_setzero_ps();
	const __m256 invM1 = Load8(inA.invM1, inB.invM1);
	const __m256 invI1S = Load8(inA.invI1Scale, inB.invI1Scale);
	__m256 max_delta = zero;
	const uint32_t np = inA.numPoints;

	if (inA.dynMask2 == 0)
	{
		__m256 v1x, v1y, v1z, w1x, w1y, w1z;
		Gather8(ioBodies, inA.bodyIdx1, inA.dynMask1, inB.bodyIdx1, inB.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (inA.hasFriction)
		{
			const __m256 t1x = Load8(inA.t1x, inB.t1x), t1y = Load8(inA.t1y, inB.t1y), t1z = Load8(inA.t1z, inB.t1z);
			const __m256 t2x = Load8(inA.t2x, inB.t2x), t2y = Load8(inA.t2y, inB.t2y), t2z = Load8(inA.t2z, inB.t2z);
			const __m256 mu = Load8(inA.mu, inB.mu);
			for (uint32_t i = 0; i < np; ++i)
			{
				PlayForgeAvx2Point4Gen &ptA = ioPtsA[i], &ptB = ioPtsB[i];
				const __m256 jv1 = _mm256_fmadd_ps(Load8(ptA.r1xT1_z, ptB.r1xT1_z), w1z, _mm256_fmadd_ps(Load8(ptA.r1xT1_y, ptB.r1xT1_y), w1y, _mm256_fmadd_ps(Load8(ptA.r1xT1_x, ptB.r1xT1_x), w1x,
					_mm256_fmadd_ps(t1z, v1z, _mm256_fmadd_ps(t1y, v1y, _mm256_mul_ps(t1x, v1x))))));
				const __m256 jv2 = _mm256_fmadd_ps(Load8(ptA.r1xT2_z, ptB.r1xT2_z), w1z, _mm256_fmadd_ps(Load8(ptA.r1xT2_y, ptB.r1xT2_y), w1y, _mm256_fmadd_ps(Load8(ptA.r1xT2_x, ptB.r1xT2_x), w1x,
					_mm256_fmadd_ps(t2z, v1z, _mm256_fmadd_ps(t2y, v1y, _mm256_mul_ps(t2x, v1x))))));

				const __m256 old_l1 = Load8(ptA.lambdaF1, ptB.lambdaF1), old_l2 = Load8(ptA.lambdaF2, ptB.lambdaF2);
				__m256 l1 = _mm256_fmadd_ps(Load8(ptA.effMassF1, ptB.effMassF1), jv1, old_l1);
				__m256 l2 = _mm256_fmadd_ps(Load8(ptA.effMassF2, ptB.effMassF2), jv2, old_l2);
				ClampFriction8(l1, l2, mu, Load8(ptA.lambdaN, ptB.lambdaN), inUseEps);

				const __m256 d1 = _mm256_sub_ps(l1, old_l1), d2 = _mm256_sub_ps(l2, old_l2);
				Store8(ptA.lambdaF1, ptB.lambdaF1, l1);
				Store8(ptA.lambdaF2, ptB.lambdaF2, l2);
				max_delta = _mm256_max_ps(max_delta, _mm256_max_ps(Abs8(d1), Abs8(d2)));

				v1x = _mm256_fnmadd_ps(invM1, _mm256_fmadd_ps(t1x, d1, _mm256_mul_ps(t2x, d2)), v1x);
				v1y = _mm256_fnmadd_ps(invM1, _mm256_fmadd_ps(t1y, d1, _mm256_mul_ps(t2y, d2)), v1y);
				v1z = _mm256_fnmadd_ps(invM1, _mm256_fmadd_ps(t1z, d1, _mm256_mul_ps(t2z, d2)), v1z);
				const __m256 s1 = _mm256_mul_ps(d1, invI1S), s2 = _mm256_mul_ps(d2, invI1S);
				w1x = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xT1_x, ptB.invI1_r1xT1_x), _mm256_fnmadd_ps(s2, Load8(ptA.invI1_r1xT2_x, ptB.invI1_r1xT2_x), w1x));
				w1y = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xT1_y, ptB.invI1_r1xT1_y), _mm256_fnmadd_ps(s2, Load8(ptA.invI1_r1xT2_y, ptB.invI1_r1xT2_y), w1y));
				w1z = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xT1_z, ptB.invI1_r1xT1_z), _mm256_fnmadd_ps(s2, Load8(ptA.invI1_r1xT2_z, ptB.invI1_r1xT2_z), w1z));
			}
		}

		const __m256 nx = Load8(inA.nx, inB.nx), ny = Load8(inA.ny, inB.ny), nz = Load8(inA.nz, inB.nz);
		const __m256 nm1x = _mm256_mul_ps(nx, invM1), nm1y = _mm256_mul_ps(ny, invM1), nm1z = _mm256_mul_ps(nz, invM1);
		for (uint32_t i = 0; i < np; ++i)
		{
			PlayForgeAvx2Point4Gen &ptA = ioPtsA[i], &ptB = ioPtsB[i];
			const __m256 jv = _mm256_fmadd_ps(Load8(ptA.r1xN_z, ptB.r1xN_z), w1z, _mm256_fmadd_ps(Load8(ptA.r1xN_y, ptB.r1xN_y), w1y, _mm256_fmadd_ps(Load8(ptA.r1xN_x, ptB.r1xN_x), w1x,
				_mm256_fmadd_ps(nz, v1z, _mm256_fmadd_ps(ny, v1y, _mm256_mul_ps(nx, v1x))))));
			const __m256 old_l = Load8(ptA.lambdaN, ptB.lambdaN);
			const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(Load8(ptA.effMassN, ptB.effMassN), _mm256_sub_ps(jv, Load8(ptA.biasN, ptB.biasN)), old_l));
			const __m256 dl = _mm256_sub_ps(new_l, old_l);
			Store8(ptA.lambdaN, ptB.lambdaN, new_l);
			max_delta = _mm256_max_ps(max_delta, Abs8(dl));
			v1x = _mm256_fnmadd_ps(dl, nm1x, v1x); v1y = _mm256_fnmadd_ps(dl, nm1y, v1y); v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);
			const __m256 s1 = _mm256_mul_ps(dl, invI1S);
			w1x = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xN_x, ptB.invI1_r1xN_x), w1x);
			w1y = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xN_y, ptB.invI1_r1xN_y), w1y);
			w1z = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xN_z, ptB.invI1_r1xN_z), w1z);
		}

		const uint32_t chg = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ)));
		if ((chg & 0x0Fu) != 0u)
			Scatter4(ioBodies, inA.bodyIdx1, inA.dynMask1,
				_mm256_castps256_ps128(v1x), _mm256_castps256_ps128(v1y), _mm256_castps256_ps128(v1z),
				_mm256_castps256_ps128(w1x), _mm256_castps256_ps128(w1y), _mm256_castps256_ps128(w1z));
		if ((chg & 0xF0u) != 0u)
			Scatter4(ioBodies, inB.bodyIdx1, inB.dynMask1,
				_mm256_extractf128_ps(v1x, 1), _mm256_extractf128_ps(v1y, 1), _mm256_extractf128_ps(v1z, 1),
				_mm256_extractf128_ps(w1x, 1), _mm256_extractf128_ps(w1y, 1), _mm256_extractf128_ps(w1z, 1));
		const __m256 dv_scale_g81 = _mm256_max_ps(_mm256_set1_ps(1.0f), invM1);
		const uint32_t sig = inUseEps ? uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale_g81), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ))) : chg;
		if (inSolveStamp != 0u)
		{
			if ((sig & 0x0Fu) != 0u) MarkActiveStamps4(ioBodies, inA.bodyIdx1, inA.dynMask1, inSolveStamp);
			if ((sig & 0xF0u) != 0u) MarkActiveStamps4(ioBodies, inB.bodyIdx1, inB.dynMask1, inSolveStamp);
		}
		return sig != 0u;
	}

	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	Gather8(ioBodies, inA.bodyIdx1, inA.dynMask1, inB.bodyIdx1, inB.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	Gather8(ioBodies, inA.bodyIdx2, inA.dynMask2, inB.bodyIdx2, inB.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 invM2 = Load8(inA.invM2, inB.invM2);
	const __m256 invI2S = Load8(inA.invI2Scale, inB.invI2Scale);

	if (inA.hasFriction)
	{
		const __m256 t1x = Load8(inA.t1x, inB.t1x), t1y = Load8(inA.t1y, inB.t1y), t1z = Load8(inA.t1z, inB.t1z);
		const __m256 t2x = Load8(inA.t2x, inB.t2x), t2y = Load8(inA.t2y, inB.t2y), t2z = Load8(inA.t2z, inB.t2z);
		const __m256 mu = Load8(inA.mu, inB.mu);
		for (uint32_t i = 0; i < np; ++i)
		{
			PlayForgeAvx2Point4Gen &ptA = ioPtsA[i], &ptB = ioPtsB[i];
			const __m256 dvx = _mm256_sub_ps(v1x, v2x), dvy = _mm256_sub_ps(v1y, v2y), dvz = _mm256_sub_ps(v1z, v2z);
			const __m256 jv1 = _mm256_fnmadd_ps(Load8(ptA.r2xT1_z, ptB.r2xT1_z), w2z, _mm256_fnmadd_ps(Load8(ptA.r2xT1_y, ptB.r2xT1_y), w2y, _mm256_fnmadd_ps(Load8(ptA.r2xT1_x, ptB.r2xT1_x), w2x,
				_mm256_fmadd_ps(Load8(ptA.r1xT1_z, ptB.r1xT1_z), w1z, _mm256_fmadd_ps(Load8(ptA.r1xT1_y, ptB.r1xT1_y), w1y, _mm256_fmadd_ps(Load8(ptA.r1xT1_x, ptB.r1xT1_x), w1x,
					_mm256_fmadd_ps(t1z, dvz, _mm256_fmadd_ps(t1y, dvy, _mm256_mul_ps(t1x, dvx)))))))));
			const __m256 jv2 = _mm256_fnmadd_ps(Load8(ptA.r2xT2_z, ptB.r2xT2_z), w2z, _mm256_fnmadd_ps(Load8(ptA.r2xT2_y, ptB.r2xT2_y), w2y, _mm256_fnmadd_ps(Load8(ptA.r2xT2_x, ptB.r2xT2_x), w2x,
				_mm256_fmadd_ps(Load8(ptA.r1xT2_z, ptB.r1xT2_z), w1z, _mm256_fmadd_ps(Load8(ptA.r1xT2_y, ptB.r1xT2_y), w1y, _mm256_fmadd_ps(Load8(ptA.r1xT2_x, ptB.r1xT2_x), w1x,
					_mm256_fmadd_ps(t2z, dvz, _mm256_fmadd_ps(t2y, dvy, _mm256_mul_ps(t2x, dvx)))))))));

			const __m256 old_l1 = Load8(ptA.lambdaF1, ptB.lambdaF1), old_l2 = Load8(ptA.lambdaF2, ptB.lambdaF2);
			__m256 l1 = _mm256_fmadd_ps(Load8(ptA.effMassF1, ptB.effMassF1), jv1, old_l1);
			__m256 l2 = _mm256_fmadd_ps(Load8(ptA.effMassF2, ptB.effMassF2), jv2, old_l2);
			ClampFriction8(l1, l2, mu, Load8(ptA.lambdaN, ptB.lambdaN), inUseEps);

			const __m256 d1 = _mm256_sub_ps(l1, old_l1), d2 = _mm256_sub_ps(l2, old_l2);
			Store8(ptA.lambdaF1, ptB.lambdaF1, l1);
			Store8(ptA.lambdaF2, ptB.lambdaF2, l2);
			max_delta = _mm256_max_ps(max_delta, _mm256_max_ps(Abs8(d1), Abs8(d2)));

			const __m256 lix = _mm256_fmadd_ps(t1x, d1, _mm256_mul_ps(t2x, d2));
			const __m256 liy = _mm256_fmadd_ps(t1y, d1, _mm256_mul_ps(t2y, d2));
			const __m256 liz = _mm256_fmadd_ps(t1z, d1, _mm256_mul_ps(t2z, d2));
			v1x = _mm256_fnmadd_ps(invM1, lix, v1x); v1y = _mm256_fnmadd_ps(invM1, liy, v1y); v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm256_fmadd_ps(invM2, lix, v2x);  v2y = _mm256_fmadd_ps(invM2, liy, v2y);  v2z = _mm256_fmadd_ps(invM2, liz, v2z);

			const __m256 s1_d1 = _mm256_mul_ps(d1, invI1S), s1_d2 = _mm256_mul_ps(d2, invI1S);
			w1x = _mm256_fnmadd_ps(s1_d1, Load8(ptA.invI1_r1xT1_x, ptB.invI1_r1xT1_x), _mm256_fnmadd_ps(s1_d2, Load8(ptA.invI1_r1xT2_x, ptB.invI1_r1xT2_x), w1x));
			w1y = _mm256_fnmadd_ps(s1_d1, Load8(ptA.invI1_r1xT1_y, ptB.invI1_r1xT1_y), _mm256_fnmadd_ps(s1_d2, Load8(ptA.invI1_r1xT2_y, ptB.invI1_r1xT2_y), w1y));
			w1z = _mm256_fnmadd_ps(s1_d1, Load8(ptA.invI1_r1xT1_z, ptB.invI1_r1xT1_z), _mm256_fnmadd_ps(s1_d2, Load8(ptA.invI1_r1xT2_z, ptB.invI1_r1xT2_z), w1z));
			const __m256 s2_d1 = _mm256_mul_ps(d1, invI2S), s2_d2 = _mm256_mul_ps(d2, invI2S);
			w2x = _mm256_fmadd_ps(s2_d1, Load8(ptA.invI2_r2xT1_x, ptB.invI2_r2xT1_x), _mm256_fmadd_ps(s2_d2, Load8(ptA.invI2_r2xT2_x, ptB.invI2_r2xT2_x), w2x));
			w2y = _mm256_fmadd_ps(s2_d1, Load8(ptA.invI2_r2xT1_y, ptB.invI2_r2xT1_y), _mm256_fmadd_ps(s2_d2, Load8(ptA.invI2_r2xT2_y, ptB.invI2_r2xT2_y), w2y));
			w2z = _mm256_fmadd_ps(s2_d1, Load8(ptA.invI2_r2xT1_z, ptB.invI2_r2xT1_z), _mm256_fmadd_ps(s2_d2, Load8(ptA.invI2_r2xT2_z, ptB.invI2_r2xT2_z), w2z));
		}
	}

	const __m256 nx = Load8(inA.nx, inB.nx), ny = Load8(inA.ny, inB.ny), nz = Load8(inA.nz, inB.nz);
	const __m256 nm1x = _mm256_mul_ps(nx, invM1), nm1y = _mm256_mul_ps(ny, invM1), nm1z = _mm256_mul_ps(nz, invM1);
	const __m256 nm2x = _mm256_mul_ps(nx, invM2), nm2y = _mm256_mul_ps(ny, invM2), nm2z = _mm256_mul_ps(nz, invM2);
	for (uint32_t i = 0; i < np; ++i)
	{
		PlayForgeAvx2Point4Gen &ptA = ioPtsA[i], &ptB = ioPtsB[i];
		const __m256 jv = _mm256_fnmadd_ps(Load8(ptA.r2xN_z, ptB.r2xN_z), w2z, _mm256_fnmadd_ps(Load8(ptA.r2xN_y, ptB.r2xN_y), w2y, _mm256_fnmadd_ps(Load8(ptA.r2xN_x, ptB.r2xN_x), w2x,
			_mm256_fmadd_ps(Load8(ptA.r1xN_z, ptB.r1xN_z), w1z, _mm256_fmadd_ps(Load8(ptA.r1xN_y, ptB.r1xN_y), w1y, _mm256_fmadd_ps(Load8(ptA.r1xN_x, ptB.r1xN_x), w1x,
				_mm256_fmadd_ps(nz, _mm256_sub_ps(v1z, v2z), _mm256_fmadd_ps(ny, _mm256_sub_ps(v1y, v2y), _mm256_mul_ps(nx, _mm256_sub_ps(v1x, v2x))))))))));
		const __m256 old_l = Load8(ptA.lambdaN, ptB.lambdaN);
		const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(Load8(ptA.effMassN, ptB.effMassN), _mm256_sub_ps(jv, Load8(ptA.biasN, ptB.biasN)), old_l));
		const __m256 dl = _mm256_sub_ps(new_l, old_l);
		Store8(ptA.lambdaN, ptB.lambdaN, new_l);
		max_delta = _mm256_max_ps(max_delta, Abs8(dl));
		v1x = _mm256_fnmadd_ps(dl, nm1x, v1x); v1y = _mm256_fnmadd_ps(dl, nm1y, v1y); v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);
		v2x = _mm256_fmadd_ps(dl, nm2x, v2x);  v2y = _mm256_fmadd_ps(dl, nm2y, v2y);  v2z = _mm256_fmadd_ps(dl, nm2z, v2z);
		const __m256 s1 = _mm256_mul_ps(dl, invI1S), s2 = _mm256_mul_ps(dl, invI2S);
		w1x = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xN_x, ptB.invI1_r1xN_x), w1x);
		w1y = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xN_y, ptB.invI1_r1xN_y), w1y);
		w1z = _mm256_fnmadd_ps(s1, Load8(ptA.invI1_r1xN_z, ptB.invI1_r1xN_z), w1z);
		w2x = _mm256_fmadd_ps(s2, Load8(ptA.invI2_r2xN_x, ptB.invI2_r2xN_x), w2x);
		w2y = _mm256_fmadd_ps(s2, Load8(ptA.invI2_r2xN_y, ptB.invI2_r2xN_y), w2y);
		w2z = _mm256_fmadd_ps(s2, Load8(ptA.invI2_r2xN_z, ptB.invI2_r2xN_z), w2z);
	}

	const uint32_t chg = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ)));
	if ((chg & 0x0Fu) != 0u)
	{
		Scatter4(ioBodies, inA.bodyIdx1, inA.dynMask1,
			_mm256_castps256_ps128(v1x), _mm256_castps256_ps128(v1y), _mm256_castps256_ps128(v1z),
			_mm256_castps256_ps128(w1x), _mm256_castps256_ps128(w1y), _mm256_castps256_ps128(w1z));
		Scatter4(ioBodies, inA.bodyIdx2, inA.dynMask2,
			_mm256_castps256_ps128(v2x), _mm256_castps256_ps128(v2y), _mm256_castps256_ps128(v2z),
			_mm256_castps256_ps128(w2x), _mm256_castps256_ps128(w2y), _mm256_castps256_ps128(w2z));
	}
	if ((chg & 0xF0u) != 0u)
	{
		Scatter4(ioBodies, inB.bodyIdx1, inB.dynMask1,
			_mm256_extractf128_ps(v1x, 1), _mm256_extractf128_ps(v1y, 1), _mm256_extractf128_ps(v1z, 1),
			_mm256_extractf128_ps(w1x, 1), _mm256_extractf128_ps(w1y, 1), _mm256_extractf128_ps(w1z, 1));
		Scatter4(ioBodies, inB.bodyIdx2, inB.dynMask2,
			_mm256_extractf128_ps(v2x, 1), _mm256_extractf128_ps(v2y, 1), _mm256_extractf128_ps(v2z, 1),
			_mm256_extractf128_ps(w2x, 1), _mm256_extractf128_ps(w2y, 1), _mm256_extractf128_ps(w2z, 1));
	}
	const __m256 dv_scale_g812 = _mm256_max_ps(_mm256_set1_ps(1.0f), _mm256_add_ps(invM1, invM2));
	const uint32_t sig = inUseEps ? uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale_g812), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ))) : chg;
	if (inSolveStamp != 0u)
	{
		if ((sig & 0x0Fu) != 0u)
		{
			MarkActiveStamps4(ioBodies, inA.bodyIdx1, inA.dynMask1, inSolveStamp);
			MarkActiveStamps4(ioBodies, inA.bodyIdx2, inA.dynMask2, inSolveStamp);
		}
		if ((sig & 0xF0u) != 0u)
		{
			MarkActiveStamps4(ioBodies, inB.bodyIdx1, inB.dynMask1, inSolveStamp);
			MarkActiveStamps4(ioBodies, inB.bodyIdx2, inB.dynMask2, inSolveStamp);
		}
	}
	return sig != 0u;
}

} // anonymous namespace

void PlayForgeAvx2Store4F16(const float in4[4], uint16_t out4[4])
{
	const __m128 v = _mm_loadu_ps(in4);
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out4), _mm_cvtps_ph(v, _MM_FROUND_TO_NEAREST_INT));
}

void PlayForgeAvx2Load4F16(const uint16_t in4[4], float out4[4])
{
	const __m128i h = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in4));
	_mm_storeu_ps(out4, _mm_cvtph_ps(h));
}

void PlayForgeAvx2WarmStartIso4Fp16(
	PlayForgeAvx2Batch4Iso &ioBatch,
	PlayForgeAvx2Point4IsoFp16 *ioPts,
	PlayForgeAvx2SolverBody *ioBodies,
	float inWarmStartImpulseRatio,
	bool inAnyNormal,
	bool inAnyFriction)
{
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = (inWarmStartImpulseRatio != 1.0f) ? 0x0Fu : 0u;
	if (!inAnyNormal && !inAnyFriction)
		return;

	const __m128 ratio = _mm_set1_ps(inWarmStartImpulseRatio);
	const __m128 invM1 = _mm_loadu_ps(ioBatch.invM1);
	const __m128 invI1 = _mm_loadu_ps(ioBatch.invI1);
	const __m128 nx = _mm_loadu_ps(ioBatch.nx), ny = _mm_loadu_ps(ioBatch.ny), nz = _mm_loadu_ps(ioBatch.nz);
	const __m128 t1x = _mm_loadu_ps(ioBatch.t1x), t1y = _mm_loadu_ps(ioBatch.t1y), t1z = _mm_loadu_ps(ioBatch.t1z);
	const __m128 t2x = _mm_loadu_ps(ioBatch.t2x), t2y = _mm_loadu_ps(ioBatch.t2y), t2z = _mm_loadu_ps(ioBatch.t2z);
	const uint32_t np = ioBatch.numPoints;
	const bool do_f = inAnyFriction && (ioBatch.hasFriction != 0u);

	__m128 dv1x = _mm_setzero_ps(), dv1y = _mm_setzero_ps(), dv1z = _mm_setzero_ps();
	__m128 dw1x = _mm_setzero_ps(), dw1y = _mm_setzero_ps(), dw1z = _mm_setzero_ps();
	__m128 dw2x = _mm_setzero_ps(), dw2y = _mm_setzero_ps(), dw2z = _mm_setzero_ps();
	const bool has2 = (ioBatch.dynMask2 != 0u);

	for (uint32_t i = 0; i < np; ++i)
	{
		PlayForgeAvx2Point4IsoFp16 &pt = ioPts[i];
		if (inAnyNormal)
		{
			const __m128 ln = _mm_mul_ps(_mm_loadu_ps(pt.lambdaN), ratio);
			_mm_storeu_ps(pt.lambdaN, ln);
			dv1x = _mm_fmadd_ps(nx, ln, dv1x);
			dv1y = _mm_fmadd_ps(ny, ln, dv1y);
			dv1z = _mm_fmadd_ps(nz, ln, dv1z);
			dw1x = _mm_fmadd_ps(LoadArm4(pt.r1xN_x), ln, dw1x);
			dw1y = _mm_fmadd_ps(LoadArm4(pt.r1xN_y), ln, dw1y);
			dw1z = _mm_fmadd_ps(LoadArm4(pt.r1xN_z), ln, dw1z);
			if (has2)
			{
				dw2x = _mm_fmadd_ps(LoadArm4(pt.r2xN_x), ln, dw2x);
				dw2y = _mm_fmadd_ps(LoadArm4(pt.r2xN_y), ln, dw2y);
				dw2z = _mm_fmadd_ps(LoadArm4(pt.r2xN_z), ln, dw2z);
			}
		}
		if (do_f)
		{
			const __m128 lf1 = _mm_mul_ps(_mm_loadu_ps(pt.lambdaF1), ratio);
			const __m128 lf2 = _mm_mul_ps(_mm_loadu_ps(pt.lambdaF2), ratio);
			_mm_storeu_ps(pt.lambdaF1, lf1);
			_mm_storeu_ps(pt.lambdaF2, lf2);
			dv1x = _mm_fmadd_ps(t1x, lf1, _mm_fmadd_ps(t2x, lf2, dv1x));
			dv1y = _mm_fmadd_ps(t1y, lf1, _mm_fmadd_ps(t2y, lf2, dv1y));
			dv1z = _mm_fmadd_ps(t1z, lf1, _mm_fmadd_ps(t2z, lf2, dv1z));
			dw1x = _mm_fmadd_ps(LoadArm4(pt.r1xT1_x), lf1, _mm_fmadd_ps(LoadArm4(pt.r1xT2_x), lf2, dw1x));
			dw1y = _mm_fmadd_ps(LoadArm4(pt.r1xT1_y), lf1, _mm_fmadd_ps(LoadArm4(pt.r1xT2_y), lf2, dw1y));
			dw1z = _mm_fmadd_ps(LoadArm4(pt.r1xT1_z), lf1, _mm_fmadd_ps(LoadArm4(pt.r1xT2_z), lf2, dw1z));
			if (has2)
			{
				dw2x = _mm_fmadd_ps(LoadArm4(pt.r2xT1_x), lf1, _mm_fmadd_ps(LoadArm4(pt.r2xT2_x), lf2, dw2x));
				dw2y = _mm_fmadd_ps(LoadArm4(pt.r2xT1_y), lf1, _mm_fmadd_ps(LoadArm4(pt.r2xT2_y), lf2, dw2y));
				dw2z = _mm_fmadd_ps(LoadArm4(pt.r2xT1_z), lf1, _mm_fmadd_ps(LoadArm4(pt.r2xT2_z), lf2, dw2z));
			}
		}
	}

	if (ioBatch.dynMask1 != 0u)
	{
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		Gather4(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
		v1x = _mm_fnmadd_ps(invM1, dv1x, v1x);
		v1y = _mm_fnmadd_ps(invM1, dv1y, v1y);
		v1z = _mm_fnmadd_ps(invM1, dv1z, v1z);
		w1x = _mm_fnmadd_ps(invI1, dw1x, w1x);
		w1y = _mm_fnmadd_ps(invI1, dw1y, w1y);
		w1z = _mm_fnmadd_ps(invI1, dw1z, w1z);
		Scatter4(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	}
	if (has2)
	{
		const __m128 invM2 = _mm_loadu_ps(ioBatch.invM2);
		const __m128 invI2 = _mm_loadu_ps(ioBatch.invI2);
		__m128 v2x, v2y, v2z, w2x, w2y, w2z;
		Gather4(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
		v2x = _mm_fmadd_ps(invM2, dv1x, v2x);
		v2y = _mm_fmadd_ps(invM2, dv1y, v2y);
		v2z = _mm_fmadd_ps(invM2, dv1z, v2z);
		w2x = _mm_fmadd_ps(invI2, dw2x, w2x);
		w2y = _mm_fmadd_ps(invI2, dw2y, w2y);
		w2z = _mm_fmadd_ps(invI2, dw2z, w2z);
		Scatter4(ioBodies, ioBatch.bodyIdx2, ioBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}
}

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
	const void *inMaterializeCtx)
{
	bool any = false;
	for (uint32_t b = inBegin; b < inEnd; )
	{
		PlayForgeAvx2Batch4Iso &bA = ioBatches[b];
		if ((bA.allPoseStatic & 2u) != 0u)
		{
			if (TrySkipDeferredIso4(bA, ioBodies, inUseEps, inSolveStamp, inAllowSkip))
			{
				++b;
				continue;
			}
			inMaterializeFn(inMaterializeCtx, bA, ioPts + bA.firstPoint);
		}
		else if (CanSkipIso(bA, ioBodies, inAllowSkip))
		{
			++b;
			continue;
		}
		if (inIsBodyDisjoint && (b + 1u) < inEnd)
		{
			PlayForgeAvx2Batch4Iso &bB = ioBatches[b + 1u];
			bool skipB = false;
			if ((bB.allPoseStatic & 2u) != 0u)
			{
				if (TrySkipDeferredIso4(bB, ioBodies, inUseEps, inSolveStamp, inAllowSkip))
					skipB = true;
				else
					inMaterializeFn(inMaterializeCtx, bB, ioPts + bB.firstPoint);
			}
			else if (CanSkipIso(bB, ioBodies, inAllowSkip))
			{
				skipB = true;
			}
			if (skipB)
			{
				any |= SolveIso4Fma(bA, ioPts + bA.firstPoint, ioBodies, inUseEps, inSolveStamp);
				b += 2u;
				continue;
			}
			if (bA.numPoints == bB.numPoints &&
				(bA.dynMask2 == 0u) == (bB.dynMask2 == 0u) &&
				bA.hasFriction == bB.hasFriction)
			{
				if (inPrefetch && (b + 2u) < inEnd)
				{
					const PlayForgeAvx2Batch4Iso &nb = ioBatches[b + 2u];
					for (uint32_t lane = 0; lane < 4u; ++lane)
					{
						PrefetchWriteT0(&ioBodies[nb.bodyIdx1[lane]]);
						if ((nb.dynMask2 & (1u << lane)) != 0u)
							PrefetchWriteT0(&ioBodies[nb.bodyIdx2[lane]]);
					}
					if ((nb.allPoseStatic & 2u) == 0u)
					{
						const char *pf_pt = reinterpret_cast<const char *>(ioPts + nb.firstPoint);
						PrefetchT0(pf_pt);
						PrefetchT0(pf_pt + 64);
						PrefetchT0(pf_pt + 128);
						PrefetchT0(pf_pt + 192);
					}
					if ((b + 3u) < inEnd)
					{
						const PlayForgeAvx2Batch4Iso &nb3 = ioBatches[b + 3u];
						for (uint32_t lane = 0; lane < 4u; ++lane)
						{
							PrefetchWriteT0(&ioBodies[nb3.bodyIdx1[lane]]);
							if ((nb3.dynMask2 & (1u << lane)) != 0u)
								PrefetchWriteT0(&ioBodies[nb3.bodyIdx2[lane]]);
						}
					}
				}
				any |= SolveIso8Fused(bA, ioPts + bA.firstPoint, bB, ioPts + bB.firstPoint, ioBodies, inUseEps, inSolveStamp);
				b += 2u;
				continue;
			}
		}
		if (inPrefetch && (b + 1u) < inEnd)
		{
			const PlayForgeAvx2Batch4Iso &nb = ioBatches[b + 1u];
			for (uint32_t lane = 0; lane < 4u; ++lane)
			{
				PrefetchWriteT0(&ioBodies[nb.bodyIdx1[lane]]);
				if ((nb.dynMask2 & (1u << lane)) != 0u)
					PrefetchWriteT0(&ioBodies[nb.bodyIdx2[lane]]);
			}
			if ((nb.allPoseStatic & 2u) == 0u)
			{
				const char *pf_pt = reinterpret_cast<const char *>(ioPts + nb.firstPoint);
				PrefetchT0(pf_pt);
				PrefetchT0(pf_pt + 64);
				PrefetchT0(pf_pt + 128);
				PrefetchT0(pf_pt + 192);
			}
		}
		any |= SolveIso4Fma(bA, ioPts + bA.firstPoint, ioBodies, inUseEps, inSolveStamp);
		++b;
	}
	return any;
}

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
	bool inPrefetch)
{
	bool any = false;
	for (uint32_t b = inBegin; b < inEnd; )
	{
		PlayForgeAvx2Batch4Iso &bA = ioBatches[b];
		if (CanSkipIso(bA, ioBodies, inAllowSkip))
		{
			++b;
			continue;
		}
		if (inIsBodyDisjoint && (b + 1u) < inEnd)
		{
			PlayForgeAvx2Batch4Iso &bB = ioBatches[b + 1u];
			if (CanSkipIso(bB, ioBodies, inAllowSkip))
			{
				any |= SolveIso4Fma(bA, ioPts + bA.firstPoint, ioBodies, inUseEps, inSolveStamp);
				b += 2u;
				continue;
			}
			if (bA.numPoints == bB.numPoints &&
				(bA.dynMask2 == 0u) == (bB.dynMask2 == 0u) &&
				bA.hasFriction == bB.hasFriction)
			{
				if (inPrefetch && (b + 2u) < inEnd)
				{
					const PlayForgeAvx2Batch4Iso &nb = ioBatches[b + 2u];
					for (uint32_t lane = 0; lane < 4u; ++lane)
					{
						PrefetchWriteT0(&ioBodies[nb.bodyIdx1[lane]]);
						if ((nb.dynMask2 & (1u << lane)) != 0u)
							PrefetchWriteT0(&ioBodies[nb.bodyIdx2[lane]]);
					}
					if ((nb.allPoseStatic & 2u) == 0u)
					{
						const char *pf_pt = reinterpret_cast<const char *>(ioPts + nb.firstPoint);
						PrefetchT0(pf_pt);
						PrefetchT0(pf_pt + 64);
						PrefetchT0(pf_pt + 128);
						PrefetchT0(pf_pt + 192);
					}
					if ((b + 3u) < inEnd)
					{
						const PlayForgeAvx2Batch4Iso &nb3 = ioBatches[b + 3u];
						for (uint32_t lane = 0; lane < 4u; ++lane)
						{
							PrefetchWriteT0(&ioBodies[nb3.bodyIdx1[lane]]);
							if ((nb3.dynMask2 & (1u << lane)) != 0u)
								PrefetchWriteT0(&ioBodies[nb3.bodyIdx2[lane]]);
						}
					}
				}
				any |= SolveIso8Fused(bA, ioPts + bA.firstPoint, bB, ioPts + bB.firstPoint, ioBodies, inUseEps, inSolveStamp);
				b += 2u;
				continue;
			}
		}
		if (inPrefetch && (b + 1u) < inEnd)
		{
			const PlayForgeAvx2Batch4Iso &nb = ioBatches[b + 1u];
			for (uint32_t lane = 0; lane < 4u; ++lane)
			{
				PrefetchWriteT0(&ioBodies[nb.bodyIdx1[lane]]);
				if ((nb.dynMask2 & (1u << lane)) != 0u)
					PrefetchWriteT0(&ioBodies[nb.bodyIdx2[lane]]);
			}
			if ((nb.allPoseStatic & 2u) == 0u)
			{
				const char *pf_pt = reinterpret_cast<const char *>(ioPts + nb.firstPoint);
				PrefetchT0(pf_pt);
				PrefetchT0(pf_pt + 64);
				PrefetchT0(pf_pt + 128);
				PrefetchT0(pf_pt + 192);
			}
		}
		any |= SolveIso4Fma(bA, ioPts + bA.firstPoint, ioBodies, inUseEps, inSolveStamp);
		++b;
	}
	return any;
}

bool PlayForgeAvx2SolveGenRange(
	const PlayForgeAvx2Batch4Gen *inBatches,
	PlayForgeAvx2Point4Gen *ioPts,
	uint32_t inBegin,
	uint32_t inEnd,
	bool inIsBodyDisjoint,
	PlayForgeAvx2SolverBody *ioBodies,
	bool inUseEps,
	uint32_t inSolveStamp,
	bool inPrefetch)
{
	bool any = false;
	for (uint32_t b = inBegin; b < inEnd; )
	{
		const PlayForgeAvx2Batch4Gen &bA = inBatches[b];
		if (inIsBodyDisjoint && (b + 1u) < inEnd)
		{
			const PlayForgeAvx2Batch4Gen &bB = inBatches[b + 1u];
			if (bA.numPoints == bB.numPoints &&
				(bA.dynMask2 == 0u) == (bB.dynMask2 == 0u) &&
				bA.hasFriction == bB.hasFriction)
			{
				if (inPrefetch && (b + 2u) < inEnd)
				{
					const PlayForgeAvx2Batch4Gen &nb = inBatches[b + 2u];
					for (uint32_t lane = 0; lane < 4u; ++lane)
					{
						PrefetchWriteT0(&ioBodies[nb.bodyIdx1[lane]]);
						if ((nb.dynMask2 & (1u << lane)) != 0u)
							PrefetchWriteT0(&ioBodies[nb.bodyIdx2[lane]]);
					}
					const char *pf_pt = reinterpret_cast<const char *>(ioPts + nb.firstPoint);
					PrefetchT0(pf_pt);
					PrefetchT0(pf_pt + 64);
					PrefetchT0(pf_pt + 128);
					PrefetchT0(pf_pt + 192);
					if ((b + 3u) < inEnd)
					{
						const PlayForgeAvx2Batch4Gen &nb3 = inBatches[b + 3u];
						for (uint32_t lane = 0; lane < 4u; ++lane)
						{
							PrefetchWriteT0(&ioBodies[nb3.bodyIdx1[lane]]);
							if ((nb3.dynMask2 & (1u << lane)) != 0u)
								PrefetchWriteT0(&ioBodies[nb3.bodyIdx2[lane]]);
						}
					}
				}
				any |= SolveGen8Fused(bA, ioPts + bA.firstPoint, bB, ioPts + bB.firstPoint, ioBodies, inUseEps, inSolveStamp);
				b += 2u;
				continue;
			}
		}
		if (inPrefetch && (b + 1u) < inEnd)
		{
			const PlayForgeAvx2Batch4Gen &nb = inBatches[b + 1u];
			for (uint32_t lane = 0; lane < 4u; ++lane)
			{
				PrefetchWriteT0(&ioBodies[nb.bodyIdx1[lane]]);
				if ((nb.dynMask2 & (1u << lane)) != 0u)
					PrefetchWriteT0(&ioBodies[nb.bodyIdx2[lane]]);
			}
			const char *pf_pt = reinterpret_cast<const char *>(ioPts + nb.firstPoint);
			PrefetchT0(pf_pt);
			PrefetchT0(pf_pt + 64);
			PrefetchT0(pf_pt + 128);
			PrefetchT0(pf_pt + 192);
		}
		any |= SolveGen4Fma(bA, ioPts + bA.firstPoint, ioBodies, inUseEps, inSolveStamp);
		++b;
	}
	return any;
}

void PlayForgeAvx2ConvexHullSupportSoA(
	const float *inX, const float *inY, const float *inZ, uint32_t inPaddedCount,
	float inDx, float inDy, float inDz, float outXYZ[3])
{
	if (inPaddedCount == 0u)
	{
		outXYZ[0] = outXYZ[1] = outXYZ[2] = 0.0f;
		return;
	}
	const __m256 dx = _mm256_set1_ps(inDx);
	const __m256 dy = _mm256_set1_ps(inDy);
	const __m256 dz = _mm256_set1_ps(inDz);

	auto eval_dot8 = [&](uint32_t inOffset) -> __m256 {
		return _mm256_fmadd_ps(_mm256_loadu_ps(inX + inOffset), dx,
			_mm256_fmadd_ps(_mm256_loadu_ps(inY + inOffset), dy,
				_mm256_mul_ps(_mm256_loadu_ps(inZ + inOffset), dz)));
	};

	auto hmax8_bcast = [](__m256 inV) -> __m256 {
		const __m128 hi = _mm256_extractf128_ps(inV, 1);
		const __m128 m4 = _mm_max_ps(_mm256_castps256_ps128(inV), hi);
		const __m128 m2 = _mm_max_ps(m4, _mm_movehl_ps(m4, m4));
		const __m128 m1 = _mm_max_ss(m2, _mm_shuffle_ps(m2, m2, 1));
		return _mm256_broadcastss_ps(m1);
	};

	if (inPaddedCount == 8u)
	{
		const __m256 d0 = eval_dot8(0u);
		const __m256 vmax = hmax8_bcast(d0);
		const uint32_t mask = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(d0, vmax, _CMP_EQ_OQ)));
		const uint32_t idx = mask != 0u ? Ctz32(mask) : 0u;
		outXYZ[0] = inX[idx]; outXYZ[1] = inY[idx]; outXYZ[2] = inZ[idx];
		return;
	}
	if (inPaddedCount == 16u)
	{
		const __m256 d0 = eval_dot8(0u);
		const __m256 d1 = eval_dot8(8u);
		const __m256 vmax = hmax8_bcast(_mm256_max_ps(d0, d1));
		const uint32_t m0 = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(d0, vmax, _CMP_EQ_OQ)));
		if (m0 != 0u)
		{
			const uint32_t idx = Ctz32(m0);
			outXYZ[0] = inX[idx]; outXYZ[1] = inY[idx]; outXYZ[2] = inZ[idx];
			return;
		}
		const uint32_t m1 = uint32_t(_mm256_movemask_ps(_mm256_cmp_ps(d1, vmax, _CMP_EQ_OQ)));
		const uint32_t idx = m1 != 0u ? (8u + Ctz32(m1)) : 0u;
		outXYZ[0] = inX[idx]; outXYZ[1] = inY[idx]; outXYZ[2] = inZ[idx];
		return;
	}

	const __m256i step8 = _mm256_set1_epi32(8);
	__m256i cur_idx = _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7);
	__m256 best_dot = eval_dot8(0u);
	__m256i best_idx = cur_idx;
	for (uint32_t i = 8u; i < inPaddedCount; i += 8u)
	{
		cur_idx = _mm256_add_epi32(cur_idx, step8);
		const __m256 dot = eval_dot8(i);
		const __m256 gt = _mm256_cmp_ps(dot, best_dot, _CMP_GT_OQ);
		best_dot = _mm256_blendv_ps(best_dot, dot, gt);
		best_idx = _mm256_blendv_epi8(best_idx, cur_idx, _mm256_castps_si256(gt));
	}
	alignas(32) float dots[8];
	alignas(32) int32_t idxs[8];
	_mm256_store_ps(dots, best_dot);
	_mm256_store_si256(reinterpret_cast<__m256i *>(idxs), best_idx);
	float bd = dots[0];
	uint32_t bi = uint32_t(idxs[0]);
	for (uint32_t k = 1u; k < 8u; ++k)
	{
		if (dots[k] > bd || (dots[k] == bd && uint32_t(idxs[k]) < bi))
		{
			bd = dots[k];
			bi = uint32_t(idxs[k]);
		}
	}
	outXYZ[0] = inX[bi]; outXYZ[1] = inY[bi]; outXYZ[2] = inZ[bi];
}

float PlayForgeAvx2ConvexHullMaxDotSoA(
	const float *inX, const float *inY, const float *inZ, uint32_t inPaddedCount,
	float inDx, float inDy, float inDz)
{
	const __m256 dx = _mm256_set1_ps(inDx);
	const __m256 dy = _mm256_set1_ps(inDy);
	const __m256 dz = _mm256_set1_ps(inDz);
	__m256 best = _mm256_set1_ps(-FLT_MAX);
	for (uint32_t i = 0; i < inPaddedCount; i += 8u)
	{
		const __m256 dot = _mm256_fmadd_ps(_mm256_loadu_ps(inX + i), dx,
			_mm256_fmadd_ps(_mm256_loadu_ps(inY + i), dy,
				_mm256_mul_ps(_mm256_loadu_ps(inZ + i), dz)));
		best = _mm256_max_ps(best, dot);
	}
	const __m128 hi = _mm256_extractf128_ps(best, 1);
	const __m128 m4 = _mm_max_ps(_mm256_castps256_ps128(best), hi);
	const __m128 m2 = _mm_max_ps(m4, _mm_movehl_ps(m4, m4));
	const __m128 m1 = _mm_max_ss(m2, _mm_shuffle_ps(m2, m2, 1));
	return _mm_cvtss_f32(m1);
}

bool PlayForgeAvx2TriangleOutsideHullPlanesSoA(
	const float *inNX, const float *inNY, const float *inNZ, const float *inC, uint32_t inPaddedCount,
	const float inV0[3], const float inV1[3], const float inV2[3], float inMaxSep)
{
	const __m256 v0x = _mm256_set1_ps(inV0[0]), v0y = _mm256_set1_ps(inV0[1]), v0z = _mm256_set1_ps(inV0[2]);
	const __m256 v1x = _mm256_set1_ps(inV1[0]), v1y = _mm256_set1_ps(inV1[1]), v1z = _mm256_set1_ps(inV1[2]);
	const __m256 v2x = _mm256_set1_ps(inV2[0]), v2y = _mm256_set1_ps(inV2[1]), v2z = _mm256_set1_ps(inV2[2]);
	const __m256 vsep = _mm256_set1_ps(inMaxSep);
	for (uint32_t i = 0; i < inPaddedCount; i += 8u)
	{
		const __m256 nx = _mm256_loadu_ps(inNX + i);
		const __m256 ny = _mm256_loadu_ps(inNY + i);
		const __m256 nz = _mm256_loadu_ps(inNZ + i);
		const __m256 c  = _mm256_loadu_ps(inC + i);
		const __m256 d0 = _mm256_fmadd_ps(nx, v0x, _mm256_fmadd_ps(ny, v0y, _mm256_fmadd_ps(nz, v0z, c)));
		const __m256 d1 = _mm256_fmadd_ps(nx, v1x, _mm256_fmadd_ps(ny, v1y, _mm256_fmadd_ps(nz, v1z, c)));
		const __m256 d2 = _mm256_fmadd_ps(nx, v2x, _mm256_fmadd_ps(ny, v2y, _mm256_fmadd_ps(nz, v2z, c)));
		const __m256 dmin = _mm256_min_ps(d0, _mm256_min_ps(d1, d2));
		if (_mm256_movemask_ps(_mm256_cmp_ps(dmin, vsep, _CMP_GT_OQ)) != 0)
			return true;
	}
	return false;
}

uint32_t PlayForgeAvx2FindMinPlaneDotSoA(
	const float *inNX, const float *inNY, const float *inNZ, uint32_t inNumPlanes, uint32_t inPaddedCount,
	float inDx, float inDy, float inDz)
{
	float best_dot = FLT_MAX;
	uint32_t best_idx = 0;
	const __m256 vdx = _mm256_set1_ps(inDx), vdy = _mm256_set1_ps(inDy), vdz = _mm256_set1_ps(inDz);
	__m256 vmin = _mm256_set1_ps(FLT_MAX);
	alignas(32) float dots[8];
	for (uint32_t i = 0; i < inPaddedCount; i += 8u)
	{
		const __m256 d = _mm256_fmadd_ps(_mm256_loadu_ps(inNX + i), vdx,
			_mm256_fmadd_ps(_mm256_loadu_ps(inNY + i), vdy,
				_mm256_mul_ps(_mm256_loadu_ps(inNZ + i), vdz)));
		if (_mm256_movemask_ps(_mm256_cmp_ps(d, vmin, _CMP_LT_OQ)) != 0)
		{
			_mm256_store_ps(dots, d);
			const uint32_t end = std::min(i + 8u, inNumPlanes);
			for (uint32_t k = i; k < end; ++k)
			{
				const float v = dots[k - i];
				if (v < best_dot)
				{
					best_dot = v;
					best_idx = k;
				}
			}
			vmin = _mm256_set1_ps(best_dot);
		}
	}
	return best_idx;
}

} // namespace JPH

#endif // defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && (defined(_M_X64) || defined(__x86_64__))
