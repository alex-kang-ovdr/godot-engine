#include "pbJoltWorld.h"
#include "pbJoltBridge.h"
#include <atomic>

#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/JobSystemSingleThreaded.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyInterface.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseQuery.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>
#include <Jolt/Physics/Collision/Shape/OffsetCenterOfMassShape.h>
#include <Jolt/Physics/Constraints/PointConstraint.h>
#include <Jolt/Physics/Constraints/SliderConstraint.h>
#include <Jolt/Physics/Constraints/HingeConstraint.h>

#ifdef PB_JOLT_FORGE
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#endif

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <psapi.h>
#elif defined(__ANDROID__)
#include <malloc.h>
#include <sys/mman.h>
#endif

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace
{
static std::once_flag gJoltInitOnce;
static int gJoltAllowSleep = 0;
static int gJoltVelSteps = 10;
static int gJoltPosSteps = 2;
static bool gJoltSolverExplicit = false;
static int gJoltStage4Flags = 19;
static int gJoltStage5Flags = 31;
static int gJoltStage6Flags = 63;
static bool gJoltStageExplicit = false;
static int gJoltPerfProfile = -1;
#ifdef PB_JOLT_FORGE
struct JoltProfAccum
{
	uint64_t ticks = 0;
	double total_ms = 0.0, find_ms = 0.0, fin_ms = 0.0, vel_ms = 0.0, int_ms = 0.0, pos_ms = 0.0, rest_ms = 0.0;
	uint64_t sum_active = 0, sum_contacts = 0, sum_islands = 0, max_isl_peak = 0, max_contacts_peak = 0;
	double find_bp_ms = 0.0, find_cache_ms = 0.0, find_direct_ms = 0.0, find_generic_ms = 0.0, find_setup_ms = 0.0;
	uint64_t sum_bp_pairs = 0, sum_cache_hits = 0, sum_cache_misses = 0, sum_direct_calls = 0, sum_direct_hits = 0, sum_generic_calls = 0, sum_contacts_added = 0;
};
static thread_local JoltProfAccum gProfAccum;
#endif

static void joltTraceImpl(const char* inFMT, ...)
{
	va_list list;
	va_start(list, inFMT);
	std::fprintf(stderr, "[JoltTrace] ");
	std::vfprintf(stderr, inFMT, list);
	std::fprintf(stderr, "\n");
	std::fflush(stderr);
	va_end(list);
}

static void ensureJoltInitialized()
{
	std::call_once(gJoltInitOnce, []() {
		JPH::RegisterDefaultAllocator();
		JPH::Trace = joltTraceImpl;
		if (JPH::Factory::sInstance == nullptr)
		{
			JPH::Factory::sInstance = new JPH::Factory();
		}
		JPH::RegisterTypes();
	});
}

namespace Layers
{
	static constexpr JPH::ObjectLayer NON_MOVING = 0;
	static constexpr JPH::ObjectLayer MOVING = 1;
	static constexpr JPH::ObjectLayer NUM_LAYERS = 2;
}

namespace BroadPhaseLayers
{
	static constexpr JPH::BroadPhaseLayer NON_MOVING(0);
	static constexpr JPH::BroadPhaseLayer MOVING(1);
	static constexpr JPH::uint NUM_LAYERS = 2;
}

static inline JPH::Vec3 toJphVec(const pbVector& v)
{
	return JPH::Vec3(v.x, v.y, v.z);
}

static inline pbVector fromJphVec(const JPH::Vec3& v)
{
	return pbVector(v.GetX(), v.GetY(), v.GetZ());
}

static inline JPH::Quat toJphQuat(const pbMatrix& m)
{
	JPH::Mat44 mat(
		JPH::Vec4(m.c1.x, m.c1.y, m.c1.z, 0.0f),
		JPH::Vec4(m.c2.x, m.c2.y, m.c2.z, 0.0f),
		JPH::Vec4(m.c3.x, m.c3.y, m.c3.z, 0.0f),
		JPH::Vec4(0.0f, 0.0f, 0.0f, 1.0f));
	JPH::Quat q = mat.GetQuaternion();
	const float len = q.Length();
	if (len > 1e-6f)
		return q / len;
	return JPH::Quat::sIdentity();
}

static inline pbMatrix fromJphQuat(const JPH::Quat& q)
{
	JPH::Mat44 mat = JPH::Mat44::sRotation(q);
	JPH::Vec3 c0 = mat.GetAxisX();
	JPH::Vec3 c1 = mat.GetAxisY();
	JPH::Vec3 c2 = mat.GetAxisZ();
	return pbMatrix(fromJphVec(c0), fromJphVec(c1), fromJphVec(c2));
}

static inline JPH::Vec3 pickPerpAxis(const JPH::Vec3& axis)
{
	JPH::Vec3 n = axis.Normalized();
	JPH::Vec3 ref = (std::fabs(n.GetX()) < 0.9f) ? JPH::Vec3::sAxisX() : JPH::Vec3::sAxisY();
	return n.Cross(ref).Normalized();
}

static inline uint64_t makePairKey(uint32_t a, uint32_t b)
{
	if (a > b) std::swap(a, b);
	return (static_cast<uint64_t>(a) << 32) | static_cast<uint64_t>(b);
}
} // namespace

// ---------------------------------------------------------------------------
// Internal Jolt helper classes
// ---------------------------------------------------------------------------
struct pbJoltWorld::ConstrainedPairGroupFilter : public JPH::GroupFilter
{
	std::unordered_set<uint64_t> mDisabledPairs;

	void disablePair(uint32_t g1, uint32_t g2)
	{
		mDisabledPairs.insert(makePairKey(g1, g2));
	}

	bool CanCollide(const JPH::CollisionGroup& inGroup1, const JPH::CollisionGroup& inGroup2) const override
	{
		const uint32_t p1 = inGroup1.GetSubGroupID();
		const uint32_t p2 = inGroup2.GetSubGroupID();
		if (p1 == pbWorld::PB_PROFILE_NO_COLLISION || p2 == pbWorld::PB_PROFILE_NO_COLLISION)
			return false;
		if (p1 != pbWorld::PB_PROFILE_DEFAULT && p2 != pbWorld::PB_PROFILE_DEFAULT && p1 != p2)
			return false;
		if (mDisabledPairs.empty())
			return true;
		const uint32_t g1 = inGroup1.GetGroupID();
		const uint32_t g2 = inGroup2.GetGroupID();
		if (g1 == JPH::CollisionGroup::cInvalidGroup || g2 == JPH::CollisionGroup::cInvalidGroup)
			return true;
		return mDisabledPairs.find(makePairKey(g1, g2)) == mDisabledPairs.end();
	}
};

struct pbJoltWorld::BroadPhaseLayerInterfaceImpl final : public JPH::BroadPhaseLayerInterface
{
	JPH::BroadPhaseLayer mObjectToBroadPhase[Layers::NUM_LAYERS];

	BroadPhaseLayerInterfaceImpl()
	{
		mObjectToBroadPhase[Layers::NON_MOVING] = BroadPhaseLayers::NON_MOVING;
		mObjectToBroadPhase[Layers::MOVING] = BroadPhaseLayers::MOVING;
	}

	JPH::uint GetNumBroadPhaseLayers() const override { return BroadPhaseLayers::NUM_LAYERS; }

	JPH::BroadPhaseLayer GetBroadPhaseLayer(JPH::ObjectLayer inLayer) const override
	{
		return mObjectToBroadPhase[inLayer];
	}

#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
	const char* GetBroadPhaseLayerName(JPH::BroadPhaseLayer inLayer) const override
	{
		switch ((JPH::BroadPhaseLayer::Type)inLayer)
		{
		case (JPH::BroadPhaseLayer::Type)BroadPhaseLayers::NON_MOVING: return "NON_MOVING";
		case (JPH::BroadPhaseLayer::Type)BroadPhaseLayers::MOVING: return "MOVING";
		default: return "INVALID";
		}
	}
#endif
};

struct pbJoltWorld::ObjectVsBroadPhaseLayerFilterImpl final : public JPH::ObjectVsBroadPhaseLayerFilter
{
	bool ShouldCollide(JPH::ObjectLayer inLayer1, JPH::BroadPhaseLayer inLayer2) const override
	{
		switch (inLayer1)
		{
		case Layers::NON_MOVING:
			return inLayer2 == BroadPhaseLayers::MOVING;
		case Layers::MOVING:
			return true;
		default:
			return false;
		}
	}
};

struct pbJoltWorld::ObjectLayerPairFilterImpl final : public JPH::ObjectLayerPairFilter
{
	bool ShouldCollide(JPH::ObjectLayer inObject1, JPH::ObjectLayer inObject2) const override
	{
		switch (inObject1)
		{
		case Layers::NON_MOVING:
			return inObject2 == Layers::MOVING;
		case Layers::MOVING:
			return true;
		default:
			return false;
		}
	}
};

struct pbJoltWorld::ContactRecorder final : public JPH::ContactListener
{
	pbJoltWorld* mpWorld;
	explicit ContactRecorder(pbJoltWorld* w) : mpWorld(w) {}

	void recordManifold(const JPH::ContactManifold& inManifold)
	{
		for (JPH::uint i = 0; i < inManifold.mRelativeContactPointsOn1.size(); ++i)
		{
			JPH::RVec3 pt = inManifold.GetWorldSpaceContactPointOn1(i);
			mpWorld->recordContactPoint(pbVector(static_cast<float>(pt.GetX()), static_cast<float>(pt.GetY()), static_cast<float>(pt.GetZ())));
		}
	}

	void OnContactAdded(const JPH::Body&, const JPH::Body&, const JPH::ContactManifold& inManifold, JPH::ContactSettings&) override
	{
		recordManifold(inManifold);
	}

	void OnContactPersisted(const JPH::Body&, const JPH::Body&, const JPH::ContactManifold& inManifold, JPH::ContactSettings&) override
	{
		recordManifold(inManifold);
	}
};

