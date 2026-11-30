#ifndef _PB_PARTICLE_BENCHMARK1_H_
#define _PB_PARTICLE_BENCHMARK1_H_
#include <Benchmarks/pbBenchmark.h>


class pbParticleBenchmark1 : public pbBenchmark
{
public:
	pbParticleBenchmark1(pbWorld* pWorld, bool bResetView) : pbBenchmark(pWorld)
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
		particleDesc.maxParticles = 1000;
		particleDesc.timeToLive = 2.0f;
		particleDesc.friction = 0.2f;
		particleDesc.restitution = 0.2f;

		pbParticleSystem * pParticleSystem = pWorld->createParticleSystem(particleDesc);
		mParticleSystems.push_back(pParticleSystem);
		if(pParticleSystem)
			pParticleSystem->createEmitter(pbVector(0.0f,10.0f,0.0f),pbVector(0.0f,-1.0f,0.0f),60,45);
		if (bResetView)
			fwSetViewLocation(20.0f,45.0f,20.0f);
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
		return new pbParticleBenchmark1(pWorld,bResetView);
	}


};
#endif