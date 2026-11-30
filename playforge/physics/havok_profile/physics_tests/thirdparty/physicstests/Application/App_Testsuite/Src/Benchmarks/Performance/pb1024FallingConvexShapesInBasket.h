#ifndef _PB_1024_FALLING_CONVEX_SHAPES_IN_BASKET_
#define _PB_1024_FALLING_CONVEX_SHAPES_IN_BASKET_


#include <Benchmarks/pbBenchmark.h>


class pb1024FallingConvexShapesInBasket: public pbBenchmark
{
public:
	pb1024FallingConvexShapesInBasket( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 100.0f, 0.5f, 100.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create cage
		pbBoxShape* pCageShape1 = new pbBoxShape;
		pCageShape1->setExtent( 10.0f, 10.0f, 0.5f );
		pCageShape1->setFriction( 1.0f );
		pCageShape1->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc cageDesc1;
		cageDesc1.mMass = 0.0f;
		cageDesc1.mPosition = pbVector( 0.0f, 11.0f, 10.0f );
		cageDesc1.mpShape = pCageShape1;

		pbBody* pCageBody1 = mpWorld->createBody( cageDesc1 );
		assert( pCageBody1 != NULL );

		mBodies.push_back( pCageBody1 );


		pbBoxShape* pCageShape2 = new pbBoxShape;
		pCageShape2->setExtent( 10.0f, 10.0f, 0.5f );
		pCageShape2->setFriction( 1.0f );
		pCageShape2->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc cageDesc2;
		cageDesc2.mMass = 0.0f;
		cageDesc2.mPosition = pbVector( 0.0f, 11.0f, -10.0f );
		cageDesc2.mpShape = pCageShape2;

		pbBody* pCageBody2 = mpWorld->createBody( cageDesc2 );
		assert( pCageBody2 != NULL );

		mBodies.push_back( pCageBody2 );


		pbBoxShape* pCageShape3 = new pbBoxShape;
		pCageShape3->setExtent( 0.5f, 10.0f, 10.0f );
		pCageShape3->setFriction( 1.0f );
		pCageShape3->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc cageDesc3;
		cageDesc3.mMass = 0.0f;
		cageDesc3.mPosition = pbVector( 10.0f, 11.0f, 0.0f );
		cageDesc3.mpShape = pCageShape3;

		pbBody* pCageBody3 = mpWorld->createBody( cageDesc3 );
		assert( pCageBody3 != NULL );

		mBodies.push_back( pCageBody3 );


		pbBoxShape* pCageShape4 = new pbBoxShape;
		pCageShape4->setExtent( 0.5f, 10.0f, 10.0f );
		pCageShape4->setFriction( 1.0f );
		pCageShape4->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc cageDesc4;
		cageDesc4.mMass = 0.0f;
		cageDesc4.mPosition = pbVector( -10.0f, 11.0f, 0.0f );
		cageDesc4.mpShape = pCageShape4;

		pbBody* pCageBody4 = mpWorld->createBody( cageDesc4 );
		assert( pCageBody4 != NULL );

		mBodies.push_back( pCageBody4 );




		// Create 1024 falling convex shapes
		for ( int i = 0; i < 4; ++i )
		{
			for ( int j = 0; j < 8; ++j )
			{
				for ( int k = 0; k < 8; ++k )
				{
					// Some boxes
					pbPolytopeShape* pBoxShape = new pbPolytopeShape;
					pBoxShape->setBox( 0.5f, 0.5f, 0.5f );
					pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

					pbBodyDesc boxDesc;
					boxDesc.mMass = 1.0f;
					boxDesc.mPosition = pbVector( -8.0f + 2.0f * j, 10.0f + 25.0f * i, -8.0f + 2.0f * k );
					boxDesc.mpShape = pBoxShape;

					pbBody* pBoxBody = mpWorld->createBody( boxDesc );
					assert( pBoxBody != NULL );

					mBodies.push_back( pBoxBody );


					// Some cones
					pbPolytopeShape* pConeShape = new pbPolytopeShape;
					pConeShape->setCone( 0.5f, 2.0f, 16 );
					pConeShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

					pbBodyDesc coneDesc;
					coneDesc.mQuality = PB_DEBRIS_QUALITY;
					coneDesc.mMass = 1.0f;
					coneDesc.mPosition = pbVector( -8.0f + 2.0f * j, 15.0f + 25.0f * i, -8.0f + 2.0f * k );
					coneDesc.mpShape = pConeShape;

					pbBody* pConeBody = mpWorld->createBody( coneDesc );
					assert( pConeBody != NULL );

					mBodies.push_back( pConeBody );


					// Some cylinders
					pbPolytopeShape* pCylinderShape = new pbPolytopeShape;
					pCylinderShape->setCylinder( 0.5f, 2.0f, 16 );
					pCylinderShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

					pbBodyDesc cylinderDesc;
					cylinderDesc.mQuality = PB_DEBRIS_QUALITY;
					cylinderDesc.mMass = 1.0f;
					cylinderDesc.mPosition = pbVector( -8.0f + 2.0f * j, 20.0f + 25.0f * i, -8.0f + 2.0f * k );
					cylinderDesc.mpShape = pCylinderShape;

					pbBody* pCylinderBody = mpWorld->createBody( cylinderDesc );
					assert( pCylinderBody != NULL );

					mBodies.push_back( pCylinderBody );


					// Some capsules
					pbCapsuleShape* pCapsuleShape = new pbCapsuleShape;
					pCapsuleShape->setRadius( 0.5f );
					pCapsuleShape->setHeight( 2.0f );
					pCapsuleShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

					pbBodyDesc capsuleDesc;
					capsuleDesc.mQuality = PB_DEBRIS_QUALITY;
					capsuleDesc.mMass = 1.0f;
					capsuleDesc.mPosition = pbVector( -8.0f + 2.0f * j, 25.0f + 25.0f * i, -8.0f + 2.0f * k );
					capsuleDesc.mpShape = pCapsuleShape;

					pbBody* pCapsuleBody = mpWorld->createBody( capsuleDesc );
					assert( pCapsuleBody != NULL );

					mBodies.push_back( pCapsuleBody );


					// Some spheres
					pbSphereShape* pSphereShape = new pbSphereShape;
					pSphereShape->setRadius( 0.5f );
					pSphereShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

					pbBodyDesc sphereDesc;
					sphereDesc.mQuality = PB_DEBRIS_QUALITY;
					sphereDesc.mMass = 1.0f;
					sphereDesc.mPosition = pbVector( -8.0f + 2.0f * j, 30.0f + 25.0f * i, -8.0f + 2.0f * k );
					sphereDesc.mpShape = pSphereShape;

					pbBody* pSphereBody = mpWorld->createBody( sphereDesc );
					assert( pSphereBody != NULL );

					mBodies.push_back( pSphereBody );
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
		return "1024 falling convex shapes into a basket";
	}


	int getFrameCount( void ) const
	{
		return 500;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb1024FallingConvexShapesInBasket( pWorld, bResetView );
	}
	


};


#endif