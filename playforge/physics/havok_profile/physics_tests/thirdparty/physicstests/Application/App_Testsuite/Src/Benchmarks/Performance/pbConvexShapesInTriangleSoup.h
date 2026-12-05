#ifndef _PB_CONVEX_SHAPES_IN_TRIANGLE_SOUP_
#define _PB_CONVEX_SHAPES_IN_TRIANGLE_SOUP_


#include <Benchmarks/pbBenchmark.h>




class pbConvexShapesInTriangleSoup : public pbBenchmark
{
public:
	pbConvexShapesInTriangleSoup( pbWorld* pWorld, bool bResetView, bool useContinuous )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );
		mUseContinuous = useContinuous;

        pbBoxShape* pGroundShape = new pbBoxShape;
        pGroundShape->setExtent(75.0f,2.0f,75.0f);
        pGroundShape->setUserData(const_cast<float*>(FW_COLOR_BLACK));

        pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		float up = hkReal(rand())/RAND_MAX;
		groundDesc.mPosition = pbVector( 0.0f, -55.0f - 10.0f * up, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );



        int numTriangles = 2000;

        float xBound = 50;
        float yBound = 50;
        float zBound = 50;

        pbVector* vertices = new pbVector[numTriangles*3];
        unsigned int* indices = new unsigned int[numTriangles*3];

        for(int i = 0; i<numTriangles;++i){
            pbVector neighborhood = pbVector(randFloat(-xBound,xBound),randFloat(-yBound,yBound),randFloat(-yBound,yBound));
            pbVector v1 = pbVector(randFloat(-5.0f,5.0f),randFloat(-1.0f,1.0f),randFloat(-5.0f,5.0f)) + neighborhood;
            pbVector v2 = pbVector(randFloat(-5.0f,5.0f),randFloat(-1.0f,1.0f),randFloat(-5.0f,5.0f)) + neighborhood;
            pbVector v3 = pbVector(randFloat(-5.0f,5.0f),randFloat(-1.0f,1.0f),randFloat(-5.0f,5.0f)) + neighborhood;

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
		pbMeshShape* pMeshShape = new pbMeshShape;
		pMeshShape->setTriangles(numTriangles*3,vertices,numTriangles*3,indices);
        pMeshShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );
		pMeshShape->setFriction(0.0f);
		pMeshShape->setRestitution(0.0f);


        pbBodyDesc meshDesc;
        meshDesc.mMass     = 0.0f;
        meshDesc.mPosition = pbVector(0.0f,0.0f,0.0f);
        meshDesc.mpShape = pMeshShape;


        pbBody* pMeshBody = mpWorld->createBody(meshDesc);
        assert(pMeshBody != NULL);

        mBodies.push_back(pMeshBody);

        static const int kSize = 40;
        for ( int i = 0; i < kSize; ++i )
        {
            for ( int k = 0; k < kSize; ++k )
            {
                pbPolytopeShape* pCoinShape = new pbPolytopeShape;
                pCoinShape->setCylinder( 0.5f, 0.5f, 8 );
                pCoinShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
				pCoinShape->setRestitution(0.0f);

                pbBodyDesc bodyDesc;
                bodyDesc.mMass = 1.0f;
				float up = hkReal(rand())/RAND_MAX;
                bodyDesc.mPosition = pbVector( -kSize + 2.0f * i, 55.0f + 10.0f*up, -kSize + 2.0f * k );
                bodyDesc.mpShape = pCoinShape;
				if ( useContinuous )
				{
					bodyDesc.mQuality = PB_CRITICAL_QUALITY;
				}

                pbBody* pCoinBody = mpWorld->createBody( bodyDesc );
                assert( pCoinBody != NULL );

                mBodies.push_back( pCoinBody );
            }
        }


        // Create cage
        for(int i = 0; i < 4;++i){
            pbBoxShape* pCageShape1 = new pbBoxShape;
            pCageShape1->setExtent( 55.0f, 55.0f, 0.5f );
            pCageShape1->setFriction( 1.0f );
            pCageShape1->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );

            pbBodyDesc cageDesc1;
            cageDesc1.mMass = 0.0f;
            cageDesc1.mPosition = pbVecTransform(pbMatRotationY(i*(PB_PI/2)) ,pbVector( 0.0f, -5.0f,55.0f ));
            cageDesc1.mOrientation = pbMatRotationY(i*(PB_PI/2));
            cageDesc1.mpShape = pCageShape1;

            pbBody* pCageBody1 = mpWorld->createBody( cageDesc1 );
            assert( pCageBody1 != NULL );

            mBodies.push_back( pCageBody1 );
        }


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 140.0f, 45.0f, 45.0f,5.0f,15.0f);

	}


	const char* getName( void ) const
	{
		if ( mUseContinuous )
		{
			return "Convex shapes dropped in triangle soup (continuous)";
		}
		return "Convex shapes dropped in triangle soup";
	}


	int getFrameCount( void ) const
	{
		return 500;
	}

	template<bool USE_CONTINUOUS>
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbConvexShapesInTriangleSoup( pWorld, bResetView, USE_CONTINUOUS);
	}
	
private:
    char mName[256];
	bool mUseContinuous;

};


#endif