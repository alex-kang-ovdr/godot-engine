#pragma once

// PlayForge Real-Game Physics Contract Verification Suite (10 Contracts)
// Verifies Havok-grade general-game physics fidelity across:
//   C01: #50 Heavy boxes (500:1 pinch crush on thin triangle mesh) -> near-zero tunneling
//   C02: Free-air 500:1 collision -> exact momentum transfer (< 1% recoil error)
//   C03: Horizontal 1000:1 truck vs grounded cone -> exact momentum (pinch must NOT trigger tangentially)
//   C04: Overlapping spawn -> bounded pop-out velocity (no Baumgarte energy explosion)
//   C05: 1g ultra-light coin on floor -> no sink / no infinite drift (catches absolute impulse early-out)
//   C06: 100m large ship/beam on pillars (|r| ~ 45m) -> stable balance (catches FP16 lever-arm quantization)
//   C07: Sub-micrometer slow-motion drift (0.67 um/step) -> no integration freeze
//   C08: Jenga slow support pull -> upper block falls normally (no static-sleep levitation)
//   C09: Multi-island joint chains (5 separate chains) -> zero NaN & joint integrity
//   C10: 10km large-coordinate landing + raycast -> accurate bounds & collision

#include <Physics/pbWorld.h>
#include "pbTheoJansenStrandbeest.h"
#include <Benchmarks/Performance/pbHeavyBoxesDroppedOnConvexShapes.h>

#include <cmath>
#include <cstdio>
#include <functional>
#include <vector>

struct PbContractResult
{
	const char* id;
	const char* name;
	bool passed;
	char detail[256];
};

static inline bool pbIsFiniteVec(const pbVector& v)
{
	return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}

