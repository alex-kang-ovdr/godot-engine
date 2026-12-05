#ifndef _PB_PYRAMID_BENCHMARK_
#define _PB_PYRAMID_BENCHMARK_


#include <Benchmarks/pbBenchmark.h>

class pbPyramidBenchmark : public pbBenchmark
{
public:
	pbPyramidBenchmark( pbWorld* pWorld, int count, int size, bool bResetView )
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




		for ( int n = 0; n < count; ++n )
		{
			pbVector rowStart( -size / 2.0f,  1.0f, -5.0f * ( count / 2 ) + 5.0f * n );

			for ( int i = 0; i < size; ++i )
			{
				pbVector position = rowStart;

				for ( int k = i; k < size; ++k )
				{

					pbBoxShape* pBoxShape = new pbBoxShape;
					pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
					pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
					pBoxShape->setRestitution(0.0f);

					pbBodyDesc bodyDesc;
					bodyDesc.mMass = 1.0f;
					bodyDesc.mPosition = position;
					bodyDesc.mpShape = pBoxShape;


					pbBody* pBoxBody;
					pBoxBody = mpWorld->createBody( bodyDesc );
					assert( pBoxBody != NULL );

					mBodies.push_back( pBoxBody );

					position.x += 1.125f;
				}

				rowStart.x += 0.5625;
				rowStart.y += 1.00f;
				
			}
		}

		// Save dimensions for debug string
		sprintf( mName, "%d pyramids of height %d", count, size );

	
		if ( bResetView )
			fwSetViewLocation( 90.0f, 90.0f, 20.0f );

	}


	const char* getName( void ) const
	{

		return mName;
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	template< int count, int size >
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbPyramidBenchmark( pWorld, count, size, bResetView );
	}

	char mName[ 256 ];

};


#endif