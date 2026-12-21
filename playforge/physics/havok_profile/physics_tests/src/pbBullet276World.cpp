#include "pbBullet276World.h"

#include <fw.h>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <psapi.h>
#endif

#ifdef min
#undef min
#endif
#ifdef max
#undef max
#endif

#include <algorithm>
#include <cmath>

namespace
{
static int gBulletAllowSleep = 0;

static inline btVector3 toBtVec(const pbVector& v)
{
	return btVector3(v.x, v.y, v.z);
}

static inline pbVector fromBtVec(const btVector3& v)
{
	return pbVector(v.getX(), v.getY(), v.getZ());
}

static inline btMatrix3x3 toBtMat(const pbMatrix& m)
{
	// pbMatrix columns c1, c2, c3 -> btMatrix3x3 rows
	return btMatrix3x3(
		m.c1.x, m.c2.x, m.c3.x,
		m.c1.y, m.c2.y, m.c3.y,
		m.c1.z, m.c2.z, m.c3.z);
}

static inline pbMatrix fromBtMat(const btMatrix3x3& m)
{
	btVector3 c0 = m.getColumn(0);
	btVector3 c1 = m.getColumn(1);
	btVector3 c2 = m.getColumn(2);
	return pbMatrix(fromBtVec(c0), fromBtVec(c1), fromBtVec(c2));
}

struct ClosestRayCb : public btCollisionWorld::ClosestRayResultCallback
{
	ClosestRayCb(const btVector3& from, const btVector3& to)
		: btCollisionWorld::ClosestRayResultCallback(from, to)
	{
	}
};
} // namespace

void pbBullet276SetAllowSleep(int allowSleep)
{
	gBulletAllowSleep = allowSleep;
}

// ---------------------------------------------------------------------------
// pbBullet276Body
// ---------------------------------------------------------------------------
pbBullet276Body::pbBullet276Body(btRigidBody* pRigidBody, const pbShape* pPbShape, bool isKeyframed, const pbVector& comLocal)
	: mKinematicLinVel(0.0f, 0.0f, 0.0f)
	, mKinematicAngVel(0.0f, 0.0f, 0.0f)
	, mpRigidBody(pRigidBody)
	, mpPbShape(pPbShape)
	, mKeyframed(isKeyframed)
	, mCenterOfMassLocal(comLocal)
{
}

void pbBullet276Body::setPosition(const pbVector& p)
{
	btTransform T = mpRigidBody->getCenterOfMassTransform();
	T.setOrigin(toBtVec(p));
	mpRigidBody->setCenterOfMassTransform(T);
}

void pbBullet276Body::getPosition(pbVector& out) const
{
	out = fromBtVec(mpRigidBody->getCenterOfMassPosition());
}

void pbBullet276Body::setOrientation(const pbMatrix& R)
{
	btTransform T = mpRigidBody->getCenterOfMassTransform();
	T.setBasis(toBtMat(R));
	mpRigidBody->setCenterOfMassTransform(T);
}

void pbBullet276Body::getOrientation(pbMatrix& out) const
{
	out = fromBtMat(mpRigidBody->getCenterOfMassTransform().getBasis());
}

void pbBullet276Body::setLinearVelocity(const pbVector& v)
{
	mpRigidBody->setLinearVelocity(toBtVec(v));
}

void pbBullet276Body::getLinearVelocity(pbVector& out) const
{
	out = fromBtVec(mpRigidBody->getLinearVelocity());
}

void pbBullet276Body::setAngularVelocity(const pbVector& w)
{
	mpRigidBody->setAngularVelocity(toBtVec(w));
}

void pbBullet276Body::getAngularVelocity(pbVector& out) const
{
	out = fromBtVec(mpRigidBody->getAngularVelocity());
}

void pbBullet276Body::setMovement(const pbVector&, float)
{
}

const pbShape* pbBullet276Body::getShape(void) const
{
	return mpPbShape;
}

