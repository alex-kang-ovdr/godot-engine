#ifndef _PB_FRICTION_APPLICATION_POINT_
#define _PB_FRICTION_APPLICATION_POINT_


#include <Benchmarks/pbBenchmark.h>


class pbFrictionApplicationPoint : public pbBenchmark
{
public:
	pbFrictionApplicationPoint( pbWorld* pWorld, bool bResetView )
		: pbBenchmark( pWorld )
	{
		assert( pWorld != NULL );
		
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
		pBoxShape->setExtent( 2.0f, 0.2f, 2.0f );
		pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc bodyDesc;
		bodyDesc.mMass = 1.0f;
		bodyDesc.mPosition = pbVector( -5.0f, 6.0f, 0.0f );
		bodyDesc.mOrientation = pbMatRotationX(PB_PI/4);
		bodyDesc.mLinearVelocity = pbVector(10.0f,0.0f,0.0f);
		bodyDesc.mpShape = pBoxShape;

		pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
		assert( pBoxBody != NULL );

		mBodies.push_back( pBoxBody );


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 155.0f, 20.0f );
	}


	const char* getName( void ) const
	{
		return "A tilted  box moving along the tilted axis";
	}

	int getFrameCount( void ) const
	{
		return 200;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbFrictionApplicationPoint( pWorld, bResetView );
	}
	


};


#endif