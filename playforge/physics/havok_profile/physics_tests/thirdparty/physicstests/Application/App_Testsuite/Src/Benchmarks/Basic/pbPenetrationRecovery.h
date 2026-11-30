#ifndef _PB_PENETRATION_RECOVERY_
#define _PB_PENETRATION_RECOVERY_


#include <Benchmarks/pbBenchmark.h>


class pbPenetrationRecovery : public pbBenchmark
{
public:
	pbPenetrationRecovery( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		/*
		pbPolytopeShape* pGroundShape = new pbPolytopeShape;
		pGroundShape->setBox( 20.0f, 0.5f, 20.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );
		/*/
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 20.0f, 0.5f, 20.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );
		//*/

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create sticking box

		//*
		pbBoxShape* pBoxShape = new pbBoxShape;
		pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
		pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
		/*/

		pbPolytopeShape* pBoxShape = new pbPolytopeShape;
		pBoxShape->setBox( 0.5f, 0.5f, 0.5f );
		pBoxShape->setUserData( const_cast< float* >( FW_COLOR_WHITE ) );
		//*/
		

		pbBodyDesc bodyDesc;
		bodyDesc.mMass = 1.0f;
		bodyDesc.mPosition = pbVector( -5.0f, 0.1f, 0.0f );
		bodyDesc.mpShape = pBoxShape;

		pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
		assert( pBoxBody != NULL );

		mBodies.push_back( pBoxBody );


		// Create a sticking pyramid
		static const int kSize = 5;
		pbVector rowStart( 6.0f, 0.5f, 0.0f );

		for ( int i = 0; i < kSize; ++i )
		{
			pbVector position = rowStart;

			for ( int k = i; k < kSize; ++k )
			{
				//*
				pbBoxShape* pBoxShape = new pbBoxShape;
				pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
				pBoxShape->setUserData( const_cast< float* >( FW_COLOR_WHITE ) );
				/*/

				pbPolytopeShape* pBoxShape = new pbPolytopeShape;
				pBoxShape->setBox( 0.5f, 0.5f, 0.5f );
				pBoxShape->setUserData( const_cast< float* >( FW_COLOR_WHITE ) );
				//*/

				pbBodyDesc bodyDesc;
				bodyDesc.mMass = 10.0f;
				bodyDesc.mPosition = position;
				bodyDesc.mpShape = pBoxShape;

				pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
				assert( pBoxBody != NULL );

				mBodies.push_back( pBoxBody );

				position.x += 1.0f;
			}

			rowStart.x += 0.5f;
			rowStart.y += 0.5f;
		}


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 0.0f, 20.0f );
	}


	const char* getName( void ) const
	{
		return "Penetration recovery";
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbPenetrationRecovery( pWorld, bResetView );
	}
	


};


#endif