void pbBullet276Body::castRay(pbBodyRayCastResult& out, const pbVector& p, const pbVector& q) const
{
	out.mHitTime = 1.0f;
	out.mHitPosition = q;
	out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

	btTransform P, Q;
	P.setIdentity();
	Q.setIdentity();
	P.setOrigin(toBtVec(p));
	Q.setOrigin(toBtVec(q));

	ClosestRayCb cb(toBtVec(p), toBtVec(q));
	btCollisionWorld::rayTestSingle(P, Q, mpRigidBody, mpRigidBody->getCollisionShape(), mpRigidBody->getWorldTransform(), cb);
	if (cb.hasHit())
	{
		out.mHitTime = cb.m_closestHitFraction;
		out.mHitPosition = fromBtVec(cb.m_hitPointWorld);
		out.mHitNormal = fromBtVec(cb.m_hitNormalWorld);
	}
}

// ---------------------------------------------------------------------------
// pbBullet276ParticleSystem
// ---------------------------------------------------------------------------
pbBullet276ParticleSystem::pbBullet276ParticleSystem(const pbParticleSystemDesc& desc)
	: mTimeToLive(desc.timeToLive)
	, mMaxParticles(desc.maxParticles)
	, mFriction(desc.friction)
	, mRestitution(desc.restitution)
	, mRngState(42u)
{
	mPositions.resize(mMaxParticles, pbVector::kZero);
	mVelocities.resize(mMaxParticles, pbVector::kZero);
	mLifetimes.resize(mMaxParticles, 0.0f);
	mValid.resize(mMaxParticles, 0);
	mFreeIndices.reserve(mMaxParticles);
	for (unsigned int i = mMaxParticles; i > 0; --i)
		mFreeIndices.push_back(i - 1);
	mReturnPositions.reserve(mMaxParticles);
}

uint32_t pbBullet276ParticleSystem::nextRand()
{
	mRngState = mRngState * 1664525u + 1013904223u;
	return mRngState;
}

float pbBullet276ParticleSystem::randFloat(float lo, float hi)
{
	const float u = static_cast<float>(nextRand() & 0x00FFFFFFu) / static_cast<float>(0x01000000u);
	return lo + (hi - lo) * u;
}

void pbBullet276ParticleSystem::createParticles(std::vector<pbVector>&, std::vector<pbVector>&, std::vector<int>)
{
}

const std::vector<pbVector>* pbBullet276ParticleSystem::getPositions()
{
	return &mReturnPositions;
}

void pbBullet276ParticleSystem::setTimeToLive(float timeToLive)
{
	mTimeToLive = timeToLive;
}

void pbBullet276ParticleSystem::createEmitter(const pbVector& pos, const pbVector& velocity, float rate, float cone_angle)
{
	pbBullet276Emitter em;
	em.pos = pos;
	em.vel = velocity;
	em.rate = rate;
	em.angle = cone_angle;
	em.frac = 0.0f;
	mEmitters.push_back(em);
}

void pbBullet276ParticleSystem::update(float dt, btDynamicsWorld* pWorld)
{
	pbVector gravity = fromBtVec(pWorld->getGravity());
	mReturnPositions.clear();

	for (unsigned int i = 0; i < mMaxParticles; ++i)
	{
		if (!mValid[i])
			continue;

		mLifetimes[i] -= dt;
		if (mLifetimes[i] <= 0.0f)
		{
			mValid[i] = 0;
			mFreeIndices.push_back(i);
			continue;
		}

		pbVector candVel = mVelocities[i] + gravity * dt;
		pbVector curPos = mPositions[i];
		pbVector candPos = curPos + candVel * dt;

		ClosestRayCb cb(toBtVec(curPos), toBtVec(candPos));
		pWorld->rayTest(toBtVec(curPos), toBtVec(candPos), cb);
		if (cb.hasHit())
		{
			pbVector hitPos = fromBtVec(cb.m_hitPointWorld);
			pbVector normal = fromBtVec(cb.m_hitNormalWorld);
			pbVector pointVel(0.0f, 0.0f, 0.0f);
			if (const btRigidBody* rb = btRigidBody::upcast(cb.m_collisionObject))
			{
				if (!rb->isStaticObject())
				{
					pointVel = fromBtVec(rb->getVelocityInLocalPoint(cb.m_hitPointWorld - rb->getCenterOfMassPosition()));
				}
			}

			pbVector relVel = candVel - pointVel;
			float dot = pbVecDot(relVel, normal);
			pbVector velNorm = normal * dot;
			pbVector velTang = relVel - velNorm;

			mPositions[i] = hitPos + normal * 0.001f;
			float damp = std::max(1.0f - mFriction, 0.0f);
			mVelocities[i] = velTang * damp - velNorm * mRestitution + pointVel;
		}
		else
		{
			mPositions[i] = candPos;
			mVelocities[i] = candVel;
		}
		mReturnPositions.push_back(mPositions[i]);
	}

	for (size_t e = 0; e < mEmitters.size(); ++e)
	{
		pbBullet276Emitter& em = mEmitters[e];
		em.frac += dt * em.rate;
		int count = static_cast<int>(std::floor(em.frac));
		em.frac -= static_cast<float>(count);
		int avail = static_cast<int>(mFreeIndices.size());
		if (count > avail) count = avail;

		for (int p = 0; p < count; ++p)
		{
			unsigned int idx = mFreeIndices.back();
			mFreeIndices.pop_back();
			mValid[idx] = 1;
			mPositions[idx] = em.pos;
			mLifetimes[idx] = mTimeToLive;

			btVector3 rnd(randFloat(-1.0f, 1.0f), randFloat(-1.0f, 1.0f), randFloat(-1.0f, 1.0f));
			btVector3 emVel = toBtVec(em.vel);
			btVector3 axis = rnd.cross(emVel);
			if (axis.length2() < 1e-8f)
				axis = btVector3(1.0f, 0.0f, 0.0f);
			else
				axis.normalize();
			btQuaternion rot(axis, randFloat(0.0f, em.angle));
			btVector3 v = quatRotate(rot, emVel);
			mVelocities[idx] = fromBtVec(v);
		}
	}
}