// ---------------------------------------------------------------------------
// pbJoltBody
// ---------------------------------------------------------------------------
pbJoltBody::pbJoltBody(pbJoltWorld* pWorld, JPH::BodyID bodyId, const pbShape* pPbShape, uint32_t groupId, bool isKeyframed, const pbVector& comLocal)
	: mKinematicLinVel(0.0f, 0.0f, 0.0f)
	, mKinematicAngVel(0.0f, 0.0f, 0.0f)
	, mpWorld(pWorld)
	, mBodyId(bodyId)
	, mpPbShape(pPbShape)
	, mGroupId(groupId)
	, mKeyframed(isKeyframed)
	, mCenterOfMassLocal(comLocal)
{
}

pbJoltBody::~pbJoltBody(void) = default;

void pbJoltBody::setPosition(const pbVector& p)
{
	mpWorld->getSystem().GetBodyInterface().SetPosition(mBodyId, toJphVec(p), JPH::EActivation::Activate);
}

void pbJoltBody::getPosition(pbVector& out) const
{
	JPH::RVec3 p = mpWorld->getSystem().GetBodyInterfaceNoLock().GetPosition(mBodyId);
	out.x = static_cast<float>(p.GetX());
	out.y = static_cast<float>(p.GetY());
	out.z = static_cast<float>(p.GetZ());
}

void pbJoltBody::setOrientation(const pbMatrix& R)
{
	mpWorld->getSystem().GetBodyInterface().SetRotation(mBodyId, toJphQuat(R), JPH::EActivation::Activate);
}

void pbJoltBody::getOrientation(pbMatrix& out) const
{
	JPH::Quat q = mpWorld->getSystem().GetBodyInterfaceNoLock().GetRotation(mBodyId);
	out = fromJphQuat(q);
}

void pbJoltBody::setLinearVelocity(const pbVector& v)
{
	mpWorld->getSystem().GetBodyInterface().SetLinearVelocity(mBodyId, toJphVec(v));
}

void pbJoltBody::getLinearVelocity(pbVector& out) const
{
	out = fromJphVec(mpWorld->getSystem().GetBodyInterfaceNoLock().GetLinearVelocity(mBodyId));
}

void pbJoltBody::setAngularVelocity(const pbVector& w)
{
	mpWorld->getSystem().GetBodyInterface().SetAngularVelocity(mBodyId, toJphVec(w));
}

void pbJoltBody::getAngularVelocity(pbVector& out) const
{
	out = fromJphVec(mpWorld->getSystem().GetBodyInterfaceNoLock().GetAngularVelocity(mBodyId));
}

void pbJoltBody::setMovement(const pbVector&, float)
{
}

const pbShape* pbJoltBody::getShape(void) const
{
	return mpPbShape;
}

void pbJoltBody::castRay(pbBodyRayCastResult& out, const pbVector& p, const pbVector& q) const
{
	out.mHitTime = 1.0f;
	out.mHitPosition = q;
	out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

	JPH::BodyLockRead lock(mpWorld->getSystem().GetBodyLockInterfaceNoLock(), mBodyId);
	if (!lock.Succeeded())
		return;

	const JPH::Body& body = lock.GetBody();
	const JPH::Shape* shape = body.GetShape();
	if (!shape)
		return;

	const JPH::RMat44 invCom = body.GetInverseCenterOfMassTransform();
	const JPH::Vec3 localOrigin = JPH::Vec3(invCom * toJphVec(p));
	const JPH::Vec3 localEnd = JPH::Vec3(invCom * toJphVec(q));
	const JPH::RayCast ray(localOrigin, localEnd - localOrigin);

	JPH::RayCastResult hit;
	JPH::SubShapeIDCreator creator;
	if (shape->CastRay(ray, creator, hit))
	{
		out.mHitTime = hit.mFraction;
		out.mHitPosition = p + hit.mFraction * (q - p);
		const JPH::Vec3 worldNormal = body.GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, toJphVec(out.mHitPosition));
		out.mHitNormal = fromJphVec(worldNormal);
	}
}

// ---------------------------------------------------------------------------
// pbJoltParticleSystem
// ---------------------------------------------------------------------------
pbJoltParticleSystem::pbJoltParticleSystem(const pbParticleSystemDesc& desc)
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

uint32_t pbJoltParticleSystem::nextRand()
{
	mRngState = mRngState * 1664525u + 1013904223u;
	return mRngState;
}

float pbJoltParticleSystem::randFloat(float lo, float hi)
{
	const float u = static_cast<float>(nextRand() & 0x00FFFFFFu) / static_cast<float>(0x01000000u);
	return lo + (hi - lo) * u;
}

void pbJoltParticleSystem::createParticles(std::vector<pbVector>&, std::vector<pbVector>&, std::vector<int>)
{
}

const std::vector<pbVector>* pbJoltParticleSystem::getPositions()
{
	return &mReturnPositions;
}

void pbJoltParticleSystem::setTimeToLive(float timeToLive)
{
	mTimeToLive = timeToLive;
}

void pbJoltParticleSystem::createEmitter(const pbVector& pos, const pbVector& velocity, float rate, float cone_angle)
{
	pbJoltEmitter em;
	em.pos = pos;
	em.vel = velocity;
	em.rate = rate;
	em.angle = cone_angle;
	em.frac = 0.0f;
	mEmitters.push_back(em);
}

void pbJoltParticleSystem::update(float dt, pbJoltWorld* pWorld)
{
	pWorld->ensureBroadPhaseOptimized();
	pbVector gravity;
	pWorld->getGravity(gravity);
	mReturnPositions.clear();

	const JPH::NarrowPhaseQuery& npq = pWorld->getSystem().GetNarrowPhaseQueryNoLock();
	const JPH::BodyLockInterfaceNoLock& bli = pWorld->getSystem().GetBodyLockInterfaceNoLock();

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

		JPH::RRayCast ray(toJphVec(curPos), toJphVec(candPos - curPos));
		JPH::RayCastResult hit;
		if (npq.CastRay(ray, hit))
		{
			const JPH::RVec3 hitPosJ = ray.GetPointOnRay(hit.mFraction);
			pbVector hitPos(static_cast<float>(hitPosJ.GetX()), static_cast<float>(hitPosJ.GetY()), static_cast<float>(hitPosJ.GetZ()));
			pbVector normal(0.0f, 1.0f, 0.0f);
			pbVector pointVel(0.0f, 0.0f, 0.0f);

			JPH::BodyLockRead lock(bli, hit.mBodyID);
			if (lock.Succeeded())
			{
				const JPH::Body& b = lock.GetBody();
				normal = fromJphVec(b.GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hitPosJ));
				if (!b.IsStatic())
				{
					pointVel = fromJphVec(b.GetPointVelocity(hitPosJ));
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
		pbJoltEmitter& em = mEmitters[e];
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

			JPH::Vec3 rnd(randFloat(-1.0f, 1.0f), randFloat(-1.0f, 1.0f), randFloat(-1.0f, 1.0f));
			JPH::Vec3 emVel = toJphVec(em.vel);
			JPH::Vec3 axis = rnd.Cross(emVel);
			if (axis.LengthSq() < 1e-8f)
				axis = pickPerpAxis(emVel);
			else
				axis = axis.Normalized();
			float ang = randFloat(0.0f, em.angle);
			JPH::Quat rot = JPH::Quat::sRotation(axis, ang);
			mVelocities[idx] = fromJphVec(rot * emVel);
		}
	}
}

// PlayForge v7-3 / v7-33: Demand-grown reusable TempAllocator (starts at 2 MB so small/medium scenes beat Havok RAM,
// grows once between steps when heavy scenes exceed capacity; on Android uses mmap/munmap + scudo purge to eliminate 1s VmHWM zombie spike!)
class PlayForgeGrowableTempAllocator final : public JPH::TempAllocator
{
public:
	explicit PlayForgeGrowableTempAllocator(JPH::uint inInitialSize)
		: mCapacity(inInitialSize)
		, mPeakNeeded(inInitialSize)
	{
		mBase = AllocSlab(mCapacity);
	}

	~PlayForgeGrowableTempAllocator() override
	{
		FreeSlab(mBase, mCapacity);
	}

	void* Allocate(JPH::uint inSize) override
	{
		if (inSize == 0)
			return nullptr;
		const JPH::uint aligned = (inSize + 15u) & ~15u;
		const JPH::uint new_top = mTop + aligned;
		if (new_top <= mCapacity)
		{
			void* ptr = mBase + mTop;
			mTop = new_top;
			if (mOverflowBytes > 0 && mTop + mOverflowBytes > mPeakNeeded)
				mPeakNeeded = mTop + mOverflowBytes;
			return ptr;
		}
		mOverflowBytes += aligned;
		if (mTop + mOverflowBytes > mPeakNeeded)
			mPeakNeeded = mTop + mOverflowBytes;
		return mFallback.Allocate(inSize);
	}

