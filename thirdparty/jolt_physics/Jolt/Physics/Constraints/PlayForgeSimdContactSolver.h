// PlayForge Stage 8B (P0-B) & Stage 9D (P3-D):
// 8-Wide AVX2 (x86_64) & 4-Wide ARM64 NEON (Android arm64-v8a) AoSoA Body-Disjoint Contact Batch Velocity Solver
// Clean-room MIT implementation for Forge-godot-engine.
#pragma once

#include <Jolt/Jolt.h>

#if defined(__AVX2__)
#define PLAYFORGE_SIMD_CONTACT_SOLVER 1
#include <immintrin.h>

JPH_NAMESPACE_BEGIN

static constexpr uint32 cPlayForgeSimdWidth = 8u;

// Batch descriptor linking a contiguous packed batch of body-disjoint contacts to its SIMD batches + scalar remainder
struct PlayForgeSimdBatchDesc
{
	uint32 isoBatchBegin;
	uint32 isoBatchEnd;
	uint32 genBatchBegin;
	uint32 genBatchEnd;
	uint32 remBegin;
	uint32 remEnd;
	uint32 batchCount;
};

// 8-wide SoA contact point for isotropic body pairs (invI = scalar * I):
// PlayForge v6: FP32 solver state/effMass (224B) + F16C FP16 lever-arms (288B) = 512B (exact 8 cache lines, -36% L1/L2/L3 bandwidth!)
#if defined(__F16C__) || (defined(_MSC_VER) && defined(__AVX2__))
#define PLAYFORGE_AVX2_FP16_SOLVER 1
#define PLAYFORGE_COMPACT_ISO_SOLVER 1
struct alignas(64) PlayForgeSimdPoint8Iso
{
	// Full FP32 solver state & effective masses (224B)
	float effMassN[8];
	float biasN[8];
	float lambdaN[8];
	float effMassF1[8];
	float lambdaF1[8];
	float effMassF2[8];
	float lambdaF2[8];
	// F16C FP16 lever-arm cross products (288B; single-cycle vcvtph2ps load)
	uint16 r1xN_x[8], r1xN_y[8], r1xN_z[8];
	uint16 r2xN_x[8], r2xN_y[8], r2xN_z[8];
	uint16 r1xT1_x[8], r1xT1_y[8], r1xT1_z[8];
	uint16 r2xT1_x[8], r2xT1_y[8], r2xT1_z[8];
	uint16 r1xT2_x[8], r1xT2_y[8], r1xT2_z[8];
	uint16 r2xT2_x[8], r2xT2_y[8], r2xT2_z[8];
};
static_assert(sizeof(PlayForgeSimdPoint8Iso) == 512, "PlayForgeSimdPoint8Iso must be 512 bytes (8 cache lines)");

JPH_INLINE __m256 PlayForgeLoadIsoArm8(const uint16 *inPtr)
{
	return _mm256_cvtph_ps(_mm_loadu_si128(reinterpret_cast<const __m128i *>(inPtr)));
}

JPH_INLINE uint16 PlayForgePackIsoArmScalar(float inVal)
{
	return uint16(_mm_extract_epi16(_mm_cvtps_ph(_mm_set_ss(inVal), _MM_FROUND_TO_NEAREST_INT), 0));
}

// PlayForge v7-2: Zero-STLF 8-wide AVX2+F16C AoS->SoA lever-arm packer (1x 16B store per axis vs 8x 2B scalar stores!)
JPH_INLINE void PlayForgePackIsoArms8(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	const float *inP4, const float *inP5, const float *inP6, const float *inP7,
	uint16 *outX, uint16 *outY, uint16 *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inP4);
	__m128 v5 = _mm_loadu_ps(inP5);
	__m128 v6 = _mm_loadu_ps(inP6);
	__m128 v7 = _mm_loadu_ps(inP7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	const __m256 x8 = _mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1);
	const __m256 y8 = _mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1);
	const __m256 z8 = _mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1);
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outX), _mm256_cvtps_ph(x8, _MM_FROUND_TO_NEAREST_INT));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outY), _mm256_cvtps_ph(y8, _MM_FROUND_TO_NEAREST_INT));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outZ), _mm256_cvtps_ph(z8, _MM_FROUND_TO_NEAREST_INT));
}

// PlayForge v7-22: Negated 8-wide AVX2+F16C lever-arm packer (for StatDyn -> DynStat normalization)
JPH_INLINE void PlayForgePackIsoArms8Neg(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	const float *inP4, const float *inP5, const float *inP6, const float *inP7,
	uint16 *outX, uint16 *outY, uint16 *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inP4);
	__m128 v5 = _mm_loadu_ps(inP5);
	__m128 v6 = _mm_loadu_ps(inP6);
	__m128 v7 = _mm_loadu_ps(inP7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	const __m128i sign_mask = _mm_set1_epi16(short(0x8000));
	const __m256 x8 = _mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1);
	const __m256 y8 = _mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1);
	const __m256 z8 = _mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1);
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outX), _mm_xor_si128(_mm256_cvtps_ph(x8, _MM_FROUND_TO_NEAREST_INT), sign_mask));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outY), _mm_xor_si128(_mm256_cvtps_ph(y8, _MM_FROUND_TO_NEAREST_INT), sign_mask));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outZ), _mm_xor_si128(_mm256_cvtps_ph(z8, _MM_FROUND_TO_NEAREST_INT), sign_mask));
}

// PlayForge v7-16: 8-wide AVX2+F16C scaled AoS->SoA packer for normalized invI*(r x axis) (bounded by |r|, zero FP16 overflow/underflow)
JPH_INLINE void PlayForgePackScaledArms8(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	const float *inP4, const float *inP5, const float *inP6, const float *inP7,
	__m256 inInvScale,
	uint16 *outX, uint16 *outY, uint16 *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inP4);
	__m128 v5 = _mm_loadu_ps(inP5);
	__m128 v6 = _mm_loadu_ps(inP6);
	__m128 v7 = _mm_loadu_ps(inP7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	const __m256 x8 = _mm256_mul_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1), inInvScale);
	const __m256 y8 = _mm256_mul_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1), inInvScale);
	const __m256 z8 = _mm256_mul_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1), inInvScale);
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outX), _mm256_cvtps_ph(x8, _MM_FROUND_TO_NEAREST_INT));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outY), _mm256_cvtps_ph(y8, _MM_FROUND_TO_NEAREST_INT));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outZ), _mm256_cvtps_ph(z8, _MM_FROUND_TO_NEAREST_INT));
}

// PlayForge v7-22: Direct 4-wide FP32 -> 4x FP16 store & load for 320B CompactIsoContact (zero Mat44::Transposed!)
JPH_INLINE void PlayForgeStore4F16(Vec4Arg inVal, uint16 *out4)
{
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out4), _mm_cvtps_ph(inVal.mValue, _MM_FROUND_TO_NEAREST_INT));
}

JPH_INLINE Vec4 PlayForgeLoad4F16(const uint16 *in4)
{
	return Vec4(_mm_cvtph_ps(_mm_loadl_epi64(reinterpret_cast<const __m128i *>(in4))));
}

// PlayForge v7-22: 8 lanes x 4 points FP32 transpose (aligned 16B SoA -> 4x 32B AVX2 SoA)
JPH_INLINE void PlayForgeTranspose8x4F32(
	const float *in0, const float *in1, const float *in2, const float *in3,
	const float *in4, const float *in5, const float *in6, const float *in7,
	float *outPt0, float *outPt1, float *outPt2, float *outPt3)
{
	__m128 a0 = _mm_load_ps(in0), a1 = _mm_load_ps(in1), a2 = _mm_load_ps(in2), a3 = _mm_load_ps(in3);
	_MM_TRANSPOSE4_PS(a0, a1, a2, a3);
	__m128 b0 = _mm_load_ps(in4), b1 = _mm_load_ps(in5), b2 = _mm_load_ps(in6), b3 = _mm_load_ps(in7);
	_MM_TRANSPOSE4_PS(b0, b1, b2, b3);
	_mm256_store_ps(outPt0, _mm256_insertf128_ps(_mm256_castps128_ps256(a0), b0, 1));
	_mm256_store_ps(outPt1, _mm256_insertf128_ps(_mm256_castps128_ps256(a1), b1, 1));
	_mm256_store_ps(outPt2, _mm256_insertf128_ps(_mm256_castps128_ps256(a2), b2, 1));
	_mm256_store_ps(outPt3, _mm256_insertf128_ps(_mm256_castps128_ps256(a3), b3, 1));
}

// PlayForge v7-30: 8x4 FP32 transpose that also returns the 4 transposed YMM vectors (zero STLF reload stalls!)
JPH_INLINE void PlayForgeTranspose8x4F32Out(
	const float *in0, const float *in1, const float *in2, const float *in3,
	const float *in4, const float *in5, const float *in6, const float *in7,
	float *outPt0, float *outPt1, float *outPt2, float *outPt3,
	__m256 &outV0, __m256 &outV1, __m256 &outV2, __m256 &outV3)
{
	__m128 a0 = _mm_load_ps(in0), a1 = _mm_load_ps(in1), a2 = _mm_load_ps(in2), a3 = _mm_load_ps(in3);
	_MM_TRANSPOSE4_PS(a0, a1, a2, a3);
	__m128 b0 = _mm_load_ps(in4), b1 = _mm_load_ps(in5), b2 = _mm_load_ps(in6), b3 = _mm_load_ps(in7);
	_MM_TRANSPOSE4_PS(b0, b1, b2, b3);
	outV0 = _mm256_insertf128_ps(_mm256_castps128_ps256(a0), b0, 1);
	outV1 = _mm256_insertf128_ps(_mm256_castps128_ps256(a1), b1, 1);
	outV2 = _mm256_insertf128_ps(_mm256_castps128_ps256(a2), b2, 1);
	outV3 = _mm256_insertf128_ps(_mm256_castps128_ps256(a3), b3, 1);
	_mm256_store_ps(outPt0, outV0);
	_mm256_store_ps(outPt1, outV1);
	_mm256_store_ps(outPt2, outV2);
	_mm256_store_ps(outPt3, outV3);
}

// PlayForge v7-22: 8 lanes x 4 points FP16 transpose (pure SSE2 unpacklo/hi_epi16/32/64 — zero FP32->FP16 conversion!)
JPH_INLINE void PlayForgeTranspose8x4U16(
	const uint16 *in0, const uint16 *in1, const uint16 *in2, const uint16 *in3,
	const uint16 *in4, const uint16 *in5, const uint16 *in6, const uint16 *in7,
	uint16 *outPt0, uint16 *outPt1, uint16 *outPt2, uint16 *outPt3)
{
	const __m128i r0 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in0));
	const __m128i r1 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in1));
	const __m128i r2 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in2));
	const __m128i r3 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in3));
	const __m128i r4 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in4));
	const __m128i r5 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in5));
	const __m128i r6 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in6));
	const __m128i r7 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in7));

	const __m128i t01 = _mm_unpacklo_epi16(r0, r1);
	const __m128i t23 = _mm_unpacklo_epi16(r2, r3);
	const __m128i t45 = _mm_unpacklo_epi16(r4, r5);
	const __m128i t67 = _mm_unpacklo_epi16(r6, r7);

	const __m128i q03_01 = _mm_unpacklo_epi32(t01, t23);
	const __m128i q03_23 = _mm_unpackhi_epi32(t01, t23);
	const __m128i q47_01 = _mm_unpacklo_epi32(t45, t67);
	const __m128i q47_23 = _mm_unpackhi_epi32(t45, t67);

	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt0), _mm_unpacklo_epi64(q03_01, q47_01));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt1), _mm_unpackhi_epi64(q03_01, q47_01));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt2), _mm_unpacklo_epi64(q03_23, q47_23));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt3), _mm_unpackhi_epi64(q03_23, q47_23));
}

// PlayForge v7-22: 8 lanes x 4 points FP16 transpose with IEEE-754 half sign flip (StatDyn -> DynStat normalization)
JPH_INLINE void PlayForgeTranspose8x4U16Neg(
	const uint16 *in0, const uint16 *in1, const uint16 *in2, const uint16 *in3,
	const uint16 *in4, const uint16 *in5, const uint16 *in6, const uint16 *in7,
	uint16 *outPt0, uint16 *outPt1, uint16 *outPt2, uint16 *outPt3)
{
	const __m128i sign_mask = _mm_set1_epi16(short(0x8000));
	const __m128i r0 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in0));
	const __m128i r1 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in1));
	const __m128i r2 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in2));
	const __m128i r3 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in3));
	const __m128i r4 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in4));
	const __m128i r5 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in5));
	const __m128i r6 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in6));
	const __m128i r7 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in7));

	const __m128i t01 = _mm_unpacklo_epi16(r0, r1);
	const __m128i t23 = _mm_unpacklo_epi16(r2, r3);
	const __m128i t45 = _mm_unpacklo_epi16(r4, r5);
	const __m128i t67 = _mm_unpacklo_epi16(r6, r7);

	const __m128i q03_01 = _mm_unpacklo_epi32(t01, t23);
	const __m128i q03_23 = _mm_unpackhi_epi32(t01, t23);
	const __m128i q47_01 = _mm_unpacklo_epi32(t45, t67);
	const __m128i q47_23 = _mm_unpackhi_epi32(t45, t67);

	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt0), _mm_xor_si128(_mm_unpacklo_epi64(q03_01, q47_01), sign_mask));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt1), _mm_xor_si128(_mm_unpackhi_epi64(q03_01, q47_01), sign_mask));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt2), _mm_xor_si128(_mm_unpacklo_epi64(q03_23, q47_23), sign_mask));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outPt3), _mm_xor_si128(_mm_unpackhi_epi64(q03_23, q47_23), sign_mask));
}

// PlayForge v7-30: Direct 8x uint16 FP16 store for 1..3-point CompactIsoContact fast-pack
JPH_INLINE void PlayForgeStore8U16(uint16 *outDst, uint16 v0, uint16 v1, uint16 v2, uint16 v3, uint16 v4, uint16 v5, uint16 v6, uint16 v7)
{
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outDst), _mm_setr_epi16(short(v0), short(v1), short(v2), short(v3), short(v4), short(v5), short(v6), short(v7)));
}

JPH_INLINE void PlayForgeStore8U16Neg(uint16 *outDst, uint16 v0, uint16 v1, uint16 v2, uint16 v3, uint16 v4, uint16 v5, uint16 v6, uint16 v7)
{
	const __m128i sign_mask = _mm_set1_epi16(short(0x8000));
	const __m128i v = _mm_setr_epi16(short(v0), short(v1), short(v2), short(v3), short(v4), short(v5), short(v6), short(v7));
	_mm_storeu_si128(reinterpret_cast<__m128i *>(outDst), _mm_xor_si128(v, sign_mask));
}
#else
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

JPH_INLINE __m256 PlayForgeLoadIsoArm8(const float *inPtr)
{
	return _mm256_loadu_ps(inPtr);
}

JPH_INLINE float PlayForgePackIsoArmScalar(float inVal)
{
	return inVal;
}

JPH_INLINE void PlayForgePackIsoArms8(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	const float *inP4, const float *inP5, const float *inP6, const float *inP7,
	float *outX, float *outY, float *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inP4);
	__m128 v5 = _mm_loadu_ps(inP5);
	__m128 v6 = _mm_loadu_ps(inP6);
	__m128 v7 = _mm_loadu_ps(inP7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	_mm256_storeu_ps(outX, _mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1));
	_mm256_storeu_ps(outY, _mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1));
	_mm256_storeu_ps(outZ, _mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1));
}

JPH_INLINE void PlayForgePackIsoArms8Neg(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	const float *inP4, const float *inP5, const float *inP6, const float *inP7,
	float *outX, float *outY, float *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inP4);
	__m128 v5 = _mm_loadu_ps(inP5);
	__m128 v6 = _mm_loadu_ps(inP6);
	__m128 v7 = _mm_loadu_ps(inP7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	const __m256 neg = _mm256_set1_ps(-0.0f);
	_mm256_storeu_ps(outX, _mm256_xor_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1), neg));
	_mm256_storeu_ps(outY, _mm256_xor_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1), neg));
	_mm256_storeu_ps(outZ, _mm256_xor_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1), neg));
}

JPH_INLINE void PlayForgePackScaledArms8(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	const float *inP4, const float *inP5, const float *inP6, const float *inP7,
	__m256 inInvScale,
	float *outX, float *outY, float *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inP4);
	__m128 v5 = _mm_loadu_ps(inP5);
	__m128 v6 = _mm_loadu_ps(inP6);
	__m128 v7 = _mm_loadu_ps(inP7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	_mm256_storeu_ps(outX, _mm256_mul_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1), inInvScale));
	_mm256_storeu_ps(outY, _mm256_mul_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1), inInvScale));
	_mm256_storeu_ps(outZ, _mm256_mul_ps(_mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1), inInvScale));
}
#endif

// PlayForge v7-2 / v7-22: Zero-STLF 8-wide AVX2 batch header packer for (nx, ny, nz, mu) + vectorized exact GetTangents(t1, t2)
template <bool NegateAxes = false>
JPH_INLINE void PlayForgePackIsoNormalsMuTangents8(
	const float *inN0, const float *inN1, const float *inN2, const float *inN3,
	const float *inN4, const float *inN5, const float *inN6, const float *inN7,
	float *outNx, float *outNy, float *outNz, float *outMu,
	float *outT1x, float *outT1y, float *outT1z,
	float *outT2x, float *outT2y, float *outT2z)
{
	__m128 v0 = _mm_loadu_ps(inN0);
	__m128 v1 = _mm_loadu_ps(inN1);
	__m128 v2 = _mm_loadu_ps(inN2);
	__m128 v3 = _mm_loadu_ps(inN3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 v4 = _mm_loadu_ps(inN4);
	__m128 v5 = _mm_loadu_ps(inN5);
	__m128 v6 = _mm_loadu_ps(inN6);
	__m128 v7 = _mm_loadu_ps(inN7);
	_MM_TRANSPOSE4_PS(v4, v5, v6, v7);

	const __m256 nx = _mm256_insertf128_ps(_mm256_castps128_ps256(v0), v4, 1);
	const __m256 ny = _mm256_insertf128_ps(_mm256_castps128_ps256(v1), v5, 1);
	const __m256 nz = _mm256_insertf128_ps(_mm256_castps128_ps256(v2), v6, 1);
	const __m256 mu = _mm256_insertf128_ps(_mm256_castps128_ps256(v3), v7, 1);

	// Exact vectorized Vec3::GetNormalizedPerpendicular() + n.Cross(t1) (PlayForge v7-30: rsqrt + 1 NR for ~4x faster inv_len)
	const __m256 abs_mask = _mm256_castsi256_ps(_mm256_set1_epi32(0x7FFFFFFF));
	const __m256 zero = _mm256_setzero_ps();
	const __m256 half = _mm256_set1_ps(0.5f);
	const __m256 one_half = _mm256_set1_ps(1.5f);
	const __m256 tiny = _mm256_set1_ps(1.0e-30f);
	const __m256 cmp_xy = _mm256_cmp_ps(_mm256_and_ps(nx, abs_mask), _mm256_and_ps(ny, abs_mask), _CMP_GT_OQ);
	const __m256 a = _mm256_blendv_ps(ny, nx, cmp_xy);
	const __m256 len_sq = _mm256_max_ps(_mm256_fmadd_ps(a, a, _mm256_mul_ps(nz, nz)), tiny);
	__m256 inv_len = _mm256_rsqrt_ps(len_sq);
	inv_len = _mm256_mul_ps(inv_len, _mm256_fnmadd_ps(_mm256_mul_ps(half, len_sq), _mm256_mul_ps(inv_len, inv_len), one_half));
	const __m256 nz_il = _mm256_mul_ps(nz, inv_len);
	const __m256 t1x = _mm256_and_ps(nz_il, cmp_xy);
	const __m256 t1y = _mm256_andnot_ps(cmp_xy, nz_il);
	const __m256 t1z = _mm256_sub_ps(zero, _mm256_mul_ps(a, inv_len));
	const __m256 t2x = _mm256_fmsub_ps(ny, t1z, _mm256_mul_ps(nz, t1y));
	const __m256 t2y = _mm256_fmsub_ps(nz, t1x, _mm256_mul_ps(nx, t1z));
	const __m256 t2z = _mm256_fmsub_ps(nx, t1y, _mm256_mul_ps(ny, t1x));

	_mm256_storeu_ps(outMu, mu);
	if constexpr (NegateAxes)
	{
		const __m256 neg = _mm256_set1_ps(-0.0f);
		_mm256_storeu_ps(outNx, _mm256_xor_ps(nx, neg));
		_mm256_storeu_ps(outNy, _mm256_xor_ps(ny, neg));
		_mm256_storeu_ps(outNz, _mm256_xor_ps(nz, neg));
		_mm256_storeu_ps(outT1x, _mm256_xor_ps(t1x, neg));
		_mm256_storeu_ps(outT1y, _mm256_xor_ps(t1y, neg));
		_mm256_storeu_ps(outT1z, _mm256_xor_ps(t1z, neg));
		_mm256_storeu_ps(outT2x, _mm256_xor_ps(t2x, neg));
		_mm256_storeu_ps(outT2y, _mm256_xor_ps(t2y, neg));
		_mm256_storeu_ps(outT2z, _mm256_xor_ps(t2z, neg));
	}
	else
	{
		_mm256_storeu_ps(outNx, nx);
		_mm256_storeu_ps(outNy, ny);
		_mm256_storeu_ps(outNz, nz);
		_mm256_storeu_ps(outT1x, t1x);
		_mm256_storeu_ps(outT1y, t1y);
		_mm256_storeu_ps(outT1z, t1z);
		_mm256_storeu_ps(outT2x, t2x);
		_mm256_storeu_ps(outT2y, t2y);
		_mm256_storeu_ps(outT2z, t2z);
	}
}

JPH_INLINE void PlayForgeStore8Floats(float *outDst, float v0, float v1, float v2, float v3, float v4, float v5, float v6, float v7)
{
	_mm256_storeu_ps(outDst, _mm256_setr_ps(v0, v1, v2, v3, v4, v5, v6, v7));
}

// 8-wide SoA contact batch for isotropic pairs (handles DynDyn, DynStat, StatDyn mixed in the same 8 lanes!)
struct alignas(32) PlayForgeSimdBatch8Iso
{
	uint32 bodyIdx1[8];
	uint32 bodyIdx2[8];
	void *cachedPtBase[8];
	float nx[8], ny[8], nz[8];
	float t1x[8], t1y[8], t1z[8];
	float t2x[8], t2y[8], t2z[8];
	float invM1[8], invM2[8];
	float invI1[8], invI2[8];
	float mu[8];
	uint8 laneNumPoints[8];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;      // max(np[0..7]), 1..4
	uint8 hasFriction;    // 1 if any lane has friction
	uint32 firstPoint;    // index into mSimdIsoPoints (count = numPoints)
	uint32 lastConvStamp;  // PlayForge v7-30: monotonic (iter<<6)|split stamp when batch converged (0 = active)
	uint8 dirtyLaneMask;   // PlayForge v7-30: per-lane bitmask of lambdas modified since WarmStart load (skips clean lanes in StoreAppliedImpulses)
	uint8 allZeroBias;     // PlayForge v7-30: 1 if all 8xnp biasN == 0 (skips biasN load+sub in solve loop)
	uint8 allPoseStatic;   // PlayForge v7-30: bit0=all pose-static, bit1=lazy-deferred zero-lambda batch (cidx[8] in nx[8]), bit2=deferred is StatDyn
	uint8 allNoActiveBias; // PlayForge v7-30: 1 if no biasN < 0 and no (biasN > 0 && lambdaN > 0) (enables exact AM-GM zero-vel skip)
};

// 8-wide SoA contact point for general (non-isotropic) body pairs (toothpicks, capsules, convex hulls)
// PlayForge v7-16: FP32 solver state/effMass (224B) + F16C FP16 lever-arms & normalized invI*arms (576B) = 800B (-41.9% bandwidth vs 1376B!)
#if defined(PLAYFORGE_AVX2_FP16_SOLVER)
struct alignas(32) PlayForgeSimdPoint8Gen
{
	// Full FP32 solver state & effective masses (224B)
	float effMassN[8];
	float biasN[8];
	float lambdaN[8];
	float effMassF1[8];
	float lambdaF1[8];
	float effMassF2[8];
	float lambdaF2[8];
	// F16C FP16 lever-arm cross products & spectral-norm normalized invI*(r x axis) (576B)
	uint16 r1xN_x[8], r1xN_y[8], r1xN_z[8];
	uint16 r2xN_x[8], r2xN_y[8], r2xN_z[8];
	uint16 invI1_r1xN_x[8], invI1_r1xN_y[8], invI1_r1xN_z[8];
	uint16 invI2_r2xN_x[8], invI2_r2xN_y[8], invI2_r2xN_z[8];
	uint16 r1xT1_x[8], r1xT1_y[8], r1xT1_z[8];
	uint16 r2xT1_x[8], r2xT1_y[8], r2xT1_z[8];
	uint16 invI1_r1xT1_x[8], invI1_r1xT1_y[8], invI1_r1xT1_z[8];
	uint16 invI2_r2xT1_x[8], invI2_r2xT1_y[8], invI2_r2xT1_z[8];
	uint16 r1xT2_x[8], r1xT2_y[8], r1xT2_z[8];
	uint16 r2xT2_x[8], r2xT2_y[8], r2xT2_z[8];
	uint16 invI1_r1xT2_x[8], invI1_r1xT2_y[8], invI1_r1xT2_z[8];
	uint16 invI2_r2xT2_x[8], invI2_r2xT2_y[8], invI2_r2xT2_z[8];
};
static_assert(sizeof(PlayForgeSimdPoint8Gen) == 800, "PlayForgeSimdPoint8Gen must be 800 bytes");
#else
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
#endif

// 8-wide SoA contact batch for general (non-isotropic) pairs
struct alignas(32) PlayForgeSimdBatch8Gen
{
	uint32 bodyIdx1[8];
	uint32 bodyIdx2[8];
	void *cachedPtBase[8];
	float nx[8], ny[8], nz[8];
	float t1x[8], t1y[8], t1z[8];
	float t2x[8], t2y[8], t2z[8];
	float invM1[8], invM2[8];
	float invI1Scale[8], invI2Scale[8];
	float mu[8];
	uint8 laneNumPoints[8];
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

// 8-wide AVX2 Warm-Start core with pre-computed (any_n, any_f) and loop-invariant invM/invI/normal/tangent factoring (PlayForge v7-30)
template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch8IsoCore(
	PlayForgeSimdBatch8Iso &ioBatch,
	PlayForgeSimdPoint8Iso *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio,
	bool inAnyN,
	bool inAnyF)
{
	const uint32 np = ioBatch.numPoints;
	const bool unit_ratio = (inWarmStartRatio == 1.0f);
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;

	if ((!inAnyN && !inAnyF) || (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0))
		return;
	if (!unit_ratio)
		ioBatch.dirtyLaneMask = 0xFFu;

	const __m256 zero = _mm256_setzero_ps();
	const __m256 ratio = _mm256_set1_ps(inWarmStartRatio);
	const __m256 invM1 = _mm256_loadu_ps(ioBatch.invM1);
	const __m256 invI1 = _mm256_loadu_ps(ioBatch.invI1);

	if (ioBatch.dynMask2 == 0)
	{
		__m256 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
		__m256 tx1 = zero, ty1 = zero, tz1 = zero;
		if (inAnyF)
		{
			__m256 sum_f1 = zero, sum_f2 = zero;
			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint8Iso &pt = ioPts[i];
				__m256 lf1 = _mm256_loadu_ps(pt.lambdaF1);
				__m256 lf2 = _mm256_loadu_ps(pt.lambdaF2);
				if (!unit_ratio)
				{
					lf1 = _mm256_mul_ps(lf1, ratio);
					lf2 = _mm256_mul_ps(lf2, ratio);
					_mm256_storeu_ps(pt.lambdaF1, lf1);
					_mm256_storeu_ps(pt.lambdaF2, lf2);
				}
				sum_f1 = _mm256_add_ps(sum_f1, lf1);
				sum_f2 = _mm256_add_ps(sum_f2, lf2);
				tx1 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r1xT1_x), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r1xT2_x), tx1));
				ty1 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r1xT1_y), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r1xT2_y), ty1));
				tz1 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r1xT1_z), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r1xT2_z), tz1));
			}
			const __m256 lix = _mm256_fmadd_ps(_mm256_loadu_ps(ioBatch.t1x), sum_f1, _mm256_mul_ps(_mm256_loadu_ps(ioBatch.t2x), sum_f2));
			const __m256 liy = _mm256_fmadd_ps(_mm256_loadu_ps(ioBatch.t1y), sum_f1, _mm256_mul_ps(_mm256_loadu_ps(ioBatch.t2y), sum_f2));
			const __m256 liz = _mm256_fmadd_ps(_mm256_loadu_ps(ioBatch.t1z), sum_f1, _mm256_mul_ps(_mm256_loadu_ps(ioBatch.t2z), sum_f2));
			v1x = _mm256_fnmadd_ps(invM1, lix, v1x);
			v1y = _mm256_fnmadd_ps(invM1, liy, v1y);
			v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
		}
		if (inAnyN)
		{
			__m256 sum_ln = zero;
			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint8Iso &pt = ioPts[i];
				__m256 ln = _mm256_loadu_ps(pt.lambdaN);
				if (!unit_ratio)
				{
					ln = _mm256_mul_ps(ln, ratio);
					_mm256_storeu_ps(pt.lambdaN, ln);
				}
				sum_ln = _mm256_add_ps(sum_ln, ln);
				tx1 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r1xN_x), tx1);
				ty1 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r1xN_y), ty1);
				tz1 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r1xN_z), tz1);
			}
			const __m256 ln_m1 = _mm256_mul_ps(sum_ln, invM1);
			v1x = _mm256_fnmadd_ps(ln_m1, _mm256_loadu_ps(ioBatch.nx), v1x);
			v1y = _mm256_fnmadd_ps(ln_m1, _mm256_loadu_ps(ioBatch.ny), v1y);
			v1z = _mm256_fnmadd_ps(ln_m1, _mm256_loadu_ps(ioBatch.nz), v1z);
		}
		w1x = _mm256_fnmadd_ps(invI1, tx1, w1x);
		w1y = _mm256_fnmadd_ps(invI1, ty1, w1y);
		w1z = _mm256_fnmadd_ps(invI1, tz1, w1z);
		PlayForgeScatter8Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		return;
	}

	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	if (ioBatch.dynMask1 != 0)
		PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 invM2 = _mm256_loadu_ps(ioBatch.invM2);
	const __m256 invI2 = _mm256_loadu_ps(ioBatch.invI2);
	__m256 tx1 = zero, ty1 = zero, tz1 = zero;
	__m256 tx2 = zero, ty2 = zero, tz2 = zero;

	if (inAnyF)
	{
		__m256 sum_f1 = zero, sum_f2 = zero;
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Iso &pt = ioPts[i];
			__m256 lf1 = _mm256_loadu_ps(pt.lambdaF1);
			__m256 lf2 = _mm256_loadu_ps(pt.lambdaF2);
			if (!unit_ratio)
			{
				lf1 = _mm256_mul_ps(lf1, ratio);
				lf2 = _mm256_mul_ps(lf2, ratio);
				_mm256_storeu_ps(pt.lambdaF1, lf1);
				_mm256_storeu_ps(pt.lambdaF2, lf2);
			}
			sum_f1 = _mm256_add_ps(sum_f1, lf1);
			sum_f2 = _mm256_add_ps(sum_f2, lf2);
			tx1 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r1xT1_x), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r1xT2_x), tx1));
			ty1 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r1xT1_y), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r1xT2_y), ty1));
			tz1 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r1xT1_z), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r1xT2_z), tz1));
			tx2 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r2xT1_x), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r2xT2_x), tx2));
			ty2 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r2xT1_y), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r2xT2_y), ty2));
			tz2 = _mm256_fmadd_ps(lf1, PlayForgeLoadIsoArm8(pt.r2xT1_z), _mm256_fmadd_ps(lf2, PlayForgeLoadIsoArm8(pt.r2xT2_z), tz2));
		}
		const __m256 lix = _mm256_fmadd_ps(_mm256_loadu_ps(ioBatch.t1x), sum_f1, _mm256_mul_ps(_mm256_loadu_ps(ioBatch.t2x), sum_f2));
		const __m256 liy = _mm256_fmadd_ps(_mm256_loadu_ps(ioBatch.t1y), sum_f1, _mm256_mul_ps(_mm256_loadu_ps(ioBatch.t2y), sum_f2));
		const __m256 liz = _mm256_fmadd_ps(_mm256_loadu_ps(ioBatch.t1z), sum_f1, _mm256_mul_ps(_mm256_loadu_ps(ioBatch.t2z), sum_f2));
		v1x = _mm256_fnmadd_ps(invM1, lix, v1x);
		v1y = _mm256_fnmadd_ps(invM1, liy, v1y);
		v1z = _mm256_fnmadd_ps(invM1, liz, v1z);
		v2x = _mm256_fmadd_ps(invM2, lix, v2x);
		v2y = _mm256_fmadd_ps(invM2, liy, v2y);
		v2z = _mm256_fmadd_ps(invM2, liz, v2z);
	}
	if (inAnyN)
	{
		__m256 sum_ln = zero;
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Iso &pt = ioPts[i];
			__m256 ln = _mm256_loadu_ps(pt.lambdaN);
			if (!unit_ratio)
			{
				ln = _mm256_mul_ps(ln, ratio);
				_mm256_storeu_ps(pt.lambdaN, ln);
			}
			sum_ln = _mm256_add_ps(sum_ln, ln);
			tx1 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r1xN_x), tx1);
			ty1 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r1xN_y), ty1);
			tz1 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r1xN_z), tz1);
			tx2 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r2xN_x), tx2);
			ty2 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r2xN_y), ty2);
			tz2 = _mm256_fmadd_ps(ln, PlayForgeLoadIsoArm8(pt.r2xN_z), tz2);
		}
		const __m256 nx = _mm256_loadu_ps(ioBatch.nx);
		const __m256 ny = _mm256_loadu_ps(ioBatch.ny);
		const __m256 nz = _mm256_loadu_ps(ioBatch.nz);
		const __m256 ln_m1 = _mm256_mul_ps(sum_ln, invM1);
		const __m256 ln_m2 = _mm256_mul_ps(sum_ln, invM2);
		v1x = _mm256_fnmadd_ps(ln_m1, nx, v1x);
		v1y = _mm256_fnmadd_ps(ln_m1, ny, v1y);
		v1z = _mm256_fnmadd_ps(ln_m1, nz, v1z);
		v2x = _mm256_fmadd_ps(ln_m2, nx, v2x);
		v2y = _mm256_fmadd_ps(ln_m2, ny, v2y);
		v2z = _mm256_fmadd_ps(ln_m2, nz, v2z);
	}
	w1x = _mm256_fnmadd_ps(invI1, tx1, w1x);
	w1y = _mm256_fnmadd_ps(invI1, ty1, w1y);
	w1z = _mm256_fnmadd_ps(invI1, tz1, w1z);
	w2x = _mm256_fmadd_ps(invI2, tx2, w2x);
	w2y = _mm256_fmadd_ps(invI2, ty2, w2y);
	w2z = _mm256_fmadd_ps(invI2, tz2, w2z);

	PlayForgeScatter8Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter8Bodies(ioBodies, ioBatch.bodyIdx2, ioBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

// 8-wide AVX2 Warm-Start for isotropic batch (PlayForge v6/v7-30: F16C lever-arms + DynStat fast path + zero-lambda & unit-ratio skips)
template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch8Iso(
	PlayForgeSimdBatch8Iso &ioBatch,
	PlayForgeSimdPoint8Iso *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	const uint32 np = ioBatch.numPoints;
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;

	if (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0)
		return;

	// PlayForge v7-30: Pre-check if all lambdas are zero using integer VPTEST (safe against IEEE-754 exponent OR forming QNaN!)
	const __m256i abs_mask_i = _mm256_set1_epi32(0x7FFFFFFF);
	__m256i any_n_i = _mm256_setzero_si256();
	__m256i any_f_i = _mm256_setzero_si256();
	for (uint32 i = 0; i < np; ++i)
	{
		const PlayForgeSimdPoint8Iso &pt = ioPts[i];
		any_n_i = _mm256_or_si256(any_n_i, _mm256_and_si256(_mm256_loadu_si256(reinterpret_cast<const __m256i *>(pt.lambdaN)), abs_mask_i));
		if (ioBatch.hasFriction)
		{
			any_f_i = _mm256_or_si256(any_f_i, _mm256_and_si256(_mm256_loadu_si256(reinterpret_cast<const __m256i *>(pt.lambdaF1)), abs_mask_i));
			any_f_i = _mm256_or_si256(any_f_i, _mm256_and_si256(_mm256_loadu_si256(reinterpret_cast<const __m256i *>(pt.lambdaF2)), abs_mask_i));
		}
	}
	const bool any_n = (_mm256_testz_si256(any_n_i, any_n_i) == 0);
	const bool any_f = ioBatch.hasFriction && (_mm256_testz_si256(any_f_i, any_f_i) == 0);
	PlayForgeWarmStartSimdBatch8IsoCore(ioBatch, ioPts, ioBodies, inWarmStartRatio, any_n, any_f);
}

// 8-wide AVX2 Warm-Start for general (non-isotropic) batch (PlayForge v7-16: FP16 arms + invIScale + DynStat fast path)
template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch8Gen(
	const PlayForgeSimdBatch8Gen &inBatch,
	PlayForgeSimdPoint8Gen *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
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
	const __m256 invI1S = _mm256_loadu_ps(inBatch.invI1Scale);
	const uint32 np = inBatch.numPoints;

	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return;
		__m256 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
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

				const __m256 s1_f1 = _mm256_mul_ps(lf1, invI1S);
				const __m256 s1_f2 = _mm256_mul_ps(lf2, invI1S);
				w1x = _mm256_fnmadd_ps(s1_f1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_x), _mm256_fnmadd_ps(s1_f2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_x), w1x));
				w1y = _mm256_fnmadd_ps(s1_f1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_y), _mm256_fnmadd_ps(s1_f2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_y), w1y));
				w1z = _mm256_fnmadd_ps(s1_f1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_z), _mm256_fnmadd_ps(s1_f2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_z), w1z));
			}
			const __m256 ln = _mm256_mul_ps(_mm256_loadu_ps(pt.lambdaN), ratio);
			_mm256_storeu_ps(pt.lambdaN, ln);
			const __m256 ln_m1 = _mm256_mul_ps(ln, invM1);
			v1x = _mm256_fnmadd_ps(ln_m1, nx, v1x);
			v1y = _mm256_fnmadd_ps(ln_m1, ny, v1y);
			v1z = _mm256_fnmadd_ps(ln_m1, nz, v1z);
			const __m256 s1_n = _mm256_mul_ps(ln, invI1S);
			w1x = _mm256_fnmadd_ps(s1_n, PlayForgeLoadIsoArm8(pt.invI1_r1xN_x), w1x);
			w1y = _mm256_fnmadd_ps(s1_n, PlayForgeLoadIsoArm8(pt.invI1_r1xN_y), w1y);
			w1z = _mm256_fnmadd_ps(s1_n, PlayForgeLoadIsoArm8(pt.invI1_r1xN_z), w1z);
		}
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		return;
	}

	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	const __m256 zero = _mm256_setzero_ps();
	if (inBatch.dynMask1 != 0)
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 invM2 = _mm256_loadu_ps(inBatch.invM2);
	const __m256 invI2S = _mm256_loadu_ps(inBatch.invI2Scale);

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

			const __m256 s1_f1 = _mm256_mul_ps(lf1, invI1S);
			const __m256 s1_f2 = _mm256_mul_ps(lf2, invI1S);
			w1x = _mm256_fnmadd_ps(s1_f1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_x), _mm256_fnmadd_ps(s1_f2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_x), w1x));
			w1y = _mm256_fnmadd_ps(s1_f1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_y), _mm256_fnmadd_ps(s1_f2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_y), w1y));
			w1z = _mm256_fnmadd_ps(s1_f1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_z), _mm256_fnmadd_ps(s1_f2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_z), w1z));
			const __m256 s2_f1 = _mm256_mul_ps(lf1, invI2S);
			const __m256 s2_f2 = _mm256_mul_ps(lf2, invI2S);
			w2x = _mm256_fmadd_ps(s2_f1, PlayForgeLoadIsoArm8(pt.invI2_r2xT1_x), _mm256_fmadd_ps(s2_f2, PlayForgeLoadIsoArm8(pt.invI2_r2xT2_x), w2x));
			w2y = _mm256_fmadd_ps(s2_f1, PlayForgeLoadIsoArm8(pt.invI2_r2xT1_y), _mm256_fmadd_ps(s2_f2, PlayForgeLoadIsoArm8(pt.invI2_r2xT2_y), w2y));
			w2z = _mm256_fmadd_ps(s2_f1, PlayForgeLoadIsoArm8(pt.invI2_r2xT1_z), _mm256_fmadd_ps(s2_f2, PlayForgeLoadIsoArm8(pt.invI2_r2xT2_z), w2z));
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

		const __m256 s1_n = _mm256_mul_ps(ln, invI1S);
		const __m256 s2_n = _mm256_mul_ps(ln, invI2S);
		w1x = _mm256_fnmadd_ps(s1_n, PlayForgeLoadIsoArm8(pt.invI1_r1xN_x), w1x);
		w1y = _mm256_fnmadd_ps(s1_n, PlayForgeLoadIsoArm8(pt.invI1_r1xN_y), w1y);
		w1z = _mm256_fnmadd_ps(s1_n, PlayForgeLoadIsoArm8(pt.invI1_r1xN_z), w1z);
		w2x = _mm256_fmadd_ps(s2_n, PlayForgeLoadIsoArm8(pt.invI2_r2xN_x), w2x);
		w2y = _mm256_fmadd_ps(s2_n, PlayForgeLoadIsoArm8(pt.invI2_r2xN_y), w2y);
		w2z = _mm256_fmadd_ps(s2_n, PlayForgeLoadIsoArm8(pt.invI2_r2xN_z), w2z);
	}

	PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

