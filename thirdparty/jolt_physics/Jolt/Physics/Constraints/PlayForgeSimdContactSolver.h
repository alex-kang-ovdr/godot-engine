// PlayForge Stage 8B (P0-B): 8-Wide AVX2 AoSoA Body-Disjoint Contact Batch Velocity Solver
// Clean-room MIT implementation for Forge-godot-engine.
#pragma once

#include <Jolt/Jolt.h>

#if defined(__AVX2__)
#include <immintrin.h>

JPH_NAMESPACE_BEGIN

// Batch descriptor linking a contiguous packed batch of body-disjoint contacts to its 8-wide AVX2 SIMD batches + scalar remainder
struct PlayForgeSimdBatchDesc
{
	uint32 isoBatchBegin;
	uint32 isoBatchEnd;
	uint32 genBatchBegin;
	uint32 genBatchEnd;
	uint32 remBegin;
	uint32 remEnd;
};

// 8-wide SoA contact point for isotropic body pairs (invI = scalar * I): 36B+32B+32B = 100B/contact (800B per 8-contact SIMD point)
struct alignas(32) PlayForgeSimdPoint8Iso
{
	// Normal axis
	float r1xN_x[8], r1xN_y[8], r1xN_z[8];
	float r2xN_x[8], r2xN_y[8], r2xN_z[8];
	float effMassN[8];
	float biasN[8];
	float lambdaN[8];
	// Friction tangent 1
	float r1xT1_x[8], r1xT1_y[8], r1xT1_z[8];
	float r2xT1_x[8], r2xT1_y[8], r2xT1_z[8];
	float effMassF1[8];
	float lambdaF1[8];
	// Friction tangent 2
	float r1xT2_x[8], r1xT2_y[8], r1xT2_z[8];
	float r2xT2_x[8], r2xT2_y[8], r2xT2_z[8];
	float effMassF2[8];
	float lambdaF2[8];
};

// 8-wide SoA contact batch for isotropic pairs (handles DynDyn, DynStat, StatDyn mixed in the same 8 lanes!)
struct alignas(32) PlayForgeSimdBatch8Iso
{
	uint32 bodyIdx1[8];
	uint32 bodyIdx2[8];
	uint32 hdrIdx[8];
	float nx[8], ny[8], nz[8];
	float t1x[8], t1y[8], t1z[8];
	float t2x[8], t2y[8], t2z[8];
	float invM1[8], invM2[8];
	float invI1[8], invI2[8];
	float mu[8];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;    // max(np[0..7]), 1..4
	uint8 hasFriction;  // 1 if any lane has friction
	uint32 firstPoint;  // index into mSimdIsoPoints (count = numPoints)
};

// 8-wide SoA contact point for general (non-isotropic) body pairs (toothpicks, capsules, convex hulls)
struct alignas(32) PlayForgeSimdPoint8Gen
{
	// Normal axis
	float r1xN_x[8], r1xN_y[8], r1xN_z[8];
	float r2xN_x[8], r2xN_y[8], r2xN_z[8];
	float invI1_r1xN_x[8], invI1_r1xN_y[8], invI1_r1xN_z[8];
	float invI2_r2xN_x[8], invI2_r2xN_y[8], invI2_r2xN_z[8];
	float effMassN[8];
	float biasN[8];
	float lambdaN[8];
	// Friction tangent 1
	float r1xT1_x[8], r1xT1_y[8], r1xT1_z[8];
	float r2xT1_x[8], r2xT1_y[8], r2xT1_z[8];
	float invI1_r1xT1_x[8], invI1_r1xT1_y[8], invI1_r1xT1_z[8];
	float invI2_r2xT1_x[8], invI2_r2xT1_y[8], invI2_r2xT1_z[8];
	float effMassF1[8];
	float lambdaF1[8];
	// Friction tangent 2
	float r1xT2_x[8], r1xT2_y[8], r1xT2_z[8];
	float r2xT2_x[8], r2xT2_y[8], r2xT2_z[8];
	float invI1_r1xT2_x[8], invI1_r1xT2_y[8], invI1_r1xT2_z[8];
	float invI2_r2xT2_x[8], invI2_r2xT2_y[8], invI2_r2xT2_z[8];
	float effMassF2[8];
	float lambdaF2[8];
};

// 8-wide SoA contact batch for general (non-isotropic) pairs
struct alignas(32) PlayForgeSimdBatch8Gen
{
	uint32 bodyIdx1[8];
	uint32 bodyIdx2[8];
	uint32 hdrIdx[8];
	float nx[8], ny[8], nz[8];
	float t1x[8], t1y[8], t1z[8];
	float t2x[8], t2y[8], t2z[8];
	float invM1[8], invM2[8];
	float mu[8];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;    // max(np[0..7]), 1..4
	uint8 hasFriction;  // 1 if any lane has friction
	uint32 firstPoint;  // index into mSimdGenPoints (count = numPoints)
};

