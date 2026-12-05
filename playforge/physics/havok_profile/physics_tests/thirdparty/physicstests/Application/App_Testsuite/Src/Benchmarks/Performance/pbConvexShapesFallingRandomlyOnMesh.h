#ifndef _PB_CONVEX_SHAPES_FALLING_RANDOMLY_ON_MESH_
#define _PB_CONVEX_SHAPES_FALLING_RANDOMLY_ON_MESH_


#include <Benchmarks/pbBenchmark.h>


class pbConvexShapesFallingRandomlyOnMesh : public pbBenchmark
{
public:
	pbConvexShapesFallingRandomlyOnMesh( pbWorld* pWorld, bool bResetView )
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

		static const int kSize = 40;
		for ( int i = 0; i < kSize; ++i )
		{
			for ( int k = 0; k < kSize; ++k )
			{
				pbPolytopeShape* pCoinShape = new pbPolytopeShape;
				pCoinShape->setCylinder( 0.5f, 0.5f, 8 );
				pCoinShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
				
				pbBodyDesc bodyDesc;
				bodyDesc.mMass = 1.0f;
				bodyDesc.mPosition = pbVector( -kSize + 2.0f * i, Random( 15.0f, 25.0f ), -kSize + 2.0f * k );
				bodyDesc.mOrientation = pbMatRotationX( PB_TO_RAD( 10.0f ) );
				bodyDesc.mLinearVelocity = pbVector( 0.0f, -5.0f, 0.0f );
				bodyDesc.mpShape = pCoinShape;

				pbBody* pCoinBody = mpWorld->createBody( bodyDesc );
				assert( pCoinBody != NULL );

				mBodies.push_back( pCoinBody );
			}
		}
			
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 100.0f, 45.0f, 20.0f );

	}


	const char* getName( void ) const
	{
		return "Convex shapes falling Randomly on mesh";
	}


	int getFrameCount( void ) const
	{
		return 500;
	}

	float Random( float lo, float hi ) const
	{
		float r = float( rand() );
		r /= RAND_MAX;
		r = ( hi - lo ) * r + lo;

		return r;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbConvexShapesFallingRandomlyOnMesh( pWorld, bResetView );
	}
	


};


#endif