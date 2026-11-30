#ifndef _PB_SLIDING_BOX_ON_WEDGE_WELDING_
#define _PB_SLIDING_BOx_ON_WEDGE_WELDING_


#include <Benchmarks/pbBenchmark.h>


class pbSlidingBoxOnWedgeWelding: public pbBenchmark
{
public:
	pbSlidingBoxOnWedgeWelding( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 50.0f, 0.5f, 50.0f );
		pGroundShape->setFriction( 0.8f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create inclined plane
		static const float kAngle = 10.0f;

		pbMeshShape* pPlaneShape = new pbMeshShape;
		pPlaneShape->setPlane( 2.0f, 40.0f, 2, 40 );
		pPlaneShape->setFriction( 0.0f );
		pPlaneShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc planeDesc;
		planeDesc.mMass = 0.0f;
		planeDesc.mPosition = pbVector( 0.0f, 5.0f, 0.0f );
		planeDesc.mOrientation = pbMatRotationX( PB_TO_RAD( kAngle ) );
		planeDesc.mpShape = pPlaneShape;

		pbBody* pPlaneBody = mpWorld->createBody( planeDesc );
		assert( pPlaneBody != NULL );

		mBodies.push_back( pPlaneBody );



		// Create upper sliding box
		pbBoxShape* pLoadShape = new pbBoxShape;
		pLoadShape->setExtent( 1.0f, 1.0f, 1.0f );
		pLoadShape->setFriction( 1.0f );
		pLoadShape->setUserData( const_cast< float* >( FW_COLOR_RED ) );

		pbVector loadLocalPos(0.0f,1.4f,-17.0f);
		
		pbBodyDesc loadDesc;
		loadDesc.mMass = 25.0f;
		loadDesc.mPosition = pbVecTransform(pbMatRotationX(PB_TO_RAD(kAngle)),loadLocalPos) + pbVector(0.0f,5.0f,0.0f);//pbVector( 0.0f, 6.5f + 17.0f * sinf( PB_TO_RAD( kAngle ) ), -16.9f );
		loadDesc.mOrientation = pbMatRotationX( PB_TO_RAD( kAngle ) );
		loadDesc.mpShape = pLoadShape;

		pbBody* pLoadBody = mpWorld->createBody( loadDesc );
		assert( pLoadBody != NULL );

		mBodies.push_back( pLoadBody );



		// Create back support box
		pbBoxShape* pBoxShape = new pbBoxShape;
		pBoxShape->setExtent( 0.5f, 0.2f, 0.2f );
		pBoxShape->setFriction( 1.0f );
		pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbVector backLocalPos(0.0f,0.2f,-17.8f);

		pbBodyDesc bodyDesc;
		bodyDesc.mMass = 1.0f;
		bodyDesc.mPosition = pbVecTransform(pbMatRotationX(PB_TO_RAD(kAngle)),backLocalPos) + pbVector(0.0f,5.0f,0.0f);//pbVector( 0.0f, 5.3f + 17.0f * sinf( PB_TO_RAD( kAngle ) ), -17.0f );
		bodyDesc.mOrientation = pbMatRotationX( PB_TO_RAD( kAngle ) );
		bodyDesc.mpShape = pBoxShape;
		bodyDesc.mQuality = PB_WELDING_QUALITY;

		pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
		assert( pBoxBody != NULL );

		mBodies.push_back( pBoxBody );

		// Create back support box
		pbPolytopeShape* pWedgeShape = new pbPolytopeShape;
		pWedgeShape->setWedge( 0.4f, 0.5f, 1.f);
		pWedgeShape->setFriction( 1.0f );
		pWedgeShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbVector wedgeLocalPos(0.0f,0.2f,-16.5f);
		pbBodyDesc wedgeDesc;
		wedgeDesc.mMass = 1.0f;
		wedgeDesc.mPosition = pbVecTransform(pbMatRotationX(PB_TO_RAD(kAngle)),wedgeLocalPos) + pbVector(0.0f,5.0f,0.0f);//pbVector( 0.0f, 5.3f + 17.0f * sinf( PB_TO_RAD( kAngle ) ), -17.0f );
		wedgeDesc.mOrientation =  pbMatRotationX( PB_TO_RAD( kAngle -90 ) ) * pbMatRotationY(PB_PI/2.0f) ;
		wedgeDesc.mpShape = pWedgeShape;
		wedgeDesc.mQuality = PB_WELDING_QUALITY;

		pbBody* pWedgeBody = mpWorld->createBody( wedgeDesc );
		assert( pWedgeBody != NULL );

		mBodies.push_back( pWedgeBody );



		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 40.0f, -90.0f, 30.0f );
	}


	const char* getName( void ) const
	{
		return "Box sliding on wedge on triangle mesh plane";
	}


	int getFrameCount( void ) const
	{
		return 600;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbSlidingBoxOnWedgeWelding( pWorld, bResetView );
	}
	


};


#endif