// Fast 8-body AoS -> SoA gather via two 4x4 SSE transposes (beats vgatherdps on both Zen and Intel)
template <class SolverBodyT>
JPH_INLINE void PlayForgeGather8Bodies(
	const SolverBodyT *inBodies,
	const uint32 inIdx[8],
	__m256 &outVx, __m256 &outVy, __m256 &outVz,
	__m256 &outWx, __m256 &outWy, __m256 &outWz)
{
	const auto &b0 = inBodies[inIdx[0]];
	const auto &b1 = inBodies[inIdx[1]];
	const auto &b2 = inBodies[inIdx[2]];
	const auto &b3 = inBodies[inIdx[3]];
	const auto &b4 = inBodies[inIdx[4]];
	const auto &b5 = inBodies[inIdx[5]];
	const auto &b6 = inBodies[inIdx[6]];
	const auto &b7 = inBodies[inIdx[7]];

	__m128 v0 = b0.mLinearVelocity.mValue;
	__m128 v1 = b1.mLinearVelocity.mValue;
	__m128 v2 = b2.mLinearVelocity.mValue;
	__m128 v3 = b3.mLinearVelocity.mValue;
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = b4.mLinearVelocity.mValue;
	__m128 v5 = b5.mLinearVelocity.mValue;
	__m128 v6 = b6.mLinearVelocity.mValue;
	__m128 v7 = b7.mLinearVelocity.mValue;
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	outVx = _mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1);
	outVy = _mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1);
	outVz = _mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1);

	__m128 w0 = b0.mAngularVelocity.mValue;
	__m128 w1 = b1.mAngularVelocity.mValue;
	__m128 w2 = b2.mAngularVelocity.mValue;
	__m128 w3 = b3.mAngularVelocity.mValue;
	_MM_TRANSPOSE4_PS(w0, w1, w2, w3);

	__m128 w4 = b4.mAngularVelocity.mValue;
	__m128 w5 = b5.mAngularVelocity.mValue;
	__m128 w6 = b6.mAngularVelocity.mValue;
	__m128 w7 = b7.mAngularVelocity.mValue;
	_MM_TRANSPOSE4_PS(w4, w5, w6, w7);

	outWx = _mm256_insertf128_ps(_mm256_castps128_ps256(w0), w4, 1);
	outWy = _mm256_insertf128_ps(_mm256_castps128_ps256(w1), w5, 1);
	outWz = _mm256_insertf128_ps(_mm256_castps128_ps256(w2), w6, 1);
}

// Fast 8-body SoA -> AoS scatter via two 4x4 SSE transposes (only writes dynamic lanes; never touches dummy static slot!)
template <class SolverBodyT>
JPH_INLINE void PlayForgeScatter8Bodies(
	SolverBodyT *ioBodies,
	const uint32 inIdx[8],
	uint8 inDynMask,
	__m256 inVx, __m256 inVy, __m256 inVz,
	__m256 inWx, __m256 inWy, __m256 inWz)
{
	if (inDynMask == 0)
		return;

	__m128 v0 = _mm256_castps256_ps128(inVx);
	__m128 v1 = _mm256_castps256_ps128(inVy);
	__m128 v2 = _mm256_castps256_ps128(inVz);
	__m128 v3 = _mm_setzero_ps();
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm256_extractf128_ps(inVx, 1);
	__m128 v5 = _mm256_extractf128_ps(inVy, 1);
	__m128 v6 = _mm256_extractf128_ps(inVz, 1);
	__m128 v7 = _mm_setzero_ps();
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	__m128 w0 = _mm256_castps256_ps128(inWx);
	__m128 w1 = _mm256_castps256_ps128(inWy);
	__m128 w2 = _mm256_castps256_ps128(inWz);
	__m128 w3 = _mm_setzero_ps();
	_MM_TRANSPOSE4_PS(w0, w1, w2, w3);

	__m128 w4 = _mm256_extractf128_ps(inWx, 1);
	__m128 w5 = _mm256_extractf128_ps(inWy, 1);
	__m128 w6 = _mm256_extractf128_ps(inWz, 1);
	__m128 w7 = _mm_setzero_ps();
	_MM_TRANSPOSE4_PS(w4, w5, w6, w7);

	if (inDynMask == 0xFFu)
	{
		ioBodies[inIdx[0]].mLinearVelocity.mValue = v0;  ioBodies[inIdx[0]].mAngularVelocity.mValue = w0;
		ioBodies[inIdx[1]].mLinearVelocity.mValue = v1;  ioBodies[inIdx[1]].mAngularVelocity.mValue = w1;
		ioBodies[inIdx[2]].mLinearVelocity.mValue = v2;  ioBodies[inIdx[2]].mAngularVelocity.mValue = w2;
		ioBodies[inIdx[3]].mLinearVelocity.mValue = v3;  ioBodies[inIdx[3]].mAngularVelocity.mValue = w3;
		ioBodies[inIdx[4]].mLinearVelocity.mValue = v4;  ioBodies[inIdx[4]].mAngularVelocity.mValue = w4;
		ioBodies[inIdx[5]].mLinearVelocity.mValue = v5;  ioBodies[inIdx[5]].mAngularVelocity.mValue = w5;
		ioBodies[inIdx[6]].mLinearVelocity.mValue = v6;  ioBodies[inIdx[6]].mAngularVelocity.mValue = w6;
		ioBodies[inIdx[7]].mLinearVelocity.mValue = v7;  ioBodies[inIdx[7]].mAngularVelocity.mValue = w7;
	}
	else
	{
		if (inDynMask & 0x01u) { ioBodies[inIdx[0]].mLinearVelocity.mValue = v0; ioBodies[inIdx[0]].mAngularVelocity.mValue = w0; }
		if (inDynMask & 0x02u) { ioBodies[inIdx[1]].mLinearVelocity.mValue = v1; ioBodies[inIdx[1]].mAngularVelocity.mValue = w1; }
		if (inDynMask & 0x04u) { ioBodies[inIdx[2]].mLinearVelocity.mValue = v2; ioBodies[inIdx[2]].mAngularVelocity.mValue = w2; }
		if (inDynMask & 0x08u) { ioBodies[inIdx[3]].mLinearVelocity.mValue = v3; ioBodies[inIdx[3]].mAngularVelocity.mValue = w3; }
		if (inDynMask & 0x10u) { ioBodies[inIdx[4]].mLinearVelocity.mValue = v4; ioBodies[inIdx[4]].mAngularVelocity.mValue = w4; }
		if (inDynMask & 0x20u) { ioBodies[inIdx[5]].mLinearVelocity.mValue = v5; ioBodies[inIdx[5]].mAngularVelocity.mValue = w5; }
		if (inDynMask & 0x40u) { ioBodies[inIdx[6]].mLinearVelocity.mValue = v6; ioBodies[inIdx[6]].mAngularVelocity.mValue = w6; }
		if (inDynMask & 0x80u) { ioBodies[inIdx[7]].mLinearVelocity.mValue = v7; ioBodies[inIdx[7]].mAngularVelocity.mValue = w7; }
	}
}

