#include "pbHavok2025World.h"
#include "pbHavokBridge.h"

#include <Common/Base/System/hkBaseSystem.h>
#include <Common/Base/System/Hardware/hkHardwareInfo.h>
#include <Common/Base/Types/Geometry/hkStridedVertices.h>

#include <Physics/Physics/hknpProductFeatures.h>
#include <Physics/Physics/Collide/Shape/Convex/hknpConvexShapeBuildConfig.h>
#include <Physics/Physics/Collide/Shape/Composite/Compound/hknpCompoundShapeCinfo.h>
#include <Physics/Physics/Collide/Shape/Composite/Compound/hknpShapeInstance.h>
#include <Physics/Physics/Collide/Shape/Composite/Mesh/Mesh/hknpMeshShapeCinfo.h>
#include <Physics/Physics/Collide/Shape/hknpShapeQueryInterface.h>
#include <Physics/Physics/Collide/Query/hknpCollisionQuery.h>
#include <Physics/Physics/Collide/Query/hknpCollisionResult.h>
#include <Physics/Physics/Collide/Query/Collector/hknpClosestHitCollector.h>
#include <Physics/Physics/Collide/Filter/Group/hknpGroupCollisionFilter.h>
#include <Physics/Physics/Dynamics/Body/hknpBodyCinfo.h>
#include <Physics/Physics/Dynamics/Body/hknpBodyQualityId.h>
#include <Physics/Physics/Dynamics/World/hknpWorldCinfo.h>
#include <Physics/Physics/Dynamics/Simulation/Multithreaded/hknpTaskGraph.h>
#include <Physics/Physics/Dynamics/Constraint/hknpConstraint.h>
#include <Physics/Physics/Dynamics/Constraint/hknpConstraintCinfo.h>
#include <Physics/Physics/Dynamics/Constraint/Data/BallAndSocket/hknpBallAndSocketConstraintData.h>
#include <Physics/Physics/Dynamics/Constraint/Data/Prismatic/hknpPrismaticConstraintData.h>
#include <Physics/Physics/Dynamics/Constraint/Data/LimitedHinge/hknpLimitedHingeConstraintData.h>
#include <Physics/Physics/Dynamics/Constraint/Motor/Velocity/hknpVelocityConstraintMotor.h>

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

#ifdef __ANDROID__
#include <climits>
#include <sched.h>
#include <sys/syscall.h>
#include <unistd.h>
#endif

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>

namespace
{
#ifdef __ANDROID__
static cpu_set_t getAndroidBigPrimeMask()
{
	static bool sInited = false;
	static cpu_set_t sMask;
	if (!sInited)
	{
		CPU_ZERO(&sMask);
		int ncpu = static_cast<int>(sysconf(_SC_NPROCESSORS_CONF));
		if (ncpu < 1) ncpu = 1;
		if (ncpu > CPU_SETSIZE) ncpu = CPU_SETSIZE;
		std::vector<long> freqs(ncpu, 0);
		long minF = LONG_MAX;
		long maxF = 0;
		for (int i = 0; i < ncpu; ++i)
		{
			char path[128];
			std::snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/cpufreq/cpuinfo_max_freq", i);
			long f = 0;
			if (FILE* fp = std::fopen(path, "r"))
			{
				if (std::fscanf(fp, "%ld", &f) == 1 && f > 0)
				{
					freqs[i] = f;
					if (f < minF) minF = f;
					if (f > maxF) maxF = f;
				}
				std::fclose(fp);
			}
		}
		int bigCnt = 0;
		if (maxF > minF && minF > 0)
		{
			for (int i = 0; i < ncpu; ++i)
			{
				if (freqs[i] > minF)
				{
					CPU_SET(i, &sMask);
					++bigCnt;
				}
			}
		}
		if (bigCnt == 0)
		{
			for (int i = 0; i < ncpu; ++i) CPU_SET(i, &sMask);
		}
		sInited = true;
	}
	return sMask;
}

static void pinCurrentThreadBigPrime()
{
	cpu_set_t mask = getAndroidBigPrimeMask();
	sched_setaffinity(0, sizeof(cpu_set_t), &mask);
}
#endif

static bool gHavokBaseInit = false;
static int gHavokAllowSleep = 0;
static int gHavokSolverIters = 4;
static bool gHavokSolverExplicit = false;

static void HK_CALL pbHavokErrorReport(const char* msg, void*)
{
	if (msg && msg[0] != '\0')
	{
		// Keep benchmark stderr clean except for real errors
		if (std::strstr(msg, "Error") || std::strstr(msg, "Assert"))
		{
			std::fprintf(stderr, "[Havok2025] %s\n", msg);
		}
	}
}

static void ensureHavokInit()
{
	if (gHavokBaseInit) return;
	hkBaseSystem::Cinfo baseCinfo = hkBaseSystem::Cinfo::getDefault(pbHavokErrorReport);
	hkBaseSystem::init(baseCinfo);
	hkProductFeatures::Physics::All::request();
	gHavokBaseInit = true;
}

static inline hkVector4 toHkVec4(const pbVector& v)
{
	return hkVector4(v.x, v.y, v.z, 0.0f);
}

static inline hkVector4d toHkVec4d(const pbVector& v)
{
	return hkVector4d(static_cast<double>(v.x), static_cast<double>(v.y), static_cast<double>(v.z), 0.0);
}

static inline pbVector fromHkVec4(const hkVector4& v)
{
	return pbVector(v(0), v(1), v(2));
}

static inline pbVector fromHkVec4d(const hkVector4d& v)
{
	return pbVector(static_cast<float>(v(0)), static_cast<float>(v(1)), static_cast<float>(v(2)));
}

static inline hkRotation toHkRot(const pbMatrix& m)
{
	hkVector4 c0(m.c1.x, m.c1.y, m.c1.z);
	hkVector4 c1(m.c2.x, m.c2.y, m.c2.z);
	hkVector4 c2(m.c3.x, m.c3.y, m.c3.z);
	if (c0.lengthSquared<3>().getReal() > 1e-12f) c0.normalize<3>(); else c0.set(1, 0, 0);
	if (c1.lengthSquared<3>().getReal() > 1e-12f) c1.normalize<3>(); else c1.set(0, 1, 0);
	if (c2.lengthSquared<3>().getReal() > 1e-12f) c2.normalize<3>(); else c2.set(0, 0, 1);
	hkRotation r;
	r.setCols(c0, c1, c2);
	return r;
}

static inline pbMatrix fromHkRot(const hkRotation& r)
{
	const hkVector4& c0 = r.getColumn<0>();
	const hkVector4& c1 = r.getColumn<1>();
	const hkVector4& c2 = r.getColumn<2>();
	return pbMatrix(
		pbVector(c0(0), c0(1), c0(2)),
		pbVector(c1(0), c1(1), c1(2)),
		pbVector(c2(0), c2(1), c2(2)));
}

static uint32_t packMatKey(float friction, float restitution)
{
	uint32_t f = static_cast<uint32_t>(std::lround(friction * 1000.0f)) & 0xFFFFu;
	uint32_t r = static_cast<uint32_t>(std::lround(restitution * 1000.0f)) & 0xFFFFu;
	return (f << 16) | r;
}
} // namespace

