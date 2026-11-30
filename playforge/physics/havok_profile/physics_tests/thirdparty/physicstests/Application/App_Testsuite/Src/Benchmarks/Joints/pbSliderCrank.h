#ifndef _PB_SLIDER_CRANK
#define _PB_SLIDER_CRANK


#include <Benchmarks/pbBenchmark.h>


class pbSliderCrank: public pbBenchmark
{
public:
	pbSliderCrank( pbWorld* pWorld, bool bResetView )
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

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create crank
		pbBoxShape* pCrankShape = new pbBoxShape;
		pCrankShape->setExtent( 0.5f, 2.0f, 0.5f );
		pCrankShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc crankDesc;
		crankDesc.mMass = 10.0f;
		crankDesc.mPosition = pbVector( 0.0f, 7.0f, 0.0f );
		crankDesc.mpShape = pCrankShape;

		pbBody* pCrankBody = mpWorld->createBody( crankDesc );
		assert( pCrankBody != NULL );

		mBodies.push_back( pCrankBody );

		pbRevoluteJointDesc crankJoint;
		crankJoint.mpBody1 = pGroundBody;
		crankJoint.mpBody2 = pCrankBody;
		crankJoint.mAnchor = pbVector( 0.0f, 5.0f, 0.0f );
		crankJoint.mAxis = pbVector::kAxisZ;
		crankJoint.mEnableMotor = true;
		crankJoint.mTargetVelocity = PB_PI;
		crankJoint.mMaxForce = 10000.0f;
		
		mpWorld->addRevoluteJoint( crankJoint );


		// Create follower
		pbBoxShape* pFollowerShape = new pbBoxShape;
		pFollowerShape->setExtent( 0.5f, 4.0f, 0.5f );
		pFollowerShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc followerDesc;
		followerDesc.mMass = 10.0f;
		followerDesc.mPosition = pbVector( 0.0f, 13.0f, 0.0f );
		followerDesc.mpShape = pFollowerShape;

		pbBody* pFollowerBody = mpWorld->createBody( followerDesc );
		assert( pFollowerBody != NULL );

		mBodies.push_back( pFollowerBody );

		pbRevoluteJointDesc followerJoint;
		followerJoint.mpBody1 = pCrankBody;
		followerJoint.mpBody2 = pFollowerBody;
		followerJoint.mAnchor = pbVector( 0.0f, 9.0f, 0.0f );
		followerJoint.mAxis = pbVector::kAxisZ;

		mpWorld->addRevoluteJoint( followerJoint );


		// Create piston
		pbBoxShape* pPistonShape = new pbBoxShape;
		pPistonShape->setExtent( 1.5f, 1.5f, 1.5f );
		pPistonShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc pistonDesc;
		pistonDesc.mMass = 10.0f;
		pistonDesc.mPosition = pbVector( 0.0f, 17.0f, 0.0f );
		pistonDesc.mpShape = pPistonShape;

		pbBody* pPistonBody = mpWorld->createBody( pistonDesc );
		assert( pPistonBody != NULL );

		mBodies.push_back( pPistonBody );

		pbRevoluteJointDesc pistonJoint1;
		pistonJoint1.mpBody1 = pFollowerBody;
		pistonJoint1.mpBody2 = pPistonBody;
		pistonJoint1.mAnchor = pbVector( 0.0f, 17.0f, 0.0f );
		pistonJoint1.mAxis = pbVector::kAxisZ;

		mpWorld->addRevoluteJoint( pistonJoint1 );

		pbPrismaticJointDesc pistonJoint2;
		pistonJoint2.mpBody1 = pGroundBody;
		pistonJoint2.mpBody2 = pPistonBody;
		pistonJoint2.mAnchor = pbVector( 0.0f, 17.0f, 0.0f );
		pistonJoint2.mAxis = pbVector::kAxisY;

		mpWorld->addPrismaticJoint( pistonJoint2 );


		// Create payload
		pbBoxShape* pLoadShape = new pbBoxShape;
		pLoadShape->setExtent( 1.5f, 1.5f, 1.5f );
		pLoadShape->setUserData( const_cast< float* >( FW_COLOR_RED ) );

		pbBodyDesc loadDesc;
		loadDesc.mMass = 5.0f;
		loadDesc.mPosition = pbVector( 0.0f, 23.0f, 0.0f );
		loadDesc.mpShape = pLoadShape;

		pbBody* pLoadBody = mpWorld->createBody( loadDesc );
		assert( pLoadBody != NULL );

		mBodies.push_back( pLoadBody );


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 40.0f, 0.0f, 30.0f, 0.0f, 15.0f );
	}


	const char* getName( void ) const
	{
		return "A slider crank";
	}


	int getFrameCount( void ) const
	{
		return 600;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbSliderCrank( pWorld, bResetView );
	}



};


#endif