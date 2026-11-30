#ifndef _PB_HEAVY_BOXES_DROPPED_ON_CONVEX_SHAPES_
#define _PB_HEAVY_BOXES_DROPPED_ON_CONVEX_SHAPES_


#include <Benchmarks/pbBenchmark.h>


class pbHeavyBoxesDroppedOnConvexShapes: public pbBenchmark
{
public:
	pbHeavyBoxesDroppedOnConvexShapes( pbWorld* pWorld, bool bResetView, bool critical )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbMeshShape* pGroundShape = new pbMeshShape;
		pGroundShape->setPlane( 100.0f, 100.0f, 60, 60 );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.05f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );

		// Drop some coin shaped bodies onto the mesh
		static const int kSize = 40;
		for ( int i = 0; i < kSize; ++i )
		{
			for ( int k = 0; k < kSize; ++k )
			{
				pbPolytopeShape* pCoinShape = new pbPolytopeShape;
				pCoinShape->setCylinder( 0.5f, 0.5f, 8 );
				pCoinShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
				
				pbBodyDesc bodyDesc;
				if(critical)
					bodyDesc.mQuality = PB_CRITICAL_QUALITY;
				bodyDesc.mMass = 1.0f;
				float up = hkReal(rand())/RAND_MAX;
				bodyDesc.mPosition = pbVector( -kSize + 2.0f * i, 20.0f + up, -kSize + 2.0f * k );
				bodyDesc.mOrientation = pbMatRotationX( PB_TO_RAD( 10.0f ) );
				bodyDesc.mLinearVelocity = pbVector( 0.0f, -5.0f, 0.0f );
				bodyDesc.mpShape = pCoinShape;

				pbBody* pCoinBody = mpWorld->createBody( bodyDesc );
				assert( pCoinBody != NULL );

				mBodies.push_back( pCoinBody );
			}
		}


		for ( int i = 0; i < 10; ++i )
		{
			for ( int k = 0; k < 10; ++k )
			{
				pbBoxShape* pBoxShape = new pbBoxShape;
				pBoxShape->setExtent( 4.0f, 4.0f, 4.0f );
				pBoxShape->setUserData( const_cast< float* >( FW_COLOR_RED ) );

				pbBodyDesc bodyDesc;
				bodyDesc.mMass = 500.0f;
				bodyDesc.mPosition = pbVector( -kSize + 8.0f * i, 40.0f, -kSize + 8.0f * k );
				bodyDesc.mLinearVelocity = pbVector( 0.0f, -5.0f, 0.0f );
				bodyDesc.mpShape = pBoxShape;

				pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
				assert( pBoxBody != NULL );

				mBodies.push_back( pBoxBody );
			}
		}


		if(critical)
			sprintf(mName,"Convex shapes falling on mesh with heavy boxes falling on them Critical quality-Continous physics");
		else
			sprintf(mName,"Convex shapes falling on mesh with heavy boxes falling on them Normal quality");
		// Drop some large heave boxes 
			
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 100.0f, 45.0f, 20.0f );

	}


	const char* getName( void ) const
	{
		return mName;
	}

	float Random( float lo, float hi ) const
	{
		float r = float( rand() );
		r /= RAND_MAX;
		r = ( hi - lo ) * r + lo;

		return r;
	}


	int getFrameCount( void ) const
	{
		return 500;
	}

	template<bool critical>
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHeavyBoxesDroppedOnConvexShapes( pWorld, bResetView,critical );
	}
	
	char mName[128];

};


#endif