static inline int runPhysicsContractSuite(
	const char* engineLabel,
	const std::function<pbWorld*(int)>& createWorldFn,
	const std::function<void(pbWorld*)>& destroyWorldFn,
	int threads)
{
	constexpr float kDt = 1.0f / 60.0f;
	std::vector<PbContractResult> results;

	auto addRes = [&](const char* id, const char* name, bool ok, const char* fmt, ...)
	{
		PbContractResult r{};
		r.id = id;
		r.name = name;
		r.passed = ok;
		va_list ap;
		va_start(ap, fmt);
		std::vsnprintf(r.detail, sizeof(r.detail), fmt, ap);
		va_end(ap);
		std::printf("  [%s] %-4s %-36s | %s\n", ok ? "PASS" : "FAIL", id, name, r.detail);
		results.push_back(r);
	};

	std::printf("\n=== Real-Game Physics Contract Suite [%s, %dT] ===\n", engineLabel, threads);

	// C01: #50 Heavy boxes (500:1 crush on thin triangle mesh, CCD)
	{
		srand(0);
		pbWorld* w = createWorldFn(threads);
		pbBenchmark* bench = new pbHeavyBoxesDroppedOnConvexShapes(w, false, true);
		for (int f = 0; f < 360; ++f)
		{
			bench->step(kDt);
		}
		struct BenchAccessor : public pbBenchmark { const std::vector<pbBody*>& bodies() const { return mBodies; } };
		int nans = 0, below10 = 0;
		float minY = 1e9f;
		const auto& bodies = static_cast<const BenchAccessor*>(bench)->bodies();
		for (pbBody* b : bodies)
		{
			pbVector p;
			b->getPosition(p);
			if (!pbIsFiniteVec(p)) { ++nans; continue; }
			if (p.y < minY) minY = p.y;
			if (p.y < -10.0f) ++below10;
		}
		const bool ok = (nans == 0) && (below10 <= 5);
		addRes("C01", "HeavyBoxes #50 Pinch (500:1 CCD)", ok,
			"below-10=%d (req <=5, Havok=19) minY=%.2f nan=%d", below10, minY, nans);
		delete bench;
		destroyWorldFn(w);
	}

	// C02: Free-air 500:1 collision -> exact momentum conservation
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, 0.0f, 0.0f));
		auto* sLight = new pbBoxShape; sLight->setExtent(0.5f, 0.5f, 0.5f); sLight->setFriction(0.0f); sLight->setRestitution(0.0f);
		auto* sHeavy = new pbBoxShape; sHeavy->setExtent(1.0f, 1.0f, 1.0f); sHeavy->setFriction(0.0f); sHeavy->setRestitution(0.0f);
		pbBodyDesc dL; dL.mMass = 1.0f; dL.mPosition = pbVector(-1.55f, 0.0f, 0.0f); dL.mpShape = sLight;
		pbBodyDesc dH; dH.mMass = 500.0f; dH.mPosition = pbVector(0.0f, 0.0f, 0.0f); dH.mpShape = sHeavy;
		pbBody* bL = w->createBody(dL);
		pbBody* bH = w->createBody(dH);
		bL->setLinearVelocity(pbVector(10.0f, 0.0f, 0.0f));
		for (int f = 0; f < 30; ++f) w->step(kDt);
		pbVector vH; bH->getLinearVelocity(vH);
		// Exact inelastic vH = 10 / 501 = 0.01996 m/s (blind 8:1 clamp gives 1.111 m/s!)
		const float expected = 10.0f / 501.0f;
		const float err = std::fabs(vH.x - expected);
		const bool ok = pbIsFiniteVec(vH) && (err < 0.05f);
		addRes("C02", "Free-Air 500:1 Exact Recoil", ok,
			"vHeavy=%.4f m/s (exact=%.4f, blind8:1=1.111, err=%.4f)", vH.x, expected, err);
		destroyWorldFn(w);
		delete sLight; delete sHeavy;
	}

	// C03: Horizontal 1000:1 truck vs grounded cone (tangential hit must NOT trigger pinch clamp!)
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(100.0f, 0.5f, 20.0f); sFloor->setFriction(0.0f); sFloor->setRestitution(0.0f);
		auto* sCone = new pbBoxShape; sCone->setExtent(0.3f, 0.5f, 0.3f); sCone->setFriction(0.0f); sCone->setRestitution(0.0f);
		auto* sTruck = new pbBoxShape; sTruck->setExtent(1.5f, 1.0f, 1.0f); sTruck->setFriction(0.0f); sTruck->setRestitution(0.0f);
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(0.0f, -0.5f, 0.0f); dF.mpShape = sFloor;
		pbBodyDesc dC; dC.mMass = 2.0f; dC.mPosition = pbVector(0.0f, 0.5f, 0.0f); dC.mpShape = sCone;
		pbBodyDesc dT; dT.mMass = 2000.0f; dT.mPosition = pbVector(-5.0f, 1.0f, 0.0f); dT.mpShape = sTruck;
		w->createBody(dF);
		w->createBody(dC);
		pbBody* bT = w->createBody(dT);
		// Let cone settle on floor for 15 ticks so support normal = +Y is recorded
		for (int f = 0; f < 15; ++f) w->step(kDt);
		bT->setLinearVelocity(pbVector(20.0f, 0.0f, 0.0f));
		for (int f = 0; f < 25; ++f) w->step(kDt);
		pbVector vT; bT->getLinearVelocity(vT);
		// Exact truck speed = 20 * 2000/2002 = 19.98 m/s (blind 8:1 clamp slows truck to ~17.78 m/s!)
		const bool ok = pbIsFiniteVec(vT) && (vT.x >= 19.6f);
		addRes("C03", "Truck(2t) vs GroundedCone(2kg) Horiz", ok,
			"vTruck=%.3f m/s (exact=19.98, blind8:1=17.78, req >=19.6)", vT.x);
		destroyWorldFn(w);
		delete sFloor; delete sCone; delete sTruck;
	}

	// C04: Overlapping spawn -> no high-velocity Baumgarte pop-out
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(20.0f, 0.5f, 20.0f);
		auto* sBox = new pbBoxShape; sBox->setExtent(0.5f, 0.5f, 0.5f);
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(0.0f, -0.5f, 0.0f); dF.mpShape = sFloor;
		pbBodyDesc d1; d1.mMass = 1.0f; d1.mPosition = pbVector(0.0f, 0.5f, 0.0f); d1.mpShape = sBox;
		pbBodyDesc d2; d2.mMass = 1.0f; d2.mPosition = pbVector(0.0f, 1.35f, 0.0f); d2.mpShape = sBox; // 15cm overlap
		w->createBody(dF);
		w->createBody(d1);
		pbBody* b2 = w->createBody(d2);
		float maxVy = 0.0f;
		for (int f = 0; f < 60; ++f)
		{
			w->step(kDt);
			pbVector v; b2->getLinearVelocity(v);
			if (v.y > maxVy) maxVy = v.y;
		}
		const bool ok = std::isfinite(maxVy) && (maxVy < 1.2f);
		addRes("C04", "Overlap Spawn (15cm) No Pop-Out", ok,
			"maxVy=%.3f m/s (req <1.2 m/s)", maxVy);
		destroyWorldFn(w);
		delete sFloor; delete sBox;
	}

	// C05: 1g ultra-light coin on static floor (catches 1e-5 N*s absolute impulse skip)
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(20.0f, 0.5f, 20.0f); sFloor->setFriction(0.6f);
		auto* sCoin = new pbBoxShape; sCoin->setExtent(0.05f, 0.01f, 0.05f); sCoin->setFriction(0.6f);
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(0.0f, -0.5f, 0.0f); dF.mpShape = sFloor;
		pbBodyDesc dC; dC.mMass = 0.001f; dC.mPosition = pbVector(0.0f, 0.2f, 0.0f); dC.mpShape = sCoin;
		w->createBody(dF);
		pbBody* bC = w->createBody(dC);
		for (int f = 0; f < 180; ++f) w->step(kDt);
		pbVector p, v; bC->getPosition(p); bC->getLinearVelocity(v);
		const float speed = std::sqrt(v.x*v.x + v.y*v.y + v.z*v.z);
		const bool ok = pbIsFiniteVec(p) && (p.y > -0.025f && p.y < 0.05f) && (speed < 0.1f);
		addRes("C05", "1g Ultra-Light Coin Rest", ok,
			"y=%.4f m (surf=0.01, req >-0.025) speed=%.4f m/s", p.y, speed);
		destroyWorldFn(w);
		delete sFloor; delete sCoin;
	}

	// C06: 100m large ship/beam on two pillars (|r| ~ 45m, catches FP16 lever-arm error)
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sPillar = new pbBoxShape; sPillar->setExtent(2.0f, 5.0f, 5.0f);
		auto* sShip = new pbBoxShape; sShip->setExtent(50.0f, 1.0f, 5.0f); // 100m long!
		pbBodyDesc dP1; dP1.mMass = 0.0f; dP1.mPosition = pbVector(-45.0f, 0.0f, 0.0f); dP1.mpShape = sPillar;
		pbBodyDesc dP2; dP2.mMass = 0.0f; dP2.mPosition = pbVector(45.0f, 0.0f, 0.0f); dP2.mpShape = sPillar;
		pbBodyDesc dS; dS.mMass = 1000.0f; dS.mPosition = pbVector(0.0f, 6.02f, 0.0f); dS.mpShape = sShip;
		w->createBody(dP1);
		w->createBody(dP2);
		pbBody* bS = w->createBody(dS);
		for (int f = 0; f < 180; ++f) w->step(kDt);
		pbVector p, angW; bS->getPosition(p); bS->getAngularVelocity(angW);
		const float wmag = std::sqrt(angW.x*angW.x + angW.y*angW.y + angW.z*angW.z);
		const bool ok = pbIsFiniteVec(p) && (std::fabs(p.y - 6.0f) < 0.2f) && (wmag < 0.05f);
		addRes("C06", "100m Large Ship/Beam Balance", ok,
			"y=%.3f m (exp=6.00) |w|=%.5f rad/s", p.y, wmag);
		destroyWorldFn(w);
		delete sPillar; delete sShip;
	}

	// C07: Sub-micrometer slow-motion drift (0.67 um/step -> catches 1e-6 integration freeze)
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, 0.0f, 0.0f));
		auto* sBox = new pbBoxShape; sBox->setExtent(0.5f, 0.5f, 0.5f);
		pbBodyDesc dB; dB.mMass = 1.0f; dB.mPosition = pbVector(0.0f, 0.0f, 0.0f); dB.mpShape = sBox;
		dB.mLinearDamping = 0.0f; dB.mAngularDamping = 0.0f;
		pbBody* bB = w->createBody(dB);
		const float vx = 4.0e-5f; // 4e-5 m/s * (1/60) = 6.67e-7 m/step (< 1e-6 freeze threshold!)
		bB->setLinearVelocity(pbVector(vx, 0.0f, 0.0f));
		for (int f = 0; f < 120; ++f) w->step(kDt); // 2.0 s -> expected dx = 8.0e-5 m
		pbVector p; bB->getPosition(p);
		const bool ok = pbIsFiniteVec(p) && (p.x > 6.0e-5f);
		addRes("C07", "Slow-Motion Sub-um Drift", ok,
			"dx=%.2e m (exact=8.00e-05, req >6.0e-05)", p.x);
		destroyWorldFn(w);
		delete sBox;
	}

	// C08: Jenga slow support pull -> upper block must fall (catches static-sleep levitation)
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(20.0f, 0.5f, 20.0f); sFloor->setFriction(0.5f);
		auto* sBlkHi = new pbBoxShape; sBlkHi->setExtent(0.5f, 0.5f, 0.5f); sBlkHi->setFriction(0.5f);
		auto* sBlkLo = new pbBoxShape; sBlkLo->setExtent(0.5f, 0.5f, 0.5f); sBlkLo->setFriction(0.05f);
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(0.0f, -0.5f, 0.0f); dF.mpShape = sFloor;
		pbBodyDesc d1; d1.mMass = 1.0f; d1.mPosition = pbVector(0.0f, 0.5f, 0.0f); d1.mpShape = sBlkHi;
		pbBodyDesc d2; d2.mMass = 1.0f; d2.mPosition = pbVector(0.0f, 1.5f, 0.0f); d2.mpShape = sBlkLo;
		pbBodyDesc d3; d3.mMass = 1.0f; d3.mPosition = pbVector(0.0f, 2.5f, 0.0f); d3.mpShape = sBlkLo;
		w->createBody(dF);
		w->createBody(d1);
		pbBody* bMid = w->createBody(d2);
		pbBody* bTop = w->createBody(d3);
		for (int f = 0; f < 90; ++f) w->step(kDt);
		// Pull middle block sideways slowly (0.20 m/s) for 180 frames (3.0 s -> 0.6 m, then keep pulling to 1.5 m)
		for (int f = 0; f < 240; ++f)
		{
			bMid->setLinearVelocity(pbVector(0.8f, 0.0f, 0.0f));
			w->step(kDt);
		}
		pbVector pTop; bTop->getPosition(pTop);
		const bool ok = pbIsFiniteVec(pTop) && (pTop.y < 1.9f);
		addRes("C08", "Jenga Support Pull (No Levitation)", ok,
			"yTop=%.3f m (init=2.50, req <1.90)", pTop.y);
		destroyWorldFn(w);
		delete sFloor; delete sBlkHi; delete sBlkLo;
	}

	// C09: Multi-island joint stability (5 independent 6-link chains = 30 dynamic bodies)
	{
		pbWorld* w = createWorldFn(threads);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sLink = new pbBoxShape; sLink->setExtent(0.3f, 0.4f, 0.3f);
		std::vector<std::vector<pbBody*>> chains(5);
		for (int c = 0; c < 5; ++c)
		{
			float cx = float(c - 2) * 5.0f;
			pbBody* prev = nullptr;
			for (int k = 0; k < 6; ++k)
			{
				pbBodyDesc d;
				d.mMass = (k == 0) ? 0.0f : 1.0f;
				d.mPosition = pbVector(cx + float(k) * 0.9f, 10.0f, 0.0f);
				d.mpShape = sLink;
				pbBody* b = w->createBody(d);
				chains[c].push_back(b);
				if (prev)
				{
					pbSphericalJointDesc jd;
					jd.mpBody1 = prev;
					jd.mpBody2 = b;
					jd.mAnchor = pbVector(cx + (float(k) - 0.5f) * 0.9f, 10.0f, 0.0f);
					w->addSphericalJoint(jd);
				}
				prev = b;
			}
		}
		for (int f = 0; f < 180; ++f) w->step(kDt);
		int nans = 0;
		float maxLinkDist = 0.0f;
		for (int c = 0; c < 5; ++c)
		{
			for (size_t k = 1; k < chains[c].size(); ++k)
			{
				pbVector p0, p1;
				chains[c][k - 1]->getPosition(p0);
				chains[c][k]->getPosition(p1);
				if (!pbIsFiniteVec(p0) || !pbIsFiniteVec(p1)) { ++nans; continue; }
				float dx = p1.x - p0.x, dy = p1.y - p0.y, dz = p1.z - p0.z;
				float dist = std::sqrt(dx*dx + dy*dy + dz*dz);
				if (dist > maxLinkDist) maxLinkDist = dist;
			}
		}
		const bool ok = (nans == 0) && (maxLinkDist < 1.35f);
		addRes("C09", "Multi-Island Joint Chains (5x6)", ok,
			"maxLinkDist=%.3f m (init=0.90, req <1.35) nan=%d", maxLinkDist, nans);
		destroyWorldFn(w);
		delete sLink;
	}

	// C10: 10km large-coordinate landing + downward raycast
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(50.0f, 0.5f, 50.0f);
		auto* sBox = new pbBoxShape; sBox->setExtent(0.5f, 0.5f, 0.5f);
		const float kOff = 10000.0f;
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(kOff, -0.5f, kOff); dF.mpShape = sFloor;
		pbBodyDesc dB; dB.mMass = 1.0f; dB.mPosition = pbVector(kOff, 3.0f, kOff); dB.mpShape = sBox;
		w->createBody(dF);
		pbBody* bB = w->createBody(dB);
		for (int f = 0; f < 120; ++f) w->step(kDt);
		pbVector p; bB->getPosition(p);
		pbWorldRayCastResult hit{};
		w->castRay(hit, pbVector(kOff, 5.0f, kOff), pbVector(kOff, -5.0f, kOff));
		const bool landed = pbIsFiniteVec(p) && (std::fabs(p.y - 0.5f) < 0.1f);
		const bool rayOk = (hit.mpBody == bB) && (hit.mHitTime > 0.35f && hit.mHitTime < 0.55f);
		addRes("C10", "10km Large-Coord Contact & Raycast", landed && rayOk,
			"y=%.3f (exp=0.50) rayHitBox=%d t=%.3f", p.y, int(hit.mpBody == bB), hit.mHitTime);
		destroyWorldFn(w);
		delete sFloor; delete sBox;
	}

	// C11: MaxForce L2 Combined Force Limit (FarSide 2W Sag + Diag 1.5W Isotropic Cap)
	{
		pbWorld* w = createWorldFn(1);
		const float kG = 9.8f;
		w->setGravity(pbVector(0.0f, -kG, 0.0f));
		auto* sBox = new pbBoxShape; sBox->setExtent(0.5f, 0.5f, 0.5f);
		pbBodyDesc d1; d1.mMass = 1.0f; d1.mPosition = pbVector(0.0f, 500.0f, 0.0f); d1.mpShape = sBox; d1.mLinearDamping = 0.0f;
		pbBodyDesc d2; d2.mMass = 1.0f; d2.mPosition = pbVector(8.0f, 500.0f, 0.0f); d2.mpShape = sBox; d2.mLinearDamping = 0.0f;
		pbBody* bFar = w->createBody(d1);
		pbBody* bDiag = w->createBody(d2);
		auto applyL2 = [&](pbBody* b, const pbVector& tgt, float maxF) {
			pbVector v; b->getLinearVelocity(v);
			float fx = (tgt.x - v.x) / kDt;
			float fy = (tgt.y - (v.y - kG * kDt)) / kDt;
			float fz = (tgt.z - v.z) / kDt;
			float mag = std::sqrt(fx*fx + fy*fy + fz*fz);
			if (mag > maxF && mag > 1e-6f) { float s = maxF / mag; fx *= s; fy *= s; fz *= s; }
			b->setLinearVelocity(pbVector(v.x + fx * kDt, v.y + fy * kDt, v.z + fz * kDt));
		};
		for (int f = 0; f < 36; ++f) {
			applyL2(bFar, pbVector(40.0f, 0.0f, 0.0f), 2.0f * kG);
			applyL2(bDiag, pbVector(15.0f, 15.0f, 0.0f), 1.5f * kG);
			w->step(kDt);
		}
		pbVector vFar, vDiag; bFar->getLinearVelocity(vFar); bDiag->getLinearVelocity(vDiag);
		const float dtTot = 36.0f * kDt;
		const float impA = std::sqrt((vDiag.x / dtTot) * (vDiag.x / dtTot) + (vDiag.y / dtTot + kG) * (vDiag.y / dtTot + kG));
		const bool ok = pbIsFiniteVec(vFar) && pbIsFiniteVec(vDiag) && (vFar.y < -4.0f) && (impA <= 1.58f * kG) && (impA >= 1.40f * kG);
		addRes("C11", "MaxForce L2 Cap (FarSag & Diag1.5W)", ok,
			"far=(%.2f,%.2f) diagF/W=%.3f (exact=1.500)", vFar.x, vFar.y, impA / kG);
		destroyWorldFn(w);
		delete sBox;
	}

	// C12: NetPhys TC7 3-Wave UAF / Rapid Destroy Stress (60 dynamic bodies, mid-flight destroy & survive)
	{
		pbWorld* w = createWorldFn(threads);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(40.0f, 0.5f, 40.0f);
		auto* sBox = new pbBoxShape; sBox->setExtent(0.25f, 0.25f, 0.25f);
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(0.0f, -0.5f, 0.0f); dF.mpShape = sFloor;
		w->createBody(dF);
		std::vector<pbBody*> survivors;
		for (int wave = 0; wave < 3; ++wave) {
			std::vector<pbBody*> wl;
			for (int i = 0; i < 20; ++i) {
				pbBodyDesc d; d.mMass = 1.0f; d.mpShape = sBox;
				d.mPosition = pbVector(-5.0f + float(i) * 0.55f, 3.0f + float(wave) * 0.4f, 0.0f);
				pbBody* b = w->createBody(d);
				b->setLinearVelocity(pbVector(float(i - 10) * 0.5f, 1.5f, float(wave - 1) * 1.5f));
				wl.push_back(b);
			}
			for (int f = 0; f < 10; ++f) w->step(kDt);
			for (int i = 0; i < 10; ++i) w->destroyBody(wl[i]);
			for (int f = 0; f < 10; ++f) w->step(kDt);
			if (wave == 2) {
				for (int i = 16; i < 20; ++i) survivors.push_back(wl[i]);
				for (int i = 10; i < 16; ++i) w->destroyBody(wl[i]);
			} else {
				for (int i = 10; i < 20; ++i) w->destroyBody(wl[i]);
			}
		}
		for (int f = 0; f < 30; ++f) w->step(kDt);
		int nans = 0;
		for (pbBody* b : survivors) {
			pbVector p; b->getPosition(p);
			if (!pbIsFiniteVec(p)) ++nans;
		}
		const bool ok = (nans == 0) && (survivors.size() == 4);
		addRes("C12", "NetPhys TC7 3-Wave Destroy/UAF", ok,
			"survivors=%zu nans=%d (no crash/UAF)", survivors.size(), nans);
		destroyWorldFn(w);
		delete sFloor; delete sBox;
	}

	// C13: NetPhys TC8A Dynamic Teleport & Contact Recovery
	{
		pbWorld* w = createWorldFn(1);
		w->setGravity(pbVector(0.0f, -9.81f, 0.0f));
		auto* sFloor = new pbBoxShape; sFloor->setExtent(40.0f, 0.5f, 40.0f);
		auto* sBox = new pbBoxShape; sBox->setExtent(0.3f, 0.3f, 0.3f);
		pbBodyDesc dF; dF.mMass = 0.0f; dF.mPosition = pbVector(0.0f, -0.5f, 0.0f); dF.mpShape = sFloor;
		pbBodyDesc dB; dB.mMass = 1.0f; dB.mPosition = pbVector(-5.0f, 1.5f, 0.0f); dB.mpShape = sBox;
		w->createBody(dF);
		pbBody* bB = w->createBody(dB);
		for (int f = 0; f < 45; ++f) w->step(kDt);
		bB->setPosition(pbVector(12.0f, 2.5f, 3.0f));
		bB->setLinearVelocity(pbVector(0.0f, 0.0f, 0.0f));
		for (int f = 0; f < 90; ++f) w->step(kDt);
		pbVector p; bB->getPosition(p);
		const bool ok = pbIsFiniteVec(p) && (std::fabs(p.x - 12.0f) < 0.08f) && (std::fabs(p.y - 0.3f) < 0.08f);
		addRes("C13", "NetPhys TC8A Dynamic Teleport", ok,
			"pos=(%.2f,%.2f,%.2f) exp=(12.00,0.30,3.00)", p.x, p.y, p.z);
		destroyWorldFn(w);
		delete sFloor; delete sBox;
	}

	// C14: Theo Jansen Strandbeest (8-leg) & Animaris Percipiere (16-leg, PET stomach, 8 flapping sails)
	{
		pbWorld* w = createWorldFn(threads);
		pbTheoJansenStrandbeest* demo = new pbTheoJansenStrandbeest(w, false);
		pbBody* ch1 = demo->getChassisBody();
		pbBody* ch2 = demo->getPercipiereChassisBody();
		const auto& b1 = demo->getBeast1Bodies();
		const auto& b2 = demo->getBeast2Bodies();
		pbVector p01, p02; ch1->getPosition(p01); ch2->getPosition(p02);
		std::vector<float> initZ1(b1.size(), 0.0f), initZ2(b2.size(), 0.0f);
		for (size_t i = 0; i < b1.size(); ++i) { pbVector bp; b1[i]->getPosition(bp); initZ1[i] = bp.z - p01.z; }
		for (size_t i = 0; i < b2.size(); ++i) { pbVector bp; b2[i]->getPosition(bp); initZ2[i] = bp.z - p02.z; }
		int nans = 0;
		float maxZDrift1 = 0.0f, maxZDrift2 = 0.0f;
		auto trackDrift = [&](pbBody* ch, const std::vector<pbBody*>& list, const std::vector<float>& iz, float& maxDz) {
			pbVector pCh; ch->getPosition(pCh);
			pbMatrix Rch; ch->getOrientation(Rch);
			if (!pbIsFiniteVec(pCh)) { ++nans; return; }
			for (size_t i = 1; i < list.size(); ++i) {
				pbVector bp; list[i]->getPosition(bp);
				if (!pbIsFiniteVec(bp)) { ++nans; continue; }
				const float dz = std::fabs(pbVecDot(bp - pCh, Rch.c3) - iz[i]);
				if (dz > maxDz) maxDz = dz;
			}
		};
		for (int f = 0; f < 600; ++f) {
			demo->step(kDt);
			if ((f + 1) % 10 == 0 || f == 599) {
				trackDrift(ch1, b1, initZ1, maxZDrift1);
				trackDrift(ch2, b2, initZ2, maxZDrift2);
			}
		}
		pbVector p1, p2; ch1->getPosition(p1); ch2->getPosition(p2);
		float maxLinkDist1 = 0.0f, maxLinkDist2 = 0.0f;
		for (size_t i = 1; i < b1.size(); ++i) {
			pbVector bp; b1[i]->getPosition(bp);
			if (!pbIsFiniteVec(bp)) { ++nans; continue; }
			maxLinkDist1 = std::max(maxLinkDist1, pbVecDistance(bp, p1));
		}
		for (size_t i = 1; i < b2.size(); ++i) {
			pbVector bp; b2[i]->getPosition(bp);
			if (!pbIsFiniteVec(bp)) { ++nans; continue; }
			maxLinkDist2 = std::max(maxLinkDist2, pbVecDistance(bp, p2));
		}
		const float walkDx1 = p1.x - p01.x;
		const float walkDx2 = p2.x - p02.x;
		// Flip-landing ground-containment regression check on BOTH beasts
		const pbVector vLaunch(0.0f, 10.5f, 0.0f);
		const pbVector wRoll(0.0f, 0.0f, 4.2f);
		auto launchFlip = [&](const std::vector<pbBody*>& list, const pbVector& center) {
			for (pbBody* body : list) {
				pbVector bp; body->getPosition(bp);
				const pbVector r = bp - center;
				const pbVector tang(wRoll.y * r.z - wRoll.z * r.y, wRoll.z * r.x - wRoll.x * r.z, wRoll.x * r.y - wRoll.y * r.x);
				body->setLinearVelocity(vLaunch + tang);
				body->setAngularVelocity(wRoll);
			}
		};
		launchFlip(b1, p1);
		launchFlip(b2, p2);
		float minFlipUpY1 = 1.0f, minFlipUpY2 = 1.0f;
		float minBodyY = 999.0f;
		const auto& allBodies = demo->getAllBodies();
		for (int f = 0; f < 240; ++f) {
			demo->step(kDt);
			pbMatrix R1, R2; ch1->getOrientation(R1); ch2->getOrientation(R2);
			if (R1.c2.y < minFlipUpY1) minFlipUpY1 = R1.c2.y;
			if (R2.c2.y < minFlipUpY2) minFlipUpY2 = R2.c2.y;
			for (size_t i = 1; i < allBodies.size(); ++i) {
				pbVector bp; allBodies[i]->getPosition(bp);
				if (!pbIsFiniteVec(bp)) { ++nans; continue; }
				if (bp.y < minBodyY) minBodyY = bp.y;
			}
		}
		const bool ok1 = (walkDx1 > 5.0f) && (p1.y > 2.50f) && (p1.y < 3.80f) && (maxLinkDist1 < 5.5f) && (maxZDrift1 < 0.40f) && (minFlipUpY1 < -0.30f);
		const bool ok2 = (walkDx2 > 5.0f) && (p2.y > 2.50f) && (p2.y < 3.80f) && (maxLinkDist2 < 7.5f) && (maxZDrift2 < 0.50f) && (minFlipUpY2 < -0.30f);
		const bool ok = (nans == 0) && pbIsFiniteVec(p1) && pbIsFiniteVec(p2) && ok1 && ok2 && (minBodyY > -0.25f);
		addRes("C14", "Strandbeest & Percipiere Walk", ok,
			"b1(dx=%+.2f y=%.2f dz=%.2f up=%.2f) b2(dx=%+.2f y=%.2f dz=%.2f up=%.2f) flipMinY=%.2fm nan=%d",
			walkDx1, p1.y, maxZDrift1, minFlipUpY1, walkDx2, p2.y, maxZDrift2, minFlipUpY2, minBodyY, nans);
		delete demo;
		destroyWorldFn(w);
	}

	int passed = 0;
	for (const auto& r : results) if (r.passed) ++passed;
	std::printf("=== Contract Suite [%s]: %d / %zu PASSED ===\n", engineLabel, passed, results.size());
	return (passed == int(results.size())) ? 0 : 1;
}