void pbHavok2025SetAllowSleep(int allowSleep)
{
	gHavokAllowSleep = allowSleep;
}

void pbHavok2025GlobalShutdown()
{
	if (gHavokBaseInit)
	{
		hkBaseSystem::quit();
		gHavokBaseInit = false;
	}
}

struct pbHavok2025World::WorkerThread
{
	HK_DECLARE_CLASS(WorkerThread, New);

	explicit WorkerThread(hkTaskQueue* taskQueue) : m_taskQueue(taskQueue)
	{
		m_thread = hkThread::make([this] {
#ifdef __ANDROID__
			m_tid.store(static_cast<int32_t>(syscall(SYS_gettid)), std::memory_order_release);
			pinCurrentThreadBigPrime();
#endif
			while (true)
			{
				m_workAvailable.acquire();
				if (m_customFn)
				{
					m_customFn(m_customCtx);
					m_customFn = nullptr;
					m_customCtx = nullptr;
				}
				else if (m_taskQueue)
				{
					m_taskQueue->processUntilFinished(m_handleToWaitFor);
				}
				else
				{
					break;
				}
				m_workFinished.release();
			}
		});
	}

	int32_t getTid() const { return m_tid.load(std::memory_order_acquire); }

	~WorkerThread()
	{
		m_customFn = nullptr;
		m_customCtx = nullptr;
		m_taskQueue = nullptr;
		m_workAvailable.release();
		m_thread->join();
	}

	void processTasks(const hkTaskQueue::Handle& finalHandle)
	{
		m_customFn = nullptr;
		m_handleToWaitFor = finalHandle;
		m_workAvailable.release();
	}

	void runCustom(void (*fn)(void*), void* ctx)
	{
		m_customFn = fn;
		m_customCtx = ctx;
		m_workAvailable.release();
	}

	void waitUntilFinished()
	{
		m_workFinished.acquire();
	}

	hkScopedPtr<hkThread> m_thread;
	hkTaskQueue* m_taskQueue = nullptr;
	hkTaskQueue::Handle m_handleToWaitFor;
	void (*m_customFn)(void*) = nullptr;
	void* m_customCtx = nullptr;
	hkSemaphore m_workAvailable;
	hkSemaphore m_workFinished;
	std::atomic<int32_t> m_tid{ 0 };
};

// ---------------------------------------------------------------------------
// pbHavok2025Body
// ---------------------------------------------------------------------------
pbHavok2025Body::pbHavok2025Body(pbHavok2025World* pWorld, hknpBodyId bodyId, const pbShape* pPbShape, bool isKeyframed, const pbVector& comLocal)
	: mKinematicLinVel(0.0f, 0.0f, 0.0f)
	, mKinematicAngVel(0.0f, 0.0f, 0.0f)
	, mpWorld(pWorld)
	, mBodyId(bodyId)
	, mpPbShape(pPbShape)
	, mKeyframed(isKeyframed)
	, mCenterOfMassLocal(comLocal)
{
}

void pbHavok2025Body::setPosition(const pbVector& p)
{
	mpWorld->getHkWorld()->setBodyPosition(mBodyId, toHkVec4d(p));
}

void pbHavok2025Body::getPosition(pbVector& out) const
{
	out = fromHkVec4d(mpWorld->getHkWorld()->getBodyTransform(mBodyId).getTranslation());
}

void pbHavok2025Body::setOrientation(const pbMatrix& R)
{
	const hkPreciseTransform& cur = mpWorld->getHkWorld()->getBodyTransform(mBodyId);
	mpWorld->getHkWorld()->setBodyTransform(mBodyId, toHkRot(R), cur.getTranslation());
}

void pbHavok2025Body::getOrientation(pbMatrix& out) const
{
	out = fromHkRot(mpWorld->getHkWorld()->getBodyTransform(mBodyId).getRotation());
}

void pbHavok2025Body::setLinearVelocity(const pbVector& v)
{
	mpWorld->getHkWorld()->setBodyLinearVelocity(mBodyId, toHkVec4(v));
}

void pbHavok2025Body::getLinearVelocity(pbVector& out) const
{
	out = fromHkVec4(mpWorld->getHkWorld()->getBodyLinearVelocity(mBodyId));
}

void pbHavok2025Body::setAngularVelocity(const pbVector& w)
{
	mpWorld->getHkWorld()->setBodyAngularVelocity(mBodyId, toHkVec4(w));
}

void pbHavok2025Body::getAngularVelocity(pbVector& out) const
{
	hkVector4 w;
	mpWorld->getHkWorld()->getBodyAngularVelocity(mBodyId, w);
	out = fromHkVec4(w);
}

void pbHavok2025Body::setMovement(const pbVector&, float)
{
}

const pbShape* pbHavok2025Body::getShape(void) const
{
	return mpPbShape;
}

void pbHavok2025Body::castRay(pbBodyRayCastResult& out, const pbVector& p, const pbVector& q) const
{
	out.mHitTime = 1.0f;
	out.mHitPosition = q;
	out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

	hknpWorld* w = mpWorld->getHkWorld();
	const hknpBody& body = w->getBody(mBodyId);
	const hknpShape* shape = body.getShape();
	if (!shape) return;

	const hkPreciseTransform& shapeToWorld = w->getBodyTransform(mBodyId);
	hkVector4d localStart, localEnd;
	localStart.setTransformedInversePos(shapeToWorld, toHkVec4d(p));
	localEnd.setTransformedInversePos(shapeToWorld, toHkVec4d(q));

	hknpRayCastQuery query(localStart, localEnd);
	hknpClosestHitCollector collector;
	hknpShapeQueryInterface::castRay(query, *shape, shapeToWorld, &collector);

	if (collector.hasHit())
	{
		const hknpCollisionResult& hit = collector.getHit();
		out.mHitTime = static_cast<float>(hit.m_fraction);
		out.mHitPosition = p + out.mHitTime * (q - p);
		out.mHitNormal = fromHkVec4(hit.m_normal);
	}
}

// ---------------------------------------------------------------------------
// pbHavok2025ParticleSystem
// ---------------------------------------------------------------------------
pbHavok2025ParticleSystem::pbHavok2025ParticleSystem(const pbParticleSystemDesc& desc)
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

uint32_t pbHavok2025ParticleSystem::nextRand()
{
	mRngState = mRngState * 1664525u + 1013904223u;
	return mRngState;
}

float pbHavok2025ParticleSystem::randFloat(float lo, float hi)
{
	const float u = static_cast<float>(nextRand() & 0x00FFFFFFu) / static_cast<float>(0x01000000u);
	return lo + (hi - lo) * u;
}

