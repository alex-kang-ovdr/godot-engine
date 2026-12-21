#ifndef _PB_THEO_JANSEN_STRANDBEEST_H_
#define _PB_THEO_JANSEN_STRANDBEEST_H_

#include <Benchmarks/pbBenchmark.h>
#include <cmath>
#include <vector>

// Theo Jansen Strandbeest (8-Legged Walking Mechanism based on the 13 Holy Numbers)
// - Exact 13 Holy Numbers:
//     a=38.0, b=41.5, c=39.3, d=40.1, e=55.8, f=39.4, g=36.7,
//     h=65.7, i=49.0, j=50.0, k=61.9, l=7.8,  m=15.0
// - 4 mirror-symmetric Z stations [-2.2, -0.75, +0.75, +2.2] with palindrome crank phasing
//   [0, 180, 180, 0] deg so all 4 ground quadrants remain supported across all 360 deg.
// - All 13 Holy Number links are constructed from box primitives (85 box shapes across
//   53 dynamic rigid bodies + 1 static ground box): chassis (a,l), 4 cranks (m), and per leg
//   the upper rigid box-triangle (b,d,e), lower rocker box (c), lower foot box-triangle (g,h,i),
//   and 3 coupler box rods (j,k,f).
// - Full-rank joint topology: 28 Revolute (Hinge) joints keep the primary skeleton strictly planar
//   (4 motorized cranks at O + 8x3 planar pivots at A, A, D), while 48 Spherical (Ball) joints
//   attach both ends of the 3 coupler rods (j, k, f) with zero redundant constraints.
// - Gravity (-9.81 m/s^2) and ground Coulomb friction (mu=0.72, e=0.02) on the lower foot
//   triangles (g, h, i) propel the Strandbeest purely from crank motor torque.
// - 3-team collision filtering (RED/GREEN/BLUE) keeps every structural link colliding with the
//   static ground box (DEFAULT) to prevent floor burial if flipped, while eliminating internal
//   link-vs-link collisions across all 360 deg (only straight coupler k stays NO_COLLISION,
//   bounded between ground-colliding crank P and rocker D).
class pbTheoJansenStrandbeest : public pbBenchmark
{
public:
	// Exact 13 Holy Numbers (ratios)
	static constexpr float kHolyA = 38.0f;
	static constexpr float kHolyB = 41.5f;
	static constexpr float kHolyC = 39.3f;
	static constexpr float kHolyD = 40.1f;
	static constexpr float kHolyE = 55.8f;
	static constexpr float kHolyF = 39.4f;
	static constexpr float kHolyG = 36.7f;
	static constexpr float kHolyH = 65.7f;
	static constexpr float kHolyI = 49.0f;
	static constexpr float kHolyJ = 50.0f;
	static constexpr float kHolyK = 61.9f;
	static constexpr float kHolyL =  7.8f;
	static constexpr float kHolyM = 15.0f;

	static constexpr float kScale = 0.035f; // meters per Holy-Number unit (leg height ~3.21m)

	struct Vec2
	{
		float x;
		float y;
	};

	struct LegNodes2D
	{
		Vec2 O, A, P, B, C, D, E, F;
	};

	static Vec2 circleIntersect( const Vec2& p0, float r0, const Vec2& p1, float r1, float sign )
	{
		const float dx = p1.x - p0.x;
		const float dy = p1.y - p0.y;
		const float dist = std::sqrt( dx * dx + dy * dy );
		const float invD = ( dist > 1e-6f ) ? ( 1.0f / dist ) : 0.0f;
		const float a = ( r0 * r0 - r1 * r1 + dist * dist ) * 0.5f * invD;
		const float h2 = r0 * r0 - a * a;
		const float h = ( h2 > 0.0f ) ? std::sqrt( h2 ) : 0.0f;
		const float mx = p0.x + a * dx * invD;
		const float my = p0.y + a * dy * invD;
		return { mx + sign * ( -dy ) * h * invD, my + sign * dx * h * invD };
	}