	void Free(void* inAddress, JPH::uint inSize) override
	{
		if (inAddress == nullptr)
			return;
		const JPH::uint aligned = (inSize + 15u) & ~15u;
		const auto* p = static_cast<const JPH::uint8*>(inAddress);
		if (p >= mBase && p < mBase + mCapacity)
		{
			mTop -= aligned;
		}
		else
		{
			mFallback.Free(inAddress, inSize);
			if (mOverflowBytes >= aligned)
				mOverflowBytes -= aligned;
			else
				mOverflowBytes = 0;
		}
		if (mTop == 0 && mOverflowBytes == 0 && mPeakNeeded > mCapacity)
		{
			const JPH::uint target = mPeakNeeded + (mPeakNeeded >> 3);
			const JPH::uint new_cap = (target + (1024u * 1024u - 1u)) & ~(1024u * 1024u - 1u);
			FreeSlab(mBase, mCapacity);
#if defined(__ANDROID__) && defined(M_PURGE)
			mallopt(M_PURGE, 0);
#endif
			mCapacity = new_cap;
			mBase = AllocSlab(mCapacity);
		}
	}

private:
	static JPH::uint8* AllocSlab(JPH::uint inSize)
	{
		if (inSize == 0)
			return nullptr;
#ifdef __ANDROID__
		if (inSize >= 2u * 1024u * 1024u && (inSize & 4095u) == 0u)
		{
			void* p = mmap(nullptr, inSize, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
			if (p != MAP_FAILED)
				return static_cast<JPH::uint8*>(p);
		}
#endif
		return static_cast<JPH::uint8*>(JPH::AlignedAllocate(inSize, 64));
	}

	static void FreeSlab(JPH::uint8* inPtr, JPH::uint inSize)
	{
		if (inPtr == nullptr)
			return;
#ifdef __ANDROID__
		if (inSize >= 2u * 1024u * 1024u && (inSize & 4095u) == 0u)
		{
			munmap(inPtr, inSize);
			return;
		}
#else
		(void)inSize;
#endif
		JPH::AlignedFree(inPtr);
	}

	JPH::uint8* mBase = nullptr;
	JPH::uint mCapacity = 0;
	JPH::uint mTop = 0;
	JPH::uint mOverflowBytes = 0;
	JPH::uint mPeakNeeded = 0;
	JPH::TempAllocatorMalloc mFallback;
};

// ---------------------------------------------------------------------------
// pbJoltWorld
// ---------------------------------------------------------------------------
#ifdef __ANDROID__
static constexpr int kPbJoltMaxThreads = 4;
#else
static constexpr int kPbJoltMaxThreads = 32;
#endif

pbJoltWorld::pbJoltWorld(int threadCount, const char* customName, const float* colorRgba)
	: mThreadCount(std::max(1, std::min(kPbJoltMaxThreads, threadCount)))
	, mNextGroupId(1)
	, mBroadPhaseDirty(false)
	, mShowContacts(false)
{
	ensureJoltInitialized();

#ifdef PB_JOLT_FORGE
	{
		char envBuf[32] = {};
		int profile = (gJoltPerfProfile >= 0) ? gJoltPerfProfile : int(JPH::EPlayForgePhysicsProfile::Standard);
		if (gJoltPerfProfile < 0)
		{
#ifdef _WIN32
			if (GetEnvironmentVariableA("PLAYFORGE_JOLT_PERF_PROFILE", envBuf, sizeof(envBuf)) > 0)
			{
				const int parsed = JPH::PlayForgeParsePhysicsProfileEnv(envBuf);
				if (parsed >= 0) profile = parsed;
			}
#else
			if (const char* v = std::getenv("PLAYFORGE_JOLT_PERF_PROFILE"))
			{
				const int parsed = JPH::PlayForgeParsePhysicsProfileEnv(v);
				if (parsed >= 0) profile = parsed;
			}
#endif
		}
		JPH::PlayForgeApplyPhysicsProfile(profile);

		int flags = gJoltStageExplicit ? gJoltStage4Flags : JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed);
		int stage5 = gJoltStageExplicit ? gJoltStage5Flags : JPH::g_playforge_stage5_flags.load(std::memory_order_relaxed);
		int stage6 = gJoltStageExplicit ? gJoltStage6Flags : JPH::g_playforge_stage6_flags.load(std::memory_order_relaxed);
		int stage7 = JPH::g_playforge_stage7_flags.load(std::memory_order_relaxed);
		int stage8 = JPH::g_playforge_stage8_flags.load(std::memory_order_relaxed);
		int stage9 = JPH::g_playforge_stage9_flags.load(std::memory_order_relaxed);
		int stage10 = JPH::g_playforge_stage10_flags.load(std::memory_order_relaxed);
		int stage11 = JPH::g_playforge_stage11_flags.load(std::memory_order_relaxed);
		int approx = JPH::g_playforge_approx_flags.load(std::memory_order_relaxed);
		if (!gJoltStageExplicit)
		{
#ifdef _WIN32
			if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE4", envBuf, sizeof(envBuf)) > 0)
			{
				flags = std::atoi(envBuf);
			}
			if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE5", envBuf, sizeof(envBuf)) > 0)
			{
				stage5 = std::atoi(envBuf);
			}
			if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE6", envBuf, sizeof(envBuf)) > 0)
			{
				stage6 = std::atoi(envBuf);
			}
#else
			if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE4")) flags = std::atoi(v);
			if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE5")) stage5 = std::atoi(v);
			if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE6")) stage6 = std::atoi(v);
#endif
		}
#ifdef _WIN32
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE7", envBuf, sizeof(envBuf)) > 0)
		{
			stage7 = std::atoi(envBuf);
		}
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE8", envBuf, sizeof(envBuf)) > 0)
		{
			stage8 = std::atoi(envBuf);
		}
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE9", envBuf, sizeof(envBuf)) > 0)
		{
			stage9 = std::atoi(envBuf);
		}
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE10", envBuf, sizeof(envBuf)) > 0)
		{
			stage10 = std::atoi(envBuf);
		}
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_STAGE11", envBuf, sizeof(envBuf)) > 0)
		{
			stage11 = std::atoi(envBuf);
		}
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_APPROX", envBuf, sizeof(envBuf)) > 0)
		{
			approx = std::atoi(envBuf);
		}
#else
		(void)envBuf;
		if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE7")) stage7 = std::atoi(v);
		if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE8")) stage8 = std::atoi(v);
		if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE9")) stage9 = std::atoi(v);
		if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE10")) stage10 = std::atoi(v);
		if (const char* v = std::getenv("PLAYFORGE_JOLT_STAGE11")) stage11 = std::atoi(v);
		if (const char* v = std::getenv("PLAYFORGE_JOLT_APPROX")) approx = std::atoi(v);
#endif
		JPH::g_playforge_stage4_flags.store(flags, std::memory_order_relaxed);
		JPH::g_playforge_stage5_flags.store(stage5, std::memory_order_relaxed);
		JPH::g_playforge_stage6_flags.store(stage6, std::memory_order_relaxed);
		JPH::g_playforge_stage7_flags.store(stage7, std::memory_order_relaxed);
		JPH::g_playforge_stage8_flags.store(stage8, std::memory_order_relaxed);
		JPH::g_playforge_stage9_flags.store(stage9, std::memory_order_relaxed);
		JPH::g_playforge_stage10_flags.store(stage10, std::memory_order_relaxed);
		JPH::g_playforge_stage11_flags.store(stage11, std::memory_order_relaxed);
		JPH::g_playforge_approx_flags.store(approx, std::memory_order_relaxed);
		int prof = 0;
#ifdef _WIN32
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_PROFILE", envBuf, sizeof(envBuf)) > 0)
		{
			prof = std::atoi(envBuf);
		}
#else
		if (const char* v = std::getenv("PLAYFORGE_JOLT_PROFILE")) prof = std::atoi(v);
#endif
		JPH::g_playforge_jolt_profile.store(prof != 0, std::memory_order_relaxed);
		JPH::g_playforge_narrow_stats_enabled.store(prof != 0, std::memory_order_relaxed);
		JPH::g_playforge_gsk_stats.Reset();
		gProfAccum = {};
		JPH::g_playforge_gsk_mode.store(2, std::memory_order_relaxed);
		// pbJoltWorld uses stock sDefaultSimCollideBodyVsBody and ContactRecorder does not override OnContactValidate
		JPH::g_playforge_default_non_sensor_collide.store(true, std::memory_order_relaxed);
		JPH::g_playforge_skip_contact_validate.store(true, std::memory_order_relaxed);
	}
#endif

	if (customName && customName[0] != '\0')
	{
		mName = customName;
	}
	else
	{
#ifdef PB_JOLT_FORGE
		mName = (mThreadCount > 1) ? "Jolt-Forge MT" : "Jolt-Forge ST";
#else
		mName = (mThreadCount > 1) ? "Jolt-Stock MT" : "Jolt-Stock ST";
#endif
	}

	if (colorRgba)
	{
		for (int i = 0; i < 4; ++i) mColor[i] = colorRgba[i];
	}
	else
	{
#ifdef PB_JOLT_FORGE
		mColor[0] = 0.0f; mColor[1] = 0.85f; mColor[2] = 1.0f; mColor[3] = 1.0f;
#else
		mColor[0] = 0.2f; mColor[1] = 0.5f; mColor[2] = 1.0f; mColor[3] = 1.0f;
#endif
	}

	// PlayForge v7-3: Demand-grown 2 MB initial TempAllocator (grows once between steps on heavy scenes, zero per-frame page-faults)
	mTempAllocator = std::make_unique<PlayForgeGrowableTempAllocator>(2 * 1024 * 1024);
	if (mThreadCount <= 1)
	{
		mJobSystem = std::make_unique<JPH::JobSystemSingleThreaded>(JPH::cMaxPhysicsJobs);
	}
	else
	{
		mJobSystem = std::make_unique<JPH::JobSystemThreadPool>(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, mThreadCount - 1);
	}

	mBpLayerInterface = std::make_unique<BroadPhaseLayerInterfaceImpl>();
	mObjVsBpFilter = std::make_unique<ObjectVsBroadPhaseLayerFilterImpl>();
	mObjPairFilter = std::make_unique<ObjectLayerPairFilterImpl>();
	mGroupFilter = new ConstrainedPairGroupFilter();

	mPhysicsSystem = std::make_unique<JPH::PhysicsSystem>();
	constexpr JPH::uint cMaxBodies = 32768;
	constexpr JPH::uint cNumBodyMutexes = 0;
	constexpr JPH::uint cMaxBodyPairs = 262144;
	constexpr JPH::uint cMaxContactConstraints = 262144;
	mPhysicsSystem->Init(cMaxBodies, cNumBodyMutexes, cMaxBodyPairs, cMaxContactConstraints,
		*mBpLayerInterface, *mObjVsBpFilter, *mObjPairFilter);

	JPH::PhysicsSettings settings = mPhysicsSystem->GetPhysicsSettings();
	settings.mAllowSleeping = (gJoltAllowSleep != 0);
	int velSteps = gJoltVelSteps;
	int posSteps = gJoltPosSteps;
	if (!gJoltSolverExplicit)
	{
#ifdef _WIN32
		char sbuf[32] = {};
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_VEL_STEPS", sbuf, sizeof(sbuf)) > 0) velSteps = std::atoi(sbuf);
		if (GetEnvironmentVariableA("PLAYFORGE_JOLT_POS_STEPS", sbuf, sizeof(sbuf)) > 0) posSteps = std::atoi(sbuf);
#else
		if (const char* v = std::getenv("PLAYFORGE_JOLT_VEL_STEPS")) velSteps = std::atoi(v);
		if (const char* v = std::getenv("PLAYFORGE_JOLT_POS_STEPS")) posSteps = std::atoi(v);
#endif
	}
	settings.mNumVelocitySteps = static_cast<JPH::uint>(std::max(1, std::min(32, velSteps)));
	settings.mNumPositionSteps = static_cast<JPH::uint>(std::max(1, std::min(16, posSteps)));
	mBaseSolverVelSteps = settings.mNumVelocitySteps;
	mBaseSolverPosSteps = settings.mNumPositionSteps;
	mLastSolverVelSteps = settings.mNumVelocitySteps;
	mLastSolverPosSteps = settings.mNumPositionSteps;
	mPhysicsSystem->SetPhysicsSettings(settings);

