#ifndef _PB_HAVOK_FAST_CAR_RAGDOLL_STAIRS_H_
#define _PB_HAVOK_FAST_CAR_RAGDOLL_STAIRS_H_

#include "pbHavokDemoCommon.h"

// Ported from Havok 2025 SDK NpFastCarHittingRagdollsDemo + NpConstraintRagdollDemo
// High-speed CCD, extreme mass-ratio (1600kg car vs 2kg-24kg ragdoll limbs) & stair-fall stability test:
// - 16-step staircase with 12 ragdolls tumbling down onto the road
// - 12 ragdolls standing along a curbed road in front of a concrete backstop wall
// - 2 high-speed CCD cars (PB_CRITICAL_QUALITY, 1600kg, 42-48 m/s) slamming into the ragdolls
class pbHavokFastCarRagdollStairs : public pbBenchmark
{
public:
	pbHavokFastCarRagdollStairs( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mCar1( NULL )
	, mCar2( NULL )
	, mStepCount( 0 )
	{
		assert( pWorld != NULL );
		using namespace pbHavokDemo;

		// Road deck
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 48.0f, 0.5f, 22.0f ), pbMatrix::kIdentity, 0.7f, 0.05f, colorRoad() );

		// Sidewalk curbs flanking the road
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 0.15f,  6.5f ), pbVector( 42.0f, 0.15f, 2.5f ), pbMatrix::kIdentity, 0.65f, 0.05f, colorSidewalk() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 0.15f, -6.5f ), pbVector( 42.0f, 0.15f, 2.5f ), pbMatrix::kIdentity, 0.65f, 0.05f, colorSidewalk() );

		// Concrete backstop wall at +X = 24m (prevents high-speed cars & ragdolls from flying off)
		addStaticBox( mpWorld, mBodies, pbVector( 24.5f, 3.0f, 0.0f ), pbVector( 1.0f, 3.0f, 14.0f ), pbMatrix::kIdentity, 0.6f, 0.1f, colorWall() );
		// Side guard walls behind sidewalks
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 2.0f,  10.0f ), pbVector( 42.0f, 2.0f, 0.6f ), pbMatrix::kIdentity, 0.5f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 2.0f, -18.5f ), pbVector( 42.0f, 2.0f, 0.6f ), pbMatrix::kIdentity, 0.5f, 0.1f, colorWall() );

		// 16-step staircase on -Z side descending toward the road (NpConstraintRagdollDemo)
		const int kNumSteps = 16;
		const float stepRise = 0.34f;
		const float stepRun = 0.54f;
		const float stairWidth = 18.0f;
		for ( int s = 0; s < kNumSteps; ++s )
		{
			const float topY = ( s + 1 ) * stepRise;
			const float zCenter = -8.5f - s * stepRun - 0.5f * stepRun;
			addStaticBox(
				mpWorld, mBodies,
				pbVector( 2.0f, topY * 0.5f, zCenter ),
				pbVector( stairWidth * 0.5f, topY * 0.5f, stepRun * 0.52f ),
				pbMatrix::kIdentity, 0.6f, 0.05f, colorStair() );
		}
		// Top landing platform
		const float topLandingY = kNumSteps * stepRise;
		addStaticBox(
			mpWorld, mBodies,
			pbVector( 2.0f, topLandingY * 0.5f, -8.5f - kNumSteps * stepRun - 1.5f ),
			pbVector( stairWidth * 0.5f, topLandingY * 0.5f, 1.6f ),
			pbMatrix::kIdentity, 0.6f, 0.05f, colorStair() );

		// 12 ragdolls dismounting & tumbling down the 16-step staircase
		Rng rng( 2025078u );
		for ( int i = 0; i < 12; ++i )
		{
			const float rx = -5.5f + static_cast< float >( i ) * 1.35f;
			const float rz = -8.5f - ( kNumSteps - 1 - ( i % 3 ) ) * stepRun;
			const float ry = ( kNumSteps - ( i % 3 ) ) * stepRise + 0.25f;
			const pbVector nudge( rng.range( -0.5f, 0.5f ), 0.5f, rng.range( 2.8f, 4.6f ) );
			createHavokRagdoll( mpWorld, mBodies, pbVector( rx, ry, rz ), rng.range( -0.5f, 0.5f ), i, nudge );
		}

		// 12 ragdolls standing in two staggered target formations along the road
		for ( int i = 0; i < 12; ++i )
		{
			const int group = i / 6;
			const int local = i % 6;
			const float rx = ( group == 0 ? 4.0f : 14.0f ) + ( local % 3 ) * 1.9f;
			const float rz = -2.4f + ( local / 3 ) * 2.4f + ( group == 1 ? 1.0f : -0.6f );
			createHavokRagdoll( mpWorld, mBodies, pbVector( rx, 0.04f, rz ), -PB_PI * 0.5f + rng.range( -0.3f, 0.3f ), i + 3, pbVector::kZero );
		}

		// Build 2 high-speed CCD vehicles (compound chassis + cabin, 1600 kg, PB_CRITICAL_QUALITY)
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );
		mCar1 = createFastCar( pbVector( -28.0f, 0.72f, -1.2f ), engineCol );
		mCar2 = createFastCar( pbVector( -34.0f, 0.72f,  1.4f ), engineCol );

		if ( bResetView )
			fwSetViewLocation( 38.0f, 25.0f, 24.0f, 2.0f, 2.0f );
	}

	void step( float dt ) override
	{
		++mStepCount;

		// Launch Car 1 at frame 15 at 42 m/s (high-speed CCD smash into Group 1)
		if ( mStepCount == 15 && mCar1 )
		{
			mCar1->setLinearVelocity( pbVector( 42.0f, 0.0f, 0.0f ) );
		}
		// Keep Car 1 powered slightly before hitting wall
		if ( mStepCount > 15 && mStepCount < 70 && mCar1 )
		{
			pbVector v;
			mCar1->getLinearVelocity( v );
			if ( v.x > 10.0f && v.x < 40.0f )
			{
				v.x += 12.0f * dt;
				mCar1->setLinearVelocity( v );
			}
		}

		// Launch Car 2 at frame 180 at 48 m/s (second high-speed CCD smash)
		if ( mStepCount == 180 && mCar2 )
		{
			mCar2->setLinearVelocity( pbVector( 48.0f, 0.0f, 0.0f ) );
		}
		if ( mStepCount > 180 && mStepCount < 235 && mCar2 )
		{
			pbVector v;
			mCar2->getLinearVelocity( v );
			if ( v.x > 10.0f && v.x < 46.0f )
			{
				v.x += 14.0f * dt;
				mCar2->setLinearVelocity( v );
			}
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "Havok Fast Car Hitting Ragdolls & Stairs (CCD/Mass-Ratio)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHavokFastCarRagdollStairs( pWorld, bResetView );
	}

private:
	pbBody* createFastCar( const pbVector& pos, float* color )
	{
		using namespace pbHavokDemo;
		pbCompoundShape* pComp = new pbCompoundShape;
		pComp->setFriction( 0.35f );
		pComp->setRestitution( 0.1f );
		pComp->setUserData( color );

		// Lower body (4.4m long along X, 0.65m tall, 1.9m wide)
		pbBoxShape* pLower = new pbBoxShape;
		pLower->setExtent( 2.2f, 0.36f, 0.95f );
		pLower->setFriction( 0.35f );
		pLower->setRestitution( 0.1f );
		pLower->setUserData( color );
		pComp->addShape( pLower, pbTransform( pbMatrix::kIdentity, pbVector( 0.0f, 0.0f, 0.0f ) ) );

		// Upper cabin
		pbBoxShape* pCabin = new pbBoxShape;
		pCabin->setExtent( 1.05f, 0.32f, 0.82f );
		pCabin->setFriction( 0.35f );
		pCabin->setRestitution( 0.1f );
		pCabin->setUserData( color );
		pComp->addShape( pCabin, pbTransform( pbMatrix::kIdentity, pbVector( -0.25f, 0.62f, 0.0f ) ) );

		// Wedge bumper nose (throws ragdolls upward over hood)
		pbBoxShape* pNose = new pbBoxShape;
		pNose->setExtent( 0.45f, 0.20f, 0.92f );
		pNose->setFriction( 0.25f );
		pNose->setRestitution( 0.1f );
		pNose->setUserData( colorWheel() );
		pComp->addShape( pNose, pbTransform( pbMatRotationZ( -0.35f ), pbVector( 2.15f, -0.10f, 0.0f ) ) );

		pbBodyDesc desc;
		desc.mQuality = PB_CRITICAL_QUALITY;
		desc.mMass = 1600.0f;
		desc.mPosition = pos;
		desc.mLinearDamping = 0.02f;
		desc.mAngularDamping = 0.25f;
		desc.mpShape = pComp;

		pbBody* pBody = mpWorld->createBody( desc );
		assert( pBody != NULL );
		mBodies.push_back( pBody );
		return pBody;
	}

	pbBody* mCar1;
	pbBody* mCar2;
	int mStepCount;
};

#endif