// 8-wide AVX2 Velocity Solver for isotropic batch (PlayForge v6/v7-30: F16C lever-arms + DynStat fast path + monotonic active-set skip)
template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch8Iso(
	PlayForgeSimdBatch8Iso &ioBatch,
	PlayForgeSimdPoint8Iso *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u,
	bool inAllowSkip = false)
{
	// PlayForge v7-30: Monotonic (iter, split) active-set skip — if this batch already converged (<= eps)
	// and NO participating dynamic body received a significant impulse since lastConvStamp, velocities
	// are unchanged and solving is a mathematical no-op (skips 2KB PlayForgeSimdPoint8Iso reads + 72 F16C + 280 FMAs!).
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		const uint32 conv = ioBatch.lastConvStamp;
		uint32 max_st = max(
			max(max(ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp)),
			max(max(ioBodies[ioBatch.bodyIdx1[4]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[5]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx1[6]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[7]].mLastActiveStamp)));
		if (ioBatch.dynMask2 != 0u)
		{
			const uint32 max_st2 = max(
				max(max(ioBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp),
					max(ioBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp)),
				max(max(ioBodies[ioBatch.bodyIdx2[4]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[5]].mLastActiveStamp),
					max(ioBodies[ioBatch.bodyIdx2[6]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[7]].mLastActiveStamp)));
			max_st = max(max_st, max_st2);
		}
		if (max_st <= conv)
			return false;
	}

	const __m256 zero = _mm256_setzero_ps();
	const __m256 invM1 = _mm256_loadu_ps(ioBatch.invM1);
	const __m256 invI1 = _mm256_loadu_ps(ioBatch.invI1);
	const __m256 abs_mask = _mm256_castsi256_ps(_mm256_set1_epi32(0x7FFFFFFF));
	__m256 max_delta = zero;
	const uint32 np = ioBatch.numPoints;

	// PlayForge v6: Dedicated DynStat fast path (zero body2 gather/loads/FMAs/scatter)
	if (ioBatch.dynMask2 == 0)
	{
		if (ioBatch.dynMask1 == 0)
			return false;
		__m256 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		// PlayForge v7-30: Exact no-sqrt L2 Cauchy-Schwarz / AM-GM zero-velocity early-out on iter 0 OR woken-up previously-converged no-active-bias batches
		if ((!inAllowSkip || ioBatch.lastConvStamp != 0u) && inUseEps && inSolveStamp != 0u && ioBatch.allNoActiveBias != 0u)
		{
			const __m256 v_sq = _mm256_fmadd_ps(v1x, v1x, _mm256_fmadd_ps(v1y, v1y, _mm256_mul_ps(v1z, v1z)));
			const __m256 w_sq = _mm256_fmadd_ps(w1x, w1x, _mm256_fmadd_ps(w1y, w1y, _mm256_mul_ps(w1z, w1z)));
			const __m256 one_v = _mm256_set1_ps(1.0f);
			const __m256 eff_im1 = _mm256_min_ps(one_v, invM1);
			const __m256 eff_ii1 = _mm256_min_ps(one_v, invI1);
			const __m256 v_lim_s = _mm256_mul_ps(eff_im1, _mm256_set1_ps(3.0e-6f));
			const __m256 v_lim_sq = _mm256_mul_ps(v_lim_s, v_lim_s);
			const __m256 w_lim_sq = _mm256_mul_ps(_mm256_mul_ps(eff_im1, eff_ii1), _mm256_set1_ps(3.6e-11f));
			const __m256 fail = _mm256_or_ps(_mm256_cmp_ps(v_sq, v_lim_sq, _CMP_NLE_UQ), _mm256_cmp_ps(w_sq, w_lim_sq, _CMP_NLE_UQ));
			if (_mm256_movemask_ps(fail) == 0)
			{
				ioBatch.lastConvStamp = inSolveStamp;
				return false;
			}
		}

		if (ioBatch.hasFriction)
		{
			const __m256 t1x = _mm256_loadu_ps(ioBatch.t1x);
			const __m256 t1y = _mm256_loadu_ps(ioBatch.t1y);
			const __m256 t1z = _mm256_loadu_ps(ioBatch.t1z);
			const __m256 t2x = _mm256_loadu_ps(ioBatch.t2x);
			const __m256 t2y = _mm256_loadu_ps(ioBatch.t2y);
			const __m256 t2z = _mm256_loadu_ps(ioBatch.t2z);
			const __m256 mu = _mm256_loadu_ps(ioBatch.mu);
			const __m256 half = _mm256_set1_ps(0.5f);
			const __m256 one_half = _mm256_set1_ps(1.5f);
			const __m256 tiny = _mm256_set1_ps(1.0e-30f);

			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint8Iso &pt = ioPts[i];
				const __m256 r1xT1x = PlayForgeLoadIsoArm8(pt.r1xT1_x);
				const __m256 r1xT1y = PlayForgeLoadIsoArm8(pt.r1xT1_y);
				const __m256 r1xT1z = PlayForgeLoadIsoArm8(pt.r1xT1_z);

				__m256 jv1 = _mm256_mul_ps(t1x, v1x);
				jv1 = _mm256_fmadd_ps(t1y, v1y, jv1);
				jv1 = _mm256_fmadd_ps(t1z, v1z, jv1);
				jv1 = _mm256_fmadd_ps(r1xT1x, w1x, jv1);
				jv1 = _mm256_fmadd_ps(r1xT1y, w1y, jv1);
				jv1 = _mm256_fmadd_ps(r1xT1z, w1z, jv1);

				const __m256 r1xT2x = PlayForgeLoadIsoArm8(pt.r1xT2_x);
				const __m256 r1xT2y = PlayForgeLoadIsoArm8(pt.r1xT2_y);
				const __m256 r1xT2z = PlayForgeLoadIsoArm8(pt.r1xT2_z);

				__m256 jv2 = _mm256_mul_ps(t2x, v1x);
				jv2 = _mm256_fmadd_ps(t2y, v1y, jv2);
				jv2 = _mm256_fmadd_ps(t2z, v1z, jv2);
				jv2 = _mm256_fmadd_ps(r1xT2x, w1x, jv2);
				jv2 = _mm256_fmadd_ps(r1xT2y, w1y, jv2);
				jv2 = _mm256_fmadd_ps(r1xT2z, w1z, jv2);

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

				const __m256 s1_d1 = _mm256_mul_ps(d1, invI1);
				const __m256 s1_d2 = _mm256_mul_ps(d2, invI1);
				w1x = _mm256_fnmadd_ps(s1_d1, r1xT1x, _mm256_fnmadd_ps(s1_d2, r1xT2x, w1x));
				w1y = _mm256_fnmadd_ps(s1_d1, r1xT1y, _mm256_fnmadd_ps(s1_d2, r1xT2y, w1y));
				w1z = _mm256_fnmadd_ps(s1_d1, r1xT1z, _mm256_fnmadd_ps(s1_d2, r1xT2z, w1z));
			}
		}

		const __m256 nx = _mm256_loadu_ps(ioBatch.nx);
		const __m256 ny = _mm256_loadu_ps(ioBatch.ny);
		const __m256 nz = _mm256_loadu_ps(ioBatch.nz);
		const __m256 nm1x = _mm256_mul_ps(nx, invM1);
		const __m256 nm1y = _mm256_mul_ps(ny, invM1);
		const __m256 nm1z = _mm256_mul_ps(nz, invM1);

		const bool zero_bias = (ioBatch.allZeroBias != 0u);
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Iso &pt = ioPts[i];
			const __m256 r1xNx = PlayForgeLoadIsoArm8(pt.r1xN_x);
			const __m256 r1xNy = PlayForgeLoadIsoArm8(pt.r1xN_y);
			const __m256 r1xNz = PlayForgeLoadIsoArm8(pt.r1xN_z);

			__m256 jv = _mm256_mul_ps(nx, v1x);
			jv = _mm256_fmadd_ps(ny, v1y, jv);
			jv = _mm256_fmadd_ps(nz, v1z, jv);
			jv = _mm256_fmadd_ps(r1xNx, w1x, jv);
			jv = _mm256_fmadd_ps(r1xNy, w1y, jv);
			jv = _mm256_fmadd_ps(r1xNz, w1z, jv);

			const __m256 old_l = _mm256_loadu_ps(pt.lambdaN);
			const __m256 jv_b = zero_bias ? jv : _mm256_sub_ps(jv, _mm256_loadu_ps(pt.biasN));
			const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassN), jv_b, old_l));
			const __m256 dl = _mm256_sub_ps(new_l, old_l);
			_mm256_storeu_ps(pt.lambdaN, new_l);
			max_delta = _mm256_max_ps(max_delta, _mm256_and_ps(dl, abs_mask));

			v1x = _mm256_fnmadd_ps(dl, nm1x, v1x);
			v1y = _mm256_fnmadd_ps(dl, nm1y, v1y);
			v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);

			const __m256 s1_dl = _mm256_mul_ps(dl, invI1);
			w1x = _mm256_fnmadd_ps(s1_dl, r1xNx, w1x);
			w1y = _mm256_fnmadd_ps(s1_dl, r1xNy, w1y);
			w1z = _mm256_fnmadd_ps(s1_dl, r1xNz, w1z);
		}

		const int chg_mask = _mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ));
		const bool any_changed = (chg_mask != 0);
		if (any_changed)
		{
			ioBatch.dirtyLaneMask |= uint8(chg_mask);
			PlayForgeScatter8Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		}
		const __m256 dv_scale1 = _mm256_max_ps(_mm256_set1_ps(1.0f), invM1);
		const int sig_mask = inUseEps ? _mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale1), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ)) : chg_mask;
		if (inSolveStamp != 0u)
		{
			if (sig_mask != 0)
			{
				ioBatch.lastConvStamp = 0u;
				const uint32 m1 = uint32(sig_mask) & uint32(ioBatch.dynMask1);
				if (m1 & 0x01u) ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x02u) ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x04u) ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x08u) ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x10u) ioBodies[ioBatch.bodyIdx1[4]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x20u) ioBodies[ioBatch.bodyIdx1[5]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x40u) ioBodies[ioBatch.bodyIdx1[6]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x80u) ioBodies[ioBatch.bodyIdx1[7]].mLastActiveStamp = inSolveStamp;
			}
			else
			{
				ioBatch.lastConvStamp = inSolveStamp;
			}
		}
		return sig_mask != 0;
	}

	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	if (ioBatch.dynMask1 != 0)
		PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 invM2 = _mm256_loadu_ps(ioBatch.invM2);
	const __m256 invI2 = _mm256_loadu_ps(ioBatch.invI2);

	// PlayForge v7-30: Exact no-sqrt L2 Cauchy-Schwarz / AM-GM zero-velocity early-out on iter 0 OR woken-up previously-converged no-active-bias DynDyn batches
	if ((!inAllowSkip || ioBatch.lastConvStamp != 0u) && inUseEps && inSolveStamp != 0u && ioBatch.allNoActiveBias != 0u)
	{
		const __m256 invM_sum = _mm256_add_ps(invM1, invM2);
		const __m256 dvx = _mm256_sub_ps(v1x, v2x), dvy = _mm256_sub_ps(v1y, v2y), dvz = _mm256_sub_ps(v1z, v2z);
		const __m256 dv_sq = _mm256_fmadd_ps(dvx, dvx, _mm256_fmadd_ps(dvy, dvy, _mm256_mul_ps(dvz, dvz)));
		const __m256 w1_sq = _mm256_fmadd_ps(w1x, w1x, _mm256_fmadd_ps(w1y, w1y, _mm256_mul_ps(w1z, w1z)));
		const __m256 w2_sq = _mm256_fmadd_ps(w2x, w2x, _mm256_fmadd_ps(w2y, w2y, _mm256_mul_ps(w2z, w2z)));
		const __m256 one_v = _mm256_set1_ps(1.0f);
		const __m256 eff_ims = _mm256_min_ps(one_v, invM_sum);
		const __m256 v_lim_s = _mm256_mul_ps(eff_ims, _mm256_set1_ps(3.0e-6f));
		const __m256 v_lim_sq = _mm256_mul_ps(v_lim_s, v_lim_s);
		const __m256 w1_lim_sq = _mm256_mul_ps(_mm256_mul_ps(eff_ims, _mm256_min_ps(one_v, invI1)), _mm256_set1_ps(3.6e-11f));
		const __m256 w2_lim_sq = _mm256_mul_ps(_mm256_mul_ps(eff_ims, _mm256_min_ps(one_v, invI2)), _mm256_set1_ps(3.6e-11f));
		const __m256 fail = _mm256_or_ps(
			_mm256_cmp_ps(dv_sq, v_lim_sq, _CMP_NLE_UQ),
			_mm256_or_ps(_mm256_cmp_ps(w1_sq, w1_lim_sq, _CMP_NLE_UQ), _mm256_cmp_ps(w2_sq, w2_lim_sq, _CMP_NLE_UQ)));
		if (_mm256_movemask_ps(fail) == 0)
		{
			ioBatch.lastConvStamp = inSolveStamp;
			return false;
		}
	}

	// 1. Friction pass
	if (ioBatch.hasFriction)
	{
		const __m256 t1x = _mm256_loadu_ps(ioBatch.t1x);
		const __m256 t1y = _mm256_loadu_ps(ioBatch.t1y);
		const __m256 t1z = _mm256_loadu_ps(ioBatch.t1z);
		const __m256 t2x = _mm256_loadu_ps(ioBatch.t2x);
		const __m256 t2y = _mm256_loadu_ps(ioBatch.t2y);
		const __m256 t2z = _mm256_loadu_ps(ioBatch.t2z);
		const __m256 mu = _mm256_loadu_ps(ioBatch.mu);
		const __m256 half = _mm256_set1_ps(0.5f);
		const __m256 one_half = _mm256_set1_ps(1.5f);
		const __m256 tiny = _mm256_set1_ps(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Iso &pt = ioPts[i];
			const __m256 dvx = _mm256_sub_ps(v1x, v2x);
			const __m256 dvy = _mm256_sub_ps(v1y, v2y);
			const __m256 dvz = _mm256_sub_ps(v1z, v2z);

			const __m256 r1xT1x = PlayForgeLoadIsoArm8(pt.r1xT1_x);
			const __m256 r1xT1y = PlayForgeLoadIsoArm8(pt.r1xT1_y);
			const __m256 r1xT1z = PlayForgeLoadIsoArm8(pt.r1xT1_z);
			const __m256 r2xT1x = PlayForgeLoadIsoArm8(pt.r2xT1_x);
			const __m256 r2xT1y = PlayForgeLoadIsoArm8(pt.r2xT1_y);
			const __m256 r2xT1z = PlayForgeLoadIsoArm8(pt.r2xT1_z);

			__m256 jv1 = _mm256_mul_ps(t1x, dvx);
			jv1 = _mm256_fmadd_ps(t1y, dvy, jv1);
			jv1 = _mm256_fmadd_ps(t1z, dvz, jv1);
			jv1 = _mm256_fmadd_ps(r1xT1x, w1x, jv1);
			jv1 = _mm256_fmadd_ps(r1xT1y, w1y, jv1);
			jv1 = _mm256_fmadd_ps(r1xT1z, w1z, jv1);
			jv1 = _mm256_fnmadd_ps(r2xT1x, w2x, jv1);
			jv1 = _mm256_fnmadd_ps(r2xT1y, w2y, jv1);
			jv1 = _mm256_fnmadd_ps(r2xT1z, w2z, jv1);

			const __m256 r1xT2x = PlayForgeLoadIsoArm8(pt.r1xT2_x);
			const __m256 r1xT2y = PlayForgeLoadIsoArm8(pt.r1xT2_y);
			const __m256 r1xT2z = PlayForgeLoadIsoArm8(pt.r1xT2_z);
			const __m256 r2xT2x = PlayForgeLoadIsoArm8(pt.r2xT2_x);
			const __m256 r2xT2y = PlayForgeLoadIsoArm8(pt.r2xT2_y);
			const __m256 r2xT2z = PlayForgeLoadIsoArm8(pt.r2xT2_z);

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
	const __m256 nx = _mm256_loadu_ps(ioBatch.nx);
	const __m256 ny = _mm256_loadu_ps(ioBatch.ny);
	const __m256 nz = _mm256_loadu_ps(ioBatch.nz);
	const __m256 nm1x = _mm256_mul_ps(nx, invM1);
	const __m256 nm1y = _mm256_mul_ps(ny, invM1);
	const __m256 nm1z = _mm256_mul_ps(nz, invM1);
	const __m256 nm2x = _mm256_mul_ps(nx, invM2);
	const __m256 nm2y = _mm256_mul_ps(ny, invM2);
	const __m256 nm2z = _mm256_mul_ps(nz, invM2);

	const bool zero_bias2 = (ioBatch.allZeroBias != 0u);
	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint8Iso &pt = ioPts[i];
		const __m256 r1xNx = PlayForgeLoadIsoArm8(pt.r1xN_x);
		const __m256 r1xNy = PlayForgeLoadIsoArm8(pt.r1xN_y);
		const __m256 r1xNz = PlayForgeLoadIsoArm8(pt.r1xN_z);
		const __m256 r2xNx = PlayForgeLoadIsoArm8(pt.r2xN_x);
		const __m256 r2xNy = PlayForgeLoadIsoArm8(pt.r2xN_y);
		const __m256 r2xNz = PlayForgeLoadIsoArm8(pt.r2xN_z);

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
		const __m256 jv_b = zero_bias2 ? jv : _mm256_sub_ps(jv, _mm256_loadu_ps(pt.biasN));
		const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassN), jv_b, old_l));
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

	const int chg_mask = _mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ));
	const bool any_changed = (chg_mask != 0);
	if (any_changed)
	{
		ioBatch.dirtyLaneMask |= uint8(chg_mask);
		PlayForgeScatter8Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter8Bodies(ioBodies, ioBatch.bodyIdx2, ioBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	const __m256 dv_scale12 = _mm256_max_ps(_mm256_set1_ps(1.0f), _mm256_add_ps(invM1, invM2));
	const int sig_mask = inUseEps ? _mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale12), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ)) : chg_mask;
	if (inSolveStamp != 0u)
	{
		if (sig_mask != 0)
		{
			ioBatch.lastConvStamp = 0u;
			const uint32 m1 = uint32(sig_mask) & uint32(ioBatch.dynMask1);
			if (m1 & 0x01u) ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x02u) ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x04u) ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x08u) ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x10u) ioBodies[ioBatch.bodyIdx1[4]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x20u) ioBodies[ioBatch.bodyIdx1[5]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x40u) ioBodies[ioBatch.bodyIdx1[6]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x80u) ioBodies[ioBatch.bodyIdx1[7]].mLastActiveStamp = inSolveStamp;
			const uint32 m2 = uint32(sig_mask) & uint32(ioBatch.dynMask2);
			if (m2 & 0x01u) ioBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x02u) ioBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x04u) ioBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x08u) ioBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x10u) ioBodies[ioBatch.bodyIdx2[4]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x20u) ioBodies[ioBatch.bodyIdx2[5]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x40u) ioBodies[ioBatch.bodyIdx2[6]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x80u) ioBodies[ioBatch.bodyIdx2[7]].mLastActiveStamp = inSolveStamp;
		}
		else
		{
			ioBatch.lastConvStamp = inSolveStamp;
		}
	}
	return sig_mask != 0;
}

// 8-wide AVX2 Velocity Solver for general (non-isotropic) batch (PlayForge v7-16/v7-30: FP16 arms + invIScale + DynStat fast path + active-set stamping)
template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch8Gen(
	const PlayForgeSimdBatch8Gen &inBatch,
	PlayForgeSimdPoint8Gen *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u)
{
	const __m256 zero = _mm256_setzero_ps();
	const __m256 invM1 = _mm256_loadu_ps(inBatch.invM1);
	const __m256 invI1S = _mm256_loadu_ps(inBatch.invI1Scale);
	const __m256 abs_mask = _mm256_castsi256_ps(_mm256_set1_epi32(0x7FFFFFFF));
	__m256 max_delta = zero;
	const uint32 np = inBatch.numPoints;

	// PlayForge v7-16: Dedicated DynStat fast path (zero body2 gather/loads/FMAs/scatter)
	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return false;
		__m256 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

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
				__m256 jv1 = _mm256_mul_ps(t1x, v1x);
				jv1 = _mm256_fmadd_ps(t1y, v1y, jv1);
				jv1 = _mm256_fmadd_ps(t1z, v1z, jv1);
				jv1 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT1_x), w1x, jv1);
				jv1 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT1_y), w1y, jv1);
				jv1 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT1_z), w1z, jv1);

				__m256 jv2 = _mm256_mul_ps(t2x, v1x);
				jv2 = _mm256_fmadd_ps(t2y, v1y, jv2);
				jv2 = _mm256_fmadd_ps(t2z, v1z, jv2);
				jv2 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT2_x), w1x, jv2);
				jv2 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT2_y), w1y, jv2);
				jv2 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT2_z), w1z, jv2);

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

				const __m256 s1_d1 = _mm256_mul_ps(d1, invI1S);
				const __m256 s1_d2 = _mm256_mul_ps(d2, invI1S);
				w1x = _mm256_fnmadd_ps(s1_d1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_x), _mm256_fnmadd_ps(s1_d2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_x), w1x));
				w1y = _mm256_fnmadd_ps(s1_d1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_y), _mm256_fnmadd_ps(s1_d2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_y), w1y));
				w1z = _mm256_fnmadd_ps(s1_d1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_z), _mm256_fnmadd_ps(s1_d2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_z), w1z));
			}
		}

		const __m256 nx = _mm256_loadu_ps(inBatch.nx);
		const __m256 ny = _mm256_loadu_ps(inBatch.ny);
		const __m256 nz = _mm256_loadu_ps(inBatch.nz);
		const __m256 nm1x = _mm256_mul_ps(nx, invM1);
		const __m256 nm1y = _mm256_mul_ps(ny, invM1);
		const __m256 nm1z = _mm256_mul_ps(nz, invM1);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint8Gen &pt = ioPts[i];
			__m256 jv = _mm256_mul_ps(nx, v1x);
			jv = _mm256_fmadd_ps(ny, v1y, jv);
			jv = _mm256_fmadd_ps(nz, v1z, jv);
			jv = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xN_x), w1x, jv);
			jv = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xN_y), w1y, jv);
			jv = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xN_z), w1z, jv);

			const __m256 old_l = _mm256_loadu_ps(pt.lambdaN);
			const __m256 new_l = _mm256_max_ps(zero, _mm256_fmadd_ps(_mm256_loadu_ps(pt.effMassN), _mm256_sub_ps(jv, _mm256_loadu_ps(pt.biasN)), old_l));
			const __m256 dl = _mm256_sub_ps(new_l, old_l);
			_mm256_storeu_ps(pt.lambdaN, new_l);
			max_delta = _mm256_max_ps(max_delta, _mm256_and_ps(dl, abs_mask));

			v1x = _mm256_fnmadd_ps(dl, nm1x, v1x);
			v1y = _mm256_fnmadd_ps(dl, nm1y, v1y);
			v1z = _mm256_fnmadd_ps(dl, nm1z, v1z);

			const __m256 s1_dl = _mm256_mul_ps(dl, invI1S);
			w1x = _mm256_fnmadd_ps(s1_dl, PlayForgeLoadIsoArm8(pt.invI1_r1xN_x), w1x);
			w1y = _mm256_fnmadd_ps(s1_dl, PlayForgeLoadIsoArm8(pt.invI1_r1xN_y), w1y);
			w1z = _mm256_fnmadd_ps(s1_dl, PlayForgeLoadIsoArm8(pt.invI1_r1xN_z), w1z);
		}

		const int chg_mask = _mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ));
		const bool any_changed = (chg_mask != 0);
		if (any_changed)
			PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		const __m256 dv_scale_g1 = _mm256_max_ps(_mm256_set1_ps(1.0f), invM1);
		const int sig_mask = inUseEps ? _mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale_g1), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ)) : chg_mask;
		if (inSolveStamp != 0u && sig_mask != 0)
		{
			const uint32 m1 = uint32(sig_mask) & uint32(inBatch.dynMask1);
			if (m1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x10u) ioBodies[inBatch.bodyIdx1[4]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x20u) ioBodies[inBatch.bodyIdx1[5]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x40u) ioBodies[inBatch.bodyIdx1[6]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x80u) ioBodies[inBatch.bodyIdx1[7]].mLastActiveStamp = inSolveStamp;
		}
		return sig_mask != 0;
	}

	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	if (inBatch.dynMask1 != 0)
		PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather8Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m256 invM2 = _mm256_loadu_ps(inBatch.invM2);
	const __m256 invI2S = _mm256_loadu_ps(inBatch.invI2Scale);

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
			jv1 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT1_x), w1x, jv1);
			jv1 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT1_y), w1y, jv1);
			jv1 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT1_z), w1z, jv1);
			jv1 = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xT1_x), w2x, jv1);
			jv1 = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xT1_y), w2y, jv1);
			jv1 = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xT1_z), w2z, jv1);

			__m256 jv2 = _mm256_mul_ps(t2x, dvx);
			jv2 = _mm256_fmadd_ps(t2y, dvy, jv2);
			jv2 = _mm256_fmadd_ps(t2z, dvz, jv2);
			jv2 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT2_x), w1x, jv2);
			jv2 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT2_y), w1y, jv2);
			jv2 = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xT2_z), w1z, jv2);
			jv2 = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xT2_x), w2x, jv2);
			jv2 = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xT2_y), w2y, jv2);
			jv2 = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xT2_z), w2z, jv2);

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

			const __m256 s1_d1 = _mm256_mul_ps(d1, invI1S);
			const __m256 s1_d2 = _mm256_mul_ps(d2, invI1S);
			w1x = _mm256_fnmadd_ps(s1_d1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_x), _mm256_fnmadd_ps(s1_d2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_x), w1x));
			w1y = _mm256_fnmadd_ps(s1_d1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_y), _mm256_fnmadd_ps(s1_d2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_y), w1y));
			w1z = _mm256_fnmadd_ps(s1_d1, PlayForgeLoadIsoArm8(pt.invI1_r1xT1_z), _mm256_fnmadd_ps(s1_d2, PlayForgeLoadIsoArm8(pt.invI1_r1xT2_z), w1z));
			const __m256 s2_d1 = _mm256_mul_ps(d1, invI2S);
			const __m256 s2_d2 = _mm256_mul_ps(d2, invI2S);
			w2x = _mm256_fmadd_ps(s2_d1, PlayForgeLoadIsoArm8(pt.invI2_r2xT1_x), _mm256_fmadd_ps(s2_d2, PlayForgeLoadIsoArm8(pt.invI2_r2xT2_x), w2x));
			w2y = _mm256_fmadd_ps(s2_d1, PlayForgeLoadIsoArm8(pt.invI2_r2xT1_y), _mm256_fmadd_ps(s2_d2, PlayForgeLoadIsoArm8(pt.invI2_r2xT2_y), w2y));
			w2z = _mm256_fmadd_ps(s2_d1, PlayForgeLoadIsoArm8(pt.invI2_r2xT1_z), _mm256_fmadd_ps(s2_d2, PlayForgeLoadIsoArm8(pt.invI2_r2xT2_z), w2z));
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
		jv = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xN_x), w1x, jv);
		jv = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xN_y), w1y, jv);
		jv = _mm256_fmadd_ps(PlayForgeLoadIsoArm8(pt.r1xN_z), w1z, jv);
		jv = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xN_x), w2x, jv);
		jv = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xN_y), w2y, jv);
		jv = _mm256_fnmadd_ps(PlayForgeLoadIsoArm8(pt.r2xN_z), w2z, jv);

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

		const __m256 s1_dl = _mm256_mul_ps(dl, invI1S);
		const __m256 s2_dl = _mm256_mul_ps(dl, invI2S);
		w1x = _mm256_fnmadd_ps(s1_dl, PlayForgeLoadIsoArm8(pt.invI1_r1xN_x), w1x);
		w1y = _mm256_fnmadd_ps(s1_dl, PlayForgeLoadIsoArm8(pt.invI1_r1xN_y), w1y);
		w1z = _mm256_fnmadd_ps(s1_dl, PlayForgeLoadIsoArm8(pt.invI1_r1xN_z), w1z);
		w2x = _mm256_fmadd_ps(s2_dl, PlayForgeLoadIsoArm8(pt.invI2_r2xN_x), w2x);
		w2y = _mm256_fmadd_ps(s2_dl, PlayForgeLoadIsoArm8(pt.invI2_r2xN_y), w2y);
		w2z = _mm256_fmadd_ps(s2_dl, PlayForgeLoadIsoArm8(pt.invI2_r2xN_z), w2z);
	}

	const int chg_mask = _mm256_movemask_ps(_mm256_cmp_ps(max_delta, zero, _CMP_GT_OQ));
	const bool any_changed = (chg_mask != 0);
	if (any_changed)
	{
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter8Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	const __m256 dv_scale_g12 = _mm256_max_ps(_mm256_set1_ps(1.0f), _mm256_add_ps(invM1, invM2));
	const int sig_mask = inUseEps ? _mm256_movemask_ps(_mm256_cmp_ps(_mm256_mul_ps(max_delta, dv_scale_g12), _mm256_set1_ps(1.0e-5f), _CMP_GT_OQ)) : chg_mask;
	if (inSolveStamp != 0u && sig_mask != 0)
	{
		const uint32 m1 = uint32(sig_mask) & uint32(inBatch.dynMask1);
		if (m1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x10u) ioBodies[inBatch.bodyIdx1[4]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x20u) ioBodies[inBatch.bodyIdx1[5]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x40u) ioBodies[inBatch.bodyIdx1[6]].mLastActiveStamp = inSolveStamp;
		if (m1 & 0x80u) ioBodies[inBatch.bodyIdx1[7]].mLastActiveStamp = inSolveStamp;
		const uint32 m2 = uint32(sig_mask) & uint32(inBatch.dynMask2);
		if (m2 & 0x01u) ioBodies[inBatch.bodyIdx2[0]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x02u) ioBodies[inBatch.bodyIdx2[1]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x04u) ioBodies[inBatch.bodyIdx2[2]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x08u) ioBodies[inBatch.bodyIdx2[3]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x10u) ioBodies[inBatch.bodyIdx2[4]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x20u) ioBodies[inBatch.bodyIdx2[5]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x40u) ioBodies[inBatch.bodyIdx2[6]].mLastActiveStamp = inSolveStamp;
		if (m2 & 0x80u) ioBodies[inBatch.bodyIdx2[7]].mLastActiveStamp = inSolveStamp;
	}
	return sig_mask != 0;
}

