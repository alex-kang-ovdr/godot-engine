#ifndef _PB_CONVEX_SHAPES_FALLING_REGULARLY_ON_MESH_
#define _PB_CONVEX_SHAPES_FALLING_REGULARLY_ON_MESH_


#include <Benchmarks/pbBenchmark.h>


class pbConvexShapesFallingRegularlyOnMesh : public pbBenchmark
{
public:
	pbConvexShapesFallingRegularlyOnMesh( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbMeshShape* pGroundShape = new pbMeshShape;
		pGroundShape->setPlane( 120.0f, 120.0f, 60, 60 );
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
				float up = hkReal(rand())/RAND_MAX;

				bodyDesc.mPosition = pbVector( -kSize + 2.0f * i, 0.55f+up, -kSize + 2.0f * k );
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
		return "Convex shapes falling regularly on mesh";
	}


	int getFrameCount( void ) const
	{
		return 500;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbConvexShapesFallingRegularlyOnMesh( pWorld, bResetView );
	}
	


};


#endif