// 8-wide AVX2 Warm-Start for isotropic batch
template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch8Iso(
	const PlayForgeSimdBatch8Iso &inBatch,
	PlayForgeSimdPoint8Iso *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 ratio = _mm256_set1_ps(inWarmStartRatio);
	const __m256 nx = _mm256_loadu_ps(inBatch.nx);
	const __m256 ny = _mm256_loadu_ps(inBatch.ny);
	const __m256 nz = _mm256_loadu_ps(inBatch.nz);
	const __m256 t1x = _mm256_loadu_ps(inBatch.t1x);
	const __m256 t1y = _mm256_loadu_ps(inBatch.t1y);
	const __m256 t1z = _mm256_loadu_ps(inBatch.t1z);
	const __m256 t2x = _mm256_loadu_ps(inBatch.t2x);
	const __m256 t2y = _mm256_loadu_ps(inBatch.t2y);
	const __m256 t2z = _mm256_loadu_ps(inBatch.t2z);
	const __m256 invM1 = _mm256_loadu_ps(inBatch.invM1);
	const __m256 invM2 = _mm256_loadu_ps(inBatch.invM2);
	const __m256 invI1 = _mm256_loadu_ps(inBatch.invI1);
	const __m256 invI2 = _mm256_loadu_ps(inBatch.invI2);

	const uint32 np = inBatch.numPoints;
	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint8Iso &pt = ioPts[i];
		if (inBatch.hasFriction)
		{
			const __m256 lf1 = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaF1), ratio);
			const __m256 lf2 = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaF2), ratio);
			_mm256_storeu_ps(pt.lambdaF1, lf1);
			_mm256_storeu_ps(pt.lambdaF2, lf2);

			const __m256 lix = _mm256_fmadd_ps(t1x, lf1, _mm256_mul_ps(t2x, lf2));
			const __m256 liy = _mm256_fmadd_ps(t1y, lf1, _mm256_mul_ps(t2y, lf2));
			const __m256 liz = _mm256_fmadd_ps(t1z, lf1, _mm256_mul_ps(t2z, lf2));

			v1x = _mm256_fnmadd_ps(invM1, lix, v1x);
			v1y = _mm256_fnmadd_ps(invM1, liy, v1y);
			v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm256_fmadd_ps(invM2, lix, v2x);
			v2y = _mm256_fmadd_ps(invM2, liy, v2y);
			v2z = _mm256_fmadd_ps(invM2, liz, v2z);

			const __m256 s1_f1 = _mm256_mul_ps(lf1, invI1);
			const __m256 s1_f2 = _mm256_mul_ps(lf2, invI1);
			w1x = _mm256_fnmadd_ps(s1_f1, _mm256_loadu_ps(pt.r1xT1_x), _mm256_fnmadd_ps(s1_f2, _mm256_loadu_ps(pt.r1xT2_x), w1x));
			w1y = _mm256_fnmadd_ps(s1_f1, _mm256_loadu_ps(pt.r1xT1_y), _mm256_fnmadd_ps(s1_f2, _mm256_loadu_ps(pt.r1xT2_y), w1y));
			w1z = _mm256_fnmadd_ps(s1_f1, _mm256_loadu_ps(pt.r1xT1_z), _mm256_fnmadd_ps(s1_f2, _mm256_loadu_ps(pt.r1xT2_z), w1z));

			const __m256 s2_f1 = _mm256_mul_ps(lf1, invI2);
			const __m256 s2_f2 = _mm256_mul_ps(lf2, invI2);
			w2x = _mm256_fmadd_ps(s2_f1, _mm256_loadu_ps(pt.r2xT1_x), _mm256_fmadd_ps(s2_f2, _mm256_loadu_ps(pt.r2xT2_x), w2x));
			w2y = _mm256_fmadd_ps(s2_f1, _mm256_loadu_ps(pt.r2xT1_y), _mm256_fmadd_ps(s2_f2, _mm256_loadu_ps(pt.r2xT2_y), w2y));
			w2z = _mm256_fmadd_ps(s2_f1, _mm256_loadu_ps(pt.r2xT1_z), _mm256_fmadd_ps(s2_f2, _mm256_loadu_ps(pt.r2xT2_z), w2z));
		}

		const __m256 ln = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaN), ratio);
		_mm256_storeu_ps(pt.lambdaN, ln);

		const __m256 ln_m1 = _mm256_mul_ps(ln, invM1);
		const __m256 ln_m2 = _mm256_mul_ps(ln, invM2);
		v1x = _mm256_fnmadd_ps(ln_m1, nx, v1x);
		v1y = _mm256_fnmadd_ps(ln_m1, ny, v1y);
		v1z = _mm256_fnmadd_ps(ln_m1, nz, v1z);
		v2x = _mm256_fmadd_ps(ln_m2, nx, v2x);
		v2y = _mm256_fmadd_ps(ln_m2, ny, v2y);
		v2z = _mm256_fmadd_ps(ln_m2, nz, v2z);

		const __m256 s1_n = _mm256_mul_ps(ln, invI1);
		const __m256 s2_n = _mm256_mul_ps(ln, invI2);
		w1x = _mm256_fnmadd_ps(s1_n, _mm256_loadu_ps(pt.r1xN_x), w1x);
		w1y = _mm256_fnmadd_ps(s1_n, _mm256_loadu_ps(pt.r1xN_y), w1y);
		w1z = _mm256_fnmadd_ps(s1_n, _mm256_loadu_ps(pt.r1xN_z), w1z);
		w2x = _mm256_fmadd_ps(s2_n, _mm256_loadu_ps(pt.r2xN_x), w2x);
		w2y = _mm256_fmadd_ps(s2_n, _mm256_loadu_ps(pt.r2xN_y), w2y);
		w2z = _mm256_fmadd_ps(s2_n, _mm256_loadu_ps(pt.r2xN_z), w2z);
	}

	PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