// PlayForge v7-30: Ultra-fast 15-ns skip test for lazy-deferred zero-lambda isotropic batches.
// Returns true iff ALL 8 lanes are mathematically guaranteed to have |dl| < 1e-5f (zero impulse -> skip materialization & solve!).
template <class SolverBodyT>
JPH_INLINE bool PlayForgeTrySkipDeferredSimdBatch8Iso(
	PlayForgeSimdBatch8Iso &ioBatch,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp,
	bool inAllowSkip)
{
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		const uint32 conv = ioBatch.lastConvStamp;
		uint32 max_st = max(
			max(max(ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp)),
			max(max(ioBodies[ioBatch.bodyIdx1[4]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[5]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx1[6]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[7]].mLastActiveStamp)));
		if (ioBatch.dynMask2 != 0u)
		{
			const uint32 max_st2 = max(
				max(max(ioBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp),
					max(ioBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp)),
				max(max(ioBodies[ioBatch.bodyIdx2[4]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[5]].mLastActiveStamp),
					max(ioBodies[ioBatch.bodyIdx2[6]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[7]].mLastActiveStamp)));
			max_st = max(max_st, max_st2);
		}
		if (max_st <= conv)
			return true;
	}
	if (!inUseEps)
		return false;

	const __m256 invM1 = _mm256_loadu_ps(ioBatch.invM1);
	const __m256 invI1 = _mm256_loadu_ps(ioBatch.invI1);
	__m256 v1x, v1y, v1z, w1x, w1y, w1z;
	PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

	if (ioBatch.dynMask2 == 0u)
	{
		const __m256 v_sq = _mm256_fmadd_ps(v1x, v1x, _mm256_fmadd_ps(v1y, v1y, _mm256_mul_ps(v1z, v1z)));
		const __m256 w_sq = _mm256_fmadd_ps(w1x, w1x, _mm256_fmadd_ps(w1y, w1y, _mm256_mul_ps(w1z, w1z)));
		const __m256 one_v = _mm256_set1_ps(1.0f);
		const __m256 eff_im1 = _mm256_min_ps(one_v, invM1);
		const __m256 eff_ii1 = _mm256_min_ps(one_v, invI1);
		const __m256 v_lim_s = _mm256_mul_ps(eff_im1, _mm256_set1_ps(3.0e-6f));
		const __m256 v_lim_sq = _mm256_mul_ps(v_lim_s, v_lim_s);
		const __m256 w_lim_sq = _mm256_mul_ps(_mm256_mul_ps(eff_im1, eff_ii1), _mm256_set1_ps(3.6e-11f));
		const __m256 fail = _mm256_or_ps(_mm256_cmp_ps(v_sq, v_lim_sq, _CMP_NLE_UQ), _mm256_cmp_ps(w_sq, w_lim_sq, _CMP_NLE_UQ));
		if (_mm256_movemask_ps(fail) == 0)
		{
			if (inSolveStamp != 0u)
				ioBatch.lastConvStamp = inSolveStamp;
			return true;
		}
		return false;
	}

	__m256 v2x, v2y, v2z, w2x, w2y, w2z;
	PlayForgeGather8Bodies(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
	const __m256 invM2 = _mm256_loadu_ps(ioBatch.invM2);
	const __m256 invI2 = _mm256_loadu_ps(ioBatch.invI2);
	const __m256 invM_sum = _mm256_add_ps(invM1, invM2);
	const __m256 dvx = _mm256_sub_ps(v1x, v2x), dvy = _mm256_sub_ps(v1y, v2y), dvz = _mm256_sub_ps(v1z, v2z);
	const __m256 dv_sq = _mm256_fmadd_ps(dvx, dvx, _mm256_fmadd_ps(dvy, dvy, _mm256_mul_ps(dvz, dvz)));
	const __m256 w1_sq = _mm256_fmadd_ps(w1x, w1x, _mm256_fmadd_ps(w1y, w1y, _mm256_mul_ps(w1z, w1z)));
	const __m256 w2_sq = _mm256_fmadd_ps(w2x, w2x, _mm256_fmadd_ps(w2y, w2y, _mm256_mul_ps(w2z, w2z)));
	const __m256 one_v = _mm256_set1_ps(1.0f);
	const __m256 eff_ims = _mm256_min_ps(one_v, invM_sum);
	const __m256 v_lim_s = _mm256_mul_ps(eff_ims, _mm256_set1_ps(3.0e-6f));
	const __m256 v_lim_sq = _mm256_mul_ps(v_lim_s, v_lim_s);
	const __m256 w1_lim_sq = _mm256_mul_ps(_mm256_mul_ps(eff_ims, _mm256_min_ps(one_v, invI1)), _mm256_set1_ps(3.6e-11f));
	const __m256 w2_lim_sq = _mm256_mul_ps(_mm256_mul_ps(eff_ims, _mm256_min_ps(one_v, invI2)), _mm256_set1_ps(3.6e-11f));
	const __m256 fail = _mm256_or_ps(
		_mm256_cmp_ps(dv_sq, v_lim_sq, _CMP_NLE_UQ),
		_mm256_or_ps(_mm256_cmp_ps(w1_sq, w1_lim_sq, _CMP_NLE_UQ), _mm256_cmp_ps(w2_sq, w2_lim_sq, _CMP_NLE_UQ)));
	if (_mm256_movemask_ps(fail) == 0)
	{
		if (inSolveStamp != 0u)
			ioBatch.lastConvStamp = inSolveStamp;
		return true;
	}
	return false;
}

// Unified aliases for ContactConstraintManager (AVX2 8-wide)
using PlayForgeSimdPointIso = PlayForgeSimdPoint8Iso;
using PlayForgeSimdBatchIso = PlayForgeSimdBatch8Iso;
using PlayForgeSimdPointGen = PlayForgeSimdPoint8Gen;
using PlayForgeSimdBatchGen = PlayForgeSimdBatch8Gen;

template <class SolverBodyT>
JPH_INLINE bool PlayForgeTrySkipDeferredSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u, bool inAllowSkip = false)
{
	return PlayForgeTrySkipDeferredSimdBatch8Iso(ioBatch, ioBodies, inUseEps, inSolveStamp, inAllowSkip);
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PlayForgeSimdPointIso *ioPts, SolverBodyT *ioBodies, float inWarmStartRatio)
{
	PlayForgeWarmStartSimdBatch8Iso(ioBatch, ioPts, ioBodies, inWarmStartRatio);
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatchGen(const PlayForgeSimdBatchGen &inBatch, PlayForgeSimdPointGen *ioPts, SolverBodyT *ioBodies, float inWarmStartRatio)
{
	PlayForgeWarmStartSimdBatch8Gen(inBatch, ioPts, ioBodies, inWarmStartRatio);
}

template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PlayForgeSimdPointIso *ioPts, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u, bool inAllowSkip = false)
{
	return PlayForgeSolveSimdBatch8Iso(ioBatch, ioPts, ioBodies, inUseEps, inSolveStamp, inAllowSkip);
}

template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatchGen(const PlayForgeSimdBatchGen &inBatch, PlayForgeSimdPointGen *ioPts, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u)
{
	return PlayForgeSolveSimdBatch8Gen(inBatch, ioPts, ioBodies, inUseEps, inSolveStamp);
}

JPH_NAMESPACE_END

#elif defined(__aarch64__)
#define PLAYFORGE_SIMD_CONTACT_SOLVER 1
#define PLAYFORGE_COMPACT_ISO_SOLVER 1
#define PLAYFORGE_SIMD_DUAL_FP32 1
#include <arm_neon.h>

JPH_NAMESPACE_BEGIN

static constexpr uint32 cPlayForgeSimdWidth = 4u;

// Batch descriptor linking a contiguous packed batch of body-disjoint contacts to its 4-wide NEON SIMD batches + scalar remainder
struct PlayForgeSimdBatchDesc
{
	uint32 isoBatchBegin;
	uint32 isoBatchEnd;
	uint32 genBatchBegin;
	uint32 genBatchEnd;
	uint32 remBegin;
	uint32 remEnd;
	uint32 batchCount;
};

// 4-wide SoA contact point for isotropic body pairs (invI = scalar * I):
// PlayForge P1-2: FP32 impulses/effective masses (112B) + ARMv8.0 FP16 lever-arms (144B) = 256B (4 cache lines, -36% L1D/L2 footprint!)
struct alignas(64) PlayForgeSimdPoint4Iso
{
	// Full FP32 solver state & effective masses
	float effMassN[4];
	float biasN[4];
	float lambdaN[4];
	float effMassF1[4];
	float lambdaF1[4];
	float effMassF2[4];
	float lambdaF2[4];
	// ARMv8.0 baseline FP16 lever-arm cross products (single-cycle fcvtl unpack)
	float16_t r1xN_x[4], r1xN_y[4], r1xN_z[4];
	float16_t r2xN_x[4], r2xN_y[4], r2xN_z[4];
	float16_t r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
	float16_t r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
	float16_t r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
	float16_t r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
};
static_assert(sizeof(PlayForgeSimdPoint4Iso) == 256, "PlayForgeSimdPoint4Iso must be 256 bytes (4 cache lines)");

// PlayForge v7-36: 100% FP32-exact 4-wide ARM64 NEON SoA contact point for Standard profile (zero FP16 quantization, 400B)
struct alignas(16) PlayForgeSimdPoint4IsoFp32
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
static_assert(sizeof(PlayForgeSimdPoint4IsoFp32) == 400, "PlayForgeSimdPoint4IsoFp32 must be 400 bytes");

JPH_INLINE float32x4_t PlayForgeLoadF16x4(const float16_t *inPtr)
{
	return vcvt_f32_f16(vld1_f16(inPtr));
}

JPH_INLINE float32x4_t PlayForgeLoadArm4(const float16_t *inPtr)
{
	return vcvt_f32_f16(vld1_f16(inPtr));
}

JPH_INLINE float32x4_t PlayForgeLoadArm4(const float *inPtr)
{
	return vld1q_f32(inPtr);
}

JPH_INLINE float16_t PlayForgePackIsoArmScalar(float inVal)
{
	return float16_t(inVal);
}

JPH_INLINE void PlayForgeAssignArmScalar(float16_t &outDst, float inVal)
{
	outDst = float16_t(inVal);
}

JPH_INLINE void PlayForgeAssignArmScalar(float &outDst, float inVal)
{
	outDst = inVal;
}

// PlayForge v7-2: Zero-STLF 4-wide ARM64 NEON FP16 AoS->SoA lever-arm packer (1x 8B vst1_f16 per axis vs 4x 2B scalar stores!)
JPH_INLINE void PlayForgePackIsoArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	float16_t *outX, float16_t *outY, float16_t *outZ)
{
	const float32x4_t v0 = vld1q_f32(inP0);
	const float32x4_t v1 = vld1q_f32(inP1);
	const float32x4_t v2 = vld1q_f32(inP2);
	const float32x4_t v3 = vld1q_f32(inP3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1);
	const float32x4_t t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3);
	const float32x4_t t3 = vtrn2q_f32(v2, v3);
	const float32x4_t x4 = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
	const float32x4_t y4 = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
	const float32x4_t z4 = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
	vst1_f16(outX, vcvt_f16_f32(x4));
	vst1_f16(outY, vcvt_f16_f32(y4));
	vst1_f16(outZ, vcvt_f16_f32(z4));
}

// PlayForge v7-36: 100% FP32-exact 4-wide ARM64 NEON AoS->SoA lever-arm packer for Standard profile
JPH_INLINE void PlayForgePackIsoArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	float *outX, float *outY, float *outZ)
{
	const float32x4_t v0 = vld1q_f32(inP0);
	const float32x4_t v1 = vld1q_f32(inP1);
	const float32x4_t v2 = vld1q_f32(inP2);
	const float32x4_t v3 = vld1q_f32(inP3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1);
	const float32x4_t t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3);
	const float32x4_t t3 = vtrn2q_f32(v2, v3);
	vst1q_f32(outX, vcombine_f32(vget_low_f32(t0), vget_low_f32(t2)));
	vst1q_f32(outY, vcombine_f32(vget_low_f32(t1), vget_low_f32(t3)));
	vst1q_f32(outZ, vcombine_f32(vget_high_f32(t0), vget_high_f32(t2)));
}

// PlayForge v7-16: 4-wide ARM64 NEON scaled FP16 AoS->SoA packer for normalized invI*(r x axis)
JPH_INLINE void PlayForgePackScaledArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	float32x4_t inInvScale,
	float16_t *outX, float16_t *outY, float16_t *outZ)
{
	const float32x4_t v0 = vld1q_f32(inP0);
	const float32x4_t v1 = vld1q_f32(inP1);
	const float32x4_t v2 = vld1q_f32(inP2);
	const float32x4_t v3 = vld1q_f32(inP3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1);
	const float32x4_t t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3);
	const float32x4_t t3 = vtrn2q_f32(v2, v3);
	const float32x4_t x4 = vmulq_f32(vcombine_f32(vget_low_f32(t0), vget_low_f32(t2)), inInvScale);
	const float32x4_t y4 = vmulq_f32(vcombine_f32(vget_low_f32(t1), vget_low_f32(t3)), inInvScale);
	const float32x4_t z4 = vmulq_f32(vcombine_f32(vget_high_f32(t0), vget_high_f32(t2)), inInvScale);
	vst1_f16(outX, vcvt_f16_f32(x4));
	vst1_f16(outY, vcvt_f16_f32(y4));
	vst1_f16(outZ, vcvt_f16_f32(z4));
}

// PlayForge v7-36: 100% FP32-exact 4-wide ARM64 NEON scaled AoS->SoA packer for Standard profile
JPH_INLINE void PlayForgePackScaledArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	float32x4_t inInvScale,
	float *outX, float *outY, float *outZ)
{
	const float32x4_t v0 = vld1q_f32(inP0);
	const float32x4_t v1 = vld1q_f32(inP1);
	const float32x4_t v2 = vld1q_f32(inP2);
	const float32x4_t v3 = vld1q_f32(inP3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1);
	const float32x4_t t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3);
	const float32x4_t t3 = vtrn2q_f32(v2, v3);
	vst1q_f32(outX, vmulq_f32(vcombine_f32(vget_low_f32(t0), vget_low_f32(t2)), inInvScale));
	vst1q_f32(outY, vmulq_f32(vcombine_f32(vget_low_f32(t1), vget_low_f32(t3)), inInvScale));
	vst1q_f32(outZ, vmulq_f32(vcombine_f32(vget_high_f32(t0), vget_high_f32(t2)), inInvScale));
}

// PlayForge v7-31: Direct 4-wide ARM64 NEON FP32 <-> FP16 store/load & 4x4 transposes for 128B CompactIsoContact + 256B CachedIsoGeom
JPH_INLINE void PlayForgeStore4F16(Vec4Arg inVal, uint16 *out4)
{
	vst1_u16(out4, vreinterpret_u16_f16(vcvt_f16_f32(inVal.mValue)));
}

JPH_INLINE Vec4 PlayForgeLoad4F16(const uint16 *in4)
{
	return Vec4(vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(in4))));
}

JPH_INLINE uint32 PlayForgeNeonMask4(uint32x4_t inMask)
{
	static constexpr uint32 cBits[4] = { 1u, 2u, 4u, 8u };
	return vaddvq_u32(vandq_u32(inMask, vld1q_u32(cBits)));
}

JPH_INLINE void PlayForgeTranspose4x4F32(
	const float *in0, const float *in1, const float *in2, const float *in3,
	float *outPt0, float *outPt1, float *outPt2, float *outPt3)
{
	const float32x4_t v0 = vld1q_f32(in0), v1 = vld1q_f32(in1), v2 = vld1q_f32(in2), v3 = vld1q_f32(in3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1), t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3), t3 = vtrn2q_f32(v2, v3);
	vst1q_f32(outPt0, vcombine_f32(vget_low_f32(t0), vget_low_f32(t2)));
	vst1q_f32(outPt1, vcombine_f32(vget_low_f32(t1), vget_low_f32(t3)));
	vst1q_f32(outPt2, vcombine_f32(vget_high_f32(t0), vget_high_f32(t2)));
	vst1q_f32(outPt3, vcombine_f32(vget_high_f32(t1), vget_high_f32(t3)));
}

JPH_INLINE void PlayForgeTranspose4x4F32Out(
	const float *in0, const float *in1, const float *in2, const float *in3,
	float *outPt0, float *outPt1, float *outPt2, float *outPt3,
	float32x4_t &outV0, float32x4_t &outV1, float32x4_t &outV2, float32x4_t &outV3)
{
	const float32x4_t v0 = vld1q_f32(in0), v1 = vld1q_f32(in1), v2 = vld1q_f32(in2), v3 = vld1q_f32(in3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1), t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3), t3 = vtrn2q_f32(v2, v3);
	outV0 = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
	outV1 = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
	outV2 = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
	outV3 = vcombine_f32(vget_high_f32(t1), vget_high_f32(t3));
	vst1q_f32(outPt0, outV0);
	vst1q_f32(outPt1, outV1);
	vst1q_f32(outPt2, outV2);
	vst1q_f32(outPt3, outV3);
}

JPH_INLINE void PlayForgeTranspose4x4U16(
	const uint16 *in0, const uint16 *in1, const uint16 *in2, const uint16 *in3,
	float16_t *outPt0, float16_t *outPt1, float16_t *outPt2, float16_t *outPt3)
{
	const uint16x4_t r0 = vld1_u16(in0), r1 = vld1_u16(in1), r2 = vld1_u16(in2), r3 = vld1_u16(in3);
	const uint16x4_t t0 = vtrn1_u16(r0, r1), t1 = vtrn2_u16(r0, r1);
	const uint16x4_t t2 = vtrn1_u16(r2, r3), t3 = vtrn2_u16(r2, r3);
	const uint32x2_t u0 = vreinterpret_u32_u16(t0), u1 = vreinterpret_u32_u16(t1);
	const uint32x2_t u2 = vreinterpret_u32_u16(t2), u3 = vreinterpret_u32_u16(t3);
	vst1_f16(outPt0, vreinterpret_f16_u16(vreinterpret_u16_u32(vtrn1_u32(u0, u2))));
	vst1_f16(outPt1, vreinterpret_f16_u16(vreinterpret_u16_u32(vtrn1_u32(u1, u3))));
	vst1_f16(outPt2, vreinterpret_f16_u16(vreinterpret_u16_u32(vtrn2_u32(u0, u2))));
	vst1_f16(outPt3, vreinterpret_f16_u16(vreinterpret_u16_u32(vtrn2_u32(u1, u3))));
}

JPH_INLINE void PlayForgeTranspose4x4U16Neg(
	const uint16 *in0, const uint16 *in1, const uint16 *in2, const uint16 *in3,
	float16_t *outPt0, float16_t *outPt1, float16_t *outPt2, float16_t *outPt3)
{
	const uint16x4_t sign_mask = vdup_n_u16(0x8000u);
	const uint16x4_t r0 = vld1_u16(in0), r1 = vld1_u16(in1), r2 = vld1_u16(in2), r3 = vld1_u16(in3);
	const uint16x4_t t0 = vtrn1_u16(r0, r1), t1 = vtrn2_u16(r0, r1);
	const uint16x4_t t2 = vtrn1_u16(r2, r3), t3 = vtrn2_u16(r2, r3);
	const uint32x2_t u0 = vreinterpret_u32_u16(t0), u1 = vreinterpret_u32_u16(t1);
	const uint32x2_t u2 = vreinterpret_u32_u16(t2), u3 = vreinterpret_u32_u16(t3);
	vst1_f16(outPt0, vreinterpret_f16_u16(veor_u16(vreinterpret_u16_u32(vtrn1_u32(u0, u2)), sign_mask)));
	vst1_f16(outPt1, vreinterpret_f16_u16(veor_u16(vreinterpret_u16_u32(vtrn1_u32(u1, u3)), sign_mask)));
	vst1_f16(outPt2, vreinterpret_f16_u16(veor_u16(vreinterpret_u16_u32(vtrn2_u32(u0, u2)), sign_mask)));
	vst1_f16(outPt3, vreinterpret_f16_u16(veor_u16(vreinterpret_u16_u32(vtrn2_u32(u1, u3)), sign_mask)));
}

JPH_INLINE void PlayForgeStore4U16(float16_t *outDst, uint16 v0, uint16 v1, uint16 v2, uint16 v3)
{
	const uint16 tmp[4] = { v0, v1, v2, v3 };
	vst1_f16(outDst, vreinterpret_f16_u16(vld1_u16(tmp)));
}

JPH_INLINE void PlayForgeStore4U16Neg(float16_t *outDst, uint16 v0, uint16 v1, uint16 v2, uint16 v3)
{
	const uint16 tmp[4] = { uint16(v0 ^ 0x8000u), uint16(v1 ^ 0x8000u), uint16(v2 ^ 0x8000u), uint16(v3 ^ 0x8000u) };
	vst1_f16(outDst, vreinterpret_f16_u16(vld1_u16(tmp)));
}

// PlayForge v7-2 / v7-31: Zero-STLF 4-wide ARM64 NEON batch header packer for (nx, ny, nz, mu) + vectorized exact GetTangents(t1, t2) with optional StatDyn negation
template <bool NegateAxes = false>
JPH_INLINE void PlayForgePackIsoNormalsMuTangents4(
	const float *inN0, const float *inN1, const float *inN2, const float *inN3,
	float *outNx, float *outNy, float *outNz, float *outMu,
	float *outT1x, float *outT1y, float *outT1z,
	float *outT2x, float *outT2y, float *outT2z)
{
	const float32x4_t v0 = vld1q_f32(inN0);
	const float32x4_t v1 = vld1q_f32(inN1);
	const float32x4_t v2 = vld1q_f32(inN2);
	const float32x4_t v3 = vld1q_f32(inN3);
	const float32x4_t t0 = vtrn1q_f32(v0, v1);
	const float32x4_t t1 = vtrn2q_f32(v0, v1);
	const float32x4_t t2 = vtrn1q_f32(v2, v3);
	const float32x4_t t3 = vtrn2q_f32(v2, v3);
	const float32x4_t nx = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
	const float32x4_t ny = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
	const float32x4_t nz = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
	const float32x4_t mu = vcombine_f32(vget_high_f32(t1), vget_high_f32(t3));

	const float32x4_t zero = vdupq_n_f32(0.0f);
	const float32x4_t tiny = vdupq_n_f32(1.0e-30f);
	const uint32x4_t cmp_xy = vcgtq_f32(vabsq_f32(nx), vabsq_f32(ny));
	const float32x4_t a = vbslq_f32(cmp_xy, nx, ny);
	const float32x4_t len_sq = vmaxq_f32(vfmaq_f32(vmulq_f32(nz, nz), a, a), tiny);
	float32x4_t inv_len = vrsqrteq_f32(len_sq);
	inv_len = vmulq_f32(inv_len, vrsqrtsq_f32(vmulq_f32(len_sq, inv_len), inv_len));
	const float32x4_t nz_il = vmulq_f32(nz, inv_len);
	const float32x4_t t1x = vbslq_f32(cmp_xy, nz_il, zero);
	const float32x4_t t1y = vbslq_f32(cmp_xy, zero, nz_il);
	const float32x4_t t1z = vnegq_f32(vmulq_f32(a, inv_len));
	const float32x4_t t2x = vfmsq_f32(vmulq_f32(ny, t1z), nz, t1y);
	const float32x4_t t2y = vfmsq_f32(vmulq_f32(nz, t1x), nx, t1z);
	const float32x4_t t2z = vfmsq_f32(vmulq_f32(nx, t1y), ny, t1x);

	vst1q_f32(outMu, mu);
	if constexpr (NegateAxes)
	{
		vst1q_f32(outNx, vnegq_f32(nx));
		vst1q_f32(outNy, vnegq_f32(ny));
		vst1q_f32(outNz, vnegq_f32(nz));
		vst1q_f32(outT1x, vnegq_f32(t1x));
		vst1q_f32(outT1y, vnegq_f32(t1y));
		vst1q_f32(outT1z, vnegq_f32(t1z));
		vst1q_f32(outT2x, vnegq_f32(t2x));
		vst1q_f32(outT2y, vnegq_f32(t2y));
		vst1q_f32(outT2z, vnegq_f32(t2z));
	}
	else
	{
		vst1q_f32(outNx, nx);
		vst1q_f32(outNy, ny);
		vst1q_f32(outNz, nz);
		vst1q_f32(outT1x, t1x);
		vst1q_f32(outT1y, t1y);
		vst1q_f32(outT1z, t1z);
		vst1q_f32(outT2x, t2x);
		vst1q_f32(outT2y, t2y);
		vst1q_f32(outT2z, t2z);
	}
}

JPH_INLINE void PlayForgeStore4Floats(float *outDst, float v0, float v1, float v2, float v3)
{
	const float tmp[4] = { v0, v1, v2, v3 };
	vst1q_f32(outDst, vld1q_f32(tmp));
}

// 4-wide SoA contact batch for isotropic pairs (handles DynDyn, DynStat, StatDyn mixed in the same 4 lanes)
struct alignas(16) PlayForgeSimdBatch4Iso
{
	uint32 bodyIdx1[4];
	uint32 bodyIdx2[4];
	void *cachedPtBase[4];
	float nx[4], ny[4], nz[4];
	float t1x[4], t1y[4], t1z[4];
	float t2x[4], t2y[4], t2z[4];
	float invM1[4], invM2[4];
	float invI1[4], invI2[4];
	float mu[4];
	uint8 laneNumPoints[4];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;    // max(np[0..3]), 1..4
	uint8 hasFriction;  // 1 if any lane has friction
	uint32 firstPoint;  // index into mSimdIsoPoints (count = numPoints)
	uint32 lastConvStamp;  // PlayForge v7-30: monotonic (iter<<6)|split stamp when batch last converged
	uint8 dirtyLaneMask;   // PlayForge v7-30: per-lane bitmask of lambdas modified
	uint8 allZeroBias;     // PlayForge v7-30: 1 if all 4xnp biasN == 0
	uint8 allPoseStatic;   // PlayForge v7-30: bit0=all pose-static
	uint8 allNoActiveBias; // PlayForge v7-30: 1 if no active bias
};

// 4-wide SoA contact point for general (non-isotropic) body pairs (toothpicks, capsules, convex hulls)
// PlayForge v7-16: FP32 solver state/effMass (112B) + ARMv8.0 FP16 lever-arms & normalized invI*arms (288B) = 400B (-41.9% bandwidth!)
struct alignas(16) PlayForgeSimdPoint4Gen
{
	// Full FP32 solver state & effective masses (112B)
	float effMassN[4];
	float biasN[4];
	float lambdaN[4];
	float effMassF1[4];
	float lambdaF1[4];
	float effMassF2[4];
	float lambdaF2[4];
	// ARMv8.0 baseline FP16 lever-arm cross products & spectral-norm normalized invI*(r x axis) (288B)
	float16_t r1xN_x[4], r1xN_y[4], r1xN_z[4];
	float16_t r2xN_x[4], r2xN_y[4], r2xN_z[4];
	float16_t invI1_r1xN_x[4], invI1_r1xN_y[4], invI1_r1xN_z[4];
	float16_t invI2_r2xN_x[4], invI2_r2xN_y[4], invI2_r2xN_z[4];
	float16_t r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
	float16_t r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
	float16_t invI1_r1xT1_x[4], invI1_r1xT1_y[4], invI1_r1xT1_z[4];
	float16_t invI2_r2xT1_x[4], invI2_r2xT1_y[4], invI2_r2xT1_z[4];
	float16_t r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
	float16_t r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
	float16_t invI1_r1xT2_x[4], invI1_r1xT2_y[4], invI1_r1xT2_z[4];
	float16_t invI2_r2xT2_x[4], invI2_r2xT2_y[4], invI2_r2xT2_z[4];
};
static_assert(sizeof(PlayForgeSimdPoint4Gen) == 400, "PlayForgeSimdPoint4Gen must be 400 bytes");

// PlayForge v7-36: 100% FP32-exact 4-wide ARM64 NEON SoA general contact point for Standard profile (688B)
struct alignas(16) PlayForgeSimdPoint4GenFp32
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
static_assert(sizeof(PlayForgeSimdPoint4GenFp32) == 688, "PlayForgeSimdPoint4GenFp32 must be 688 bytes");

// 4-wide SoA contact batch for general (non-isotropic) pairs
struct alignas(16) PlayForgeSimdBatch4Gen
{
	uint32 bodyIdx1[4];
	uint32 bodyIdx2[4];
	void *cachedPtBase[4];
	float nx[4], ny[4], nz[4];
	float t1x[4], t1y[4], t1z[4];
	float t2x[4], t2y[4], t2z[4];
	float invM1[4], invM2[4];
	float invI1Scale[4], invI2Scale[4];
	float mu[4];
	uint8 laneNumPoints[4];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;    // max(np[0..3]), 1..4
	uint8 hasFriction;  // 1 if any lane has friction
	uint32 firstPoint;  // index into mSimdGenPoints (count = numPoints)
};

