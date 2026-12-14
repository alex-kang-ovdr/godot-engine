#ifndef _PB_1000_RAYS_MOVING_OVER_MESH_
#define _PB_1000_RAYS_MOVING_OVER_MESH_


#include <Benchmarks/pbBenchmark.h>


class pb1000RaysMovingOverMesh: public pbBenchmark
{
public:
	enum { kMaxRays = 1001 };

	pb1000RaysMovingOverMesh( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

        z = -50.0f;
        v =  10.0f;

		//
		// Adjust world
		//
		mpWorld->setGravity( pbVector::kZero );


		const int numTriangles = 5000;
		pbVector* vertices = new pbVector[numTriangles*3];
		unsigned int* indices = new unsigned int[numTriangles*3];

		float xBound = 100.0f;
		float yBound = 10.0f;
		float zBound = 100.0f;

		for(int i = 0; i<numTriangles;++i){
			pbVector neighborhood = pbVector(randFloat(-xBound,xBound),randFloat(-yBound,yBound),randFloat(-zBound,zBound));
			float s = 5.0f;
			float s2 = 25.0f;
			pbVector v1 = pbVector(randFloat(-s,s),randFloat(-s,s),randFloat(-s,s)) + neighborhood;
			pbVector v2 = pbVector(randFloat(-s,s),randFloat(-s,s),randFloat(-s,s)) + neighborhood;
			pbVector v3 = pbVector(randFloat(-s2,s2),randFloat(-s,s),randFloat(-s2,s2)) + neighborhood;

			pbVector e1 = v2-v1;
			pbVector e2 = v3-v1;

			pbVector cross = pbVecCross(e1,e2);

			vertices[i*3] = v1;

			if(cross.y<0){
				vertices[i*3+1] = v3;
				vertices[i*3+2] = v2;
			}else{
				vertices[i*3+1] = v2;
				vertices[i*3+2] = v3;
			}

			indices[i*3] = i*3;
			indices[i*3+1] = i*3+1;
			indices[i*3+2] = i*3+2;
		}


		// Create mesh
		pbMeshShape* pGroundShape = new pbMeshShape;
		pGroundShape->setTriangles(numTriangles*3,vertices,numTriangles*3,indices);
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );
		pGroundShape->setFriction(0.0f);
		pGroundShape->setRestitution(0.0f);

		pGroundShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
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
			fwSetViewLocation( 150.0f, 45.0f, 35.0f );
	}


	const char* getName( void ) const
	{
		return "1000 rays moving over a mesh";
	}


	int getFrameCount( void ) const
	{
		return 800;
	}


	void step( float dt ) 
	{
		// Delegate to base class
		pbBenchmark::step( dt );

		// Clear buffers
		mHitPoints.clear();
		mHitNormals.clear();
		mRays.clear();

        


		z += v * dt;

		if ( -50.0f >= z || z >= 50.0f )
		{
			v *= -1.0f;
		}

		
		

		// Cast rays in symmetric batch (parallel across worker threads in Jolt & Havok2025)
		pbVector starts[ kMaxRays ], ends[ kMaxRays ];
		pbWorldRayCastResult results[ kMaxRays ];
		for ( int i = 0; i < kMaxRays; ++i )
		{
			starts[ i ] = pbVector( -50.0f + 0.1f * i,  100.0f, z );
			ends[ i ]   = pbVector( -80.0f + 0.1f * i, -100.0f, z + 70.0f );
		}
		mpWorld->castRaysBatch( kMaxRays, starts, ends, results );
		for ( int i = 0; i < kMaxRays; ++i )
		{
			pbVector p = starts[ i ];
			pbVector q = ends[ i ];
			const pbWorldRayCastResult& result = results[ i ];
			if ( result.mHitTime < 1.0f )
			{
				assert( result.mHitTime != 0.0f );
				q = result.mHitPosition;
				mHitPoints.push_back( result.mHitPosition );
				mHitNormals.push_back( result.mHitNormal );
			}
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
		return new pb1000RaysMovingOverMesh( pWorld, bResetView );
	}

    private:
        std::vector< pbVector > mHitPoints;
        std::vector< pbVector > mHitNormals;
        std::vector< pbVector > mRays;
        float z;
        float v;
	
};


#endif