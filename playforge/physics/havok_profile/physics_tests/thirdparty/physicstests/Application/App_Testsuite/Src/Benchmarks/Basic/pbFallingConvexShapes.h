#ifndef _PB_FALLING_CONVEX_SHAPES_
#define _PB_FALLING_CONVEX_SHAPES_



#include <Benchmarks/pbBenchmark.h>


class pbFallingConvexShapes : public pbBenchmark
{
public:
	pbFallingConvexShapes( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );
		mpWorld->showContacts();

		// Create ground
		pbMeshShape* pGroundShape = new pbMeshShape;
		pGroundShape->setPlane( 20.0f, 20.0f, 20, 20 );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, -0.01f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Drop a box shape
		pbBoxShape* pBoxShape = new pbBoxShape;
		pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
		pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc boxDesc;
		boxDesc.mMass = 1.0f;
		boxDesc.mPosition = pbVector( 5.0f, 6.0f, 5.0f );
		boxDesc.mpShape = pBoxShape;


 		pbBody* pBoxBody = mpWorld->createBody( boxDesc );
		assert( pBoxBody != NULL );

		mBodies.push_back( pBoxBody );


		// Drop a capsule shape
		pbCapsuleShape* pCapsuleShape = new pbCapsuleShape;
		pCapsuleShape->setRadius( 0.5f );
		pCapsuleShape->setHeight( 2.0f );
		pCapsuleShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

		pbBodyDesc capsuleDesc;
		capsuleDesc.mMass = 1.0f;
		capsuleDesc.mPosition = pbVector( 5.0f, 6.0f, -5.0f );
		capsuleDesc.mOrientation = pbMatRotationZ( PB_TO_RAD( 90.0f ) );
		capsuleDesc.mpShape = pCapsuleShape;


		pbBody* pCapsuleBody = mpWorld->createBody( capsuleDesc );
		assert( pCapsuleBody != NULL );

		mBodies.push_back( pCapsuleBody );


		// Drop a cylinder polytope shape
		pbPolytopeShape* pCylinderShape = new pbPolytopeShape;
		pCylinderShape->setCylinder( 0.5f, 2.0f, 16 );
		pCylinderShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

		pbBodyDesc cylinderDesc;
		cylinderDesc.mMass = 1.0f;
		cylinderDesc.mPosition = pbVector( -5.0f, 6.0f, -5.0f );
		cylinderDesc.mOrientation = pbMatRotationZ( PB_TO_RAD( 90.0f ) );
		cylinderDesc.mpShape = pCylinderShape;


		pbBody* pCylinderBody = mpWorld->createBody( cylinderDesc );
		assert( pCylinderBody != NULL );

		mBodies.push_back( pCylinderBody );


		// Drop a cone polytope shape
		pbPolytopeShape* pConeShape = new pbPolytopeShape;
		pConeShape->setCone( 0.5f, 2.0f, 16 );
		pConeShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

		pbBodyDesc coneDesc;
		coneDesc.mMass = 1.0f;
		coneDesc.mPosition = pbVector( -5.0f, 6.0f, 5.0f );
		coneDesc.mOrientation = pbMatRotationZ( PB_TO_RAD( 90.0f ) );
		coneDesc.mpShape = pConeShape;
		pbBody* pConeBody = mpWorld->createBody( coneDesc );
		assert( pConeBody != NULL );

		mBodies.push_back( pConeBody );

		// Drop an upright cone polytope shape in the center
		//pConeShape = new pbPolytopeShape;
		//pConeShape->setCone( 0.5f, 5.0f, 16 );
		//pConeShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

		//
		//coneDesc.mMass = 1.0f;
		//coneDesc.mPosition = pbVector( 0.0f, 2.5f, 0.0f );
		//coneDesc.mOrientation = pbMatrix::kIdentity;
		//coneDesc.mpShape = pConeShape;
		//pConeBody = mpWorld->createBody( coneDesc );
		//assert( pConeBody != NULL );

		//mBodies.push_back( pConeBody );





		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 0.0f, 40.0f );
	}


	const char* getName( void ) const
	{
		return "Falling convex shapes on triangle mesh plane";
	}


	int getFrameCount( void ) const
	{
		return 300;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbFallingConvexShapes( pWorld, bResetView );
	}


};



#endif