// Fast 4-body AoS -> SoA gather via AArch64 NEON 4x3 transpose
template <class SolverBodyT>
JPH_INLINE void PlayForgeGather4Bodies(
	const SolverBodyT *inBodies,
	const uint32 inIdx[4],
	float32x4_t &outVx, float32x4_t &outVy, float32x4_t &outVz,
	float32x4_t &outWx, float32x4_t &outWy, float32x4_t &outWz)
{
	const auto &b0 = inBodies[inIdx[0]];
	const auto &b1 = inBodies[inIdx[1]];
	const auto &b2 = inBodies[inIdx[2]];
	const auto &b3 = inBodies[inIdx[3]];

	const float32x4_t v0 = b0.mLinearVelocity.mValue;
	const float32x4_t v1 = b1.mLinearVelocity.mValue;
	const float32x4_t v2 = b2.mLinearVelocity.mValue;
	const float32x4_t v3 = b3.mLinearVelocity.mValue;
	const float32x4_t vt0 = vtrn1q_f32(v0, v1); // [vx0, vx1, vz0, vz1]
	const float32x4_t vt1 = vtrn2q_f32(v0, v1); // [vy0, vy1, vw0, vw1]
	const float32x4_t vt2 = vtrn1q_f32(v2, v3); // [vx2, vx3, vz2, vz3]
	const float32x4_t vt3 = vtrn2q_f32(v2, v3); // [vy2, vy3, vw2, vw3]
	outVx = vcombine_f32(vget_low_f32(vt0), vget_low_f32(vt2));
	outVy = vcombine_f32(vget_low_f32(vt1), vget_low_f32(vt3));
	outVz = vcombine_f32(vget_high_f32(vt0), vget_high_f32(vt2));

	const float32x4_t w0 = b0.mAngularVelocity.mValue;
	const float32x4_t w1 = b1.mAngularVelocity.mValue;
	const float32x4_t w2 = b2.mAngularVelocity.mValue;
	const float32x4_t w3 = b3.mAngularVelocity.mValue;
	const float32x4_t wt0 = vtrn1q_f32(w0, w1);
	const float32x4_t wt1 = vtrn2q_f32(w0, w1);
	const float32x4_t wt2 = vtrn1q_f32(w2, w3);
	const float32x4_t wt3 = vtrn2q_f32(w2, w3);
	outWx = vcombine_f32(vget_low_f32(wt0), vget_low_f32(wt2));
	outWy = vcombine_f32(vget_low_f32(wt1), vget_low_f32(wt3));
	outWz = vcombine_f32(vget_high_f32(wt0), vget_high_f32(wt2));
}

// Fast 4-body SoA -> AoS scatter via AArch64 NEON 4x4 transpose (preserves Vec3 w == z invariant; never touches static dummy)
template <class SolverBodyT>
JPH_INLINE void PlayForgeScatter4Bodies(
	SolverBodyT *ioBodies,
	const uint32 inIdx[4],
	uint8 inDynMask,
	float32x4_t inVx, float32x4_t inVy, float32x4_t inVz,
	float32x4_t inWx, float32x4_t inWy, float32x4_t inWz)
{
	if (inDynMask == 0)
		return;

	const float32x4_t vt0 = vtrn1q_f32(inVx, inVy);
	const float32x4_t vt1 = vtrn2q_f32(inVx, inVy);
	const float32x4_t vt2 = vtrn1q_f32(inVz, inVz);
	const float32x4_t vt3 = vtrn2q_f32(inVz, inVz);
	const float32x4_t v0 = vcombine_f32(vget_low_f32(vt0), vget_low_f32(vt2));
	const float32x4_t v1 = vcombine_f32(vget_low_f32(vt1), vget_low_f32(vt3));
	const float32x4_t v2 = vcombine_f32(vget_high_f32(vt0), vget_high_f32(vt2));
	const float32x4_t v3 = vcombine_f32(vget_high_f32(vt1), vget_high_f32(vt3));

	const float32x4_t wt0 = vtrn1q_f32(inWx, inWy);
	const float32x4_t wt1 = vtrn2q_f32(inWx, inWy);
	const float32x4_t wt2 = vtrn1q_f32(inWz, inWz);
	const float32x4_t wt3 = vtrn2q_f32(inWz, inWz);
	const float32x4_t w0 = vcombine_f32(vget_low_f32(wt0), vget_low_f32(wt2));
	const float32x4_t w1 = vcombine_f32(vget_low_f32(wt1), vget_low_f32(wt3));
	const float32x4_t w2 = vcombine_f32(vget_high_f32(wt0), vget_high_f32(wt2));
	const float32x4_t w3 = vcombine_f32(vget_high_f32(wt1), vget_high_f32(wt3));

	if (inDynMask == 0x0Fu)
	{
		ioBodies[inIdx[0]].mLinearVelocity.mValue = v0; ioBodies[inIdx[0]].mAngularVelocity.mValue = w0;
		ioBodies[inIdx[1]].mLinearVelocity.mValue = v1; ioBodies[inIdx[1]].mAngularVelocity.mValue = w1;
		ioBodies[inIdx[2]].mLinearVelocity.mValue = v2; ioBodies[inIdx[2]].mAngularVelocity.mValue = w2;
		ioBodies[inIdx[3]].mLinearVelocity.mValue = v3; ioBodies[inIdx[3]].mAngularVelocity.mValue = w3;
	}
	else
	{
		if (inDynMask & 0x01u) { ioBodies[inIdx[0]].mLinearVelocity.mValue = v0; ioBodies[inIdx[0]].mAngularVelocity.mValue = w0; }
		if (inDynMask & 0x02u) { ioBodies[inIdx[1]].mLinearVelocity.mValue = v1; ioBodies[inIdx[1]].mAngularVelocity.mValue = w1; }
		if (inDynMask & 0x04u) { ioBodies[inIdx[2]].mLinearVelocity.mValue = v2; ioBodies[inIdx[2]].mAngularVelocity.mValue = w2; }
		if (inDynMask & 0x08u) { ioBodies[inIdx[3]].mLinearVelocity.mValue = v3; ioBodies[inIdx[3]].mAngularVelocity.mValue = w3; }
	}
}