// 8-wide AVX2 Warm-Start for general (non-isotropic) batch
template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch8Gen(
	const PlayForgeSimdBatch8Gen &inBatch,
	PlayForgeSimdPoint8Gen *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 ratio = _mm256_set1_ps(inWarmStartRatio);
	const __m256 nx = _mm256_loadu_ps(inBatch.nx);
	const __m256 ny = _mm256_loadu_ps(inBatch.ny);
	const __m256 nz = _mm256_loadu_ps(inBatch.nz);
	const __m256 t1x = _mm256_loadu_ps(inBatch.t1x);
	const __m256 t1y = _mm256_loadu_ps(inBatch.t1y);
	const __m256 t1z = _mm256_loadu_ps(inBatch.t1z);
	const __m256 t2x = _mm256_loadu_ps(inBatch.t2x);
	const __m256 t2y = _mm256_loadu_ps(inBatch.t2y);
	const __m256 t2z = _mm256_loadu_ps(inBatch.t2z);
	const __m256 invM1 = _mm256_loadu_ps(inBatch.invM1);
	const __m256 invM2 = _mm256_loadu_ps(inBatch.invM2);

	const uint32 np = inBatch.numPoints;
	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint8Gen &pt = ioPts[i];
		if (inBatch.hasFriction)
		{
			const __m256 lf1 = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaF1), ratio);
			const __m256 lf2 = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaF2), ratio);
			_mm256_storeu_ps(pt.lambdaF1, lf1);
			_mm256_storeu_ps(pt.lambdaF2, lf2);

			const __m256 lix = _mm256_fmadd_ps(t1x, lf1, _mm256_mul_ps(t2x, lf2));
			const __m256 liy = _mm256_fmadd_ps(t1y, lf1, _mm256_mul_ps(t2y, lf2));
			const __m256 liz = _mm256_fmadd_ps(t1z, lf1, _mm256_mul_ps(t2z, lf2));

			v1x = _mm256_fnmadd_ps(invM1, lix, v1x);
			v1y = _mm256_fnmadd_ps(invM1, liy, v1y);
			v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm256_fmadd_ps(invM2, lix, v2x);
			v2y = _mm256_fmadd_ps(invM2, liy, v2y);
			v2z = _mm256_fmadd_ps(invM2, liz, v2z);

			w1x = _mm256_fnmadd_ps(lf1, _mm256_loadu_ps(pt.invI1_r1xT1_x), _mm256_fnmadd_ps(lf2, _mm256_loadu_ps(pt.invI1_r1xT2_x), w1x));
			w1y = _mm256_fnmadd_ps(lf1, _mm256_loadu_ps(pt.invI1_r1xT1_y), _mm256_fnmadd_ps(lf2, _mm256_loadu_ps(pt.invI1_r1xT2_y), w1y));
			w1z = _mm256_fnmadd_ps(lf1, _mm256_loadu_ps(pt.invI1_r1xT1_z), _mm256_fnmadd_ps(lf2, _mm256_loadu_ps(pt.invI1_r1xT2_z), w1z));
			w2x = _mm256_fmadd_ps(lf1, _mm256_loadu_ps(pt.invI2_r2xT1_x), _mm256_fmadd_ps(lf2, _mm256_loadu_ps(pt.invI2_r2xT2_x), w2x));
			w2y = _mm256_fmadd_ps(lf1, _mm256_loadu_ps(pt.invI2_r2xT1_y), _mm256_fmadd_ps(lf2, _mm256_loadu_ps(pt.invI2_r2xT2_y), w2y));
			w2z = _mm256_fmadd_ps(lf1, _mm256_loadu_ps(pt.invI2_r2xT1_z), _mm256_fmadd_ps(lf2, _mm256_loadu_ps(pt.invI2_r2xT2_z), w2z));
		}

		const __m256 ln = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaN), ratio);
		_mm256_storeu_ps(pt.lambdaN, ln);

		const __m256 ln_m1 = _mm256_mul_ps(ln, invM1);
		const __m256 ln_m2 = _mm256_mul_ps(ln, invM2);
		v1x = _mm256_fnmadd_ps(ln_m1, nx, v1x);
		v1y = _mm256_fnmadd_ps(ln_m1, ny, v1y);
		v1z = _mm256_fnmadd_ps(ln_m1, nz, v1z);
		v2x = _mm256_fmadd_ps(ln_m2, nx, v2x);
		v2y = _mm256_fmadd_ps(ln_m2, ny, v2y);
		v2z = _mm256_fmadd_ps(ln_m2, nz, v2z);

		w1x = _mm256_fnmadd_ps(ln, _mm256_loadu_ps(pt.invI1_r1xN_x), w1x);
		w1y = _mm256_fnmadd_ps(ln, _mm256_loadu_ps(pt.invI1_r1xN_y), w1y);
		w1z = _mm256_fnmadd_ps(ln, _mm256_loadu_ps(pt.invI1_r1xN_z), w1z);
		w2x = _mm256_fmadd_ps(ln, _mm256_loadu_ps(pt.invI2_r2xN_x), w2x);
		w2y = _mm256_fmadd_ps(ln, _mm256_loadu_ps(pt.invI2_r2xN_y), w2y);
		w2z = _mm256_fmadd_ps(ln, _mm256_loadu_ps(pt.invI2_r2xN_z), w2z);
	}

	PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