void pbHavok2025ParticleSystem::createParticles(std::vector<pbVector>&, std::vector<pbVector>&, std::vector<int>)
{
}

const std::vector<pbVector>* pbHavok2025ParticleSystem::getPositions()
{
	return &mReturnPositions;
}

void pbHavok2025ParticleSystem::setTimeToLive(float timeToLive)
{
	mTimeToLive = timeToLive;
}

void pbHavok2025ParticleSystem::createEmitter(const pbVector& pos, const pbVector& velocity, float rate, float cone_angle)
{
	pbHavok2025Emitter em;
	em.pos = pos;
	em.vel = velocity;
	em.rate = rate;
	em.angle = cone_angle;
	em.frac = 0.0f;
	mEmitters.push_back(em);
}

void pbHavok2025ParticleSystem::update(float dt, pbHavok2025World* pWorld)
{
	pWorld->ensureBroadPhaseUpdated();
	hknpWorld* hkW = pWorld->getHkWorld();
	pbVector gravity = fromHkVec4(hkW->getGravity());
	mReturnPositions.clear();

	hknpClosestHitCollector collector;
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

		collector.reset();
		hknpRayCastQuery query(toHkVec4d(curPos), toHkVec4d(candPos));
		hkW->castRay(query, &collector);

		if (collector.hasHit())
		{
			const hknpCollisionResult& hit = collector.getHit();
			pbVector hitPos(
				static_cast<float>(hit.m_position.m_x),
				static_cast<float>(hit.m_position.m_y),
				static_cast<float>(hit.m_position.m_z));
			pbVector normal = fromHkVec4(hit.m_normal);

			pbVector pointVel(0.0f, 0.0f, 0.0f);
			const hknpBody& hitBody = hkW->getBody(hit.m_hitBodyInfo.m_bodyId);
			if (!hitBody.isStatic())
			{
				hkVector4 pv;
				hkW->getMotion(hitBody.m_motionId).getPointVelocity(toHkVec4d(hitPos), pv);
				pointVel = fromHkVec4(pv);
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
		pbHavok2025Emitter& em = mEmitters[e];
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

			hkVector4 rnd(randFloat(-1.0f, 1.0f), randFloat(-1.0f, 1.0f), randFloat(-1.0f, 1.0f));
			hkVector4 emVel = toHkVec4(em.vel);
			hkVector4 axis;
			axis.setCross(rnd, emVel);
			if (axis.lengthSquared<3>().getReal() < 1e-8f)
				axis.set(1.0f, 0.0f, 0.0f);
			else
				axis.normalize<3>();

			float ang = randFloat(0.0f, em.angle);
			hkQuaternion rot(axis, ang);
			hkVector4 rotated;
			rotated.setRotatedDir(rot, emVel);
			mVelocities[idx] = fromHkVec4(rotated);
		}
	}
}

// ---------------------------------------------------------------------------
// pbHavok2025World
// ---------------------------------------------------------------------------
#ifdef __ANDROID__
static constexpr int kPbHavokMaxThreads = 4;
#else
static constexpr int kPbHavokMaxThreads = 32;
#endif

pbHavok2025World::pbHavok2025World(int threadCount)
	: mThreadCount(std::max(1, std::min(kPbHavokMaxThreads, threadCount)))
	, mBroadPhaseDirty(false)
	, mShowContacts(false)
{
	ensureHavokInit();
#ifdef __ANDROID__
	pinCurrentThreadBigPrime();
#endif

	int hw = hkHardwareInfo::getNumHardwareThreads();
	if (mThreadCount > hw) mThreadCount = hw;

	if (mThreadCount > 1)
	{
		mTaskQueue = std::make_unique<hkDefaultTaskQueue>();
		int maxT = mTaskQueue->getMaxNumSupportedThreads();
		if (mThreadCount > maxT) mThreadCount = maxT;
		for (int i = 0; i < mThreadCount - 1; ++i)
		{
			mWorkers.push_back(std::make_unique<WorkerThread>(mTaskQueue.get()));
		}
	}

	mName = (mThreadCount > 1) ? "Havok2025 MT" : "Havok2025 ST";

	mBlockAllocator = std::make_unique<hkDynamicBlockStreamAllocator>(
		16 * 1024 * 1024, hkDynamicBlockStreamAllocator::KEEP_BLOCKS);

	hknpWorldCinfo info;
	info.m_simulationType = (mThreadCount > 1) ? hknpSimulationType::MULTI_THREADED : hknpSimulationType::SINGLE_THREADED;
	int solverIters = gHavokSolverIters;
	if (!gHavokSolverExplicit)
	{
#ifdef _WIN32
		char sbuf[32] = {};
		if (GetEnvironmentVariableA("PLAYFORGE_HAVOK_SOLVER_ITERS", sbuf, sizeof(sbuf)) > 0) solverIters = std::atoi(sbuf);
#else
		if (const char* v = std::getenv("PLAYFORGE_HAVOK_SOLVER_ITERS")) solverIters = std::atoi(v);
#endif
	}
	solverIters = std::max(1, std::min(16, solverIters));
	if (solverIters <= 2)
		info.setSolverType(hknpWorldCinfo::SOLVER_TYPE_2ITERS_MEDIUM);
	else if (solverIters >= 8)
		info.setSolverType(hknpWorldCinfo::SOLVER_TYPE_8ITERS_MEDIUM);
	else
		info.setSolverType(hknpWorldCinfo::SOLVER_TYPE_4ITERS_MEDIUM);
	info.m_solverIterations = solverIters;
	info.m_gravity = hkVector4(0.0f, -10.0f, 0.0f);
	info.m_enableDeactivation = (gHavokAllowSleep != 0);
	info.m_bodyBufferCapacity = 32768;
	info.m_motionBufferCapacity = 32768;
	info.m_constraintBufferCapacity = 16384;
	info.m_blockStreamAllocator = mBlockAllocator.get();
	info.m_enableDefaultModificationTracker = false;
	info.m_enableTracing = false;

	mpWorld = hk::makeRef<hknpWorld>(info);
	if (hknpMaterialLibrary* matLib = mpWorld->accessMaterialLibrary())
	{
		if (matLib->getCapacity() < 4096)
			matLib->setCapacity(4096);
	}

	// Configure 5-layer Team Collision Profile filter (0=Default, 1=Red, 2=Green, 3=Blue, 4=NoCollision)
	hkRefPtr<hknpGroupCollisionFilter> filter = hk::makeRef<hknpGroupCollisionFilter>();
	filter->disableCollisionsBetween(PB_PROFILE_RED, PB_PROFILE_GREEN);
	filter->disableCollisionsBetween(PB_PROFILE_RED, PB_PROFILE_BLUE);
	filter->disableCollisionsBetween(PB_PROFILE_GREEN, PB_PROFILE_BLUE);
	filter->disableCollisionsUsingBitfield(1u << PB_PROFILE_NO_COLLISION, 0xFFFFFFFFu);
	mpWorld->setCollisionFilter(filter);
}