// ---------------------------------------------------------------------------
// pbBullet276World
// ---------------------------------------------------------------------------
pbBullet276World::pbBullet276World(int threadCount)
	: mThreadCount(1) // Bullet 2.76 SpuGatheringCollisionDispatcher is 32-bit/legacy; run clean x64 btCollisionDispatcher
	, mpCollisionConfiguration(nullptr)
	, mpDispatcher(nullptr)
	, mpBroadphase(nullptr)
	, mpSolver(nullptr)
	, mpDynamicsWorld(nullptr)
	, mpThreadSupport(nullptr)
{
	(void)threadCount;
	mName = "Bullet2.76 ST";

	mpCollisionConfiguration = new btDefaultCollisionConfiguration();
	mpDispatcher = new btCollisionDispatcher(mpCollisionConfiguration);
	// Use btDbvtBroadphase (supports >16384 bodies & large meshes cleanly on x64 without btAxisSweep3 overflow)
	mpBroadphase = new btDbvtBroadphase();
	mpSolver = new btSequentialImpulseConstraintSolver();
	mpDynamicsWorld = new btDiscreteDynamicsWorld(mpDispatcher, mpBroadphase, mpSolver, mpCollisionConfiguration);
	mpDynamicsWorld->setGravity(btVector3(0.0f, -10.0f, 0.0f));
}

pbBullet276World::~pbBullet276World(void)
{
	if (mpDynamicsWorld)
	{
		for (int i = mpDynamicsWorld->getNumConstraints() - 1; i >= 0; --i)
		{
			btTypedConstraint* c = mpDynamicsWorld->getConstraint(i);
			mpDynamicsWorld->removeConstraint(c);
			delete c;
		}
		for (int i = mpDynamicsWorld->getNumCollisionObjects() - 1; i >= 0; --i)
		{
			btCollisionObject* obj = mpDynamicsWorld->getCollisionObjectArray()[i];
			btRigidBody* rb = btRigidBody::upcast(obj);
			if (rb && rb->getMotionState())
				delete rb->getMotionState();
			mpDynamicsWorld->removeCollisionObject(obj);
			delete obj;
		}
	}

	for (auto& kv : mBodyMap)
		delete kv.second;
	mBodyMap.clear();
	mKinematicBodies.clear();

	for (auto* sh : mCollisionShapes)
		delete sh;
	mCollisionShapes.clear();

	for (auto* ta : mTriangleArrays)
		delete ta;
	mTriangleArrays.clear();

	for (auto* ps : mParticleSystems)
		delete ps;
	mParticleSystems.clear();

	delete mpDynamicsWorld;
	delete mpSolver;
	delete mpBroadphase;
	delete mpDispatcher;
	delete mpCollisionConfiguration;
}

pbWorldType pbBullet276World::getType(void) const
{
	return PB_BULLET_WORLD;
}

const char* pbBullet276World::getName(void) const
{
	return mName.c_str();
}