// 8-wide AVX2 Velocity Solver for isotropic batch (pure FMA, zero _mm_dp_ps, zero horizontal sums!)
template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch8Iso(
	const PlayForgeSimdBatch8Iso &inBatch,
	PlayForgeSimdPoint8Iso *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps)
{
	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	const __m256 zero = _mm256_setzero_ps();
	if (inBatch.dynMask1 != 0)
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	if (inBatch.dynMask2 != 0)
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
	else
		v2x = v2y = v2z = w2x = w2y = w2z = zero;

	const __m256 invM1 = _mm256_loadu_ps(inBatch.invM1);
	const __m256 invM2 = _mm256_loadu_ps(inBatch.invM2);
	const __m256 invI1 = _mm256_loadu_ps(inBatch.invI1);
	const __m256 invI2 = _mm256_loadu_ps(inBatch.invI2);
	const __m256 abs_mask = _mm256_castsi256_ps(_mm256_set1_epi32(0x7FFFFFFF));
	__m256 max_delta = zero;

	const uint32 np = inBatch.numPoints;

	// 1. Friction pass
	if (inBatch.hasFriction)
	{
		const __m256 t1x = _mm256_loadu_ps(inBatch.t1x);
		const __m256 t1y = _mm256_loadu_ps(inBatch.t1y);
		const __m256 t1z = _mm256_loadu_ps(inBatch.t1z);
		const __m256 t2x = _mm256_loadu_ps(inBatch.t2x);
		const __m256 t2y = _mm256_loadu_ps(inBatch.t2y);
		const __m256 t2z = _mm256_loadu_ps(inBatch.t2z);
		const __m256 mu = _mm256_loadu_ps(inBatch.mu);
		const __m256 half = _mm256_set1_ps(0.5f);
		const __m256 one_half = _mm256_set1_ps(1.5f);
		const __m256 tiny = _mm256_set1_ps(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Iso &pt = ioPts[i];
			const __m256 dvx = _mm256_sub_ps(v1x, v2x);
			const __m256 dvy = _mm256_sub_ps(v1y, v2y);
			const __m256 dvz = _mm256_sub_ps(v1z, v2z);

			const __m256 r1xT1x = _mm256_loadu_ps(pt.r1xT1_x);
			const __m256 r1xT1y = _mm256_loadu_ps(pt.r1xT1_y);
			const __m256 r1xT1z = _mm256_loadu_ps(pt.r1xT1_z);
			const __m256 r2xT1x = _mm256_loadu_ps(pt.r2xT1_x);
			const __m256 r2xT1y = _mm256_loadu_ps(pt.r2xT1_y);
			const __m256 r2xT1z = _mm256_loadu_ps(pt.r2xT1_z);

			__m256 jv1 = _mm256_mul_ps(t1x, dvx);
			jv1 = _mm256_fmadd_ps(t1y, dvy, jv1);
			jv1 = _mm256_fmadd_ps(t1z, dvz, jv1);
			jv1 = _mm256_fmadd_ps(r1xT1x, w1x, jv1);
			jv1 = _mm256_fmadd_ps(r1xT1y, w1y, jv1);
			jv1 = _mm256_fmadd_ps(r1xT1z, w1z, jv1);
			jv1 = _mm256_fnmadd_ps(r2xT1x, w2x, jv1);
			jv1 = _mm256_fnmadd_ps(r2xT1y, w2y, jv1);
			jv1 = _mm256_fnmadd_ps(r2xT1z, w2z, jv1);

			const __m256 r1xT2x = _mm256_loadu_ps(pt.r1xT2_x);
			const __m256 r1xT2y = _mm256_loadu_ps(pt.r1xT2_y);
			const __m256 r1xT2z = _mm256_loadu_ps(pt.r1xT2_z);
			const __m256 r2xT2x = _mm256_loadu_ps(pt.r2xT2_x);
			const __m256 r2xT2y = _mm256_loadu_ps(pt.r2xT2_y);
			const __m256 r2xT2z = _mm256_loadu_ps(pt.r2xT2_z);

			__m256 jv2 = _mm256_mul_ps(t2x, dvx);
			jv2 = _mm256_fmadd_ps(t2y, dvy, jv2);
			jv2 = _mm256_fmadd_ps(t2z, dvz, jv2);
			jv2 = _mm256_fmadd_ps(r1xT2x, w1x, jv2);
			jv2 = _mm256_fmadd_ps(r1xT2y, w1y, jv2);
			jv2 = _mm256_fmadd_ps(r1xT2z, w1z, jv2);
			jv2 = _mm256_fnmadd_ps(r2xT2x, w2x, jv2);
			jv2 = _mm256_fnmadd_ps(r2xT2y, w2y, jv2);
			jv2 = _mm256_fnmadd_ps(r2xT2z, w2z, jv2);

			const __m256 old_l1 = _mm256_loadu_ps(pt.lambdaF1);
			const __m256 old_l2 = _mm256_loadu_ps(pt.lambdaF2);
			__m256 l1 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassF1), jv1, old_l1);
			__m256 l2 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassF2), jv2, old_l2);

			const __m256 sq = _mm256_fmadd_ps(l1, l1, _mm256_mul_ps(l2, l2));
			const __m256 max_f = _mm256_mul_ps(mu, _mm256_loadu_ps(pt.lambdaN));
			const __m256 max_f_sq = _mm256_mul_ps(max_f, max_f);
			const __m256 clamp_mask = _mm256_cmp_ps(sq, max_f_sq, _CMP_GT_OQ);
			if (_mm256_movemask_ps(clamp_mask) != 0)
			{
				const __m256 safe_sq = _mm256_max_ps(sq, tiny);
				__m256 r = _mm256_rsqrt_ps(safe_sq);
				r = _mm256_mul_ps(r, _mm256_fnmadd_ps(_mm256_mul_ps(half, safe_sq), _mm256_mul_ps(r, r), one_half));
				const __m256 scale = _mm256_mul_ps(max_f, r);
				l1 = _mm256_blendv_ps(l1, _mm256_mul_ps(l1, scale), clamp_mask);
				l2 = _mm256_blendv_ps(l2, _mm256_mul_ps(l2, scale), clamp_mask);
			}

			const __m256 d1 = _mm256_sub_ps(l1, old_l1);
			const __m256 d2 = _mm256_sub_ps(l2, old_l2);
			_mm256_storeu_ps(pt.lambdaF1, l1);
			_mm256_storeu_ps(pt.lambdaF2, l2);

			max_delta = _mm256_max_ps(max_delta, _mm256_max_ps(_mm256_and_ps(d1, abs_mask), _mm256_and_ps(d2, abs_mask)));

			const __m256 lix = _mm256_fmadd_ps(t1x, d1, _mm256_mul_ps(t2x, d2));
			const __m256 liy = _mm256_fmadd_ps(t1y, d1, _mm256_mul_ps(t2y, d2));
			const __m256 liz = _mm256_fmadd_ps(t1z, d1, _mm256_mul_ps(t2z, d2));

			v1x = _mm256_fnmadd_ps(invM1, lix, v1x);
			v1y = _mm256_fnmadd_ps(invM1, liy, v1y);
			v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm256_fmadd_ps(invM2, lix, v2x);
			v2y = _mm256_fmadd_ps(invM2, liy, v2y);
			v2z = _mm256_fmadd_ps(invM2, liz, v2z);

			const __m256 s1_d1 = _mm256_mul_ps(d1, invI1);
			const __m256 s1_d2 = _mm256_mul_ps(d2, invI1);
			w1x = _mm256_fnmadd_ps(s1_d1, r1xT1x, _mm256_fnmadd_ps(s1_d2, r1xT2x, w1x));
			w1y = _mm256_fnmadd_ps(s1_d1, r1xT1y, _mm256_fnmadd_ps(s1_d2, r1xT2y, w1y));
			w1z = _mm256_fnmadd_ps(s1_d1, r1xT1z, _mm256_fnmadd_ps(s1_d2, r1xT2z, w1z));

			const __m256 s2_d1 = _mm256_mul_ps(d1, invI2);
			const __m256 s2_d2 = _mm256_mul_ps(d2, invI2);
			w2x = _mm256_fmadd_ps(s2_d1, r2xT1x, _mm256_fmadd_ps(s2_d2, r2xT2x, w2x));
			w2y = _mm256_fmadd_ps(s2_d1, r2xT1y, _mm256_fmadd_ps(s2_d2, r2xT2y, w2y));
			w2z = _mm256_fmadd_ps(s2_d1, r2xT1z, _mm256_fmadd_ps(s2_d2, r2xT2z, w2z));
		}
	}

	// 2. Non-penetration pass
	const __m256 nx = _mm256_loadu_ps(inBatch.nx);
	const __m256 ny = _mm256_loadu_ps(inBatch.ny);
	const __m256 nz = _mm256_loadu_ps(inBatch.nz);
	const __m256 nm1x = _mm256_mul_ps(nx, invM1);
	const __m256 nm1y = _mm256_mul_ps(ny, invM1);
	const __m256 nm1z = _mm256_mul_ps(nz, invM1);
	const __m256 nm2x = _mm256_mul_ps(nx, invM2);
	const __m256 nm2y = _mm256_mul_ps(ny, invM2);
	const __m256 nm2z = _mm256_mul_ps(nz, invM2);

	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint8Iso &pt = ioPts[i];
		const __m256 r1xNx = _mm256_loadu_ps(pt.r1xN_x);
		const __m256 r1xNy = _mm256_loadu_ps(pt.r1xN_y);
		const __m256 r1xNz = _mm256_loadu_ps(pt.r1xN_z);
		const __m256 r2xNx = _mm256_loadu_ps(pt.r2xN_x);
		const __m256 r2xNy = _mm256_loadu_ps(pt.r2xN_y);
		const __m256 r2xNz = _mm256_loadu_ps(pt.r2xN_z);

		__m256 jv = _mm256_mul_ps(nx, _mm256_sub_ps(v1x, v2x));
		jv = _mm256_fmadd_ps(ny, _mm256_sub_ps(v1y, v2y), jv);
		jv = _mm256_fmadd_ps(nz, _mm256_sub_ps(v1z, v2z), jv);
		jv = _mm256_fmadd_ps(r1xNx, w1x, jv);
		jv = _mm256_fmadd_ps(r1xNy, w1y, jv);
		jv = _mm256_fmadd_ps(r1xNz, w1z, jv);
		jv = _mm256_fnmadd_ps(r2xNx, w2x, jv);
		jv = _mm256_fnmadd_ps(r2xNy, w2y, jv);
		jv = _mm256_fnmadd_ps(r2xNz, w2z, jv);

		const __m256 old_l = _mm256_loadu_ps(pt.lambdaN);
		const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassN), _mm256_sub_ps(jv, _mm256_loadu_ps(pt.biasN)), old_l));
		const __m256 dl = _mm256_sub_ps(new_l, old_l);
		_mm256_storeu_ps(pt.lambdaN, new_l);

		max_delta = _mm256_max_ps(max_delta, _mm256_and_ps(dl, abs_mask));

		v1x = _mm256_fnmadd_ps(dl, nm1x, v1x);
		v1y = _mm256_fnmadd_ps(dl, nm1y, v1y);
		v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);
		v2x = _mm256_fmadd_ps(dl, nm2x, v2x);
		v2y = _mm256_fmadd_ps(dl, nm2y, v2y);
		v2z = _mm256_fmadd_ps(dl, nm2z, v2z);

		const __m256 s1_dl = _mm256_mul_ps(dl, invI1);
		const __m256 s2_dl = _mm256_mul_ps(dl, invI2);
		w1x = _mm256_fnmadd_ps(s1_dl, r1xNx, w1x);
		w1y = _mm256_fnmadd_ps(s1_dl, r1xNy, w1y);
		w1z = _mm256_fnmadd_ps(s1_dl, r1xNz, w1z);
		w2x = _mm256_fmadd_ps(s2_dl, r2xNx, w2x);
		w2y = _mm256_fmadd_ps(s2_dl, r2xNy, w2y);
		w2z = _mm256_fmadd_ps(s2_dl, r2xNz, w2z);
	}

	const bool any_changed = _mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ)) != 0;
	if (any_changed)
	{
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	if (inUseEps)
		return _mm256_movemask_ps(_mm256_cmp_ps(max_delta, _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ)) != 0;
	return any_changed;
}

