#pragma once

#include <Physics/pbWorld.h>

#include <btBulletCollisionCommon.h>
#include <btBulletDynamicsCommon.h>

#include <cstdint>
#include <unordered_map>
#include <vector>
#include <string>

void pbBullet276SetAllowSleep(int allowSleep);

class pbBullet276World;

class pbBullet276Body : public pbBody
{
public:
	pbBullet276Body(btRigidBody* pRigidBody, const pbShape* pPbShape, bool isKeyframed, const pbVector& comLocal);
	~pbBullet276Body(void) override = default;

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

	btRigidBody* getBtBody() const { return mpRigidBody; }
	const pbVector& getCenterOfMassLocal() const { return mCenterOfMassLocal; }

	pbVector mKinematicLinVel;
	pbVector mKinematicAngVel;

private:
	btRigidBody* mpRigidBody;
	const pbShape* mpPbShape;
	bool mKeyframed;
	pbVector mCenterOfMassLocal;
};

struct pbBullet276Emitter
{
	pbVector pos;
	pbVector vel;
	float rate;
	float angle;
	float frac;
};

class pbBullet276ParticleSystem : public pbParticleSystem
{
public:
	explicit pbBullet276ParticleSystem(const pbParticleSystemDesc& desc);
	~pbBullet276ParticleSystem() override = default;

	void createParticles(std::vector<pbVector>& positions, std::vector<pbVector>& velocities, std::vector<int> lifeTimes) override;
	const std::vector<pbVector>* getPositions() override;
	void setTimeToLive(float timeToLive) override;
	void createEmitter(const pbVector& pos, const pbVector& velocity, float rate = 10.0f, float cone_angle = PB_PI / 4) override;

	void update(float dt, btDynamicsWorld* pWorld);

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
	std::vector<pbBullet276Emitter> mEmitters;
	std::vector<pbVector> mReturnPositions;
};

class pbBullet276World : public pbWorld
{
public:
	explicit pbBullet276World(int threadCount);
	~pbBullet276World(void) override;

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
	uint32_t getSleepingBodyCount() const;
	uint32_t applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward);

private:
	btCollisionShape* buildShape(const pbShape* pPbShape);

	int mThreadCount;
	std::string mName;

	btDefaultCollisionConfiguration* mpCollisionConfiguration;
	btCollisionDispatcher* mpDispatcher;
	btBroadphaseInterface* mpBroadphase;
	btSequentialImpulseConstraintSolver* mpSolver;
	btDiscreteDynamicsWorld* mpDynamicsWorld;
	void* mpThreadSupport;

	std::vector<btCollisionShape*> mCollisionShapes;
	std::vector<btTriangleIndexVertexArray*> mTriangleArrays;
	std::vector<pbBullet276Body*> mKinematicBodies;
	std::vector<pbBullet276ParticleSystem*> mParticleSystems;
	std::unordered_map<const btCollisionObject*, pbBullet276Body*> mBodyMap;
	std::unordered_map<const btCollisionObject*, unsigned int> mBodyProfiles;
};
