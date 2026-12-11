#pragma once

#include <Physics/pbWorld.h>

#include <Jolt/Jolt.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystem.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyID.h>
#include <Jolt/Physics/Collision/GroupFilter.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <Jolt/Physics/Constraints/Constraint.h>

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

class pbJoltWorld;

class pbJoltBody : public pbBody
{
public:
	pbJoltBody(pbJoltWorld* pWorld, JPH::BodyID bodyId, const pbShape* pPbShape, uint32_t groupId, bool isKeyframed, const pbVector& comLocal);
	~pbJoltBody(void) override;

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

	JPH::BodyID getBodyId() const { return mBodyId; }
	uint32_t getGroupId() const { return mGroupId; }
	bool isKeyframed() const { return mKeyframed; }
	const pbVector& getCenterOfMassLocal() const { return mCenterOfMassLocal; }

	pbVector mKinematicLinVel;
	pbVector mKinematicAngVel;

private:
	pbJoltWorld* mpWorld;
	JPH::BodyID mBodyId;
	const pbShape* mpPbShape;
	uint32_t mGroupId;
	bool mKeyframed;
	pbVector mCenterOfMassLocal;
};

struct pbJoltEmitter
{
	pbVector pos;
	pbVector vel;
	float rate;
	float angle;
	float frac;
};

class pbJoltParticleSystem : public pbParticleSystem
{
public:
	explicit pbJoltParticleSystem(const pbParticleSystemDesc& desc);
	~pbJoltParticleSystem() override = default;

	void createParticles(std::vector<pbVector>& positions, std::vector<pbVector>& velocities, std::vector<int> lifeTimes) override;
	const std::vector<pbVector>* getPositions() override;
	void setTimeToLive(float timeToLive) override;
	void createEmitter(const pbVector& pos, const pbVector& velocity, float rate = 10.0f, float cone_angle = PB_PI / 4) override;

	void update(float dt, pbJoltWorld* pWorld);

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
	std::vector<pbJoltEmitter> mEmitters;
	std::vector<pbVector> mReturnPositions;
};

class pbJoltWorld : public pbWorld
{
public:
	pbJoltWorld(int threadCount, const char* customName, const float* colorRgba);
	~pbJoltWorld(void) override;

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

	JPH::PhysicsSystem& getSystem() { return *mPhysicsSystem; }
	const JPH::PhysicsSystem& getSystem() const { return *mPhysicsSystem; }

	void ensureBroadPhaseOptimized() const;
	void recordContactPoint(const pbVector& p);
	uint32_t getSleepingBodyCount() const;
	uint32_t applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward);
	uint32_t getWorkerThreadIds(int32_t* outTids, uint32_t maxTids) const;

private:
	struct ConstrainedPairGroupFilter;
	struct BroadPhaseLayerInterfaceImpl;
	struct ObjectVsBroadPhaseLayerFilterImpl;
	struct ObjectLayerPairFilterImpl;
	struct ContactRecorder;

	JPH::RefConst<JPH::Shape> buildShape(const pbShape* pPbShape);

	int mThreadCount;
	std::string mName;
	float mColor[4];
	uint32_t mNextGroupId;
	mutable bool mBroadPhaseDirty;
	mutable const JPH::Body* mSingleStaticBody = nullptr;
	mutable const JPH::Shape* mSingleStaticShape = nullptr;
	mutable pbBody* mSingleStaticUserData = nullptr;
	mutable JPH::RMat44 mSingleStaticInvCom = JPH::RMat44::sIdentity();
	bool mShowContacts;
	uint32_t mBaseSolverVelSteps = 10u;
	uint32_t mBaseSolverPosSteps = 2u;
	uint32_t mLastSolverVelSteps = 10u;
	uint32_t mLastSolverPosSteps = 2u;

	std::unique_ptr<JPH::TempAllocator> mTempAllocator;
	std::unique_ptr<JPH::JobSystem> mJobSystem;
	std::unique_ptr<JPH::JobSystem> mMedJobSystem;
	std::unique_ptr<BroadPhaseLayerInterfaceImpl> mBpLayerInterface;
	std::unique_ptr<ObjectVsBroadPhaseLayerFilterImpl> mObjVsBpFilter;
	std::unique_ptr<ObjectLayerPairFilterImpl> mObjPairFilter;
	std::unique_ptr<ContactRecorder> mContactRecorder;
	std::unique_ptr<JPH::PhysicsSystem> mPhysicsSystem;
	JPH::Ref<ConstrainedPairGroupFilter> mGroupFilter;

	struct ConstraintEntry
	{
		JPH::Ref<JPH::Constraint> constraint;
		JPH::BodyID body1;
		JPH::BodyID body2;
	};
	std::vector<ConstraintEntry> mConstraints;
	std::vector<pbJoltBody*> mKinematicBodies;
	std::vector<JPH::BodyID> mDynamicBodyIds;
	std::vector<pbJoltParticleSystem*> mParticleSystems;
	std::unordered_map<uint32_t, pbJoltBody*> mBodyMap;
	std::unordered_map<uint64_t, JPH::RefConst<JPH::Shape>> mConvexShapeCache;

	std::mutex mContactMutex;
	std::vector<pbVector> mContactPoints;
};
