#ifndef _PB_VARYING_RESTITUTION_
#define _PB_VARYING_RESTITUTION_


#include <Benchmarks/pbBenchmark.h>


class pbVaryingRestitution : public pbBenchmark
{
public:
	pbVaryingRestitution( pbWorld* pWorld, bool bResetView  )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 10.0f, 0.5f, 10.0f );
		pGroundShape->setRestitution( 1.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		for ( int i = 0; i < 5; ++i )
		{
			float restitution = 0.2f * ( i + 1 ) * 0.2f * ( i + 1 );

//			if ( pWorld->getType() == PB_AGEIA_WORLD )
//			{
//				restitution = 0.2f * ( i + 1 );
//			}


			pbSphereShape* pSphereShape = new pbSphereShape;
			pSphereShape->setRadius( 0.5f );
			pSphereShape->setRestitution( restitution );
			pSphereShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

			pbBodyDesc sphereDesc;
			sphereDesc.mMass = 1.0f;
			sphereDesc.mPosition = pbVector( -5.0f + 2.5f * i, 8.0f, 0.0f );
			sphereDesc.mpShape = pSphereShape;

			pbBody* pSphereBody = mpWorld->createBody( sphereDesc );
			assert( pSphereBody != NULL );

			mBodies.push_back( pSphereBody );
		}


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 0.0f, 25.0f );
	
	}


	const char* getName( void ) const
	{
		return "Varying restitution";
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbVaryingRestitution( pWorld, bResetView );
	}


};


#endif