pbHavok2025World::~pbHavok2025World(void)
{
	for (auto* ps : mParticleSystems)
		delete ps;
	mParticleSystems.clear();

	mKinematicBodies.clear();
	mConvexShapeCache.clear();
	mOwnedShapes.clear();
	mpWorld = nullptr;
	mBlockAllocator.reset();
	mWorkers.clear();
	mTaskQueue.reset();
}

pbWorldType pbHavok2025World::getType(void) const
{
	return PB_NPHAVOK_WORLD;
}

const char* pbHavok2025World::getName(void) const
{
	return mName.c_str();
}

int pbHavok2025World::getMemory(void) const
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

void pbHavok2025World::setGravity(const pbVector& g)
{
	mpWorld->setGravity(toHkVec4(g));
}

void pbHavok2025World::getGravity(pbVector& out) const
{
	out = fromHkVec4(mpWorld->getGravity());
}

hknpMaterialId pbHavok2025World::getOrCreateMaterial(float friction, float restitution)
{
	uint32_t key = packMatKey(friction, restitution);
	auto it = mMaterialCache.find(key);
	if (it != mMaterialCache.end())
		return it->second;

	hknpMaterial mat;
	mat.m_staticFriction = friction;
	mat.m_dynamicFriction = friction;
	mat.m_restitution = restitution;
	mat.m_frictionCombinePolicy = hknpMaterial::COMBINE_MIN;
	mat.m_restitutionCombinePolicy = hknpMaterial::COMBINE_MIN;
	mat.synchronizeFlags();

	hknpMaterialId id = mpWorld->accessMaterialLibrary()->addEntry(mat);
	mMaterialCache[key] = id;
	return id;
}

hkRefPtr<hknpShape> pbHavok2025World::buildShape(const pbShape* pPbShape)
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
		if (cit != mConvexShapeCache.end() && cit->second) return cit->second;
		hkRefPtr<hknpShape> sh = hknpShape::makeSphere(r);
		if (sh) mConvexShapeCache[k] = sh;
		return sh;
	}
	case PB_CAPSULE_SHAPE:
	{
		const auto* c = static_cast<const pbCapsuleShape*>(pPbShape);
		const float r = std::max(c->getRadius(), 1e-4f);
		const float hh = std::max(c->getHeight() * 0.5f, 1e-4f);
		const uint64_t k = hashPrim(0xA2u, r, hh, 0.0f, 0.0f);
		auto cit = mConvexShapeCache.find(k);
		if (cit != mConvexShapeCache.end() && cit->second) return cit->second;
		hkRefPtr<hknpShape> sh = hknpShape::makeCapsule(hkVector4(0.0f, -hh, 0.0f), hkVector4(0.0f, hh, 0.0f), r);
		if (sh) mConvexShapeCache[k] = sh;
		return sh;
	}
	case PB_BOX_SHAPE:
	{
		const auto* b = static_cast<const pbBoxShape*>(pPbShape);
		const pbVector& e = b->getExtent();
		const float ex = std::max(e.x, 1e-4f);
		const float ey = std::max(e.y, 1e-4f);
		const float ez = std::max(e.z, 1e-4f);
		const float cr = std::min(static_cast<float>(HKNP_SHAPE_DEFAULT_CONVEX_RADIUS), 0.45f * std::min(ex, std::min(ey, ez)));
		const uint64_t k = hashPrim(0xA3u, ex, ey, ez, cr);
		auto cit = mConvexShapeCache.find(k);
		if (cit != mConvexShapeCache.end() && cit->second) return cit->second;
		hkRefPtr<hknpShape> sh = hknpShape::makeBoxFromHalfExtents(hkVector4(ex, ey, ez), cr);
		if (sh) mConvexShapeCache[k] = sh;
		return sh;
	}
	case PB_POLYTOPE_SHAPE:
	{
		const auto* p = static_cast<const pbPolytopeShape*>(pPbShape);
		std::vector<pbVector> verts;
		p->buildVertices(verts);

		if (verts.size() >= 4)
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

			hkStridedVertices sv;
			sv.m_numVertices = static_cast<int>(verts.size());
			sv.m_striding = sizeof(pbVector);
			sv.m_vertices = reinterpret_cast<const float*>(verts.data());

			hknpConvexShapeBuildConfig cfg;
			cfg.m_massConfig.m_inertiaFactor = 1.0f;
			cfg.m_simplificationTolerance = 0.005f;
			hkRefPtr<hknpShape> sh = hknpShape::makeConvex(sv, HKNP_SHAPE_DEFAULT_CONVEX_RADIUS, cfg);
			if (sh)
			{
				mConvexShapeCache[vh] = sh;
				return sh;
			}
		}
		return hknpShape::makeBoxFromHalfExtents(hkVector4(0.5f, 0.5f, 0.5f));
	}
	case PB_MESH_SHAPE:
	{
		const auto* m = static_cast<const pbMeshShape*>(pPbShape);
		const int vCount = m->getVertexCount();
		const int iCount = m->getIndexCount();
		const float* vPtr = m->getVertices();
		const unsigned int* iPtr = m->getIndices();

		std::vector<hkFloat3> verts(vCount);
		for (int i = 0; i < vCount; ++i)
		{
			verts[i] = hkFloat3(vPtr[i * 3 + 0], vPtr[i * 3 + 1], vPtr[i * 3 + 2]);
		}

		std::vector<hkUint3> tris;
		tris.reserve(iCount / 3);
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
				tris.emplace_back(a, b, c);
			}
		}

		hknpMeshShapeCinfo mc;
		mc.m_vertices = hkStridedArrayView<const hkFloat3>(verts.data(), static_cast<int>(verts.size()), sizeof(hkFloat3));
		mc.m_triangles = hkStridedArrayView<const hkUint3>(tris.data(), static_cast<int>(tris.size()), sizeof(hkUint3));
		mc.m_mergeCoplanarTriangles = true;
		mc.m_flagInteriorTriangles = true;
		mc.m_removeDegenerateTriangles = true;
		hkRefPtr<hknpShape> mesh = hknpShape::makeMesh(mc);
		if (mesh)
			return mesh;
		return hknpShape::makeBoxFromHalfExtents(hkVector4(0.5f, 0.5f, 0.5f));
	}
	case PB_COMPOUND_SHAPE:
	{
		const auto* comp = static_cast<const pbCompoundShape*>(pPbShape);
		const int count = comp->getShapeCount();
		std::vector<hkRefPtr<hknpShape>> childRefs;
		childRefs.reserve(count);
		std::vector<hknpShapeInstance> instances(count);

		for (int i = 0; i < count; ++i)
		{
			hkRefPtr<hknpShape> sub = buildShape(comp->getShape(i));
			childRefs.push_back(sub);
			instances[i].setShape(sub.val());

			const pbTransform& T = comp->getTransform(i);
			hkQuaternion q;
			q.set(toHkRot(T.mBasis));
			hkQTransform qt(q, toHkVec4(T.mOrigin));
			instances[i].setTransform(qt);
		}

		hknpShape::MassConfig mc = hknpShape::MassConfig::fromDensity(1000.0f, 1.0f);
		hknpCompoundShapeCinfo cc(instances.data(), count, &mc);
		hkRefPtr<hknpShape> res = hknpShape::makeCompound(cc);
		if (res)
			return res;
		return hknpShape::makeBoxFromHalfExtents(hkVector4(0.5f, 0.5f, 0.5f));
	}
	default:
		return hknpShape::makeBoxFromHalfExtents(hkVector4(0.5f, 0.5f, 0.5f));
	}
}

