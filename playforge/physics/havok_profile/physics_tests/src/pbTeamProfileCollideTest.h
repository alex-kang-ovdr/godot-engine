#ifndef _PB_TEAM_PROFILE_COLLIDE_TEST_
#define _PB_TEAM_PROFILE_COLLIDE_TEST_

#include <Benchmarks/pbBenchmark.h>
#include <algorithm>
#include <vector>

// Ported from TeamProfileCollideTest.lua (CollisionProfile suite)
// - 3 stacked floors (Y=18, 12, 6) with Red/Green/Blue collision profiles
// - Spawns Red/Green/Blue boxes every 1.5s (max 200, friction=0.85, restitution=0.15)
// - Rotates floor collision profiles & colors every 7.5s so stacks drop through
class pbTeamProfileCollideTest : public pbBenchmark
{
public:
	pbTeamProfileCollideTest( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mChangeTime( 0.0f )
	, mSpawnTime( 1.5f )
	, mChangeStep( 0 )
	, mBoxSpawnCount( 0 )
	{
		assert( pWorld != NULL );

		static const float kFloorY[3] = { 18.0f, 12.0f, 6.0f };
		static const unsigned int kProfiles[3] = {
			pbWorld::PB_PROFILE_RED,
			pbWorld::PB_PROFILE_GREEN,
			pbWorld::PB_PROFILE_BLUE
		};

		for ( int i = 0; i < 3; ++i )
		{
			pbBoxShape* pFloorShape = new pbBoxShape;
			pFloorShape->setExtent( 10.0f, 0.2f, 10.0f );
			pFloorShape->setFriction( 0.85f );
			pFloorShape->setRestitution( 0.15f );
			pFloorShape->setUserData( const_cast< float* >( teamColor( kProfiles[i] ) ) );

			pbBodyDesc floorDesc;
			floorDesc.mMass = 0.0f;
			floorDesc.mPosition = pbVector( 0.0f, kFloorY[i], 0.0f );
			floorDesc.mpShape = pFloorShape;

			pbBody* pFloor = mpWorld->createBody( floorDesc );
			assert( pFloor != NULL );
			mpWorld->setBodyCollisionProfile( pFloor, kProfiles[i] );

			mBodies.push_back( pFloor );
			mFloorBodies[i] = pFloor;
			mFloorShapes[i] = pFloorShape;
		}

		// Spawn first wave immediately so frame 0/1 already has visible dynamic bodies
		spawnWave();
		mSpawnTime = 0.0f;

		if ( bResetView )
			fwSetViewLocation( 48.0f, 0.0f, 10.0f, 0.0f, 14.0f );
	}

	void step( float dt ) override
	{
		mChangeTime += dt;
		mSpawnTime += dt;

		if ( mBoxSpawnCount < 200 && mSpawnTime >= 1.5f )
		{
			spawnWave();
			mSpawnTime = 0.0f;
		}

		if ( mChangeTime >= 7.5f )
		{
			mChangeStep = ( mChangeStep + 1 ) % 3;
			mChangeTime = 0.0f;

			for ( int i = 0; i < 3; ++i )
			{
				const unsigned int prof = static_cast< unsigned int >( ( ( i + mChangeStep ) % 3 ) + 1 );
				mFloorShapes[i]->setUserData( const_cast< float* >( teamColor( prof ) ) );
				mpWorld->setBodyCollisionProfile( mFloorBodies[i], prof );
			}
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "TeamProfileCollideTest";
	}

	int getFrameCount( void ) const override
	{
		return 1800;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbTeamProfileCollideTest( pWorld, bResetView );
	}

private:
	static const float* teamColor( unsigned int profile )
	{
		static const float kRed[4]   = { 0.95f, 0.22f, 0.22f, 1.0f };
		static const float kGreen[4] = { 0.18f, 0.88f, 0.32f, 1.0f };
		static const float kBlue[4]  = { 0.22f, 0.50f, 0.98f, 1.0f };
		if ( profile == pbWorld::PB_PROFILE_RED )   return kRed;
		if ( profile == pbWorld::PB_PROFILE_GREEN ) return kGreen;
		return kBlue;
	}

	void spawnWave()
	{
		static const float kSpawnX[3] = { -6.0f, 0.0f, 6.0f };
		static const unsigned int kProfiles[3] = {
			pbWorld::PB_PROFILE_RED,
			pbWorld::PB_PROFILE_GREEN,
			pbWorld::PB_PROFILE_BLUE
		};
		for ( int i = 0; i < 3; ++i )
		{
			if ( mBoxSpawnCount >= 200 ) break;
			pbBoxShape* pBoxShape = new pbBoxShape;
			pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
			pBoxShape->setFriction( 0.85f );
			pBoxShape->setRestitution( 0.15f );
			pBoxShape->setUserData( const_cast< float* >( teamColor( kProfiles[i] ) ) );

			pbBodyDesc bodyDesc;
			bodyDesc.mMass = 1.0f;
			bodyDesc.mPosition = pbVector( kSpawnX[i], 30.0f, 0.0f );
			bodyDesc.mpShape = pBoxShape;

			pbBody* pBox = mpWorld->createBody( bodyDesc );
			if ( pBox )
			{
				mpWorld->setBodyCollisionProfile( pBox, kProfiles[i] );
				mBodies.push_back( pBox );
				++mBoxSpawnCount;
			}
			else
			{
				delete pBoxShape;
			}
		}
	}

	pbBody* mFloorBodies[3];
	pbBoxShape* mFloorShapes[3];
	float mChangeTime;
	float mSpawnTime;
	int mChangeStep;
	int mBoxSpawnCount;
};

#endif
