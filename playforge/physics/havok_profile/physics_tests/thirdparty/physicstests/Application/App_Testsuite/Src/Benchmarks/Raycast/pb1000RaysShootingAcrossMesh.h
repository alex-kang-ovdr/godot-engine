#ifndef _PB_1000_RAYS_SHOOTING_ACROSS_MESH_
#define _PB_1000_RAYS_SHOOTING_ACROSS_MESH_


#include <Benchmarks/pbBenchmark.h>


class pb1000RaysShootingAcrossMesh : public pbBenchmark
{
public:
	enum { kMaxRays = 1001 };

	pb1000RaysShootingAcrossMesh( pbWorld* pWorld, bool bResetView )
		: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );


		//
		// Adjust world
		//
		mpWorld->setGravity( pbVector::kZero );



		//
		// Create ground mesh
		//
		pbMeshShape* pGroundShape = new pbMeshShape;
		pGroundShape->setHeightfield( 100.0f, 100.0f, 100, 100, 2.0f );
		pGroundShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );



		//
		// Allocate render buffers
		//
		mHitPoints.reserve( kMaxRays );
		mHitNormals.reserve( kMaxRays );
		mRays.reserve( 2 * kMaxRays );


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 150.0f, 135.0f, 35.0f );
	}


	const char* getName( void ) const
	{
		return "1000 rays shooting across a mesh";
	}


	int getFrameCount( void ) const
	{
		return 800;
	}


	void step( float dt ) 
	{
		// Delegate to base class
		pbBenchmark::step( dt );



		// Clear buffers (avoid unbounded vector growth across 800 frames)
		mHitPoints.clear();
		mHitNormals.clear();
		mRays.clear();

		// Cast rays in symmetric batch (parallel across worker threads in Jolt & Havok2025)
		pbVector starts[ kMaxRays ], ends[ kMaxRays ];
		pbWorldRayCastResult results[ kMaxRays ];
		for ( int i = 0; i < kMaxRays; ++i )
		{
			starts[ i ] = pbVector( -50.0f + 0.1f * i, 3.0f, -50.0f );
			ends[ i ]   = pbVector( -50.0f + 0.1f * i, 2.5f,  50.0f );
		}
		mpWorld->castRaysBatch( kMaxRays, starts, ends, results );
		for ( int i = 0; i < kMaxRays; ++i )
		{
			pbVector p = starts[ i ];
			pbVector q = ends[ i ];
			const pbWorldRayCastResult& result = results[ i ];
			if ( result.mHitTime < 1.0f )
			{
				assert( result.mHitTime != 0.0f );
				q = result.mHitPosition;
				mHitPoints.push_back( result.mHitPosition );
				mHitNormals.push_back( result.mHitNormal );
			}
			mRays.push_back( p );
			mRays.push_back( q );
		}
	}


	void draw( float dt ) const
	{
		// Draw rays 
		assert( mHitPoints.size() == mHitNormals.size() );
		for ( std::size_t i = 0; i < mHitPoints.size(); ++i )
		{
			fwDrawPoint( FW_COLOR_RED, mHitPoints[ i ] );
			fwDrawLine( FW_COLOR_GREEN, mHitPoints[ i ], mHitPoints[ i ] + 0.25f * mHitNormals[ i ] );
		}

		assert( ( mRays.size() & 1 ) == 0 );
		for ( std::size_t i = 0; i < mRays.size() / 2; ++i )
		{
			fwDrawLine( FW_COLOR_YELLOW, mRays[ 2 * i ], mRays[ 2 * i + 1 ] );
		}


		// Delegate to base class
		pbBenchmark::draw( dt );
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb1000RaysShootingAcrossMesh( pWorld, bResetView );
	}


	std::vector< pbVector > mHitPoints;
	std::vector< pbVector > mHitNormals;
	std::vector< pbVector > mRays;

};


#endif