#ifndef _PB_HAVOK_DEMO_COMMON_H_
#define _PB_HAVOK_DEMO_COMMON_H_

#include <Benchmarks/pbBenchmark.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace pbHavokDemo
{

// Deterministic PRNG (xorshift32) so all engines run identical initial setups
struct Rng
{
	uint32_t state;
	explicit Rng( uint32_t seed = 0x12345678u ) : state( seed ? seed : 1u ) {}

	uint32_t nextU32()
	{
		uint32_t x = state;
		x ^= x << 13;
		x ^= x >> 17;
		x ^= x << 5;
		state = x;
		return x;
	}

	float nextFloat()
	{
		return static_cast< float >( nextU32() & 0x00FFFFFFu ) / static_cast< float >( 0x01000000u );
	}

	float range( float lo, float hi )
	{
		return lo + ( hi - lo ) * nextFloat();
	}
};

inline float clampf( float v, float lo, float hi )
{
	return ( v < lo ) ? lo : ( ( v > hi ) ? hi : v );
}

inline pbVector rotateVec( const pbMatrix& R, const pbVector& v )
{
	return pbVector(
		R.c1.x * v.x + R.c2.x * v.y + R.c3.x * v.z,
		R.c1.y * v.x + R.c2.y * v.y + R.c3.y * v.z,
		R.c1.z * v.x + R.c2.z * v.y + R.c3.z * v.z );
}

inline pbVector rotateVecT( const pbMatrix& R, const pbVector& v )
{
	return pbVector(
		pbVecDot( R.c1, v ),
		pbVecDot( R.c2, v ),
		pbVecDot( R.c3, v ) );
}

inline pbVector clampVecLength( const pbVector& v, float maxLen )
{
	const float len = pbVecLength( v );
	if ( len > maxLen && len > 1e-6f )
		return v * ( maxLen / len );
	return v;
}

// Color palettes (static storage so pbShape::setUserData pointers remain valid)
inline float* colorFloorDark()   { static float c[4] = { 0.24f, 0.27f, 0.32f, 1.0f }; return c; }
inline float* colorFloorMid()    { static float c[4] = { 0.34f, 0.38f, 0.44f, 1.0f }; return c; }
inline float* colorRoad()        { static float c[4] = { 0.20f, 0.22f, 0.25f, 1.0f }; return c; }
inline float* colorSidewalk()    { static float c[4] = { 0.56f, 0.58f, 0.62f, 1.0f }; return c; }
inline float* colorWall()        { static float c[4] = { 0.46f, 0.49f, 0.55f, 1.0f }; return c; }
inline float* colorStair()       { static float c[4] = { 0.60f, 0.56f, 0.48f, 1.0f }; return c; }
inline float* colorRamp()        { static float c[4] = { 0.44f, 0.58f, 0.46f, 1.0f }; return c; }
inline float* colorTerrain()     { static float c[4] = { 0.32f, 0.46f, 0.36f, 1.0f }; return c; }
inline float* colorTerrainSand() { static float c[4] = { 0.52f, 0.47f, 0.37f, 1.0f }; return c; }
inline float* colorHead()        { static float c[4] = { 0.94f, 0.78f, 0.64f, 1.0f }; return c; }
inline float* colorPelvis()      { static float c[4] = { 0.18f, 0.28f, 0.48f, 1.0f }; return c; }
inline float* colorLeg()         { static float c[4] = { 0.26f, 0.36f, 0.58f, 1.0f }; return c; }
inline float* colorArm()         { static float c[4] = { 0.85f, 0.66f, 0.52f, 1.0f }; return c; }
inline float* colorWheel()       { static float c[4] = { 0.14f, 0.15f, 0.17f, 1.0f }; return c; }
inline float* colorCarRed()      { static float c[4] = { 0.92f, 0.22f, 0.18f, 1.0f }; return c; }
inline float* colorCarBlue()     { static float c[4] = { 0.18f, 0.52f, 0.94f, 1.0f }; return c; }
inline float* colorCarYellow()   { static float c[4] = { 0.95f, 0.76f, 0.16f, 1.0f }; return c; }
inline float* colorCarGreen()    { static float c[4] = { 0.22f, 0.78f, 0.42f, 1.0f }; return c; }
inline float* colorCarOrange()   { static float c[4] = { 0.96f, 0.48f, 0.14f, 1.0f }; return c; }
inline float* colorCarCyan()     { static float c[4] = { 0.16f, 0.80f, 0.88f, 1.0f }; return c; }
inline float* colorCrate()       { static float c[4] = { 0.82f, 0.56f, 0.24f, 1.0f }; return c; }
inline float* colorBoulder()     { static float c[4] = { 0.78f, 0.28f, 0.24f, 1.0f }; return c; }
inline float* colorSweeper()     { static float c[4] = { 0.95f, 0.62f, 0.12f, 1.0f }; return c; }
inline float* colorTrailer()     { static float c[4] = { 0.84f, 0.86f, 0.90f, 1.0f }; return c; }

inline float* teamPalette( int idx )
{
	switch ( idx % 6 )
	{
	case 0: return colorCarCyan();
	case 1: return colorCarOrange();
	case 2: return colorCarGreen();
	case 3: return colorCarYellow();
	case 4: return colorCarRed();
	default: return colorCarBlue();
	}
}

inline pbBody* addStaticBox(
	pbWorld* pWorld,
	std::vector< pbBody* >& bodies,
	const pbVector& pos,
	const pbVector& halfExtents,
	const pbMatrix& rot,
	float friction,
	float restitution,
	float* color )
{
	pbBoxShape* pShape = new pbBoxShape;
	pShape->setExtent( halfExtents );
	pShape->setFriction( friction );
	pShape->setRestitution( restitution );
	pShape->setUserData( color );

	pbBodyDesc desc;
	desc.mMass = 0.0f;
	desc.mPosition = pos;
	desc.mOrientation = rot;
	desc.mpShape = pShape;

	pbBody* pBody = pWorld->createBody( desc );
	assert( pBody != NULL );
	bodies.push_back( pBody );
	return pBody;
}

inline pbBody* addDynamicCapsule(
	pbWorld* pWorld,
	std::vector< pbBody* >& bodies,
	float mass,
	const pbVector& pos,
	const pbMatrix& rot,
	float radius,
	float height,
	float friction,
	float restitution,
	float linDamp,
	float angDamp,
	float* color,
	const pbVector& initVel = pbVector::kZero )
{
	pbCapsuleShape* pShape = new pbCapsuleShape;
	pShape->setRadius( radius );
	pShape->setHeight( height );
	pShape->setFriction( friction );
	pShape->setRestitution( restitution );
	pShape->setUserData( color );

	pbBodyDesc desc;
	desc.mMass = mass;
	desc.mPosition = pos;
	desc.mOrientation = rot;
	desc.mLinearVelocity = initVel;
	desc.mLinearDamping = linDamp;
	desc.mAngularDamping = angDamp;
	desc.mpShape = pShape;

	pbBody* pBody = pWorld->createBody( desc );
	assert( pBody != NULL );
	bodies.push_back( pBody );
	return pBody;
}

// Humanoid ragdoll modeled after Havok NpGameUtils::createRagdoll
// 11 dynamic capsule bodies + 10 joints (6 Spherical + 4 limited damped Revolute knees/elbows)
// Standing foot bottom is at baseOrigin.y (pelvis at baseOrigin.y + 0.96f)
struct RagdollInstance
{
	pbBody* pelvis;
	pbBody* torso;
	pbBody* head;
	pbBody* leftThigh;
	pbBody* rightThigh;
	pbBody* leftCalf;
	pbBody* rightCalf;
	pbBody* leftUpperArm;
	pbBody* rightUpperArm;
	pbBody* leftForearm;
	pbBody* rightForearm;
};

inline RagdollInstance createHavokRagdoll(
	pbWorld* pWorld,
	std::vector< pbBody* >& bodies,
	const pbVector& baseOrigin,
	float yawRad,
	int colorIdx,
	const pbVector& initVel = pbVector::kZero )
{
	const pbMatrix Rw = pbMatRotationY( yawRad );
	const pbMatrix Rz90 = pbMatRotationZ( PB_PI * 0.5f );
	const pbMatrix Rhoriz = Rw * Rz90;

	auto toWorld = [&]( const pbVector& localPos ) -> pbVector {
		return baseOrigin + rotateVec( Rw, localPos );
	};

	const float fric = 0.55f;
	const float rest = 0.05f;
	const float ld = 0.08f;
	const float ad = 0.35f;
	(void)colorIdx;
	float* engineCol = const_cast< float* >( pWorld->getWorldColor() );

	RagdollInstance r = {};

	// Pelvis (horizontal capsule, center Y = 0.96)
	const pbVector pPelvis( 0.0f, 0.96f, 0.0f );
	r.pelvis = addDynamicCapsule( pWorld, bodies, 22.0f, toWorld( pPelvis ), Rhoriz, 0.13f, 0.14f, fric, rest, ld, ad, engineCol, initVel );

	// Torso / Spine (vertical capsule, center Y = 1.32)
	const pbVector pTorso( 0.0f, 1.32f, 0.0f );
	r.torso = addDynamicCapsule( pWorld, bodies, 24.0f, toWorld( pTorso ), Rw, 0.165f, 0.24f, fric, rest, ld, ad, engineCol, initVel );

	// Head (vertical short capsule, center Y = 1.72)
	const pbVector pHead( 0.0f, 1.72f, 0.0f );
	r.head = addDynamicCapsule( pWorld, bodies, 5.0f, toWorld( pHead ), Rw, 0.125f, 0.04f, fric, rest, ld, ad, engineCol, initVel );

	// Thighs (vertical capsules, center Y = 0.67)
	const pbVector pLThigh( -0.11f, 0.67f, 0.0f );
	const pbVector pRThigh(  0.11f, 0.67f, 0.0f );
	r.leftThigh  = addDynamicCapsule( pWorld, bodies, 6.5f, toWorld( pLThigh ), Rw, 0.085f, 0.26f, fric, rest, ld, ad, engineCol, initVel );
	r.rightThigh = addDynamicCapsule( pWorld, bodies, 6.5f, toWorld( pRThigh ), Rw, 0.085f, 0.26f, fric, rest, ld, ad, engineCol, initVel );

	// Calves (vertical capsules, center Y = 0.25)
	const pbVector pLCalf( -0.11f, 0.25f, 0.0f );
	const pbVector pRCalf(  0.11f, 0.25f, 0.0f );
	r.leftCalf  = addDynamicCapsule( pWorld, bodies, 4.5f, toWorld( pLCalf ), Rw, 0.07f, 0.28f, fric, rest, ld, ad, engineCol, initVel );
	r.rightCalf = addDynamicCapsule( pWorld, bodies, 4.5f, toWorld( pRCalf ), Rw, 0.07f, 0.28f, fric, rest, ld, ad, engineCol, initVel );

	// Upper Arms (horizontal capsules out to sides at shoulder height Y = 1.48)
	const pbVector pLUArm( -0.35f, 1.48f, 0.0f );
	const pbVector pRUArm(  0.35f, 1.48f, 0.0f );
	r.leftUpperArm  = addDynamicCapsule( pWorld, bodies, 3.0f, toWorld( pLUArm ), Rhoriz, 0.062f, 0.18f, fric, rest, ld, ad, engineCol, initVel );
	r.rightUpperArm = addDynamicCapsule( pWorld, bodies, 3.0f, toWorld( pRUArm ), Rhoriz, 0.062f, 0.18f, fric, rest, ld, ad, engineCol, initVel );

	// Forearms (horizontal capsules)
	const pbVector pLFArm( -0.66f, 1.48f, 0.0f );
	const pbVector pRFArm(  0.66f, 1.48f, 0.0f );
	r.leftForearm  = addDynamicCapsule( pWorld, bodies, 2.0f, toWorld( pLFArm ), Rhoriz, 0.052f, 0.18f, fric, rest, ld, ad, engineCol, initVel );
	r.rightForearm = addDynamicCapsule( pWorld, bodies, 2.0f, toWorld( pRFArm ), Rhoriz, 0.052f, 0.18f, fric, rest, ld, ad, engineCol, initVel );

	auto addSpherical = [&]( pbBody* b1, pbBody* b2, const pbVector& localAnchor ) {
		pbSphericalJointDesc jd;
		jd.mpBody1 = b1;
		jd.mpBody2 = b2;
		jd.mAnchor = toWorld( localAnchor );
		pWorld->addSphericalJoint( jd );
	};

	auto addLimitedHinge = [&]( pbBody* b1, pbBody* b2, const pbVector& localAnchor, const pbVector& localAxis, float loRad, float hiRad, float dampTorque ) {
		pbRevoluteJointDesc jd;
		jd.mpBody1 = b1;
		jd.mpBody2 = b2;
		jd.mAnchor = toWorld( localAnchor );
		jd.mAxis = pbVecNormalize( rotateVec( Rw, localAxis ) );
		jd.mEnableLimit = true;
		jd.mLowerLimit = loRad;
		jd.mUpperLimit = hiRad;
		if ( dampTorque > 0.0f )
		{
			jd.mEnableMotor = true;
			jd.mTargetVelocity = 0.0f;
			jd.mMaxForce = dampTorque;
		}
		pWorld->addRevoluteJoint( jd );
	};

	// Spine & Neck
	addSpherical( r.pelvis, r.torso, pbVector( 0.0f, 1.09f, 0.0f ) );
	addSpherical( r.torso,  r.head,  pbVector( 0.0f, 1.59f, 0.0f ) );

	// Hips
	addSpherical( r.pelvis, r.leftThigh,  pbVector( -0.11f, 0.88f, 0.0f ) );
	addSpherical( r.pelvis, r.rightThigh, pbVector(  0.11f, 0.88f, 0.0f ) );

	// Knees (bend backward along +X axis)
	addLimitedHinge( r.leftThigh,  r.leftCalf,  pbVector( -0.11f, 0.46f, 0.0f ), pbVector::kAxisX, -0.05f, 2.15f, 6.0f );
	addLimitedHinge( r.rightThigh, r.rightCalf, pbVector(  0.11f, 0.46f, 0.0f ), pbVector::kAxisX, -0.05f, 2.15f, 6.0f );

	// Shoulders
	addSpherical( r.torso, r.leftUpperArm,  pbVector( -0.19f, 1.48f, 0.0f ) );
	addSpherical( r.torso, r.rightUpperArm, pbVector(  0.19f, 1.48f, 0.0f ) );

	// Elbows
	addLimitedHinge( r.leftUpperArm,  r.leftForearm,  pbVector( -0.50f, 1.48f, 0.0f ), pbVector::kAxisY, -0.05f, 2.10f, 4.0f );
	addLimitedHinge( r.rightUpperArm, r.rightForearm, pbVector(  0.50f, 1.48f, 0.0f ), pbVector::kAxisY, -2.10f, 0.05f, 4.0f );

	return r;
}

} // namespace pbHavokDemo

#endif
