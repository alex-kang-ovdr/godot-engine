// PlayForge Jolt-Forge v7-50 Google Benchmark Microbenchmark Suite
// Measures real C++ / AVX2+FMA+F16C / NarrowPhase / BroadPhase / Raycast / Step kernels.
// ASCII-only source to avoid MSVC CP949 warnings.

#include <benchmark/benchmark.h>

#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/JobSystemSingleThreaded.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyInterface.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseQuery.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/CollisionDispatch.h>
#include <Jolt/Physics/Collision/NarrowPhaseQuery.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/CompoundShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>
#include <Jolt/Physics/Constraints/HingeConstraint.h>
#include <Jolt/Physics/Constraints/PlayForgeAvx2Kernels.h>
#include <Jolt/Physics/Constraints/PlayForgeSimdContactSolver.h>
#include <Jolt/Physics/Constraints/PointConstraint.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

using namespace JPH;

namespace {

constexpr float kPi = 3.141592654f;

uint32_t XorShift32(uint32_t &s) {
	s ^= s << 13;
	s ^= s >> 17;
	s ^= s << 5;
	return s;
}

float RandRange(uint32_t &s, float lo, float hi) {
	const float u = float(XorShift32(s) & 0x00FFFFFFu) * (1.0f / 16777216.0f);
	return lo + (hi - lo) * u;
}

namespace Layers {
	static constexpr ObjectLayer NON_MOVING = 0;
	static constexpr ObjectLayer MOVING = 1;
	static constexpr ObjectLayer NUM_LAYERS = 2;
}

namespace BPLayers {
	static constexpr BroadPhaseLayer NON_MOVING(0);
	static constexpr BroadPhaseLayer MOVING(1);
	static constexpr uint NUM_LAYERS = 2;
}

class BenchBPLayerInterface final : public BroadPhaseLayerInterface {
public:
	BenchBPLayerInterface() {
		mMap[Layers::NON_MOVING] = BPLayers::NON_MOVING;
		mMap[Layers::MOVING] = BPLayers::MOVING;
	}
	uint GetNumBroadPhaseLayers() const override { return BPLayers::NUM_LAYERS; }
	BroadPhaseLayer GetBroadPhaseLayer(ObjectLayer l) const override { return mMap[l]; }
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
	const char *GetBroadPhaseLayerName(BroadPhaseLayer l) const override {
		return l == BPLayers::NON_MOVING ? "NON_MOVING" : "MOVING";
	}
#endif
private:
	BroadPhaseLayer mMap[Layers::NUM_LAYERS];
};

class BenchObjVsBPFilter final : public ObjectVsBroadPhaseLayerFilter {
public:
	bool ShouldCollide(ObjectLayer l1, BroadPhaseLayer l2) const override {
		return l1 == Layers::NON_MOVING ? (l2 == BPLayers::MOVING) : true;
	}
};

class BenchObjPairFilter final : public ObjectLayerPairFilter {
public:
	bool ShouldCollide(ObjectLayer l1, ObjectLayer l2) const override {
		return l1 == Layers::NON_MOVING ? (l2 == Layers::MOVING) : true;
	}
};

class DisableAllGroupFilter final : public GroupFilter {
public:
	bool CanCollide(const CollisionGroup &g1, const CollisionGroup &g2) const override {
		return g1.GetSubGroupID() == 0 && g2.GetSubGroupID() == 0;
	}
};

// ---------------------------------------------------------------------------
// Group 1: PlayForge AVX2+FMA+F16C Contact Solver Kernels
// ---------------------------------------------------------------------------
struct IsoFixtureData {
	std::vector<PlayForgeAvx2SolverBody> bodies;
	std::vector<PlayForgeAvx2Batch4Iso> batches;
	std::vector<PlayForgeAvx2Point4IsoFp16> ptsFp16;
	std::vector<PlayForgeAvx2Point4Iso> ptsFp32;
};

static IsoFixtureData BuildIsoFixture(uint32_t numBatches) {
	IsoFixtureData f;
	const uint32_t numBodies = std::max(64u, numBatches * 8u);
	f.bodies.resize(numBodies);
	f.batches.resize(numBatches);
	f.ptsFp16.resize(numBatches * 4u);
	f.ptsFp32.resize(numBatches * 4u);

	uint32_t rng = 0xCAFEBABEu ^ numBatches;
	for (uint32_t i = 0; i < numBodies; ++i) {
		auto &b = f.bodies[i];
		b.linVel[0] = RandRange(rng, -0.5f, 0.5f);
		b.linVel[1] = RandRange(rng, -0.5f, 0.5f);
		b.linVel[2] = RandRange(rng, -0.5f, 0.5f);
		b.linVel[3] = 0.0f;
		b.angVel[0] = RandRange(rng, -0.3f, 0.3f);
		b.angVel[1] = RandRange(rng, -0.3f, 0.3f);
		b.angVel[2] = RandRange(rng, -0.3f, 0.3f);
		b.angVel[3] = 0.0f;
		b.isoInvI = 1.5f;
		b.maxInvI = 1.5f;
		b.lastActiveStamp = 1u;
	}

	for (uint32_t bi = 0; bi < numBatches; ++bi) {
		auto &bt = f.batches[bi];
		for (int l = 0; l < 4; ++l) {
			// Disjoint bodies across adjacent batch pairs so SolveIso8Fused runs at full width
			bt.bodyIdx1[l] = (bi * 8u + uint32_t(l)) % numBodies;
			bt.bodyIdx2[l] = (bi * 8u + 4u + uint32_t(l)) % numBodies;
			bt.cachedPtBase[l] = nullptr;
			bt.nx[l] = 0.0f; bt.ny[l] = 1.0f; bt.nz[l] = 0.0f;
			bt.t1x[l] = 1.0f; bt.t1y[l] = 0.0f; bt.t1z[l] = 0.0f;
			bt.t2x[l] = 0.0f; bt.t2y[l] = 0.0f; bt.t2z[l] = 1.0f;
			bt.invM1[l] = 1.0f; bt.invM2[l] = 1.0f;
			bt.invI1[l] = 1.5f; bt.invI2[l] = 1.5f;
			bt.mu[l] = 0.6f;
			bt.laneNumPoints[l] = 4u;
		}
		bt.dynMask1 = 0x0Fu;
		bt.dynMask2 = 0x0Fu;
		bt.numPoints = 4u;
		bt.hasFriction = 1u;
		bt.firstPoint = bi * 4u;
		bt.lastConvStamp = 0u;
		bt.dirtyLaneMask = 0x0Fu;
		bt.allZeroBias = 0u;
		bt.allPoseStatic = 0u;
		bt.allNoActiveBias = 0u;

		for (uint32_t p = 0; p < 4u; ++p) {
			auto &pf = f.ptsFp32[bi * 4u + p];
			auto &ph = f.ptsFp16[bi * 4u + p];
			float tmp[4];
			for (int l = 0; l < 4; ++l) {
				pf.effMassN[l] = ph.effMassN[l] = RandRange(rng, 0.4f, 0.9f);
				pf.biasN[l] = ph.biasN[l] = RandRange(rng, 0.01f, 0.08f);
				pf.lambdaN[l] = ph.lambdaN[l] = RandRange(rng, 0.1f, 1.0f);
				pf.effMassF1[l] = ph.effMassF1[l] = RandRange(rng, 0.4f, 0.9f);
				pf.lambdaF1[l] = ph.lambdaF1[l] = RandRange(rng, -0.2f, 0.2f);
				pf.effMassF2[l] = ph.effMassF2[l] = RandRange(rng, 0.4f, 0.9f);
				pf.lambdaF2[l] = ph.lambdaF2[l] = RandRange(rng, -0.2f, 0.2f);
			}
			auto fillArm = [&](float dst32[4], uint16_t dst16[4]) {
				for (int l = 0; l < 4; ++l) {
					tmp[l] = RandRange(rng, -0.5f, 0.5f);
					dst32[l] = tmp[l];
				}
				PlayForgeAvx2Store4F16(tmp, dst16);
			};
			fillArm(pf.r1xN_x, ph.r1xN_x); fillArm(pf.r1xN_y, ph.r1xN_y); fillArm(pf.r1xN_z, ph.r1xN_z);
			fillArm(pf.r2xN_x, ph.r2xN_x); fillArm(pf.r2xN_y, ph.r2xN_y); fillArm(pf.r2xN_z, ph.r2xN_z);
			fillArm(pf.r1xT1_x, ph.r1xT1_x); fillArm(pf.r1xT1_y, ph.r1xT1_y); fillArm(pf.r1xT1_z, ph.r1xT1_z);
			fillArm(pf.r2xT1_x, ph.r2xT1_x); fillArm(pf.r2xT1_y, ph.r2xT1_y); fillArm(pf.r2xT1_z, ph.r2xT1_z);
			fillArm(pf.r1xT2_x, ph.r1xT2_x); fillArm(pf.r1xT2_y, ph.r1xT2_y); fillArm(pf.r1xT2_z, ph.r1xT2_z);
			fillArm(pf.r2xT2_x, ph.r2xT2_x); fillArm(pf.r2xT2_y, ph.r2xT2_y); fillArm(pf.r2xT2_z, ph.r2xT2_z);
		}
	}
	return f;
}

static void BM_Avx2_SolveIsoFp16(benchmark::State &state) {
	const uint32_t numBatches = uint32_t(state.range(0));
	auto f = BuildIsoFixture(numBatches);
	uint32_t stamp = 1;
	for (auto _ : state) {
		bool any = PlayForgeAvx2SolveIsoRangeFp16(
			f.batches.data(), f.ptsFp16.data(), 0u, numBatches,
			true, f.bodies.data(), false, ++stamp, false, true, nullptr, nullptr);
		benchmark::DoNotOptimize(any);
	}
	const double ptsPerIter = double(numBatches) * 16.0; // 4 lanes x 4 points
	state.SetItemsProcessed(int64_t(state.iterations() * ptsPerIter));
	state.SetBytesProcessed(int64_t(state.iterations()) * int64_t(f.ptsFp16.size() * sizeof(PlayForgeAvx2Point4IsoFp16)));
}
BENCHMARK(BM_Avx2_SolveIsoFp16)->Arg(64)->Arg(512)->Arg(4096);

static void BM_Avx2_SolveIsoFp32(benchmark::State &state) {
	const uint32_t numBatches = uint32_t(state.range(0));
	auto f = BuildIsoFixture(numBatches);
	uint32_t stamp = 1;
	for (auto _ : state) {
		bool any = PlayForgeAvx2SolveIsoRange(
			f.batches.data(), f.ptsFp32.data(), 0u, numBatches,
			true, f.bodies.data(), false, ++stamp, false, true);
		benchmark::DoNotOptimize(any);
	}
	const double ptsPerIter = double(numBatches) * 16.0;
	state.SetItemsProcessed(int64_t(state.iterations() * ptsPerIter));
	state.SetBytesProcessed(int64_t(state.iterations()) * int64_t(f.ptsFp32.size() * sizeof(PlayForgeAvx2Point4Iso)));
}
BENCHMARK(BM_Avx2_SolveIsoFp32)->Arg(64)->Arg(512)->Arg(4096);

static void BM_Avx2_SolveGenFp32(benchmark::State &state) {
	const uint32_t numBatches = uint32_t(state.range(0));
	const uint32_t numBodies = std::max(64u, numBatches * 8u);
	std::vector<PlayForgeAvx2SolverBody> bodies(numBodies);
	std::vector<PlayForgeAvx2Batch4Gen> batches(numBatches);
	std::vector<PlayForgeAvx2Point4Gen> pts(numBatches * 4u);
	uint32_t rng = 0x55AA1234u ^ numBatches;
	for (auto &b : bodies) {
		b.linVel[0] = RandRange(rng, -0.5f, 0.5f);
		b.linVel[1] = RandRange(rng, -0.5f, 0.5f);
		b.linVel[2] = RandRange(rng, -0.5f, 0.5f);
		b.linVel[3] = 0.0f;
		b.angVel[0] = RandRange(rng, -0.3f, 0.3f);
		b.angVel[1] = RandRange(rng, -0.3f, 0.3f);
		b.angVel[2] = RandRange(rng, -0.3f, 0.3f);
		b.angVel[3] = 0.0f;
		b.isoInvI = 1.5f;
		b.maxInvI = 2.0f;
		b.lastActiveStamp = 1u;
	}
	for (uint32_t bi = 0; bi < numBatches; ++bi) {
		auto &bt = batches[bi];
		for (int l = 0; l < 4; ++l) {
			bt.bodyIdx1[l] = (bi * 8u + uint32_t(l)) % numBodies;
			bt.bodyIdx2[l] = (bi * 8u + 4u + uint32_t(l)) % numBodies;
			bt.cachedPtBase[l] = nullptr;
			bt.nx[l] = 0.0f; bt.ny[l] = 1.0f; bt.nz[l] = 0.0f;
			bt.t1x[l] = 1.0f; bt.t1y[l] = 0.0f; bt.t1z[l] = 0.0f;
			bt.t2x[l] = 0.0f; bt.t2y[l] = 0.0f; bt.t2z[l] = 1.0f;
			bt.invM1[l] = 1.0f; bt.invM2[l] = 1.0f;
			bt.invI1Scale[l] = 1.5f; bt.invI2Scale[l] = 1.5f;
			bt.mu[l] = 0.6f;
			bt.laneNumPoints[l] = 4u;
		}
		bt.dynMask1 = 0x0Fu;
		bt.dynMask2 = 0x0Fu;
		bt.numPoints = 4u;
		bt.hasFriction = 1u;
		bt.firstPoint = bi * 4u;
		for (uint32_t p = 0; p < 4u; ++p) {
			auto &pt = pts[bi * 4u + p];
			for (int l = 0; l < 4; ++l) {
				pt.effMassN[l] = RandRange(rng, 0.4f, 0.9f);
				pt.biasN[l] = RandRange(rng, 0.01f, 0.08f);
				pt.lambdaN[l] = RandRange(rng, 0.1f, 1.0f);
				pt.effMassF1[l] = RandRange(rng, 0.4f, 0.9f);
				pt.lambdaF1[l] = RandRange(rng, -0.2f, 0.2f);
				pt.effMassF2[l] = RandRange(rng, 0.4f, 0.9f);
				pt.lambdaF2[l] = RandRange(rng, -0.2f, 0.2f);
				pt.r1xN_x[l] = pt.invI1_r1xN_x[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xN_y[l] = pt.invI1_r1xN_y[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xN_z[l] = pt.invI1_r1xN_z[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xN_x[l] = pt.invI2_r2xN_x[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xN_y[l] = pt.invI2_r2xN_y[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xN_z[l] = pt.invI2_r2xN_z[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xT1_x[l] = pt.invI1_r1xT1_x[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xT1_y[l] = pt.invI1_r1xT1_y[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xT1_z[l] = pt.invI1_r1xT1_z[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xT1_x[l] = pt.invI2_r2xT1_x[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xT1_y[l] = pt.invI2_r2xT1_y[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xT1_z[l] = pt.invI2_r2xT1_z[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xT2_x[l] = pt.invI1_r1xT2_x[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xT2_y[l] = pt.invI1_r1xT2_y[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r1xT2_z[l] = pt.invI1_r1xT2_z[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xT2_x[l] = pt.invI2_r2xT2_x[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xT2_y[l] = pt.invI2_r2xT2_y[l] = RandRange(rng, -0.4f, 0.4f);
				pt.r2xT2_z[l] = pt.invI2_r2xT2_z[l] = RandRange(rng, -0.4f, 0.4f);
			}
		}
	}
	uint32_t stamp = 1;
	for (auto _ : state) {
		bool any = PlayForgeAvx2SolveGenRange(
			batches.data(), pts.data(), 0u, numBatches,
			true, bodies.data(), false, ++stamp, true);
		benchmark::DoNotOptimize(any);
	}
	state.SetItemsProcessed(int64_t(state.iterations() * double(numBatches) * 16.0));
	state.SetBytesProcessed(int64_t(state.iterations()) * int64_t(pts.size() * sizeof(PlayForgeAvx2Point4Gen)));
}
BENCHMARK(BM_Avx2_SolveGenFp32)->Arg(64)->Arg(512)->Arg(4096);

static void BM_Avx2_WarmStartIsoFp16(benchmark::State &state) {
	const uint32_t numBatches = uint32_t(state.range(0));
	auto f = BuildIsoFixture(numBatches);
	for (auto _ : state) {
		for (uint32_t bi = 0; bi < numBatches; ++bi) {
			PlayForgeAvx2WarmStartIso4Fp16(
				f.batches[bi], f.ptsFp16.data() + f.batches[bi].firstPoint,
				f.bodies.data(), 1.0f, true, true);
		}
		benchmark::ClobberMemory();
	}
	state.SetItemsProcessed(int64_t(state.iterations() * double(numBatches) * 16.0));
	state.SetBytesProcessed(int64_t(state.iterations()) * int64_t(f.ptsFp16.size() * sizeof(PlayForgeAvx2Point4IsoFp16)));
}
BENCHMARK(BM_Avx2_WarmStartIsoFp16)->Arg(64)->Arg(512)->Arg(4096);

static void BM_Simd_PackIsoArms8_F16C(benchmark::State &state) {
	constexpr uint32_t kN = 1024;
	alignas(16) float src[kN * 8][4];
	alignas(16) uint16 outX[kN][8], outY[kN][8], outZ[kN][8];
	uint32_t rng = 0x11223344u;
	for (uint32_t i = 0; i < kN * 8; ++i) {
		src[i][0] = RandRange(rng, -1.0f, 1.0f);
		src[i][1] = RandRange(rng, -1.0f, 1.0f);
		src[i][2] = RandRange(rng, -1.0f, 1.0f);
		src[i][3] = 0.0f;
	}
	for (auto _ : state) {
		for (uint32_t b = 0; b < kN; ++b) {
			const uint32_t o = b * 8;
			PlayForgePackIsoArms8(
				src[o + 0], src[o + 1], src[o + 2], src[o + 3],
				src[o + 4], src[o + 5], src[o + 6], src[o + 7],
				outX[b], outY[b], outZ[b]);
		}
		benchmark::DoNotOptimize(outX[0][0]);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(kN * 8));
}
BENCHMARK(BM_Simd_PackIsoArms8_F16C);

static void BM_Scalar_PackIsoArms8_F16C(benchmark::State &state) {
	constexpr uint32_t kN = 1024;
	alignas(16) float src[kN * 8][4];
	alignas(16) uint16 outX[kN][8], outY[kN][8], outZ[kN][8];
	uint32_t rng = 0x11223344u;
	for (uint32_t i = 0; i < kN * 8; ++i) {
		src[i][0] = RandRange(rng, -1.0f, 1.0f);
		src[i][1] = RandRange(rng, -1.0f, 1.0f);
		src[i][2] = RandRange(rng, -1.0f, 1.0f);
		src[i][3] = 0.0f;
	}
	for (auto _ : state) {
		for (uint32_t b = 0; b < kN; ++b) {
			const uint32_t o = b * 8;
			for (uint32_t l = 0; l < 8; ++l) {
				outX[b][l] = PlayForgePackIsoArmScalar(src[o + l][0]);
				outY[b][l] = PlayForgePackIsoArmScalar(src[o + l][1]);
				outZ[b][l] = PlayForgePackIsoArmScalar(src[o + l][2]);
			}
		}
		benchmark::DoNotOptimize(outX[0][0]);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(kN * 8));
}
BENCHMARK(BM_Scalar_PackIsoArms8_F16C);

// ---------------------------------------------------------------------------
// Group 2: ConvexHull AVX2 vs Scalar & Jolt NarrowPhase
// ---------------------------------------------------------------------------
struct HullSoA {
	std::vector<float> x, y, z;
	uint32_t count = 0;
};

static HullSoA MakeHullSoA(uint32_t n) {
	HullSoA h;
	h.count = (n + 7u) & ~7u;
	h.x.resize(h.count);
	h.y.resize(h.count);
	h.z.resize(h.count);
	uint32_t rng = 0x77771234u ^ n;
	for (uint32_t i = 0; i < h.count; ++i) {
		float vx = RandRange(rng, -1.0f, 1.0f);
		float vy = RandRange(rng, -1.0f, 1.0f);
		float vz = RandRange(rng, -1.0f, 1.0f);
		float inv = 1.0f / std::sqrt(vx * vx + vy * vy + vz * vz + 1e-12f);
		h.x[i] = vx * inv;
		h.y[i] = vy * inv;
		h.z[i] = vz * inv;
	}
	return h;
}

static void BM_ConvexHull_Support_AVX2(benchmark::State &state) {
	auto h = MakeHullSoA(uint32_t(state.range(0)));
	float out[3];
	uint32_t idx = 0;
	const float dirs[4][3] = {
		{ 0.577f, 0.577f, 0.577f },
		{ -0.707f, 0.707f, 0.0f },
		{ 0.267f, -0.535f, 0.802f },
		{ -0.408f, -0.408f, -0.816f },
	};
	for (auto _ : state) {
		const float *d = dirs[idx++ & 3u];
		PlayForgeAvx2ConvexHullSupportSoA(h.x.data(), h.y.data(), h.z.data(), h.count, d[0], d[1], d[2], out);
		benchmark::DoNotOptimize(out[0]);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(h.count));
}
BENCHMARK(BM_ConvexHull_Support_AVX2)->Arg(16)->Arg(32)->Arg(64)->Arg(128);

static void BM_ConvexHull_Support_Scalar(benchmark::State &state) {
	auto h = MakeHullSoA(uint32_t(state.range(0)));
	uint32_t idx = 0;
	const float dirs[4][3] = {
		{ 0.577f, 0.577f, 0.577f },
		{ -0.707f, 0.707f, 0.0f },
		{ 0.267f, -0.535f, 0.802f },
		{ -0.408f, -0.408f, -0.816f },
	};
	for (auto _ : state) {
		const float *d = dirs[idx++ & 3u];
		float best = -1e30f;
		uint32_t bi = 0;
		for (uint32_t i = 0; i < h.count; ++i) {
			float dot = h.x[i] * d[0] + h.y[i] * d[1] + h.z[i] * d[2];
			if (dot > best) { best = dot; bi = i; }
		}
		float out = h.x[bi] + h.y[bi] + h.z[bi];
		benchmark::DoNotOptimize(out);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(h.count));
}
BENCHMARK(BM_ConvexHull_Support_Scalar)->Arg(16)->Arg(32)->Arg(64)->Arg(128);

static void BM_ConvexHull_MaxDot_AVX2(benchmark::State &state) {
	auto h = MakeHullSoA(uint32_t(state.range(0)));
	uint32_t idx = 0;
	const float dirs[4][3] = {
		{ 0.577f, 0.577f, 0.577f },
		{ -0.707f, 0.707f, 0.0f },
		{ 0.267f, -0.535f, 0.802f },
		{ -0.408f, -0.408f, -0.816f },
	};
	for (auto _ : state) {
		const float *d = dirs[idx++ & 3u];
		float m = PlayForgeAvx2ConvexHullMaxDotSoA(h.x.data(), h.y.data(), h.z.data(), h.count, d[0], d[1], d[2]);
		benchmark::DoNotOptimize(m);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(h.count));
}
BENCHMARK(BM_ConvexHull_MaxDot_AVX2)->Arg(16)->Arg(32)->Arg(64)->Arg(128);

static void BM_ConvexHull_MaxDot_Scalar(benchmark::State &state) {
	auto h = MakeHullSoA(uint32_t(state.range(0)));
	uint32_t idx = 0;
	const float dirs[4][3] = {
		{ 0.577f, 0.577f, 0.577f },
		{ -0.707f, 0.707f, 0.0f },
		{ 0.267f, -0.535f, 0.802f },
		{ -0.408f, -0.408f, -0.816f },
	};
	for (auto _ : state) {
		const float *d = dirs[idx++ & 3u];
		float best = -1e30f;
		for (uint32_t i = 0; i < h.count; ++i) {
			float dot = h.x[i] * d[0] + h.y[i] * d[1] + h.z[i] * d[2];
			if (dot > best) best = dot;
		}
		benchmark::DoNotOptimize(best);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(h.count));
}
BENCHMARK(BM_ConvexHull_MaxDot_Scalar)->Arg(16)->Arg(32)->Arg(64)->Arg(128);

static void BM_ConvexHull_TriOutsidePlanes_AVX2(benchmark::State &state) {
	const uint32_t n = (uint32_t(state.range(0)) + 7u) & ~7u;
	auto h = MakeHullSoA(n);
	std::vector<float> c(n, -1.0f);
	const float v0[3] = { 0.2f, 0.2f, 0.2f };
	const float v1[3] = { 0.5f, 0.1f, 0.2f };
	const float v2[3] = { 0.2f, 0.6f, 0.1f };
	for (auto _ : state) {
		bool out = PlayForgeAvx2TriangleOutsideHullPlanesSoA(
			h.x.data(), h.y.data(), h.z.data(), c.data(), n, v0, v1, v2, 0.02f);
		benchmark::DoNotOptimize(out);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(n));
}
BENCHMARK(BM_ConvexHull_TriOutsidePlanes_AVX2)->Arg(12)->Arg(32)->Arg(64);

static void BM_Jolt_NarrowPhase_BoxVsBox(benchmark::State &state) {
	RefConst<Shape> boxA = new BoxShape(Vec3(0.5f, 0.5f, 0.5f));
	RefConst<Shape> boxB = new BoxShape(Vec3(0.5f, 0.5f, 0.5f));
	Mat44 tA = Mat44::sTranslation(Vec3(0.0f, 0.0f, 0.0f));
	Mat44 tB = Mat44::sRotationTranslation(Quat::sRotation(Vec3(0.3f, 0.8f, 0.5f).Normalized(), 0.25f), Vec3(0.05f, 0.92f, 0.02f));
	CollideShapeSettings settings;
	SubShapeIDCreator id1, id2;
	AllHitCollisionCollector<CollideShapeCollector> collector;
	for (auto _ : state) {
		collector.Reset();
		CollisionDispatch::sCollideShapeVsShape(
			boxA, boxB, Vec3::sReplicate(1.0f), Vec3::sReplicate(1.0f),
			tA, tB, id1, id2, settings, collector);
		benchmark::DoNotOptimize(collector.mHits.size());
	}
}
BENCHMARK(BM_Jolt_NarrowPhase_BoxVsBox);

static RefConst<Shape> MakeRandomConvexShape(uint32_t seed, int count) {
	uint32_t rng = seed;
	std::vector<Vec3> pts(count);
	for (int i = 0; i < count; ++i) {
		float x = RandRange(rng, -1.0f, 1.0f);
		float y = RandRange(rng, -1.0f, 1.0f);
		float z = RandRange(rng, -1.0f, 1.0f);
		pts[i] = Vec3(x, y, z).Normalized() * RandRange(rng, 0.55f, 0.65f);
	}
	ConvexHullShapeSettings s(pts.data(), int(pts.size()), 0.02f);
	return s.Create().Get();
}

static void BM_Jolt_NarrowPhase_ConvexVsConvex(benchmark::State &state) {
	RefConst<Shape> hullA = MakeRandomConvexShape(0xAA01u, 32);
	RefConst<Shape> hullB = MakeRandomConvexShape(0xBB02u, 32);
	Mat44 tA = Mat44::sTranslation(Vec3(0.0f, 0.0f, 0.0f));
	Mat44 tB = Mat44::sRotationTranslation(Quat::sRotation(Vec3(0.4f, 0.7f, 0.5f).Normalized(), 0.4f), Vec3(0.1f, 0.95f, 0.05f));
	CollideShapeSettings settings;
	SubShapeIDCreator id1, id2;
	AllHitCollisionCollector<CollideShapeCollector> collector;
	for (auto _ : state) {
		collector.Reset();
		CollisionDispatch::sCollideShapeVsShape(
			hullA, hullB, Vec3::sReplicate(1.0f), Vec3::sReplicate(1.0f),
			tA, tB, id1, id2, settings, collector);
		benchmark::DoNotOptimize(collector.mHits.size());
	}
}
BENCHMARK(BM_Jolt_NarrowPhase_ConvexVsConvex);

// ---------------------------------------------------------------------------
// Group 3: BroadPhaseQuadTree Scaling & 100x100 MeshShape Raycast
// ---------------------------------------------------------------------------
static void BM_Jolt_BroadPhase_CollideAABox(benchmark::State &state) {
	const int numBodies = int(state.range(0));
	BenchBPLayerInterface bpIface;
	BenchObjVsBPFilter objVsBp;
	BenchObjPairFilter objPair;
	PhysicsSystem sys;
	sys.Init(uint(numBodies + 16), 0, 65536, 65536, bpIface, objVsBp, objPair);
	BodyInterface &bi = sys.GetBodyInterfaceNoLock();
	RefConst<Shape> box = new BoxShape(Vec3(0.45f, 0.45f, 0.45f));

	const int side = int(std::ceil(std::cbrt(double(numBodies))));
	int created = 0;
	for (int y = 0; y < side && created < numBodies; ++y) {
		for (int z = 0; z < side && created < numBodies; ++z) {
			for (int x = 0; x < side && created < numBodies; ++x) {
				BodyCreationSettings bcs(box, RVec3(float(x) * 1.1f, 0.5f + float(y) * 1.1f, float(z) * 1.1f), Quat::sIdentity(), EMotionType::Dynamic, Layers::MOVING);
				bi.CreateAndAddBody(bcs, EActivation::DontActivate);
				++created;
			}
		}
	}
	sys.OptimizeBroadPhase();

	const BroadPhaseQuery &bpq = sys.GetBroadPhaseQuery();
	AllHitCollisionCollector<CollideShapeBodyCollector> collector;
	uint32_t q = 0;
	const float span = float(side) * 1.1f;
	for (auto _ : state) {
		float ox = float((q * 7u) % uint32_t(std::max(1, side))) * 1.1f;
		float oy = float((q * 3u) % uint32_t(std::max(1, side))) * 1.1f;
		float oz = float((q * 5u) % uint32_t(std::max(1, side))) * 1.1f;
		++q;
		AABox queryBox(Vec3(ox - 1.2f, oy - 1.2f, oz - 1.2f), Vec3(ox + 1.2f, oy + 1.2f, oz + 1.2f));
		collector.Reset();
		bpq.CollideAABox(queryBox, collector);
		benchmark::DoNotOptimize(collector.mHits.size());
	}
	(void)span;
}
BENCHMARK(BM_Jolt_BroadPhase_CollideAABox)->Arg(512)->Arg(4096)->Arg(20000);

static void BM_Jolt_MeshShape_CastRay_100x100(benchmark::State &state) {
	BenchBPLayerInterface bpIface;
	BenchObjVsBPFilter objVsBp;
	BenchObjPairFilter objPair;
	PhysicsSystem sys;
	sys.Init(64, 0, 1024, 1024, bpIface, objVsBp, objPair);

	constexpr int kGrid = 100;
	VertexList verts;
	verts.reserve((kGrid + 1) * (kGrid + 1));
	for (int z = 0; z <= kGrid; ++z) {
		for (int x = 0; x <= kGrid; ++x) {
			float fx = float(x - kGrid / 2);
			float fz = float(z - kGrid / 2);
			float fy = 0.6f * std::sin(fx * 0.15f) * std::cos(fz * 0.15f);
			verts.push_back(Float3(fx, fy, fz));
		}
	}
	IndexedTriangleList tris;
	tris.reserve(kGrid * kGrid * 2);
	for (int z = 0; z < kGrid; ++z) {
		for (int x = 0; x < kGrid; ++x) {
			uint32 i0 = uint32(z * (kGrid + 1) + x);
			uint32 i1 = i0 + 1;
			uint32 i2 = i0 + uint32(kGrid + 1);
			uint32 i3 = i2 + 1;
			tris.push_back(IndexedTriangle(i0, i2, i1));
			tris.push_back(IndexedTriangle(i1, i2, i3));
		}
	}
	MeshShapeSettings ms(std::move(verts), std::move(tris));
	RefConst<Shape> mesh = ms.Create().Get();
	BodyCreationSettings bcs(mesh, RVec3::sZero(), Quat::sIdentity(), EMotionType::Static, Layers::NON_MOVING);
	sys.GetBodyInterfaceNoLock().CreateAndAddBody(bcs, EActivation::DontActivate);
	sys.OptimizeBroadPhase();

	constexpr int kBatch = 256;
	std::vector<RRayCast> rays(kBatch);
	uint32_t rng = 0x99887766u;
	for (int i = 0; i < kBatch; ++i) {
		Vec3 o(RandRange(rng, -40.0f, 40.0f), 15.0f, RandRange(rng, -40.0f, 40.0f));
		Vec3 d(RandRange(rng, -0.25f, 0.25f), -1.0f, RandRange(rng, -0.25f, 0.25f));
		rays[i] = RRayCast(o, d.Normalized() * 35.0f);
	}
	const NarrowPhaseQuery &npq = sys.GetNarrowPhaseQuery();
	for (auto _ : state) {
		int hits = 0;
		for (int i = 0; i < kBatch; ++i) {
			RayCastResult hit;
			if (npq.CastRay(rays[i], hit)) ++hits;
		}
		benchmark::DoNotOptimize(hits);
	}
	state.SetItemsProcessed(int64_t(state.iterations()) * int64_t(kBatch));
}
BENCHMARK(BM_Jolt_MeshShape_CastRay_100x100);

// ---------------------------------------------------------------------------
// Group 4: Real Jolt Forge Steady-State 1/60s Step (Pyramid vs Theo Jansen)
// ---------------------------------------------------------------------------
static void BM_Jolt_Step_PyramidH10_1T(benchmark::State &state) {
	BenchBPLayerInterface bpIface;
	BenchObjVsBPFilter objVsBp;
	BenchObjPairFilter objPair;
	TempAllocatorImpl tempAlloc(32 * 1024 * 1024);
	JobSystemSingleThreaded jobSys(cMaxPhysicsJobs);
	PhysicsSystem sys;
	sys.Init(512, 0, 8192, 8192, bpIface, objVsBp, objPair);
	sys.SetGravity(Vec3(0.0f, -9.81f, 0.0f));
	PhysicsSettings ps = sys.GetPhysicsSettings();
	ps.mNumVelocitySteps = 10;
	ps.mNumPositionSteps = 2;
	ps.mAllowSleeping = false;
	sys.SetPhysicsSettings(ps);

	BodyInterface &bi = sys.GetBodyInterfaceNoLock();
	RefConst<Shape> floorShape = new BoxShape(Vec3(40.0f, 0.5f, 40.0f));
	bi.CreateAndAddBody(BodyCreationSettings(floorShape, RVec3(0.0f, -0.5f, 0.0f), Quat::sIdentity(), EMotionType::Static, Layers::NON_MOVING), EActivation::DontActivate);
	RefConst<Shape> boxShape = new BoxShape(Vec3(0.5f, 0.5f, 0.5f));
	for (int row = 0; row < 10; ++row) {
		int cnt = 10 - row;
		for (int col = 0; col < cnt; ++col) {
			float x = (float(col) - 0.5f * float(cnt - 1)) * 1.02f;
			float y = 0.5f + float(row) * 1.0f;
			BodyCreationSettings bcs(boxShape, RVec3(x, y, 0.0f), Quat::sIdentity(), EMotionType::Dynamic, Layers::MOVING);
			bcs.mAllowSleeping = false;
			bi.CreateAndAddBody(bcs, EActivation::Activate);
		}
	}
	sys.OptimizeBroadPhase();
	// Warm up 60 ticks to reach steady-state contact manifold
	for (int f = 0; f < 60; ++f) sys.Update(1.0f / 60.0f, 1, &tempAlloc, &jobSys);

	for (auto _ : state) {
		sys.Update(1.0f / 60.0f, 1, &tempAlloc, &jobSys);
	}
}
BENCHMARK(BM_Jolt_Step_PyramidH10_1T);

struct Vec2 { float x, y; };
struct Leg2D { Vec2 O, A, P, B, C, D, E, F; };

static Vec2 CircleIsect(const Vec2 &p0, float r0, const Vec2 &p1, float r1, float sgn) {
	float dx = p1.x - p0.x, dy = p1.y - p0.y;
	float dist = std::sqrt(dx * dx + dy * dy);
	float inv = dist > 1e-6f ? 1.0f / dist : 0.0f;
	float a = (r0 * r0 - r1 * r1 + dist * dist) * 0.5f * inv;
	float h = std::sqrt(std::max(0.0f, r0 * r0 - a * a));
	return { p0.x + a * dx * inv + sgn * (-dy) * h * inv, p0.y + a * dy * inv + sgn * dx * h * inv };
}

static Leg2D SolveJansen(float th, float dir) {
	constexpr float s = 0.035f;
	Leg2D n;
	n.O = { 0.0f, 0.0f };
	n.A = { dir * 38.0f * s, -7.8f * s };
	n.P = { 15.0f * s * std::cos(th), 15.0f * s * std::sin(th) };
	n.B = CircleIsect(n.A, 41.5f * s, n.P, 50.0f * s, -dir);
	n.D = CircleIsect(n.A, 39.3f * s, n.P, 61.9f * s, +dir);
	n.C = CircleIsect(n.A, 40.1f * s, n.B, 55.8f * s, -dir);
	n.E = CircleIsect(n.C, 39.4f * s, n.D, 36.7f * s, +dir);
	n.F = CircleIsect(n.D, 49.0f * s, n.E, 65.7f * s, -dir);
	return n;
}

static void BM_Jolt_Step_HingeBallLoop_1T(benchmark::State &state) {
	BenchBPLayerInterface bpIface;
	BenchObjVsBPFilter objVsBp;
	BenchObjPairFilter objPair;
	TempAllocatorImpl tempAlloc(32 * 1024 * 1024);
	JobSystemSingleThreaded jobSys(cMaxPhysicsJobs);
	PhysicsSystem sys;
	sys.Init(256, 0, 4096, 4096, bpIface, objVsBp, objPair);
	sys.SetGravity(Vec3(0.0f, -9.81f, 0.0f));
	PhysicsSettings ps = sys.GetPhysicsSettings();
	ps.mNumVelocitySteps = 10;
	ps.mNumPositionSteps = 2;
	ps.mAllowSleeping = false;
	sys.SetPhysicsSettings(ps);

	Ref<DisableAllGroupFilter> gf = new DisableAllGroupFilter();
	BodyInterface &bi = sys.GetBodyInterfaceNoLock();
	RefConst<Shape> floorShape = new BoxShape(Vec3(80.0f, 0.5f, 30.0f));
	bi.CreateAndAddBody(BodyCreationSettings(floorShape, RVec3(20.0f, -0.5f, 0.0f), Quat::sIdentity(), EMotionType::Static, Layers::NON_MOVING), EActivation::DontActivate);

	const float kStZ[4] = { -2.20f, -0.75f, 0.75f, 2.20f };
	const float kStP[4] = { 0.0f, kPi, kPi, 0.0f };
	float minFY = 0.0f;
	for (int s = 0; s < 4; ++s)
		for (int side = 0; side < 2; ++side)
			minFY = std::min(minFY, SolveJansen(kStP[s], side == 0 ? -1.0f : 1.0f).F.y);
	const float kOriginY = -minFY + 0.125f;

	auto makeBar = [&](const Vec2 &p0, const Vec2 &p1, float z, float hy, float hz, float m, bool ground) -> Body * {
		float dx = p1.x - p0.x, dy = p1.y - p0.y;
		float len = std::sqrt(dx * dx + dy * dy);
		RefConst<Shape> sh = new BoxShape(Vec3(0.5f * len + 0.045f, hy, hz));
		BodyCreationSettings bcs(sh, RVec3(0.5f * (p0.x + p1.x), kOriginY + 0.5f * (p0.y + p1.y), z), Quat::sRotation(Vec3::sAxisZ(), std::atan2(dy, dx)), EMotionType::Dynamic, Layers::MOVING);
		bcs.mAllowSleeping = false;
		bcs.mOverrideMassProperties = EOverrideMassProperties::CalculateInertia;
		bcs.mMassPropertiesOverride.mMass = m;
		bcs.mCollisionGroup = CollisionGroup(gf, 1u, ground ? 0u : 1u);
		bcs.mFriction = ground ? 0.72f : 0.35f;
		Body *b = bi.CreateBody(bcs);
		bi.AddBody(b->GetID(), EActivation::Activate);
		return b;
	};
	auto makeTri = [&](const Vec2 &v0, const Vec2 &v1, const Vec2 &v2, float z, float hy, float hz, float m, bool ground) -> Body * {
		Vec2 sa[3] = { v0, v1, v2 }, sb[3] = { v1, v2, v0 };
		float sumL = 0.0f;
		Vec2 cen = { 0.0f, 0.0f };
		float lens[3], angs[3];
		Vec2 mids[3];
		for (int e = 0; e < 3; ++e) {
			float dx = sb[e].x - sa[e].x, dy = sb[e].y - sa[e].y;
			lens[e] = std::sqrt(dx * dx + dy * dy);
			mids[e] = { 0.5f * (sa[e].x + sb[e].x), 0.5f * (sa[e].y + sb[e].y) };
			angs[e] = std::atan2(dy, dx);
			cen.x += mids[e].x * lens[e]; cen.y += mids[e].y * lens[e]; sumL += lens[e];
		}
		cen.x /= sumL; cen.y /= sumL;
		StaticCompoundShapeSettings cs;
		for (int e = 0; e < 3; ++e)
			cs.AddShape(Vec3(mids[e].x - cen.x, mids[e].y - cen.y, 0.0f), Quat::sRotation(Vec3::sAxisZ(), angs[e]), new BoxShape(Vec3(0.5f * lens[e] + 0.045f, hy, hz)));
		RefConst<Shape> sh = cs.Create().Get();
		BodyCreationSettings bcs(sh, RVec3(cen.x, kOriginY + cen.y, z), Quat::sIdentity(), EMotionType::Dynamic, Layers::MOVING);
		bcs.mAllowSleeping = false;
		bcs.mOverrideMassProperties = EOverrideMassProperties::CalculateInertia;
		bcs.mMassPropertiesOverride.mMass = m;
		bcs.mCollisionGroup = CollisionGroup(gf, 1u, ground ? 0u : 1u);
		bcs.mFriction = ground ? 0.72f : 0.35f;
		Body *b = bi.CreateBody(bcs);
		bi.AddBody(b->GetID(), EActivation::Activate);
		return b;
	};
	auto addHinge = [&](Body *b1, Body *b2, const Vec2 &anc, float z, bool motor) {
		HingeConstraintSettings hs;
		hs.mSpace = EConstraintSpace::WorldSpace;
		hs.mPoint1 = hs.mPoint2 = RVec3(anc.x, kOriginY + anc.y, z);
		hs.mHingeAxis1 = hs.mHingeAxis2 = Vec3::sAxisZ();
		hs.mNormalAxis1 = hs.mNormalAxis2 = Vec3::sAxisX();
		hs.mLimitsMin = -kPi; hs.mLimitsMax = kPi;
		auto *c = static_cast<HingeConstraint *>(hs.Create(*b1, *b2));
		if (motor) {
			c->GetMotorSettings().SetTorqueLimit(180.0f);
			c->SetMotorState(EMotorState::Velocity);
			c->SetTargetAngularVelocity(-1.8f);
		}
		sys.AddConstraint(c);
	};
	auto addBall = [&](Body *b1, Body *b2, const Vec2 &anc, float z) {
		PointConstraintSettings pts;
		pts.mSpace = EConstraintSpace::WorldSpace;
		pts.mPoint1 = pts.mPoint2 = RVec3(anc.x, kOriginY + anc.y, z);
		sys.AddConstraint(pts.Create(*b1, *b2));
	};

	BodyCreationSettings chBcs(new BoxShape(Vec3(38.0f * 0.035f + 0.14f, 0.24f, 2.52f)), RVec3(0.0f, kOriginY - 0.5f * 7.8f * 0.035f, 0.0f), Quat::sIdentity(), EMotionType::Dynamic, Layers::MOVING);
	chBcs.mAllowSleeping = false;
	chBcs.mOverrideMassProperties = EOverrideMassProperties::CalculateInertia;
	chBcs.mMassPropertiesOverride.mMass = 16.0f;
	chBcs.mCollisionGroup = CollisionGroup(gf, 1u, 1u);
	Body *pChassis = bi.CreateBody(chBcs);
	bi.AddBody(pChassis->GetID(), EActivation::Activate);

	for (int s = 0; s < 4; ++s) {
		float zs = kStZ[s], th = kStP[s];
		Vec2 O = { 0.0f, 0.0f }, P = { 15.0f * 0.035f * std::cos(th), 15.0f * 0.035f * std::sin(th) };
		Body *pCrank = makeBar(O, P, zs, 0.095f, 0.22f, 2.0f, false);
		addHinge(pChassis, pCrank, O, zs, true);
		float zm = (s < 2) ? 1.0f : -1.0f;
		for (int side = 0; side < 2; ++side) {
			float dir = (side == 0) ? -1.0f : 1.0f;
			float zl = zs + zm * ((side == 0) ? -0.20f : 0.20f);
			Leg2D n = SolveJansen(th, dir);
			Body *u = makeTri(n.A, n.B, n.C, zl, 0.095f, 0.095f, 2.6f, false);
			Body *c = makeBar(n.A, n.D, zl, 0.115f, 0.140f, 2.6f, false);
			Body *f = makeTri(n.D, n.E, n.F, zl, 0.080f, 0.080f, 1.6f, true);
			Body *j = makeBar(n.P, n.B, zl, 0.095f, 0.095f, 1.2f, false);
			Body *k = makeBar(n.P, n.D, zl, 0.095f, 0.095f, 1.2f, false);
			Body *rf = makeBar(n.C, n.E, zl, 0.095f, 0.095f, 1.2f, false);
			addHinge(pChassis, u, n.A, zl, false);
			addHinge(pChassis, c, n.A, zl, false);
			addHinge(c, f, n.D, zl, false);
			addBall(pCrank, j, n.P, zl);
			addBall(j, u, n.B, zl);
			addBall(pCrank, k, n.P, zl);
			addBall(k, c, n.D, zl);
			addBall(u, rf, n.C, zl);
			addBall(rf, f, n.E, zl);
		}
	}
	sys.OptimizeBroadPhase();
	for (int f = 0; f < 60; ++f) sys.Update(1.0f / 60.0f, 1, &tempAlloc, &jobSys);

	for (auto _ : state) {
		sys.Update(1.0f / 60.0f, 1, &tempAlloc, &jobSys);
	}
}
BENCHMARK(BM_Jolt_Step_HingeBallLoop_1T);

} // namespace

int main(int argc, char **argv) {
	RegisterDefaultAllocator();
	Factory::sInstance = new Factory();
	RegisterTypes();

	benchmark::Initialize(&argc, argv);
	if (benchmark::ReportUnrecognizedArguments(argc, argv)) {
		return 1;
	}
	benchmark::RunSpecifiedBenchmarks();
	benchmark::Shutdown();

	UnregisterTypes();
	delete Factory::sInstance;
	Factory::sInstance = nullptr;
	return 0;
}
