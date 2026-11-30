#ifndef _PB_1024_RANDOM_CONVEX_MESHES_IN_BASKET_
#define _PB_1024_RANDOM_CONVEX_MESHES_IN_BASKET_


#include <Benchmarks/pbBenchmark.h>


class pb1024RandomConvexMeshesInBasket: public pbBenchmark
{
public:
	pb1024RandomConvexMeshesInBasket( pbWorld* pWorld, bool bResetView )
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
		int numVertices = 8;
		std::vector<pbVector> vertices;
		vertices.resize(numVertices);
		for ( int i = 0; i < 16; ++i )
		{
			for ( int j = 0; j < 8; ++j )
			{
				for ( int k = 0; k < 8; ++k )
				{
					float angle = 0.2f * PB_PI * static_cast< float >( rand() ) / RAND_MAX;



					for(int v = 0; v < numVertices;++v)
					{
						pbVector vert((float)rand()/RAND_MAX * 2.0f - 1.0f,(float)rand()/RAND_MAX * 2.0f - 1.0f,(float)rand()/RAND_MAX * 2.0f - 1.0f);
						vertices[v] = vert;
					}


					//this combination of vertices makes physx 3.2 crash when calling mpCooking->cookConvexMesh(meshDesc,buf); in createBody
					//vertices[0] = pbVector(0.067155980 ,   -0.084734641,     -0.42184210  );
					//vertices[1] = pbVector(0.92539752,      -1.2483139,    -0.011215553);
					//vertices[2] = pbVector(1.4259316,     -0.64011049 ,     -1.0440533);
					//vertices[3] = pbVector(-1.2064730,      0.11156041,      0.47375408);



					pbPolytopeShape* pConvexShape = new pbPolytopeShape;
					pConvexShape->setConvexHull(numVertices,&vertices[0]);
					pConvexShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

					pbBodyDesc convexDesc;
					convexDesc.mQuality = PB_DEBRIS_QUALITY;
					convexDesc.mMass = 1.0f;
					convexDesc.mPosition = pbVector( -8.0f + 2.0f * j, 25.0f + 10.0f * i, -8.0f + 2.0f * k );
					convexDesc.mOrientation = pbMatRotationX( angle );
					convexDesc.mpShape = pConvexShape;

 					pbBody* pConvexBody = mpWorld->createBody( convexDesc );
					assert( pConvexBody != NULL );

					mBodies.push_back( pConvexBody );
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
		return "1024 random falling convex meshes";
	}


	int getFrameCount( void ) const
	{
		return 500;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb1024RandomConvexMeshesInBasket( pWorld, bResetView );
	}
	


};


#endif