int pbBullet276World::getMemory(void) const
{
#ifdef _WIN32
	PROCESS_MEMORY_COUNTERS_EX pmc{};
	if (GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pmc), sizeof(pmc)))
	{
		const SIZE_T bytes = pmc.PrivateUsage;
		return (bytes > static_cast<SIZE_T>(INT_MAX)) ? INT_MAX : static_cast<int>(bytes);
	}
#endif
	return 0;
}

void pbBullet276World::setGravity(const pbVector& g)
{
	mpDynamicsWorld->setGravity(toBtVec(g));
}

void pbBullet276World::getGravity(pbVector& out) const
{
	out = fromBtVec(mpDynamicsWorld->getGravity());
}

btCollisionShape* pbBullet276World::buildShape(const pbShape* pPbShape)
{
	btCollisionShape* pShape = nullptr;
	switch (pPbShape->getType())
	{
	case PB_SPHERE_SHAPE:
	{
		const auto* s = static_cast<const pbSphereShape*>(pPbShape);
		pShape = new btSphereShape(std::max(s->getRadius(), 1e-4f));
		break;
	}
	case PB_CAPSULE_SHAPE:
	{
		const auto* c = static_cast<const pbCapsuleShape*>(pPbShape);
		pShape = new btCapsuleShape(std::max(c->getRadius(), 1e-4f), std::max(c->getHeight(), 1e-4f));
		break;
	}
	case PB_BOX_SHAPE:
	{
		const auto* b = static_cast<const pbBoxShape*>(pPbShape);
		const pbVector& e = b->getExtent();
		pShape = new btBoxShape(btVector3(std::max(e.x, 1e-4f), std::max(e.y, 1e-4f), std::max(e.z, 1e-4f)));
		break;
	}
	case PB_POLYTOPE_SHAPE:
	{
		const auto* p = static_cast<const pbPolytopeShape*>(pPbShape);
		std::vector<pbVector> verts;
		p->buildVertices(verts);
		if (!verts.empty())
		{
			pShape = new btConvexHullShape(reinterpret_cast<const btScalar*>(verts.data()), static_cast<int>(verts.size()), sizeof(pbVector));
		}
		else
		{
			pShape = new btBoxShape(btVector3(0.5f, 0.5f, 0.5f));
		}
		break;
	}
	case PB_MESH_SHAPE:
	{
		const auto* m = static_cast<const pbMeshShape*>(pPbShape);
		btIndexedMesh part;
		part.m_vertexBase = reinterpret_cast<const unsigned char*>(m->getVertices());
		part.m_vertexStride = 3 * sizeof(float);
		part.m_numVertices = m->getVertexCount();
		part.m_triangleIndexBase = reinterpret_cast<const unsigned char*>(m->getIndices());
		part.m_triangleIndexStride = 3 * sizeof(unsigned int);
		part.m_numTriangles = m->getIndexCount() / 3;
		part.m_indexType = PHY_INTEGER;

		auto* arr = new btTriangleIndexVertexArray();
		arr->addIndexedMesh(part, PHY_INTEGER);
		mTriangleArrays.push_back(arr);
		pShape = new btBvhTriangleMeshShape(arr, true);
		break;
	}
	case PB_COMPOUND_SHAPE:
	{
		const auto* comp = static_cast<const pbCompoundShape*>(pPbShape);
		auto* btComp = new btCompoundShape();
		for (int i = 0; i < comp->getShapeCount(); ++i)
		{
			btCollisionShape* child = buildShape(comp->getShape(i));
			const pbTransform& T = comp->getTransform(i);
			btTransform lt;
			lt.setBasis(toBtMat(T.mBasis));
			lt.setOrigin(toBtVec(T.mOrigin));
			btComp->addChildShape(lt, child);
		}
		pShape = btComp;
		break;
	}
	default:
		pShape = new btBoxShape(btVector3(0.5f, 0.5f, 0.5f));
		break;
	}
	mCollisionShapes.push_back(pShape);
	return pShape;
}