	mPhysicsSystem->SetGravity(JPH::Vec3(0.0f, -10.0f, 0.0f));
#ifdef PB_JOLT_FORGE
	// Built-in inlined min() friction/restitution combiner (zero indirect function-pointer call per contact)
	mPhysicsSystem->SetCombineFrictionMin();
	mPhysicsSystem->SetCombineRestitutionMin();
#else
	mPhysicsSystem->SetCombineFriction([](const JPH::Body& b1, const JPH::SubShapeID&, const JPH::Body& b2, const JPH::SubShapeID&) {
		return std::min(b1.GetFriction(), b2.GetFriction());
	});
	mPhysicsSystem->SetCombineRestitution([](const JPH::Body& b1, const JPH::SubShapeID&, const JPH::Body& b2, const JPH::SubShapeID&) {
		return std::min(b1.GetRestitution(), b2.GetRestitution());
	});
#endif
}

pbJoltWorld::~pbJoltWorld(void)
{
#ifdef PB_JOLT_FORGE
	if (JPH::g_playforge_jolt_profile.load(std::memory_order_relaxed) && gProfAccum.ticks > 0)
	{
		const double inv = 1.0 / static_cast<double>(gProfAccum.ticks);
		std::fprintf(stderr,
			"[JOLT_PROF_AVG %s] ticks=%llu avg=%.3fms [find=%.3f(%.0f%%) fin=%.3f(%.0f%%) vel=%.3f(%.0f%%) int=%.3f(%.0f%%) pos=%.3f(%.0f%%) rest=%.3f] active=%.0f contacts=%.0f(peak=%llu) islands=%.0f max_isl_peak=%llu\n",
			mName.c_str(),
			static_cast<unsigned long long>(gProfAccum.ticks),
			gProfAccum.total_ms * inv,
			gProfAccum.find_ms * inv, 100.0 * gProfAccum.find_ms / std::max(1e-9, gProfAccum.total_ms),
			gProfAccum.fin_ms * inv, 100.0 * gProfAccum.fin_ms / std::max(1e-9, gProfAccum.total_ms),
			gProfAccum.vel_ms * inv, 100.0 * gProfAccum.vel_ms / std::max(1e-9, gProfAccum.total_ms),
			gProfAccum.int_ms * inv, 100.0 * gProfAccum.int_ms / std::max(1e-9, gProfAccum.total_ms),
			gProfAccum.pos_ms * inv, 100.0 * gProfAccum.pos_ms / std::max(1e-9, gProfAccum.total_ms),
			gProfAccum.rest_ms * inv,
			gProfAccum.sum_active * inv,
			gProfAccum.sum_contacts * inv,
			static_cast<unsigned long long>(gProfAccum.max_contacts_peak),
			gProfAccum.sum_islands * inv,
			static_cast<unsigned long long>(gProfAccum.max_isl_peak));
		const double bp_tot = gProfAccum.find_bp_ms * inv;
		const double ca_tot = gProfAccum.find_cache_ms * inv;
		const double di_tot = gProfAccum.find_direct_ms * inv;
		const double ge_tot = gProfAccum.find_generic_ms * inv;
		const double su_tot = gProfAccum.find_setup_ms * inv;
		std::fprintf(stderr,
			"[JOLT_FIND_AVG %s] thread_ms [bp=%.3f cache=%.3f direct_incl_setup=%.3f generic_incl_setup=%.3f setup=%.3f] pairs=%.0f cache_hit=%.0f(%.1f%%) dir=%.0f(hit=%.0f) gen=%.0f add=%.0f\n",
			mName.c_str(),
			bp_tot, ca_tot, di_tot, ge_tot, su_tot,
			gProfAccum.sum_bp_pairs * inv,
			gProfAccum.sum_cache_hits * inv,
			100.0 * static_cast<double>(gProfAccum.sum_cache_hits) / std::max<double>(1.0, static_cast<double>(gProfAccum.sum_bp_pairs)),
			gProfAccum.sum_direct_calls * inv,
			gProfAccum.sum_direct_hits * inv,
			gProfAccum.sum_generic_calls * inv,
			gProfAccum.sum_contacts_added * inv);
		std::fprintf(stderr,
			"[JOLT_GSK_AVG %s] early_sep=%.0f gjk=%.0f epa=%.0f warm=%.0f\n",
			mName.c_str(),
			JPH::g_playforge_gsk_stats.gsk_early_sep.load(std::memory_order_relaxed) * inv,
			JPH::g_playforge_gsk_stats.gjk_calls.load(std::memory_order_relaxed) * inv,
			JPH::g_playforge_gsk_stats.epa_calls.load(std::memory_order_relaxed) * inv,
			JPH::g_playforge_gsk_stats.gsk_warm_hits.load(std::memory_order_relaxed) * inv);
		std::fflush(stderr);
	}
#endif
	if (mPhysicsSystem)
	{
		mPhysicsSystem->SetContactListener(nullptr);
		for (auto& ce : mConstraints)
		{
			mPhysicsSystem->RemoveConstraint(ce.constraint.GetPtr());
		}
		mConstraints.clear();

		JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
		for (auto& kv : mBodyMap)
		{
			JPH::BodyID id = kv.second->getBodyId();
			if (bi.IsAdded(id))
				bi.RemoveBody(id);
			bi.DestroyBody(id);
			delete kv.second;
		}
		mBodyMap.clear();
	}

	for (auto* ps : mParticleSystems)
		delete ps;
	mParticleSystems.clear();
	mConvexShapeCache.clear();

	mPhysicsSystem.reset();
	mContactRecorder.reset();
	mGroupFilter = nullptr;
	mMedJobSystem.reset();
	mJobSystem.reset();
	mTempAllocator.reset();
}

pbWorldType pbJoltWorld::getType(void) const
{
	return PB_WORLD_COUNT;
}

const char* pbJoltWorld::getName(void) const
{
	return mName.c_str();
}

int pbJoltWorld::getMemory(void) const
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

void pbJoltWorld::setGravity(const pbVector& g)
{
	mPhysicsSystem->SetGravity(toJphVec(g));
}

void pbJoltWorld::getGravity(pbVector& out) const
{
	out = fromJphVec(mPhysicsSystem->GetGravity());
}

