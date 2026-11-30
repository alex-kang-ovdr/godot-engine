#ifndef _PB_PARTICLE_BENCHMARK5_H_
#define _PB_PARTICLE_BENCHMARK5_H_
#include <Benchmarks/pbBenchmark.h>


class pbParticleBenchmark5 : public pbBenchmark
{
public:
	pbParticleBenchmark5(pbWorld* pWorld, bool bResetView, int particlesPerSecond, float angle) : pbBenchmark(pWorld)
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
		particleDesc.friction = 0.4f;
		particleDesc.restitution = 0.5f;

		pbParticleSystem * pParticleSystem = pWorld->createParticleSystem(particleDesc);
		mParticleSystems.push_back(pParticleSystem);
		if(pParticleSystem)
			pParticleSystem->createEmitter(pbVector(0.0f,10.0f,0.0f),pbVector(0.0f,-1.0f,0.0f), float(particlesPerSecond), angle);

	
		pbMeshShape *pLeaningPlaneShape = new pbMeshShape;
		pLeaningPlaneShape->setPlane(4.0f,4.0f,1,1,0.0f);
		pLeaningPlaneShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));
		pLeaningPlaneShape->setFriction(0.2f);
		pLeaningPlaneShape->setRestitution(0.7f);

		pbBodyDesc leaningMeshDesc;
		leaningMeshDesc.mpShape = pLeaningPlaneShape;
		leaningMeshDesc.mPosition =  pbVector(2.02f,8.0f,0.0f);

		leaningMeshDesc.mOrientation = pbMatRotationZ(0);
		leaningMeshDesc.mMass = 0;

		pbBody * pLeaningMeshBody = pWorld->createBody(leaningMeshDesc);
		mBodies.push_back(pLeaningMeshBody);


	


		if (bResetView)
			fwSetViewLocation(30.0f,135.0f,20.0f);

			
	}


	const char* getName(void) const
	{
		return "Particle Test";
	}

	int getFrameCount(void) const
	{
		return 200;
	}
	template<int particlesPerSecond, int fracNum, int fracDen>
	static pbBenchmark* create(pbWorld* pWorld, bool bResetView)
	{
		return new pbParticleBenchmark5(pWorld,bResetView,particlesPerSecond,(float)(fracNum)/(float)fracDen * PB_PI );
	}


};
#endif