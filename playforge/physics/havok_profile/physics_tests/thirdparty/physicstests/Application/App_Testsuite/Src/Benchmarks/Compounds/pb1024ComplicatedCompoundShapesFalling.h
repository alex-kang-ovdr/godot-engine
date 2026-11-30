#ifndef _PB_1024_COMPLICATED_COMPOUND_SHAPES_FALLING_
#define _PB_1024_COMPLICATED_COMPOUND_SHAPES_FALLING_


#include <Benchmarks/pbBenchmark.h>


class pb1024ComplicatedCompoundShapesFalling : public pbBenchmark
{
public:
	pb1024ComplicatedCompoundShapesFalling( pbWorld* pWorld, bool bResetView )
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


		// Create 1024 falling capsules
		for ( int i = 0; i < 8; ++i )
		{
			for ( int j = 0; j < 4; ++j )
			{
				for ( int k = 0; k < 4; ++k )
				{
					float angle = 0.1f * PB_PI * static_cast< float >( rand() ) / RAND_MAX;

					pbCompoundShape* pCompoundShape = new pbCompoundShape;

					for ( int n = 0; n < 10; ++n )
					{
						pbTransform T;
						T.mBasis = pbMatrix::kIdentity;
						T.mOrigin = pbVector( 0.0f, -4.5f + 1.0f * n, 0.0f );

						pbPolytopeShape* pBoxShape = new pbPolytopeShape;
						pBoxShape->setBox( 1.0f, 0.25f, 0.25f );
						pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
						pCompoundShape->addShape( pBoxShape, T );
					}

					pbBodyDesc bodyDesc;
					bodyDesc.mMass = 1.0f;
					bodyDesc.mPosition = pbVector( -8.0f + 4.0f * j, 35.0f + 20.0f * i, -8.0f + 4.0f * k );
					bodyDesc.mOrientation = pbMatRotationX( angle );
					bodyDesc.mpShape = pCompoundShape;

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
		return "1024 complicated compound shapes falling into a basket";
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb1024ComplicatedCompoundShapesFalling( pWorld, bResetView );
	}
	


};


#endif