JPH::RefConst<JPH::Shape> pbJoltWorld::buildShape(const pbShape* pPbShape)
{
	auto hashPrim = [](uint32_t tag, float a, float b, float c, float d) -> uint64_t {
		uint32_t words[5] = { tag, 0u, 0u, 0u, 0u };
		std::memcpy(&words[1], &a, sizeof(float));
		std::memcpy(&words[2], &b, sizeof(float));
		std::memcpy(&words[3], &c, sizeof(float));
		std::memcpy(&words[4], &d, sizeof(float));
		uint64_t h = 14695981039346656037ull;
		const uint8_t* p = reinterpret_cast<const uint8_t*>(words);
		for (size_t i = 0; i < sizeof(words); ++i) { h ^= p[i]; h *= 1099511628211ull; }
		return h ^ 0x5052494D00000000ull;
	};

	switch (pPbShape->getType())
	{
	case PB_SPHERE_SHAPE:
	{
		const auto* s = static_cast<const pbSphereShape*>(pPbShape);
		const float r = std::max(s->getRadius(), 1e-4f);
		const uint64_t k = hashPrim(0xA1u, r, 0.0f, 0.0f, 0.0f);
		auto cit = mConvexShapeCache.find(k);
		if (cit != mConvexShapeCache.end() && cit->second != nullptr) return cit->second;
		JPH::RefConst<JPH::Shape> sh = new JPH::SphereShape(r);
		mConvexShapeCache[k] = sh;
		return sh;
	}
	case PB_CAPSULE_SHAPE:
	{
		const auto* c = static_cast<const pbCapsuleShape*>(pPbShape);
		const float r = std::max(c->getRadius(), 1e-4f);
		const float hh = std::max(c->getHeight() * 0.5f, 1e-4f);
		const uint64_t k = hashPrim(0xA2u, r, hh, 0.0f, 0.0f);
		auto cit = mConvexShapeCache.find(k);
		if (cit != mConvexShapeCache.end() && cit->second != nullptr) return cit->second;
		JPH::RefConst<JPH::Shape> sh = new JPH::CapsuleShape(hh, r);
		mConvexShapeCache[k] = sh;
		return sh;
	}
	case PB_BOX_SHAPE:
	{
		const auto* b = static_cast<const pbBoxShape*>(pPbShape);
		const pbVector& e = b->getExtent();
		const float ex = std::max(e.x, 1e-4f);
		const float ey = std::max(e.y, 1e-4f);
		const float ez = std::max(e.z, 1e-4f);
		const float minExt = std::min(ex, std::min(ey, ez));
		const float cr = std::min(JPH::cDefaultConvexRadius, 0.45f * minExt);
		const uint64_t k = hashPrim(0xA3u, ex, ey, ez, cr);
		auto cit = mConvexShapeCache.find(k);
		if (cit != mConvexShapeCache.end() && cit->second != nullptr) return cit->second;
		JPH::RefConst<JPH::Shape> sh = new JPH::BoxShape(JPH::Vec3(ex, ey, ez), cr);
		mConvexShapeCache[k] = sh;
		return sh;
	}
	case PB_POLYTOPE_SHAPE:
	{
		const auto* p = static_cast<const pbPolytopeShape*>(pPbShape);
		std::vector<pbVector> verts;
		p->buildVertices(verts);

		JPH::Array<JPH::Vec3> pts;
		pts.reserve(verts.size());
		JPH::Vec3 bmin(FLT_MAX, FLT_MAX, FLT_MAX);
		JPH::Vec3 bmax(-FLT_MAX, -FLT_MAX, -FLT_MAX);
		for (const pbVector& v : verts)
		{
			JPH::Vec3 jv = toJphVec(v);
			pts.push_back(jv);
			bmin = JPH::Vec3::sMin(bmin, jv);
			bmax = JPH::Vec3::sMax(bmax, jv);
		}

		JPH::Vec3 halfExt = (bmax - bmin) * 0.5f;
		float minExt = std::min(halfExt.GetX(), std::min(halfExt.GetY(), halfExt.GetZ()));
		float cr = std::min(JPH::cDefaultConvexRadius, std::max(0.0f, 0.4f * minExt));

		if (pts.size() >= 4)
		{
			uint64_t vh = 14695981039346656037ull;
			const uint8_t* vb = reinterpret_cast<const uint8_t*>(verts.data());
			const size_t vlen = verts.size() * sizeof(pbVector);
			for (size_t i = 0; i < vlen; ++i)
			{
				vh ^= static_cast<uint64_t>(vb[i]);
				vh *= 1099511628211ull;
			}
			vh ^= static_cast<uint64_t>(verts.size()) * 2654435761ull;
			auto cit = mConvexShapeCache.find(vh);
			if (cit != mConvexShapeCache.end() && cit->second)
				return cit->second;

			JPH::ConvexHullShapeSettings settings(pts.data(), static_cast<int>(pts.size()), cr);
			JPH::ShapeSettings::ShapeResult res = settings.Create();
			if (res.IsValid())
			{
				mConvexShapeCache[vh] = res.Get();
				return res.Get();
			}

			JPH::ConvexHullShapeSettings settings0(pts.data(), static_cast<int>(pts.size()), 0.0f);
			settings0.mHullTolerance = 1e-4f;
			res = settings0.Create();
			if (res.IsValid())
			{
				mConvexShapeCache[vh] = res.Get();
				return res.Get();
			}
		}

		// Degenerate hull fallback (e.g., coplanar random 8-point set)
		JPH::Vec3 fallbackHe(
			std::max(halfExt.GetX(), 0.05f),
			std::max(halfExt.GetY(), 0.05f),
			std::max(halfExt.GetZ(), 0.05f));
		return new JPH::BoxShape(fallbackHe, std::min(JPH::cDefaultConvexRadius, 0.45f * std::min(fallbackHe.GetX(), std::min(fallbackHe.GetY(), fallbackHe.GetZ()))));
	}
	case PB_MESH_SHAPE:
	{
		const auto* m = static_cast<const pbMeshShape*>(pPbShape);
		const int vCount = m->getVertexCount();
		const int iCount = m->getIndexCount();
		const float* vPtr = m->getVertices();
		const unsigned int* iPtr = m->getIndices();

		JPH::VertexList jVerts;
		jVerts.reserve(vCount);
		for (int i = 0; i < vCount; ++i)
		{
			jVerts.push_back(JPH::Float3(vPtr[i * 3 + 0], vPtr[i * 3 + 1], vPtr[i * 3 + 2]));
		}

		JPH::IndexedTriangleList jTris;
		jTris.reserve(iCount / 3);
		for (int i = 0; i + 2 < iCount; i += 3)
		{
			unsigned int a = iPtr[i + 0];
			unsigned int b = iPtr[i + 1];
			unsigned int c = iPtr[i + 2];
			if (a < static_cast<unsigned int>(vCount) &&
				b < static_cast<unsigned int>(vCount) &&
				c < static_cast<unsigned int>(vCount) &&
				a != b && b != c && c != a)
			{
				jTris.push_back(JPH::IndexedTriangle(a, b, c));
			}
		}

		JPH::MeshShapeSettings settings(jVerts, jTris);
		settings.mActiveEdgeCosThresholdAngle = 0.996195f; // ~5 deg welding
		JPH::ShapeSettings::ShapeResult res = settings.Create();
		if (res.IsValid())
			return res.Get();
		return new JPH::BoxShape(JPH::Vec3(0.5f, 0.5f, 0.5f));
	}
	case PB_COMPOUND_SHAPE:
	{
		const auto* comp = static_cast<const pbCompoundShape*>(pPbShape);
		JPH::StaticCompoundShapeSettings settings;
		for (int i = 0; i < comp->getShapeCount(); ++i)
		{
			const pbShape* sub = comp->getShape(i);
			const pbTransform& T = comp->getTransform(i);
			JPH::RefConst<JPH::Shape> subShape = buildShape(sub);
			if (subShape)
			{
				settings.AddShape(toJphVec(T.mOrigin), toJphQuat(T.mBasis), subShape);
			}
		}
		JPH::ShapeSettings::ShapeResult res = settings.Create();
		if (res.IsValid())
			return res.Get();
		return new JPH::BoxShape(JPH::Vec3(0.5f, 0.5f, 0.5f));
	}
	default:
		return new JPH::BoxShape(JPH::Vec3(0.5f, 0.5f, 0.5f));
	}
}

pbBody* pbJoltWorld::createBody(const pbBodyDesc& desc)
{
	JPH::RefConst<JPH::Shape> shape = buildShape(desc.mpShape);

	const bool hasComOffset =
		(std::fabs(desc.mCenterOfMassLocal.x) > 1e-6f) ||
		(std::fabs(desc.mCenterOfMassLocal.y) > 1e-6f) ||
		(std::fabs(desc.mCenterOfMassLocal.z) > 1e-6f);

	if (hasComOffset && !desc.mKeyframed)
	{
		JPH::OffsetCenterOfMassShapeSettings comSettings(
			JPH::Vec3(-desc.mCenterOfMassLocal.x, -desc.mCenterOfMassLocal.y, -desc.mCenterOfMassLocal.z),
			shape);
		auto res = comSettings.Create();
		if (res.IsValid())
			shape = res.Get();
	}

	const bool isStatic = (desc.mMass <= 0.0f && !desc.mKeyframed);
	const JPH::EMotionType motionType = isStatic
		? JPH::EMotionType::Static
		: (desc.mKeyframed ? JPH::EMotionType::Kinematic : JPH::EMotionType::Dynamic);
	const JPH::ObjectLayer layer = isStatic ? Layers::NON_MOVING : Layers::MOVING;

	JPH::BodyCreationSettings bcs(shape, toJphVec(desc.mPosition), toJphQuat(desc.mOrientation), motionType, layer);
	bcs.mFriction = desc.mpShape->getFriction();
	bcs.mRestitution = desc.mpShape->getRestitution();
	bcs.mLinearDamping = desc.mLinearDamping;
	bcs.mAngularDamping = desc.mAngularDamping;
	bcs.mAllowSleeping = (gJoltAllowSleep != 0);

	const uint32_t groupId = mNextGroupId++;
#ifdef PB_JOLT_FORGE
	// PlayForge v6: Lazy GroupFilter attachment — only attach ConstrainedPairGroupFilter when a body actually has a joint or custom collision profile
	// (eliminates 10,000+ virtual CanCollide() calls/frame on default unjointed scenes while keeping 100% identical filtering!).
	bcs.mCollisionGroup = JPH::CollisionGroup(nullptr, groupId, 0);
#else
	bcs.mCollisionGroup = JPH::CollisionGroup(mGroupFilter, groupId, 0);
#endif

	if (!isStatic)
	{
		if (desc.mQuality == PB_CRITICAL_QUALITY)
		{
			bcs.mMotionQuality = JPH::EMotionQuality::LinearCast;
		}
		if (desc.mQuality == PB_WELDING_QUALITY)
		{
			bcs.mEnhancedInternalEdgeRemoval = true;
		}

		if (!desc.mKeyframed)
		{
			bcs.mLinearVelocity = toJphVec(desc.mLinearVelocity);
			bcs.mAngularVelocity = toJphVec(desc.mAngularVelocity);

			JPH::MassProperties mp = shape->GetMassProperties();
			mp.ScaleToMass(desc.mMass);
			if (std::fabs(desc.mInertiaScale - 1.0f) > 1e-5f && desc.mInertiaScale > 0.0f)
			{
				mp.mInertia *= desc.mInertiaScale;
				mp.mInertia(3, 3) = 1.0f;
			}
			bcs.mOverrideMassProperties = JPH::EOverrideMassProperties::MassAndInertiaProvided;
			bcs.mMassPropertiesOverride = mp;
		}
	}

	JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	JPH::Body* body = bi.CreateBody(bcs);
	if (!body)
		return nullptr;

	auto* pJoltBody = new pbJoltBody(this, body->GetID(), desc.mpShape, groupId, desc.mKeyframed, desc.mCenterOfMassLocal);
	body->SetUserData(reinterpret_cast<JPH::uint64>(pJoltBody));

	if (desc.mKeyframed)
	{
		pJoltBody->mKinematicLinVel = desc.mLinearVelocity;
		pJoltBody->mKinematicAngVel = desc.mAngularVelocity;
		mKinematicBodies.push_back(pJoltBody);
	}
	else if (!isStatic)
	{
		mDynamicBodyIds.push_back(body->GetID());
	}

	bi.AddBody(body->GetID(), isStatic ? JPH::EActivation::DontActivate : JPH::EActivation::Activate);
	mBodyMap[body->GetID().GetIndexAndSequenceNumber()] = pJoltBody;
	mBroadPhaseDirty = true;
	return pJoltBody;
}

void pbJoltWorld::destroyBody(pbBody* pBody)
{
	if (!pBody) return;
	auto* jb = static_cast<pbJoltBody*>(pBody);
	const JPH::BodyID id = jb->getBodyId();

	auto itKin = std::find(mKinematicBodies.begin(), mKinematicBodies.end(), jb);
	if (itKin != mKinematicBodies.end())
		mKinematicBodies.erase(itKin);

	auto itDyn = std::find(mDynamicBodyIds.begin(), mDynamicBodyIds.end(), id);
	if (itDyn != mDynamicBodyIds.end())
	{
		*itDyn = mDynamicBodyIds.back();
		mDynamicBodyIds.pop_back();
	}

	for (auto it = mConstraints.begin(); it != mConstraints.end(); )
	{
		if (it->body1 == id || it->body2 == id)
		{
			mPhysicsSystem->RemoveConstraint(it->constraint.GetPtr());
			it = mConstraints.erase(it);
		}
		else
		{
			++it;
		}
	}

	mBodyMap.erase(id.GetIndexAndSequenceNumber());
	mBroadPhaseDirty = true;
	mSingleStaticBody = nullptr;

	JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	if (bi.IsAdded(id))
		bi.RemoveBody(id);
	bi.DestroyBody(id);
	delete jb;
}

