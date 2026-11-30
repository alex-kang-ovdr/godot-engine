#ifndef _PB_CONTINUOUS_PHYSICS_TEST_
#define _PB_CONTINUOUS_PHYSICS_TEST_


#include <Benchmarks/pbBenchmark.h>


class pbContinuousPhysicsTest: public pbBenchmark
{
public:
	pbContinuousPhysicsTest( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbPolytopeShape* pGroundShape = new pbPolytopeShape;
		pGroundShape->setBox( 20.0f, 0.5f, 20.0f );
		pGroundShape->setFriction( 0.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create upper box
		pbBoxShape* pBoxShape1 = new pbBoxShape;
		pBoxShape1->setExtent( 0.5f, 0.5f, 0.5f );
		pBoxShape1->setFriction( 0.0f );
		pBoxShape1->setUserData( const_cast< float* >( FW_COLOR_WHITE ) );

		pbBodyDesc bodyDesc1;
		bodyDesc1.mQuality = PB_NORMAL_QUALITY;
		bodyDesc1.mMass = 1.0f;
		bodyDesc1.mPosition = pbVector( 0.0f, 8.0f, 0.0f );
		bodyDesc1.mLinearVelocity = pbVector( 5.0f, -1.0f, 0.0f );
		bodyDesc1.mpShape = pBoxShape1;

		pbBody* pBoxBody1 = mpWorld->createBody( bodyDesc1 );
		assert( pBoxBody1 != NULL );

		mBodies.push_back( pBoxBody1 );


		// Create lower box
		pbBoxShape* pBoxShape2 = new pbBoxShape;
		pBoxShape2->setExtent( 0.5f, 0.5f, 0.5f );
		pBoxShape2->setFriction( 0.0f );
		pBoxShape2->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc bodyDesc2;
		bodyDesc2.mQuality = PB_NORMAL_QUALITY;
		bodyDesc2.mMass = 1.0f;
		bodyDesc2.mPosition = pbVector( 0.0f, 4.0f, 0.0f );
		bodyDesc2.mLinearVelocity = pbVector( 5.0f, -1.0f, 0.0f );
		bodyDesc2.mpShape = pBoxShape2;

		pbBody* pBoxBody2 = mpWorld->createBody( bodyDesc2 );
		assert( pBoxBody2 != NULL );

		mBodies.push_back( pBoxBody2 );


		// Create joint
		pbRevoluteJointDesc jointDesc;
		jointDesc.mpBody1 = pBoxBody1;
		jointDesc.mpBody2 = pBoxBody2;
		jointDesc.mAnchor = pbVector( 0.0f, 6.0f, 0.0f );
		jointDesc.mAxis = pbVector::kAxisZ;

		mpWorld->addRevoluteJoint( jointDesc );


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 0.0f, 30.0f, 0.0f, 5.0f );
		
	}


	const char* getName( void ) const
	{
		return "Continuous physic test";
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbContinuousPhysicsTest( pWorld, bResetView );

	}



};


#endif