pbBody* pbHavok2025World::createBody(const pbBodyDesc& desc)
{
	hkRefPtr<hknpShape> shape = buildShape(desc.mpShape);
	shape->m_userData = reinterpret_cast<hkUint64>(desc.mpShape);
	mOwnedShapes.push_back(shape);

	hknpBodyCinfo cinfo;
	cinfo.m_shape = shape;
	cinfo.m_materialId = getOrCreateMaterial(desc.mpShape->getFriction(), desc.mpShape->getRestitution());
	cinfo.m_position.set(static_cast<double>(desc.mPosition.x), static_cast<double>(desc.mPosition.y), static_cast<double>(desc.mPosition.z));
	cinfo.m_orientation.set(toHkRot(desc.mOrientation));

	const bool isStatic = (desc.mMass <= 0.0f && !desc.mKeyframed);
	if (isStatic)
	{
		cinfo.m_motionType = hknpMotionType::STATIC;
		cinfo.m_qualityId = hknpBodyQualityId(hknpBodyQualityId::PRESET_STATIC);
	}
	else if (desc.mKeyframed)
	{
		cinfo.m_motionType = hknpMotionType::KEYFRAMED;
		cinfo.m_qualityId = hknpBodyQualityId(hknpBodyQualityId::PRESET_CRITICAL);
	}
	else
	{
		cinfo.m_motionType = hknpMotionType::DYNAMIC;
		cinfo.m_mass = desc.mMass;
		cinfo.m_linearVelocity = toHkVec4(desc.mLinearVelocity);
		cinfo.m_angularVelocity = toHkVec4(desc.mAngularVelocity);

		if (std::fabs(desc.mInertiaScale - 1.0f) > 1e-5f && desc.mInertiaScale > 0.0f)
		{
			shape->setMassProperties(hknpShape::MassConfig::fromMass(desc.mMass, desc.mInertiaScale));
		}

		switch (desc.mQuality)
		{
		case PB_DEBRIS_QUALITY:
			cinfo.m_qualityId = hknpBodyQualityId(hknpBodyQualityId::PRESET_DEBRIS);
			break;
		case PB_WELDING_QUALITY:
			cinfo.m_qualityId = hknpBodyQualityId(hknpBodyQualityId::PRESET_WELDED);
			break;
		case PB_CRITICAL_QUALITY:
			cinfo.m_qualityId = hknpBodyQualityId(hknpBodyQualityId::PRESET_CRITICAL);
			break;
		case PB_NORMAL_QUALITY:
		default:
			cinfo.m_qualityId = hknpBodyQualityId(hknpBodyQualityId::PRESET_DYNAMIC);
			break;
		}
	}

	auto* pBody = new pbHavok2025Body(this, hknpBodyId::invalid(), desc.mpShape, desc.mKeyframed, desc.mCenterOfMassLocal);
	cinfo.m_userData = reinterpret_cast<hkUint64>(pBody);

	hknpBodyId id = mpWorld->allocateBody(cinfo);
	if (!id.isValid())
	{
		delete pBody;
		return nullptr;
	}
	*pBody = pbHavok2025Body(this, id, desc.mpShape, desc.mKeyframed, desc.mCenterOfMassLocal);
	mpWorld->addBody(id);

	if (!isStatic && !desc.mKeyframed)
	{
		mDynamicBodyIds.push_back(id);
		if (desc.mLinearDamping > 0.0f)
			mpWorld->setBodyLinearDamping(id, desc.mLinearDamping);
		if (desc.mAngularDamping > 0.0f)
			mpWorld->setBodyAngularDamping(id, desc.mAngularDamping);
	}
	else if (desc.mKeyframed)
	{
		pBody->mKinematicLinVel = desc.mLinearVelocity;
		pBody->mKinematicAngVel = desc.mAngularVelocity;
		mKinematicBodies.push_back(pBody);
	}

	mBroadPhaseDirty = true;
	return pBody;
}

void pbHavok2025World::destroyBody(pbBody* pBody)
{
	if (!pBody) return;
	auto* hb = static_cast<pbHavok2025Body*>(pBody);
	hknpBodyId id = hb->getBodyId();

	auto itKin = std::find(mKinematicBodies.begin(), mKinematicBodies.end(), hb);
	if (itKin != mKinematicBodies.end())
		mKinematicBodies.erase(itKin);

	auto itDyn = std::find(mDynamicBodyIds.begin(), mDynamicBodyIds.end(), id);
	if (itDyn != mDynamicBodyIds.end())
	{
		*itDyn = mDynamicBodyIds.back();
		mDynamicBodyIds.pop_back();
	}

	if (mpWorld && id.isValid())
	{
		if (mpWorld->isBodyAdded(id))
			mpWorld->removeBodies(&id, 1);
		if (mpWorld->isBodyValid(id))
			mpWorld->destroyBodies(&id, 1);
	}
	delete hb;
}

void pbHavok2025World::addSphericalJoint(pbSphericalJointDesc& desc)
{
	auto* b1 = static_cast<pbHavok2025Body*>(desc.mpBody1);
	auto* b2 = static_cast<pbHavok2025Body*>(desc.mpBody2);

	const hkPreciseTransform& T1 = mpWorld->getBodyTransform(b1->getBodyId());
	const hkPreciseTransform& T2 = mpWorld->getBodyTransform(b2->getBodyId());

	hkRefPtr<hknpBallAndSocketConstraintData> data = hk::makeRef<hknpBallAndSocketConstraintData>();
	data->setInWorldSpace(T1, T2, toHkVec4d(desc.mAnchor));

	hknpConstraintCinfo cinfo;
	cinfo.m_bodyA = b1->getBodyId();
	cinfo.m_bodyB = b2->getBodyId();
	cinfo.m_constraintData = data;
	cinfo.m_flags = hknpConstraint::DISABLE_COLLISIONS;

	hknpConstraintId cid = mpWorld->allocateConstraint(cinfo);
	if (cid.isValid())
		mpWorld->addConstraint(cid);
}

