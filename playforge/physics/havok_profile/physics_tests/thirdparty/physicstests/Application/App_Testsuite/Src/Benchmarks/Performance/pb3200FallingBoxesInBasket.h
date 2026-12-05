#ifndef _PB_3200_FALLING_BOXES_IN_BASKET_
#define _PB_3200_FALLING_BOXES_IN_BASKET_


#include <Benchmarks/pbBenchmark.h>


class pb3200FallingBoxesInBasket: public pbBenchmark
{
public:
	pb3200FallingBoxesInBasket( pbWorld* pWorld, bool bResetView )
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
					bodyDesc.mQuality = PB_DEBRIS_QUALITY;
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
		return "3200 falling boxes into a basket";
	}


	int getFrameCount( void ) const
	{
		return 600;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb3200FallingBoxesInBasket( pWorld, bResetView );
	}
	


};


#endif