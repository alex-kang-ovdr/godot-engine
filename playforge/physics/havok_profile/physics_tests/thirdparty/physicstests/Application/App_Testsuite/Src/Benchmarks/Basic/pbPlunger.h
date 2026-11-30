#ifndef _PB_PLUNGER_
#define _PB_PLUNGER_


#include <Benchmarks\pbBenchmark.h>


class pbPlunger : public pbBenchmark
{
public:
	pbPlunger(pbWorld * pWorld,bool bResetView, bool critical) : pbBenchmark( pWorld )
	{
		float coneRadius = 6.0f;
		float coneHeight = 10.0f;
		//Create inverted cone
		pbBody * pInvertedCone = CreateOpenCone(0.0f,coneRadius,coneHeight,pbVector(0.0f,10.0f,0.0f),pbMatRotationZ(PB_PI),const_cast<float*> (FW_COLOR_PURPLE),10,pWorld);
		mBodies.push_back(pInvertedCone);

		pbMeshShape * pGroundPlaneShape = new pbMeshShape;
		pGroundPlaneShape->setPlane(20,20,20,20);
		pGroundPlaneShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));

		pbBodyDesc groundDesc;
		groundDesc.mpShape = pGroundPlaneShape;
		groundDesc.mMass = 0;

		pbBody * pGroundPlane = mpWorld->createBody(groundDesc);
		mBodies.push_back(pGroundPlane);

		//Create boxes
		for(int i = 0; i<100;++i)
		{
			pbBoxShape * pBoxShape = new pbBoxShape;
			pBoxShape->setExtent(0.2f,0.2f,0.2f);
			pBoxShape->setUserData(const_cast<float*>(pWorld->getWorldColor()));
			pBoxShape->setFriction(0.0f);

			pbBodyDesc boxDesc;
			boxDesc.mpShape = pBoxShape;
			boxDesc.mMass = 1;
			boxDesc.mPosition = pbVector(std::cos(PB_PI/10*i)*(coneRadius/2.0f),coneHeight+i/10.0f,std::sin(PB_PI/10*i)*(coneRadius/2.0f));
			if(critical)
				boxDesc.mQuality = PB_CRITICAL_QUALITY;


			pbBody * pBoxBody = pWorld->createBody(boxDesc);
			mBodies.push_back(pBoxBody);
		}
		
		pbBoxShape * pRotorBladeShape = new pbBoxShape;
		pRotorBladeShape->setExtent(coneRadius/5.0f,coneHeight/4.0f,0.05f);
		pRotorBladeShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));

		pbBodyDesc rotorBladeDesc;
		rotorBladeDesc.mpShape = pRotorBladeShape;
		rotorBladeDesc.mMass = 1;
		rotorBladeDesc.mPosition = pbVector(coneRadius/5.0f,coneHeight/2.0f,0.0f);
		rotorBladeDesc.mKeyframed = true;
		rotorBladeDesc.mAngularVelocity = pbVector(0.0f,2.0f,0.0f);

		rotorBladeDesc.mCenterOfMassLocal = pbVector (coneRadius/5.0f,0.0,0.0); 
		pbBody * pRotorBladeBody = pWorld->createBody(rotorBladeDesc);
		mBodies.push_back(pRotorBladeBody);


		pbBoxShape * pCrusherShape = new pbBoxShape;
		pCrusherShape->setExtent(coneRadius,0.1f,coneRadius);
		pCrusherShape->setUserData(const_cast<float*>(FW_COLOR_PURPLE));

		pbBodyDesc crusherDesc;
		crusherDesc.mpShape = pCrusherShape;
		crusherDesc.mMass = 1;
		crusherDesc.mPosition = pbVector(0.0f,coneHeight + 12.0f,0.0f);
		crusherDesc.mKeyframed = true;
		crusherDesc.mLinearVelocity = pbVector(0.0f,-2.0f,0.0f);


		pbBody *mCrusher = pWorld->createBody(crusherDesc);
		mBodies.push_back(mCrusher);
		

		if(critical)
			sprintf(mName,"Plunger Critical quality-Continous Physics");
		else
			sprintf(mName,"Plunger Normal quality");
			
		if ( bResetView )
			fwSetViewLocation( 50.0f, 45.0f, 20.0f );




	}

	const char* getName( void ) const
	{
		return mName;
	}

	int getFrameCount( void ) const
	{
		return 1000;
	}

	template<bool critical>
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbPlunger( pWorld, bResetView,critical);
	}

	char mName[64];
};
#endif