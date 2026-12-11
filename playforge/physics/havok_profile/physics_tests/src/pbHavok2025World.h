#pragma once

#include <Physics/pbWorld.h>

#include <Common/Base/hkBase.h>
#include <Common/Base/Container/BlockStream/Allocator/Dynamic/hkDynamicBlockStreamAllocator.h>
#include <Common/Base/Thread/Thread/hkThread.h>
#include <Common/Base/Thread/Semaphore/hkSemaphore.h>
#include <Common/Base/Thread/TaskQueue/Default/hkDefaultTaskQueue.h>

#include <Physics/Physics/Collide/Shape/hknpShape.h>
#include <Physics/Physics/Dynamics/World/hknpWorld.h>
#include <Physics/Physics/Dynamics/Material/hknpMaterial.h>
#include <Physics/Physics/Dynamics/Material/hknpMaterialLibrary.h>

#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

void pbHavok2025SetAllowSleep(int allowSleep);
void pbHavok2025GlobalShutdown();

class pbHavok2025World;

class pbHavok2025Body : public pbBody
{
public:
	pbHavok2025Body(pbHavok2025World* pWorld, hknpBodyId bodyId, const pbShape* pPbShape, bool isKeyframed, const pbVector& comLocal);
	~pbHavok2025Body(void) override = default;

	void setPosition(const pbVector& p) override;
	void getPosition(pbVector& out) const override;

	void setOrientation(const pbMatrix& R) override;
	void getOrientation(pbMatrix& out) const override;

	void setLinearVelocity(const pbVector& v) override;
	void getLinearVelocity(pbVector& out) const override;

	void setAngularVelocity(const pbVector& w) override;
	void getAngularVelocity(pbVector& out) const override;

	void setMovement(const pbVector& d, float v) override;

	const pbShape* getShape(void) const override;

	void castRay(pbBodyRayCastResult& out, const pbVector& p, const pbVector& q) const override;

	hknpBodyId getBodyId() const { return mBodyId; }
	bool isKeyframed() const { return mKeyframed; }
	const pbVector& getCenterOfMassLocal() const { return mCenterOfMassLocal; }

	pbVector mKinematicLinVel;
	pbVector mKinematicAngVel;

private:
	pbHavok2025World* mpWorld;
	hknpBodyId mBodyId;
	const pbShape* mpPbShape;
	bool mKeyframed;
	pbVector mCenterOfMassLocal;
};

struct pbHavok2025Emitter
{
	pbVector pos;
	pbVector vel;
	float rate;
	float angle;
	float frac;
};

class pbHavok2025ParticleSystem : public pbParticleSystem
{
public:
	explicit pbHavok2025ParticleSystem(const pbParticleSystemDesc& desc);
	~pbHavok2025ParticleSystem() override = default;

	void createParticles(std::vector<pbVector>& positions, std::vector<pbVector>& velocities, std::vector<int> lifeTimes) override;
	const std::vector<pbVector>* getPositions() override;
	void setTimeToLive(float timeToLive) override;
	void createEmitter(const pbVector& pos, const pbVector& velocity, float rate = 10.0f, float cone_angle = PB_PI / 4) override;

	void update(float dt, pbHavok2025World* pWorld);

private:
	uint32_t nextRand();
	float randFloat(float lo, float hi);

	float mTimeToLive;
	unsigned int mMaxParticles;
	float mFriction;
	float mRestitution;
	uint32_t mRngState;

	std::vector<pbVector> mPositions;
	std::vector<pbVector> mVelocities;
	std::vector<float> mLifetimes;
	std::vector<uint8_t> mValid;
	std::vector<unsigned int> mFreeIndices;
	std::vector<pbHavok2025Emitter> mEmitters;
	std::vector<pbVector> mReturnPositions;
};

class pbHavok2025World : public pbWorld
{
public:
	explicit pbHavok2025World(int threadCount);
	~pbHavok2025World(void) override;

	pbWorldType getType(void) const override;
	const char* getName(void) const override;
	int getMemory(void) const override;

	void setGravity(const pbVector& g) override;
	void getGravity(pbVector& out) const override;

	pbBody* createBody(const pbBodyDesc& desc) override;
	void destroyBody(pbBody* pBody) override;

	void addSphericalJoint(pbSphericalJointDesc& desc) override;
	void addPrismaticJoint(pbPrismaticJointDesc& desc) override;
	void addRevoluteJoint(pbRevoluteJointDesc& desc) override;

	void castRay(pbWorldRayCastResult& out, const pbVector& p, const pbVector& q) const override;

	void step(float dt) override;

	pbParticleSystem* createParticleSystem(const pbParticleSystemDesc& desc) override;

	const std::vector<pbVector>* getContacts() override;
	void showContacts() override;

	const float* getWorldColor() const override;

	void setBodyCollisionProfile(pbBody* pBody, unsigned int profile) override;
	void setBodyStaticNoCollision(pbBody* pBody) override;
	void queryBoxOverlap(const pbVector& center, const pbVector& halfExtents, unsigned int channelProfile, std::vector<pbBody*>& outBodies) const override;
	void castRaysBatch(int count, const pbVector* starts, const pbVector* ends, pbWorldRayCastResult* results) const override;

	hknpWorld* getHkWorld() const { return mpWorld; }
	void ensureBroadPhaseUpdated() const;
	uint32_t getSleepingBodyCount() const;
	uint32_t applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward);
	uint32_t getWorkerThreadIds(int32_t* outTids, uint32_t maxTids) const;

private:
	struct WorkerThread;

	hkRefPtr<hknpShape> buildShape(const pbShape* pPbShape);
	hknpMaterialId getOrCreateMaterial(float friction, float restitution);
	void runTaskGraph(struct hknpTaskGraph& taskGraph, int activeWorkers);

	int mThreadCount;
	std::string mName;
	mutable bool mBroadPhaseDirty;
	bool mShowContacts;

	std::unique_ptr<hkDynamicBlockStreamAllocator> mBlockAllocator;
	hkRefPtr<hknpWorld> mpWorld;
	std::unique_ptr<hkDefaultTaskQueue> mTaskQueue;
	std::vector<std::unique_ptr<WorkerThread>> mWorkers;

	std::unordered_map<uint32_t, hknpMaterialId> mMaterialCache;
	std::unordered_map<uint64_t, hkRefPtr<hknpShape>> mConvexShapeCache;
	std::vector<hkRefPtr<hknpShape>> mOwnedShapes;
	std::vector<pbHavok2025Body*> mKinematicBodies;
	std::vector<hknpBodyId> mDynamicBodyIds;
	std::vector<pbHavok2025ParticleSystem*> mParticleSystems;
	std::vector<pbVector> mContactPoints;
};