pbBody* pbBullet276World::createBody(const pbBodyDesc& desc)
{
	btCollisionShape* pShape = buildShape(desc.mpShape);

	const bool isStatic = (desc.mMass <= 0.0f && !desc.mKeyframed);
	btScalar mass = (isStatic || desc.mKeyframed) ? btScalar(0.0f) : btScalar(desc.mMass);
	btVector3 localInertia(0.0f, 0.0f, 0.0f);
	if (mass > 0.0f)
	{
		pShape->calculateLocalInertia(desc.mInertiaScale * desc.mMass, localInertia);
	}

	btTransform T;
	T.setBasis(toBtMat(desc.mOrientation));
	T.setOrigin(toBtVec(desc.mPosition));

	auto* pMotionState = new btDefaultMotionState(T);
	btRigidBody::btRigidBodyConstructionInfo rbInfo(mass, pMotionState, pShape, localInertia);
	auto* pRb = new btRigidBody(rbInfo);

	pRb->setFriction(desc.mpShape->getFriction());
	pRb->setRestitution(desc.mpShape->getRestitution());
	pRb->setUserPointer(const_cast<pbShape*>(desc.mpShape));

	auto* pBody = new pbBullet276Body(pRb, desc.mpShape, desc.mKeyframed, desc.mCenterOfMassLocal);

	if (desc.mKeyframed)
	{
		pRb->setCollisionFlags(pRb->getCollisionFlags() | btCollisionObject::CF_KINEMATIC_OBJECT);
		pRb->setActivationState(DISABLE_DEACTIVATION);
		pBody->mKinematicLinVel = desc.mLinearVelocity;
		pBody->mKinematicAngVel = desc.mAngularVelocity;
		mKinematicBodies.push_back(pBody);
	}
	else if (!isStatic)
	{
		pRb->setLinearVelocity(toBtVec(desc.mLinearVelocity));
		pRb->setAngularVelocity(toBtVec(desc.mAngularVelocity));
		pRb->setDamping(desc.mLinearDamping, desc.mAngularDamping);
		if (!gBulletAllowSleep)
		{
			pRb->setActivationState(DISABLE_DEACTIVATION);
		}
		if (desc.mQuality == PB_CRITICAL_QUALITY)
		{
			pRb->setCcdMotionThreshold(0.05f);
			pRb->setCcdSweptSphereRadius(0.04f);
		}
	}

	mpDynamicsWorld->addRigidBody(pRb);
	mBodyMap[pRb] = pBody;
	return pBody;
}

void pbBullet276World::destroyBody(pbBody* pBody)
{
	if (!pBody) return;
	auto* bb = static_cast<pbBullet276Body*>(pBody);
	btRigidBody* rb = bb->getBtBody();

	auto itKin = std::find(mKinematicBodies.begin(), mKinematicBodies.end(), bb);
	if (itKin != mKinematicBodies.end())
		mKinematicBodies.erase(itKin);

	mBodyMap.erase(rb);
	mBodyProfiles.erase(rb);
	if (mpDynamicsWorld && rb)
	{
		while (rb->getNumConstraintRefs() > 0)
		{
			btTypedConstraint* c = rb->getConstraintRef(0);
			mpDynamicsWorld->removeConstraint(c);
			delete c;
		}
		if (rb->getMotionState())
			delete rb->getMotionState();
		mpDynamicsWorld->removeRigidBody(rb);
		delete rb;
	}
	delete bb;
}

void pbBullet276World::addSphericalJoint(pbSphericalJointDesc& desc)
{
	auto* b1 = static_cast<pbBullet276Body*>(desc.mpBody1);
	auto* b2 = static_cast<pbBullet276Body*>(desc.mpBody2);

	const btTransform& T1 = b1->getBtBody()->getCenterOfMassTransform();
	const btTransform& T2 = b2->getBtBody()->getCenterOfMassTransform();
	btVector3 globalAnchor = toBtVec(desc.mAnchor);
	btVector3 pivotA = T1.inverse() * globalAnchor;
	btVector3 pivotB = T2.inverse() * globalAnchor;

	auto* c = new btPoint2PointConstraint(*b1->getBtBody(), *b2->getBtBody(), pivotA, pivotB);
	mpDynamicsWorld->addConstraint(c, true);
}

