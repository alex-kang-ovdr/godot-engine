#ifndef _PB_200_RAYS_ON_CONVEX_SHAPES_
#define _PB_200_RAYS_ON_CONVEX_SHAPES_


#include <Benchmarks/pbBenchmark.h>


class pb200RaysOnConvexShapes : public pbBenchmark
{
public:
	enum { kMaxRays = 201 };

	pb200RaysOnConvexShapes( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

        z = -1.5f;
        v =  2.0f;
		//
		// Adjust world
		//
		mpWorld->setGravity( pbVector::kZero );
		// Create ground

		//
		// Create rotating sphere
		//
		pbSphereShape* pSphereShape = new pbSphereShape;
		pSphereShape->setRadius( 0.5f );
		pSphereShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc sphereDesc;
		sphereDesc.mMass = 1.0f;
		sphereDesc.mPosition = pbVector( -8.0f, 5.0f, 0.0f );
		sphereDesc.mAngularVelocity = pbVector( 1.0f, 1.0f, 1.0f );
		sphereDesc.mpShape = pSphereShape;

		pbBody* pSphereBody = mpWorld->createBody( sphereDesc );
		assert( pSphereBody != NULL );

		mBodies.push_back( pSphereBody );


		//
		// Create rotating capsule
		//
		pbCapsuleShape* pCapsuleShape = new pbCapsuleShape;
		pCapsuleShape->setRadius( 0.5f );
		pCapsuleShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc capsuleDesc;
		capsuleDesc.mMass = 1.0f;
		capsuleDesc.mPosition = pbVector( -4.0f, 5.0f, 0.0f );
		capsuleDesc.mAngularVelocity = pbVector( 1.0f, 1.0f, 1.0f );
		capsuleDesc.mpShape = pCapsuleShape;

		pbBody* pCapsuleBody = mpWorld->createBody( capsuleDesc );
		assert( pCapsuleBody != NULL );

		mBodies.push_back( pCapsuleBody );


		//
		// Create rotating box
		//
		pbBoxShape* pBoxShape = new pbBoxShape;
		pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
		pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc boxDesc;
		boxDesc.mMass = 1.0f;
		boxDesc.mPosition = pbVector( 0.0f, 5.0f, 0.0f );

		boxDesc.mAngularVelocity = pbVector( 1.0f, 1.0f, 1.0f );
		boxDesc.mpShape = pBoxShape;

		pbBody* pBoxBody = mpWorld->createBody( boxDesc );
		assert( pBoxBody != NULL );

		mBodies.push_back( pBoxBody );


		//
		// Create rotating cone polytope
		//
		pbPolytopeShape* pConeShape = new pbPolytopeShape;
		pConeShape->setCone( 0.5f, 1.0f, 16 );
		pConeShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc coneDesc;
		coneDesc.mMass = 1.0f;
		coneDesc.mPosition = pbVector( 4.0f, 5.0f, 0.0f );
		coneDesc.mAngularVelocity = pbVector( 1.0f, 1.0f, 1.0f );
		coneDesc.mpShape = pConeShape;

		pbBody* pConeBody = mpWorld->createBody( coneDesc );
		assert( pConeBody != NULL );

		mBodies.push_back( pConeBody );


		//
		// Create rotating cylinder polytope
		//
		pbPolytopeShape* pCylinderShape = new pbPolytopeShape;
		pCylinderShape->setCylinder( 0.5f, 1.0f, 16 );
		pCylinderShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc cylinderDesc;
		cylinderDesc.mMass = 1.0f;
		cylinderDesc.mPosition = pbVector( 8.0f, 5.0f, 0.0f );
		cylinderDesc.mAngularVelocity = pbVector( 1.0f, 1.0f, 1.0f );
		cylinderDesc.mpShape = pCylinderShape;

		pbBody* pCylinderBody = mpWorld->createBody( cylinderDesc );
		assert( pCylinderBody != NULL );

		mBodies.push_back( pCylinderBody );

		pbBoxShape * pGroundShape = new pbBoxShape();
		pGroundShape->setExtent(10.0f,1.0f,10.0f);
		pGroundShape->setUserData(const_cast< float* >( FW_COLOR_BLACK ) );
		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mAngularVelocity = pbVector( 1.0f, 1.0f, 1.0f );
		groundDesc.mpShape = pGroundShape;
		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );
		mBodies.push_back( pGroundBody );


		//
		// Allocate render buffers
		//
		mHitPoints.reserve( kMaxRays );
		mHitNormals.reserve( kMaxRays );
		mRays.reserve( 2 * kMaxRays );


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 45.0f, 20.0f );
	}


	const char* getName( void ) const
	{
		return "200 rays on some shapes";
	}


	int getFrameCount( void ) const
	{
		return 800;
	}


	void step( float dt ) 
	{
		// Clear buffers
		mHitPoints.clear();
		mHitNormals.clear();
		mRays.clear();


		// Delegate to base class
		pbBenchmark::step( dt );



		z += v * dt;

		if ( -1.5f >= z || z >= 1.5f )
		{
			v *= -1.0f;
		}
		

		// Cast some rays and visualize them
		for ( int i = 0; i < kMaxRays; ++i )
		{
			pbVector p( -10.0f + 0.1f * i, 10.0f, z );
			pbVector q( -10.0f + 0.1f * i,  0.0f, z );

			int body_count = (int)mBodies.size();
			for ( int k = 0; k < body_count-1; ++k )
			{
				pbBody* pBody = mBodies[ k ];
				assert( pBody != NULL );

				pbBodyRayCastResult result;
				pBody->castRay( result, p, q );
				
				if ( result.mHitTime < 1.0f )
				{
					q = result.mHitPosition;

					// Draw the hit position and normal 
					mHitPoints.push_back( result.mHitPosition );
					mHitNormals.push_back( result.mHitNormal );
				
					break;
				}
			}
			
			// Draw the ray
			mRays.push_back( p );
			mRays.push_back( q );
		}
	}


	void draw( float dt ) const
	{
		// Draw rays 
		assert( mHitPoints.size() == mHitNormals.size() );
		for ( std::size_t i = 0; i < mHitPoints.size(); ++i )
		{
			fwDrawPoint( FW_COLOR_RED, mHitPoints[ i ] );
			fwDrawLine( FW_COLOR_GREEN, mHitPoints[ i ], mHitPoints[ i ] + 0.25f * mHitNormals[ i ] );
		}

		assert( ( mRays.size() & 1 ) == 0 );
		for ( std::size_t i = 0; i < mRays.size() / 2; ++i )
		{
			fwDrawLine( FW_COLOR_YELLOW, mRays[ 2 * i ], mRays[ 2 * i + 1 ] );
		}


		// Delegate to base class
		pbBenchmark::draw( dt );
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb200RaysOnConvexShapes( pWorld, bResetView );
	}

    private:
        std::vector< pbVector > mHitPoints;
        std::vector< pbVector > mHitNormals;
        std::vector< pbVector > mRays;

        float z;
        float v;

};


#endif