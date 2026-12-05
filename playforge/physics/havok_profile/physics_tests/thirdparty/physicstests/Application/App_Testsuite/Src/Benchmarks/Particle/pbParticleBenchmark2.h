#ifndef _PB_PARTICLE_BENCHMARK2_H_
#define _PB_PARTICLE_BENCHMARK2_H_
#include <Benchmarks/pbBenchmark.h>


class pbParticleBenchmark2 : public pbBenchmark
{
public:
	pbParticleBenchmark2(pbWorld* pWorld, bool bResetView) : pbBenchmark(pWorld)
	{
		assert (pWorld  != 0);

		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent(20.0f,0.5f,20.0f);
		pGroundShape->setUserData(const_cast<float*>(FW_COLOR_BLACK));

		pbBodyDesc groundDesc;
		groundDesc.mpShape = pGroundShape;
		groundDesc.mMass = 0;
		groundDesc.mPosition = pbVector(0.0f,0.0f,0.0f);

		pbBody * pGroundBody;
		pGroundBody = pWorld->createBody(groundDesc);
		mBodies.push_back(pGroundBody);


		pbParticleSystemDesc particleDesc;
		particleDesc.maxParticles = 10000;
		particleDesc.timeToLive = 20.0f;
		particleDesc.friction = 0.5f;
		particleDesc.restitution = 0.5f;

		pbParticleSystem * pParticleSystem = pWorld->createParticleSystem(particleDesc);
		mParticleSystems.push_back(pParticleSystem);
		if(pParticleSystem)
			pParticleSystem->createEmitter(pbVector(1.0f,20.0f,0.0f),pbVector(0.0f,-1.0f,0.0f),10,PB_PI/4);

		float boxY = 0.05f;
		for(int i = 0; i <  5;++i)
		{
			pbBoxShape* pLeaningBoxShape = new pbBoxShape;
			pLeaningBoxShape->setExtent(2.0f,boxY,2.0f);
			pLeaningBoxShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));
			pLeaningBoxShape->setFriction(0.2f);
			pLeaningBoxShape->setRestitution(0.7f);

			pbBodyDesc leaningBoxDesc;
			leaningBoxDesc.mpShape = pLeaningBoxShape;
			leaningBoxDesc.mPosition =  pbVector(1.0f,18.0f-4.0f*i,0.0f);

			leaningBoxDesc.mOrientation = pbMatRotationZ(PB_PI/4);
			leaningBoxDesc.mMass = 0;

			pbBody * pLeaningBoxBody = pWorld->createBody(leaningBoxDesc);
			mBodies.push_back(pLeaningBoxBody);


			leaningBoxDesc.mPosition =  pbVector(5.0f,18.0f,0.0f);
		}


		for(int i = 0; i <  4;++i)
		{
			pbBoxShape* pLeaningBoxShape = new pbBoxShape;
			pLeaningBoxShape->setExtent(2.0f,boxY,2.0f);
			pLeaningBoxShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));
			pLeaningBoxShape->setFriction(0.2f);
			pLeaningBoxShape->setRestitution(0.7f);

			pbBodyDesc leaningBoxDesc;
			leaningBoxDesc.mpShape = pLeaningBoxShape;
			leaningBoxDesc.mPosition =  pbVector(-1.0f,16.0f-4.0f*i,0.0f);

			leaningBoxDesc.mOrientation = pbMatRotationZ(-PB_PI/4);
			leaningBoxDesc.mMass = 0;

			pbBody * pLeaningBoxBody = pWorld->createBody(leaningBoxDesc);
			mBodies.push_back(pLeaningBoxBody);

		}


		if (bResetView)
			fwSetViewLocation(40.0f,135.0f,40.0f);

			
	}


	const char* getName(void) const
	{
		return "Particle Test";
	}

	int getFrameCount(void) const
	{
		return 200;
	}

	static pbBenchmark* create(pbWorld* pWorld, bool bResetView)
	{
		return new pbParticleBenchmark2(pWorld,bResetView);
	}


};
#endif