void pbHavok2025World::addPrismaticJoint(pbPrismaticJointDesc& desc)
{
	auto* b1 = static_cast<pbHavok2025Body*>(desc.mpBody1);
	auto* b2 = static_cast<pbHavok2025Body*>(desc.mpBody2);

	const hkPreciseTransform& T1 = mpWorld->getBodyTransform(b1->getBodyId());
	const hkPreciseTransform& T2 = mpWorld->getBodyTransform(b2->getBodyId());

	hkRefPtr<hknpPrismaticConstraintData> data = hk::makeRef<hknpPrismaticConstraintData>();
	hkVector4 axis = toHkVec4(desc.mAxis);
	axis.normalize<3>();
	data->setInWorldSpace(T1, T2, toHkVec4d(desc.mAnchor), axis);
	if (desc.mEnableLimit)
	{
		data->setMinLinearLimit(std::min(desc.mLowerLimit, desc.mUpperLimit));
		data->setMaxLinearLimit(std::max(desc.mLowerLimit, desc.mUpperLimit));
	}

	hknpConstraintCinfo cinfo;
	cinfo.m_bodyA = b1->getBodyId();
	cinfo.m_bodyB = b2->getBodyId();
	cinfo.m_constraintData = data;
	cinfo.m_flags = hknpConstraint::DISABLE_COLLISIONS;

	hknpConstraintId cid = mpWorld->allocateConstraint(cinfo);
	if (cid.isValid())
		mpWorld->addConstraint(cid);
}

void pbHavok2025World::addRevoluteJoint(pbRevoluteJointDesc& desc)
{
	auto* b1 = static_cast<pbHavok2025Body*>(desc.mpBody1);
	auto* b2 = static_cast<pbHavok2025Body*>(desc.mpBody2);

	const hkPreciseTransform& T1 = mpWorld->getBodyTransform(b1->getBodyId());
	const hkPreciseTransform& T2 = mpWorld->getBodyTransform(b2->getBodyId());

	hkRefPtr<hknpLimitedHingeConstraintData> data = hk::makeRef<hknpLimitedHingeConstraintData>(
		desc.mEnableMotor ? hknpConstraintData::Mutability::MUTABLE : hknpConstraintData::Mutability::IMMUTABLE);
	hkVector4 axis = toHkVec4(desc.mAxis);
	axis.normalize<3>();
	data->setInWorldSpace(T1, T2, toHkVec4d(desc.mAnchor), axis);

	if (desc.mEnableLimit)
	{
		data->setMinAngularLimit(std::min(desc.mLowerLimit, desc.mUpperLimit));
		data->setMaxAngularLimit(std::max(desc.mLowerLimit, desc.mUpperLimit));
	}
	else
	{
		data->disableLimits();
	}

	if (desc.mEnableMotor)
	{
		hkRefPtr<hknpVelocityConstraintMotor> motor = hk::makeRef<hknpVelocityConstraintMotor>(desc.mTargetVelocity, desc.mMaxForce);
		motor->m_tau = 1.0f;
		data->setMotor(motor.val());
	}

	hknpConstraintCinfo cinfo;
	cinfo.m_bodyA = b1->getBodyId();
	cinfo.m_bodyB = b2->getBodyId();
	cinfo.m_constraintData = data;
	cinfo.m_flags = hknpConstraint::DISABLE_COLLISIONS;

	hknpConstraintId cid = mpWorld->allocateConstraint(cinfo);
	if (cid.isValid())
	{
		mpWorld->addConstraint(cid);
		if (desc.mEnableMotor)
		{
			const hknpConstraint& c = mpWorld->getConstraint(cid);
			data->setMotorEnabled(c.m_runtime, true);
		}
	}
}

void pbHavok2025World::ensureBroadPhaseUpdated() const
{
	if (mBroadPhaseDirty)
	{
		mpWorld->updateBroadPhase();
		mpWorld->optimizeBroadPhase();
		mBroadPhaseDirty = false;
	}
}

void pbHavok2025World::castRay(pbWorldRayCastResult& out, const pbVector& p, const pbVector& q) const
{
	ensureBroadPhaseUpdated();

	out.mpBody = nullptr;
	out.mHitTime = 1.0f;
	out.mHitPosition = q;
	out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

	hknpRayCastQuery query(toHkVec4d(p), toHkVec4d(q));
	hknpClosestHitCollector collector;
	mpWorld->castRay(query, &collector);

	if (collector.hasHit())
	{
		const hknpCollisionResult& hit = collector.getHit();
		const hknpBody& body = mpWorld->getBody(hit.m_hitBodyInfo.m_bodyId);
		out.mpBody = reinterpret_cast<pbBody*>(body.m_userData);
		out.mHitTime = static_cast<float>(hit.m_fraction);
		out.mHitPosition = p + out.mHitTime * (q - p);
		out.mHitNormal = fromHkVec4(hit.m_normal);
	}
}

void pbHavok2025World::castRaysBatch(int count, const pbVector* starts, const pbVector* ends, pbWorldRayCastResult* results) const
{
	if (count <= 0 || !starts || !ends || !results)
		return;
	ensureBroadPhaseUpdated();

	struct BatchCtx
	{
		const hknpWorld* world;
		const pbVector* starts;
		const pbVector* ends;
		pbWorldRayCastResult* results;
		int count;
		std::atomic<int> nextIdx{ 0 };

		static void run(void* p)
		{
			BatchCtx* c = static_cast<BatchCtx*>(p);
			constexpr int kChunk = 32;
			while (true)
			{
				const int start = c->nextIdx.fetch_add(kChunk, std::memory_order_relaxed);
				if (start >= c->count)
					break;
				const int end = std::min(start + kChunk, c->count);
				for (int i = start; i < end; ++i)
				{
					pbWorldRayCastResult& out = c->results[i];
					const pbVector& s = c->starts[i];
					const pbVector& e = c->ends[i];
					out.mpBody = nullptr;
					out.mHitTime = 1.0f;
					out.mHitPosition = e;
					out.mHitNormal = pbVector(0.0f, 1.0f, 0.0f);

					hknpRayCastQuery query(toHkVec4d(s), toHkVec4d(e));
					hknpClosestHitCollector collector;
					c->world->castRay(query, &collector);
					if (collector.hasHit())
					{
						const hknpCollisionResult& hit = collector.getHit();
						const hknpBody& body = c->world->getBody(hit.m_hitBodyInfo.m_bodyId);
						out.mpBody = reinterpret_cast<pbBody*>(body.m_userData);
						out.mHitTime = static_cast<float>(hit.m_fraction);
						out.mHitPosition = s + out.mHitTime * (e - s);
						out.mHitNormal = fromHkVec4(hit.m_normal);
					}
				}
			}
		}
	};

	BatchCtx ctx{ mpWorld, starts, ends, results, count };
	const int nWake = (mThreadCount > 1 && count >= 64) ? std::min(mThreadCount - 1, static_cast<int>(mWorkers.size())) : 0;
	if (nWake > 0)
	{
		for (int i = 0; i < nWake; ++i)
			mWorkers[i]->runCustom(&BatchCtx::run, &ctx);
		BatchCtx::run(&ctx);
		for (int i = 0; i < nWake; ++i)
			mWorkers[i]->waitUntilFinished();
	}
	else
	{
		BatchCtx::run(&ctx);
	}
}

