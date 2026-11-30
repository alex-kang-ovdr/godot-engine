#ifndef _PB_SIMPLE_COMPOUND_SHAPE_FALLING_
#define _PB_SIMPLE_COMPOUND_SHAPE_FALLING_


#include <Benchmarks/pbBenchmark.h>


class pbSimpleCompoundShapeFalling : public pbBenchmark
{
public:
	pbSimpleCompoundShapeFalling( pbWorld* pWorld, bool bResetView )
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


		// Create falling cross
		pbCompoundShape* pCompoundShape = new pbCompoundShape;

		pbTransform T;
		T.mBasis = pbMatRotationZ( PB_TO_RAD( 45.0f ) );
		T.mOrigin = pbVector::kZero;

		pbPolytopeShape* pBoxShape1 = new pbPolytopeShape;
		pBoxShape1->setBox( 1.0f, 0.5f, 0.5f );
		pBoxShape1->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
		pCompoundShape->addShape( pBoxShape1, T );

		pbPolytopeShape* pBoxShape2 = new pbPolytopeShape;
		pBoxShape2->setBox( 0.5f, 1.0f, 0.5f );
		pBoxShape2->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
		pCompoundShape->addShape( pBoxShape2, T );

		pbBodyDesc bodyDesc;
		bodyDesc.mMass = 1.0f;
		bodyDesc.mPosition = pbVector( 0.0f, 8.0f, 0.0f );
		//bodyDesc.mOrientation = pbMatRotationX( PB_TO_RAD( 40.0f ) );
		bodyDesc.mpShape = pCompoundShape;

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
		return "Simple compound shape falling";
	}


	int getFrameCount( void ) const
	{
		return 200;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbSimpleCompoundShapeFalling( pWorld, bResetView );
	}
	


};


#endif