#ifndef _PB_TEAM_PROFILE_OVERLAP_TEST_
#define _PB_TEAM_PROFILE_OVERLAP_TEST_

#include <Benchmarks/pbBenchmark.h>
#include <algorithm>
#include <vector>

// Ported from TeamProfileOverlapTest.lua (CollisionProfile suite)
// - 3 stacked trigger floors (Y=18, 12, 6) querying box overlap by team channel each tick
// - Spawns Red/Green/Blue boxes every 0.3s (max 200, friction=0, restitution=0.5)
// - Boxes overlapping their matching team floor are frozen in place (Static + NoCollision)
// - Every 5.0s rotates floor team channels & colors and destroys/resets spawned boxes
class pbTeamProfileOverlapTest : public pbBenchmark
{
public:
	pbTeamProfileOverlapTest( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mChangeTimer( 0.0f )
	, mSpawnTimer( 0.3f )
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
			mFloorPos[i] = pbVector( 0.0f, kFloorY[i], 0.0f );
			pbBoxShape* pFloorShape = new pbBoxShape;
			pFloorShape->setExtent( 10.0f, 0.2f, 10.0f );
			pFloorShape->setFriction( 0.0f );
			pFloorShape->setRestitution( 0.5f );
			pFloorShape->setUserData( const_cast< float* >( teamColor( kProfiles[i], false ) ) );

			pbBodyDesc floorDesc;
			floorDesc.mMass = 0.0f;
			floorDesc.mPosition = mFloorPos[i];
			floorDesc.mpShape = pFloorShape;

			pbBody* pFloor = mpWorld->createBody( floorDesc );
			assert( pFloor != NULL );
			// Overlap floors do not physically block boxes; they catch matching team boxes via overlap query
			mpWorld->setBodyCollisionProfile( pFloor, pbWorld::PB_PROFILE_NO_COLLISION );

			mBodies.push_back( pFloor );
			mFloorBodies[i] = pFloor;
			mFloorShapes[i] = pFloorShape;
		}

		spawnWave();
		mSpawnTimer = 0.0f;

		if ( bResetView )
			fwSetViewLocation( 48.0f, 0.0f, 10.0f, 0.0f, 14.0f );
	}

	void step( float dt ) override
	{
		mChangeTimer += dt;
		mSpawnTimer += dt;

		if ( mBoxSpawnCount < 200 && mSpawnTimer >= 0.3f )
		{
			spawnWave();
			mSpawnTimer = 0.0f;
		}

		mpWorld->step( dt );

		// Per-floor channel box overlap query (mirrors GetPartBoundsInBoxByChannel)
		const pbVector queryHalf( 10.0f, 0.45f, 10.0f );
		std::vector<pbBody*> hits;
		for ( int i = 0; i < 3; ++i )
		{
			const unsigned int prof = static_cast< unsigned int >( ( ( i + mChangeStep ) % 3 ) + 1 );
			mpWorld->queryBoxOverlap( mFloorPos[i], queryHalf, prof, hits );
			for ( pbBody* hitBody : hits )
			{
				if ( !hitBody || hitBody == mFloorBodies[0] || hitBody == mFloorBodies[1] || hitBody == mFloorBodies[2] )
					continue;
				mpWorld->setBodyStaticNoCollision( hitBody );
				const pbShape* sh = hitBody->getShape();
				if ( sh )
					const_cast< pbShape* >( sh )->setUserData( const_cast< float* >( teamColor( prof, true ) ) );
			}
		}

		// Rotate channels & clear spawned boxes every 5.0s
		if ( mChangeTimer >= 5.0f )
		{
			mChangeStep = ( mChangeStep + 1 ) % 3;
			mChangeTimer = 0.0f;
			mBoxSpawnCount = 0;

			for ( int i = 0; i < 3; ++i )
			{
				const unsigned int prof = static_cast< unsigned int >( ( ( i + mChangeStep ) % 3 ) + 1 );
				mFloorShapes[i]->setUserData( const_cast< float* >( teamColor( prof, false ) ) );
			}

			// Destroy all spawned boxes (keep first 3 floor bodies)
			for ( size_t i = 3; i < mBodies.size(); ++i )
			{
				pbBody* pBody = mBodies[i];
				if ( !pBody ) continue;
				const pbShape* pShape = pBody->getShape();
				delete pShape;
				mpWorld->destroyBody( pBody );
			}
			mBodies.resize( 3 );
		}
	}

	const char* getName( void ) const override
	{
		return "TeamProfileOverlapTest";
	}

	int getFrameCount( void ) const override
	{
		return 1200;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbTeamProfileOverlapTest( pWorld, bResetView );
	}

private:
	static const float* teamColor( unsigned int profile, bool frozen )
	{
		static const float kRed[4]         = { 0.95f, 0.22f, 0.22f, 1.0f };
		static const float kGreen[4]       = { 0.18f, 0.88f, 0.32f, 1.0f };
		static const float kBlue[4]        = { 0.22f, 0.50f, 0.98f, 1.0f };
		static const float kRedFrozen[4]   = { 1.00f, 0.62f, 0.62f, 1.0f };
		static const float kGreenFrozen[4] = { 0.62f, 1.00f, 0.68f, 1.0f };
		static const float kBlueFrozen[4]  = { 0.62f, 0.80f, 1.00f, 1.0f };
		if ( profile == pbWorld::PB_PROFILE_RED )   return frozen ? kRedFrozen : kRed;
		if ( profile == pbWorld::PB_PROFILE_GREEN ) return frozen ? kGreenFrozen : kGreen;
		return frozen ? kBlueFrozen : kBlue;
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
			pBoxShape->setFriction( 0.0f );
			pBoxShape->setRestitution( 0.5f );
			pBoxShape->setUserData( const_cast< float* >( teamColor( kProfiles[i], false ) ) );

			pbBodyDesc bodyDesc;
			bodyDesc.mMass = 1.0f;
			// Slight deterministic X/Z spread per wave so frozen boxes form visible overlapping clusters
			const float jitterX = ( ( mBoxSpawnCount % 5 ) - 2 ) * 0.35f;
			const float jitterZ = ( ( ( mBoxSpawnCount / 5 ) % 5 ) - 2 ) * 0.35f;
			bodyDesc.mPosition = pbVector( kSpawnX[i] + jitterX, 30.0f, jitterZ );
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

	pbVector mFloorPos[3];
	pbBody* mFloorBodies[3];
	pbBoxShape* mFloorShapes[3];
	float mChangeTimer;
	float mSpawnTimer;
	int mChangeStep;
	int mBoxSpawnCount;
};

#endif
