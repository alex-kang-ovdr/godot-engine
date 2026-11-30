#ifndef _PB_FRICTION_ON_VARYING_SLOPES_
#define _PB_FRICTION_ON_VARYING_SLOPES_


#include <Benchmarks/pbBenchmark.h>
#include <fw.h>


class pbFrictionOnVaryingSlopes: public pbBenchmark
{
public:
	pbFrictionOnVaryingSlopes( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 40.0f, 0.5f, 40.0f );
		pGroundShape->setFriction( 1.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );

		int numSlopes = 7;

		float delta = (PB_PI/4)/(numSlopes);
		float angle = delta;

		float  lowFriction[10]  = {0.08f, 0.18f, 0.30f, 0.42f, 0.54f, 0.66f, 0.84f, 1.0f, 1.0f, 1.0f};
		float  highFriction[10] = {0.15f, 0.25f, 0.39f, 0.50f, 0.63f, 0.79f, 1.0f, 1.0f, 1.0f, 1.0f};


		for(int i = 0; i < numSlopes; ++i)
		{

			pbBoxShape * pSlopeShape = new pbBoxShape;
			pSlopeShape->setExtent( 1.5f, 0.1f, 1.5f );
			pSlopeShape->setFriction( 1.0f );
			pSlopeShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );
		
			pbBodyDesc slopeDesc;
			slopeDesc.mMass = 0.0f;
			slopeDesc.mPosition = pbVector(-(numSlopes*2) +4.f * i, 5.0,0.0f);
			slopeDesc.mOrientation = pbMatRotationX(angle);
			slopeDesc.mpShape = pSlopeShape;
			

			pbBody * pSlopeBody = mpWorld->createBody(slopeDesc);
			assert(pSlopeBody != NULL);

			mBodies.push_back(pSlopeBody);


			pbBoxShape * pHighFrictionShape = new pbBoxShape;
			pHighFrictionShape->setExtent(0.5f,0.1f,0.5f);
			pHighFrictionShape->setFriction(highFriction[i]);
			pHighFrictionShape->setUserData(const_cast<float*>(pWorld->getWorldColor()));

			pbBodyDesc highFrictionBody;
			highFrictionBody.mpShape = pHighFrictionShape;
			highFrictionBody.mMass = 1.0f;
			highFrictionBody.mOrientation = pbMatRotationX(angle);
			pbVector highNormal = pbVecTransform(highFrictionBody.mOrientation, pbVector(0.0f,1.0f,0.0f));
			highFrictionBody.mPosition = pbVector(0.75f,0.0f,0.0f) +slopeDesc.mPosition +  0.20f* highNormal;
			
			pbBody * pHighFrictionBody = pWorld->createBody(highFrictionBody);
			assert(pHighFrictionBody != 0);

			mBodies.push_back(pHighFrictionBody);


			pbBoxShape * pLowFrictionShape = new pbBoxShape;
			pLowFrictionShape->setExtent(0.5f,0.1f,0.5f);
			pLowFrictionShape->setFriction(lowFriction[i]);
			pLowFrictionShape->setUserData(const_cast<float*>(pWorld->getWorldColor()));
			
			pbBodyDesc lowFrictionBody;
			lowFrictionBody.mpShape = pLowFrictionShape;
			lowFrictionBody.mMass = 1.0f;
			lowFrictionBody.mOrientation = pbMatRotationX(angle);
			pbVector lowNormal = pbVecTransform(lowFrictionBody.mOrientation, pbVector(0.0f,1.0f,0.0f));
			lowFrictionBody.mPosition = pbVector(-0.75f,0.0f,0.0f) +  slopeDesc.mPosition + 0.20f * lowNormal;

			pbBody * pLowFrictionBody = pWorld->createBody(lowFrictionBody);
			assert(pLowFrictionBody != 0);

			mBodies.push_back(pLowFrictionBody);
			angle += delta;
//			lowFriction += deltaLowFriction;
//			highFriction += deltaHighFriction;



		}


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 55.0f, 0.0f, 60.0f );
	}


	const char* getName( void ) const
	{
		return "Friction on varying slopes";
	}


	int getFrameCount( void ) const
	{
		return 250;
	}



	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbFrictionOnVaryingSlopes( pWorld, bResetView );
	}
	
};


#endif