// 4-wide ARM64 NEON Warm-Start core for isotropic batch (PlayForge v7-31: factored linear/torque sums + unit-ratio skip + zero-lambda skip)
template <class SolverBodyT, class PointIsoT = PlayForgeSimdPoint4Iso>
JPH_INLINE void PlayForgeWarmStartSimdBatch4IsoCore(
	PlayForgeSimdBatch4Iso &ioBatch,
	PointIsoT *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio,
	bool inAnyN,
	bool inAnyF)
{
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;
	if (!inAnyN && !inAnyF)
		return;
	if (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0)
		return;

	const uint32 np = ioBatch.numPoints;
	const bool unit_ratio = (inWarmStartRatio == 1.0f);
	if (!unit_ratio)
		ioBatch.dirtyLaneMask = 0x0Fu;

	const float32x4_t zero = vdupq_n_f32(0.0f);
	const float32x4_t ratio = vdupq_n_f32(inWarmStartRatio);
	const float32x4_t invM1 = vld1q_f32(ioBatch.invM1);
	const float32x4_t invI1 = vld1q_f32(ioBatch.invI1);

	// PlayForge P1-2 / v7-31: Dedicated DynStat fast path (zero body2 memory loads / FMAs / stores)
	if (ioBatch.dynMask2 == 0)
	{
		float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
		float32x4_t tx1 = zero, ty1 = zero, tz1 = zero;
		if (inAnyF)
		{
			float32x4_t sum_f1 = zero, sum_f2 = zero;
			for (uint32 i = 0; i < np; ++i)
			{
				PointIsoT &pt = ioPts[i];
				float32x4_t lf1 = vld1q_f32(pt.lambdaF1);
				float32x4_t lf2 = vld1q_f32(pt.lambdaF2);
				if (!unit_ratio)
				{
					lf1 = vmulq_f32(lf1, ratio);
					lf2 = vmulq_f32(lf2, ratio);
					vst1q_f32(pt.lambdaF1, lf1);
					vst1q_f32(pt.lambdaF2, lf2);
				}
				sum_f1 = vaddq_f32(sum_f1, lf1);
				sum_f2 = vaddq_f32(sum_f2, lf2);
				tx1 = vfmaq_f32(vfmaq_f32(tx1, lf2, PlayForgeLoadArm4(pt.r1xT2_x)), lf1, PlayForgeLoadArm4(pt.r1xT1_x));
				ty1 = vfmaq_f32(vfmaq_f32(ty1, lf2, PlayForgeLoadArm4(pt.r1xT2_y)), lf1, PlayForgeLoadArm4(pt.r1xT1_y));
				tz1 = vfmaq_f32(vfmaq_f32(tz1, lf2, PlayForgeLoadArm4(pt.r1xT2_z)), lf1, PlayForgeLoadArm4(pt.r1xT1_z));
			}
			const float32x4_t lix = vfmaq_f32(vmulq_f32(vld1q_f32(ioBatch.t2x), sum_f2), vld1q_f32(ioBatch.t1x), sum_f1);
			const float32x4_t liy = vfmaq_f32(vmulq_f32(vld1q_f32(ioBatch.t2y), sum_f2), vld1q_f32(ioBatch.t1y), sum_f1);
			const float32x4_t liz = vfmaq_f32(vmulq_f32(vld1q_f32(ioBatch.t2z), sum_f2), vld1q_f32(ioBatch.t1z), sum_f1);
			v1x = vfmsq_f32(v1x, invM1, lix);
			v1y = vfmsq_f32(v1y, invM1, liy);
			v1z = vfmsq_f32(v1z, invM1, liz);
		}
		if (inAnyN)
		{
			float32x4_t sum_ln = zero;
			for (uint32 i = 0; i < np; ++i)
			{
				PointIsoT &pt = ioPts[i];
				float32x4_t ln = vld1q_f32(pt.lambdaN);
				if (!unit_ratio)
				{
					ln = vmulq_f32(ln, ratio);
					vst1q_f32(pt.lambdaN, ln);
				}
				sum_ln = vaddq_f32(sum_ln, ln);
				tx1 = vfmaq_f32(tx1, ln, PlayForgeLoadArm4(pt.r1xN_x));
				ty1 = vfmaq_f32(ty1, ln, PlayForgeLoadArm4(pt.r1xN_y));
				tz1 = vfmaq_f32(tz1, ln, PlayForgeLoadArm4(pt.r1xN_z));
			}
			const float32x4_t ln_m1 = vmulq_f32(sum_ln, invM1);
			v1x = vfmsq_f32(v1x, ln_m1, vld1q_f32(ioBatch.nx));
			v1y = vfmsq_f32(v1y, ln_m1, vld1q_f32(ioBatch.ny));
			v1z = vfmsq_f32(v1z, ln_m1, vld1q_f32(ioBatch.nz));
		}
		w1x = vfmsq_f32(w1x, invI1, tx1);
		w1y = vfmsq_f32(w1y, invI1, ty1);
		w1z = vfmsq_f32(w1z, invI1, tz1);
		PlayForgeScatter4Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		return;
	}

	float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
	float32x4_t v2x, v2y, v2z, w2x, w2y, w2z;
	if (ioBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const float32x4_t invM2 = vld1q_f32(ioBatch.invM2);
	const float32x4_t invI2 = vld1q_f32(ioBatch.invI2);
	float32x4_t tx1 = zero, ty1 = zero, tz1 = zero;
	float32x4_t tx2 = zero, ty2 = zero, tz2 = zero;

	if (inAnyF)
	{
		float32x4_t sum_f1 = zero, sum_f2 = zero;
		for (uint32 i = 0; i < np; ++i)
		{
			PointIsoT &pt = ioPts[i];
			float32x4_t lf1 = vld1q_f32(pt.lambdaF1);
			float32x4_t lf2 = vld1q_f32(pt.lambdaF2);
			if (!unit_ratio)
			{
				lf1 = vmulq_f32(lf1, ratio);
				lf2 = vmulq_f32(lf2, ratio);
				vst1q_f32(pt.lambdaF1, lf1);
				vst1q_f32(pt.lambdaF2, lf2);
			}
			sum_f1 = vaddq_f32(sum_f1, lf1);
			sum_f2 = vaddq_f32(sum_f2, lf2);
			tx1 = vfmaq_f32(vfmaq_f32(tx1, lf2, PlayForgeLoadArm4(pt.r1xT2_x)), lf1, PlayForgeLoadArm4(pt.r1xT1_x));
			ty1 = vfmaq_f32(vfmaq_f32(ty1, lf2, PlayForgeLoadArm4(pt.r1xT2_y)), lf1, PlayForgeLoadArm4(pt.r1xT1_y));
			tz1 = vfmaq_f32(vfmaq_f32(tz1, lf2, PlayForgeLoadArm4(pt.r1xT2_z)), lf1, PlayForgeLoadArm4(pt.r1xT1_z));
			tx2 = vfmaq_f32(vfmaq_f32(tx2, lf2, PlayForgeLoadArm4(pt.r2xT2_x)), lf1, PlayForgeLoadArm4(pt.r2xT1_x));
			ty2 = vfmaq_f32(vfmaq_f32(ty2, lf2, PlayForgeLoadArm4(pt.r2xT2_y)), lf1, PlayForgeLoadArm4(pt.r2xT1_y));
			tz2 = vfmaq_f32(vfmaq_f32(tz2, lf2, PlayForgeLoadArm4(pt.r2xT2_z)), lf1, PlayForgeLoadArm4(pt.r2xT1_z));
		}
		const float32x4_t lix = vfmaq_f32(vmulq_f32(vld1q_f32(ioBatch.t2x), sum_f2), vld1q_f32(ioBatch.t1x), sum_f1);
		const float32x4_t liy = vfmaq_f32(vmulq_f32(vld1q_f32(ioBatch.t2y), sum_f2), vld1q_f32(ioBatch.t1y), sum_f1);
		const float32x4_t liz = vfmaq_f32(vmulq_f32(vld1q_f32(ioBatch.t2z), sum_f2), vld1q_f32(ioBatch.t1z), sum_f1);
		v1x = vfmsq_f32(v1x, invM1, lix);
		v1y = vfmsq_f32(v1y, invM1, liy);
		v1z = vfmsq_f32(v1z, invM1, liz);
		v2x = vfmaq_f32(v2x, invM2, lix);
		v2y = vfmaq_f32(v2y, invM2, liy);
		v2z = vfmaq_f32(v2z, invM2, liz);
	}
	if (inAnyN)
	{
		float32x4_t sum_ln = zero;
		for (uint32 i = 0; i < np; ++i)
		{
			PointIsoT &pt = ioPts[i];
			float32x4_t ln = vld1q_f32(pt.lambdaN);
			if (!unit_ratio)
			{
				ln = vmulq_f32(ln, ratio);
				vst1q_f32(pt.lambdaN, ln);
			}
			sum_ln = vaddq_f32(sum_ln, ln);
			tx1 = vfmaq_f32(tx1, ln, PlayForgeLoadArm4(pt.r1xN_x));
			ty1 = vfmaq_f32(ty1, ln, PlayForgeLoadArm4(pt.r1xN_y));
			tz1 = vfmaq_f32(tz1, ln, PlayForgeLoadArm4(pt.r1xN_z));
			tx2 = vfmaq_f32(tx2, ln, PlayForgeLoadArm4(pt.r2xN_x));
			ty2 = vfmaq_f32(ty2, ln, PlayForgeLoadArm4(pt.r2xN_y));
			tz2 = vfmaq_f32(tz2, ln, PlayForgeLoadArm4(pt.r2xN_z));
		}
		const float32x4_t nx = vld1q_f32(ioBatch.nx);
		const float32x4_t ny = vld1q_f32(ioBatch.ny);
		const float32x4_t nz = vld1q_f32(ioBatch.nz);
		const float32x4_t ln_m1 = vmulq_f32(sum_ln, invM1);
		const float32x4_t ln_m2 = vmulq_f32(sum_ln, invM2);
		v1x = vfmsq_f32(v1x, ln_m1, nx);
		v1y = vfmsq_f32(v1y, ln_m1, ny);
		v1z = vfmsq_f32(v1z, ln_m1, nz);
		v2x = vfmaq_f32(v2x, ln_m2, nx);
		v2y = vfmaq_f32(v2y, ln_m2, ny);
		v2z = vfmaq_f32(v2z, ln_m2, nz);
	}
	w1x = vfmsq_f32(w1x, invI1, tx1);
	w1y = vfmsq_f32(w1y, invI1, ty1);
	w1z = vfmsq_f32(w1z, invI1, tz1);
	w2x = vfmaq_f32(w2x, invI2, tx2);
	w2y = vfmaq_f32(w2y, invI2, ty2);
	w2z = vfmaq_f32(w2z, invI2, tz2);

	PlayForgeScatter4Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter4Bodies(ioBodies, ioBatch.bodyIdx2, ioBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

// 4-wide ARM64 NEON Warm-Start for isotropic batch (PlayForge P1-2/v7-31: FP16 lever-arms + DynStat fast path + zero-lambda skip)
template <class SolverBodyT, class PointIsoT = PlayForgeSimdPoint4Iso>
JPH_INLINE void PlayForgeWarmStartSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	PointIsoT *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	const uint32 np = ioBatch.numPoints;
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;
	if (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0)
		return;

	const uint32x4_t abs_mask_i = vdupq_n_u32(0x7FFFFFFFu);
	uint32x4_t any_n_i = vdupq_n_u32(0u);
	uint32x4_t any_f_i = vdupq_n_u32(0u);
	for (uint32 i = 0; i < np; ++i)
	{
		const PointIsoT &pt = ioPts[i];
		any_n_i = vorrq_u32(any_n_i, vandq_u32(vreinterpretq_u32_f32(vld1q_f32(pt.lambdaN)), abs_mask_i));
		if (ioBatch.hasFriction)
		{
			any_f_i = vorrq_u32(any_f_i, vandq_u32(vreinterpretq_u32_f32(vld1q_f32(pt.lambdaF1)), abs_mask_i));
			any_f_i = vorrq_u32(any_f_i, vandq_u32(vreinterpretq_u32_f32(vld1q_f32(pt.lambdaF2)), abs_mask_i));
		}
	}
	const bool any_n = (vmaxvq_u32(any_n_i) != 0u);
	const bool any_f = ioBatch.hasFriction && (vmaxvq_u32(any_f_i) != 0u);
	PlayForgeWarmStartSimdBatch4IsoCore(ioBatch, ioPts, ioBodies, inWarmStartRatio, any_n, any_f);
}

// 4-wide ARM64 NEON Warm-Start for general (non-isotropic) batch (PlayForge v7-16: FP16 arms + invIScale + DynStat fast path)
template <class SolverBodyT, class PointGenT = PlayForgeSimdPoint4Gen>
JPH_INLINE void PlayForgeWarmStartSimdBatch4Gen(
	const PlayForgeSimdBatch4Gen &inBatch,
	PointGenT *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	const float32x4_t ratio = vdupq_n_f32(inWarmStartRatio);
	const float32x4_t nx = vld1q_f32(inBatch.nx);
	const float32x4_t ny = vld1q_f32(inBatch.ny);
	const float32x4_t nz = vld1q_f32(inBatch.nz);
	const float32x4_t t1x = vld1q_f32(inBatch.t1x);
	const float32x4_t t1y = vld1q_f32(inBatch.t1y);
	const float32x4_t t1z = vld1q_f32(inBatch.t1z);
	const float32x4_t t2x = vld1q_f32(inBatch.t2x);
	const float32x4_t t2y = vld1q_f32(inBatch.t2y);
	const float32x4_t t2z = vld1q_f32(inBatch.t2z);
	const float32x4_t invM1 = vld1q_f32(inBatch.invM1);
	const float32x4_t invI1S = vld1q_f32(inBatch.invI1Scale);
	const uint32 np = inBatch.numPoints;

	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return;
		float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
		for (uint32 i = 0; i < np; ++i)
		{
			PointGenT &pt = ioPts[i];
			if (inBatch.hasFriction)
			{
				const float32x4_t lf1 = vmulq_f32(vld1q_f32(pt.lambdaF1), ratio);
				const float32x4_t lf2 = vmulq_f32(vld1q_f32(pt.lambdaF2), ratio);
				vst1q_f32(pt.lambdaF1, lf1);
				vst1q_f32(pt.lambdaF2, lf2);

				const float32x4_t lix = vfmaq_f32(vmulq_f32(t2x, lf2), t1x, lf1);
				const float32x4_t liy = vfmaq_f32(vmulq_f32(t2y, lf2), t1y, lf1);
				const float32x4_t liz = vfmaq_f32(vmulq_f32(t2z, lf2), t1z, lf1);
				v1x = vfmsq_f32(v1x, invM1, lix);
				v1y = vfmsq_f32(v1y, invM1, liy);
				v1z = vfmsq_f32(v1z, invM1, liz);

				const float32x4_t s1_f1 = vmulq_f32(lf1, invI1S);
				const float32x4_t s1_f2 = vmulq_f32(lf2, invI1S);
				w1x = vfmsq_f32(vfmsq_f32(w1x, s1_f2, PlayForgeLoadArm4(pt.invI1_r1xT2_x)), s1_f1, PlayForgeLoadArm4(pt.invI1_r1xT1_x));
				w1y = vfmsq_f32(vfmsq_f32(w1y, s1_f2, PlayForgeLoadArm4(pt.invI1_r1xT2_y)), s1_f1, PlayForgeLoadArm4(pt.invI1_r1xT1_y));
				w1z = vfmsq_f32(vfmsq_f32(w1z, s1_f2, PlayForgeLoadArm4(pt.invI1_r1xT2_z)), s1_f1, PlayForgeLoadArm4(pt.invI1_r1xT1_z));
			}
			const float32x4_t ln = vmulq_f32(vld1q_f32(pt.lambdaN), ratio);
			vst1q_f32(pt.lambdaN, ln);
			const float32x4_t ln_m1 = vmulq_f32(ln, invM1);
			v1x = vfmsq_f32(v1x, ln_m1, nx);
			v1y = vfmsq_f32(v1y, ln_m1, ny);
			v1z = vfmsq_f32(v1z, ln_m1, nz);
			const float32x4_t s1_n = vmulq_f32(ln, invI1S);
			w1x = vfmsq_f32(w1x, s1_n, PlayForgeLoadArm4(pt.invI1_r1xN_x));
			w1y = vfmsq_f32(w1y, s1_n, PlayForgeLoadArm4(pt.invI1_r1xN_y));
			w1z = vfmsq_f32(w1z, s1_n, PlayForgeLoadArm4(pt.invI1_r1xN_z));
		}
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		return;
	}

	float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
	float32x4_t v2x, v2y, v2z, w2x, w2y, w2z;
	const float32x4_t zero = vdupq_n_f32(0.0f);
	if (inBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const float32x4_t invM2 = vld1q_f32(inBatch.invM2);
	const float32x4_t invI2S = vld1q_f32(inBatch.invI2Scale);

	for (uint32 i = 0; i < np; ++i)
	{
		PointGenT &pt = ioPts[i];
		if (inBatch.hasFriction)
		{
			const float32x4_t lf1 = vmulq_f32(vld1q_f32(pt.lambdaF1), ratio);
			const float32x4_t lf2 = vmulq_f32(vld1q_f32(pt.lambdaF2), ratio);
			vst1q_f32(pt.lambdaF1, lf1);
			vst1q_f32(pt.lambdaF2, lf2);

			const float32x4_t lix = vfmaq_f32(vmulq_f32(t2x, lf2), t1x, lf1);
			const float32x4_t liy = vfmaq_f32(vmulq_f32(t2y, lf2), t1y, lf1);
			const float32x4_t liz = vfmaq_f32(vmulq_f32(t2z, lf2), t1z, lf1);

			v1x = vfmsq_f32(v1x, invM1, lix);
			v1y = vfmsq_f32(v1y, invM1, liy);
			v1z = vfmsq_f32(v1z, invM1, liz);
			v2x = vfmaq_f32(v2x, invM2, lix);
			v2y = vfmaq_f32(v2y, invM2, liy);
			v2z = vfmaq_f32(v2z, invM2, liz);

			const float32x4_t s1_f1 = vmulq_f32(lf1, invI1S);
			const float32x4_t s1_f2 = vmulq_f32(lf2, invI1S);
			w1x = vfmsq_f32(vfmsq_f32(w1x, s1_f2, PlayForgeLoadArm4(pt.invI1_r1xT2_x)), s1_f1, PlayForgeLoadArm4(pt.invI1_r1xT1_x));
			w1y = vfmsq_f32(vfmsq_f32(w1y, s1_f2, PlayForgeLoadArm4(pt.invI1_r1xT2_y)), s1_f1, PlayForgeLoadArm4(pt.invI1_r1xT1_y));
			w1z = vfmsq_f32(vfmsq_f32(w1z, s1_f2, PlayForgeLoadArm4(pt.invI1_r1xT2_z)), s1_f1, PlayForgeLoadArm4(pt.invI1_r1xT1_z));
			const float32x4_t s2_f1 = vmulq_f32(lf1, invI2S);
			const float32x4_t s2_f2 = vmulq_f32(lf2, invI2S);
			w2x = vfmaq_f32(vfmaq_f32(w2x, s2_f2, PlayForgeLoadArm4(pt.invI2_r2xT2_x)), s2_f1, PlayForgeLoadArm4(pt.invI2_r2xT1_x));
			w2y = vfmaq_f32(vfmaq_f32(w2y, s2_f2, PlayForgeLoadArm4(pt.invI2_r2xT2_y)), s2_f1, PlayForgeLoadArm4(pt.invI2_r2xT1_y));
			w2z = vfmaq_f32(vfmaq_f32(w2z, s2_f2, PlayForgeLoadArm4(pt.invI2_r2xT2_z)), s2_f1, PlayForgeLoadArm4(pt.invI2_r2xT1_z));
		}

		const float32x4_t ln = vmulq_f32(vld1q_f32(pt.lambdaN), ratio);
		vst1q_f32(pt.lambdaN, ln);

		const float32x4_t ln_m1 = vmulq_f32(ln, invM1);
		const float32x4_t ln_m2 = vmulq_f32(ln, invM2);
		v1x = vfmsq_f32(v1x, ln_m1, nx);
		v1y = vfmsq_f32(v1y, ln_m1, ny);
		v1z = vfmsq_f32(v1z, ln_m1, nz);
		v2x = vfmaq_f32(v2x, ln_m2, nx);
		v2y = vfmaq_f32(v2y, ln_m2, ny);
		v2z = vfmaq_f32(v2z, ln_m2, nz);

		const float32x4_t s1_n = vmulq_f32(ln, invI1S);
		const float32x4_t s2_n = vmulq_f32(ln, invI2S);
		w1x = vfmsq_f32(w1x, s1_n, PlayForgeLoadArm4(pt.invI1_r1xN_x));
		w1y = vfmsq_f32(w1y, s1_n, PlayForgeLoadArm4(pt.invI1_r1xN_y));
		w1z = vfmsq_f32(w1z, s1_n, PlayForgeLoadArm4(pt.invI1_r1xN_z));
		w2x = vfmaq_f32(w2x, s2_n, PlayForgeLoadArm4(pt.invI2_r2xN_x));
		w2y = vfmaq_f32(w2y, s2_n, PlayForgeLoadArm4(pt.invI2_r2xN_y));
		w2z = vfmaq_f32(w2z, s2_n, PlayForgeLoadArm4(pt.invI2_r2xN_z));
	}

	PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

// 4-wide ARM64 NEON Velocity Solver for isotropic batch (PlayForge P1-2/v7-30: FP16 lever-arms + DynStat fast path + 1-NR friction clamp + active-set skip)
template <class SolverBodyT, class PointIsoT = PlayForgeSimdPoint4Iso>
JPH_INLINE bool PlayForgeSolveSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	PointIsoT *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u,
	bool inAllowSkip = false)
{
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		const uint32 conv = ioBatch.lastConvStamp;
		uint32 max_st = max(
			max(ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp),
			max(ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp));
		if (ioBatch.dynMask2 != 0u)
		{
			const uint32 max_st2 = max(
				max(ioBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp));
			max_st = max(max_st, max_st2);
		}
		if (max_st <= conv)
			return false;
	}
	const PlayForgeSimdBatch4Iso &inBatch = ioBatch;
	const float32x4_t zero = vdupq_n_f32(0.0f);
	const float32x4_t invM1 = vld1q_f32(inBatch.invM1);
	const float32x4_t invI1 = vld1q_f32(inBatch.invI1);
	float32x4_t max_delta = zero;
	const uint32 np = inBatch.numPoints;

	// PlayForge P1-2: Dedicated DynStat fast path (zero body2 gather/loads/FMAs/scatter)
	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return false;
		float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		// PlayForge v7-31: Exact no-sqrt L2 Cauchy-Schwarz / AM-GM zero-velocity early-out on iter 0 OR woken-up previously-converged no-active-bias DynStat batches
		if ((!inAllowSkip || ioBatch.lastConvStamp != 0u) && inUseEps && inSolveStamp != 0u && ioBatch.allNoActiveBias != 0u)
		{
			const float32x4_t v_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(v1z, v1z), v1y, v1y), v1x, v1x);
			const float32x4_t w_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w1z, w1z), w1y, w1y), w1x, w1x);
			const float32x4_t one_v = vdupq_n_f32(1.0f);
			const float32x4_t eff_im1 = vminq_f32(one_v, invM1);
			const float32x4_t eff_ii1 = vminq_f32(one_v, invI1);
			const float32x4_t v_lim_s = vmulq_f32(eff_im1, vdupq_n_f32(3.0e-6f));
			const float32x4_t v_lim_sq = vmulq_f32(v_lim_s, v_lim_s);
			const float32x4_t w_lim_sq = vmulq_f32(vmulq_f32(eff_im1, eff_ii1), vdupq_n_f32(3.6e-11f));
			const uint32x4_t fail = vorrq_u32(vmvnq_u32(vcleq_f32(v_sq, v_lim_sq)), vmvnq_u32(vcleq_f32(w_sq, w_lim_sq)));
			if (vmaxvq_u32(fail) == 0u)
			{
				ioBatch.lastConvStamp = inSolveStamp;
				return false;
			}
		}

		if (inBatch.hasFriction)
		{
			const float32x4_t t1x = vld1q_f32(inBatch.t1x);
			const float32x4_t t1y = vld1q_f32(inBatch.t1y);
			const float32x4_t t1z = vld1q_f32(inBatch.t1z);
			const float32x4_t t2x = vld1q_f32(inBatch.t2x);
			const float32x4_t t2y = vld1q_f32(inBatch.t2y);
			const float32x4_t t2z = vld1q_f32(inBatch.t2z);
			const float32x4_t mu = vld1q_f32(inBatch.mu);
			const float32x4_t tiny = vdupq_n_f32(1.0e-30f);

			for (uint32 i = 0; i < np; ++i)
			{
				PointIsoT &pt = ioPts[i];
				const float32x4_t r1xT1x = PlayForgeLoadArm4(pt.r1xT1_x);
				const float32x4_t r1xT1y = PlayForgeLoadArm4(pt.r1xT1_y);
				const float32x4_t r1xT1z = PlayForgeLoadArm4(pt.r1xT1_z);

				float32x4_t jv1 = vmulq_f32(t1x, v1x);
				jv1 = vfmaq_f32(jv1, t1y, v1y);
				jv1 = vfmaq_f32(jv1, t1z, v1z);
				jv1 = vfmaq_f32(jv1, r1xT1x, w1x);
				jv1 = vfmaq_f32(jv1, r1xT1y, w1y);
				jv1 = vfmaq_f32(jv1, r1xT1z, w1z);

				const float32x4_t r1xT2x = PlayForgeLoadArm4(pt.r1xT2_x);
				const float32x4_t r1xT2y = PlayForgeLoadArm4(pt.r1xT2_y);
				const float32x4_t r1xT2z = PlayForgeLoadArm4(pt.r1xT2_z);

				float32x4_t jv2 = vmulq_f32(t2x, v1x);
				jv2 = vfmaq_f32(jv2, t2y, v1y);
				jv2 = vfmaq_f32(jv2, t2z, v1z);
				jv2 = vfmaq_f32(jv2, r1xT2x, w1x);
				jv2 = vfmaq_f32(jv2, r1xT2y, w1y);
				jv2 = vfmaq_f32(jv2, r1xT2z, w1z);

				const float32x4_t old_l1 = vld1q_f32(pt.lambdaF1);
				const float32x4_t old_l2 = vld1q_f32(pt.lambdaF2);
				float32x4_t l1 = vfmaq_f32(old_l1, vld1q_f32(pt.effMassF1), jv1);
				float32x4_t l2 = vfmaq_f32(old_l2, vld1q_f32(pt.effMassF2), jv2);

				const float32x4_t sq = vfmaq_f32(vmulq_f32(l2, l2), l1, l1);
				const float32x4_t max_f = vmulq_f32(mu, vld1q_f32(pt.lambdaN));
				const float32x4_t max_f_sq = vmulq_f32(max_f, max_f);
				const uint32x4_t clamp_mask = vcgtq_f32(sq, max_f_sq);
				if (vmaxvq_u32(clamp_mask) != 0u)
				{
					const float32x4_t safe_sq = vmaxq_f32(sq, tiny);
					float32x4_t scale;
					if (inUseEps)
					{
						float32x4_t r = vrsqrteq_f32(safe_sq);
						r = vmulq_f32(r, vrsqrtsq_f32(vmulq_f32(safe_sq, r), r));
						scale = vmulq_f32(max_f, r);
					}
					else
					{
						scale = vdivq_f32(max_f, vsqrtq_f32(safe_sq));
					}
					l1 = vbslq_f32(clamp_mask, vmulq_f32(l1, scale), l1);
					l2 = vbslq_f32(clamp_mask, vmulq_f32(l2, scale), l2);
				}

				const float32x4_t d1 = vsubq_f32(l1, old_l1);
				const float32x4_t d2 = vsubq_f32(l2, old_l2);
				vst1q_f32(pt.lambdaF1, l1);
				vst1q_f32(pt.lambdaF2, l2);
				max_delta = vmaxq_f32(max_delta, vmaxq_f32(vabsq_f32(d1), vabsq_f32(d2)));

				const float32x4_t lix = vfmaq_f32(vmulq_f32(t2x, d2), t1x, d1);
				const float32x4_t liy = vfmaq_f32(vmulq_f32(t2y, d2), t1y, d1);
				const float32x4_t liz = vfmaq_f32(vmulq_f32(t2z, d2), t1z, d1);
				v1x = vfmsq_f32(v1x, invM1, lix);
				v1y = vfmsq_f32(v1y, invM1, liy);
				v1z = vfmsq_f32(v1z, invM1, liz);

				const float32x4_t s1_d1 = vmulq_f32(d1, invI1);
				const float32x4_t s1_d2 = vmulq_f32(d2, invI1);
				w1x = vfmsq_f32(vfmsq_f32(w1x, s1_d2, r1xT2x), s1_d1, r1xT1x);
				w1y = vfmsq_f32(vfmsq_f32(w1y, s1_d2, r1xT2y), s1_d1, r1xT1y);
				w1z = vfmsq_f32(vfmsq_f32(w1z, s1_d2, r1xT2z), s1_d1, r1xT1z);
			}
		}

		const float32x4_t nx = vld1q_f32(inBatch.nx);
		const float32x4_t ny = vld1q_f32(inBatch.ny);
		const float32x4_t nz = vld1q_f32(inBatch.nz);
		const float32x4_t nm1x = vmulq_f32(nx, invM1);
		const float32x4_t nm1y = vmulq_f32(ny, invM1);
		const float32x4_t nm1z = vmulq_f32(nz, invM1);

		const bool zero_bias = (ioBatch.allZeroBias != 0u);
		for (uint32 i = 0; i < np; ++i)
		{
			PointIsoT &pt = ioPts[i];
			const float32x4_t r1xNx = PlayForgeLoadArm4(pt.r1xN_x);
			const float32x4_t r1xNy = PlayForgeLoadArm4(pt.r1xN_y);
			const float32x4_t r1xNz = PlayForgeLoadArm4(pt.r1xN_z);

			float32x4_t jv = vmulq_f32(nx, v1x);
			jv = vfmaq_f32(jv, ny, v1y);
			jv = vfmaq_f32(jv, nz, v1z);
			jv = vfmaq_f32(jv, r1xNx, w1x);
			jv = vfmaq_f32(jv, r1xNy, w1y);
			jv = vfmaq_f32(jv, r1xNz, w1z);

			const float32x4_t old_l = vld1q_f32(pt.lambdaN);
			const float32x4_t jv_b = zero_bias ? jv : vsubq_f32(jv, vld1q_f32(pt.biasN));
			const float32x4_t new_l = vmaxq_f32(zero, vfmaq_f32(old_l, vld1q_f32(pt.effMassN), jv_b));
			const float32x4_t dl = vsubq_f32(new_l, old_l);
			vst1q_f32(pt.lambdaN, new_l);
			max_delta = vmaxq_f32(max_delta, vabsq_f32(dl));

			v1x = vfmsq_f32(v1x, dl, nm1x);
			v1y = vfmsq_f32(v1y, dl, nm1y);
			v1z = vfmsq_f32(v1z, dl, nm1z);

			const float32x4_t s1_dl = vmulq_f32(dl, invI1);
			w1x = vfmsq_f32(w1x, s1_dl, r1xNx);
			w1y = vfmsq_f32(w1y, s1_dl, r1xNy);
			w1z = vfmsq_f32(w1z, s1_dl, r1xNz);
		}

		const uint32 chg_mask = PlayForgeNeonMask4(vcgtq_f32(max_delta, zero));
		const bool any_changed = (chg_mask != 0u);
		if (any_changed)
		{
			ioBatch.dirtyLaneMask |= uint8(chg_mask);
			PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		}
		const float32x4_t dv_scale1 = vmaxq_f32(vdupq_n_f32(1.0f), invM1);
		const uint32 sig_mask = inUseEps ? PlayForgeNeonMask4(vcgtq_f32(vmulq_f32(max_delta, dv_scale1), vdupq_n_f32(1.0e-5f))) : chg_mask;
		if (inSolveStamp != 0u)
		{
			if (sig_mask != 0u)
			{
				ioBatch.lastConvStamp = 0u;
				const uint32 m1 = sig_mask & uint32(inBatch.dynMask1);
				if (m1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
			}
			else
			{
				ioBatch.lastConvStamp = inSolveStamp;
			}
		}
		return sig_mask != 0u;
	}

	float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
	float32x4_t v2x, v2y, v2z, w2x, w2y, w2z;
	if (inBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const float32x4_t invM2 = vld1q_f32(inBatch.invM2);
	const float32x4_t invI2 = vld1q_f32(inBatch.invI2);

	// PlayForge v7-31: Exact no-sqrt L2 Cauchy-Schwarz / AM-GM zero-velocity early-out on iter 0 OR woken-up previously-converged no-active-bias DynDyn batches
	if ((!inAllowSkip || ioBatch.lastConvStamp != 0u) && inUseEps && inSolveStamp != 0u && ioBatch.allNoActiveBias != 0u)
	{
		const float32x4_t invM_sum = vaddq_f32(invM1, invM2);
		const float32x4_t dvx = vsubq_f32(v1x, v2x), dvy = vsubq_f32(v1y, v2y), dvz = vsubq_f32(v1z, v2z);
		const float32x4_t dv_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(dvz, dvz), dvy, dvy), dvx, dvx);
		const float32x4_t w1_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w1z, w1z), w1y, w1y), w1x, w1x);
		const float32x4_t w2_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w2z, w2z), w2y, w2y), w2x, w2x);
		const float32x4_t one_v = vdupq_n_f32(1.0f);
		const float32x4_t eff_ims = vminq_f32(one_v, invM_sum);
		const float32x4_t v_lim_s = vmulq_f32(eff_ims, vdupq_n_f32(3.0e-6f));
		const float32x4_t v_lim_sq = vmulq_f32(v_lim_s, v_lim_s);
		const float32x4_t w1_lim_sq = vmulq_f32(vmulq_f32(eff_ims, vminq_f32(one_v, invI1)), vdupq_n_f32(3.6e-11f));
		const float32x4_t w2_lim_sq = vmulq_f32(vmulq_f32(eff_ims, vminq_f32(one_v, invI2)), vdupq_n_f32(3.6e-11f));
		const uint32x4_t fail = vorrq_u32(
			vmvnq_u32(vcleq_f32(dv_sq, v_lim_sq)),
			vorrq_u32(vmvnq_u32(vcleq_f32(w1_sq, w1_lim_sq)), vmvnq_u32(vcleq_f32(w2_sq, w2_lim_sq))));
		if (vmaxvq_u32(fail) == 0u)
		{
			ioBatch.lastConvStamp = inSolveStamp;
			return false;
		}
	}

	// 1. Friction pass
	if (inBatch.hasFriction)
	{
		const float32x4_t t1x = vld1q_f32(inBatch.t1x);
		const float32x4_t t1y = vld1q_f32(inBatch.t1y);
		const float32x4_t t1z = vld1q_f32(inBatch.t1z);
		const float32x4_t t2x = vld1q_f32(inBatch.t2x);
		const float32x4_t t2y = vld1q_f32(inBatch.t2y);
		const float32x4_t t2z = vld1q_f32(inBatch.t2z);
		const float32x4_t mu = vld1q_f32(inBatch.mu);
		const float32x4_t tiny = vdupq_n_f32(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PointIsoT &pt = ioPts[i];
			const float32x4_t dvx = vsubq_f32(v1x, v2x);
			const float32x4_t dvy = vsubq_f32(v1y, v2y);
			const float32x4_t dvz = vsubq_f32(v1z, v2z);

			const float32x4_t r1xT1x = PlayForgeLoadArm4(pt.r1xT1_x);
			const float32x4_t r1xT1y = PlayForgeLoadArm4(pt.r1xT1_y);
			const float32x4_t r1xT1z = PlayForgeLoadArm4(pt.r1xT1_z);
			const float32x4_t r2xT1x = PlayForgeLoadArm4(pt.r2xT1_x);
			const float32x4_t r2xT1y = PlayForgeLoadArm4(pt.r2xT1_y);
			const float32x4_t r2xT1z = PlayForgeLoadArm4(pt.r2xT1_z);

			float32x4_t jv1 = vmulq_f32(t1x, dvx);
			jv1 = vfmaq_f32(jv1, t1y, dvy);
			jv1 = vfmaq_f32(jv1, t1z, dvz);
			jv1 = vfmaq_f32(jv1, r1xT1x, w1x);
			jv1 = vfmaq_f32(jv1, r1xT1y, w1y);
			jv1 = vfmaq_f32(jv1, r1xT1z, w1z);
			jv1 = vfmsq_f32(jv1, r2xT1x, w2x);
			jv1 = vfmsq_f32(jv1, r2xT1y, w2y);
			jv1 = vfmsq_f32(jv1, r2xT1z, w2z);

			const float32x4_t r1xT2x = PlayForgeLoadArm4(pt.r1xT2_x);
			const float32x4_t r1xT2y = PlayForgeLoadArm4(pt.r1xT2_y);
			const float32x4_t r1xT2z = PlayForgeLoadArm4(pt.r1xT2_z);
			const float32x4_t r2xT2x = PlayForgeLoadArm4(pt.r2xT2_x);
			const float32x4_t r2xT2y = PlayForgeLoadArm4(pt.r2xT2_y);
			const float32x4_t r2xT2z = PlayForgeLoadArm4(pt.r2xT2_z);

			float32x4_t jv2 = vmulq_f32(t2x, dvx);
			jv2 = vfmaq_f32(jv2, t2y, dvy);
			jv2 = vfmaq_f32(jv2, t2z, dvz);
			jv2 = vfmaq_f32(jv2, r1xT2x, w1x);
			jv2 = vfmaq_f32(jv2, r1xT2y, w1y);
			jv2 = vfmaq_f32(jv2, r1xT2z, w1z);
			jv2 = vfmsq_f32(jv2, r2xT2x, w2x);
			jv2 = vfmsq_f32(jv2, r2xT2y, w2y);
			jv2 = vfmsq_f32(jv2, r2xT2z, w2z);

			const float32x4_t old_l1 = vld1q_f32(pt.lambdaF1);
			const float32x4_t old_l2 = vld1q_f32(pt.lambdaF2);
			float32x4_t l1 = vfmaq_f32(old_l1, vld1q_f32(pt.effMassF1), jv1);
			float32x4_t l2 = vfmaq_f32(old_l2, vld1q_f32(pt.effMassF2), jv2);

			const float32x4_t sq = vfmaq_f32(vmulq_f32(l2, l2), l1, l1);
			const float32x4_t max_f = vmulq_f32(mu, vld1q_f32(pt.lambdaN));
			const float32x4_t max_f_sq = vmulq_f32(max_f, max_f);
			const uint32x4_t clamp_mask = vcgtq_f32(sq, max_f_sq);
			if (vmaxvq_u32(clamp_mask) != 0u)
			{
				const float32x4_t safe_sq = vmaxq_f32(sq, tiny);
				float32x4_t scale;
				if (inUseEps)
				{
					float32x4_t r = vrsqrteq_f32(safe_sq);
					r = vmulq_f32(r, vrsqrtsq_f32(vmulq_f32(safe_sq, r), r));
					scale = vmulq_f32(max_f, r);
				}
				else
				{
					scale = vdivq_f32(max_f, vsqrtq_f32(safe_sq));
				}
				l1 = vbslq_f32(clamp_mask, vmulq_f32(l1, scale), l1);
				l2 = vbslq_f32(clamp_mask, vmulq_f32(l2, scale), l2);
			}

			const float32x4_t d1 = vsubq_f32(l1, old_l1);
			const float32x4_t d2 = vsubq_f32(l2, old_l2);
			vst1q_f32(pt.lambdaF1, l1);
			vst1q_f32(pt.lambdaF2, l2);

			max_delta = vmaxq_f32(max_delta, vmaxq_f32(vabsq_f32(d1), vabsq_f32(d2)));

			const float32x4_t lix = vfmaq_f32(vmulq_f32(t2x, d2), t1x, d1);
			const float32x4_t liy = vfmaq_f32(vmulq_f32(t2y, d2), t1y, d1);
			const float32x4_t liz = vfmaq_f32(vmulq_f32(t2z, d2), t1z, d1);

			v1x = vfmsq_f32(v1x, invM1, lix);
			v1y = vfmsq_f32(v1y, invM1, liy);
			v1z = vfmsq_f32(v1z, invM1, liz);
			v2x = vfmaq_f32(v2x, invM2, lix);
			v2y = vfmaq_f32(v2y, invM2, liy);
			v2z = vfmaq_f32(v2z, invM2, liz);

			const float32x4_t s1_d1 = vmulq_f32(d1, invI1);
			const float32x4_t s1_d2 = vmulq_f32(d2, invI1);
			w1x = vfmsq_f32(vfmsq_f32(w1x, s1_d2, r1xT2x), s1_d1, r1xT1x);
			w1y = vfmsq_f32(vfmsq_f32(w1y, s1_d2, r1xT2y), s1_d1, r1xT1y);
			w1z = vfmsq_f32(vfmsq_f32(w1z, s1_d2, r1xT2z), s1_d1, r1xT1z);

			const float32x4_t s2_d1 = vmulq_f32(d1, invI2);
			const float32x4_t s2_d2 = vmulq_f32(d2, invI2);
			w2x = vfmaq_f32(vfmaq_f32(w2x, s2_d2, r2xT2x), s2_d1, r2xT1x);
			w2y = vfmaq_f32(vfmaq_f32(w2y, s2_d2, r2xT2y), s2_d1, r2xT1y);
			w2z = vfmaq_f32(vfmaq_f32(w2z, s2_d2, r2xT2z), s2_d1, r2xT1z);
		}
	}

	// 2. Non-penetration pass
	const float32x4_t nx = vld1q_f32(inBatch.nx);
	const float32x4_t ny = vld1q_f32(inBatch.ny);
	const float32x4_t nz = vld1q_f32(inBatch.nz);
	const float32x4_t nm1x = vmulq_f32(nx, invM1);
	const float32x4_t nm1y = vmulq_f32(ny, invM1);
	const float32x4_t nm1z = vmulq_f32(nz, invM1);
	const float32x4_t nm2x = vmulq_f32(nx, invM2);
	const float32x4_t nm2y = vmulq_f32(ny, invM2);
	const float32x4_t nm2z = vmulq_f32(nz, invM2);

	const bool zero_bias2 = (ioBatch.allZeroBias != 0u);
	for (uint32 i = 0; i < np; ++i)
	{
		PointIsoT &pt = ioPts[i];
		const float32x4_t r1xNx = PlayForgeLoadArm4(pt.r1xN_x);
		const float32x4_t r1xNy = PlayForgeLoadArm4(pt.r1xN_y);
		const float32x4_t r1xNz = PlayForgeLoadArm4(pt.r1xN_z);
		const float32x4_t r2xNx = PlayForgeLoadArm4(pt.r2xN_x);
		const float32x4_t r2xNy = PlayForgeLoadArm4(pt.r2xN_y);
		const float32x4_t r2xNz = PlayForgeLoadArm4(pt.r2xN_z);

		float32x4_t jv = vmulq_f32(nx, vsubq_f32(v1x, v2x));
		jv = vfmaq_f32(jv, ny, vsubq_f32(v1y, v2y));
		jv = vfmaq_f32(jv, nz, vsubq_f32(v1z, v2z));
		jv = vfmaq_f32(jv, r1xNx, w1x);
		jv = vfmaq_f32(jv, r1xNy, w1y);
		jv = vfmaq_f32(jv, r1xNz, w1z);
		jv = vfmsq_f32(jv, r2xNx, w2x);
		jv = vfmsq_f32(jv, r2xNy, w2y);
		jv = vfmsq_f32(jv, r2xNz, w2z);

		const float32x4_t old_l = vld1q_f32(pt.lambdaN);
		const float32x4_t jv_b = zero_bias2 ? jv : vsubq_f32(jv, vld1q_f32(pt.biasN));
		const float32x4_t new_l = vmaxq_f32(zero, vfmaq_f32(old_l, vld1q_f32(pt.effMassN), jv_b));
		const float32x4_t dl = vsubq_f32(new_l, old_l);
		vst1q_f32(pt.lambdaN, new_l);

		max_delta = vmaxq_f32(max_delta, vabsq_f32(dl));

		v1x = vfmsq_f32(v1x, dl, nm1x);
		v1y = vfmsq_f32(v1y, dl, nm1y);
		v1z = vfmsq_f32(v1z, dl, nm1z);
		v2x = vfmaq_f32(v2x, dl, nm2x);
		v2y = vfmaq_f32(v2y, dl, nm2y);
		v2z = vfmaq_f32(v2z, dl, nm2z);

		const float32x4_t s1_dl = vmulq_f32(dl, invI1);
		const float32x4_t s2_dl = vmulq_f32(dl, invI2);
		w1x = vfmsq_f32(w1x, s1_dl, r1xNx);
		w1y = vfmsq_f32(w1y, s1_dl, r1xNy);
		w1z = vfmsq_f32(w1z, s1_dl, r1xNz);
		w2x = vfmaq_f32(w2x, s2_dl, r2xNx);
		w2y = vfmaq_f32(w2y, s2_dl, r2xNy);
		w2z = vfmaq_f32(w2z, s2_dl, r2xNz);
	}

	const uint32 chg_mask = PlayForgeNeonMask4(vcgtq_f32(max_delta, zero));
	const bool any_changed = (chg_mask != 0u);
	if (any_changed)
	{
		ioBatch.dirtyLaneMask |= uint8(chg_mask);
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	const float32x4_t dv_scale12 = vmaxq_f32(vdupq_n_f32(1.0f), vaddq_f32(invM1, invM2));
	const uint32 sig_mask = inUseEps ? PlayForgeNeonMask4(vcgtq_f32(vmulq_f32(max_delta, dv_scale12), vdupq_n_f32(1.0e-5f))) : chg_mask;
	if (inSolveStamp != 0u)
	{
		if (sig_mask != 0u)
		{
			ioBatch.lastConvStamp = 0u;
			const uint32 m1 = sig_mask & uint32(inBatch.dynMask1);
			if (m1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
			const uint32 m2 = sig_mask & uint32(inBatch.dynMask2);
			if (m2 & 0x01u) ioBodies[inBatch.bodyIdx2[0]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x02u) ioBodies[inBatch.bodyIdx2[1]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x04u) ioBodies[inBatch.bodyIdx2[2]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x08u) ioBodies[inBatch.bodyIdx2[3]].mLastActiveStamp = inSolveStamp;
		}
		else
		{
			ioBatch.lastConvStamp = inSolveStamp;
		}
	}
	return sig_mask != 0u;
}

// 4-wide ARM64 NEON Velocity Solver for general (non-isotropic) batch (PlayForge v7-16/v7-30: FP16 arms + invIScale + DynStat fast path + 1-NR rsqrt)
template <class SolverBodyT, class PointGenT = PlayForgeSimdPoint4Gen>
JPH_INLINE bool PlayForgeSolveSimdBatch4Gen(
	const PlayForgeSimdBatch4Gen &inBatch,
	PointGenT *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u)
{
	const float32x4_t zero = vdupq_n_f32(0.0f);
	const float32x4_t invM1 = vld1q_f32(inBatch.invM1);
	const float32x4_t invI1S = vld1q_f32(inBatch.invI1Scale);
	float32x4_t max_delta = zero;
	const uint32 np = inBatch.numPoints;

	// PlayForge v7-16: Dedicated DynStat fast path (zero body2 gather/loads/FMAs/scatter)
	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return false;
		float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (inBatch.hasFriction)
		{
			const float32x4_t t1x = vld1q_f32(inBatch.t1x);
			const float32x4_t t1y = vld1q_f32(inBatch.t1y);
			const float32x4_t t1z = vld1q_f32(inBatch.t1z);
			const float32x4_t t2x = vld1q_f32(inBatch.t2x);
			const float32x4_t t2y = vld1q_f32(inBatch.t2y);
			const float32x4_t t2z = vld1q_f32(inBatch.t2z);
			const float32x4_t mu = vld1q_f32(inBatch.mu);
			const float32x4_t tiny = vdupq_n_f32(1.0e-30f);

			for (uint32 i = 0; i < np; ++i)
			{
				PointGenT &pt = ioPts[i];
				float32x4_t jv1 = vmulq_f32(t1x, v1x);
				jv1 = vfmaq_f32(jv1, t1y, v1y);
				jv1 = vfmaq_f32(jv1, t1z, v1z);
				jv1 = vfmaq_f32(jv1, PlayForgeLoadArm4(pt.r1xT1_x), w1x);
				jv1 = vfmaq_f32(jv1, PlayForgeLoadArm4(pt.r1xT1_y), w1y);
				jv1 = vfmaq_f32(jv1, PlayForgeLoadArm4(pt.r1xT1_z), w1z);

				float32x4_t jv2 = vmulq_f32(t2x, v1x);
				jv2 = vfmaq_f32(jv2, t2y, v1y);
				jv2 = vfmaq_f32(jv2, t2z, v1z);
				jv2 = vfmaq_f32(jv2, PlayForgeLoadArm4(pt.r1xT2_x), w1x);
				jv2 = vfmaq_f32(jv2, PlayForgeLoadArm4(pt.r1xT2_y), w1y);
				jv2 = vfmaq_f32(jv2, PlayForgeLoadArm4(pt.r1xT2_z), w1z);

				const float32x4_t old_l1 = vld1q_f32(pt.lambdaF1);
				const float32x4_t old_l2 = vld1q_f32(pt.lambdaF2);
				float32x4_t l1 = vfmaq_f32(old_l1, vld1q_f32(pt.effMassF1), jv1);
				float32x4_t l2 = vfmaq_f32(old_l2, vld1q_f32(pt.effMassF2), jv2);

				const float32x4_t sq = vfmaq_f32(vmulq_f32(l2, l2), l1, l1);
				const float32x4_t max_f = vmulq_f32(mu, vld1q_f32(pt.lambdaN));
				const float32x4_t max_f_sq = vmulq_f32(max_f, max_f);
				const uint32x4_t clamp_mask = vcgtq_f32(sq, max_f_sq);
				if (vmaxvq_u32(clamp_mask) != 0u)
				{
					const float32x4_t safe_sq = vmaxq_f32(sq, tiny);
					float32x4_t scale;
					if (inUseEps)
					{
						float32x4_t r = vrsqrteq_f32(safe_sq);
						r = vmulq_f32(r, vrsqrtsq_f32(vmulq_f32(safe_sq, r), r));
						scale = vmulq_f32(max_f, r);
					}
					else
					{
						scale = vdivq_f32(max_f, vsqrtq_f32(safe_sq));
					}
					l1 = vbslq_f32(clamp_mask, vmulq_f32(l1, scale), l1);
					l2 = vbslq_f32(clamp_mask, vmulq_f32(l2, scale), l2);
				}

				const float32x4_t d1 = vsubq_f32(l1, old_l1);
				const float32x4_t d2 = vsubq_f32(l2, old_l2);
				vst1q_f32(pt.lambdaF1, l1);
				vst1q_f32(pt.lambdaF2, l2);
				max_delta = vmaxq_f32(max_delta, vmaxq_f32(vabsq_f32(d1), vabsq_f32(d2)));

				const float32x4_t lix = vfmaq_f32(vmulq_f32(t2x, d2), t1x, d1);
				const float32x4_t liy = vfmaq_f32(vmulq_f32(t2y, d2), t1y, d1);
				const float32x4_t liz = vfmaq_f32(vmulq_f32(t2z, d2), t1z, d1);
				v1x = vfmsq_f32(v1x, invM1, lix);
				v1y = vfmsq_f32(v1y, invM1, liy);
				v1z = vfmsq_f32(v1z, invM1, liz);

				const float32x4_t s1_d1 = vmulq_f32(d1, invI1S);
				const float32x4_t s1_d2 = vmulq_f32(d2, invI1S);
				w1x = vfmsq_f32(vfmsq_f32(w1x, s1_d2, PlayForgeLoadArm4(pt.invI1_r1xT2_x)), s1_d1, PlayForgeLoadArm4(pt.invI1_r1xT1_x));
				w1y = vfmsq_f32(vfmsq_f32(w1y, s1_d2, PlayForgeLoadArm4(pt.invI1_r1xT2_y)), s1_d1, PlayForgeLoadArm4(pt.invI1_r1xT1_y));
				w1z = vfmsq_f32(vfmsq_f32(w1z, s1_d2, PlayForgeLoadArm4(pt.invI1_r1xT2_z)), s1_d1, PlayForgeLoadArm4(pt.invI1_r1xT1_z));
			}
		}

		const float32x4_t nx = vld1q_f32(inBatch.nx);
		const float32x4_t ny = vld1q_f32(inBatch.ny);
		const float32x4_t nz = vld1q_f32(inBatch.nz);
		const float32x4_t nm1x = vmulq_f32(nx, invM1);
		const float32x4_t nm1y = vmulq_f32(ny, invM1);
		const float32x4_t nm1z = vmulq_f32(nz, invM1);

		for (uint32 i = 0; i < np; ++i)
		{
			PointGenT &pt = ioPts[i];
			float32x4_t jv = vmulq_f32(nx, v1x);
			jv = vfmaq_f32(jv, ny, v1y);
			jv = vfmaq_f32(jv, nz, v1z);
			jv = vfmaq_f32(jv, PlayForgeLoadArm4(pt.r1xN_x), w1x);
			jv = vfmaq_f32(jv, PlayForgeLoadArm4(pt.r1xN_y), w1y);
			jv = vfmaq_f32(jv, PlayForgeLoadArm4(pt.r1xN_z), w1z);

			const float32x4_t old_l = vld1q_f32(pt.lambdaN);
			const float32x4_t new_l = vmaxq_f32(zero, vfmaq_f32(old_l, vld1q_f32(pt.effMassN), vsubq_f32(jv, vld1q_f32(pt.biasN))));
			const float32x4_t dl = vsubq_f32(new_l, old_l);
			vst1q_f32(pt.lambdaN, new_l);
			max_delta = vmaxq_f32(max_delta, vabsq_f32(dl));

			v1x = vfmsq_f32(v1x, dl, nm1x);
			v1y = vfmsq_f32(v1y, dl, nm1y);
			v1z = vfmsq_f32(v1z, dl, nm1z);

			const float32x4_t s1_dl = vmulq_f32(dl, invI1S);
			w1x = vfmsq_f32(w1x, s1_dl, PlayForgeLoadArm4(pt.invI1_r1xN_x));
			w1y = vfmsq_f32(w1y, s1_dl, PlayForgeLoadArm4(pt.invI1_r1xN_y));
			w1z = vfmsq_f32(w1z, s1_dl, PlayForgeLoadArm4(pt.invI1_r1xN_z));
		}

		const float max_d = vmaxvq_f32(max_delta);
		const bool any_changed = (max_d > 0.0f);
		if (any_changed)
			PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		const float max_dv_g1 = vmaxvq_f32(vmulq_f32(max_delta, vmaxq_f32(vdupq_n_f32(1.0f), invM1)));
		const bool sig = inUseEps ? (max_dv_g1 > 1.0e-5f) : any_changed;
		if (inSolveStamp != 0u && sig)
		{
			if (inBatch.dynMask1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
			if (inBatch.dynMask1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
			if (inBatch.dynMask1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
			if (inBatch.dynMask1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
		}
		return sig;
	}

	float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
	float32x4_t v2x, v2y, v2z, w2x, w2y, w2z;
	if (inBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const float32x4_t invM2 = vld1q_f32(inBatch.invM2);
	const float32x4_t invI2S = vld1q_f32(inBatch.invI2Scale);

	// 1. Friction pass
	if (inBatch.hasFriction)
	{
		const float32x4_t t1x = vld1q_f32(inBatch.t1x);
		const float32x4_t t1y = vld1q_f32(inBatch.t1y);
		const float32x4_t t1z = vld1q_f32(inBatch.t1z);
		const float32x4_t t2x = vld1q_f32(inBatch.t2x);
		const float32x4_t t2y = vld1q_f32(inBatch.t2y);
		const float32x4_t t2z = vld1q_f32(inBatch.t2z);
		const float32x4_t mu = vld1q_f32(inBatch.mu);
		const float32x4_t tiny = vdupq_n_f32(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PointGenT &pt = ioPts[i];
			const float32x4_t dvx = vsubq_f32(v1x, v2x);
			const float32x4_t dvy = vsubq_f32(v1y, v2y);
			const float32x4_t dvz = vsubq_f32(v1z, v2z);

			float32x4_t jv1 = vmulq_f32(t1x, dvx);
			jv1 = vfmaq_f32(jv1, t1y, dvy);
			jv1 = vfmaq_f32(jv1, t1z, dvz);
			jv1 = vfmaq_f32(jv1, PlayForgeLoadArm4(pt.r1xT1_x), w1x);
			jv1 = vfmaq_f32(jv1, PlayForgeLoadArm4(pt.r1xT1_y), w1y);
			jv1 = vfmaq_f32(jv1, PlayForgeLoadArm4(pt.r1xT1_z), w1z);
			jv1 = vfmsq_f32(jv1, PlayForgeLoadArm4(pt.r2xT1_x), w2x);
			jv1 = vfmsq_f32(jv1, PlayForgeLoadArm4(pt.r2xT1_y), w2y);
			jv1 = vfmsq_f32(jv1, PlayForgeLoadArm4(pt.r2xT1_z), w2z);

			float32x4_t jv2 = vmulq_f32(t2x, dvx);
			jv2 = vfmaq_f32(jv2, t2y, dvy);
			jv2 = vfmaq_f32(jv2, t2z, dvz);
			jv2 = vfmaq_f32(jv2, PlayForgeLoadArm4(pt.r1xT2_x), w1x);
			jv2 = vfmaq_f32(jv2, PlayForgeLoadArm4(pt.r1xT2_y), w1y);
			jv2 = vfmaq_f32(jv2, PlayForgeLoadArm4(pt.r1xT2_z), w1z);
			jv2 = vfmsq_f32(jv2, PlayForgeLoadArm4(pt.r2xT2_x), w2x);
			jv2 = vfmsq_f32(jv2, PlayForgeLoadArm4(pt.r2xT2_y), w2y);
			jv2 = vfmsq_f32(jv2, PlayForgeLoadArm4(pt.r2xT2_z), w2z);

			const float32x4_t old_l1 = vld1q_f32(pt.lambdaF1);
			const float32x4_t old_l2 = vld1q_f32(pt.lambdaF2);
			float32x4_t l1 = vfmaq_f32(old_l1, vld1q_f32(pt.effMassF1), jv1);
			float32x4_t l2 = vfmaq_f32(old_l2, vld1q_f32(pt.effMassF2), jv2);

			const float32x4_t sq = vfmaq_f32(vmulq_f32(l2, l2), l1, l1);
			const float32x4_t max_f = vmulq_f32(mu, vld1q_f32(pt.lambdaN));
			const float32x4_t max_f_sq = vmulq_f32(max_f, max_f);
			const uint32x4_t clamp_mask = vcgtq_f32(sq, max_f_sq);
			if (vmaxvq_u32(clamp_mask) != 0u)
			{
				const float32x4_t safe_sq = vmaxq_f32(sq, tiny);
				float32x4_t scale;
				if (inUseEps)
				{
					float32x4_t r = vrsqrteq_f32(safe_sq);
					r = vmulq_f32(r, vrsqrtsq_f32(vmulq_f32(safe_sq, r), r));
					scale = vmulq_f32(max_f, r);
				}
				else
				{
					scale = vdivq_f32(max_f, vsqrtq_f32(safe_sq));
				}
				l1 = vbslq_f32(clamp_mask, vmulq_f32(l1, scale), l1);
				l2 = vbslq_f32(clamp_mask, vmulq_f32(l2, scale), l2);
			}

			const float32x4_t d1 = vsubq_f32(l1, old_l1);
			const float32x4_t d2 = vsubq_f32(l2, old_l2);
			vst1q_f32(pt.lambdaF1, l1);
			vst1q_f32(pt.lambdaF2, l2);

			max_delta = vmaxq_f32(max_delta, vmaxq_f32(vabsq_f32(d1), vabsq_f32(d2)));

			const float32x4_t lix = vfmaq_f32(vmulq_f32(t2x, d2), t1x, d1);
			const float32x4_t liy = vfmaq_f32(vmulq_f32(t2y, d2), t1y, d1);
			const float32x4_t liz = vfmaq_f32(vmulq_f32(t2z, d2), t1z, d1);

			v1x = vfmsq_f32(v1x, invM1, lix);
			v1y = vfmsq_f32(v1y, invM1, liy);
			v1z = vfmsq_f32(v1z, invM1, liz);
			v2x = vfmaq_f32(v2x, invM2, lix);
			v2y = vfmaq_f32(v2y, invM2, liy);
			v2z = vfmaq_f32(v2z, invM2, liz);

			const float32x4_t s1_d1 = vmulq_f32(d1, invI1S);
			const float32x4_t s1_d2 = vmulq_f32(d2, invI1S);
			w1x = vfmsq_f32(vfmsq_f32(w1x, s1_d2, PlayForgeLoadArm4(pt.invI1_r1xT2_x)), s1_d1, PlayForgeLoadArm4(pt.invI1_r1xT1_x));
			w1y = vfmsq_f32(vfmsq_f32(w1y, s1_d2, PlayForgeLoadArm4(pt.invI1_r1xT2_y)), s1_d1, PlayForgeLoadArm4(pt.invI1_r1xT1_y));
			w1z = vfmsq_f32(vfmsq_f32(w1z, s1_d2, PlayForgeLoadArm4(pt.invI1_r1xT2_z)), s1_d1, PlayForgeLoadArm4(pt.invI1_r1xT1_z));
			const float32x4_t s2_d1 = vmulq_f32(d1, invI2S);
			const float32x4_t s2_d2 = vmulq_f32(d2, invI2S);
			w2x = vfmaq_f32(vfmaq_f32(w2x, s2_d2, PlayForgeLoadArm4(pt.invI2_r2xT2_x)), s2_d1, PlayForgeLoadArm4(pt.invI2_r2xT1_x));
			w2y = vfmaq_f32(vfmaq_f32(w2y, s2_d2, PlayForgeLoadArm4(pt.invI2_r2xT2_y)), s2_d1, PlayForgeLoadArm4(pt.invI2_r2xT1_y));
			w2z = vfmaq_f32(vfmaq_f32(w2z, s2_d2, PlayForgeLoadArm4(pt.invI2_r2xT2_z)), s2_d1, PlayForgeLoadArm4(pt.invI2_r2xT1_z));
		}
	}

	// 2. Non-penetration pass
	const float32x4_t nx = vld1q_f32(inBatch.nx);
	const float32x4_t ny = vld1q_f32(inBatch.ny);
	const float32x4_t nz = vld1q_f32(inBatch.nz);
	const float32x4_t nm1x = vmulq_f32(nx, invM1);
	const float32x4_t nm1y = vmulq_f32(ny, invM1);
	const float32x4_t nm1z = vmulq_f32(nz, invM1);
	const float32x4_t nm2x = vmulq_f32(nx, invM2);
	const float32x4_t nm2y = vmulq_f32(ny, invM2);
	const float32x4_t nm2z = vmulq_f32(nz, invM2);

	for (uint32 i = 0; i < np; ++i)
	{
		PointGenT &pt = ioPts[i];
		float32x4_t jv = vmulq_f32(nx, vsubq_f32(v1x, v2x));
		jv = vfmaq_f32(jv, ny, vsubq_f32(v1y, v2y));
		jv = vfmaq_f32(jv, nz, vsubq_f32(v1z, v2z));
		jv = vfmaq_f32(jv, PlayForgeLoadArm4(pt.r1xN_x), w1x);
		jv = vfmaq_f32(jv, PlayForgeLoadArm4(pt.r1xN_y), w1y);
		jv = vfmaq_f32(jv, PlayForgeLoadArm4(pt.r1xN_z), w1z);
		jv = vfmsq_f32(jv, PlayForgeLoadArm4(pt.r2xN_x), w2x);
		jv = vfmsq_f32(jv, PlayForgeLoadArm4(pt.r2xN_y), w2y);
		jv = vfmsq_f32(jv, PlayForgeLoadArm4(pt.r2xN_z), w2z);

		const float32x4_t old_l = vld1q_f32(pt.lambdaN);
		const float32x4_t new_l = vmaxq_f32(zero, vfmaq_f32(old_l, vld1q_f32(pt.effMassN), vsubq_f32(jv, vld1q_f32(pt.biasN))));
		const float32x4_t dl = vsubq_f32(new_l, old_l);
		vst1q_f32(pt.lambdaN, new_l);

		max_delta = vmaxq_f32(max_delta, vabsq_f32(dl));

		v1x = vfmsq_f32(v1x, dl, nm1x);
		v1y = vfmsq_f32(v1y, dl, nm1y);
		v1z = vfmsq_f32(v1z, dl, nm1z);
		v2x = vfmaq_f32(v2x, dl, nm2x);
		v2y = vfmaq_f32(v2y, dl, nm2y);
		v2z = vfmaq_f32(v2z, dl, nm2z);

		const float32x4_t s1_dl = vmulq_f32(dl, invI1S);
		const float32x4_t s2_dl = vmulq_f32(dl, invI2S);
		w1x = vfmsq_f32(w1x, s1_dl, PlayForgeLoadArm4(pt.invI1_r1xN_x));
		w1y = vfmsq_f32(w1y, s1_dl, PlayForgeLoadArm4(pt.invI1_r1xN_y));
		w1z = vfmsq_f32(w1z, s1_dl, PlayForgeLoadArm4(pt.invI1_r1xN_z));
		w2x = vfmaq_f32(w2x, s2_dl, PlayForgeLoadArm4(pt.invI2_r2xN_x));
		w2y = vfmaq_f32(w2y, s2_dl, PlayForgeLoadArm4(pt.invI2_r2xN_y));
		w2z = vfmaq_f32(w2z, s2_dl, PlayForgeLoadArm4(pt.invI2_r2xN_z));
	}

	const float max_d = vmaxvq_f32(max_delta);
	const bool any_changed = (max_d > 0.0f);
	if (any_changed)
	{
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	const float max_dv_g12 = vmaxvq_f32(vmulq_f32(max_delta, vmaxq_f32(vdupq_n_f32(1.0f), vaddq_f32(invM1, invM2))));
	const bool sig = inUseEps ? (max_dv_g12 > 1.0e-5f) : any_changed;
	if (inSolveStamp != 0u && sig)
	{
		if (inBatch.dynMask1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x01u) ioBodies[inBatch.bodyIdx2[0]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x02u) ioBodies[inBatch.bodyIdx2[1]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x04u) ioBodies[inBatch.bodyIdx2[2]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x08u) ioBodies[inBatch.bodyIdx2[3]].mLastActiveStamp = inSolveStamp;
	}
	return sig;
}

// PlayForge v7-31: Ultra-fast ARM64 NEON skip test for lazy-deferred zero-lambda 4-wide isotropic batches.
template <class SolverBodyT>
JPH_INLINE bool PlayForgeTrySkipDeferredSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp,
	bool inAllowSkip)
{
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		const uint32 conv = ioBatch.lastConvStamp;
		uint32 max_st = max(
			max(ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp),
			max(ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp));
		if (ioBatch.dynMask2 != 0u)
		{
			const uint32 max_st2 = max(
				max(ioBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp));
			max_st = max(max_st, max_st2);
		}
		if (max_st <= conv)
			return true;
	}
	if (!inUseEps)
		return false;

	const float32x4_t invM1 = vld1q_f32(ioBatch.invM1);
	const float32x4_t invI1 = vld1q_f32(ioBatch.invI1);
	float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
	PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

	if (ioBatch.dynMask2 == 0u)
	{
		const float32x4_t v_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(v1z, v1z), v1y, v1y), v1x, v1x);
		const float32x4_t w_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w1z, w1z), w1y, w1y), w1x, w1x);
		const float32x4_t one_v = vdupq_n_f32(1.0f);
		const float32x4_t eff_im1 = vminq_f32(one_v, invM1);
		const float32x4_t eff_ii1 = vminq_f32(one_v, invI1);
		const float32x4_t v_lim_s = vmulq_f32(eff_im1, vdupq_n_f32(3.0e-6f));
		const float32x4_t v_lim_sq = vmulq_f32(v_lim_s, v_lim_s);
		const float32x4_t w_lim_sq = vmulq_f32(vmulq_f32(eff_im1, eff_ii1), vdupq_n_f32(3.6e-11f));
		const uint32x4_t fail = vorrq_u32(vmvnq_u32(vcleq_f32(v_sq, v_lim_sq)), vmvnq_u32(vcleq_f32(w_sq, w_lim_sq)));
		if (vmaxvq_u32(fail) == 0u)
		{
			if (inSolveStamp != 0u)
				ioBatch.lastConvStamp = inSolveStamp;
			return true;
		}
		return false;
	}

	float32x4_t v2x, v2y, v2z, w2x, w2y, w2z;
	PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
	const float32x4_t invM2 = vld1q_f32(ioBatch.invM2);
	const float32x4_t invI2 = vld1q_f32(ioBatch.invI2);
	const float32x4_t invM_sum = vaddq_f32(invM1, invM2);
	const float32x4_t dvx = vsubq_f32(v1x, v2x), dvy = vsubq_f32(v1y, v2y), dvz = vsubq_f32(v1z, v2z);
	const float32x4_t dv_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(dvz, dvz), dvy, dvy), dvx, dvx);
	const float32x4_t w1_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w1z, w1z), w1y, w1y), w1x, w1x);
	const float32x4_t w2_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w2z, w2z), w2y, w2y), w2x, w2x);
	const float32x4_t one_v = vdupq_n_f32(1.0f);
	const float32x4_t eff_ims = vminq_f32(one_v, invM_sum);
	const float32x4_t v_lim_s = vmulq_f32(eff_ims, vdupq_n_f32(3.0e-6f));
	const float32x4_t v_lim_sq = vmulq_f32(v_lim_s, v_lim_s);
	const float32x4_t w1_lim_sq = vmulq_f32(vmulq_f32(eff_ims, vminq_f32(one_v, invI1)), vdupq_n_f32(3.6e-11f));
	const float32x4_t w2_lim_sq = vmulq_f32(vmulq_f32(eff_ims, vminq_f32(one_v, invI2)), vdupq_n_f32(3.6e-11f));
	const uint32x4_t fail = vorrq_u32(
		vmvnq_u32(vcleq_f32(dv_sq, v_lim_sq)),
		vorrq_u32(vmvnq_u32(vcleq_f32(w1_sq, w1_lim_sq)), vmvnq_u32(vcleq_f32(w2_sq, w2_lim_sq))));
	if (vmaxvq_u32(fail) == 0u)
	{
		if (inSolveStamp != 0u)
			ioBatch.lastConvStamp = inSolveStamp;
		return true;
	}
	return false;
}