void pbBullet276World::addPrismaticJoint(pbPrismaticJointDesc& desc)
{
	auto* b1 = static_cast<pbBullet276Body*>(desc.mpBody1);
	auto* b2 = static_cast<pbBullet276Body*>(desc.mpBody2);

	const btTransform& T1 = b1->getBtBody()->getCenterOfMassTransform();
	const btTransform& T2 = b2->getBtBody()->getCenterOfMassTransform();

	btVector3 axisX = toBtVec(desc.mAxis).normalized();
	btVector3 ref = (std::fabs(axisX.getX()) < 0.9f) ? btVector3(1, 0, 0) : btVector3(0, 1, 0);
	btVector3 axisZ = axisX.cross(ref).normalized();
	btVector3 axisY = axisZ.cross(axisX).normalized();

	btTransform worldFrame;
	worldFrame.setBasis(btMatrix3x3(
		axisX.x(), axisY.x(), axisZ.x(),
		axisX.y(), axisY.y(), axisZ.y(),
		axisX.z(), axisY.z(), axisZ.z()));
	worldFrame.setOrigin(toBtVec(desc.mAnchor));

	btTransform frameA = T1.inverse() * worldFrame;
	btTransform frameB = T2.inverse() * worldFrame;

	auto* c = new btSliderConstraint(*b1->getBtBody(), *b2->getBtBody(), frameA, frameB, true);
	if (desc.mEnableLimit)
	{
		c->setLowerLinLimit(std::min(desc.mLowerLimit, desc.mUpperLimit));
		c->setUpperLinLimit(std::max(desc.mLowerLimit, desc.mUpperLimit));
	}
	else
	{
		c->setLowerLinLimit(1.0f);
		c->setUpperLinLimit(-1.0f);
	}
	c->setLowerAngLimit(0.0f);
	c->setUpperAngLimit(0.0f);
	mpDynamicsWorld->addConstraint(c, true);
}

void pbBullet276World::addRevoluteJoint(pbRevoluteJointDesc& desc)
{
	auto* b1 = static_cast<pbBullet276Body*>(desc.mpBody1);
	auto* b2 = static_cast<pbBullet276Body*>(desc.mpBody2);

	const btTransform& T1 = b1->getBtBody()->getCenterOfMassTransform();
	const btTransform& T2 = b2->getBtBody()->getCenterOfMassTransform();
	btVector3 globalAnchor = toBtVec(desc.mAnchor);
	btVector3 globalAxis = toBtVec(desc.mAxis).normalized();

	btVector3 pivotA = T1.inverse() * globalAnchor;
	btVector3 pivotB = T2.inverse() * globalAnchor;
	btVector3 axisA = T1.getBasis().transpose() * globalAxis;
	btVector3 axisB = T2.getBasis().transpose() * globalAxis;

	auto* c = new btHingeConstraint(*b1->getBtBody(), *b2->getBtBody(), pivotA, pivotB, axisA, axisB);
	if (desc.mEnableLimit)
	{
		c->setLimit(std::min(desc.mLowerLimit, desc.mUpperLimit), std::max(desc.mLowerLimit, desc.mUpperLimit));
	}
	if (desc.mEnableMotor)
	{
		// btHingeConstraint defaults useReferenceFrameA=false (m_referenceSign=+1), matching
		// pbWorld's (omega1 - omega2).axis = +mTargetVelocity convention. Convert torque limit
		// (N*m) to per-step angular impulse (N*m*s at 60 Hz).
		c->enableAngularMotor(true, desc.mTargetVelocity, desc.mMaxForce * (1.0f / 60.0f));
	}
	mpDynamicsWorld->addConstraint(c, true);
}

void pbBullet276World::castRay(pbWorldRayCastResult& out, const pbVector& p, const pbVector& q) const
{
	out.mpBody = nullptr;
	out.mHitTime = 1.0f;
	out.mHitPosition = q;
	out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

	ClosestRayCb cb(toBtVec(p), toBtVec(q));
	mpDynamicsWorld->rayTest(toBtVec(p), toBtVec(q), cb);
	if (cb.hasHit())
	{
		auto it = mBodyMap.find(cb.m_collisionObject);
		out.mpBody = (it != mBodyMap.end()) ? it->second : nullptr;
		out.mHitTime = cb.m_closestHitFraction;
		out.mHitPosition = fromBtVec(cb.m_hitPointWorld);
		out.mHitNormal = fromBtVec(cb.m_hitNormalWorld);
	}
}

