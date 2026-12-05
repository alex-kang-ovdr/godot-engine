#ifndef _PB_1024_TOOTHPICKS_IN_BASKET
#define _PB_1024_TOOTHPICKS_IN_BASKET


#include <Benchmarks/pbBenchmark.h>


class pb1024ToothpicksInBasket : public pbBenchmark
{
public:
	pb1024ToothpicksInBasket( pbWorld* pWorld, bool bResetView,bool critical )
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
		for ( int i = 0; i < 16; ++i )
		{
			for ( int j = 0; j < 8; ++j )
			{
				for ( int k = 0; k < 8; ++k )
				{
					/*
					// Create random vertices and scale them
					static const int kMaxVertices = 16;
					std::vector< pbVector > vertices;
					vertices.reserve( kMaxVertices );
					
					
					for ( int n = 0; n < kMaxVertices; ++n )
					{
						pbMatrix S = pbMatScale( 1.0f, 5.0f, 1.0f );

						float x = Random( -1.0f, 1.0f );
						float y = Random( -1.0f, 1.0f );
						float z = Random( -1.0f, 1.0f );
						pbVector v( x, y, z );
			
						vertices.push_back( pbVecTransform( S, v ) );
					}

					// Build the convex hull
					HullDesc hullDesc;
					hullDesc.mVcount = (unsigned int)vertices.size();
					hullDesc.mVertices = (const float*)&vertices[ 0 ];
					hullDesc.mVertexStride = sizeof( pbVector );
					hullDesc.mSkinWidth = 0.0f;
					hullDesc.mFlags = QF_TRIANGLES;

					HullResult hullResult;
					pbGetHullLibrary().CreateConvexHull( hullDesc, hullResult );
					assert( hullResult.m_OutputVertices > 0 && hullResult.mPolygons == false );
					*/


					// Create random convex shape
					pbPolytopeShape* pConvexShape = new pbPolytopeShape;
					pConvexShape->setCone( 0.1f, 5.0f, 8 );
					pConvexShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

					pbBodyDesc convexDesc;
					convexDesc.mMass = 1.0f;
					convexDesc.mPosition = pbVector( -8.0f + 2.0f * j, 15.0f + 15.0f * i, -8.0f + 2.0f * k );
					convexDesc.mOrientation = pbMatRotationX( (2*PB_PI*rand()/RAND_MAX) ) *pbMatRotationY( (2*PB_PI*rand()/RAND_MAX) ) * pbMatRotationZ( (2*PB_PI*rand()/RAND_MAX) );
					convexDesc.mpShape = pConvexShape;
					if(critical)
						convexDesc.mQuality = PB_CRITICAL_QUALITY;
					else
						convexDesc.mQuality = PB_DEBRIS_QUALITY;

					pbBody* pConeBody = mpWorld->createBody( convexDesc );
					assert( pConeBody != NULL );

					mBodies.push_back( pConeBody );


					// Release hull
					//pbGetHullLibrary().ReleaseResult( hullResult );
				}
			}
		}
		
		
		if(critical)
			sprintf(mName, "1024 toothpicks into a basket Critical quality-Continuos physics");
		else
			sprintf(mName,"1024 toothpicks into a basket Normal quality");
			
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 100.0f, 45.0f, 45.0f );

	}


	const char* getName( void ) const
	{
		return mName;
	}


	int getFrameCount( void ) const
	{
		return 500;
	}


	float Random( float lo, float hi ) const
	{
		float r = float( rand() );
		r /= RAND_MAX;
		r = ( hi - lo ) * r + lo;

		return r;
	}

	template<bool critical>
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb1024ToothpicksInBasket( pWorld, bResetView,critical );
	}
	

	char mName[128];
};


#endif