// 8-wide AVX2 Velocity Solver for general (non-isotropic) batch (toothpicks, capsules, convex hulls)
template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch8Gen(
	const PlayForgeSimdBatch8Gen &inBatch,
	PlayForgeSimdPoint8Gen *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps)
{
	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	const __m256 zero = _mm256_setzero_ps();
	if (inBatch.dynMask1 != 0)
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	if (inBatch.dynMask2 != 0)
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
	else
		v2x = v2y = v2z = w2x = w2y = w2z = zero;

	const __m256 invM1 = _mm256_loadu_ps(inBatch.invM1);
	const __m256 invM2 = _mm256_loadu_ps(inBatch.invM2);
	const __m256 abs_mask = _mm256_castsi256_ps(_mm256_set1_epi32(0x7FFFFFFF));
	__m256 max_delta = zero;

	const uint32 np = inBatch.numPoints;

	// 1. Friction pass
	if (inBatch.hasFriction)
	{
		const __m256 t1x = _mm256_loadu_ps(inBatch.t1x);
		const __m256 t1y = _mm256_loadu_ps(inBatch.t1y);
		const __m256 t1z = _mm256_loadu_ps(inBatch.t1z);
		const __m256 t2x = _mm256_loadu_ps(inBatch.t2x);
		const __m256 t2y = _mm256_loadu_ps(inBatch.t2y);
		const __m256 t2z = _mm256_loadu_ps(inBatch.t2z);
		const __m256 mu = _mm256_loadu_ps(inBatch.mu);
		const __m256 half = _mm256_set1_ps(0.5f);
		const __m256 one_half = _mm256_set1_ps(1.5f);
		const __m256 tiny = _mm256_set1_ps(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Gen &pt = ioPts[i];
			const __m256 dvx = _mm256_sub_ps(v1x, v2x);
			const __m256 dvy = _mm256_sub_ps(v1y, v2y);
			const __m256 dvz = _mm256_sub_ps(v1z, v2z);

			__m256 jv1 = _mm256_mul_ps(t1x, dvx);
			jv1 = _mm256_fmadd_ps(t1y, dvy, jv1);
			jv1 = _mm256_fmadd_ps(t1z, dvz, jv1);
			jv1 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xT1_x), w1x, jv1);
			jv1 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xT1_y), w1y, jv1);
			jv1 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xT1_z), w1z, jv1);
			jv1 = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xT1_x), w2x, jv1);
			jv1 = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xT1_y), w2y, jv1);
			jv1 = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xT1_z), w2z, jv1);

			__m256 jv2 = _mm256_mul_ps(t2x, dvx);
			jv2 = _mm256_fmadd_ps(t2y, dvy, jv2);
			jv2 = _mm256_fmadd_ps(t2z, dvz, jv2);
			jv2 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xT2_x), w1x, jv2);
			jv2 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xT2_y), w1y, jv2);
			jv2 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xT2_z), w1z, jv2);
			jv2 = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xT2_x), w2x, jv2);
			jv2 = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xT2_y), w2y, jv2);
			jv2 = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xT2_z), w2z, jv2);

			const __m256 old_l1 = _mm256_loadu_ps(pt.lambdaF1);
			const __m256 old_l2 = _mm256_loadu_ps(pt.lambdaF2);
			__m256 l1 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassF1), jv1, old_l1);
			__m256 l2 = _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassF2), jv2, old_l2);

			const __m256 sq = _mm256_fmadd_ps(l1, l1, _mm256_mul_ps(l2, l2));
			const __m256 max_f = _mm256_mul_ps(mu, _mm256_loadu_ps(pt.lambdaN));
			const __m256 max_f_sq = _mm256_mul_ps(max_f, max_f);
			const __m256 clamp_mask = _mm256_cmp_ps(sq, max_f_sq, _CMP_GT_OQ);
			if (_mm256_movemask_ps(clamp_mask) != 0)
			{
				const __m256 safe_sq = _mm256_max_ps(sq, tiny);
				__m256 r = _mm256_rsqrt_ps(safe_sq);
				r = _mm256_mul_ps(r, _mm256_fnmadd_ps(_mm256_mul_ps(half, safe_sq), _mm256_mul_ps(r, r), one_half));
				const __m256 scale = _mm256_mul_ps(max_f, r);
				l1 = _mm256_blendv_ps(l1, _mm256_mul_ps(l1, scale), clamp_mask);
				l2 = _mm256_blendv_ps(l2, _mm256_mul_ps(l2, scale), clamp_mask);
			}

			const __m256 d1 = _mm256_sub_ps(l1, old_l1);
			const __m256 d2 = _mm256_sub_ps(l2, old_l2);
			_mm256_storeu_ps(pt.lambdaF1, l1);
			_mm256_storeu_ps(pt.lambdaF2, l2);

			max_delta = _mm256_max_ps(max_delta, _mm256_max_ps(_mm256_and_ps(d1, abs_mask), _mm256_and_ps(d2, abs_mask)));

			const __m256 lix = _mm256_fmadd_ps(t1x, d1, _mm256_mul_ps(t2x, d2));
			const __m256 liy = _mm256_fmadd_ps(t1y, d1, _mm256_mul_ps(t2y, d2));
			const __m256 liz = _mm256_fmadd_ps(t1z, d1, _mm256_mul_ps(t2z, d2));

			v1x = _mm256_fnmadd_ps(invM1, lix, v1x);
			v1y = _mm256_fnmadd_ps(invM1, liy, v1y);
			v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
			v2x = _mm256_fmadd_ps(invM2, lix, v2x);
			v2y = _mm256_fmadd_ps(invM2, liy, v2y);
			v2z = _mm256_fmadd_ps(invM2, liz, v2z);

			w1x = _mm256_fnmadd_ps(d1, _mm256_loadu_ps(pt.invI1_r1xT1_x), _mm256_fnmadd_ps(d2, _mm256_loadu_ps(pt.invI1_r1xT2_x), w1x));
			w1y = _mm256_fnmadd_ps(d1, _mm256_loadu_ps(pt.invI1_r1xT1_y), _mm256_fnmadd_ps(d2, _mm256_loadu_ps(pt.invI1_r1xT2_y), w1y));
			w1z = _mm256_fnmadd_ps(d1, _mm256_loadu_ps(pt.invI1_r1xT1_z), _mm256_fnmadd_ps(d2, _mm256_loadu_ps(pt.invI1_r1xT2_z), w1z));
			w2x = _mm256_fmadd_ps(d1, _mm256_loadu_ps(pt.invI2_r2xT1_x), _mm256_fmadd_ps(d2, _mm256_loadu_ps(pt.invI2_r2xT2_x), w2x));
			w2y = _mm256_fmadd_ps(d1, _mm256_loadu_ps(pt.invI2_r2xT1_y), _mm256_fmadd_ps(d2, _mm256_loadu_ps(pt.invI2_r2xT2_y), w2y));
			w2z = _mm256_fmadd_ps(d1, _mm256_loadu_ps(pt.invI2_r2xT1_z), _mm256_fmadd_ps(d2, _mm256_loadu_ps(pt.invI2_r2xT2_z), w2z));
		}
	}

	// 2. Non-penetration pass
	const __m256 nx = _mm256_loadu_ps(inBatch.nx);
	const __m256 ny = _mm256_loadu_ps(inBatch.ny);
	const __m256 nz = _mm256_loadu_ps(inBatch.nz);
	const __m256 nm1x = _mm256_mul_ps(nx, invM1);
	const __m256 nm1y = _mm256_mul_ps(ny, invM1);
	const __m256 nm1z = _mm256_mul_ps(nz, invM1);
	const __m256 nm2x = _mm256_mul_ps(nx, invM2);
	const __m256 nm2y = _mm256_mul_ps(ny, invM2);
	const __m256 nm2z = _mm256_mul_ps(nz, invM2);

	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint8Gen &pt = ioPts[i];
		__m256 jv = _mm256_mul_ps(nx, _mm256_sub_ps(v1x, v2x));
		jv = _mm256_fmadd_ps(ny, _mm256_sub_ps(v1y, v2y), jv);
		jv = _mm256_fmadd_ps(nz, _mm256_sub_ps(v1z, v2z), jv);
		jv = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xN_x), w1x, jv);
		jv = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xN_y), w1y, jv);
		jv = _mm256_fmadd_ps(_mm256_loadu_ps(pt.r1xN_z), w1z, jv);
		jv = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xN_x), w2x, jv);
		jv = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xN_y), w2y, jv);
		jv = _mm256_fnmadd_ps(_mm256_loadu_ps(pt.r2xN_z), w2z, jv);

		const __m256 old_l = _mm256_loadu_ps(pt.lambdaN);
		const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassN), _mm256_sub_ps(jv, _mm256_loadu_ps(pt.biasN)), old_l));
		const __m256 dl = _mm256_sub_ps(new_l, old_l);
		_mm256_storeu_ps(pt.lambdaN, new_l);

		max_delta = _mm256_max_ps(max_delta, _mm256_and_ps(dl, abs_mask));

		v1x = _mm256_fnmadd_ps(dl, nm1x, v1x);
		v1y = _mm256_fnmadd_ps(dl, nm1y, v1y);
		v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);
		v2x = _mm256_fmadd_ps(dl, nm2x, v2x);
		v2y = _mm256_fmadd_ps(dl, nm2y, v2y);
		v2z = _mm256_fmadd_ps(dl, nm2z, v2z);

		w1x = _mm256_fnmadd_ps(dl, _mm256_loadu_ps(pt.invI1_r1xN_x), w1x);
		w1y = _mm256_fnmadd_ps(dl, _mm256_loadu_ps(pt.invI1_r1xN_y), w1y);
		w1z = _mm256_fnmadd_ps(dl, _mm256_loadu_ps(pt.invI1_r1xN_z), w1z);
		w2x = _mm256_fmadd_ps(dl, _mm256_loadu_ps(pt.invI2_r2xN_x), w2x);
		w2y = _mm256_fmadd_ps(dl, _mm256_loadu_ps(pt.invI2_r2xN_y), w2y);
		w2z = _mm256_fmadd_ps(dl, _mm256_loadu_ps(pt.invI2_r2xN_z), w2z);
	}

	const bool any_changed = _mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ)) != 0;
	if (any_changed)
	{
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	if (inUseEps)
		return _mm256_movemask_ps(_mm256_cmp_ps(max_delta, _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ)) != 0;
	return any_changed;
}

JPH_NAMESPACE_END

#endif // defined(__AVX2__)