void pbBullet276World::step(float dt)
{
	// Advance keyframed bodies around pivot matching pbPlunger
	for (pbBullet276Body* kb : mKinematicBodies)
	{
		btRigidBody* rb = kb->getBtBody();
		btTransform cur = rb->getCenterOfMassTransform();
		btQuaternion curQ = cur.getRotation();
		btVector3 curPos = cur.getOrigin();

		const pbVector& av = kb->mKinematicAngVel;
		float angMag = pbVecLength(av);
		btQuaternion dQ = btQuaternion::getIdentity();
		if (angMag > 1e-6f)
		{
			dQ = btQuaternion(btVector3(av.x / angMag, av.y / angMag, av.z / angMag), angMag * dt);
		}
		btQuaternion nextQ = (dQ * curQ).normalized();

		btVector3 comLocal = toBtVec(kb->getCenterOfMassLocal());
		btVector3 pivot = curPos - quatRotate(curQ, comLocal);
		pivot += toBtVec(kb->mKinematicLinVel) * dt;
		btVector3 nextPos = pivot + quatRotate(nextQ, comLocal);

		btTransform nextT(nextQ, nextPos);
		rb->setCenterOfMassTransform(nextT);
		if (rb->getMotionState())
			rb->getMotionState()->setWorldTransform(nextT);
	}

	for (pbBullet276ParticleSystem* ps : mParticleSystems)
	{
		ps->update(dt, mpDynamicsWorld);
	}

	mpDynamicsWorld->stepSimulation(dt, 1, dt);
}

pbParticleSystem* pbBullet276World::createParticleSystem(const pbParticleSystemDesc& desc)
{
	auto* ps = new pbBullet276ParticleSystem(desc);
	mParticleSystems.push_back(ps);
	return ps;
}

const std::vector<pbVector>* pbBullet276World::getContacts()
{
	return nullptr;
}

void pbBullet276World::showContacts()
{
}

const float* pbBullet276World::getWorldColor() const
{
	return FW_COLOR_PURPLE;
}

void pbBullet276World::setBodyCollisionProfile(pbBody* pBody, unsigned int profile)
{
	if (!pBody || !mpDynamicsWorld) return;
	auto* bb = static_cast<pbBullet276Body*>(pBody);
	btRigidBody* rb = bb->getBtBody();
	if (!rb) return;

	short group = btBroadphaseProxy::DefaultFilter;
	short mask = btBroadphaseProxy::AllFilter;
	if (profile == PB_PROFILE_NO_COLLISION)
	{
		group = static_cast<short>(1 << 9);
		mask = 0;
	}
	else if (profile >= PB_PROFILE_RED && profile <= PB_PROFILE_BLUE)
	{
		// Use bits 6..8 so team profiles never collide with Bullet's StaticFilter (bit 1),
		// while still colliding with DEFAULT dynamic (bit 0) and DEFAULT static (bit 1) bodies.
		const short teamBit = static_cast<short>(1 << (profile + 5));
		group = teamBit;
		mask = static_cast<short>(teamBit | btBroadphaseProxy::DefaultFilter | btBroadphaseProxy::StaticFilter);
	}

	mBodyProfiles[rb] = profile;
	mpDynamicsWorld->removeRigidBody(rb);
	mpDynamicsWorld->addRigidBody(rb, group, mask);

	// Wake up dynamic bodies so stacks resting on a rotated floor immediately drop through
	btCollisionObjectArray& objs = mpDynamicsWorld->getCollisionObjectArray();
	for (int i = 0; i < objs.size(); ++i)
	{
		btRigidBody* other = btRigidBody::upcast(objs[i]);
		if (other && !other->isStaticOrKinematicObject())
			other->activate(true);
	}
}

void pbBullet276World::setBodyStaticNoCollision(pbBody* pBody)
{
	if (!pBody || !mpDynamicsWorld) return;
	auto* bb = static_cast<pbBullet276Body*>(pBody);
	btRigidBody* rb = bb->getBtBody();
	if (!rb) return;

	mpDynamicsWorld->removeRigidBody(rb);
	rb->setLinearVelocity(btVector3(0, 0, 0));
	rb->setAngularVelocity(btVector3(0, 0, 0));
	rb->setMassProps(btScalar(0.0f), btVector3(0, 0, 0));
	rb->updateInertiaTensor();
	rb->setCollisionFlags(rb->getCollisionFlags() | btCollisionObject::CF_STATIC_OBJECT | btCollisionObject::CF_NO_CONTACT_RESPONSE);
	mBodyProfiles[rb] = PB_PROFILE_NO_COLLISION;
	mpDynamicsWorld->addRigidBody(rb, static_cast<short>(1 << 8), static_cast<short>(0));
}

