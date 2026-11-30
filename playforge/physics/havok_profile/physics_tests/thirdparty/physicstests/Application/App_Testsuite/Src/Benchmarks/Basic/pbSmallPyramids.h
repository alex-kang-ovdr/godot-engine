#ifndef _PB_SMALL_PYRAMIDS_
#define _PB_SMALL_PYRAMIDS_


#include <Benchmarks/pbBenchmark.h>

class pbSmallPyramids : public pbBenchmark
{
public:
	pbSmallPyramids( pbWorld* pWorld, float e, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 250.0f, 0.5f, 250.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create pyramid
		static const int kSize = 5;
		pbVector rowStart( -kSize * e / 2.0f, 0.5f + e, 0.0f );

		for ( int i = 0; i < kSize; ++i )
		{
			pbVector position = rowStart;

			for ( int k = i; k < kSize; ++k )
			{
				//*
				pbBoxShape* pBoxShape = new pbBoxShape;
				pBoxShape->setExtent( e, e, e );
				pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
				/*/

				pbPolytopeShape* pBoxShape = new pbPolytopeShape;
				pBoxShape->setBox( e, e, e );
				pBoxShape->setUserData( const_cast< float* >( FW_COLOR_WHITE ) );
				//*/

				pbBodyDesc bodyDesc;
				bodyDesc.mMass = 10.0f;
				bodyDesc.mPosition = position;
				bodyDesc.mpShape = pBoxShape;

				pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
				assert( pBoxBody != NULL );

				mBodies.push_back( pBoxBody );

				position.x += 2.0f * e;
			}

			rowStart.x += e;
			rowStart.y += 2.0f * e;
		}
		

		// Save dimensions for debug string
		sprintf( mName, "Small pyramids %d [cm]", int( 2.0f * e * 100.0f ) );


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 5.0f, 0.0f, 20.0f );
	}


	const char* getName( void ) const
	{
		return mName;
	}


	int getFrameCount( void ) const
	{
		return 150;
	}


	template< int extent >
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbSmallPyramids( pWorld, extent / 100.0f, bResetView );
	}

	char mName[ 256 ];

};


#endif