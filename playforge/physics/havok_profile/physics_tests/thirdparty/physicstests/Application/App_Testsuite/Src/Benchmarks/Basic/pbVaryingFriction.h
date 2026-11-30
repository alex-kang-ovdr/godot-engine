#ifndef _PB_VARYING_FRICTION_
#define _PB_VARYING_FRICTION_

#include <Benchmarks/pbBenchmark.h>



class pbVaryingFriction : public pbBenchmark
{
public:
	pbVaryingFriction( pbWorld* pWorld, float ex, float ey, float ez, float h,const char* postFix, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 40.0f, 0.5f, 40.0f );
		pGroundShape->setFriction( 0.6f );
		pGroundShape->setRestitution( 0.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create inclined plane
		pbBoxShape* pPlaneShape = new pbBoxShape;
		pPlaneShape->setExtent( 8.0f, 0.1f, 5.0f );
		pPlaneShape->setFriction( 1.0f );
		pPlaneShape->setRestitution( 0.0f );
		pPlaneShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

		pbBodyDesc planeDesc;
		planeDesc.mMass = 0.0f;
		planeDesc.mPosition = pbVector( 0.0f, 4.5f, 0.0f );
		planeDesc.mOrientation = pbMatRotationX( PB_TO_RAD( 40.0f ) );
		planeDesc.mpShape = pPlaneShape;

		pbBody* pPlaneBody = mpWorld->createBody( planeDesc );
		assert( pPlaneBody != NULL );

		mBodies.push_back( pPlaneBody );



		// Create sliding boxes
		for ( int i = 0; i < 5; ++i )
		{
			float friction = 0.2f * ( i + 1 ) *  0.2f * ( i + 1 );

			pbBoxShape* pBoxShape = new pbBoxShape;
			pBoxShape->setExtent( ex, ey, ez );
			pBoxShape->setFriction( friction );
			pBoxShape->setRestitution( 0.0f );
			pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

			pbBodyDesc boxDesc;
			boxDesc.mMass = 1.0f;
			boxDesc.mPosition = pbVector( -4.0f + 2.0f * i, 8.0f + h, -2.5f );
			boxDesc.mpShape = pBoxShape;

			pbBody* pBoxBody = mpWorld->createBody( boxDesc );
			assert( pBoxBody != NULL );

			mBodies.push_back( pBoxBody );

		}			
		
        sprintf(mName,"Varying friction %s",postFix);
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, -60.0f, 30.0f );

	}


	const char* getName( void ) const
	{
		return mName;
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	template< int ex, int ey, int ez, int h, char const *  postFix >
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbVaryingFriction( pWorld, ex / 100.0f, ey / 100.0f, ez / 100.0f, h / 100.0f, postFix, bResetView );
	}

private:
    char mName[256];

};


#endif






