void pbJoltWorld::addSphericalJoint(pbSphericalJointDesc& desc)
{
	auto* b1 = static_cast<pbJoltBody*>(desc.mpBody1);
	auto* b2 = static_cast<pbJoltBody*>(desc.mpBody2);
	mGroupFilter->disablePair(b1->getGroupId(), b2->getGroupId());

	JPH::BodyLockWrite lock1(mPhysicsSystem->GetBodyLockInterfaceNoLock(), b1->getBodyId());
	JPH::BodyLockWrite lock2(mPhysicsSystem->GetBodyLockInterfaceNoLock(), b2->getBodyId());
	if (!lock1.Succeeded() || !lock2.Succeeded())
		return;
#ifdef PB_JOLT_FORGE
	{ JPH::CollisionGroup g1 = lock1.GetBody().GetCollisionGroup(); g1.SetGroupFilter(mGroupFilter); lock1.GetBody().SetCollisionGroup(g1); }
	{ JPH::CollisionGroup g2 = lock2.GetBody().GetCollisionGroup(); g2.SetGroupFilter(mGroupFilter); lock2.GetBody().SetCollisionGroup(g2); }
#endif

	JPH::PointConstraintSettings settings;
	settings.mSpace = JPH::EConstraintSpace::WorldSpace;
	settings.mPoint1 = settings.mPoint2 = toJphVec(desc.mAnchor);

	JPH::Constraint* c = settings.Create(lock1.GetBody(), lock2.GetBody());
	mPhysicsSystem->AddConstraint(c);
	mConstraints.push_back({ c, b1->getBodyId(), b2->getBodyId() });
}

void pbJoltWorld::addPrismaticJoint(pbPrismaticJointDesc& desc)
{
	auto* b1 = static_cast<pbJoltBody*>(desc.mpBody1);
	auto* b2 = static_cast<pbJoltBody*>(desc.mpBody2);
	mGroupFilter->disablePair(b1->getGroupId(), b2->getGroupId());

	JPH::BodyLockWrite lock1(mPhysicsSystem->GetBodyLockInterfaceNoLock(), b1->getBodyId());
	JPH::BodyLockWrite lock2(mPhysicsSystem->GetBodyLockInterfaceNoLock(), b2->getBodyId());
	if (!lock1.Succeeded() || !lock2.Succeeded())
		return;
#ifdef PB_JOLT_FORGE
	{ JPH::CollisionGroup g1 = lock1.GetBody().GetCollisionGroup(); g1.SetGroupFilter(mGroupFilter); lock1.GetBody().SetCollisionGroup(g1); }
	{ JPH::CollisionGroup g2 = lock2.GetBody().GetCollisionGroup(); g2.SetGroupFilter(mGroupFilter); lock2.GetBody().SetCollisionGroup(g2); }
#endif

	JPH::Vec3 axis = toJphVec(desc.mAxis).Normalized();
	JPH::Vec3 normal = pickPerpAxis(axis);

	JPH::SliderConstraintSettings settings;
	settings.mSpace = JPH::EConstraintSpace::WorldSpace;
	settings.mAutoDetectPoint = false;
	settings.mPoint1 = settings.mPoint2 = toJphVec(desc.mAnchor);
	settings.mSliderAxis1 = settings.mSliderAxis2 = axis;
	settings.mNormalAxis1 = settings.mNormalAxis2 = normal;
	if (desc.mEnableLimit)
	{
		settings.mLimitsMin = std::min(desc.mLowerLimit, desc.mUpperLimit);
		settings.mLimitsMax = std::max(desc.mLowerLimit, desc.mUpperLimit);
	}
	else
	{
		settings.mLimitsMin = -FLT_MAX;
		settings.mLimitsMax = FLT_MAX;
	}

	JPH::Constraint* c = settings.Create(lock1.GetBody(), lock2.GetBody());
	mPhysicsSystem->AddConstraint(c);
	mConstraints.push_back({ c, b1->getBodyId(), b2->getBodyId() });
}

void pbJoltWorld::addRevoluteJoint(pbRevoluteJointDesc& desc)
{
	auto* b1 = static_cast<pbJoltBody*>(desc.mpBody1);
	auto* b2 = static_cast<pbJoltBody*>(desc.mpBody2);
	mGroupFilter->disablePair(b1->getGroupId(), b2->getGroupId());

	JPH::BodyLockWrite lock1(mPhysicsSystem->GetBodyLockInterfaceNoLock(), b1->getBodyId());
	JPH::BodyLockWrite lock2(mPhysicsSystem->GetBodyLockInterfaceNoLock(), b2->getBodyId());
	if (!lock1.Succeeded() || !lock2.Succeeded())
		return;
#ifdef PB_JOLT_FORGE
	{ JPH::CollisionGroup g1 = lock1.GetBody().GetCollisionGroup(); g1.SetGroupFilter(mGroupFilter); lock1.GetBody().SetCollisionGroup(g1); }
	{ JPH::CollisionGroup g2 = lock2.GetBody().GetCollisionGroup(); g2.SetGroupFilter(mGroupFilter); lock2.GetBody().SetCollisionGroup(g2); }
#endif

	JPH::Vec3 axis = toJphVec(desc.mAxis).Normalized();
	JPH::Vec3 normal = pickPerpAxis(axis);

	JPH::HingeConstraintSettings settings;
	settings.mSpace = JPH::EConstraintSpace::WorldSpace;
	settings.mPoint1 = settings.mPoint2 = toJphVec(desc.mAnchor);
	settings.mHingeAxis1 = settings.mHingeAxis2 = axis;
	settings.mNormalAxis1 = settings.mNormalAxis2 = normal;
	if (desc.mEnableLimit)
	{
		settings.mLimitsMin = std::min(desc.mLowerLimit, desc.mUpperLimit);
		settings.mLimitsMax = std::max(desc.mLowerLimit, desc.mUpperLimit);
	}
	else
	{
		settings.mLimitsMin = -JPH::JPH_PI;
		settings.mLimitsMax = JPH::JPH_PI;
	}

	auto* c = static_cast<JPH::HingeConstraint*>(settings.Create(lock1.GetBody(), lock2.GetBody()));
	if (desc.mEnableMotor)
	{
		c->GetMotorSettings().SetTorqueLimit(desc.mMaxForce);
		c->SetMotorState(JPH::EMotorState::Velocity);
		// Match pbWorld convention (pbHavok2025World & pbBullet276World): +mTargetVelocity drives (omega_1 - omega_2) . axis
		c->SetTargetAngularVelocity(-desc.mTargetVelocity);
	}
	mPhysicsSystem->AddConstraint(c);
	mConstraints.push_back({ c, b1->getBodyId(), b2->getBodyId() });
}

void pbJoltWorld::ensureBroadPhaseOptimized() const
{
	if (mBroadPhaseDirty)
	{
		mPhysicsSystem->OptimizeBroadPhase();
		mBroadPhaseDirty = false;
		mSingleStaticBody = nullptr;
		mSingleStaticShape = nullptr;
		mSingleStaticUserData = nullptr;
		if (mBodyMap.size() == 1 && mDynamicBodyIds.empty() && mKinematicBodies.empty())
		{
			const pbJoltBody* onlyPb = mBodyMap.begin()->second;
			if (const JPH::Body* b = mPhysicsSystem->GetBodyLockInterfaceNoLock().TryGetBody(onlyPb->getBodyId()))
			{
				if (b->IsStatic() && b->GetShape() != nullptr)
				{
					mSingleStaticBody = b;
					mSingleStaticShape = b->GetShape();
					mSingleStaticUserData = reinterpret_cast<pbBody*>(b->GetUserData());
					mSingleStaticInvCom = b->GetInverseCenterOfMassTransform();
				}
			}
		}
	}
}

void pbJoltWorld::castRay(pbWorldRayCastResult& out, const pbVector& p, const pbVector& q) const
{
	ensureBroadPhaseOptimized();

	out.mpBody = nullptr;
	out.mHitTime = 1.0f;
	out.mHitPosition = q;
	out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

	const JPH::RRayCast ray(toJphVec(p), toJphVec(q - p));
	JPH::RayCastResult hit;
	if (mSingleStaticBody != nullptr)
	{
		const JPH::RayCast localRay(ray.Transformed(mSingleStaticInvCom));
		if (mSingleStaticShape->CastRay(localRay, JPH::SubShapeIDCreator(), hit))
		{
			out.mHitTime = hit.mFraction;
			const JPH::RVec3 hitPosJ = ray.GetPointOnRay(hit.mFraction);
			out.mHitPosition = pbVector(static_cast<float>(hitPosJ.GetX()), static_cast<float>(hitPosJ.GetY()), static_cast<float>(hitPosJ.GetZ()));
			out.mpBody = mSingleStaticUserData;
			out.mHitNormal = fromJphVec(mSingleStaticBody->GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hitPosJ));
		}
		return;
	}
	if (mPhysicsSystem->GetNarrowPhaseQueryNoLock().CastRay(ray, hit))
	{
		out.mHitTime = hit.mFraction;
		const JPH::RVec3 hitPosJ = ray.GetPointOnRay(hit.mFraction);
		out.mHitPosition = pbVector(static_cast<float>(hitPosJ.GetX()), static_cast<float>(hitPosJ.GetY()), static_cast<float>(hitPosJ.GetZ()));

		if (const JPH::Body* b = mPhysicsSystem->GetBodyLockInterfaceNoLock().TryGetBody(hit.mBodyID))
		{
			out.mpBody = reinterpret_cast<pbBody*>(b->GetUserData());
			out.mHitNormal = fromJphVec(b->GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hitPosJ));
		}
	}
}