// Unified aliases for ContactConstraintManager (ARM64 NEON 4-wide: FP16 MegaScale + FP32-exact Standard)
using PlayForgeSimdPointIso = PlayForgeSimdPoint4Iso;
using PlayForgeSimdPointIsoFp32 = PlayForgeSimdPoint4IsoFp32;
using PlayForgeSimdBatchIso = PlayForgeSimdBatch4Iso;
using PlayForgeSimdPointGen = PlayForgeSimdPoint4Gen;
using PlayForgeSimdPointGenFp32 = PlayForgeSimdPoint4GenFp32;
using PlayForgeSimdBatchGen = PlayForgeSimdBatch4Gen;

template <class SolverBodyT>
JPH_INLINE bool PlayForgeTrySkipDeferredSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u, bool inAllowSkip = false)
{
	return PlayForgeTrySkipDeferredSimdBatch4Iso(ioBatch, ioBodies, inUseEps, inSolveStamp, inAllowSkip);
}

template <class SolverBodyT, class PointIsoT>
JPH_INLINE void PlayForgeWarmStartSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PointIsoT *ioPts, SolverBodyT *ioBodies, float inWarmStartRatio)
{
	PlayForgeWarmStartSimdBatch4Iso(ioBatch, ioPts, ioBodies, inWarmStartRatio);
}

template <class SolverBodyT, class PointGenT>
JPH_INLINE void PlayForgeWarmStartSimdBatchGen(const PlayForgeSimdBatchGen &inBatch, PointGenT *ioPts, SolverBodyT *ioBodies, float inWarmStartRatio)
{
	PlayForgeWarmStartSimdBatch4Gen(inBatch, ioPts, ioBodies, inWarmStartRatio);
}

template <class SolverBodyT, class PointIsoT>
JPH_INLINE bool PlayForgeSolveSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PointIsoT *ioPts, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u, bool inAllowSkip = false)
{
	return PlayForgeSolveSimdBatch4Iso(ioBatch, ioPts, ioBodies, inUseEps, inSolveStamp, inAllowSkip);
}

template <class SolverBodyT, class PointGenT>
JPH_INLINE bool PlayForgeSolveSimdBatchGen(const PlayForgeSimdBatchGen &inBatch, PointGenT *ioPts, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u)
{
	return PlayForgeSolveSimdBatch4Gen(inBatch, ioPts, ioBodies, inUseEps, inSolveStamp);
}

JPH_NAMESPACE_END

#elif defined(JPH_USE_SSE)
// PlayForge v7-35 / v7-37: 100% portable SSE2/SSE4.2 4-wide FP32-exact AoSoA Contact Batch Solver
// + optional runtime AVX2+FMA+F16C auto-dispatch with dual FP32 (Standard) / CompactIso FP16 (MegaScale).
#define PLAYFORGE_SIMD_CONTACT_SOLVER 1
#define PLAYFORGE_SIMD_SOLVER_FP32 1
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
#define PLAYFORGE_COMPACT_ISO_SOLVER 1
#define PLAYFORGE_SIMD_DUAL_FP32 1
#include <Jolt/Physics/Constraints/PlayForgeAvx2Kernels.h>
#endif
#include <emmintrin.h>
#if defined(JPH_USE_SSE4_1)
#include <smmintrin.h>
#endif

JPH_NAMESPACE_BEGIN

static constexpr uint32 cPlayForgeSimdWidth = 4u;

struct PlayForgeSimdBatchDesc
{
	uint32 isoBatchBegin;
	uint32 isoBatchEnd;
	uint32 genBatchBegin;
	uint32 genBatchEnd;
	uint32 remBegin;
	uint32 remEnd;
	uint32 batchCount;
	uint32 isBodyDisjoint;
};

// 4-wide SoA contact point for isotropic body pairs (100% FP32-exact lever arms, 400B)
struct alignas(16) PlayForgeSimdPoint4IsoFp32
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
static_assert(sizeof(PlayForgeSimdPoint4IsoFp32) == 400, "PlayForgeSimdPoint4IsoFp32 (FP32) must be 400 bytes");

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
// 4-wide compact FP16 SoA contact point for MegaScale AVX2+F16C runtime auto-dispatch (256B = 4 cache lines)
struct alignas(64) PlayForgeSimdPoint4Iso
{
	float effMassN[4];
	float biasN[4];
	float lambdaN[4];
	float effMassF1[4];
	float lambdaF1[4];
	float effMassF2[4];
	float lambdaF2[4];
	uint16 r1xN_x[4], r1xN_y[4], r1xN_z[4];
	uint16 r2xN_x[4], r2xN_y[4], r2xN_z[4];
	uint16 r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
	uint16 r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
	uint16 r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
	uint16 r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
};
static_assert(sizeof(PlayForgeSimdPoint4Iso) == 256, "PlayForgeSimdPoint4Iso (FP16) must be 256 bytes (4 cache lines)");
#else
using PlayForgeSimdPoint4Iso = PlayForgeSimdPoint4IsoFp32;
#endif

struct alignas(16) PlayForgeSimdBatch4Iso
{
	uint32 bodyIdx1[4];
	uint32 bodyIdx2[4];
	void *cachedPtBase[4];
	float nx[4], ny[4], nz[4];
	float t1x[4], t1y[4], t1z[4];
	float t2x[4], t2y[4], t2z[4];
	float invM1[4], invM2[4];
	float invI1[4], invI2[4];
	float mu[4];
	uint8 laneNumPoints[4];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;
	uint8 hasFriction;
	uint32 firstPoint;
	uint32 lastConvStamp;
	uint8 dirtyLaneMask;
	uint8 allZeroBias;
	uint8 allPoseStatic;
	uint8 allNoActiveBias;
};

// 4-wide SoA contact point for general (non-isotropic) body pairs (100% FP32-exact lever arms, 688B)
struct alignas(16) PlayForgeSimdPoint4Gen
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
static_assert(sizeof(PlayForgeSimdPoint4Gen) == 688, "PlayForgeSimdPoint4Gen (FP32) must be 688 bytes");

struct alignas(16) PlayForgeSimdBatch4Gen
{
	uint32 bodyIdx1[4];
	uint32 bodyIdx2[4];
	void *cachedPtBase[4];
	float nx[4], ny[4], nz[4];
	float t1x[4], t1y[4], t1z[4];
	float t2x[4], t2y[4], t2z[4];
	float invM1[4], invM2[4];
	float invI1Scale[4], invI2Scale[4];
	float mu[4];
	uint8 laneNumPoints[4];
	uint8 dynMask1;
	uint8 dynMask2;
	uint8 numPoints;
	uint8 hasFriction;
	uint32 firstPoint;
};

JPH_INLINE __m128 PlayForgeSseSelect(__m128 inMask, __m128 inTrue, __m128 inFalse)
{
#if defined(JPH_USE_SSE4_1)
	return _mm_blendv_ps(inFalse, inTrue, inMask);
#else
	return _mm_or_ps(_mm_and_ps(inMask, inTrue), _mm_andnot_ps(inMask, inFalse));
#endif
}

JPH_INLINE __m128 PlayForgeSseAbs(__m128 inV)
{
	return _mm_and_ps(inV, _mm_castsi128_ps(_mm_set1_epi32(0x7FFFFFFF)));
}

JPH_INLINE __m128 PlayForgeSseNeg(__m128 inV)
{
	return _mm_xor_ps(inV, _mm_set1_ps(-0.0f));
}

JPH_INLINE __m128 PlayForgeSseFma(__m128 inA, __m128 inB, __m128 inC)
{
	return _mm_add_ps(_mm_mul_ps(inA, inB), inC);
}

JPH_INLINE __m128 PlayForgeSseFnma(__m128 inA, __m128 inB, __m128 inC)
{
	return _mm_sub_ps(inC, _mm_mul_ps(inA, inB));
}

JPH_INLINE float PlayForgeSseHMax(__m128 inV)
{
	const __m128 m1 = _mm_max_ps(inV, _mm_movehl_ps(inV, inV));
	const __m128 m2 = _mm_max_ss(m1, _mm_shuffle_ps(m1, m1, 1));
	return _mm_cvtss_f32(m2);
}

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
JPH_INLINE uint16 PlayForgePackIsoArmScalarF16(float inVal);
struct PlayForgeArmScalarPack
{
	float val;
	JPH_INLINE operator float() const { return val; }
	JPH_INLINE operator uint16() const { return PlayForgePackIsoArmScalarF16(val); }
};
JPH_INLINE PlayForgeArmScalarPack PlayForgePackIsoArmScalar(float inVal)
{
	return { inVal };
}
#else
JPH_INLINE float PlayForgePackIsoArmScalar(float inVal)
{
	return inVal;
}
#endif

JPH_INLINE void PlayForgeStore4Floats(float *outDst, float v0, float v1, float v2, float v3)
{
	_mm_storeu_ps(outDst, _mm_set_ps(v3, v2, v1, v0));
}

JPH_INLINE void PlayForgePackIsoArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	float *outX, float *outY, float *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	_mm_storeu_ps(outX, v0);
	_mm_storeu_ps(outY, v1);
	_mm_storeu_ps(outZ, v2);
}

JPH_INLINE void PlayForgePackIsoArms4Neg(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	float *outX, float *outY, float *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	const __m128 sign = _mm_set1_ps(-0.0f);
	_mm_storeu_ps(outX, _mm_xor_ps(v0, sign));
	_mm_storeu_ps(outY, _mm_xor_ps(v1, sign));
	_mm_storeu_ps(outZ, _mm_xor_ps(v2, sign));
}

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
JPH_INLINE void PlayForgeStore4F16(Vec4Arg inVal, uint16 *out4)
{
	alignas(16) float tmp[4];
	inVal.StoreFloat4(reinterpret_cast<Float4 *>(tmp));
	PlayForgeAvx2Store4F16(tmp, out4);
}

JPH_INLINE Vec4 PlayForgeLoad4F16(const uint16 *in4)
{
	alignas(16) float tmp[4];
	PlayForgeAvx2Load4F16(in4, tmp);
	return Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(tmp));
}

JPH_INLINE uint16 PlayForgePackIsoArmScalarF16(float inVal)
{
	alignas(16) float tmp[4] = { inVal, 0.0f, 0.0f, 0.0f };
	uint16 h[4];
	PlayForgeAvx2Store4F16(tmp, h);
	return h[0];
}

JPH_INLINE void PlayForgePackIsoArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	uint16 *outX, uint16 *outY, uint16 *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	alignas(16) float tx[4], ty[4], tz[4];
	_mm_store_ps(tx, v0);
	_mm_store_ps(ty, v1);
	_mm_store_ps(tz, v2);
	PlayForgeAvx2Store4F16(tx, outX);
	PlayForgeAvx2Store4F16(ty, outY);
	PlayForgeAvx2Store4F16(tz, outZ);
}

JPH_INLINE void PlayForgePackIsoArms4Neg(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	uint16 *outX, uint16 *outY, uint16 *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	const __m128 sign = _mm_set1_ps(-0.0f);
	alignas(16) float tx[4], ty[4], tz[4];
	_mm_store_ps(tx, _mm_xor_ps(v0, sign));
	_mm_store_ps(ty, _mm_xor_ps(v1, sign));
	_mm_store_ps(tz, _mm_xor_ps(v2, sign));
	PlayForgeAvx2Store4F16(tx, outX);
	PlayForgeAvx2Store4F16(ty, outY);
	PlayForgeAvx2Store4F16(tz, outZ);
}

JPH_INLINE void PlayForgeTranspose4x4F32(
	const float *in0, const float *in1, const float *in2, const float *in3,
	float *out0, float *out1, float *out2, float *out3)
{
	__m128 r0 = _mm_loadu_ps(in0);
	__m128 r1 = _mm_loadu_ps(in1);
	__m128 r2 = _mm_loadu_ps(in2);
	__m128 r3 = _mm_loadu_ps(in3);
	_MM_TRANSPOSE4_PS(r0, r1, r2, r3);
	_mm_storeu_ps(out0, r0);
	_mm_storeu_ps(out1, r1);
	_mm_storeu_ps(out2, r2);
	_mm_storeu_ps(out3, r3);
}

JPH_INLINE void PlayForgeTranspose4x4F32Out(
	const float *in0, const float *in1, const float *in2, const float *in3,
	float *out0, float *out1, float *out2, float *out3,
	__m128 &oV0, __m128 &oV1, __m128 &oV2, __m128 &oV3)
{
	__m128 r0 = _mm_loadu_ps(in0);
	__m128 r1 = _mm_loadu_ps(in1);
	__m128 r2 = _mm_loadu_ps(in2);
	__m128 r3 = _mm_loadu_ps(in3);
	_MM_TRANSPOSE4_PS(r0, r1, r2, r3);
	_mm_storeu_ps(out0, r0);
	_mm_storeu_ps(out1, r1);
	_mm_storeu_ps(out2, r2);
	_mm_storeu_ps(out3, r3);
	oV0 = r0; oV1 = r1; oV2 = r2; oV3 = r3;
}

JPH_INLINE void PlayForgeTranspose4x4U16(
	const uint16 *in0, const uint16 *in1, const uint16 *in2, const uint16 *in3,
	uint16 *out0, uint16 *out1, uint16 *out2, uint16 *out3)
{
	const __m128i r0 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in0));
	const __m128i r1 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in1));
	const __m128i r2 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in2));
	const __m128i r3 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in3));
	const __m128i t0 = _mm_unpacklo_epi16(r0, r1); // [a0 b0 a1 b1 a2 b2 a3 b3]
	const __m128i t1 = _mm_unpacklo_epi16(r2, r3); // [c0 d0 c1 d1 c2 d2 c3 d3]
	const __m128i c01 = _mm_unpacklo_epi32(t0, t1); // [a0 b0 c0 d0 | a1 b1 c1 d1]
	const __m128i c23 = _mm_unpackhi_epi32(t0, t1); // [a2 b2 c2 d2 | a3 b3 c3 d3]
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out0), c01);
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out1), _mm_srli_si128(c01, 8));
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out2), c23);
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out3), _mm_srli_si128(c23, 8));
}

JPH_INLINE void PlayForgeTranspose4x4U16Neg(
	const uint16 *in0, const uint16 *in1, const uint16 *in2, const uint16 *in3,
	uint16 *out0, uint16 *out1, uint16 *out2, uint16 *out3)
{
	const __m128i sign = _mm_set1_epi16(static_cast<short>(0x8000));
	const __m128i r0 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in0));
	const __m128i r1 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in1));
	const __m128i r2 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in2));
	const __m128i r3 = _mm_loadl_epi64(reinterpret_cast<const __m128i *>(in3));
	const __m128i t0 = _mm_unpacklo_epi16(r0, r1);
	const __m128i t1 = _mm_unpacklo_epi16(r2, r3);
	const __m128i c01 = _mm_xor_si128(_mm_unpacklo_epi32(t0, t1), sign);
	const __m128i c23 = _mm_xor_si128(_mm_unpackhi_epi32(t0, t1), sign);
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out0), c01);
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out1), _mm_srli_si128(c01, 8));
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out2), c23);
	_mm_storel_epi64(reinterpret_cast<__m128i *>(out3), _mm_srli_si128(c23, 8));
}

JPH_INLINE void PlayForgeStore4U16(uint16 *outDst, uint16 v0, uint16 v1, uint16 v2, uint16 v3)
{
	outDst[0] = v0; outDst[1] = v1; outDst[2] = v2; outDst[3] = v3;
}

JPH_INLINE void PlayForgeStore4U16Neg(uint16 *outDst, uint16 v0, uint16 v1, uint16 v2, uint16 v3)
{
	outDst[0] = v0 ^ 0x8000u; outDst[1] = v1 ^ 0x8000u; outDst[2] = v2 ^ 0x8000u; outDst[3] = v3 ^ 0x8000u;
}
#endif

JPH_INLINE void PlayForgePackScaledArms4(
	const float *inP0, const float *inP1, const float *inP2, const float *inP3,
	__m128 inInvScale,
	float *outX, float *outY, float *outZ)
{
	__m128 v0 = _mm_loadu_ps(inP0);
	__m128 v1 = _mm_loadu_ps(inP1);
	__m128 v2 = _mm_loadu_ps(inP2);
	__m128 v3 = _mm_loadu_ps(inP3);
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	_mm_storeu_ps(outX, _mm_mul_ps(v0, inInvScale));
	_mm_storeu_ps(outY, _mm_mul_ps(v1, inInvScale));
	_mm_storeu_ps(outZ, _mm_mul_ps(v2, inInvScale));
}

