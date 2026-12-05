#ifndef _PB_DEBRIS_ON_UNEVEN_MESH_
#define _PB_DEBRIS_ON_UNEVEN_MESH_


#include <Benchmarks/pbBenchmark.h>


class pbDebrisOnUnevenMesh : public pbBenchmark
{
public:
	pbDebrisOnUnevenMesh( pbWorld* pWorld, bool bResetView, pbBodyQuality quality )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

        pbBoxShape* pGroundShape = new pbBoxShape;
        pGroundShape->setExtent(75.0f,2.0f,75.0f);
        pGroundShape->setUserData(const_cast<float*>(FW_COLOR_BLACK));

        pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );



		// Create mesh
		pbMeshShape* pMeshShape = new pbMeshShape;
		pMeshShape->setHeightfield( 120.0f, 120.0f, 120, 120,0.3f );
        pMeshShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );
        pMeshShape->setFriction(0.0f);


        pbBodyDesc meshDesc;
        meshDesc.mMass     = 0.0f;
        meshDesc.mPosition = pbVector(0.0f,20.0f,0.0f);
        meshDesc.mOrientation = pbMatRotationZ(-PB_PI/8.0f);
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
                pCoinShape->setFriction(0.0f);
				
				pbBodyDesc bodyDesc;
				bodyDesc.mMass = 1.0f;
				float up = hkReal(rand())/RAND_MAX;
				bodyDesc.mPosition = pbVector( -kSize + 2.0f * i, 40.0f + 10.0f * up, -kSize + 2.0f * k );
				bodyDesc.mpShape = pCoinShape;
                bodyDesc.mQuality = quality;

				pbBody* pCoinBody = mpWorld->createBody( bodyDesc );
				assert( pCoinBody != NULL );

				mBodies.push_back( pCoinBody );
			}
		}
			
        if(quality == PB_WELDING_QUALITY){
            sprintf(mName,"Convex object falling of bumpy plane Welding quality");
        } else if(quality == PB_DEBRIS_QUALITY){
            sprintf(mName,"Convex object falling of bumpy plane Debris quality");
        } else {
            sprintf(mName,"Convex object falling of bumpy plane Other quality");
        }

		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 110.0f, 40.0f, 15.0f);

	}


	const char* getName( void ) const
	{
		return mName;
	}


	int getFrameCount( void ) const
	{
		return 500;
	}

    template  <pbBodyQuality quality>
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbDebrisOnUnevenMesh( pWorld, bResetView,quality);
	}
	
private:
    char mName[256];

};


#endif