	static LegNodes2D solveLeg2D( float thetaRad, float dir )
	{
		LegNodes2D n;
		n.O = { 0.0f, 0.0f };
		n.A = { dir * kHolyA * kScale, -kHolyL * kScale };
		n.P = { kHolyM * kScale * std::cos( thetaRad ), kHolyM * kScale * std::sin( thetaRad ) };
		n.B = circleIntersect( n.A, kHolyB * kScale, n.P, kHolyJ * kScale, -dir );
		n.D = circleIntersect( n.A, kHolyC * kScale, n.P, kHolyK * kScale, +dir );
		n.C = circleIntersect( n.A, kHolyD * kScale, n.B, kHolyE * kScale, -dir );
		n.E = circleIntersect( n.C, kHolyF * kScale, n.D, kHolyG * kScale, +dir );
		n.F = circleIntersect( n.D, kHolyI * kScale, n.E, kHolyH * kScale, -dir );
		return n;
	}

	pbTheoJansenStrandbeest( pbWorld* pWorld, bool bResetView )
		: pbBenchmark( pWorld )
	{
		assert( pWorld != NULL );

		// Standard Earth gravity
		mpWorld->setGravity( pbVector( 0.0f, -9.81f, 0.0f ) );

		// Static color palette
		static float sColGround[4]  = { 0.22f, 0.26f, 0.32f, 1.0f };
		static float sColChassis[4] = { 0.18f, 0.28f, 0.46f, 1.0f };
		static float sColCrank[4]   = { 0.96f, 0.76f, 0.16f, 1.0f };
		static float sColCoupler[4] = { 0.95f, 0.50f, 0.16f, 1.0f };
		static float sColUpper[4]   = { 0.16f, 0.78f, 0.88f, 1.0f };
		static float sColRodF[4]    = { 0.22f, 0.82f, 0.46f, 1.0f };
		static float sColLower[4]   = { 0.88f, 0.32f, 0.26f, 1.0f };

		const float kCoulombFriction = 0.72f;
		const float kUpperFriction = 0.35f;
		const float kRestitution = 0.02f;

		// 1. Static ground plane with Coulomb friction
		{
			pbBoxShape* pGroundShape = new pbBoxShape;
			pGroundShape->setExtent( 80.0f, 0.5f, 30.0f );
			pGroundShape->setFriction( kCoulombFriction );
			pGroundShape->setRestitution( kRestitution );
			pGroundShape->setUserData( sColGround );

			pbBodyDesc gd;
			gd.mMass = 0.0f;
			gd.mPosition = pbVector( 20.0f, -0.5f, 0.0f );
			gd.mpShape = pGroundShape;

			pbBody* pGround = mpWorld->createBody( gd );
			assert( pGround != NULL );
			mBodies.push_back( pGround );
		}

		// 4 mirror-symmetric Z stations with palindrome phases [0, 180, 180, 0] deg
		const float kStationZ[4] = { -2.20f, -0.75f, 0.75f, 2.20f };
		const float kStationPhase[4] = { 0.0f, PB_PI, PB_PI, 0.0f };
		const float kBarHalfY = 0.095f;
		const float kBarHalfZ = 0.095f;
		const float kEndPad = 0.045f;

		float minFootRelY = 0.0f;
		for ( int s = 0; s < 4; ++s )
		{
			for ( int side = 0; side < 2; ++side )
			{
				const float dir = ( side == 0 ) ? -1.0f : 1.0f;
				const LegNodes2D leg = solveLeg2D( kStationPhase[s], dir );
				if ( leg.F.y < minFootRelY )
					minFootRelY = leg.F.y;
			}
		}
		const float kOriginY = -minFootRelY + kBarHalfY + 0.03f;

		auto createBar = [&]( const Vec2& p0, const Vec2& p1, float zPos, float halfY, float halfZ,
			float mass, float* color, unsigned int collisionProfile, float friction ) -> pbBody*
		{
			const float dx = p1.x - p0.x;
			const float dy = p1.y - p0.y;
			const float len = std::sqrt( dx * dx + dy * dy );
			const float angle = std::atan2( dy, dx );
			const float cx = 0.5f * ( p0.x + p1.x );
			const float cy = kOriginY + 0.5f * ( p0.y + p1.y );

			pbBoxShape* pShape = new pbBoxShape;
			pShape->setExtent( 0.5f * len + kEndPad, halfY, halfZ );
			pShape->setFriction( friction );
			pShape->setRestitution( kRestitution );
			pShape->setUserData( color );

			pbBodyDesc bd;
			bd.mMass = mass;
			bd.mPosition = pbVector( cx, cy, zPos );
			bd.mOrientation = pbMatRotationZ( angle );
			bd.mLinearDamping = 0.10f;
			bd.mAngularDamping = 0.35f;
			bd.mpShape = pShape;

			pbBody* pBody = mpWorld->createBody( bd );
			assert( pBody != NULL );
			if ( collisionProfile != pbWorld::PB_PROFILE_DEFAULT )
				mpWorld->setBodyCollisionProfile( pBody, collisionProfile );
			mBodies.push_back( pBody );
			return pBody;
		};

		auto createTriangle = [&]( const Vec2& v0, const Vec2& v1, const Vec2& v2, float zPos,
			float halfY, float halfZ, float mass, float* color, unsigned int collisionProfile, float friction ) -> pbBody*
		{
			const Vec2 segA[3] = { v0, v1, v2 };
			const Vec2 segB[3] = { v1, v2, v0 };
			float sumL = 0.0f;
			Vec2 centroid = { 0.0f, 0.0f };
			float lens[3];
			Vec2 mids[3];
			float angs[3];
			for ( int e = 0; e < 3; ++e )
			{
				const float dx = segB[e].x - segA[e].x;
				const float dy = segB[e].y - segA[e].y;
				lens[e] = std::sqrt( dx * dx + dy * dy );
				mids[e] = { 0.5f * ( segA[e].x + segB[e].x ), 0.5f * ( segA[e].y + segB[e].y ) };
				angs[e] = std::atan2( dy, dx );
				centroid.x += mids[e].x * lens[e];
				centroid.y += mids[e].y * lens[e];
				sumL += lens[e];
			}
			if ( sumL > 1e-6f )
			{
				centroid.x /= sumL;
				centroid.y /= sumL;
			}

			pbCompoundShape* pComp = new pbCompoundShape;
			pComp->setFriction( friction );
			pComp->setRestitution( kRestitution );
			pComp->setUserData( color );
			for ( int e = 0; e < 3; ++e )
			{
				pbBoxShape* pSub = new pbBoxShape;
				pSub->setExtent( 0.5f * lens[e] + kEndPad, halfY, halfZ );
				pSub->setFriction( friction );
				pSub->setRestitution( kRestitution );
				pSub->setUserData( color );
				const pbVector localOrg( mids[e].x - centroid.x, mids[e].y - centroid.y, 0.0f );
				pComp->addShape( pSub, pbTransform( pbMatRotationZ( angs[e] ), localOrg ) );
			}

			pbBodyDesc bd;
			bd.mMass = mass;
			bd.mPosition = pbVector( centroid.x, kOriginY + centroid.y, zPos );
			bd.mLinearDamping = 0.10f;
			bd.mAngularDamping = 0.35f;
			bd.mpShape = pComp;

			pbBody* pBody = mpWorld->createBody( bd );
			assert( pBody != NULL );
			if ( collisionProfile != pbWorld::PB_PROFILE_DEFAULT )
				mpWorld->setBodyCollisionProfile( pBody, collisionProfile );
			mBodies.push_back( pBody );
			return pBody;
		};

		auto addHinge = [&]( pbBody* b1, pbBody* b2, const Vec2& anchor2D, float zPos,
			bool motor = false, float targetVel = 0.0f, float maxTorque = 0.0f )
		{
			pbRevoluteJointDesc jd;
			jd.mpBody1 = b1;
			jd.mpBody2 = b2;
			jd.mAnchor = pbVector( anchor2D.x, kOriginY + anchor2D.y, zPos );
			jd.mAxis = pbVector::kAxisZ;
			jd.mEnableMotor = motor;
			jd.mTargetVelocity = targetVel;
			jd.mMaxForce = maxTorque;
			mpWorld->addRevoluteJoint( jd );
		};

		auto addBall = [&]( pbBody* b1, pbBody* b2, const Vec2& anchor2D, float zPos )
		{
			pbSphericalJointDesc jd;
			jd.mpBody1 = b1;
			jd.mpBody2 = b2;
			jd.mAnchor = pbVector( anchor2D.x, kOriginY + anchor2D.y, zPos );
			mpWorld->addSphericalJoint( jd );
		};

		// 2. Central chassis box rigid body encoding exact Holy Numbers a=38.0 and l=7.8
		pbBody* pChassis = nullptr;
		{
			pbBoxShape* pChassisShape = new pbBoxShape;
			pChassisShape->setExtent( kHolyA * kScale + 0.14f, 0.24f, 2.52f );
			pChassisShape->setFriction( kUpperFriction );
			pChassisShape->setRestitution( kRestitution );
			pChassisShape->setUserData( sColChassis );

			pbBodyDesc cd;
			cd.mMass = 16.0f;
			cd.mPosition = pbVector( 0.0f, kOriginY - 0.5f * kHolyL * kScale, 0.0f );
			cd.mLinearDamping = 0.10f;
			cd.mAngularDamping = 0.30f;
			cd.mpShape = pChassisShape;

			pChassis = mpWorld->createBody( cd );
			assert( pChassis != NULL );
			mpWorld->setBodyCollisionProfile( pChassis, pbWorld::PB_PROFILE_RED );
			mBodies.push_back( pChassis );
			mChassisBody = pChassis;
		}

		// 3. Build 4 phased crank stations x 2 opposing legs (8 legs total)
		// Unified pbWorld convention: +mTargetVelocity drives (omega_body1 - omega_body2).Z > 0
		// -> crank rotates CW (-1.8 rad/s) relative to chassis -> flat bottom stroke pushes -X -> walks +X
		const float kCrankOmega = 1.8f;
		const float kCrankMaxTorque = 180.0f;

		for ( int s = 0; s < 4; ++s )
		{
			const float zStation = kStationZ[s];
			const float theta = kStationPhase[s];
			const Vec2 O = { 0.0f, 0.0f };
			const Vec2 P = { kHolyM * kScale * std::cos( theta ), kHolyM * kScale * std::sin( theta ) };

			// Crank arm link m (shared by left & right legs at station s) — BLUE clears FootTri (1.64m) & LinkF (2.25m)
			pbBody* pCrank = createBar( O, P, zStation, 0.095f, 0.22f, 2.0f, sColCrank, pbWorld::PB_PROFILE_BLUE, kUpperFriction );
			addHinge( pChassis, pCrank, O, zStation, true, kCrankOmega, kCrankMaxTorque );

			const float zMirror = ( s < 2 ) ? 1.0f : -1.0f;
			for ( int side = 0; side < 2; ++side )
			{
				const float dir = ( side == 0 ) ? -1.0f : 1.0f;
				const float zLeg = zStation + zMirror * ( ( side == 0 ) ? -0.20f : 0.20f );
				const LegNodes2D n = solveLeg2D( theta, dir );

				// Decreasing mass/inertia down the load path (Chassis 16 -> LinkC 2.6 -> FootTri 1.6)
				// eliminates torsional flutter at Hinge(LinkC, FootTri, D) on 4-iteration solvers.
				// 3-team profile assignment (RED/GREEN/BLUE) collides with ground (DEFAULT) with zero self-collision:
				//   RED   : Chassis, UpperTri (directly hinge-joined at A)
				//   GREEN : LinkC, LinkJ (360-deg XY clearance 0.687m)
				//   BLUE  : FootTri, LinkF (ball-joined at E), Crank (360-deg clearance >= 1.64m)
				//   NONE  : LinkK (straight coupler bounded between ground-colliding Crank P and LinkC D)
				// Upper rigid box-triangle A-B-C (Holy Numbers b=41.5, d=40.1, e=55.8)
				pbBody* pUpperTri = createTriangle( n.A, n.B, n.C, zLeg, kBarHalfY, kBarHalfZ, 2.6f, sColUpper, pbWorld::PB_PROFILE_RED, kUpperFriction );
				// Lower rocker box c (A->D, Holy Number c=39.3), wider cross-section for high torsional inertia
				pbBody* pLinkC    = createBar( n.A, n.D, zLeg, 0.115f, 0.140f, 2.6f, sColUpper, pbWorld::PB_PROFILE_GREEN, kUpperFriction );
				// Lower rigid foot box-triangle D-E-F (Holy Numbers g=36.7, h=65.7, i=49.0) with ground Coulomb friction
				pbBody* pFootTri  = createTriangle( n.D, n.E, n.F, zLeg, 0.080f, 0.080f, 1.6f, sColLower, pbWorld::PB_PROFILE_BLUE, kCoulombFriction );
				// 3 coupler box rods: j (P->B, 50.0), k (P->D, 61.9), f (C->E, 39.4)
				pbBody* pLinkJ    = createBar( n.P, n.B, zLeg, kBarHalfY, kBarHalfZ, 1.2f, sColCoupler, pbWorld::PB_PROFILE_GREEN, kUpperFriction );
				pbBody* pLinkK    = createBar( n.P, n.D, zLeg, kBarHalfY, kBarHalfZ, 1.2f, sColCoupler, pbWorld::PB_PROFILE_NO_COLLISION, kUpperFriction );
				pbBody* pLinkF    = createBar( n.C, n.E, zLeg, kBarHalfY, kBarHalfZ, 1.2f, sColRodF,    pbWorld::PB_PROFILE_BLUE, kUpperFriction );

				// 3 Revolute (Hinge) joints per leg keep the primary skeleton strictly planar
				addHinge( pChassis, pUpperTri, n.A, zLeg );
				addHinge( pChassis, pLinkC,    n.A, zLeg );
				addHinge( pLinkC,   pFootTri,  n.D, zLeg );

				// 6 Spherical (Ball) joints per leg attach both ends of coupler rods (j, k, f)
				// -> exact full-rank 3-loop linkage (zero redundant Z constraints, zero triangle inversion!)
				addBall( pCrank,    pLinkJ,    n.P, zLeg );
				addBall( pLinkJ,    pUpperTri, n.B, zLeg );
				addBall( pCrank,    pLinkK,    n.P, zLeg );
				addBall( pLinkK,    pLinkC,    n.D, zLeg );
				addBall( pUpperTri, pLinkF,    n.C, zLeg );
				addBall( pLinkF,    pFootTri,  n.E, zLeg );
			}
		}

		if ( bResetView )
			fwSetViewLocation( 17.0f, 35.0f, 18.0f, 2.0f, 2.2f );
	}

	const char* getName( void ) const override
	{
		return "Theo Jansen Strandbeest (13 Holy Numbers)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbTheoJansenStrandbeest( pWorld, bResetView );
	}

	pbBody* getChassisBody() const { return mChassisBody; }
	const std::vector< pbBody* >& getAllBodies() const { return mBodies; }

private:
	pbBody* mChassisBody = nullptr;
};

#endif