void pbJoltWorld::castRaysBatch(int count, const pbVector* starts, const pbVector* ends, pbWorldRayCastResult* results) const
{
	if (count <= 0 || !starts || !ends || !results)
		return;
	ensureBroadPhaseOptimized();

	auto runRange = [&](int beginIdx, int endIdx) {
		const bool singleStatic = (mSingleStaticBody != nullptr);
		const JPH::NarrowPhaseQuery& npq = mPhysicsSystem->GetNarrowPhaseQueryNoLock();
		const JPH::BodyLockInterfaceNoLock& bli = mPhysicsSystem->GetBodyLockInterfaceNoLock();
		for (int i = beginIdx; i < endIdx; ++i)
		{
			pbWorldRayCastResult& out = results[i];
			const pbVector& p = starts[i];
			const pbVector& q = ends[i];
			out.mpBody = nullptr;
			out.mHitTime = 1.0f;
			out.mHitPosition = q;
			out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

			const JPH::RRayCast ray(toJphVec(p), toJphVec(q - p));
			JPH::RayCastResult hit;
			if (singleStatic)
			{
				const JPH::RayCast localRay(ray.Transformed(mSingleStaticInvCom));
				if (mSingleStaticShape->CastRay(localRay, JPH::SubShapeIDCreator(), hit))
				{
					out.mHitTime = hit.mFraction;
					const JPH::RVec3 hitPosJ = ray.GetPointOnRay(hit.mFraction);
					out.mHitPosition = pbVector(static_cast<float>(hitPosJ.GetX()), static_cast<float>(hitPosJ.GetY()), static_cast<float>(hitPosJ.GetZ()));
					out.mpBody = mSingleStaticUserData;
					out.mHitNormal = fromJphVec(mSingleStaticBody->GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hitPosJ));
				}
			}
			else if (npq.CastRay(ray, hit))
			{
				out.mHitTime = hit.mFraction;
				const JPH::RVec3 hitPosJ = ray.GetPointOnRay(hit.mFraction);
				out.mHitPosition = pbVector(static_cast<float>(hitPosJ.GetX()), static_cast<float>(hitPosJ.GetY()), static_cast<float>(hitPosJ.GetZ()));
				if (const JPH::Body* b = bli.TryGetBody(hit.mBodyID))
				{
					out.mpBody = reinterpret_cast<pbBody*>(b->GetUserData());
					out.mHitNormal = fromJphVec(b->GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hitPosJ));
				}
			}
		}
	};

	if (mThreadCount <= 1 || !mJobSystem || count < 64)
	{
		runRange(0, count);
		return;
	}

	const int numJobs = std::min(mThreadCount, (count + 31) / 32);
	if (numJobs <= 1)
	{
		runRange(0, count);
		return;
	}

	std::atomic<int> nextIdx{ 0 };
	constexpr int kChunk = 32;
	auto workerFn = [&]() {
		while (true)
		{
			const int start = nextIdx.fetch_add(kChunk, std::memory_order_relaxed);
			if (start >= count)
				break;
			runRange(start, std::min(start + kChunk, count));
		}
	};

	JPH::JobSystem::Barrier* barrier = mJobSystem->CreateBarrier();
	std::vector<JPH::JobHandle> handles;
	handles.reserve(static_cast<size_t>(numJobs));
	for (int j = 0; j < numJobs; ++j)
		handles.push_back(mJobSystem->CreateJob("BatchRayCast", JPH::Color::sCyan, workerFn));
	barrier->AddJobs(handles.data(), static_cast<JPH::uint>(handles.size()));
	mJobSystem->WaitForJobs(barrier);
	mJobSystem->DestroyBarrier(barrier);
}

void pbJoltWorld::step(float dt)
{
	ensureBroadPhaseOptimized();

	if (mShowContacts)
	{
		std::lock_guard<std::mutex> g(mContactMutex);
		mContactPoints.clear();
	}

	// Update kinematic (keyframed) bodies with pivot support matching pbPlunger
	JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	for (pbJoltBody* kb : mKinematicBodies)
	{
		JPH::RVec3 curPos;
		JPH::Quat curRot;
		bi.GetPositionAndRotation(kb->getBodyId(), curPos, curRot);

		const JPH::Vec3 linVel = toJphVec(kb->mKinematicLinVel);
		const JPH::Vec3 angVel = toJphVec(kb->mKinematicAngVel);
		const float angMag = angVel.Length();
		JPH::Quat dRot = (angMag > 1e-6f) ? JPH::Quat::sRotation(angVel / angMag, angMag * dt) : JPH::Quat::sIdentity();
		JPH::Quat nextRot = (dRot * curRot).Normalized();

		const JPH::Vec3 comLocal = toJphVec(kb->getCenterOfMassLocal());
		// Pivot in world space is curPos - curRot * comLocal (matches pbnpHavokWorld & pbBulletWorld)
		const JPH::RVec3 pivotWorld = curPos - JPH::RVec3(curRot * comLocal);
		const JPH::RVec3 nextPivot = pivotWorld + JPH::RVec3(linVel * dt);
		const JPH::RVec3 nextPos = nextPivot + JPH::RVec3(nextRot * comLocal);

		bi.MoveKinematic(kb->getBodyId(), nextPos, nextRot, dt);
	}

	for (pbJoltParticleSystem* ps : mParticleSystems)
	{
		ps->update(dt, this);
	}

	JPH::JobSystem* activeJobSystem = mJobSystem.get();
#ifdef PB_JOLT_FORGE
	const JPH::uint32 numActive = mPhysicsSystem->GetNumActiveBodies(JPH::EBodyType::RigidBody);
	// PlayForge v7-27: Exact 1:1 parity with Godot JoltSpace3D::step() mega-scale velocity step scaling (>= 12k active -> 6 vel, < 10k release; 100% stock 10/2 on < 12k!)
	if (!gJoltSolverExplicit && (JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed) & 4) != 0)
	{
		JPH::uint32 targetVel = mBaseSolverVelSteps;
		if (numActive >= 12000u || (mLastSolverVelSteps <= 6u && numActive >= 10000u))
			targetVel = std::min(mBaseSolverVelSteps, 6u);
		if (targetVel != mLastSolverVelSteps)
		{
			JPH::PhysicsSettings settings = mPhysicsSystem->GetPhysicsSettings();
			settings.mNumVelocitySteps = targetVel;
			settings.mNumPositionSteps = mBaseSolverPosSteps;
			mPhysicsSystem->SetPhysicsSettings(settings);
			mLastSolverVelSteps = targetVel;
			mLastSolverPosSteps = mBaseSolverPosSteps;
		}
	}
	// PlayForge v6: Reuse a dedicated 4-thread (3-worker) pool on small-medium scenes (128..511 active bodies)
	// while letting >= 512 active bodies (#28, #31, #32, #33, #34) scale across the full thread pool.
	if (mThreadCount > 4)
	{
		if (numActive >= 128u && numActive < 512u)
		{
			if (!mMedJobSystem)
				mMedJobSystem = std::make_unique<JPH::JobSystemThreadPool>(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, 3);
			activeJobSystem = mMedJobSystem.get();
		}
	}
#endif
	mPhysicsSystem->Update(dt, 1, mTempAllocator.get(), activeJobSystem);
#ifdef PB_JOLT_FORGE
	if (JPH::g_playforge_jolt_profile.load(std::memory_order_relaxed))
	{
		const int64_t t_end = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
		const auto& p = JPH::g_playforge_last_step_profile;
		gProfAccum.ticks++;
		gProfAccum.total_ms += (t_end - p.t_start_ns) * 1e-6;
		gProfAccum.find_ms += (p.t_find_end_ns - p.t_start_ns) * 1e-6;
		gProfAccum.fin_ms += (p.t_fin_end_ns - p.t_find_end_ns) * 1e-6;
		gProfAccum.vel_ms += (p.t_vel_end_ns - p.t_fin_end_ns) * 1e-6;
		gProfAccum.int_ms += (p.t_int_end_ns - p.t_vel_end_ns) * 1e-6;
		gProfAccum.pos_ms += (p.t_pos_end_ns - p.t_int_end_ns) * 1e-6;
		gProfAccum.rest_ms += (t_end - p.t_pos_end_ns) * 1e-6;
		gProfAccum.sum_active += p.active_rb;
		gProfAccum.sum_contacts += p.num_contacts;
		gProfAccum.sum_islands += p.num_islands;
		if (p.max_island_bodies > gProfAccum.max_isl_peak) gProfAccum.max_isl_peak = p.max_island_bodies;
		if (p.num_contacts > gProfAccum.max_contacts_peak) gProfAccum.max_contacts_peak = p.num_contacts;
		const auto& fb = JPH::g_playforge_find_breakdown;
		gProfAccum.find_bp_ms += fb.bp_ns.load(std::memory_order_relaxed) * 1e-6;
		gProfAccum.find_cache_ms += fb.cache_ns.load(std::memory_order_relaxed) * 1e-6;
		gProfAccum.find_direct_ms += fb.direct_ns.load(std::memory_order_relaxed) * 1e-6;
		gProfAccum.find_generic_ms += fb.generic_ns.load(std::memory_order_relaxed) * 1e-6;
		gProfAccum.find_setup_ms += fb.setup_ns.load(std::memory_order_relaxed) * 1e-6;
		gProfAccum.sum_bp_pairs += fb.bp_pairs.load(std::memory_order_relaxed);
		gProfAccum.sum_cache_hits += fb.cache_hits.load(std::memory_order_relaxed);
		gProfAccum.sum_cache_misses += fb.cache_misses.load(std::memory_order_relaxed);
		gProfAccum.sum_direct_calls += fb.direct_calls.load(std::memory_order_relaxed);
		gProfAccum.sum_direct_hits += fb.direct_hits.load(std::memory_order_relaxed);
		gProfAccum.sum_generic_calls += fb.generic_calls.load(std::memory_order_relaxed);
		gProfAccum.sum_contacts_added += fb.contacts_added.load(std::memory_order_relaxed);
	}
#endif
}

