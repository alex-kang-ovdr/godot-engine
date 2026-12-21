#ifndef _PB_THEO_JANSEN_STRANDBEEST_H_
#define _PB_THEO_JANSEN_STRANDBEEST_H_

#include <Benchmarks/pbBenchmark.h>
#include <algorithm>
#include <cmath>
#include <vector>

// Theo Jansen Strandbeest & Animaris Percipiere (Exact 13 Holy Numbers)
// - Exact 13 Holy Numbers:
//     a=38.0, b=41.5, c=39.3, d=40.1, e=55.8, f=39.4, g=36.7,
//     h=65.7, i=49.0, j=50.0, k=61.9, l=7.8,  m=15.0
// - Beast 1 (z=-5.50m): Classic 8-leg Strandbeest (4 crank stations x 2 legs, phases [0,180,180,0] deg,
//   53 dynamic rigid bodies).
// - Beast 2 (z=+5.50m): Animaris Percipiere (8 crank stations x 2 = 16 legs across ~9.8m span,
//   4-phase palindrome wave [0,90,180,270,270,180,90,0] deg, compound spine + 4 mast posts +
//   12 PET-bottle pneumatic stomach tanks + 8 hinged flapping sail wings, 113 dynamic rigid bodies).
// - Total: 1 static ground box + 166 dynamic rigid bodies = 167 bodies.
// - Full-rank leg topology: per leg 3 Hinges (A, A, D) + 6 Balls (j, k, f couplers), zero redundant
//   Z constraints and zero triangle inversion.
// - Gravity (-9.81 m/s^2) and ground Coulomb friction (mu=0.72 on FootTri, mu=0.35 on upper links).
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
	static constexpr float kCrankOmega = 1.8f;
	static constexpr float kCrankMaxTorque = 180.0f;

	struct Vec2
	{
		float x;
		float y;
	};

	struct LegNodes2D
	{
		Vec2 O, A, P, B, C, D, E, F;
	};

	struct SailWing
	{
		pbBody* body;
		float baseAngle;
		float sideDir;
		float phase;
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

		// Static color palettes
		static float sColGround[4]      = { 0.22f, 0.26f, 0.32f, 1.0f };
		// Beast 1: Classic Strandbeest engineering palette
		static float sColChassis[4]     = { 0.18f, 0.28f, 0.46f, 1.0f };
		static float sColCrank[4]       = { 0.96f, 0.76f, 0.16f, 1.0f };
		static float sColCoupler[4]     = { 0.95f, 0.50f, 0.16f, 1.0f };
		static float sColUpper[4]       = { 0.16f, 0.78f, 0.88f, 1.0f };
		static float sColRodF[4]        = { 0.22f, 0.82f, 0.46f, 1.0f };
		static float sColLower[4]       = { 0.88f, 0.32f, 0.26f, 1.0f };
		// Beast 2: Animaris Percipiere sand-PVC + PET-bottle + sailcloth palette
		static float sColPercFrame[4]   = { 0.88f, 0.76f, 0.44f, 1.0f };
		static float sColPercCrank[4]   = { 0.96f, 0.68f, 0.14f, 1.0f };
		static float sColPercUpper[4]   = { 0.93f, 0.78f, 0.34f, 1.0f };
		static float sColPercCoupler[4] = { 0.86f, 0.66f, 0.32f, 1.0f };
		static float sColPercRodF[4]    = { 0.74f, 0.68f, 0.38f, 1.0f };
		static float sColPercLower[4]   = { 0.86f, 0.42f, 0.24f, 1.0f };
		static float sColPercBottle[4]  = { 0.28f, 0.80f, 0.96f, 1.0f };
		static float sColPercSail[4]    = { 0.94f, 0.96f, 0.98f, 1.0f };

		const float kCoulombFriction = 0.72f;
		const float kUpperFriction = 0.35f;
		const float kRestitution = 0.02f;

		// 1. Static ground plane (160m x 72m, spans x in [-60, +100], z in [-34.5, +37.5])
		{
			pbBoxShape* pGroundShape = new pbBoxShape;
			pGroundShape->setExtent( 80.0f, 0.5f, 36.0f );
			pGroundShape->setFriction( kCoulombFriction );
			pGroundShape->setRestitution( kRestitution );
			pGroundShape->setUserData( sColGround );

			pbBodyDesc gd;
			gd.mMass = 0.0f;
			gd.mPosition = pbVector( 20.0f, -0.5f, 1.5f );
			gd.mpShape = pGroundShape;

			pbBody* pGround = mpWorld->createBody( gd );
			assert( pGround != NULL );
			mBodies.push_back( pGround );
		}

		const float kBarHalfY = 0.095f;
		const float kBarHalfZ = 0.095f;
		const float kEndPad = 0.045f;

		// Shared origin height across all 4 initial phases {0, pi/2, pi, 3pi/2}
		const float kAllPhases[4] = { 0.0f, 0.5f * PB_PI, PB_PI, 1.5f * PB_PI };
		float minFootRelY = 0.0f;
		for ( int p = 0; p < 4; ++p )
		{
			for ( int side = 0; side < 2; ++side )
			{
				const float dir = ( side == 0 ) ? -1.0f : 1.0f;
				const LegNodes2D leg = solveLeg2D( kAllPhases[p], dir );
				if ( leg.F.y < minFootRelY )
					minFootRelY = leg.F.y;
			}
		}
		const float kOriginY = -minFootRelY + kBarHalfY + 0.03f;

		auto createBar = [&]( const Vec2& p0, const Vec2& p1, float zPos, float halfY, float halfZ,
			float mass, float* color, unsigned int collisionProfile, float friction,
			std::vector< pbBody* >& outBeast ) -> pbBody*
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
			outBeast.push_back( pBody );
			return pBody;
		};

		auto createTriangle = [&]( const Vec2& v0, const Vec2& v1, const Vec2& v2, float zPos,
			float halfY, float halfZ, float mass, float* color, unsigned int collisionProfile, float friction,
			std::vector< pbBody* >& outBeast ) -> pbBody*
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
			outBeast.push_back( pBody );
			return pBody;
		};

		auto addHinge = [&]( pbBody* b1, pbBody* b2, const Vec2& anchor2D, float zPos,
			bool motor = false, float targetVel = 0.0f, float maxTorque = 0.0f,
			bool enableLimit = false, float lowerLim = 0.0f, float upperLim = 0.0f )
		{
			pbRevoluteJointDesc jd;
			jd.mpBody1 = b1;
			jd.mpBody2 = b2;
			jd.mAnchor = pbVector( anchor2D.x, kOriginY + anchor2D.y, zPos );
			jd.mAxis = pbVector::kAxisZ;
			jd.mEnableMotor = motor;
			jd.mTargetVelocity = targetVel;
			jd.mMaxForce = maxTorque;
			jd.mEnableLimit = enableLimit;
			jd.mLowerLimit = lowerLim;
			jd.mUpperLimit = upperLim;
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

		// Shared leg-station builder (13 Holy Numbers + 3-team ground-colliding collision filter)
		// Unified pbWorld convention: +mTargetVelocity drives (omega_body1 - omega_body2).Z > 0
		// -> crank rotates CW (-1.8 rad/s) relative to chassis -> flat bottom stroke pushes -X -> walks +X
		auto buildLegsForChassis = [&]( pbBody* pChassis, float zCenter,
			const float* stationZ, const float* stationPhase, int numStations,
			float* colCrank, float* colUpper, float* colCoupler, float* colRodF, float* colLower,
			std::vector< pbBody* >& outBeast )
		{
			for ( int s = 0; s < numStations; ++s )
			{
				const float zStation = zCenter + stationZ[s];
				const float theta = stationPhase[s];
				const Vec2 O = { 0.0f, 0.0f };
				const Vec2 P = { kHolyM * kScale * std::cos( theta ), kHolyM * kScale * std::sin( theta ) };

				// Crank arm link m (shared by left & right legs at station s) - BLUE clears FootTri (1.64m) & LinkF (2.25m)
				pbBody* pCrank = createBar( O, P, zStation, 0.095f, 0.22f, 2.0f, colCrank, pbWorld::PB_PROFILE_BLUE, kUpperFriction, outBeast );
				addHinge( pChassis, pCrank, O, zStation, true, kCrankOmega, kCrankMaxTorque );

				const float zMirror = ( s < numStations / 2 ) ? 1.0f : -1.0f;
				for ( int side = 0; side < 2; ++side )
				{
					const float dir = ( side == 0 ) ? -1.0f : 1.0f;
					const float zLeg = zStation + zMirror * ( ( side == 0 ) ? -0.20f : 0.20f );
					const LegNodes2D n = solveLeg2D( theta, dir );

					// Decreasing mass/inertia down the load path (Chassis -> LinkC 2.6 -> FootTri 1.6)
					// eliminates torsional flutter at Hinge(LinkC, FootTri, D) on 4-iteration solvers.
					// 3-team profile assignment (RED/GREEN/BLUE) collides with ground (DEFAULT) with zero self-collision:
					//   RED   : Chassis, UpperTri (directly hinge-joined at A)
					//   GREEN : LinkC, LinkJ (360-deg XY clearance 0.687m)
					//   BLUE  : FootTri, LinkF (ball-joined at E), Crank (360-deg clearance >= 1.64m)
					//   NONE  : LinkK (straight coupler bounded between ground-colliding Crank P and LinkC D)
					pbBody* pUpperTri = createTriangle( n.A, n.B, n.C, zLeg, kBarHalfY, kBarHalfZ, 2.6f, colUpper, pbWorld::PB_PROFILE_RED, kUpperFriction, outBeast );
					pbBody* pLinkC    = createBar( n.A, n.D, zLeg, 0.115f, 0.140f, 2.6f, colUpper, pbWorld::PB_PROFILE_GREEN, kUpperFriction, outBeast );
					pbBody* pFootTri  = createTriangle( n.D, n.E, n.F, zLeg, 0.080f, 0.080f, 1.6f, colLower, pbWorld::PB_PROFILE_BLUE, kCoulombFriction, outBeast );
					pbBody* pLinkJ    = createBar( n.P, n.B, zLeg, kBarHalfY, kBarHalfZ, 1.2f, colCoupler, pbWorld::PB_PROFILE_GREEN, kUpperFriction, outBeast );
					pbBody* pLinkK    = createBar( n.P, n.D, zLeg, kBarHalfY, kBarHalfZ, 1.2f, colCoupler, pbWorld::PB_PROFILE_NO_COLLISION, kUpperFriction, outBeast );
					pbBody* pLinkF    = createBar( n.C, n.E, zLeg, kBarHalfY, kBarHalfZ, 1.2f, colRodF, pbWorld::PB_PROFILE_BLUE, kUpperFriction, outBeast );

					addHinge( pChassis, pUpperTri, n.A, zLeg );
					addHinge( pChassis, pLinkC,    n.A, zLeg );
					addHinge( pLinkC,   pFootTri,  n.D, zLeg );

					addBall( pCrank,    pLinkJ,    n.P, zLeg );
					addBall( pLinkJ,    pUpperTri, n.B, zLeg );
					addBall( pCrank,    pLinkK,    n.P, zLeg );
					addBall( pLinkK,    pLinkC,    n.D, zLeg );
					addBall( pUpperTri, pLinkF,    n.C, zLeg );
					addBall( pLinkF,    pFootTri,  n.E, zLeg );
				}
			}
		};

		// 2. Beast 1: Classic 8-leg Strandbeest (zCenter = -5.50m, 53 dynamic bodies)
		{
			const float kBeast1Z = -5.50f;
			pbBoxShape* pChassisShape = new pbBoxShape;
			pChassisShape->setExtent( kHolyA * kScale + 0.14f, 0.24f, 2.52f );
			pChassisShape->setFriction( kUpperFriction );
			pChassisShape->setRestitution( kRestitution );
			pChassisShape->setUserData( sColChassis );

			pbBodyDesc cd;
			cd.mMass = 16.0f;
			cd.mPosition = pbVector( 0.0f, kOriginY - 0.5f * kHolyL * kScale, kBeast1Z );
			cd.mLinearDamping = 0.10f;
			cd.mAngularDamping = 0.30f;
			cd.mpShape = pChassisShape;

			pbBody* pChassis = mpWorld->createBody( cd );
			assert( pChassis != NULL );
			mpWorld->setBodyCollisionProfile( pChassis, pbWorld::PB_PROFILE_RED );
			mBodies.push_back( pChassis );
			mBeast1Bodies.push_back( pChassis );
			mChassisBody = pChassis;

			const float kStationZ[4] = { -2.20f, -0.75f, 0.75f, 2.20f };
			const float kStationPhase[4] = { 0.0f, PB_PI, PB_PI, 0.0f };
			buildLegsForChassis( pChassis, kBeast1Z, kStationZ, kStationPhase, 4,
				sColCrank, sColUpper, sColCoupler, sColRodF, sColLower, mBeast1Bodies );
		}

		// 3. Beast 2: Animaris Percipiere (zCenter = +5.50m, 16 legs, PET stomach, 8 flapping sails, 113 dynamic bodies)
		{
			const float kPercCenterZ = 5.50f;
			pbCompoundShape* pComp = new pbCompoundShape;
			pComp->setFriction( kUpperFriction );
			pComp->setRestitution( kRestitution );
			pComp->setUserData( sColPercFrame );

			auto addPart = [&]( float hx, float hy, float hz, float ox, float oy, float oz, float* col )
			{
				pbBoxShape* pSub = new pbBoxShape;
				pSub->setExtent( hx, hy, hz );
				pSub->setFriction( kUpperFriction );
				pSub->setRestitution( kRestitution );
				pSub->setUserData( col );
				pComp->addShape( pSub, pbTransform( pbMatrix::kIdentity, pbVector( ox, oy, oz ) ) );
			};

			// Main lower frame beam (dominant volume keeps CoM near origin across all engines)
			addPart( kHolyA * kScale + 0.14f, 0.22f, 4.90f, 0.0f, 0.0f, 0.0f, sColPercFrame );
			// Upper spine ridge beam
			addPart( 0.24f, 0.10f, 4.70f, 0.0f, 1.55f, 0.0f, sColPercFrame );
			// 4 vertical mast posts at midpoints between crank stations
			const float kMastZ[4] = { -3.90f, -1.30f, 1.30f, 3.90f };
			for ( int m = 0; m < 4; ++m )
				addPart( 0.09f, 0.68f, 0.09f, 0.0f, 0.84f, kMastZ[m], sColPercFrame );
			// 12 PET-bottle pneumatic "stomach" air tanks (2 rows x 6, strictly inside |x|<=0.37m and y>=0.94m)
			const float kBottleZ[6] = { -3.75f, -2.25f, -0.75f, 0.75f, 2.25f, 3.75f };
			for ( int b = 0; b < 6; ++b )
			{
				addPart( 0.11f, 0.11f, 0.42f, -0.26f, 1.05f, kBottleZ[b], sColPercBottle );
				addPart( 0.11f, 0.11f, 0.42f,  0.26f, 1.05f, kBottleZ[b], sColPercBottle );
			}

			pbBodyDesc cd;
			cd.mMass = 32.0f;
			cd.mPosition = pbVector( 0.0f, kOriginY - 0.5f * kHolyL * kScale, kPercCenterZ );
			cd.mLinearDamping = 0.10f;
			cd.mAngularDamping = 0.30f;
			cd.mpShape = pComp;

			pbBody* pPercChassis = mpWorld->createBody( cd );
			assert( pPercChassis != NULL );
			mpWorld->setBodyCollisionProfile( pPercChassis, pbWorld::PB_PROFILE_RED );
			mBodies.push_back( pPercChassis );
			mBeast2Bodies.push_back( pPercChassis );
			mPercipiereChassis = pPercChassis;

			const float kPercZ[8] = { -4.55f, -3.25f, -1.95f, -0.65f, 0.65f, 1.95f, 3.25f, 4.55f };
			const float kPercPhase[8] = {
				0.0f, 0.5f * PB_PI, PB_PI, 1.5f * PB_PI,
				1.5f * PB_PI, PB_PI, 0.5f * PB_PI, 0.0f
			};
			buildLegsForChassis( pPercChassis, kPercCenterZ, kPercZ, kPercPhase, 8,
				sColPercCrank, sColPercUpper, sColPercCoupler, sColPercRodF, sColPercLower, mBeast2Bodies );

			// 8 physically hinged flapping butterfly sail wings (4 symmetric Z-palindrome pairs)
			const float kWingZ[4] = { -3.25f, -1.30f, 1.30f, 3.25f };
			const float kWingPhase[4] = { 0.0f, 0.5f * PB_PI, 0.5f * PB_PI, 0.0f };
			const float kWingHalfLen = 0.775f;
			const float kWingHingeY = 1.48f;
			const float kDihedral = 0.66f; // ~38 deg upward V-shape clears UpperTri (+0.30m)
			for ( int k = 0; k < 4; ++k )
			{
				const float zWing = kPercCenterZ + kWingZ[k];
				for ( int s = 0; s < 2; ++s )
				{
					const float sideDir = ( s == 0 ) ? -1.0f : 1.0f;
					const float baseAng = ( sideDir > 0.0f ) ? kDihedral : ( PB_PI - kDihedral );
					const Vec2 anchor = { sideDir * 0.16f, kWingHingeY };

					pbBoxShape* pWingShape = new pbBoxShape;
					pWingShape->setExtent( kWingHalfLen, 0.035f, 0.78f );
					pWingShape->setFriction( kUpperFriction );
					pWingShape->setRestitution( kRestitution );
					pWingShape->setUserData( sColPercSail );

					pbBodyDesc wd;
					wd.mMass = 0.30f;
					wd.mPosition = pbVector(
						anchor.x + kWingHalfLen * std::cos( baseAng ),
						kOriginY + anchor.y + kWingHalfLen * std::sin( baseAng ),
						zWing );
					wd.mOrientation = pbMatRotationZ( baseAng );
					wd.mLinearDamping = 0.10f;
					wd.mAngularDamping = 0.35f;
					wd.mpShape = pWingShape;

					pbBody* pWing = mpWorld->createBody( wd );
					assert( pWing != NULL );
					mpWorld->setBodyCollisionProfile( pWing, pbWorld::PB_PROFILE_RED );
					mBodies.push_back( pWing );
					mBeast2Bodies.push_back( pWing );

					addHinge( pPercChassis, pWing, anchor, zWing, false, 0.0f, 0.0f, true, -0.35f, 0.35f );
					mSailWings.push_back( { pWing, baseAng, sideDir, kWingPhase[k] } );
				}
			}
		}

		if ( bResetView )
			fwSetViewLocation( 26.0f, 38.0f, 22.0f, 3.0f, 2.4f );
	}

	void step( float dt ) override
	{
		mSimTime += dt;
		if ( mPercipiereChassis && !mSailWings.empty() )
		{
			pbMatrix Rch;
			mPercipiereChassis->getOrientation( Rch );
			pbVector wCh;
			mPercipiereChassis->getAngularVelocity( wCh );
			const float amp = 0.24f;
			for ( const SailWing& w : mSailWings )
			{
				pbMatrix Rw;
				w.body->getOrientation( Rw );
				pbVector wCur;
				w.body->getAngularVelocity( wCur );
				const float curAng = std::atan2( pbVecDot( Rw.c1, Rch.c2 ), pbVecDot( Rw.c1, Rch.c1 ) );
				const float phaseArg = kCrankOmega * mSimTime + w.phase;
				const float tgtAng = w.baseAngle + w.sideDir * amp * std::sin( phaseArg );
				float err = tgtAng - curAng;
				while ( err > PB_PI ) err -= 2.0f * PB_PI;
				while ( err < -PB_PI ) err += 2.0f * PB_PI;
				const float wFf = w.sideDir * amp * kCrankOmega * std::cos( phaseArg );
				const float wDes = std::max( -1.6f, std::min( 1.6f, wFf + 3.0f * err ) );
				const pbVector wTgt = wCh + wDes * Rch.c3;
				w.body->setAngularVelocity( wCur + 0.30f * ( wTgt - wCur ) );
			}
		}
		pbBenchmark::step( dt );
	}

	const char* getName( void ) const override
	{
		return "Theo Jansen Strandbeest & Animaris Percipiere";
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
	pbBody* getPercipiereChassisBody() const { return mPercipiereChassis; }
	const std::vector< pbBody* >& getBeast1Bodies() const { return mBeast1Bodies; }
	const std::vector< pbBody* >& getBeast2Bodies() const { return mBeast2Bodies; }
	const std::vector< pbBody* >& getAllBodies() const { return mBodies; }

private:
	pbBody* mChassisBody = nullptr;
	pbBody* mPercipiereChassis = nullptr;
	std::vector< pbBody* > mBeast1Bodies;
	std::vector< pbBody* > mBeast2Bodies;
	std::vector< SailWing > mSailWings;
	float mSimTime = 0.0f;
};

#endif
