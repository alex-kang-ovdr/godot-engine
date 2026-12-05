#ifndef _PB_HAVOK_CHARACTER_STAIRS_AND_PUSHED_H_
#define _PB_HAVOK_CHARACTER_STAIRS_AND_PUSHED_H_

#include "pbHavokDemoCommon.h"

// Ported from Havok 2025 SDK NpStairClimbingDemo + NpPushedCharacterRbsDemo + NpRoughTerrainDemo
// Character controller stability & edge-case stress test:
// - 4 parallel staircases with varying step rise/run (gentle, standard, steep, irregular)
// - 3 sloped ramps (18 deg, 32 deg walkable; 46 deg unwalkable slide-down test)
// - 2 keyframed rotating sweeper bars + 12 heavy rolling boulders/crates pushing characters
// - 48 RigidBody capsule character controllers with ground/slope raycast + forward stair step-up assist
class pbHavokCharacterStairsAndPushed : public pbBenchmark
{
public:
	pbHavokCharacterStairsAndPushed( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mTime( 0.0f )
	{
		assert( pWorld != NULL );
		using namespace pbHavokDemo;

		// Arena floor (64m x 52m)
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 32.0f, 0.5f, 26.0f ), pbMatrix::kIdentity, 0.65f, 0.05f, colorFloorDark() );