template <bool NegateAxes = false>
JPH_INLINE void PlayForgePackIsoNormalsMuTangents4(
	const float *inN0, const float *inN1, const float *inN2, const float *inN3,
	float *outNx, float *outNy, float *outNz, float *outMu,
	float *outT1x, float *outT1y, float *outT1z,
	float *outT2x, float *outT2y, float *outT2z)
{
	__m128 nx = _mm_loadu_ps(inN0);
	__m128 ny = _mm_loadu_ps(inN1);
	__m128 nz = _mm_loadu_ps(inN2);
	__m128 mu = _mm_loadu_ps(inN3);
	_MM_TRANSPOSE4_PS(nx, ny, nz, mu);

	const __m128 zero = _mm_setzero_ps();
	const __m128 tiny = _mm_set1_ps(1.0e-30f);
	const __m128 cmp_xy = _mm_cmpgt_ps(PlayForgeSseAbs(nx), PlayForgeSseAbs(ny));
	const __m128 a = PlayForgeSseSelect(cmp_xy, nx, ny);
	const __m128 len_sq = _mm_max_ps(PlayForgeSseFma(a, a, _mm_mul_ps(nz, nz)), tiny);
	const __m128 inv_len = _mm_div_ps(_mm_set1_ps(1.0f), _mm_sqrt_ps(len_sq));
	const __m128 nz_il = _mm_mul_ps(nz, inv_len);
	const __m128 t1x = PlayForgeSseSelect(cmp_xy, nz_il, zero);
	const __m128 t1y = PlayForgeSseSelect(cmp_xy, zero, nz_il);
	const __m128 t1z = PlayForgeSseNeg(_mm_mul_ps(a, inv_len));
	const __m128 t2x = _mm_sub_ps(_mm_mul_ps(ny, t1z), _mm_mul_ps(nz, t1y));
	const __m128 t2y = _mm_sub_ps(_mm_mul_ps(nz, t1x), _mm_mul_ps(nx, t1z));
	const __m128 t2z = _mm_sub_ps(_mm_mul_ps(nx, t1y), _mm_mul_ps(ny, t1x));

	_mm_storeu_ps(outMu, mu);
	if constexpr (NegateAxes)
	{
		_mm_storeu_ps(outNx, PlayForgeSseNeg(nx));
		_mm_storeu_ps(outNy, PlayForgeSseNeg(ny));
		_mm_storeu_ps(outNz, PlayForgeSseNeg(nz));
		_mm_storeu_ps(outT1x, PlayForgeSseNeg(t1x));
		_mm_storeu_ps(outT1y, PlayForgeSseNeg(t1y));
		_mm_storeu_ps(outT1z, PlayForgeSseNeg(t1z));
		_mm_storeu_ps(outT2x, PlayForgeSseNeg(t2x));
		_mm_storeu_ps(outT2y, PlayForgeSseNeg(t2y));
		_mm_storeu_ps(outT2z, PlayForgeSseNeg(t2z));
	}
	else
	{
		_mm_storeu_ps(outNx, nx);
		_mm_storeu_ps(outNy, ny);
		_mm_storeu_ps(outNz, nz);
		_mm_storeu_ps(outT1x, t1x);
		_mm_storeu_ps(outT1y, t1y);
		_mm_storeu_ps(outT1z, t1z);
		_mm_storeu_ps(outT2x, t2x);
		_mm_storeu_ps(outT2y, t2y);
		_mm_storeu_ps(outT2z, t2z);
	}
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeGather4Bodies(
	const SolverBodyT *inBodies,
	const uint32 inIdx[4],
	__m128 &outVx, __m128 &outVy, __m128 &outVz,
	__m128 &outWx, __m128 &outWy, __m128 &outWz)
{
	const auto &b0 = inBodies[inIdx[0]];
	const auto &b1 = inBodies[inIdx[1]];
	const auto &b2 = inBodies[inIdx[2]];
	const auto &b3 = inBodies[inIdx[3]];

	__m128 v0 = b0.mLinearVelocity.mValue;
	__m128 v1 = b1.mLinearVelocity.mValue;
	__m128 v2 = b2.mLinearVelocity.mValue;
	__m128 v3 = b3.mLinearVelocity.mValue;
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);
	outVx = v0;
	outVy = v1;
	outVz = v2;

	__m128 w0 = b0.mAngularVelocity.mValue;
	__m128 w1 = b1.mAngularVelocity.mValue;
	__m128 w2 = b2.mAngularVelocity.mValue;
	__m128 w3 = b3.mAngularVelocity.mValue;
	_MM_TRANSPOSE4_PS(w0, w1, w2, w3);
	outWx = w0;
	outWy = w1;
	outWz = w2;
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeScatter4Bodies(
	SolverBodyT *ioBodies,
	const uint32 inIdx[4],
	uint8 inDynMask,
	__m128 inVx, __m128 inVy, __m128 inVz,
	__m128 inWx, __m128 inWy, __m128 inWz)
{
	if (inDynMask == 0)
		return;

	// Preserve Jolt Vec3 w == z invariant
	__m128 v0 = inVx, v1 = inVy, v2 = inVz, v3 = inVz;
	_MM_TRANSPOSE4_PS(v0, v1, v2, v3);

	__m128 w0 = inWx, w1 = inWy, w2 = inWz, w3 = inWz;
	_MM_TRANSPOSE4_PS(w0, w1, w2, w3);

	if (inDynMask == 0x0Fu)
	{
		ioBodies[inIdx[0]].mLinearVelocity.mValue = v0; ioBodies[inIdx[0]].mAngularVelocity.mValue = w0;
		ioBodies[inIdx[1]].mLinearVelocity.mValue = v1; ioBodies[inIdx[1]].mAngularVelocity.mValue = w1;
		ioBodies[inIdx[2]].mLinearVelocity.mValue = v2; ioBodies[inIdx[2]].mAngularVelocity.mValue = w2;
		ioBodies[inIdx[3]].mLinearVelocity.mValue = v3; ioBodies[inIdx[3]].mAngularVelocity.mValue = w3;
	}
	else
	{
		if (inDynMask & 0x01u) { ioBodies[inIdx[0]].mLinearVelocity.mValue = v0; ioBodies[inIdx[0]].mAngularVelocity.mValue = w0; }
		if (inDynMask & 0x02u) { ioBodies[inIdx[1]].mLinearVelocity.mValue = v1; ioBodies[inIdx[1]].mAngularVelocity.mValue = w1; }
		if (inDynMask & 0x04u) { ioBodies[inIdx[2]].mLinearVelocity.mValue = v2; ioBodies[inIdx[2]].mAngularVelocity.mValue = w2; }
		if (inDynMask & 0x08u) { ioBodies[inIdx[3]].mLinearVelocity.mValue = v3; ioBodies[inIdx[3]].mAngularVelocity.mValue = w3; }
	}
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch4IsoCore(
	PlayForgeSimdBatch4Iso &ioBatch,
	PlayForgeSimdPoint4IsoFp32 *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio,
	bool inAnyN,
	bool inAnyF)
{
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;
	if (!inAnyN && !inAnyF)
		return;
	if (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0)
		return;

	const uint32 np = ioBatch.numPoints;
	const bool unit_ratio = (inWarmStartRatio == 1.0f);
	if (!unit_ratio)
		ioBatch.dirtyLaneMask = 0x0Fu;

	const __m128 zero = _mm_setzero_ps();
	const __m128 ratio = _mm_set1_ps(inWarmStartRatio);
	const __m128 invM1 = _mm_loadu_ps(ioBatch.invM1);
	const __m128 invI1 = _mm_loadu_ps(ioBatch.invI1);

	if (ioBatch.dynMask2 == 0)
	{
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
		__m128 tx1 = zero, ty1 = zero, tz1 = zero;
		if (inAnyF)
		{
			__m128 sum_f1 = zero, sum_f2 = zero;
			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
				__m128 lf1 = _mm_loadu_ps(pt.lambdaF1);
				__m128 lf2 = _mm_loadu_ps(pt.lambdaF2);
				if (!unit_ratio)
				{
					lf1 = _mm_mul_ps(lf1, ratio);
					lf2 = _mm_mul_ps(lf2, ratio);
					_mm_storeu_ps(pt.lambdaF1, lf1);
					_mm_storeu_ps(pt.lambdaF2, lf2);
				}
				sum_f1 = _mm_add_ps(sum_f1, lf1);
				sum_f2 = _mm_add_ps(sum_f2, lf2);
				tx1 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r1xT1_x), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r1xT2_x), tx1));
				ty1 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r1xT1_y), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r1xT2_y), ty1));
				tz1 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r1xT1_z), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r1xT2_z), tz1));
			}
			const __m128 lix = PlayForgeSseFma(_mm_loadu_ps(ioBatch.t1x), sum_f1, _mm_mul_ps(_mm_loadu_ps(ioBatch.t2x), sum_f2));
			const __m128 liy = PlayForgeSseFma(_mm_loadu_ps(ioBatch.t1y), sum_f1, _mm_mul_ps(_mm_loadu_ps(ioBatch.t2y), sum_f2));
			const __m128 liz = PlayForgeSseFma(_mm_loadu_ps(ioBatch.t1z), sum_f1, _mm_mul_ps(_mm_loadu_ps(ioBatch.t2z), sum_f2));
			v1x = PlayForgeSseFnma(invM1, lix, v1x);
			v1y = PlayForgeSseFnma(invM1, liy, v1y);
			v1z = PlayForgeSseFnma(invM1, liz, v1z);
		}
		if (inAnyN)
		{
			__m128 sum_ln = zero;
			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
				__m128 ln = _mm_loadu_ps(pt.lambdaN);
				if (!unit_ratio)
				{
					ln = _mm_mul_ps(ln, ratio);
					_mm_storeu_ps(pt.lambdaN, ln);
				}
				sum_ln = _mm_add_ps(sum_ln, ln);
				tx1 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r1xN_x), tx1);
				ty1 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r1xN_y), ty1);
				tz1 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r1xN_z), tz1);
			}
			const __m128 ln_m1 = _mm_mul_ps(sum_ln, invM1);
			v1x = PlayForgeSseFnma(ln_m1, _mm_loadu_ps(ioBatch.nx), v1x);
			v1y = PlayForgeSseFnma(ln_m1, _mm_loadu_ps(ioBatch.ny), v1y);
			v1z = PlayForgeSseFnma(ln_m1, _mm_loadu_ps(ioBatch.nz), v1z);
		}
		w1x = PlayForgeSseFnma(invI1, tx1, w1x);
		w1y = PlayForgeSseFnma(invI1, ty1, w1y);
		w1z = PlayForgeSseFnma(invI1, tz1, w1z);
		PlayForgeScatter4Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		return;
	}

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	__m128 v2x, v2y, v2z, w2x, w2y, w2z;
	if (ioBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m128 invM2 = _mm_loadu_ps(ioBatch.invM2);
	const __m128 invI2 = _mm_loadu_ps(ioBatch.invI2);
	__m128 tx1 = zero, ty1 = zero, tz1 = zero;
	__m128 tx2 = zero, ty2 = zero, tz2 = zero;

	if (inAnyF)
	{
		__m128 sum_f1 = zero, sum_f2 = zero;
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
			__m128 lf1 = _mm_loadu_ps(pt.lambdaF1);
			__m128 lf2 = _mm_loadu_ps(pt.lambdaF2);
			if (!unit_ratio)
			{
				lf1 = _mm_mul_ps(lf1, ratio);
				lf2 = _mm_mul_ps(lf2, ratio);
				_mm_storeu_ps(pt.lambdaF1, lf1);
				_mm_storeu_ps(pt.lambdaF2, lf2);
			}
			sum_f1 = _mm_add_ps(sum_f1, lf1);
			sum_f2 = _mm_add_ps(sum_f2, lf2);
			tx1 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r1xT1_x), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r1xT2_x), tx1));
			ty1 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r1xT1_y), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r1xT2_y), ty1));
			tz1 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r1xT1_z), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r1xT2_z), tz1));
			tx2 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r2xT1_x), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r2xT2_x), tx2));
			ty2 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r2xT1_y), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r2xT2_y), ty2));
			tz2 = PlayForgeSseFma(lf1, _mm_loadu_ps(pt.r2xT1_z), PlayForgeSseFma(lf2, _mm_loadu_ps(pt.r2xT2_z), tz2));
		}
		const __m128 lix = PlayForgeSseFma(_mm_loadu_ps(ioBatch.t1x), sum_f1, _mm_mul_ps(_mm_loadu_ps(ioBatch.t2x), sum_f2));
		const __m128 liy = PlayForgeSseFma(_mm_loadu_ps(ioBatch.t1y), sum_f1, _mm_mul_ps(_mm_loadu_ps(ioBatch.t2y), sum_f2));
		const __m128 liz = PlayForgeSseFma(_mm_loadu_ps(ioBatch.t1z), sum_f1, _mm_mul_ps(_mm_loadu_ps(ioBatch.t2z), sum_f2));
		v1x = PlayForgeSseFnma(invM1, lix, v1x);
		v1y = PlayForgeSseFnma(invM1, liy, v1y);
		v1z = PlayForgeSseFnma(invM1, liz, v1z);
		v2x = PlayForgeSseFma(invM2, lix, v2x);
		v2y = PlayForgeSseFma(invM2, liy, v2y);
		v2z = PlayForgeSseFma(invM2, liz, v2z);
	}
	if (inAnyN)
	{
		__m128 sum_ln = zero;
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
			__m128 ln = _mm_loadu_ps(pt.lambdaN);
			if (!unit_ratio)
			{
				ln = _mm_mul_ps(ln, ratio);
				_mm_storeu_ps(pt.lambdaN, ln);
			}
			sum_ln = _mm_add_ps(sum_ln, ln);
			tx1 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r1xN_x), tx1);
			ty1 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r1xN_y), ty1);
			tz1 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r1xN_z), tz1);
			tx2 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r2xN_x), tx2);
			ty2 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r2xN_y), ty2);
			tz2 = PlayForgeSseFma(ln, _mm_loadu_ps(pt.r2xN_z), tz2);
		}
		const __m128 nx = _mm_loadu_ps(ioBatch.nx);
		const __m128 ny = _mm_loadu_ps(ioBatch.ny);
		const __m128 nz = _mm_loadu_ps(ioBatch.nz);
		const __m128 ln_m1 = _mm_mul_ps(sum_ln, invM1);
		const __m128 ln_m2 = _mm_mul_ps(sum_ln, invM2);
		v1x = PlayForgeSseFnma(ln_m1, nx, v1x);
		v1y = PlayForgeSseFnma(ln_m1, ny, v1y);
		v1z = PlayForgeSseFnma(ln_m1, nz, v1z);
		v2x = PlayForgeSseFma(ln_m2, nx, v2x);
		v2y = PlayForgeSseFma(ln_m2, ny, v2y);
		v2z = PlayForgeSseFma(ln_m2, nz, v2z);
	}
	w1x = PlayForgeSseFnma(invI1, tx1, w1x);
	w1y = PlayForgeSseFnma(invI1, ty1, w1y);
	w1z = PlayForgeSseFnma(invI1, tz1, w1z);
	w2x = PlayForgeSseFma(invI2, tx2, w2x);
	w2y = PlayForgeSseFma(invI2, ty2, w2y);
	w2z = PlayForgeSseFma(invI2, tz2, w2z);

	PlayForgeScatter4Bodies(ioBodies, ioBatch.bodyIdx1, ioBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter4Bodies(ioBodies, ioBatch.bodyIdx2, ioBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	PlayForgeSimdPoint4IsoFp32 *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	const uint32 np = ioBatch.numPoints;
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;
	if (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0)
		return;

	const __m128i abs_mask = _mm_set1_epi32(0x7FFFFFFF);
	__m128i any_n_i = _mm_setzero_si128();
	__m128i any_f_i = _mm_setzero_si128();
	for (uint32 i = 0; i < np; ++i)
	{
		const PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
		any_n_i = _mm_or_si128(any_n_i, _mm_and_si128(_mm_castps_si128(_mm_loadu_ps(pt.lambdaN)), abs_mask));
		if (ioBatch.hasFriction)
		{
			any_f_i = _mm_or_si128(any_f_i, _mm_and_si128(_mm_castps_si128(_mm_loadu_ps(pt.lambdaF1)), abs_mask));
			any_f_i = _mm_or_si128(any_f_i, _mm_and_si128(_mm_castps_si128(_mm_loadu_ps(pt.lambdaF2)), abs_mask));
		}
	}
	const bool any_n = (_mm_movemask_epi8(_mm_cmpeq_epi32(any_n_i, _mm_setzero_si128())) != 0xFFFF);
	const bool any_f = ioBatch.hasFriction && (_mm_movemask_epi8(_mm_cmpeq_epi32(any_f_i, _mm_setzero_si128())) != 0xFFFF);
	PlayForgeWarmStartSimdBatch4IsoCore(ioBatch, ioPts, ioBodies, inWarmStartRatio, any_n, any_f);
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch4Gen(
	const PlayForgeSimdBatch4Gen &inBatch,
	PlayForgeSimdPoint4Gen *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	const __m128 ratio = _mm_set1_ps(inWarmStartRatio);
	const __m128 nx = _mm_loadu_ps(inBatch.nx);
	const __m128 ny = _mm_loadu_ps(inBatch.ny);
	const __m128 nz = _mm_loadu_ps(inBatch.nz);
	const __m128 t1x = _mm_loadu_ps(inBatch.t1x);
	const __m128 t1y = _mm_loadu_ps(inBatch.t1y);
	const __m128 t1z = _mm_loadu_ps(inBatch.t1z);
	const __m128 t2x = _mm_loadu_ps(inBatch.t2x);
	const __m128 t2y = _mm_loadu_ps(inBatch.t2y);
	const __m128 t2z = _mm_loadu_ps(inBatch.t2z);
	const __m128 invM1 = _mm_loadu_ps(inBatch.invM1);
	const __m128 invI1S = _mm_loadu_ps(inBatch.invI1Scale);
	const uint32 np = inBatch.numPoints;

	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return;
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4Gen &pt = ioPts[i];
			if (inBatch.hasFriction)
			{
				const __m128 lf1 = _mm_mul_ps(_mm_loadu_ps(pt.lambdaF1), ratio);
				const __m128 lf2 = _mm_mul_ps(_mm_loadu_ps(pt.lambdaF2), ratio);
				_mm_storeu_ps(pt.lambdaF1, lf1);
				_mm_storeu_ps(pt.lambdaF2, lf2);

				const __m128 lix = PlayForgeSseFma(t1x, lf1, _mm_mul_ps(t2x, lf2));
				const __m128 liy = PlayForgeSseFma(t1y, lf1, _mm_mul_ps(t2y, lf2));
				const __m128 liz = PlayForgeSseFma(t1z, lf1, _mm_mul_ps(t2z, lf2));
				v1x = PlayForgeSseFnma(invM1, lix, v1x);
				v1y = PlayForgeSseFnma(invM1, liy, v1y);
				v1z = PlayForgeSseFnma(invM1, liz, v1z);

				const __m128 s1_f1 = _mm_mul_ps(lf1, invI1S);
				const __m128 s1_f2 = _mm_mul_ps(lf2, invI1S);
				w1x = PlayForgeSseFnma(s1_f1, _mm_loadu_ps(pt.invI1_r1xT1_x), PlayForgeSseFnma(s1_f2, _mm_loadu_ps(pt.invI1_r1xT2_x), w1x));
				w1y = PlayForgeSseFnma(s1_f1, _mm_loadu_ps(pt.invI1_r1xT1_y), PlayForgeSseFnma(s1_f2, _mm_loadu_ps(pt.invI1_r1xT2_y), w1y));
				w1z = PlayForgeSseFnma(s1_f1, _mm_loadu_ps(pt.invI1_r1xT1_z), PlayForgeSseFnma(s1_f2, _mm_loadu_ps(pt.invI1_r1xT2_z), w1z));
			}
			const __m128 ln = _mm_mul_ps(_mm_loadu_ps(pt.lambdaN), ratio);
			_mm_storeu_ps(pt.lambdaN, ln);
			const __m128 ln_m1 = _mm_mul_ps(ln, invM1);
			v1x = PlayForgeSseFnma(ln_m1, nx, v1x);
			v1y = PlayForgeSseFnma(ln_m1, ny, v1y);
			v1z = PlayForgeSseFnma(ln_m1, nz, v1z);
			const __m128 s1_n = _mm_mul_ps(ln, invI1S);
			w1x = PlayForgeSseFnma(s1_n, _mm_loadu_ps(pt.invI1_r1xN_x), w1x);
			w1y = PlayForgeSseFnma(s1_n, _mm_loadu_ps(pt.invI1_r1xN_y), w1y);
			w1z = PlayForgeSseFnma(s1_n, _mm_loadu_ps(pt.invI1_r1xN_z), w1z);
		}
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		return;
	}

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	__m128 v2x, v2y, v2z, w2x, w2y, w2z;
	const __m128 zero = _mm_setzero_ps();
	if (inBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m128 invM2 = _mm_loadu_ps(inBatch.invM2);
	const __m128 invI2S = _mm_loadu_ps(inBatch.invI2Scale);

	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint4Gen &pt = ioPts[i];
		if (inBatch.hasFriction)
		{
			const __m128 lf1 = _mm_mul_ps(_mm_loadu_ps(pt.lambdaF1), ratio);
			const __m128 lf2 = _mm_mul_ps(_mm_loadu_ps(pt.lambdaF2), ratio);
			_mm_storeu_ps(pt.lambdaF1, lf1);
			_mm_storeu_ps(pt.lambdaF2, lf2);

			const __m128 lix = PlayForgeSseFma(t1x, lf1, _mm_mul_ps(t2x, lf2));
			const __m128 liy = PlayForgeSseFma(t1y, lf1, _mm_mul_ps(t2y, lf2));
			const __m128 liz = PlayForgeSseFma(t1z, lf1, _mm_mul_ps(t2z, lf2));

			v1x = PlayForgeSseFnma(invM1, lix, v1x);
			v1y = PlayForgeSseFnma(invM1, liy, v1y);
			v1z = PlayForgeSseFnma(invM1, liz, v1z);
			v2x = PlayForgeSseFma(invM2, lix, v2x);
			v2y = PlayForgeSseFma(invM2, liy, v2y);
			v2z = PlayForgeSseFma(invM2, liz, v2z);

			const __m128 s1_f1 = _mm_mul_ps(lf1, invI1S);
			const __m128 s1_f2 = _mm_mul_ps(lf2, invI1S);
			w1x = PlayForgeSseFnma(s1_f1, _mm_loadu_ps(pt.invI1_r1xT1_x), PlayForgeSseFnma(s1_f2, _mm_loadu_ps(pt.invI1_r1xT2_x), w1x));
			w1y = PlayForgeSseFnma(s1_f1, _mm_loadu_ps(pt.invI1_r1xT1_y), PlayForgeSseFnma(s1_f2, _mm_loadu_ps(pt.invI1_r1xT2_y), w1y));
			w1z = PlayForgeSseFnma(s1_f1, _mm_loadu_ps(pt.invI1_r1xT1_z), PlayForgeSseFnma(s1_f2, _mm_loadu_ps(pt.invI1_r1xT2_z), w1z));
			const __m128 s2_f1 = _mm_mul_ps(lf1, invI2S);
			const __m128 s2_f2 = _mm_mul_ps(lf2, invI2S);
			w2x = PlayForgeSseFma(s2_f1, _mm_loadu_ps(pt.invI2_r2xT1_x), PlayForgeSseFma(s2_f2, _mm_loadu_ps(pt.invI2_r2xT2_x), w2x));
			w2y = PlayForgeSseFma(s2_f1, _mm_loadu_ps(pt.invI2_r2xT1_y), PlayForgeSseFma(s2_f2, _mm_loadu_ps(pt.invI2_r2xT2_y), w2y));
			w2z = PlayForgeSseFma(s2_f1, _mm_loadu_ps(pt.invI2_r2xT1_z), PlayForgeSseFma(s2_f2, _mm_loadu_ps(pt.invI2_r2xT2_z), w2z));
		}

		const __m128 ln = _mm_mul_ps(_mm_loadu_ps(pt.lambdaN), ratio);
		_mm_storeu_ps(pt.lambdaN, ln);

		const __m128 ln_m1 = _mm_mul_ps(ln, invM1);
		const __m128 ln_m2 = _mm_mul_ps(ln, invM2);
		v1x = PlayForgeSseFnma(ln_m1, nx, v1x);
		v1y = PlayForgeSseFnma(ln_m1, ny, v1y);
		v1z = PlayForgeSseFnma(ln_m1, nz, v1z);
		v2x = PlayForgeSseFma(ln_m2, nx, v2x);
		v2y = PlayForgeSseFma(ln_m2, ny, v2y);
		v2z = PlayForgeSseFma(ln_m2, nz, v2z);

		const __m128 s1_n = _mm_mul_ps(ln, invI1S);
		const __m128 s2_n = _mm_mul_ps(ln, invI2S);
		w1x = PlayForgeSseFnma(s1_n, _mm_loadu_ps(pt.invI1_r1xN_x), w1x);
		w1y = PlayForgeSseFnma(s1_n, _mm_loadu_ps(pt.invI1_r1xN_y), w1y);
		w1z = PlayForgeSseFnma(s1_n, _mm_loadu_ps(pt.invI1_r1xN_z), w1z);
		w2x = PlayForgeSseFma(s2_n, _mm_loadu_ps(pt.invI2_r2xN_x), w2x);
		w2y = PlayForgeSseFma(s2_n, _mm_loadu_ps(pt.invI2_r2xN_y), w2y);
		w2z = PlayForgeSseFma(s2_n, _mm_loadu_ps(pt.invI2_r2xN_z), w2z);
	}

	PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
	PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
}

