#ifndef _PB_3200_FALLING_BOXES_
#define _PB_3200_FALLING_BOXES_


#include <Benchmarks/pbBenchmark.h>


class pb3200FallingBoxes : public pbBenchmark
{
public:
	pb3200FallingBoxes( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 50.0f, 0.5f, 50.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create 3200 falling boxes
		for ( int i = 0; i < 50; ++i )
		{
			for ( int j = 0; j < 8; ++j )
			{
				for ( int k = 0; k < 8; ++k )
				{
					pbBoxShape* pBoxShape = new pbBoxShape;
					pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
					pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

					pbBodyDesc bodyDesc;
					bodyDesc.mMass = 1.0f;
					bodyDesc.mPosition = pbVector( -8.0f + 2.0f * j, 3.0f * i + 5.0f, -8.0f + 2.0f * k );
					bodyDesc.mpShape = pBoxShape;

					pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
					assert( pBoxBody != NULL );

					mBodies.push_back( pBoxBody );
				}
			}
		}

			
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 100.0f, 45.0f, 45.0f );

	}


	const char* getName( void ) const
	{
		return "3200 falling boxes";
	}


	int getFrameCount( void ) const
	{
		return 600;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb3200FallingBoxes( pWorld, bResetView );
	}
	


};


#endif