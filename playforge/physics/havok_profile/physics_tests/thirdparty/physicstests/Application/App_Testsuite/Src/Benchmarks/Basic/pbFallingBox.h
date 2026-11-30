#ifndef _PB_FALLING_BOX_
#define _PB_FALLING_BOX_


#include <Benchmarks/pbBenchmark.h>


class pbFallingBox : public pbBenchmark
{
public:
	pbFallingBox( pbWorld* pWorld, bool bResetView )
		: pbBenchmark( pWorld )
	{
		assert( pWorld != NULL );
		mpWorld->showContacts();
		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 20.0f, 0.5f, 20.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;
		pbBody* pGroundBody;
		pGroundBody= mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create falling box
		pbBoxShape* pBoxShape = new pbBoxShape;
		pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
		pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc bodyDesc;
		bodyDesc.mMass = 1.0f;
		bodyDesc.mPosition = pbVector( 0.0f, 8.0f, 0.0f );
		bodyDesc.mpShape = pBoxShape;


		pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
		assert( pBoxBody != NULL );

		mBodies.push_back( pBoxBody );




		
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 45.0f, 20.0f );
	}


	const char* getName( void ) const
	{
		return "A falling box";
	}

	int getFrameCount( void ) const
	{
		return 200;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbFallingBox( pWorld, bResetView );
	}
	


};


#endif