		// Perimeter retaining walls
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 2.5f, -25.5f ), pbVector( 32.0f, 3.0f, 0.6f ), pbMatrix::kIdentity, 0.4f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 2.5f,  25.5f ), pbVector( 32.0f, 3.0f, 0.6f ), pbMatrix::kIdentity, 0.4f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( -31.5f, 2.5f, 0.0f ), pbVector( 0.6f, 3.0f, 26.0f ), pbMatrix::kIdentity, 0.4f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  31.5f, 2.5f, 0.0f ), pbVector( 0.6f, 3.0f, 26.0f ), pbMatrix::kIdentity, 0.4f, 0.1f, colorWall() );

		// 4 parallel staircases along -Z -> +Z (NpStairClimbingDemo)
		struct StairSpec { float xCenter; int steps; float rise; float run; bool irregular; };
		const StairSpec specs[4] = {
			{ -21.0f, 10, 0.20f, 0.58f, false }, // Gentle wide steps
			{ -12.5f, 12, 0.26f, 0.46f, false }, // Standard steps
			{  -4.0f, 14, 0.32f, 0.38f, false }, // Steep steps
			{   4.5f, 14, 0.26f, 0.42f, true  }  // Irregular alternating steps
		};

		for ( int st = 0; st < 4; ++st )
		{
			const StairSpec& sp = specs[st];
			float curZ = -17.0f;
			float curY = 0.0f;
			for ( int s = 0; s < sp.steps; ++s )
			{
				const float r = sp.irregular ? ( ( s & 1 ) ? sp.rise * 1.25f : sp.rise * 0.78f ) : sp.rise;
				const float d = sp.irregular ? ( ( s & 1 ) ? sp.run * 0.85f : sp.run * 1.15f ) : sp.run;
				curY += r;
				addStaticBox(
					mpWorld, mBodies,
					pbVector( sp.xCenter, curY * 0.5f, curZ + d * 0.5f ),
					pbVector( 3.2f, curY * 0.5f, d * 0.52f ),
					pbMatrix::kIdentity, 0.6f, 0.02f, colorStair() );
				curZ += d;
			}
			// Top platform + descending back ramp so characters loop smoothly
			addStaticBox(
				mpWorld, mBodies,
				pbVector( sp.xCenter, curY * 0.5f, curZ + 2.0f ),
				pbVector( 3.2f, curY * 0.5f, 2.0f ),
				pbMatrix::kIdentity, 0.6f, 0.02f, colorFloorMid() );
			// Back ramp down toward +Z
			const float rampLen = curY * 2.6f;
			const float rampAngle = atan2f( curY, rampLen );
			addStaticBox(
				mpWorld, mBodies,
				pbVector( sp.xCenter, curY * 0.5f - 0.12f, curZ + 4.0f + rampLen * 0.5f ),
				pbVector( 3.2f, 0.16f, sqrtf( curY * curY + rampLen * rampLen ) * 0.52f ),
				pbMatRotationX( rampAngle ), 0.6f, 0.02f, colorRamp() );
		}

		// 3 sloped ramps on +X side (18 deg, 32 deg, 46 deg)
		const float rampAnglesDeg[3] = { 18.0f, 32.0f, 46.0f };
		for ( int r = 0; r < 3; ++r )
		{
			const float rx = 13.5f + r * 6.5f;
			const float rad = PB_TO_RAD( rampAnglesDeg[r] );
			const float len = 9.0f;
			const float topY = sinf( rad ) * len;
			addStaticBox(
				mpWorld, mBodies,
				pbVector( rx, topY * 0.5f, -6.0f ),
				pbVector( 2.4f, 0.18f, len * 0.5f ),
				pbMatRotationX( -rad ), 0.55f, 0.02f, colorRamp() );
			// Top landing for each ramp
			addStaticBox(
				mpWorld, mBodies,
				pbVector( rx, topY * 0.5f, -6.0f + cosf( rad ) * len * 0.5f + 1.8f ),
				pbVector( 2.4f, topY * 0.5f, 1.8f ),
				pbMatrix::kIdentity, 0.6f, 0.02f, colorFloorMid() );
		}

		// 2 keyframed rotating sweeper bars across the central-south plaza (NpPushedCharacterRbsDemo)
		const pbVector sweeperPos[2] = { pbVector( -10.0f, 0.85f, 15.0f ), pbVector( 12.0f, 0.85f, 15.0f ) };
		const float sweeperOmega[2] = { 1.35f, -1.45f };
		for ( int sw = 0; sw < 2; ++sw )
		{
			pbBoxShape* pBar = new pbBoxShape;
			pBar->setExtent( 7.5f, 0.45f, 0.35f );
			pBar->setFriction( 0.35f );
			pBar->setRestitution( 0.15f );
			pBar->setUserData( colorSweeper() );

			pbBodyDesc bd;
			bd.mKeyframed = true;
			bd.mMass = 0.0f;
			bd.mPosition = sweeperPos[sw];
			bd.mAngularVelocity = pbVector( 0.0f, sweeperOmega[sw], 0.0f );
			bd.mpShape = pBar;
			pbBody* pSw = mpWorld->createBody( bd );
			assert( pSw != NULL );
			mBodies.push_back( pSw );
		}

		// 12 heavy rolling boulders & sliding crates that push characters on ramps and plaza
		Rng rng( 2025082u );
		for ( int i = 0; i < 12; ++i )
		{
			pbBody* pObs = NULL;
			if ( i < 6 )
			{
				pbSphereShape* pSph = new pbSphereShape;
				pSph->setRadius( 0.85f );
				pSph->setFriction( 0.45f );
				pSph->setRestitution( 0.25f );
				pSph->setUserData( colorBoulder() );

				pbBodyDesc sd;
				sd.mMass = 260.0f;
				sd.mPosition = pbVector( -20.0f + i * 7.5f, 5.2f, -3.0f + ( i % 2 ) * 4.0f );
				sd.mLinearVelocity = pbVector( rng.range( -3.0f, 3.0f ), 0.0f, rng.range( 3.0f, 7.0f ) );
				sd.mpShape = pSph;
				pObs = mpWorld->createBody( sd );
			}
			else
			{
				pbBoxShape* pBox = new pbBoxShape;
				pBox->setExtent( 0.75f, 0.75f, 0.75f );
				pBox->setFriction( 0.35f );
				pBox->setRestitution( 0.15f );
				pBox->setUserData( colorCrate() );

				pbBodyDesc bd;
				bd.mMass = 320.0f;
				bd.mPosition = pbVector( -16.0f + ( i - 6 ) * 6.5f, 1.0f, 11.0f );
				bd.mLinearVelocity = pbVector( rng.range( -4.0f, 4.0f ), 0.0f, rng.range( -4.0f, 4.0f ) );
				bd.mpShape = pBox;
				pObs = mpWorld->createBody( bd );
			}
			assert( pObs != NULL );
			mBodies.push_back( pObs );
			mHeavyObstacles.push_back( pObs );
		}

		// Spawn 48 RigidBody capsule character controllers across the 4 stairs, 3 ramps, and sweeper plaza
		const int kNumChars = 48;
		mCharacters.reserve( kNumChars );
		for ( int i = 0; i < kNumChars; ++i )
		{
			float cx = 0.0f;
			float cz = 0.0f;
			int laneMode = 0; // 0..3 = stairs, 4..6 = ramps, 7 = sweeper plaza
			if ( i < 24 )
			{
				laneMode = i % 4;
				cx = specs[laneMode].xCenter + rng.range( -1.6f, 1.6f );
				cz = -21.0f + static_cast< float >( i / 4 ) * 1.4f;
			}
			else if ( i < 36 )
			{
				laneMode = 4 + ( i % 3 );
				cx = 13.5f + static_cast< float >( i % 3 ) * 6.5f + rng.range( -1.1f, 1.1f );
				cz = -14.5f - static_cast< float >( ( i - 24 ) / 3 ) * 1.6f;
			}
			else
			{
				laneMode = 7;
				cx = -16.0f + static_cast< float >( i - 36 ) * 2.9f;
				cz = 14.0f + rng.range( -4.0f, 4.0f );
			}

			pbCapsuleShape* pCap = new pbCapsuleShape;
			pCap->setRadius( 0.32f );
			pCap->setHeight( 1.06f ); // Total height = 1.70m
			pCap->setFriction( 0.05f );
			pCap->setRestitution( 0.0f );
			pCap->setUserData( const_cast< float* >( mpWorld->getWorldColor() ) );

			pbBodyDesc cd;
			cd.mMass = 75.0f;
			cd.mInertiaScale = 200.0f;
			cd.mPosition = pbVector( cx, 1.1f, cz );
			cd.mLinearDamping = 0.05f;
			cd.mAngularDamping = 1.0f;
			cd.mpShape = pCap;

			pbBody* pChar = mpWorld->createBody( cd );
			assert( pChar != NULL );
			mBodies.push_back( pChar );

			CharAgent ag = {};
			ag.body = pChar;
			ag.laneMode = laneMode;
			ag.laneX = cx;
			ag.dirZ = 1.0f;
			ag.walkSpeed = 4.6f + rng.range( 0.0f, 1.6f );
			ag.phase = rng.range( 0.0f, 2.0f * PB_PI );
			mCharacters.push_back( ag );
		}

		if ( bResetView )
			fwSetViewLocation( 56.0f, 34.0f, 30.0f, 0.0f, 2.5f );
	}

	void step( float dt ) override
	{
		using namespace pbHavokDemo;
		mTime += dt;

		const float kHalfH = 0.85f; // radius(0.32) + height/2(0.53)
		const float kMaxStepUp = 0.42f;
		const float kWalkableCos = 0.78f; // ~38 deg max walkable slope (46 deg ramp slides down!)

		// Periodically nudge heavy boulders/crates so they keep challenging characters
		for ( size_t i = 0; i < mHeavyObstacles.size(); ++i )
		{
			pbBody* pObs = mHeavyObstacles[i];
			pbVector pos, vel;
			pObs->getPosition( pos );
			pObs->getLinearVelocity( vel );
			if ( pbVecLength( vel ) < 1.2f )
			{
				const float ang = mTime * 0.9f + static_cast< float >( i ) * 1.1f;
				vel.x += cosf( ang ) * 4.5f;
				vel.z += sinf( ang ) * 4.5f;
				pObs->setLinearVelocity( vel );
			}
		}

		for ( size_t i = 0; i < mCharacters.size(); ++i )
		{
			CharAgent& ch = mCharacters[i];
			pbBody* pBody = ch.body;

			pbVector pos, vel;
			pBody->getPosition( pos );
			pBody->getLinearVelocity( vel );

			// Upright character lock
			pBody->setOrientation( pbMatrix::kIdentity );
			pBody->setAngularVelocity( pbVector::kZero );

			// Flip patrol direction at ends of staircase / ramp lanes
			if ( ch.laneMode < 7 )
			{
				if ( pos.z > 12.0f ) ch.dirZ = -1.0f;
				else if ( pos.z < -20.5f ) ch.dirZ = 1.0f;
			}

			pbVector moveDir( 0.0f, 0.0f, ch.dirZ );
			if ( ch.laneMode < 7 )
			{
				// Gently keep character centered in its assigned stair/ramp lane
				moveDir.x = clampf( ( ch.laneX - pos.x ) * 0.35f, -0.5f, 0.5f );
				moveDir = pbVecNormalize( moveDir );
			}
			else
			{
				// Orbit the sweeper plaza so characters repeatedly get pushed by sweepers & crates
				const float ang = mTime * 0.7f + ch.phase;
				const pbVector target( cosf( ang ) * 14.0f, pos.y, 15.0f + sinf( ang ) * 6.5f );
				pbVector d = target - pos;
				d.y = 0.0f;
				moveDir = ( pbVecLength( d ) > 0.3f ) ? pbVecNormalize( d ) : pbVector( 1.0f, 0.0f, 0.0f );
			}

			// 1) Ground/slope probe castRay
			const pbVector gStart( pos.x, pos.y - kHalfH - 0.03f, pos.z );
			const pbVector gEnd(   pos.x, pos.y - kHalfH - 0.42f, pos.z );
			pbWorldRayCastResult gHit;
			mpWorld->castRay( gHit, gStart, gEnd );

			const bool hasSupport = ( gHit.mpBody != NULL && gHit.mpBody != pBody && gHit.mHitTime < 1.0f );
			const bool walkable = hasSupport && ( gHit.mHitNormal.y >= kWalkableCos );

			if ( walkable )
			{
				// Blend toward desired walking velocity (preserve some external push momentum!)
				const float blend = clampf( 9.5f * dt, 0.0f, 1.0f );
				vel.x += ( moveDir.x * ch.walkSpeed - vel.x ) * blend;
				vel.z += ( moveDir.z * ch.walkSpeed - vel.z ) * blend;

				// 2) Forward stair step-up probe (Havok NpStairClimbingDemo assist):
				// Raycast forward at ankle height; if blocked by a vertical riser, probe down from maxStepUp height
				const pbVector ankleStart = pbVector( pos.x, pos.y - kHalfH + 0.14f, pos.z ) + moveDir * 0.35f;
				const pbVector ankleEnd = ankleStart + moveDir * 0.42f;
				pbWorldRayCastResult stepFront;
				mpWorld->castRay( stepFront, ankleStart, ankleEnd );

				if ( stepFront.mpBody != NULL && stepFront.mpBody != pBody && stepFront.mHitTime < 1.0f && fabsf( stepFront.mHitNormal.y ) < 0.35f )
				{
					// Probe downward ahead of the riser to verify top of next step is within kMaxStepUp
					const pbVector topProbeStart = pbVector( pos.x, pos.y - kHalfH + kMaxStepUp + 0.12f, pos.z ) + moveDir * 0.52f;
					const pbVector topProbeEnd   = pbVector( pos.x, pos.y - kHalfH + 0.04f, pos.z ) + moveDir * 0.52f;
					pbWorldRayCastResult topHit;
					mpWorld->castRay( topHit, topProbeStart, topProbeEnd );

					if ( topHit.mpBody != NULL && topHit.mpBody != pBody && topHit.mHitTime < 1.0f && topHit.mHitNormal.y > 0.85f )
					{
						const float stepHeight = topHit.mHitPosition.y - ( pos.y - kHalfH );
						if ( stepHeight > 0.04f && stepHeight <= kMaxStepUp )
						{
							// Smooth upward climb impulse over the stair riser
							const float climbVy = clampf( sqrtf( 2.0f * 10.5f * ( stepHeight + 0.10f ) ), 2.2f, 4.6f );
							if ( vel.y < climbVy )
								vel.y = climbVy;
						}
					}
				}
			}
			else if ( hasSupport )
			{
				// Too steep (>38 deg, e.g. 46 deg ramp): slide down along slope normal
				const pbVector n = gHit.mHitNormal;
				const float vn = pbVecDot( vel, n );
				if ( vn < 0.0f )
					vel -= n * vn;
			}
			else
			{
				// Mild air control
				const float blend = clampf( 2.0f * dt, 0.0f, 1.0f );
				vel.x += ( moveDir.x * ch.walkSpeed - vel.x ) * blend;
				vel.z += ( moveDir.z * ch.walkSpeed - vel.z ) * blend;
			}

			vel = clampVecLength( vel, 18.0f );
			pBody->setLinearVelocity( vel );
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "Havok Character Stairs, Slopes & Pushed Stress (48 RBs)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHavokCharacterStairsAndPushed( pWorld, bResetView );
	}

private:
	struct CharAgent
	{
		pbBody* body;
		int laneMode;
		float laneX;
		float dirZ;
		float walkSpeed;
		float phase;
	};

	std::vector< CharAgent > mCharacters;
	std::vector< pbBody* > mHeavyObstacles;
	float mTime;
};

#endif