void pbHavok2025World::runTaskGraph(hknpTaskGraph& taskGraph, int activeWorkers)
{
	hkTaskQueue::Handle finalHandle = taskGraph.submitToTaskQueue(*mTaskQueue);
	const int nWake = std::min(activeWorkers, static_cast<int>(mWorkers.size()));
	if (nWake > 0)
	{
		for (int i = 0; i < nWake; ++i)
			mWorkers[i]->processTasks(finalHandle);
		mTaskQueue->processUntilFinished(finalHandle);
		for (int i = 0; i < nWake; ++i)
			mWorkers[i]->waitUntilFinished();
	}
	else
	{
		mTaskQueue->processUntilFinished(finalHandle);
	}
	taskGraph.freeTaskQueueHandles(*mTaskQueue);
}

void pbHavok2025World::step(float dt)
{
	mBroadPhaseDirty = false;

	// Drive keyframed bodies (supports pivot offset for pbPlunger)
	for (pbHavok2025Body* kb : mKinematicBodies)
	{
		const hkPreciseTransform& cur = mpWorld->getBodyTransform(kb->getBodyId());
		hkQuaternion curQ;
		curQ.set(cur.getRotation());
		const hkVector4d& curPos = cur.getTranslation();

		const pbVector& av = kb->mKinematicAngVel;
		const float angMag = pbVecLength(av);
		hkQuaternion dQ = hkQuaternion::getIdentity();
		if (angMag > 1e-6f)
		{
			hkVector4 axis(av.x / angMag, av.y / angMag, av.z / angMag);
			dQ.setAxisAngle(axis, angMag * dt);
		}
		hkQuaternion nextQ;
		nextQ.setMul(dQ, curQ);
		nextQ.normalize();

		hkVector4 comLocal = toHkVec4(kb->getCenterOfMassLocal());
		hkVector4 curOff, nextOff;
		curOff.setRotatedDir(curQ, comLocal);
		nextOff.setRotatedDir(nextQ, comLocal);

		hkVector4d pivot = curPos;
		pivot.sub(hkVector4d(curOff(0), curOff(1), curOff(2)));
		pivot.add(hkVector4d(kb->mKinematicLinVel.x * dt, kb->mKinematicLinVel.y * dt, kb->mKinematicLinVel.z * dt));

		hkVector4d nextPos = pivot;
		nextPos.add(hkVector4d(nextOff(0), nextOff(1), nextOff(2)));

		hkVector4d deltaPos;
		deltaPos.setSub(nextPos, curPos);
		const float invDt = (dt > 1e-6f) ? (1.0f / dt) : 0.0f;
		hkVector4 linVel(
			static_cast<float>(deltaPos(0)) * invDt,
			static_cast<float>(deltaPos(1)) * invDt,
			static_cast<float>(deltaPos(2)) * invDt);
		mpWorld->setBodyLinearVelocity(kb->getBodyId(), linVel);
		mpWorld->setBodyAngularVelocity(kb->getBodyId(), toHkVec4(av));
	}

	for (pbHavok2025ParticleSystem* ps : mParticleSystems)
	{
		ps->update(dt, this);
	}

	hknpStepInput stepInput;
	stepInput.m_deltaTime = dt;
	stepInput.m_maxNumThreads = mThreadCount;

	if (mThreadCount <= 1)
	{
		mpWorld->stepCollide(stepInput, nullptr);
		mpWorld->stepSolve(nullptr);
	}
	else
	{
		// Dynamically cap active workers by body count so small/medium scenes avoid semaphore wakeup overhead
		const uint32_t nb = mpWorld->getNumBodies();
		const int maxW = static_cast<int>(mWorkers.size());
		int activeWorkers = maxW;
#ifdef __ANDROID__
		if (nb < 256u) activeWorkers = 0;
		else if (nb < 1500u) activeWorkers = std::min(maxW, 1);
		else activeWorkers = std::min(maxW, 3);
#else
		if (nb < 128u) activeWorkers = 0;
		else if (nb < 600u) activeWorkers = std::min(maxW, 3);
		else if (nb < 2000u) activeWorkers = std::min(maxW, 7);
#endif
		stepInput.m_maxNumThreads = activeWorkers + 1;

		{
			hknpTaskGraph graph;
			mpWorld->generateCollideTasks(stepInput, graph);
			runTaskGraph(graph, activeWorkers);
		}
		{
			hknpTaskGraph graph;
			mpWorld->generateSolveTasks(graph);
			runTaskGraph(graph, activeWorkers);
		}
	}
}

pbParticleSystem* pbHavok2025World::createParticleSystem(const pbParticleSystemDesc& desc)
{
	auto* ps = new pbHavok2025ParticleSystem(desc);
	mParticleSystems.push_back(ps);
	return ps;
}

const std::vector<pbVector>* pbHavok2025World::getContacts()
{
	return nullptr;
}

void pbHavok2025World::showContacts()
{
	mShowContacts = true;
}

const float* pbHavok2025World::getWorldColor() const
{
	return FW_COLOR_GREEN;
}

void pbHavok2025World::setBodyCollisionProfile(pbBody* pBody, unsigned int profile)
{
	if (!pBody || !mpWorld) return;
	auto* hb = static_cast<pbHavok2025Body*>(pBody);
	const hknpBodyId id = hb->getBodyId();
	if (!mpWorld->isBodyValid(id)) return;

	const hkUint32 info = hknpGroupCollisionFilter::calcFilterInfo(static_cast<int>(profile));
	mpWorld->setBodyCollisionFilterInfo(id, info, hknpWorld::ACTIVATE, hknpWorld::REBUILD_COLLISION_CACHES);

	// Wake dynamic bodies so stacks resting on a rotated floor immediately drop through
	hkAabb wakeBox;
	wakeBox.m_min.set(-1000.0f, -1000.0f, -1000.0f, 0.0f);
	wakeBox.m_max.set( 1000.0f,  1000.0f,  1000.0f, 0.0f);
	mpWorld->activateBodiesInAabb(wakeBox);
}

void pbHavok2025World::setBodyStaticNoCollision(pbBody* pBody)
{
	if (!pBody || !mpWorld) return;
	auto* hb = static_cast<pbHavok2025Body*>(pBody);
	const hknpBodyId id = hb->getBodyId();
	if (!mpWorld->isBodyValid(id)) return;

	mpWorld->setBodyVelocity(id, hkVector4::getZero(), hkVector4::getZero(), hknpWorld::DONT_ACTIVATE);
	mpWorld->setBodyMotionType(id, hknpMotionType::STATIC);
	const hkUint32 info = hknpGroupCollisionFilter::calcFilterInfo(static_cast<int>(PB_PROFILE_NO_COLLISION));
	mpWorld->setBodyCollisionFilterInfo(id, info, hknpWorld::DONT_ACTIVATE, hknpWorld::REBUILD_COLLISION_CACHES);

	auto it = std::find(mDynamicBodyIds.begin(), mDynamicBodyIds.end(), id);
	if (it != mDynamicBodyIds.end())
		mDynamicBodyIds.erase(it);
}

