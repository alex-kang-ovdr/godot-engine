#ifndef _PB_COMPOUND_ASTEROIDS_
#define _PB_COMPOUND_ASTEROIDS_


#include <Benchmarks/pbBenchmark.h>


class pbCompoundAsteroids: public pbBenchmark
{
public:
	pbCompoundAsteroids( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );
		pWorld->setGravity(pbVector(0.0f,0.0f,0.0f));


		pbSphereShape * planetShape = new pbSphereShape;
		planetShape->setRadius(3.0f);
		planetShape->setUserData( const_cast<float*>(FW_COLOR_GRAY));

		pbBodyDesc planetDesc;
		planetDesc.mpShape = planetShape;
		planetDesc.mMass = (4.0f/3.0f)*3.0f*PB_PI*PB_PI*PB_PI;

		pbBody * planetBody = pWorld->createBody(planetDesc);
		assert(planetBody != 0);

		mBodies.push_back(planetBody);

		int numAsteroids = 20;
		int numSubShapes = 64;

		for( int i = 0; i<numAsteroids; ++i)
		{
			pbCompoundShape * asteroidShape = new pbCompoundShape;
			asteroidShape->setUserData((float*)pWorld->getWorldColor());

			for(int j = 0; j <numSubShapes;++j)
			{
				pbBoxShape * subShape = new pbBoxShape;
				float extent = (float)rand()/RAND_MAX *0.3f+0.05f;
				subShape->setExtent(extent,extent,extent);
				subShape->setUserData((float*)pWorld->getWorldColor());
				pbMatrix orientation = pbMatRotationX((float)rand()/RAND_MAX*90.0f) *pbMatRotationY((float)rand()/RAND_MAX*90.0f) *pbMatRotationZ((float)rand()/RAND_MAX*90.0f);
				pbVector origin((float)rand()/RAND_MAX*2.0f -1,(float)rand()/RAND_MAX*2.0f -1,(float)rand()/RAND_MAX*2.0f -1);
				asteroidShape->addShape(subShape, pbTransform(orientation,origin));
			}
			pbBodyDesc asteroidBodyDesc;
			asteroidBodyDesc.mPosition = 10.0f * pbVector(sinf((i*2*PB_PI)/numAsteroids),0.0f,cosf((i*2*PB_PI)/numAsteroids));
			asteroidBodyDesc.mAngularVelocity =pbVector((float)rand()/RAND_MAX,(float)rand()/RAND_MAX,(float)rand()/RAND_MAX);			
			asteroidBodyDesc.mLinearVelocity = 1.0f*pbVecCross(pbVector(0.0f,1.0f,0.0f),asteroidBodyDesc.mPosition);
			asteroidBodyDesc.mPosition -=  5.0f *asteroidBodyDesc.mLinearVelocity;
			asteroidBodyDesc.mpShape = asteroidShape;
			asteroidBodyDesc.mMass = 20.0f;

			pbBody * asteroidBody = pWorld->createBody(asteroidBodyDesc);
			assert(asteroidBody != NULL);

			mBodies.push_back(asteroidBody);


		}

		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 100.0f, 45.0f, 45.0f );

	}


	const char* getName( void ) const
	{
		return "Compound asteroids in space near a planet";
	}


	int getFrameCount( void ) const
	{
		return 600;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbCompoundAsteroids( pWorld, bResetView );
	}
};


#endif