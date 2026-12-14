#ifndef _PB_1000_RAYS_SHOOTING_INTO_MATRIX_OF_BOXES_
#define _PB_1000_RAYS_SHOOTING_INTO_MATRIX_OF_BOXES_


#include <Benchmarks/pbBenchmark.h>


class pb1000RaysShootingIntoMatrixOfBoxes : public pbBenchmark
{
public:
	enum { kMaxRays = 1001 };

	pb1000RaysShootingIntoMatrixOfBoxes( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

        // Integrate rays
        y = 50.0f;
		v = 20.0f;
		//
		// Adjust world
		//
		mpWorld->setGravity( pbVector::kZero );


		//
		// Create some static shapes
		//
		for ( int i = 0; i < 20; ++i )
		{
			for ( int j = 0; j < 20; ++j )
			{
				for ( int k = 0; k < 8; ++k )
				{
					//pbPolytopeShape* pBoxShape = new pbPolytopeShape;
					//pBoxShape->setBox( 0.5f, 1.0f, 0.5f );
					
					pbBoxShape* pBoxShape = new pbBoxShape;
					pBoxShape->setExtent( 0.5f, 1.0f, 0.5f );

					pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

					pbBodyDesc bodyDesc;
					bodyDesc.mMass = 0.0f;
					bodyDesc.mPosition = pbVector( -50.0f + 5.0f * i, 5.0f * ( k + 1 ), -50.0f + 5.0f * j );
					bodyDesc.mpShape = pBoxShape;

					pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
					assert( pBoxBody != NULL );

					mBodies.push_back( pBoxBody );
				}
			}
		}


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
			fwSetViewLocation( 150.0f, 45.0f, 35.0f );
	}


	const char* getName( void ) const
	{
		return "1000 rays shooting into a matrix of boxes";
	}


	int getFrameCount( void ) const
	{
		return 800;
	}


	void step( float dt ) 
	{
		// Delegate to base class
		pbBenchmark::step( dt );

		// Clear buffers
		mHitPoints.clear();
		mHitNormals.clear();
		mRays.clear();




		if ( 0.0f >= y || y >= 50.0f )
		{
			v *= -1.0f;
		}

		y += v * dt;


		// Cast rays in symmetric batch (parallel across worker threads in Jolt & Havok2025)
		pbVector starts[ kMaxRays ], ends[ kMaxRays ];
		pbWorldRayCastResult results[ kMaxRays ];
		for ( int i = 0; i < kMaxRays; ++i )
		{
			starts[ i ] = pbVector( -50.0f + 0.1f * i,    y, -60.0f );
			ends[ i ]   = pbVector( -50.0f + 0.1f * i, 5.0f,  60.0f );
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
		return new pb1000RaysShootingIntoMatrixOfBoxes( pWorld, bResetView );
	}


	std::vector< pbVector > mHitPoints;
	std::vector< pbVector > mHitNormals;
	std::vector< pbVector > mRays;

private:
    float y;
    float v;
	
};


#endif