void pbHavok2025World::queryBoxOverlap(const pbVector& center, const pbVector& halfExtents, unsigned int channelProfile, std::vector<pbBody*>& outBodies) const
{
	outBodies.clear();
	if (!mpWorld) return;
	ensureBroadPhaseUpdated();

	hkAabb aabb;
	aabb.m_min.set(center.x - halfExtents.x, center.y - halfExtents.y, center.z - halfExtents.z, 0.0f);
	aabb.m_max.set(center.x + halfExtents.x, center.y + halfExtents.y, center.z + halfExtents.z, 0.0f);

	hknpAabbQuery query(aabb);
	hkArray<hknpBodyId> hits;
	mpWorld->queryAabb(query, hits);

	for (int i = 0; i < hits.getSize(); ++i)
	{
		const hknpBodyId hid = hits[i];
		if (!mpWorld->isBodyValid(hid)) continue;
		const hknpBody& b = mpWorld->getBody(hid);
		if (b.isStatic()) continue;
		const int layer = hknpGroupCollisionFilter::getLayerFromFilterInfo(b.m_collisionFilterInfo);
		if (layer == static_cast<int>(PB_PROFILE_NO_COLLISION)) continue;
		if (channelProfile != PB_PROFILE_DEFAULT && layer != static_cast<int>(channelProfile)) continue;
		auto* pb = reinterpret_cast<pbBody*>(b.m_userData);
		if (pb) outBodies.push_back(pb);
	}
}

uint32_t pbHavok2025World::getSleepingBodyCount() const
{
	if (!mpWorld) return 0;
	uint32_t sleeping = 0;
	for (const hknpBodyId& id : mDynamicBodyIds)
	{
		if (!mpWorld->isBodyValid(id)) continue;
		const hknpBody& b = mpWorld->getBody(id);
		if (b.isDynamic() && !b.isActive())
			++sleeping;
	}
	return sleeping;
}

uint32_t pbHavok2025World::applyExplosion(float cx, float cy, float cz, float radius, float strength, float upward)
{
	if (!mpWorld || radius <= 1e-4f) return 0;
	const float radiusSq = radius * radius;
	uint32_t affected = 0;
	for (const hknpBodyId& id : mDynamicBodyIds)
	{
		if (!mpWorld->isBodyValid(id)) continue;
		const hkVector4d& p = mpWorld->getBodyTransform(id).getTranslation();
		const float dx = static_cast<float>(static_cast<double>(p.getComponent<0>())) - cx;
		const float dy = static_cast<float>(static_cast<double>(p.getComponent<1>())) - cy;
		const float dz = static_cast<float>(static_cast<double>(p.getComponent<2>())) - cz;
		const float distSq = dx * dx + dy * dy + dz * dz;
		if (distSq >= radiusSq)
			continue;
		const float dist = std::sqrt(distSq);
		const float t = 1.0f - (dist / radius);
		const float falloff = t * (0.4f + 0.6f * t);
		float dirX = 0.0f, dirY = 1.0f, dirZ = 0.0f;
		if (dist > 1e-4f)
		{
			const float inv = 1.0f / dist;
			dirX = dx * inv;
			dirY = dy * inv;
			dirZ = dz * inv;
		}
		const float dvx = dirX * (strength * falloff);
		const float dvy = dirY * (strength * falloff) + upward * falloff;
		const float dvz = dirZ * (strength * falloff);
		// cross((0,1,0), dir) = (dirZ, 0, -dirX)
		const float wScale = strength * 0.25f * falloff;
		const float dwx = dirZ * wScale;
		const float dwz = -dirX * wScale;

		hkVector4 lv, av;
		mpWorld->getBodyVelocity(id, lv, av);
		hkVector4 dv, dw;
		dv.set(dvx, dvy, dvz, 0.0f);
		dw.set(dwx, 0.0f, dwz, 0.0f);
		lv.add(dv);
		av.add(dw);
		mpWorld->setBodyVelocity(id, lv, av, hknpWorld::ACTIVATE);
		++affected;
	}
	return affected;
}

uint32_t pbHavok2025World::getWorkerThreadIds(int32_t* outTids, uint32_t maxTids) const
{
#ifdef __ANDROID__
	if (!outTids || maxTids == 0) return 0;
	uint32_t written = 0;
	for (const auto& w : mWorkers)
	{
		if (written >= maxTids) break;
		const int32_t tid = w ? w->getTid() : 0;
		if (tid > 0)
			outTids[written++] = tid;
	}
	return written;
#else
	(void)outTids;
	(void)maxTids;
	return 0;
#endif
}

// ---------------------------------------------------------------------------
// C-ABI DLL Exports (isolates Havok 2025 SDK into prebuilt pb_havok2025.dll)
// ---------------------------------------------------------------------------
extern "C" PB_EXPORT pbWorld* PB_CDECL CreatePbHavokWorld(int threadCount)
{
	return new pbHavok2025World(threadCount);
}

extern "C" PB_EXPORT void PB_CDECL DestroyPbHavokWorld(pbWorld* pWorld)
{
	delete pWorld;
}

extern "C" PB_EXPORT void PB_CDECL SetPbHavokConfig(int allowSleep)
{
	pbHavok2025SetAllowSleep(allowSleep);
}

extern "C" PB_EXPORT void PB_CDECL SetPbHavokSolverIterations(int iters)
{
	gHavokSolverIters = std::max(1, std::min(16, iters));
	gHavokSolverExplicit = true;
}

extern "C" PB_EXPORT void PB_CDECL ShutdownPbHavokGlobal(void)
{
	pbHavok2025GlobalShutdown();
}

extern "C" PB_EXPORT uint32_t PB_CDECL GetPbHavokSleepingBodyCount(pbWorld* pWorld)
{
	if (!pWorld) return 0;
	return static_cast<pbHavok2025World*>(pWorld)->getSleepingBodyCount();
}

extern "C" PB_EXPORT uint32_t PB_CDECL ApplyPbHavokExplosion(pbWorld* pWorld, float cx, float cy, float cz, float radius, float strength, float upward)
{
	if (!pWorld) return 0;
	return static_cast<pbHavok2025World*>(pWorld)->applyExplosion(cx, cy, cz, radius, strength, upward);
}

extern "C" PB_EXPORT uint32_t PB_CDECL GetPbHavokWorkerTids(pbWorld* pWorld, int32_t* outTids, uint32_t maxTids)
{
	if (!pWorld) return 0;
	return static_cast<pbHavok2025World*>(pWorld)->getWorkerThreadIds(outTids, maxTids);
}
