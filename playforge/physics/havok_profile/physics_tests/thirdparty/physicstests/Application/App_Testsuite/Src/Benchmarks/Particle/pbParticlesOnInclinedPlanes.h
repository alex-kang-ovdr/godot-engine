#ifndef _PB_PARTICLES_ON_INCLINED_PLANES_
#define _PB_PARTICLES_ON_INCLINED_PLANES_

#include <Benchmarks/pbBenchmark.h>


class pbParticlesOnInclinedPlanes : public pbBenchmark
{
public:
	pbParticlesOnInclinedPlanes(pbWorld* pWorld, bool bResetView, int particlesPerSecond, float angle) : pbBenchmark(pWorld)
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
		particleDesc.maxParticles = 20000;
		particleDesc.timeToLive = particleDesc.maxParticles/float(particlesPerSecond);
		particleDesc.friction = 0.5f;
		particleDesc.restitution = 0.5f;

		pbParticleSystem * pParticleSystem = pWorld->createParticleSystem(particleDesc);
		mParticleSystems.push_back(pParticleSystem);
		if(pParticleSystem)
			pParticleSystem->createEmitter(pbVector(1.0f,20.0f,0.0f),pbVector(0.0f,-1.0f,0.0f), float(particlesPerSecond), angle);

		for(int i = 0; i <  5;++i)
		{
			pbMeshShape *pLeaningPlaneShape = new pbMeshShape;
			pLeaningPlaneShape->setPlane(4.0f,4.0f,1,1,0.0f);
			pLeaningPlaneShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));
			pLeaningPlaneShape->setFriction(0.2f);
			pLeaningPlaneShape->setRestitution(0.7f);

			pbBodyDesc leaningMeshDesc;
			leaningMeshDesc.mpShape = pLeaningPlaneShape;
			leaningMeshDesc.mPosition =  pbVector(1.0f,18.0f-4.0f*i,0.0f);

			leaningMeshDesc.mOrientation = pbMatRotationZ(PB_PI/4);
			leaningMeshDesc.mMass = 0;

			pbBody * pLeaningMeshBody = pWorld->createBody(leaningMeshDesc);
			mBodies.push_back(pLeaningMeshBody);


		}


		for(int i = 0; i <  4;++i)
		{
			pbMeshShape *pLeaningPlaneShape = new pbMeshShape;
			pLeaningPlaneShape->setPlane(4.0f,4.0f,1,1,0.0f);
			pLeaningPlaneShape->setUserData(const_cast<float*>(FW_COLOR_WHITE));
			pLeaningPlaneShape->setFriction(0.2f);
			pLeaningPlaneShape->setRestitution(0.7f);

			pbBodyDesc leaningMeshDesc;
			leaningMeshDesc.mpShape = pLeaningPlaneShape;
			leaningMeshDesc.mPosition =  pbVector(-1.0f,16.0f-4.0f*i,0.0f);

			leaningMeshDesc.mOrientation = pbMatRotationZ(-PB_PI/4);
			leaningMeshDesc.mMass = 0;

			pbBody * pLeaningMeshBody = pWorld->createBody(leaningMeshDesc);
			mBodies.push_back(pLeaningMeshBody);



		}


		if (bResetView)
			fwSetViewLocation(60.0f,190.0f,40.0f);

			
	}


	const char* getName(void) const
	{
		return "Particle Test";
	}

	int getFrameCount(void) const
	{
		return 1000;
	}
	template<int particlesPerSecond, int fracNum, int fracDen>
	static pbBenchmark* create(pbWorld* pWorld, bool bResetView)
	{
		return new pbParticlesOnInclinedPlanes(pWorld,bResetView,particlesPerSecond,(float)(fracNum)/(float)fracDen * PB_PI );
	}


};
#endif