void pbBullet276World::queryBoxOverlap(const pbVector& center, const pbVector& halfExtents, unsigned int channelProfile, std::vector<pbBody*>& outBodies) const
{
	outBodies.clear();
	if (!mpDynamicsWorld) return;

	struct OverlapCb : public btBroadphaseAabbCallback
	{
		const std::unordered_map<const btCollisionObject*, pbBullet276Body*>& bodyMap;
		const std::unordered_map<const btCollisionObject*, unsigned int>& profiles;
		unsigned int channel;
		std::vector<pbBody*>& out;

		OverlapCb(
			const std::unordered_map<const btCollisionObject*, pbBullet276Body*>& bm,
			const std::unordered_map<const btCollisionObject*, unsigned int>& pr,
			unsigned int ch,
			std::vector<pbBody*>& o)
			: bodyMap(bm), profiles(pr), channel(ch), out(o) {}

		bool process(const btBroadphaseProxy* proxy) override
		{
			const auto* co = static_cast<const btCollisionObject*>(proxy->m_clientObject);
			if (!co) return true;
			const btRigidBody* rb = btRigidBody::upcast(co);
			if (!rb || rb->isStaticOrKinematicObject()) return true;
			unsigned int prof = PB_PROFILE_DEFAULT;
			auto pit = profiles.find(co);
			if (pit != profiles.end()) prof = pit->second;
			if (prof == PB_PROFILE_NO_COLLISION) return true;
			if (channel != PB_PROFILE_DEFAULT && prof != channel) return true;
			auto bit = bodyMap.find(co);
			if (bit != bodyMap.end() && bit->second)
				out.push_back(bit->second);
			return true;
		}
	};

	OverlapCb cb{ mBodyMap, mBodyProfiles, channelProfile, outBodies };
	const btVector3 bmin(center.x - halfExtents.x, center.y - halfExtents.y, center.z - halfExtents.z);
	const btVector3 bmax(center.x + halfExtents.x, center.y + halfExtents.y, center.z + halfExtents.z);
	mpDynamicsWorld->getBroadphase()->aabbTest(bmin, bmax, cb);
}

uint32_t pbBullet276World::getSleepingBodyCount() const
{
	if (!mpDynamicsWorld) return 0;
	uint32_t sleeping = 0;
	const btCollisionObjectArray& objs = mpDynamicsWorld->getCollisionObjectArray();
	for (int i = 0; i < objs.size(); ++i)
	{
		const btRigidBody* rb = btRigidBody::upcast(objs[i]);
		if (rb && !rb->isStaticOrKinematicObject() && !rb->isActive())
			++sleeping;
	}
	return sleeping;
}

uint32_t pbBullet276World::applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward)
{
	if (!mpDynamicsWorld || radius <= 1e-4f) return 0;
	const btVector3 center(cx, cy, cz);
	const float radiusSq = radius * radius;
	uint32_t affected = 0;
	btCollisionObjectArray& objs = mpDynamicsWorld->getCollisionObjectArray();
	for (int i = 0; i < objs.size(); ++i)
	{
		btRigidBody* rb = btRigidBody::upcast(objs[i]);
		if (!rb || rb->isStaticOrKinematicObject())
			continue;
		const btVector3 pos = rb->getCenterOfMassPosition();
		const btVector3 d = pos - center;
		const float distSq = static_cast<float>(d.length2());
		if (distSq >= radiusSq)
			continue;
		const float dist = std::sqrt(distSq);
		const float t = 1.0f - (dist / radius);
		const float falloff = t * (0.4f + 0.6f * t);
		const btVector3 dir = (dist > 1e-4f) ? (d / dist) : btVector3(0.0f, 1.0f, 0.0f);
		const btVector3 dv = dir * (strength * falloff) + btVector3(0.0f, upward * falloff, 0.0f);
		const float wScale = strength * 0.25f * falloff;
		const btVector3 dw(dir.getZ() * wScale, 0.0f, -dir.getX() * wScale);
		rb->activate(true);
		rb->setLinearVelocity(rb->getLinearVelocity() + dv);
		rb->setAngularVelocity(rb->getAngularVelocity() + dw);
		++affected;
	}
	return affected;
}