pbParticleSystem* pbJoltWorld::createParticleSystem(const pbParticleSystemDesc& desc)
{
	auto* ps = new pbJoltParticleSystem(desc);
	mParticleSystems.push_back(ps);
	return ps;
}

void pbJoltWorld::recordContactPoint(const pbVector& p)
{
	std::lock_guard<std::mutex> g(mContactMutex);
	mContactPoints.push_back(p);
}

const std::vector<pbVector>* pbJoltWorld::getContacts()
{
	return mShowContacts ? &mContactPoints : nullptr;
}

void pbJoltWorld::showContacts()
{
	if (!mShowContacts)
	{
		mContactRecorder = std::make_unique<ContactRecorder>(this);
		mPhysicsSystem->SetContactListener(mContactRecorder.get());
		mShowContacts = true;
	}
}

const float* pbJoltWorld::getWorldColor() const
{
	return mColor;
}

void pbJoltWorld::setBodyCollisionProfile(pbBody* pBody, unsigned int profile)
{
	if (!pBody || !mPhysicsSystem) return;
	auto* jb = static_cast<pbJoltBody*>(pBody);
	const JPH::BodyID id = jb->getBodyId();
	{
		JPH::BodyLockWrite lock(mPhysicsSystem->GetBodyLockInterfaceNoLock(), id);
		if (lock.Succeeded())
		{
			JPH::Body& b = lock.GetBody();
			JPH::CollisionGroup grp = b.GetCollisionGroup();
#ifdef PB_JOLT_FORGE
			grp.SetGroupFilter(mGroupFilter);
#endif
			grp.SetSubGroupID(static_cast<JPH::CollisionGroup::SubGroupID>(profile));
			b.SetCollisionGroup(grp);
		}
	}
	// Wake up dynamic bodies so stacks resting on a rotated floor immediately drop through
	JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	for (const JPH::BodyID& did : mDynamicBodyIds)
	{
		bi.ActivateBody(did);
	}
}

void pbJoltWorld::setBodyStaticNoCollision(pbBody* pBody)
{
	if (!pBody || !mPhysicsSystem) return;
	auto* jb = static_cast<pbJoltBody*>(pBody);
	const JPH::BodyID id = jb->getBodyId();
	JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	bi.SetLinearAndAngularVelocity(id, JPH::Vec3::sZero(), JPH::Vec3::sZero());
	bi.SetMotionType(id, JPH::EMotionType::Static, JPH::EActivation::DontActivate);
	{
		JPH::BodyLockWrite lock(mPhysicsSystem->GetBodyLockInterfaceNoLock(), id);
		if (lock.Succeeded())
		{
			JPH::Body& b = lock.GetBody();
			JPH::CollisionGroup grp = b.GetCollisionGroup();
#ifdef PB_JOLT_FORGE
			grp.SetGroupFilter(mGroupFilter);
#endif
			grp.SetSubGroupID(static_cast<JPH::CollisionGroup::SubGroupID>(PB_PROFILE_NO_COLLISION));
			b.SetCollisionGroup(grp);
		}
	}
	auto it = std::find(mDynamicBodyIds.begin(), mDynamicBodyIds.end(), id);
	if (it != mDynamicBodyIds.end())
		mDynamicBodyIds.erase(it);
}

void pbJoltWorld::queryBoxOverlap(const pbVector& center, const pbVector& halfExtents, unsigned int channelProfile, std::vector<pbBody*>& outBodies) const
{
	outBodies.clear();
	if (!mPhysicsSystem) return;
	ensureBroadPhaseOptimized();

	const JPH::Vec3 c = toJphVec(center);
	const JPH::Vec3 h = toJphVec(halfExtents);
	const JPH::AABox box(c - h, c + h);

	JPH::AllHitCollisionCollector<JPH::CollideShapeBodyCollector> collector;
	mPhysicsSystem->GetBroadPhaseQuery().CollideAABox(box, collector);

	const JPH::BodyLockInterfaceNoLock& lockIface = mPhysicsSystem->GetBodyLockInterfaceNoLock();
	for (const JPH::BodyID& hitId : collector.mHits)
	{
		JPH::BodyLockRead lock(lockIface, hitId);
		if (!lock.Succeeded()) continue;
		const JPH::Body& b = lock.GetBody();
		if (b.IsStatic()) continue;
		const uint32_t prof = b.GetCollisionGroup().GetSubGroupID();
		if (prof == PB_PROFILE_NO_COLLISION) continue;
		if (channelProfile != PB_PROFILE_DEFAULT && prof != channelProfile) continue;
		auto it = mBodyMap.find(hitId.GetIndexAndSequenceNumber());
		if (it != mBodyMap.end() && it->second)
			outBodies.push_back(it->second);
	}
}

uint32_t pbJoltWorld::getSleepingBodyCount() const
{
	if (!mPhysicsSystem) return 0;
	const JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	uint32_t sleeping = 0;
	for (const JPH::BodyID& id : mDynamicBodyIds)
	{
		if (!bi.IsActive(id))
			++sleeping;
	}
	return sleeping;
}

uint32_t pbJoltWorld::applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward)
{
	if (!mPhysicsSystem || radius <= 1e-4f) return 0;
	JPH::BodyInterface& bi = mPhysicsSystem->GetBodyInterfaceNoLock();
	const JPH::Vec3 center(cx, cy, cz);
	const JPH::Vec3 up(0.0f, 1.0f, 0.0f);
	const float radiusSq = radius * radius;
	uint32_t affected = 0;
	for (const JPH::BodyID& id : mDynamicBodyIds)
	{
		const JPH::Vec3 pos = bi.GetCenterOfMassPosition(id);
		const JPH::Vec3 d = pos - center;
		const float distSq = d.LengthSq();
		if (distSq >= radiusSq)
			continue;
		const float dist = std::sqrt(distSq);
		const float t = 1.0f - (dist / radius);
		const float falloff = t * (0.4f + 0.6f * t);
		const JPH::Vec3 dir = (dist > 1e-4f) ? (d / dist) : up;
		const JPH::Vec3 dv = dir * (strength * falloff) + JPH::Vec3(0.0f, upward * falloff, 0.0f);
		const JPH::Vec3 dw = up.Cross(dir) * (strength * 0.25f * falloff);
		bi.ActivateBody(id);
		bi.SetLinearAndAngularVelocity(id, bi.GetLinearVelocity(id) + dv, bi.GetAngularVelocity(id) + dw);
		++affected;
	}
	return affected;
}

uint32_t pbJoltWorld::getWorkerThreadIds(int32_t* outTids, uint32_t maxTids) const
{
#if defined(PB_JOLT_FORGE) && defined(__ANDROID__)
	if (mThreadCount > 1 && mJobSystem && outTids && maxTids > 0)
	{
		return static_cast<const JPH::JobSystemThreadPool*>(mJobSystem.get())->GetWorkerThreadIDs(outTids, maxTids);
	}
#else
	(void)outTids;
	(void)maxTids;
#endif
	return 0;
}

// ---------------------------------------------------------------------------
// C-ABI DLL Exports
// ---------------------------------------------------------------------------
extern "C" PB_EXPORT pbWorld* PB_CDECL CreatePbJoltWorld(int threadCount, const char* customName, const float* colorRgba)
{
	return new pbJoltWorld(threadCount, customName, colorRgba);
}

extern "C" PB_EXPORT void PB_CDECL DestroyPbJoltWorld(pbWorld* pWorld)
{
	delete pWorld;
}

extern "C" PB_EXPORT void PB_CDECL SetPbJoltConfig(int allowSleep, int stage4Flags)
{
	gJoltAllowSleep = allowSleep;
	gJoltStage4Flags = stage4Flags;
}

extern "C" PB_EXPORT void PB_CDECL SetPbJoltSolverIterations(int velSteps, int posSteps)
{
	gJoltVelSteps = std::max(1, std::min(32, velSteps));
	gJoltPosSteps = std::max(1, std::min(16, posSteps));
	gJoltSolverExplicit = (gJoltVelSteps != 10 || gJoltPosSteps != 2);
}

extern "C" PB_EXPORT void PB_CDECL SetPbJoltStageFlags(int stage4Flags, int stage5Flags, int stage6Flags)
{
	gJoltStage4Flags = stage4Flags;
	gJoltStage5Flags = stage5Flags;
	gJoltStage6Flags = stage6Flags;
	gJoltStageExplicit = true;
#ifdef PB_JOLT_FORGE
	JPH::g_playforge_stage4_flags.store(stage4Flags, std::memory_order_relaxed);
	JPH::g_playforge_stage5_flags.store(stage5Flags, std::memory_order_relaxed);
	JPH::g_playforge_stage6_flags.store(stage6Flags, std::memory_order_relaxed);
#endif
}

extern "C" PB_EXPORT void PB_CDECL SetPbJoltPerfProfile(const char* profileName)
{
#ifdef PB_JOLT_FORGE
	int prof = int(JPH::EPlayForgePhysicsProfile::Standard);
	if (profileName && profileName[0])
	{
		const int parsed = JPH::PlayForgeParsePhysicsProfileEnv(profileName);
		if (parsed >= 0) prof = parsed;
	}
	gJoltPerfProfile = prof;
	gJoltStageExplicit = false;
	JPH::PlayForgeApplyPhysicsProfile(prof);
#else
	(void)profileName;
#endif
}

extern "C" PB_EXPORT uint32_t PB_CDECL GetPbJoltSleepingBodyCount(pbWorld* pWorld)
{
	if (!pWorld) return 0;
	return static_cast<pbJoltWorld*>(pWorld)->getSleepingBodyCount();
}

extern "C" PB_EXPORT uint32_t PB_CDECL ApplyPbJoltExplosion(pbWorld* pWorld, float cx, float cy, float cz, float radius, float strength, float upward)
{
	if (!pWorld) return 0;
	return static_cast<pbJoltWorld*>(pWorld)->applyExplosion(cx, cy, cz, radius, strength, upward);
}

extern "C" PB_EXPORT uint32_t PB_CDECL GetPbJoltWorkerTids(pbWorld* pWorld, int32_t* outTids, uint32_t maxTids)
{
	if (!pWorld) return 0;
	return static_cast<pbJoltWorld*>(pWorld)->getWorkerThreadIds(outTids, maxTids);
}
