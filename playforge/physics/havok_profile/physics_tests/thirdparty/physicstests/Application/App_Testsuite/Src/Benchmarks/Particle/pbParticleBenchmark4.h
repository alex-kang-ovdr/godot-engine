#ifndef _PB_PARTICLE_BENCHMARK4_H_
#define _PB_PARTICLE_BENCHMARK4_H_
#include <Benchmarks/pbBenchmark.h>


class pbParticleBenchmark4 : public pbBenchmark
{
public:
	pbParticleBenchmark4(pbWorld* pWorld, bool bResetView) : pbBenchmark(pWorld)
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
			pParticleSystem->createEmitter(pbVector(2.5f,16.0f,0.0f),pbVector(0.0f,-0.1f,0.0f),1,0);//PB_PI/4);

		float planeWidth = 20.0f;

		pbMeshShape *pLeaningPlaneShape = new pbMeshShape;
		pLeaningPlaneShape->setPlane(planeWidth,4.0f,1,1,0.0f);
		pLeaningPlaneShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));
		pLeaningPlaneShape->setFriction(0.2f);
		pLeaningPlaneShape->setRestitution(0.7f);

		pbBodyDesc leaningMeshDesc;
		leaningMeshDesc.mpShape = pLeaningPlaneShape;
		leaningMeshDesc.mPosition =  pbVector(-(planeWidth/sqrt(2.0f))/2+3,(planeWidth/sqrt(2.0f))/2,0.0f);

		leaningMeshDesc.mOrientation = pbMatRotationZ(PB_PI/4);
		leaningMeshDesc.mMass = 0;

		pbBody * pLeaningMeshBody = pWorld->createBody(leaningMeshDesc);
		mBodies.push_back(pLeaningMeshBody);

		pbBoxShape* pControlBoxShape = new pbBoxShape;
		pControlBoxShape->setExtent(0.5f,0.5f,0.5f);
		pControlBoxShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));

		pbBodyDesc controlBoxDesc;
		controlBoxDesc.mpShape = pControlBoxShape;
		controlBoxDesc.mPosition = pbVector(5.0f,18.0f,0.0f);
		controlBoxDesc.mMass = 1.0f;


		pbBody * pControlBoxBody = pWorld->createBody(controlBoxDesc);
		mBodies.push_back(pControlBoxBody);


		if (bResetView)
			fwSetViewLocation(40.0f,-135.0f,40.0f);

			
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
		return new pbParticleBenchmark4(pWorld,bResetView);
	}


};
#endif