template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	PlayForgeSimdPoint4IsoFp32 *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u,
	bool inAllowSkip = false)
{
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		const uint32 conv = ioBatch.lastConvStamp;
		uint32 max_st = max(
			max(ioBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp),
			max(ioBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp));
		if (ioBatch.dynMask2 != 0u)
		{
			const uint32 max_st2 = max(
				max(ioBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp),
				max(ioBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp, ioBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp));
			max_st = max(max_st, max_st2);
		}
		if (max_st <= conv)
			return false;
	}

	const PlayForgeSimdBatch4Iso &inBatch = ioBatch;
	const __m128 zero = _mm_setzero_ps();
	const __m128 invM1 = _mm_loadu_ps(inBatch.invM1);
	const __m128 invI1 = _mm_loadu_ps(inBatch.invI1);
	__m128 max_delta = zero;
	const uint32 np = inBatch.numPoints;

	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return false;
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (inBatch.hasFriction)
		{
			const __m128 t1x = _mm_loadu_ps(inBatch.t1x);
			const __m128 t1y = _mm_loadu_ps(inBatch.t1y);
			const __m128 t1z = _mm_loadu_ps(inBatch.t1z);
			const __m128 t2x = _mm_loadu_ps(inBatch.t2x);
			const __m128 t2y = _mm_loadu_ps(inBatch.t2y);
			const __m128 t2z = _mm_loadu_ps(inBatch.t2z);
			const __m128 mu = _mm_loadu_ps(inBatch.mu);
			const __m128 tiny = _mm_set1_ps(1.0e-30f);

			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
				const __m128 r1xT1x = _mm_loadu_ps(pt.r1xT1_x);
				const __m128 r1xT1y = _mm_loadu_ps(pt.r1xT1_y);
				const __m128 r1xT1z = _mm_loadu_ps(pt.r1xT1_z);

				__m128 jv1 = _mm_mul_ps(t1x, v1x);
				jv1 = PlayForgeSseFma(t1y, v1y, jv1);
				jv1 = PlayForgeSseFma(t1z, v1z, jv1);
				jv1 = PlayForgeSseFma(r1xT1x, w1x, jv1);
				jv1 = PlayForgeSseFma(r1xT1y, w1y, jv1);
				jv1 = PlayForgeSseFma(r1xT1z, w1z, jv1);

				const __m128 r1xT2x = _mm_loadu_ps(pt.r1xT2_x);
				const __m128 r1xT2y = _mm_loadu_ps(pt.r1xT2_y);
				const __m128 r1xT2z = _mm_loadu_ps(pt.r1xT2_z);

				__m128 jv2 = _mm_mul_ps(t2x, v1x);
				jv2 = PlayForgeSseFma(t2y, v1y, jv2);
				jv2 = PlayForgeSseFma(t2z, v1z, jv2);
				jv2 = PlayForgeSseFma(r1xT2x, w1x, jv2);
				jv2 = PlayForgeSseFma(r1xT2y, w1y, jv2);
				jv2 = PlayForgeSseFma(r1xT2z, w1z, jv2);

				const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1);
				const __m128 old_l2 = _mm_loadu_ps(pt.lambdaF2);
				__m128 l1 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
				__m128 l2 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);

				const __m128 sq = PlayForgeSseFma(l1, l1, _mm_mul_ps(l2, l2));
				const __m128 max_f = _mm_mul_ps(mu, _mm_loadu_ps(pt.lambdaN));
				const __m128 max_f_sq = _mm_mul_ps(max_f, max_f);
				const __m128 clamp_mask = _mm_cmpgt_ps(sq, max_f_sq);
				if (_mm_movemask_ps(clamp_mask) != 0)
				{
					const __m128 safe_sq = _mm_max_ps(sq, tiny);
					__m128 scale;
					if (inUseEps)
					{
						__m128 r = _mm_rsqrt_ps(safe_sq);
						const __m128 half_xr = _mm_mul_ps(_mm_mul_ps(_mm_set1_ps(0.5f), safe_sq), r);
						r = _mm_mul_ps(r, _mm_sub_ps(_mm_set1_ps(1.5f), _mm_mul_ps(half_xr, r)));
						scale = _mm_mul_ps(max_f, r);
					}
					else
					{
						scale = _mm_div_ps(max_f, _mm_sqrt_ps(safe_sq));
					}
					l1 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l1, scale), l1);
					l2 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l2, scale), l2);
				}

				const __m128 d1 = _mm_sub_ps(l1, old_l1);
				const __m128 d2 = _mm_sub_ps(l2, old_l2);
				_mm_storeu_ps(pt.lambdaF1, l1);
				_mm_storeu_ps(pt.lambdaF2, l2);
				max_delta = _mm_max_ps(max_delta, _mm_max_ps(PlayForgeSseAbs(d1), PlayForgeSseAbs(d2)));

				const __m128 lix = PlayForgeSseFma(t1x, d1, _mm_mul_ps(t2x, d2));
				const __m128 liy = PlayForgeSseFma(t1y, d1, _mm_mul_ps(t2y, d2));
				const __m128 liz = PlayForgeSseFma(t1z, d1, _mm_mul_ps(t2z, d2));
				v1x = PlayForgeSseFnma(invM1, lix, v1x);
				v1y = PlayForgeSseFnma(invM1, liy, v1y);
				v1z = PlayForgeSseFnma(invM1, liz, v1z);

				const __m128 s1_d1 = _mm_mul_ps(d1, invI1);
				const __m128 s1_d2 = _mm_mul_ps(d2, invI1);
				w1x = PlayForgeSseFnma(s1_d1, r1xT1x, PlayForgeSseFnma(s1_d2, r1xT2x, w1x));
				w1y = PlayForgeSseFnma(s1_d1, r1xT1y, PlayForgeSseFnma(s1_d2, r1xT2y, w1y));
				w1z = PlayForgeSseFnma(s1_d1, r1xT1z, PlayForgeSseFnma(s1_d2, r1xT2z, w1z));
			}
		}

		const __m128 nx = _mm_loadu_ps(inBatch.nx);
		const __m128 ny = _mm_loadu_ps(inBatch.ny);
		const __m128 nz = _mm_loadu_ps(inBatch.nz);
		const __m128 nm1x = _mm_mul_ps(nx, invM1);
		const __m128 nm1y = _mm_mul_ps(ny, invM1);
		const __m128 nm1z = _mm_mul_ps(nz, invM1);

		const bool zero_bias = (ioBatch.allZeroBias != 0u);
		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
			const __m128 r1xNx = _mm_loadu_ps(pt.r1xN_x);
			const __m128 r1xNy = _mm_loadu_ps(pt.r1xN_y);
			const __m128 r1xNz = _mm_loadu_ps(pt.r1xN_z);

			__m128 jv = _mm_mul_ps(nx, v1x);
			jv = PlayForgeSseFma(ny, v1y, jv);
			jv = PlayForgeSseFma(nz, v1z, jv);
			jv = PlayForgeSseFma(r1xNx, w1x, jv);
			jv = PlayForgeSseFma(r1xNy, w1y, jv);
			jv = PlayForgeSseFma(r1xNz, w1z, jv);

			const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
			const __m128 jv_b = zero_bias ? jv : _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN));
			const __m128 new_l = _mm_max_ps(zero, PlayForgeSseFma(_mm_loadu_ps(pt.effMassN), jv_b, old_l));
			const __m128 dl = _mm_sub_ps(new_l, old_l);
			_mm_storeu_ps(pt.lambdaN, new_l);
			max_delta = _mm_max_ps(max_delta, PlayForgeSseAbs(dl));

			v1x = PlayForgeSseFnma(dl, nm1x, v1x);
			v1y = PlayForgeSseFnma(dl, nm1y, v1y);
			v1z = PlayForgeSseFnma(dl, nm1z, v1z);

			const __m128 s1_dl = _mm_mul_ps(dl, invI1);
			w1x = PlayForgeSseFnma(s1_dl, r1xNx, w1x);
			w1y = PlayForgeSseFnma(s1_dl, r1xNy, w1y);
			w1z = PlayForgeSseFnma(s1_dl, r1xNz, w1z);
		}

		const uint32 chg_mask = uint32(_mm_movemask_ps(_mm_cmpgt_ps(max_delta, zero)));
		if (chg_mask != 0u)
		{
			ioBatch.dirtyLaneMask |= uint8(chg_mask);
			PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		}
		const __m128 dv_scale_s1 = _mm_max_ps(_mm_set1_ps(1.0f), invM1);
		const uint32 sig_mask = inUseEps ? uint32(_mm_movemask_ps(_mm_cmpgt_ps(_mm_mul_ps(max_delta, dv_scale_s1), _mm_set1_ps(1.0e-5f)))) : chg_mask;
		if (inSolveStamp != 0u)
		{
			if (sig_mask != 0u)
			{
				ioBatch.lastConvStamp = 0u;
				const uint32 m1 = sig_mask & uint32(inBatch.dynMask1);
				if (m1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
				if (m1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
			}
			else
			{
				ioBatch.lastConvStamp = inSolveStamp;
			}
		}
		return sig_mask != 0u;
	}

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	__m128 v2x, v2y, v2z, w2x, w2y, w2z;
	if (inBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m128 invM2 = _mm_loadu_ps(inBatch.invM2);
	const __m128 invI2 = _mm_loadu_ps(inBatch.invI2);

	if (inBatch.hasFriction)
	{
		const __m128 t1x = _mm_loadu_ps(inBatch.t1x);
		const __m128 t1y = _mm_loadu_ps(inBatch.t1y);
		const __m128 t1z = _mm_loadu_ps(inBatch.t1z);
		const __m128 t2x = _mm_loadu_ps(inBatch.t2x);
		const __m128 t2y = _mm_loadu_ps(inBatch.t2y);
		const __m128 t2z = _mm_loadu_ps(inBatch.t2z);
		const __m128 mu = _mm_loadu_ps(inBatch.mu);
		const __m128 tiny = _mm_set1_ps(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
			const __m128 dvx = _mm_sub_ps(v1x, v2x);
			const __m128 dvy = _mm_sub_ps(v1y, v2y);
			const __m128 dvz = _mm_sub_ps(v1z, v2z);

			const __m128 r1xT1x = _mm_loadu_ps(pt.r1xT1_x);
			const __m128 r1xT1y = _mm_loadu_ps(pt.r1xT1_y);
			const __m128 r1xT1z = _mm_loadu_ps(pt.r1xT1_z);
			const __m128 r2xT1x = _mm_loadu_ps(pt.r2xT1_x);
			const __m128 r2xT1y = _mm_loadu_ps(pt.r2xT1_y);
			const __m128 r2xT1z = _mm_loadu_ps(pt.r2xT1_z);

			__m128 jv1 = _mm_mul_ps(t1x, dvx);
			jv1 = PlayForgeSseFma(t1y, dvy, jv1);
			jv1 = PlayForgeSseFma(t1z, dvz, jv1);
			jv1 = PlayForgeSseFma(r1xT1x, w1x, jv1);
			jv1 = PlayForgeSseFma(r1xT1y, w1y, jv1);
			jv1 = PlayForgeSseFma(r1xT1z, w1z, jv1);
			jv1 = PlayForgeSseFnma(r2xT1x, w2x, jv1);
			jv1 = PlayForgeSseFnma(r2xT1y, w2y, jv1);
			jv1 = PlayForgeSseFnma(r2xT1z, w2z, jv1);

			const __m128 r1xT2x = _mm_loadu_ps(pt.r1xT2_x);
			const __m128 r1xT2y = _mm_loadu_ps(pt.r1xT2_y);
			const __m128 r1xT2z = _mm_loadu_ps(pt.r1xT2_z);
			const __m128 r2xT2x = _mm_loadu_ps(pt.r2xT2_x);
			const __m128 r2xT2y = _mm_loadu_ps(pt.r2xT2_y);
			const __m128 r2xT2z = _mm_loadu_ps(pt.r2xT2_z);

			__m128 jv2 = _mm_mul_ps(t2x, dvx);
			jv2 = PlayForgeSseFma(t2y, dvy, jv2);
			jv2 = PlayForgeSseFma(t2z, dvz, jv2);
			jv2 = PlayForgeSseFma(r1xT2x, w1x, jv2);
			jv2 = PlayForgeSseFma(r1xT2y, w1y, jv2);
			jv2 = PlayForgeSseFma(r1xT2z, w1z, jv2);
			jv2 = PlayForgeSseFnma(r2xT2x, w2x, jv2);
			jv2 = PlayForgeSseFnma(r2xT2y, w2y, jv2);
			jv2 = PlayForgeSseFnma(r2xT2z, w2z, jv2);

			const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1);
			const __m128 old_l2 = _mm_loadu_ps(pt.lambdaF2);
			__m128 l1 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
			__m128 l2 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);

			const __m128 sq = PlayForgeSseFma(l1, l1, _mm_mul_ps(l2, l2));
			const __m128 max_f = _mm_mul_ps(mu, _mm_loadu_ps(pt.lambdaN));
			const __m128 max_f_sq = _mm_mul_ps(max_f, max_f);
			const __m128 clamp_mask = _mm_cmpgt_ps(sq, max_f_sq);
			if (_mm_movemask_ps(clamp_mask) != 0)
			{
				const __m128 safe_sq = _mm_max_ps(sq, tiny);
				__m128 scale;
				if (inUseEps)
				{
					__m128 r = _mm_rsqrt_ps(safe_sq);
					const __m128 half_xr = _mm_mul_ps(_mm_mul_ps(_mm_set1_ps(0.5f), safe_sq), r);
					r = _mm_mul_ps(r, _mm_sub_ps(_mm_set1_ps(1.5f), _mm_mul_ps(half_xr, r)));
					scale = _mm_mul_ps(max_f, r);
				}
				else
				{
					scale = _mm_div_ps(max_f, _mm_sqrt_ps(safe_sq));
				}
				l1 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l1, scale), l1);
				l2 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l2, scale), l2);
			}

			const __m128 d1 = _mm_sub_ps(l1, old_l1);
			const __m128 d2 = _mm_sub_ps(l2, old_l2);
			_mm_storeu_ps(pt.lambdaF1, l1);
			_mm_storeu_ps(pt.lambdaF2, l2);
			max_delta = _mm_max_ps(max_delta, _mm_max_ps(PlayForgeSseAbs(d1), PlayForgeSseAbs(d2)));

			const __m128 lix = PlayForgeSseFma(t1x, d1, _mm_mul_ps(t2x, d2));
			const __m128 liy = PlayForgeSseFma(t1y, d1, _mm_mul_ps(t2y, d2));
			const __m128 liz = PlayForgeSseFma(t1z, d1, _mm_mul_ps(t2z, d2));

			v1x = PlayForgeSseFnma(invM1, lix, v1x);
			v1y = PlayForgeSseFnma(invM1, liy, v1y);
			v1z = PlayForgeSseFnma(invM1, liz, v1z);
			v2x = PlayForgeSseFma(invM2, lix, v2x);
			v2y = PlayForgeSseFma(invM2, liy, v2y);
			v2z = PlayForgeSseFma(invM2, liz, v2z);

			const __m128 s1_d1 = _mm_mul_ps(d1, invI1);
			const __m128 s1_d2 = _mm_mul_ps(d2, invI1);
			w1x = PlayForgeSseFnma(s1_d1, r1xT1x, PlayForgeSseFnma(s1_d2, r1xT2x, w1x));
			w1y = PlayForgeSseFnma(s1_d1, r1xT1y, PlayForgeSseFnma(s1_d2, r1xT2y, w1y));
			w1z = PlayForgeSseFnma(s1_d1, r1xT1z, PlayForgeSseFnma(s1_d2, r1xT2z, w1z));

			const __m128 s2_d1 = _mm_mul_ps(d1, invI2);
			const __m128 s2_d2 = _mm_mul_ps(d2, invI2);
			w2x = PlayForgeSseFma(s2_d1, r2xT1x, PlayForgeSseFma(s2_d2, r2xT2x, w2x));
			w2y = PlayForgeSseFma(s2_d1, r2xT1y, PlayForgeSseFma(s2_d2, r2xT2y, w2y));
			w2z = PlayForgeSseFma(s2_d1, r2xT1z, PlayForgeSseFma(s2_d2, r2xT2z, w2z));
		}
	}

	const __m128 nx = _mm_loadu_ps(inBatch.nx);
	const __m128 ny = _mm_loadu_ps(inBatch.ny);
	const __m128 nz = _mm_loadu_ps(inBatch.nz);
	const __m128 nm1x = _mm_mul_ps(nx, invM1);
	const __m128 nm1y = _mm_mul_ps(ny, invM1);
	const __m128 nm1z = _mm_mul_ps(nz, invM1);
	const __m128 nm2x = _mm_mul_ps(nx, invM2);
	const __m128 nm2y = _mm_mul_ps(ny, invM2);
	const __m128 nm2z = _mm_mul_ps(nz, invM2);

	const bool zero_bias2 = (ioBatch.allZeroBias != 0u);
	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint4IsoFp32 &pt = ioPts[i];
		const __m128 r1xNx = _mm_loadu_ps(pt.r1xN_x);
		const __m128 r1xNy = _mm_loadu_ps(pt.r1xN_y);
		const __m128 r1xNz = _mm_loadu_ps(pt.r1xN_z);
		const __m128 r2xNx = _mm_loadu_ps(pt.r2xN_x);
		const __m128 r2xNy = _mm_loadu_ps(pt.r2xN_y);
		const __m128 r2xNz = _mm_loadu_ps(pt.r2xN_z);

		__m128 jv = _mm_mul_ps(nx, _mm_sub_ps(v1x, v2x));
		jv = PlayForgeSseFma(ny, _mm_sub_ps(v1y, v2y), jv);
		jv = PlayForgeSseFma(nz, _mm_sub_ps(v1z, v2z), jv);
		jv = PlayForgeSseFma(r1xNx, w1x, jv);
		jv = PlayForgeSseFma(r1xNy, w1y, jv);
		jv = PlayForgeSseFma(r1xNz, w1z, jv);
		jv = PlayForgeSseFnma(r2xNx, w2x, jv);
		jv = PlayForgeSseFnma(r2xNy, w2y, jv);
		jv = PlayForgeSseFnma(r2xNz, w2z, jv);

		const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
		const __m128 jv_b = zero_bias2 ? jv : _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN));
		const __m128 new_l = _mm_max_ps(zero, PlayForgeSseFma(_mm_loadu_ps(pt.effMassN), jv_b, old_l));
		const __m128 dl = _mm_sub_ps(new_l, old_l);
		_mm_storeu_ps(pt.lambdaN, new_l);
		max_delta = _mm_max_ps(max_delta, PlayForgeSseAbs(dl));

		v1x = PlayForgeSseFnma(dl, nm1x, v1x);
		v1y = PlayForgeSseFnma(dl, nm1y, v1y);
		v1z = PlayForgeSseFnma(dl, nm1z, v1z);
		v2x = PlayForgeSseFma(dl, nm2x, v2x);
		v2y = PlayForgeSseFma(dl, nm2y, v2y);
		v2z = PlayForgeSseFma(dl, nm2z, v2z);

		const __m128 s1_dl = _mm_mul_ps(dl, invI1);
		const __m128 s2_dl = _mm_mul_ps(dl, invI2);
		w1x = PlayForgeSseFnma(s1_dl, r1xNx, w1x);
		w1y = PlayForgeSseFnma(s1_dl, r1xNy, w1y);
		w1z = PlayForgeSseFnma(s1_dl, r1xNz, w1z);
		w2x = PlayForgeSseFma(s2_dl, r2xNx, w2x);
		w2y = PlayForgeSseFma(s2_dl, r2xNy, w2y);
		w2z = PlayForgeSseFma(s2_dl, r2xNz, w2z);
	}

	const uint32 chg_mask = uint32(_mm_movemask_ps(_mm_cmpgt_ps(max_delta, zero)));
	if (chg_mask != 0u)
	{
		ioBatch.dirtyLaneMask |= uint8(chg_mask);
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	const __m128 dv_scale_s12 = _mm_max_ps(_mm_set1_ps(1.0f), _mm_add_ps(invM1, invM2));
	const uint32 sig_mask = inUseEps ? uint32(_mm_movemask_ps(_mm_cmpgt_ps(_mm_mul_ps(max_delta, dv_scale_s12), _mm_set1_ps(1.0e-5f)))) : chg_mask;
	if (inSolveStamp != 0u)
	{
		if (sig_mask != 0u)
		{
			ioBatch.lastConvStamp = 0u;
			const uint32 m1 = sig_mask & uint32(inBatch.dynMask1);
			if (m1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
			if (m1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
			const uint32 m2 = sig_mask & uint32(inBatch.dynMask2);
			if (m2 & 0x01u) ioBodies[inBatch.bodyIdx2[0]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x02u) ioBodies[inBatch.bodyIdx2[1]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x04u) ioBodies[inBatch.bodyIdx2[2]].mLastActiveStamp = inSolveStamp;
			if (m2 & 0x08u) ioBodies[inBatch.bodyIdx2[3]].mLastActiveStamp = inSolveStamp;
		}
		else
		{
			ioBatch.lastConvStamp = inSolveStamp;
		}
	}
	return sig_mask != 0u;
}

template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch4Gen(
	const PlayForgeSimdBatch4Gen &inBatch,
	PlayForgeSimdPoint4Gen *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u)
{
	const __m128 zero = _mm_setzero_ps();
	const __m128 invM1 = _mm_loadu_ps(inBatch.invM1);
	const __m128 invI1S = _mm_loadu_ps(inBatch.invI1Scale);
	__m128 max_delta = zero;
	const uint32 np = inBatch.numPoints;

	if (inBatch.dynMask2 == 0)
	{
		if (inBatch.dynMask1 == 0)
			return false;
		__m128 v1x, v1y, v1z, w1x, w1y, w1z;
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);

		if (inBatch.hasFriction)
		{
			const __m128 t1x = _mm_loadu_ps(inBatch.t1x);
			const __m128 t1y = _mm_loadu_ps(inBatch.t1y);
			const __m128 t1z = _mm_loadu_ps(inBatch.t1z);
			const __m128 t2x = _mm_loadu_ps(inBatch.t2x);
			const __m128 t2y = _mm_loadu_ps(inBatch.t2y);
			const __m128 t2z = _mm_loadu_ps(inBatch.t2z);
			const __m128 mu = _mm_loadu_ps(inBatch.mu);
			const __m128 tiny = _mm_set1_ps(1.0e-30f);

			for (uint32 i = 0; i < np; ++i)
			{
				PlayForgeSimdPoint4Gen &pt = ioPts[i];
				__m128 jv1 = _mm_mul_ps(t1x, v1x);
				jv1 = PlayForgeSseFma(t1y, v1y, jv1);
				jv1 = PlayForgeSseFma(t1z, v1z, jv1);
				jv1 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT1_x), w1x, jv1);
				jv1 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT1_y), w1y, jv1);
				jv1 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT1_z), w1z, jv1);

				__m128 jv2 = _mm_mul_ps(t2x, v1x);
				jv2 = PlayForgeSseFma(t2y, v1y, jv2);
				jv2 = PlayForgeSseFma(t2z, v1z, jv2);
				jv2 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT2_x), w1x, jv2);
				jv2 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT2_y), w1y, jv2);
				jv2 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT2_z), w1z, jv2);

				const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1);
				const __m128 old_l2 = _mm_loadu_ps(pt.lambdaF2);
				__m128 l1 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
				__m128 l2 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);

				const __m128 sq = PlayForgeSseFma(l1, l1, _mm_mul_ps(l2, l2));
				const __m128 max_f = _mm_mul_ps(mu, _mm_loadu_ps(pt.lambdaN));
				const __m128 max_f_sq = _mm_mul_ps(max_f, max_f);
				const __m128 clamp_mask = _mm_cmpgt_ps(sq, max_f_sq);
				if (_mm_movemask_ps(clamp_mask) != 0)
				{
					const __m128 safe_sq = _mm_max_ps(sq, tiny);
					__m128 scale;
					if (inUseEps)
					{
						__m128 r = _mm_rsqrt_ps(safe_sq);
						const __m128 half_xr = _mm_mul_ps(_mm_mul_ps(_mm_set1_ps(0.5f), safe_sq), r);
						r = _mm_mul_ps(r, _mm_sub_ps(_mm_set1_ps(1.5f), _mm_mul_ps(half_xr, r)));
						scale = _mm_mul_ps(max_f, r);
					}
					else
					{
						scale = _mm_div_ps(max_f, _mm_sqrt_ps(safe_sq));
					}
					l1 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l1, scale), l1);
					l2 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l2, scale), l2);
				}

				const __m128 d1 = _mm_sub_ps(l1, old_l1);
				const __m128 d2 = _mm_sub_ps(l2, old_l2);
				_mm_storeu_ps(pt.lambdaF1, l1);
				_mm_storeu_ps(pt.lambdaF2, l2);
				max_delta = _mm_max_ps(max_delta, _mm_max_ps(PlayForgeSseAbs(d1), PlayForgeSseAbs(d2)));

				const __m128 lix = PlayForgeSseFma(t1x, d1, _mm_mul_ps(t2x, d2));
				const __m128 liy = PlayForgeSseFma(t1y, d1, _mm_mul_ps(t2y, d2));
				const __m128 liz = PlayForgeSseFma(t1z, d1, _mm_mul_ps(t2z, d2));
				v1x = PlayForgeSseFnma(invM1, lix, v1x);
				v1y = PlayForgeSseFnma(invM1, liy, v1y);
				v1z = PlayForgeSseFnma(invM1, liz, v1z);

				const __m128 s1_d1 = _mm_mul_ps(d1, invI1S);
				const __m128 s1_d2 = _mm_mul_ps(d2, invI1S);
				w1x = PlayForgeSseFnma(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_x), PlayForgeSseFnma(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_x), w1x));
				w1y = PlayForgeSseFnma(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_y), PlayForgeSseFnma(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_y), w1y));
				w1z = PlayForgeSseFnma(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_z), PlayForgeSseFnma(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_z), w1z));
			}
		}

		const __m128 nx = _mm_loadu_ps(inBatch.nx);
		const __m128 ny = _mm_loadu_ps(inBatch.ny);
		const __m128 nz = _mm_loadu_ps(inBatch.nz);
		const __m128 nm1x = _mm_mul_ps(nx, invM1);
		const __m128 nm1y = _mm_mul_ps(ny, invM1);
		const __m128 nm1z = _mm_mul_ps(nz, invM1);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4Gen &pt = ioPts[i];
			__m128 jv = _mm_mul_ps(nx, v1x);
			jv = PlayForgeSseFma(ny, v1y, jv);
			jv = PlayForgeSseFma(nz, v1z, jv);
			jv = PlayForgeSseFma(_mm_loadu_ps(pt.r1xN_x), w1x, jv);
			jv = PlayForgeSseFma(_mm_loadu_ps(pt.r1xN_y), w1y, jv);
			jv = PlayForgeSseFma(_mm_loadu_ps(pt.r1xN_z), w1z, jv);

			const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
			const __m128 new_l = _mm_max_ps(zero, PlayForgeSseFma(_mm_loadu_ps(pt.effMassN), _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN)), old_l));
			const __m128 dl = _mm_sub_ps(new_l, old_l);
			_mm_storeu_ps(pt.lambdaN, new_l);
			max_delta = _mm_max_ps(max_delta, PlayForgeSseAbs(dl));

			v1x = PlayForgeSseFnma(dl, nm1x, v1x);
			v1y = PlayForgeSseFnma(dl, nm1y, v1y);
			v1z = PlayForgeSseFnma(dl, nm1z, v1z);

			const __m128 s1_dl = _mm_mul_ps(dl, invI1S);
			w1x = PlayForgeSseFnma(s1_dl, _mm_loadu_ps(pt.invI1_r1xN_x), w1x);
			w1y = PlayForgeSseFnma(s1_dl, _mm_loadu_ps(pt.invI1_r1xN_y), w1y);
			w1z = PlayForgeSseFnma(s1_dl, _mm_loadu_ps(pt.invI1_r1xN_z), w1z);
		}

		const float max_d = PlayForgeSseHMax(max_delta);
		const bool any_changed = (max_d > 0.0f);
		if (any_changed)
			PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		const float max_dv_sg1 = PlayForgeSseHMax(_mm_mul_ps(max_delta, _mm_max_ps(_mm_set1_ps(1.0f), invM1)));
		const bool sig = inUseEps ? (max_dv_sg1 > 1.0e-5f) : any_changed;
		if (inSolveStamp != 0u && sig)
		{
			if (inBatch.dynMask1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
			if (inBatch.dynMask1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
			if (inBatch.dynMask1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
			if (inBatch.dynMask1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
		}
		return sig;
	}

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	__m128 v2x, v2y, v2z, w2x, w2y, w2z;
	if (inBatch.dynMask1 != 0)
		PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	else
		v1x = v1y = v1z = w1x = w1y = w1z = zero;
	PlayForgeGather4Bodies(ioBodies, inBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);

	const __m128 invM2 = _mm_loadu_ps(inBatch.invM2);
	const __m128 invI2S = _mm_loadu_ps(inBatch.invI2Scale);

	if (inBatch.hasFriction)
	{
		const __m128 t1x = _mm_loadu_ps(inBatch.t1x);
		const __m128 t1y = _mm_loadu_ps(inBatch.t1y);
		const __m128 t1z = _mm_loadu_ps(inBatch.t1z);
		const __m128 t2x = _mm_loadu_ps(inBatch.t2x);
		const __m128 t2y = _mm_loadu_ps(inBatch.t2y);
		const __m128 t2z = _mm_loadu_ps(inBatch.t2z);
		const __m128 mu = _mm_loadu_ps(inBatch.mu);
		const __m128 tiny = _mm_set1_ps(1.0e-30f);

		for (uint32 i = 0; i < np; ++i)
		{
			PlayForgeSimdPoint4Gen &pt = ioPts[i];
			const __m128 dvx = _mm_sub_ps(v1x, v2x);
			const __m128 dvy = _mm_sub_ps(v1y, v2y);
			const __m128 dvz = _mm_sub_ps(v1z, v2z);

			__m128 jv1 = _mm_mul_ps(t1x, dvx);
			jv1 = PlayForgeSseFma(t1y, dvy, jv1);
			jv1 = PlayForgeSseFma(t1z, dvz, jv1);
			jv1 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT1_x), w1x, jv1);
			jv1 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT1_y), w1y, jv1);
			jv1 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT1_z), w1z, jv1);
			jv1 = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xT1_x), w2x, jv1);
			jv1 = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xT1_y), w2y, jv1);
			jv1 = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xT1_z), w2z, jv1);

			__m128 jv2 = _mm_mul_ps(t2x, dvx);
			jv2 = PlayForgeSseFma(t2y, dvy, jv2);
			jv2 = PlayForgeSseFma(t2z, dvz, jv2);
			jv2 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT2_x), w1x, jv2);
			jv2 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT2_y), w1y, jv2);
			jv2 = PlayForgeSseFma(_mm_loadu_ps(pt.r1xT2_z), w1z, jv2);
			jv2 = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xT2_x), w2x, jv2);
			jv2 = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xT2_y), w2y, jv2);
			jv2 = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xT2_z), w2z, jv2);

			const __m128 old_l1 = _mm_loadu_ps(pt.lambdaF1);
			const __m128 old_l2 = _mm_loadu_ps(pt.lambdaF2);
			__m128 l1 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF1), jv1, old_l1);
			__m128 l2 = PlayForgeSseFma(_mm_loadu_ps(pt.effMassF2), jv2, old_l2);

			const __m128 sq = PlayForgeSseFma(l1, l1, _mm_mul_ps(l2, l2));
			const __m128 max_f = _mm_mul_ps(mu, _mm_loadu_ps(pt.lambdaN));
			const __m128 max_f_sq = _mm_mul_ps(max_f, max_f);
			const __m128 clamp_mask = _mm_cmpgt_ps(sq, max_f_sq);
			if (_mm_movemask_ps(clamp_mask) != 0)
			{
				const __m128 safe_sq = _mm_max_ps(sq, tiny);
				__m128 scale;
				if (inUseEps)
				{
					__m128 r = _mm_rsqrt_ps(safe_sq);
					const __m128 half_xr = _mm_mul_ps(_mm_mul_ps(_mm_set1_ps(0.5f), safe_sq), r);
					r = _mm_mul_ps(r, _mm_sub_ps(_mm_set1_ps(1.5f), _mm_mul_ps(half_xr, r)));
					scale = _mm_mul_ps(max_f, r);
				}
				else
				{
					scale = _mm_div_ps(max_f, _mm_sqrt_ps(safe_sq));
				}
				l1 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l1, scale), l1);
				l2 = PlayForgeSseSelect(clamp_mask, _mm_mul_ps(l2, scale), l2);
			}

			const __m128 d1 = _mm_sub_ps(l1, old_l1);
			const __m128 d2 = _mm_sub_ps(l2, old_l2);
			_mm_storeu_ps(pt.lambdaF1, l1);
			_mm_storeu_ps(pt.lambdaF2, l2);
			max_delta = _mm_max_ps(max_delta, _mm_max_ps(PlayForgeSseAbs(d1), PlayForgeSseAbs(d2)));

			const __m128 lix = PlayForgeSseFma(t1x, d1, _mm_mul_ps(t2x, d2));
			const __m128 liy = PlayForgeSseFma(t1y, d1, _mm_mul_ps(t2y, d2));
			const __m128 liz = PlayForgeSseFma(t1z, d1, _mm_mul_ps(t2z, d2));

			v1x = PlayForgeSseFnma(invM1, lix, v1x);
			v1y = PlayForgeSseFnma(invM1, liy, v1y);
			v1z = PlayForgeSseFnma(invM1, liz, v1z);
			v2x = PlayForgeSseFma(invM2, lix, v2x);
			v2y = PlayForgeSseFma(invM2, liy, v2y);
			v2z = PlayForgeSseFma(invM2, liz, v2z);

			const __m128 s1_d1 = _mm_mul_ps(d1, invI1S);
			const __m128 s1_d2 = _mm_mul_ps(d2, invI1S);
			w1x = PlayForgeSseFnma(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_x), PlayForgeSseFnma(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_x), w1x));
			w1y = PlayForgeSseFnma(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_y), PlayForgeSseFnma(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_y), w1y));
			w1z = PlayForgeSseFnma(s1_d1, _mm_loadu_ps(pt.invI1_r1xT1_z), PlayForgeSseFnma(s1_d2, _mm_loadu_ps(pt.invI1_r1xT2_z), w1z));
			const __m128 s2_d1 = _mm_mul_ps(d1, invI2S);
			const __m128 s2_d2 = _mm_mul_ps(d2, invI2S);
			w2x = PlayForgeSseFma(s2_d1, _mm_loadu_ps(pt.invI2_r2xT1_x), PlayForgeSseFma(s2_d2, _mm_loadu_ps(pt.invI2_r2xT2_x), w2x));
			w2y = PlayForgeSseFma(s2_d1, _mm_loadu_ps(pt.invI2_r2xT1_y), PlayForgeSseFma(s2_d2, _mm_loadu_ps(pt.invI2_r2xT2_y), w2y));
			w2z = PlayForgeSseFma(s2_d1, _mm_loadu_ps(pt.invI2_r2xT1_z), PlayForgeSseFma(s2_d2, _mm_loadu_ps(pt.invI2_r2xT2_z), w2z));
		}
	}

	const __m128 nx = _mm_loadu_ps(inBatch.nx);
	const __m128 ny = _mm_loadu_ps(inBatch.ny);
	const __m128 nz = _mm_loadu_ps(inBatch.nz);
	const __m128 nm1x = _mm_mul_ps(nx, invM1);
	const __m128 nm1y = _mm_mul_ps(ny, invM1);
	const __m128 nm1z = _mm_mul_ps(nz, invM1);
	const __m128 nm2x = _mm_mul_ps(nx, invM2);
	const __m128 nm2y = _mm_mul_ps(ny, invM2);
	const __m128 nm2z = _mm_mul_ps(nz, invM2);

	for (uint32 i = 0; i < np; ++i)
	{
		PlayForgeSimdPoint4Gen &pt = ioPts[i];
		__m128 jv = _mm_mul_ps(nx, _mm_sub_ps(v1x, v2x));
		jv = PlayForgeSseFma(ny, _mm_sub_ps(v1y, v2y), jv);
		jv = PlayForgeSseFma(nz, _mm_sub_ps(v1z, v2z), jv);
		jv = PlayForgeSseFma(_mm_loadu_ps(pt.r1xN_x), w1x, jv);
		jv = PlayForgeSseFma(_mm_loadu_ps(pt.r1xN_y), w1y, jv);
		jv = PlayForgeSseFma(_mm_loadu_ps(pt.r1xN_z), w1z, jv);
		jv = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xN_x), w2x, jv);
		jv = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xN_y), w2y, jv);
		jv = PlayForgeSseFnma(_mm_loadu_ps(pt.r2xN_z), w2z, jv);

		const __m128 old_l = _mm_loadu_ps(pt.lambdaN);
		const __m128 new_l = _mm_max_ps(zero, PlayForgeSseFma(_mm_loadu_ps(pt.effMassN), _mm_sub_ps(jv, _mm_loadu_ps(pt.biasN)), old_l));
		const __m128 dl = _mm_sub_ps(new_l, old_l);
		_mm_storeu_ps(pt.lambdaN, new_l);
		max_delta = _mm_max_ps(max_delta, PlayForgeSseAbs(dl));

		v1x = PlayForgeSseFnma(dl, nm1x, v1x);
		v1y = PlayForgeSseFnma(dl, nm1y, v1y);
		v1z = PlayForgeSseFnma(dl, nm1z, v1z);
		v2x = PlayForgeSseFma(dl, nm2x, v2x);
		v2y = PlayForgeSseFma(dl, nm2y, v2y);
		v2z = PlayForgeSseFma(dl, nm2z, v2z);

		const __m128 s1_dl = _mm_mul_ps(dl, invI1S);
		const __m128 s2_dl = _mm_mul_ps(dl, invI2S);
		w1x = PlayForgeSseFnma(s1_dl, _mm_loadu_ps(pt.invI1_r1xN_x), w1x);
		w1y = PlayForgeSseFnma(s1_dl, _mm_loadu_ps(pt.invI1_r1xN_y), w1y);
		w1z = PlayForgeSseFnma(s1_dl, _mm_loadu_ps(pt.invI1_r1xN_z), w1z);
		w2x = PlayForgeSseFma(s2_dl, _mm_loadu_ps(pt.invI2_r2xN_x), w2x);
		w2y = PlayForgeSseFma(s2_dl, _mm_loadu_ps(pt.invI2_r2xN_y), w2y);
		w2z = PlayForgeSseFma(s2_dl, _mm_loadu_ps(pt.invI2_r2xN_z), w2z);
	}

	const float max_d = PlayForgeSseHMax(max_delta);
	const bool any_changed = (max_d > 0.0f);
	if (any_changed)
	{
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx1, inBatch.dynMask1, v1x, v1y, v1z, w1x, w1y, w1z);
		PlayForgeScatter4Bodies(ioBodies, inBatch.bodyIdx2, inBatch.dynMask2, v2x, v2y, v2z, w2x, w2y, w2z);
	}

	const float max_dv_sg12 = PlayForgeSseHMax(_mm_mul_ps(max_delta, _mm_max_ps(_mm_set1_ps(1.0f), _mm_add_ps(invM1, invM2))));
	const bool sig = inUseEps ? (max_dv_sg12 > 1.0e-5f) : any_changed;
	if (inSolveStamp != 0u && sig)
	{
		if (inBatch.dynMask1 & 0x01u) ioBodies[inBatch.bodyIdx1[0]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask1 & 0x02u) ioBodies[inBatch.bodyIdx1[1]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask1 & 0x04u) ioBodies[inBatch.bodyIdx1[2]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask1 & 0x08u) ioBodies[inBatch.bodyIdx1[3]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x01u) ioBodies[inBatch.bodyIdx2[0]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x02u) ioBodies[inBatch.bodyIdx2[1]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x04u) ioBodies[inBatch.bodyIdx2[2]].mLastActiveStamp = inSolveStamp;
		if (inBatch.dynMask2 & 0x08u) ioBodies[inBatch.bodyIdx2[3]].mLastActiveStamp = inSolveStamp;
	}
	return sig;
}

using PlayForgeSimdPointIso = PlayForgeSimdPoint4Iso;
using PlayForgeSimdBatchIso = PlayForgeSimdBatch4Iso;
using PlayForgeSimdPointGen = PlayForgeSimdPoint4Gen;
using PlayForgeSimdBatchGen = PlayForgeSimdBatch4Gen;
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
using PlayForgeSimdPointIsoFp32 = PlayForgeSimdPoint4IsoFp32;
using PlayForgeSimdPointGenFp32 = PlayForgeSimdPoint4Gen;
#endif

#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch4IsoCore(
	PlayForgeSimdBatch4Iso &ioBatch,
	PlayForgeSimdPoint4Iso *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio,
	bool inAnyN,
	bool inAnyF)
{
	PlayForgeAvx2WarmStartIso4Fp16(
		reinterpret_cast<PlayForgeAvx2Batch4Iso &>(ioBatch),
		reinterpret_cast<PlayForgeAvx2Point4IsoFp16 *>(ioPts),
		reinterpret_cast<PlayForgeAvx2SolverBody *>(ioBodies),
		inWarmStartRatio, inAnyN, inAnyF);
}

template <class SolverBodyT>
JPH_INLINE void PlayForgeWarmStartSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	PlayForgeSimdPoint4Iso *ioPts,
	SolverBodyT *ioBodies,
	float inWarmStartRatio)
{
	const uint32 np = ioBatch.numPoints;
	ioBatch.lastConvStamp = 0u;
	ioBatch.dirtyLaneMask = 0u;
	if (ioBatch.dynMask2 == 0 && ioBatch.dynMask1 == 0)
		return;
	const __m128i abs_mask = _mm_set1_epi32(0x7FFFFFFF);
	__m128i any_n_i = _mm_setzero_si128();
	__m128i any_f_i = _mm_setzero_si128();
	for (uint32 i = 0; i < np; ++i)
	{
		const PlayForgeSimdPoint4Iso &pt = ioPts[i];
		any_n_i = _mm_or_si128(any_n_i, _mm_and_si128(_mm_castps_si128(_mm_loadu_ps(pt.lambdaN)), abs_mask));
		if (ioBatch.hasFriction)
		{
			any_f_i = _mm_or_si128(any_f_i, _mm_and_si128(_mm_castps_si128(_mm_loadu_ps(pt.lambdaF1)), abs_mask));
			any_f_i = _mm_or_si128(any_f_i, _mm_and_si128(_mm_castps_si128(_mm_loadu_ps(pt.lambdaF2)), abs_mask));
		}
	}
	const bool any_n = (_mm_movemask_epi8(_mm_cmpeq_epi32(any_n_i, _mm_setzero_si128())) != 0xFFFF);
	const bool any_f = ioBatch.hasFriction && (_mm_movemask_epi8(_mm_cmpeq_epi32(any_f_i, _mm_setzero_si128())) != 0xFFFF);
	PlayForgeWarmStartSimdBatch4IsoCore(ioBatch, ioPts, ioBodies, inWarmStartRatio, any_n, any_f);
}

template <class SolverBodyT>
JPH_INLINE bool PlayForgeSolveSimdBatch4Iso(
	PlayForgeSimdBatch4Iso &ioBatch,
	PlayForgeSimdPoint4Iso *ioPts,
	SolverBodyT *ioBodies,
	bool inUseEps,
	uint32 inSolveStamp = 0u,
	bool inAllowSkip = false)
{
	return PlayForgeAvx2SolveIsoRangeFp16(
		reinterpret_cast<PlayForgeAvx2Batch4Iso *>(&ioBatch),
		reinterpret_cast<PlayForgeAvx2Point4IsoFp16 *>(ioPts - ioBatch.firstPoint),
		0u, 1u, false,
		reinterpret_cast<PlayForgeAvx2SolverBody *>(ioBodies),
		inUseEps, inSolveStamp, inAllowSkip, false, nullptr, nullptr);
}

template <class SolverBodyT>
JPH_INLINE bool PlayForgeTrySkipDeferredSimdBatchIso(
	PlayForgeSimdBatch4Iso &ioBatch,
	const SolverBodyT *inBodies,
	bool inUseEps,
	uint32 inSolveStamp,
	bool inAllowSkip)
{
	if (inAllowSkip && ioBatch.lastConvStamp != 0u)
	{
		const uint32 conv = ioBatch.lastConvStamp;
		uint32 max_st = max(
			max(inBodies[ioBatch.bodyIdx1[0]].mLastActiveStamp, inBodies[ioBatch.bodyIdx1[1]].mLastActiveStamp),
			max(inBodies[ioBatch.bodyIdx1[2]].mLastActiveStamp, inBodies[ioBatch.bodyIdx1[3]].mLastActiveStamp));
		if (ioBatch.dynMask2 != 0u)
		{
			const uint32 max_st2 = max(
				max(inBodies[ioBatch.bodyIdx2[0]].mLastActiveStamp, inBodies[ioBatch.bodyIdx2[1]].mLastActiveStamp),
				max(inBodies[ioBatch.bodyIdx2[2]].mLastActiveStamp, inBodies[ioBatch.bodyIdx2[3]].mLastActiveStamp));
			max_st = max(max_st, max_st2);
		}
		if (max_st <= conv)
			return true;
	}
	if (!inUseEps)
		return false;

	__m128 v1x, v1y, v1z, w1x, w1y, w1z;
	PlayForgeGather4Bodies(inBodies, ioBatch.bodyIdx1, v1x, v1y, v1z, w1x, w1y, w1z);
	const __m128 invM1 = _mm_loadu_ps(ioBatch.invM1);
	const __m128 invI1 = _mm_loadu_ps(ioBatch.invI1);
	bool can_skip = false;
	if (ioBatch.dynMask2 != 0u)
	{
		__m128 v2x, v2y, v2z, w2x, w2y, w2z;
		PlayForgeGather4Bodies(inBodies, ioBatch.bodyIdx2, v2x, v2y, v2z, w2x, w2y, w2z);
		const __m128 invM2 = _mm_loadu_ps(ioBatch.invM2);
		const __m128 invI2 = _mm_loadu_ps(ioBatch.invI2);
		const __m128 invM_sum = _mm_add_ps(invM1, invM2);
		const __m128 dvx = _mm_sub_ps(v1x, v2x), dvy = _mm_sub_ps(v1y, v2y), dvz = _mm_sub_ps(v1z, v2z);
		const __m128 dv_sq = PlayForgeSseFma(dvx, dvx, PlayForgeSseFma(dvy, dvy, _mm_mul_ps(dvz, dvz)));
		const __m128 w1_sq = PlayForgeSseFma(w1x, w1x, PlayForgeSseFma(w1y, w1y, _mm_mul_ps(w1z, w1z)));
		const __m128 w2_sq = PlayForgeSseFma(w2x, w2x, PlayForgeSseFma(w2y, w2y, _mm_mul_ps(w2z, w2z)));
		const __m128 v_lim_s = _mm_mul_ps(invM_sum, _mm_set1_ps(3.0e-6f));
		const __m128 fail = _mm_or_ps(
			_mm_cmpgt_ps(dv_sq, _mm_mul_ps(v_lim_s, v_lim_s)),
			_mm_or_ps(
				_mm_cmpgt_ps(w1_sq, _mm_mul_ps(_mm_mul_ps(invM_sum, invI1), _mm_set1_ps(3.6e-11f))),
				_mm_cmpgt_ps(w2_sq, _mm_mul_ps(_mm_mul_ps(invM_sum, invI2), _mm_set1_ps(3.6e-11f)))));
		can_skip = (_mm_movemask_ps(fail) == 0);
	}
	else
	{
		const __m128 v_sq = PlayForgeSseFma(v1x, v1x, PlayForgeSseFma(v1y, v1y, _mm_mul_ps(v1z, v1z)));
		const __m128 w_sq = PlayForgeSseFma(w1x, w1x, PlayForgeSseFma(w1y, w1y, _mm_mul_ps(w1z, w1z)));
		const __m128 v_lim_s = _mm_mul_ps(invM1, _mm_set1_ps(3.0e-6f));
		const __m128 fail = _mm_or_ps(
			_mm_cmpgt_ps(v_sq, _mm_mul_ps(v_lim_s, v_lim_s)),
			_mm_cmpgt_ps(w_sq, _mm_mul_ps(_mm_mul_ps(invM1, invI1), _mm_set1_ps(3.6e-11f))));
		can_skip = (_mm_movemask_ps(fail) == 0);
	}
	if (can_skip && inSolveStamp != 0u)
		ioBatch.lastConvStamp = inSolveStamp;
	return can_skip;
}
#endif

template <class SolverBodyT, class PointIsoT>
JPH_INLINE void PlayForgeWarmStartSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PointIsoT *ioPts, SolverBodyT *ioBodies, float inWarmStartRatio)
{
	PlayForgeWarmStartSimdBatch4Iso(ioBatch, ioPts, ioBodies, inWarmStartRatio);
}

template <class SolverBodyT, class PointGenT>
JPH_INLINE void PlayForgeWarmStartSimdBatchGen(const PlayForgeSimdBatchGen &inBatch, PointGenT *ioPts, SolverBodyT *ioBodies, float inWarmStartRatio)
{
	PlayForgeWarmStartSimdBatch4Gen(inBatch, ioPts, ioBodies, inWarmStartRatio);
}

template <class SolverBodyT, class PointIsoT>
JPH_INLINE bool PlayForgeSolveSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PointIsoT *ioPts, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u, bool inAllowSkip = false)
{
	return PlayForgeSolveSimdBatch4Iso(ioBatch, ioPts, ioBodies, inUseEps, inSolveStamp, inAllowSkip);
}

template <class SolverBodyT, class PointGenT>
JPH_INLINE bool PlayForgeSolveSimdBatchGen(const PlayForgeSimdBatchGen &inBatch, PointGenT *ioPts, SolverBodyT *ioBodies, bool inUseEps, uint32 inSolveStamp = 0u)
{
	return PlayForgeSolveSimdBatch4Gen(inBatch, ioPts, ioBodies, inUseEps, inSolveStamp);
}

JPH_NAMESPACE_END

#endif // defined(__AVX2__) || defined(__aarch64__) || defined(JPH_USE_SSE)
