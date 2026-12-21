// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/PhysicsUpdateContext.h>
#include <Jolt/Physics/PhysicsStepListener.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseBruteForce.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseQuadTree.h>
#include <Jolt/Physics/Collision/CollisionDispatch.h>
#include <Jolt/Physics/Collision/AABoxCast.h>
#include <Jolt/Physics/Collision/ShapeCast.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideConvexVsTriangles.h>
#include <Jolt/Physics/Collision/ManifoldBetweenTwoFaces.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexShape.h>
#include <Jolt/Physics/Collision/Shape/DecoratedShape.h>
#include <Jolt/Physics/Collision/SimShapeFilterWrapper.h>
#include <Jolt/Physics/Collision/InternalEdgeRemovingCollector.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Physics/Constraints/CalculateSolverSteps.h>
#include <Jolt/Physics/Constraints/ConstraintPart/AxisConstraintPart.h>
#include <Jolt/Physics/DeterminismLog.h>
#include <Jolt/Physics/SoftBody/SoftBodyMotionProperties.h>
#include <Jolt/Physics/SoftBody/SoftBodyShape.h>
#include <Jolt/Physics/SoftBody/SoftBodyContactListener.h>
#include <Jolt/Geometry/RayAABox.h>
#include <Jolt/Geometry/ClosestPoint.h>
#include <Jolt/Core/JobSystem.h>
#include <Jolt/Core/JobSystemSingleThreaded.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/QuickSort.h>
#include <Jolt/Core/ScopeExit.h>
#ifdef JPH_DEBUG_RENDERER
	#include <Jolt/Renderer/DebugRenderer.h>
#endif // JPH_DEBUG_RENDERER

JPH_NAMESPACE_BEGIN

#ifdef JPH_DEBUG_RENDERER
bool PhysicsSystem::sDrawMotionQualityLinearCast = false;
#endif // JPH_DEBUG_RENDERER

//#define BROAD_PHASE BroadPhaseBruteForce
#define BROAD_PHASE BroadPhaseQuadTree

static const Color cColorUpdateBroadPhaseFinalize = Color::sGetDistinctColor(1);
static const Color cColorUpdateBroadPhasePrepare = Color::sGetDistinctColor(2);
static const Color cColorFindCollisions = Color::sGetDistinctColor(3);
static const Color cColorApplyGravity = Color::sGetDistinctColor(4);
static const Color cColorSetupVelocityConstraints = Color::sGetDistinctColor(5);
static const Color cColorBuildIslandsFromConstraints = Color::sGetDistinctColor(6);
static const Color cColorDetermineActiveConstraints = Color::sGetDistinctColor(7);
static const Color cColorFinalizeIslands = Color::sGetDistinctColor(8);
static const Color cColorContactRemovedCallbacks = Color::sGetDistinctColor(9);
static const Color cColorBodySetIslandIndex = Color::sGetDistinctColor(10);
static const Color cColorStartNextStep = Color::sGetDistinctColor(11);
static const Color cColorSolveVelocityConstraints = Color::sGetDistinctColor(12);
static const Color cColorPreIntegrateVelocity = Color::sGetDistinctColor(13);
static const Color cColorIntegrateVelocity = Color::sGetDistinctColor(14);
static const Color cColorPostIntegrateVelocity = Color::sGetDistinctColor(15);
static const Color cColorResolveCCDContacts = Color::sGetDistinctColor(16);
static const Color cColorSolvePositionConstraints = Color::sGetDistinctColor(17);
static const Color cColorFindCCDContacts = Color::sGetDistinctColor(18);
static const Color cColorStepListeners = Color::sGetDistinctColor(19);
static const Color cColorSoftBodyPrepare = Color::sGetDistinctColor(20);
static const Color cColorSoftBodyCollide = Color::sGetDistinctColor(21);
static const Color cColorSoftBodySimulate = Color::sGetDistinctColor(22);
static const Color cColorSoftBodyFinalize = Color::sGetDistinctColor(23);

PhysicsSystem::~PhysicsSystem()
{
	delete mMobileInlineJobSystem;
	mMobileInlineJobSystem = nullptr;
	// Remove broadphase
	delete mBroadPhase;
}

void PhysicsSystem::Init(uint inMaxBodies, uint inNumBodyMutexes, uint inMaxBodyPairs, uint inMaxContactConstraints, const BroadPhaseLayerInterface &inBroadPhaseLayerInterface, const ObjectVsBroadPhaseLayerFilter &inObjectVsBroadPhaseLayerFilter, const ObjectLayerPairFilter &inObjectLayerPairFilter)
{
	// Clamp max bodies
	uint max_bodies = min(inMaxBodies, cMaxBodiesLimit);
	JPH_ASSERT(max_bodies == inMaxBodies, "Cannot support this many bodies!");

	mObjectVsBroadPhaseLayerFilter = &inObjectVsBroadPhaseLayerFilter;
	mObjectLayerPairFilter = &inObjectLayerPairFilter;

	// Initialize body manager
	mBodyManager.Init(max_bodies, inNumBodyMutexes, inBroadPhaseLayerInterface);

	// Create broadphase
	mBroadPhase = new BROAD_PHASE();
	mBroadPhase->Init(&mBodyManager, inBroadPhaseLayerInterface);

	// Init contact constraint manager
	mContactManager.Init(inMaxBodyPairs, inMaxContactConstraints);

	// Init islands builder
	mIslandBuilder.Init(max_bodies);

	// Initialize body interface
	mBodyInterfaceLocking.Init(mBodyLockInterfaceLocking, mBodyManager, *mBroadPhase);
	mBodyInterfaceNoLock.Init(mBodyLockInterfaceNoLock, mBodyManager, *mBroadPhase);

	// Initialize narrow phase query
	mNarrowPhaseQueryLocking.Init(mBodyLockInterfaceLocking, *mBroadPhase);
	mNarrowPhaseQueryNoLock.Init(mBodyLockInterfaceNoLock, *mBroadPhase);
}

void PhysicsSystem::OptimizeBroadPhase()
{
	mBroadPhase->Optimize();
}

void PhysicsSystem::AddStepListener(PhysicsStepListener *inListener)
{
	lock_guard lock(mStepListenersMutex);

	JPH_ASSERT(std::find(mStepListeners.begin(), mStepListeners.end(), inListener) == mStepListeners.end());
	mStepListeners.push_back(inListener);
}

void PhysicsSystem::RemoveStepListener(PhysicsStepListener *inListener)
{
	lock_guard lock(mStepListenersMutex);

	StepListeners::iterator i = std::find(mStepListeners.begin(), mStepListeners.end(), inListener);
	JPH_ASSERT(i != mStepListeners.end());
	*i = mStepListeners.back();
	mStepListeners.pop_back();
}

#ifdef JPH_TRACK_SIMULATION_STATS
void PhysicsSystem::GatherIslandStats()
{
	JPH_PROFILE_FUNCTION();

	for (uint32 island_idx = 0; island_idx < mIslandBuilder.GetNumIslands(); ++island_idx)
	{
		BodyID *bodies_begin, *bodies_end;
		mIslandBuilder.GetBodiesInIsland(island_idx, bodies_begin, bodies_end);
		uint64 num_bodies = bodies_end - bodies_begin;

		// Calculate the number of dynamic bodies
		uint64 num_dynamic_bodies = 0;
		for (BodyID *body_id = bodies_begin; body_id < bodies_end; ++body_id)
			if (mBodyManager.GetBody(*body_id).GetMotionType() == EMotionType::Dynamic)
				++num_dynamic_bodies;
		num_dynamic_bodies = max<uint64>(num_dynamic_bodies, 1); // Ensure we don't divide by zero

		// Equally distribute the stats over all bodies
		const IslandBuilder::IslandStats &stats = mIslandBuilder.GetIslandStats(island_idx);
		uint64 num_velocity_ticks = stats.mVelocityConstraintTicks / num_dynamic_bodies;
		uint64 num_position_ticks = stats.mPositionConstraintTicks / num_dynamic_bodies;
		uint64 num_update_bounds_ticks = stats.mUpdateBoundsTicks / num_bodies;

		for (BodyID *body_id = bodies_begin; body_id < bodies_end; ++body_id)
		{
			Body &body = mBodyManager.GetBody(*body_id);
			MotionProperties::SimulationStats &out_stats = body.GetMotionProperties()->GetSimulationStats();
			out_stats.mNumVelocitySteps = stats.mNumVelocitySteps;
			out_stats.mNumPositionSteps = stats.mNumPositionSteps;
			if (body.GetMotionType() == EMotionType::Dynamic)
			{
				out_stats.mVelocityConstraintTicks += num_velocity_ticks; // In case of multiple collision steps we accumulate
				out_stats.mPositionConstraintTicks += num_position_ticks;
			}
			out_stats.mUpdateBoundsTicks += num_update_bounds_ticks;
			out_stats.mIsLargeIsland = stats.mIsLargeIsland;
		}
	}
}
#endif // JPH_TRACK_SIMULATION_STATS

EPhysicsUpdateError PhysicsSystem::Update(float inDeltaTime, int inCollisionSteps, TempAllocator *inTempAllocator, JobSystem *inJobSystem)
{
	JPH_PROFILE_FUNCTION();

	JPH_DET_LOG("PhysicsSystem::Update: dt: " << inDeltaTime << " steps: " << inCollisionSteps);

	JPH_ASSERT(inCollisionSteps > 0);
	JPH_ASSERT(inDeltaTime >= 0.0f);

	// Sync point for the broadphase. This will allow it to do clean up operations without having any mutexes locked yet.
	const bool pf_prof = g_playforge_jolt_profile.load(std::memory_order_relaxed);
	if (pf_prof) {
		g_playforge_last_step_profile = PlayForgeStepProfile {};
		g_playforge_find_breakdown.Reset();
		g_playforge_last_step_profile.t_start_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
	}
	mBroadPhase->FrameSync();

	// If there are no active bodies (and no step listener to wake them up) or there's no time delta
	uint32 num_active_rigid_bodies = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
	uint32 num_active_soft_bodies = mBodyManager.GetNumActiveBodies(EBodyType::SoftBody);
	if ((num_active_rigid_bodies == 0 && num_active_soft_bodies == 0 && mStepListeners.empty()) || inDeltaTime <= 0.0f)
	{
		mBodyManager.LockAllBodies();

		// Update broadphase
		mBroadPhase->LockModifications();
		BroadPhase::UpdateState update_state = mBroadPhase->UpdatePrepare();
		mBroadPhase->UpdateFinalize(update_state);
		mBroadPhase->UnlockModifications();

		// If time has passed, call contact removal callbacks from contacts that existed in the previous update
		if (inDeltaTime > 0.0f)
			mContactManager.FinalizeContactCacheAndCallContactPointRemovedCallbacks(0, 0);

		mPreviousStepNumBodyPairs = 0;
		mPreviousStepNumManifolds = 0;
		mPreviousStepNumIslands = 0;
		mBodyManager.UnlockAllBodies();
		return EPhysicsUpdateError::None;
	}

#ifdef JPH_TRACK_SIMULATION_STATS
	// Reset accumulated stats on the active bodies
	mBodyManager.ResetSimulationStats();
#endif

	// Calculate ratio between current and previous frame delta time to scale initial constraint forces
	float step_delta_time = inDeltaTime / inCollisionSteps;
	float warm_start_impulse_ratio = mPhysicsSettings.mConstraintWarmStart && mPreviousStepDeltaTime > 0.0f? step_delta_time / mPreviousStepDeltaTime : 0.0f;
	mPreviousStepDeltaTime = step_delta_time;

	// PlayForge v7-15: Workload-aware inline & concurrency cap incorporating previous-step body pairs.
	// Unblocks dense medium-body-count scenes (#68 128 compounds/568 pairs -> 8T, #43/#46/#47 1024 hulls -> 16T)
	// while keeping small scenes inline and 2-island stacks (#25/#31) free from 16T splitter over-contention.
	const uint32 pf_total_work = num_active_rigid_bodies + mConstraintManager.GetNumConstraints();
	const uint32 pf_work_score = max(pf_total_work, mPreviousStepNumBodyPairs);
#ifdef JPH_PLATFORM_ANDROID
	const bool pf_android_spin_on = (g_playforge_approx_flags.load(std::memory_order_relaxed) & 32) != 0;
	const uint32 cPlayForgeInlineBodyLimit = pf_android_spin_on ? 96u : 180u;
	const uint32 cPlayForgeInlinePairLimit = pf_android_spin_on ? 320u : 640u;
#else
	constexpr uint32 cPlayForgeInlineBodyLimit = 128u;
	constexpr uint32 cPlayForgeInlinePairLimit = 256u;
#endif
	if (inJobSystem->GetMaxConcurrency() > 1
		&& num_active_rigid_bodies < cPlayForgeInlineBodyLimit
		&& mPreviousStepNumBodyPairs < cPlayForgeInlinePairLimit
		&& num_active_soft_bodies == 0u
		&& mConstraintManager.GetNumConstraints() < 64u
		&& mStepListeners.empty())
	{
		if (mMobileInlineJobSystem == nullptr)
			mMobileInlineJobSystem = new JobSystemSingleThreaded(cMaxPhysicsJobs);
		inJobSystem = mMobileInlineJobSystem;
	}

	// Create the context used for passing information between jobs
	PhysicsUpdateContext context(*inTempAllocator);
	context.mPhysicsSystem = this;
	context.mJobSystem = inJobSystem;
	if (num_active_soft_bodies == 0u && mStepListeners.empty())
	{
		// PlayForge v7-50: Island-aware concurrency scaling — many independent small/medium islands (#36..#39, #24)
		// have zero LargeIslandSplitter contention and scale cleanly across threads, while 1..2 island stacks (#25/#31) stay capped.
		if (mPreviousStepNumIslands >= 16u && pf_work_score >= 384u)
		{
			// Uncapped (up to hardware threads) for 16+ independent islands
		}
		else if (mPreviousStepNumIslands >= 8u && pf_work_score >= 224u)
		{
			context.mMaxConcurrencyCap = min<int>(inJobSystem->GetMaxConcurrency(), max<int>(8, int(mPreviousStepNumIslands)));
		}
		else if (pf_work_score < 192u)
			context.mMaxConcurrencyCap = 2;
		else if (pf_work_score < 448u)
			context.mMaxConcurrencyCap = 4;
		else if (pf_total_work < 1000u && mPreviousStepNumBodyPairs < 2400u)
			context.mMaxConcurrencyCap = 8;
	}
	context.mBarrier = inJobSystem->CreateBarrier();
	context.mIslandBuilder = &mIslandBuilder;
	context.mStepDeltaTime = step_delta_time;
	context.mWarmStartImpulseRatio = warm_start_impulse_ratio;
	context.mSteps.resize(inCollisionSteps);

	// Allocate space for body pairs
	JPH_ASSERT(context.mBodyPairs == nullptr);
	context.mBodyPairs = static_cast<BodyPair *>(inTempAllocator->Allocate(sizeof(BodyPair) * mPhysicsSettings.mMaxInFlightBodyPairs));

	// Lock all bodies for write so that we can freely touch them
	mStepListenersMutex.lock();
	mBodyManager.LockAllBodies();
	mBroadPhase->LockModifications();

	// Get max number of concurrent jobs
	int max_concurrency = context.GetMaxConcurrency();

	// Calculate how many step listener jobs we spawn
	int num_step_listener_jobs = mStepListeners.empty()? 0 : max(1, min((int)mStepListeners.size() / mPhysicsSettings.mStepListenersBatchSize / mPhysicsSettings.mStepListenerBatchesPerJob, max_concurrency));

	// Number of gravity jobs depends on the amount of active bodies.
	// Launch max 1 job per batch of active bodies
	// Leave 1 thread for update broadphase prepare and 1 for determine active constraints
	int num_apply_gravity_jobs = max(1, min(((int)num_active_rigid_bodies + cApplyGravityBatchSize - 1) / cApplyGravityBatchSize, max_concurrency - 2));

	// Number of determine active constraints jobs to run depends on number of constraints.
	// Leave 1 thread for update broadphase prepare and 1 for apply gravity
	int num_determine_active_constraints_jobs = max(1, min(((int)mConstraintManager.GetNumConstraints() + cDetermineActiveConstraintsBatchSize - 1) / cDetermineActiveConstraintsBatchSize, max_concurrency - 2));

	// Number of setup velocity constraints jobs to run depends on number of constraints.
	int num_setup_velocity_constraints_jobs = max(1, min(((int)mConstraintManager.GetNumConstraints() + cSetupVelocityConstraintsBatchSize - 1) / cSetupVelocityConstraintsBatchSize, max_concurrency));

	// Number of find collisions jobs to run depends on number of active bodies.
	// Note that when we have more than 1 thread, we always spawn at least 2 find collisions jobs so that the first job can wait for build islands from constraints
	// (which may activate additional bodies that need to be processed) while the second job can start processing collision work.
	int num_find_collisions_jobs = max(max_concurrency == 1? 1 : 2, min(((int)num_active_rigid_bodies + cActiveBodiesBatchSize - 1) / cActiveBodiesBatchSize, max_concurrency));

	// Number of integrate velocity jobs depends on number of active bodies.
	int num_integrate_velocity_jobs = max(1, min(((int)num_active_rigid_bodies + cIntegrateVelocityBatchSize - 1) / cIntegrateVelocityBatchSize, max_concurrency));

	{
		JPH_PROFILE("Build Jobs");

		// Iterate over collision steps
		for (int step_idx = 0; step_idx < inCollisionSteps; ++step_idx)
		{
			bool is_first_step = step_idx == 0;
			bool is_last_step = step_idx == inCollisionSteps - 1;

			PhysicsUpdateContext::Step &step = context.mSteps[step_idx];
			step.mContext = &context;
			step.mIsFirst = is_first_step;
			step.mIsLast = is_last_step;

			// Create job to do broadphase finalization
			// This job must finish before integrating velocities. Until then the positions will not be updated neither will bodies be added / removed.
			step.mUpdateBroadphaseFinalize = inJobSystem->CreateJob("UpdateBroadPhaseFinalize", cColorUpdateBroadPhaseFinalize, [&context, &step]()
				{
					// Validate that all find collision jobs have stopped
					JPH_ASSERT(step.mActiveFindCollisionJobs.load(memory_order_relaxed) == 0);

					// Finalize the broadphase update
					context.mPhysicsSystem->mBroadPhase->UpdateFinalize(step.mBroadPhaseUpdateState);

					// Signal that it is done
					step.mPreIntegrateVelocity.RemoveDependency();
				}, num_find_collisions_jobs + 2); // depends on: find collisions, broadphase prepare update, finish building jobs

			// The immediate jobs below are only immediate for the first step, the all finished job will kick them for the next step
			int previous_step_dependency_count = is_first_step? 0 : 1;

			// Start job immediately: Start the prepare broadphase
			// Must be done under body lock protection since the order is body locks then broadphase mutex
			// If this is turned around the RemoveBody call will hang since it locks in that order
			step.mBroadPhasePrepare = inJobSystem->CreateJob("UpdateBroadPhasePrepare", cColorUpdateBroadPhasePrepare, [&context, &step]()
				{
					// Prepare the broadphase update
					step.mBroadPhaseUpdateState = context.mPhysicsSystem->mBroadPhase->UpdatePrepare();

					// Now the finalize can run (if other dependencies are met too)
					step.mUpdateBroadphaseFinalize.RemoveDependency();
				}, previous_step_dependency_count);

			// This job will find all collisions
			step.mBodyPairQueues.resize(max_concurrency);
			step.mMaxBodyPairsPerQueue = mPhysicsSettings.mMaxInFlightBodyPairs / max_concurrency;
			step.mActiveFindCollisionJobs.store(~PhysicsUpdateContext::JobMask(0) >> (sizeof(PhysicsUpdateContext::JobMask) * 8 - num_find_collisions_jobs), memory_order_release);
			step.mFindCollisions.resize(num_find_collisions_jobs);
			for (int i = 0; i < num_find_collisions_jobs; ++i)
			{
				// Build islands from constraints may activate additional bodies, so the first job will wait for this to finish in order to not miss any active bodies
				int num_dep_build_islands_from_constraints = i == 0? 1 : 0;
				step.mFindCollisions[i] = inJobSystem->CreateJob("FindCollisions", cColorFindCollisions, [&step, i]()
					{
						step.mContext->mPhysicsSystem->JobFindCollisions(&step, i);
					}, num_apply_gravity_jobs + num_determine_active_constraints_jobs + 1 + num_dep_build_islands_from_constraints); // depends on: apply gravity, determine active constraints, finish building jobs, build islands from constraints
			}

			if (is_first_step)
			{
			#ifdef JPH_ENABLE_ASSERTS
				// Don't allow write operations to the active bodies list
				mBodyManager.SetActiveBodiesLocked(true);
			#endif

				// Store the number of active bodies at the start of the step
				step.mNumActiveBodiesAtStepStart = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);

				// Stage 9B-1: Prepare fast 3D QuadTree all-active-dynamic query metadata (zero overhead, 50% fewer Body* chases)
				if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 8) != 0
					&& num_step_listener_jobs == 0
					&& mBodyManager.GetNumActiveBodies(EBodyType::SoftBody) == 0
					&& step.mNumActiveBodiesAtStepStart >= 64u)
				{
					mBroadPhase->PrepareActiveSap(mBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody), step.mNumActiveBodiesAtStepStart, *mObjectVsBroadPhaseLayerFilter, *mObjectLayerPairFilter);
				}
				else
				{
					mBroadPhase->PrepareActiveSap(nullptr, 0u, *mObjectVsBroadPhaseLayerFilter, *mObjectLayerPairFilter);
				}

				// Lock all constraints
				mConstraintManager.LockAllConstraints();

				// Allocate memory for storing the active constraints
				JPH_ASSERT(context.mActiveConstraints == nullptr);
				context.mActiveConstraints = static_cast<Constraint **>(inTempAllocator->Allocate(mConstraintManager.GetNumConstraints() * sizeof(Constraint *)));

				// PlayForge v7-30: Clear/compact stale contact cache & CachedIsoGeom pool when world transitioned through empty or had bulk body destruction
				{
					bool reached_empty = false;
					const uint32 destroyed_cnt = mBodyManager.ConsumeDestroyedBodiesInfo(reached_empty);
					if (reached_empty)
						mContactManager.OnWorldEmptied();
					else if (destroyed_cnt >= 64u)
						mContactManager.NotifyBulkBodiesDestroyed();
				}

				// Prepare contact buffer
				mContactManager.PrepareConstraintBuffer(&context, mBodyManager.GetNumActiveCCDBodies() > 0, mBodyManager.GetBodyIndexSpan());

				// PlayForge v7-30: Pre-arm L1-hot SolverBodyVel population inside JobApplyGravity on pure-contact scenes
				if (mConstraintManager.GetNumConstraints() == 0 && num_step_listener_jobs == 0)
					mContactManager.BeginGravitySolverBodyPrep(step.mNumActiveBodiesAtStepStart);

				// PlayForge v7-30: Incremental pose-static BroadPhase + zero-hash direct contact replay (O(1) arming; moving-body partition runs 16-threaded inside JobApplyGravity!)
				{
					const uint64 cur_bp_epoch = mBroadPhase->GetStructureEpoch();
					const bool cur_mesh_flag = mContactManager.HasMeshContact();
					const bool can_incr_bp = (inCollisionSteps == 1)
						&& (num_step_listener_jobs == 0)
						&& (mBodyManager.GetNumActiveBodies(EBodyType::SoftBody) == 0)
						&& (mBodyManager.GetNumActiveCCDBodies() == 0)
						&& (step.mNumActiveBodiesAtStepStart >= 512u)
						&& (mPrevStepStillCount >= (step.mNumActiveBodiesAtStepStart >> 3))
						&& mContactManager.HasValidPersistentContacts()
						&& !mContactManager.HasContactListener()
						&& !mContactManager.HasCustomCombineCallback()
						&& (cur_bp_epoch != 0u && cur_bp_epoch == mPrevBPStaticEpoch)
						&& (mPrevBPActiveCount == step.mNumActiveBodiesAtStepStart)
						&& (mPrevBPDeltaTime == context.mStepDeltaTime)
						&& (mPrevBPSpecDist == mPhysicsSettings.mSpeculativeContactDistance)
						&& (mPrevBPMeshFlag == cur_mesh_flag);
					step.mUseIncrementalBP = can_incr_bp;
					step.mNumMovingBodies.store(0u, memory_order_relaxed);
					step.mReplayCount = can_incr_bp ? mContactManager.GetPrevPersistentContactCount() : 0u;
					step.mReplayReadIdx.store(0u, memory_order_relaxed);
					step.mStillBodyCount.store(0u, memory_order_relaxed);
					if (can_incr_bp && mMovingActiveBodies.size() < step.mNumActiveBodiesAtStepStart)
						mMovingActiveBodies.resize(step.mNumActiveBodiesAtStepStart);
					mBroadPhase->SetIncrementalMovingMode(step.mUseIncrementalBP);
					mPrevBPStaticEpoch = cur_bp_epoch;
					mPrevBPActiveCount = step.mNumActiveBodiesAtStepStart;
					mPrevBPDeltaTime = context.mStepDeltaTime;
					mPrevBPSpecDist = mPhysicsSettings.mSpeculativeContactDistance;
					mPrevBPMeshFlag = cur_mesh_flag;
				}

				// Setup island builder
				mIslandBuilder.PrepareContactConstraints(mContactManager.GetStepMaxConstraints(), context.mTempAllocator);
			}

			// This job applies gravity to all active bodies
			step.mApplyGravity.resize(num_apply_gravity_jobs);
			for (int i = 0; i < num_apply_gravity_jobs; ++i)
				step.mApplyGravity[i] = inJobSystem->CreateJob("ApplyGravity", cColorApplyGravity, [&context, &step]()
					{
						context.mPhysicsSystem->JobApplyGravity(&context, &step);

						JobHandle::sRemoveDependencies(step.mFindCollisions);
					}, num_step_listener_jobs > 0? num_step_listener_jobs : previous_step_dependency_count); // depends on: step listeners (or previous step if no step listeners)

			// This job will setup velocity constraints for non-collision constraints
			step.mSetupVelocityConstraints.resize(num_setup_velocity_constraints_jobs);
			for (int i = 0; i < num_setup_velocity_constraints_jobs; ++i)
				step.mSetupVelocityConstraints[i] = inJobSystem->CreateJob("SetupVelocityConstraints", cColorSetupVelocityConstraints, [&context, &step]()
					{
						context.mPhysicsSystem->JobSetupVelocityConstraints(context.mStepDeltaTime, &step);

						JobHandle::sRemoveDependencies(step.mSolveVelocityConstraints);
					}, num_determine_active_constraints_jobs + 1); // depends on: determine active constraints, finish building jobs

			// This job will build islands from constraints
			step.mBuildIslandsFromConstraints = inJobSystem->CreateJob("BuildIslandsFromConstraints", cColorBuildIslandsFromConstraints, [&context, &step]()
				{
					context.mPhysicsSystem->JobBuildIslandsFromConstraints(&context, &step);

					step.mFindCollisions[0].RemoveDependency(); // The first collisions job cannot start running until we've finished building islands and activated all bodies
					step.mFinalizeIslands.RemoveDependency();
				}, num_determine_active_constraints_jobs + 1); // depends on: determine active constraints, finish building jobs

			// This job determines active constraints
			step.mDetermineActiveConstraints.resize(num_determine_active_constraints_jobs);
			for (int i = 0; i < num_determine_active_constraints_jobs; ++i)
				step.mDetermineActiveConstraints[i] = inJobSystem->CreateJob("DetermineActiveConstraints", cColorDetermineActiveConstraints, [&context, &step]()
					{
						context.mPhysicsSystem->JobDetermineActiveConstraints(&step);

						step.mBuildIslandsFromConstraints.RemoveDependency();

						// Kick these jobs last as they will use up all CPU cores leaving no space for the previous job, we prefer setup velocity constraints to finish first so we kick it first
						JobHandle::sRemoveDependencies(step.mSetupVelocityConstraints);
						JobHandle::sRemoveDependencies(step.mFindCollisions);
					}, num_step_listener_jobs > 0? num_step_listener_jobs : previous_step_dependency_count); // depends on: step listeners (or previous step if no step listeners)

			// This job calls the step listeners
			step.mStepListeners.resize(num_step_listener_jobs);
			for (int i = 0; i < num_step_listener_jobs; ++i)
				step.mStepListeners[i] = inJobSystem->CreateJob("StepListeners", cColorStepListeners, [&context, &step]()
					{
						// Call the step listeners
						context.mPhysicsSystem->JobStepListeners(&step);

						// Kick apply gravity and determine active constraint jobs
						JobHandle::sRemoveDependencies(step.mApplyGravity);
						JobHandle::sRemoveDependencies(step.mDetermineActiveConstraints);
					}, previous_step_dependency_count);

			// Unblock the previous step
			if (!is_first_step)
				context.mSteps[step_idx - 1].mStartNextStep.RemoveDependency();

			// This job will finalize the simulation islands
			step.mFinalizeIslands = inJobSystem->CreateJob("FinalizeIslands", cColorFinalizeIslands, [&context, &step]()
				{
					// Validate that all find collision jobs have stopped
					JPH_ASSERT(step.mActiveFindCollisionJobs.load(memory_order_relaxed) == 0);

					context.mPhysicsSystem->JobFinalizeIslands(&context, &step);

					JobHandle::sRemoveDependencies(step.mSolveVelocityConstraints);
#if defined(JPH_DEBUG_RENDERER) || defined(JPH_TRACK_SIMULATION_STATS)
					step.mBodySetIslandIndex.RemoveDependency();
#endif
				}, num_find_collisions_jobs + 2); // depends on: find collisions, build islands from constraints, finish building jobs

			// Unblock previous job
			// Note: technically we could release find collisions here but we don't want to because that could make them run before 'setup velocity constraints' which means that job won't have a thread left
			step.mBuildIslandsFromConstraints.RemoveDependency();

			// This job will call the contact removed callbacks
			step.mContactRemovedCallbacks = inJobSystem->CreateJob("ContactRemovedCallbacks", cColorContactRemovedCallbacks, [&context, &step]()
				{
					context.mPhysicsSystem->JobContactRemovedCallbacks(&step);

					if (step.mStartNextStep.IsValid())
						step.mStartNextStep.RemoveDependency();
				}, 1); // depends on the find ccd contacts

#if defined(JPH_DEBUG_RENDERER) || defined(JPH_TRACK_SIMULATION_STATS)
			// This job will set the island index on each body (only used for debug drawing / simulation stats)
			step.mBodySetIslandIndex = inJobSystem->CreateJob("BodySetIslandIndex", cColorBodySetIslandIndex, [&context, &step]()
				{
					context.mPhysicsSystem->JobBodySetIslandIndex();

					JobHandle::sRemoveDependencies(step.mSolvePositionConstraints);
				}, 2); // depends on: finalize islands, finish building jobs
#endif

			// Job to start the next collision step
			if (!is_last_step)
			{
				PhysicsUpdateContext::Step *next_step = &context.mSteps[step_idx + 1];
				step.mStartNextStep = inJobSystem->CreateJob("StartNextStep", cColorStartNextStep, [this, next_step]()
					{
					#ifdef JPH_DEBUG
						// Validate that the cached bounds are correct
						mBodyManager.ValidateActiveBodyBounds();
					#endif // JPH_DEBUG

					#ifdef JPH_TRACK_SIMULATION_STATS
						// Gather stats from the islands and distribute them over the bodies
						GatherIslandStats();
					#endif

						// Store the number of active bodies at the start of the step
						next_step->mNumActiveBodiesAtStepStart = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);

						// Clear the large island splitter
						TempAllocator *temp_allocator = next_step->mContext->mTempAllocator;
						mLargeIslandSplitter.Reset(temp_allocator);

						// Clear the island builder
						mIslandBuilder.ResetIslands(temp_allocator);

						// Setup island builder
						mIslandBuilder.PrepareContactConstraints(mContactManager.GetStepMaxConstraints(), temp_allocator);

						// Restart the contact manager
						mContactManager.RecycleConstraintBuffer();
						if (mConstraintManager.GetNumConstraints() == 0 && next_step->mStepListeners.empty())
							mContactManager.BeginGravitySolverBodyPrep(next_step->mNumActiveBodiesAtStepStart);

						// Kick the jobs of the next step (in the same order as the first step)
						next_step->mBroadPhasePrepare.RemoveDependency();
						if (next_step->mStepListeners.empty())
						{
							// Kick the gravity and active constraints jobs immediately
							JobHandle::sRemoveDependencies(next_step->mApplyGravity);
							JobHandle::sRemoveDependencies(next_step->mDetermineActiveConstraints);
						}
						else
						{
							// Kick the step listeners job first
							JobHandle::sRemoveDependencies(next_step->mStepListeners);
						}
					}, 3); // depends on: update soft bodies, contact removed callbacks, finish building the previous step
			}

			// This job will solve the velocity constraints
			step.mSolveVelocityConstraints.resize(max_concurrency);
			for (int i = 0; i < max_concurrency; ++i)
				step.mSolveVelocityConstraints[i] = inJobSystem->CreateJob("SolveVelocityConstraints", cColorSolveVelocityConstraints, [&context, &step]()
					{
						context.mPhysicsSystem->JobSolveVelocityConstraints(&context, &step);

						step.mPreIntegrateVelocity.RemoveDependency();
					}, num_setup_velocity_constraints_jobs + 2); // depends on: finalize islands, setup velocity constraints, finish building jobs.

			// We prefer setup velocity constraints to finish first so we kick it first
			JobHandle::sRemoveDependencies(step.mSetupVelocityConstraints);
			JobHandle::sRemoveDependencies(step.mFindCollisions);

			// Finalize islands is a dependency on find collisions so it can go last
			step.mFinalizeIslands.RemoveDependency();

			// This job will prepare the position update of all active bodies
			step.mPreIntegrateVelocity = inJobSystem->CreateJob("PreIntegrateVelocity", cColorPreIntegrateVelocity, [&context, &step]()
				{
					if (g_playforge_jolt_profile.load(std::memory_order_relaxed))
						g_playforge_last_step_profile.t_vel_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
					context.mPhysicsSystem->JobPreIntegrateVelocity(&context, &step);

					JobHandle::sRemoveDependencies(step.mIntegrateVelocity);
				}, 2 + max_concurrency); // depends on: broadphase update finalize, solve velocity constraints, finish building jobs.

			// Unblock previous jobs
			step.mUpdateBroadphaseFinalize.RemoveDependency();
			JobHandle::sRemoveDependencies(step.mSolveVelocityConstraints);

			// This job will update the positions of all active bodies
			step.mIntegrateVelocity.resize(num_integrate_velocity_jobs);
			for (int i = 0; i < num_integrate_velocity_jobs; ++i)
				step.mIntegrateVelocity[i] = inJobSystem->CreateJob("IntegrateVelocity", cColorIntegrateVelocity, [&context, &step]()
					{
						context.mPhysicsSystem->JobIntegrateVelocity(&context, &step);

						step.mPostIntegrateVelocity.RemoveDependency();
					}, 2); // depends on: pre integrate velocity, finish building jobs.

			// Unblock previous job
			step.mPreIntegrateVelocity.RemoveDependency();

			// This job will finish the position update of all active bodies
			step.mPostIntegrateVelocity = inJobSystem->CreateJob("PostIntegrateVelocity", cColorPostIntegrateVelocity, [&context, &step]()
				{
					context.mPhysicsSystem->JobPostIntegrateVelocity(&context, &step);

					step.mResolveCCDContacts.RemoveDependency();
				}, num_integrate_velocity_jobs + 1); // depends on: integrate velocity, finish building jobs

			// Unblock previous jobs
			JobHandle::sRemoveDependencies(step.mIntegrateVelocity);

			// This job will update the positions and velocities for all bodies that need continuous collision detection
			step.mResolveCCDContacts = inJobSystem->CreateJob("ResolveCCDContacts", cColorResolveCCDContacts, [&context, &step]()
				{
					if (g_playforge_jolt_profile.load(std::memory_order_relaxed))
						g_playforge_last_step_profile.t_int_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
					context.mPhysicsSystem->JobResolveCCDContacts(&context, &step);

					JobHandle::sRemoveDependencies(step.mSolvePositionConstraints);
				}, 2); // depends on: integrate velocities, detect ccd contacts (added dynamically), finish building jobs.

			// Unblock previous job
			step.mPostIntegrateVelocity.RemoveDependency();

			// Fixes up drift in positions and updates the broadphase with new body positions
			step.mSolvePositionConstraints.resize(max_concurrency);
			for (int i = 0; i < max_concurrency; ++i)
				step.mSolvePositionConstraints[i] = inJobSystem->CreateJob("SolvePositionConstraints", cColorSolvePositionConstraints, [&context, &step, i]()
					{
						context.mPhysicsSystem->JobSolvePositionConstraints(&context, &step, i);

						// Kick the next step
						if (step.mSoftBodyPrepare.IsValid())
							step.mSoftBodyPrepare.RemoveDependency();
					},
#if defined(JPH_DEBUG_RENDERER) || defined(JPH_TRACK_SIMULATION_STATS)
					3); // depends on: resolve ccd contacts, body set island index, finish building jobs.
#else
					2); // depends on: resolve ccd contacts, finish building jobs.
#endif

			// Unblock previous jobs.
			step.mResolveCCDContacts.RemoveDependency();
#if defined(JPH_DEBUG_RENDERER) || defined(JPH_TRACK_SIMULATION_STATS)
			step.mBodySetIslandIndex.RemoveDependency();
#endif

			// The soft body prepare job will create other jobs if needed
			step.mSoftBodyPrepare = inJobSystem->CreateJob("SoftBodyPrepare", cColorSoftBodyPrepare, [&context, &step]()
				{
					if (g_playforge_jolt_profile.load(std::memory_order_relaxed))
						g_playforge_last_step_profile.t_pos_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
					context.mPhysicsSystem->JobSoftBodyPrepare(&context, &step);
				}, max_concurrency); // depends on: solve position constraints.

			// Unblock previous jobs
			JobHandle::sRemoveDependencies(step.mSolvePositionConstraints);
		}
	}

	// Build the list of jobs to wait for
	JobSystem::Barrier *barrier = context.mBarrier;
	{
		JPH_PROFILE("Build job barrier");

		StaticArray<JobHandle, cMaxPhysicsJobs> handles;
		for (const PhysicsUpdateContext::Step &step : context.mSteps)
		{
			if (step.mBroadPhasePrepare.IsValid())
				handles.push_back(step.mBroadPhasePrepare);
			for (const JobHandle &h : step.mStepListeners)
				handles.push_back(h);
			for (const JobHandle &h : step.mDetermineActiveConstraints)
				handles.push_back(h);
			for (const JobHandle &h : step.mApplyGravity)
				handles.push_back(h);
			for (const JobHandle &h : step.mFindCollisions)
				handles.push_back(h);
			if (step.mUpdateBroadphaseFinalize.IsValid())
				handles.push_back(step.mUpdateBroadphaseFinalize);
			for (const JobHandle &h : step.mSetupVelocityConstraints)
				handles.push_back(h);
			handles.push_back(step.mBuildIslandsFromConstraints);
			handles.push_back(step.mFinalizeIslands);
#if defined(JPH_DEBUG_RENDERER) || defined(JPH_TRACK_SIMULATION_STATS)
			handles.push_back(step.mBodySetIslandIndex);
#endif
			for (const JobHandle &h : step.mSolveVelocityConstraints)
				handles.push_back(h);
			handles.push_back(step.mPreIntegrateVelocity);
			for (const JobHandle &h : step.mIntegrateVelocity)
				handles.push_back(h);
			handles.push_back(step.mPostIntegrateVelocity);
			handles.push_back(step.mResolveCCDContacts);
			for (const JobHandle &h : step.mSolvePositionConstraints)
				handles.push_back(h);
			handles.push_back(step.mContactRemovedCallbacks);
			if (step.mSoftBodyPrepare.IsValid())
				handles.push_back(step.mSoftBodyPrepare);
			if (step.mStartNextStep.IsValid())
				handles.push_back(step.mStartNextStep);
		}
		barrier->AddJobs(handles.data(), handles.size());
	}

	// Wait until all jobs finish
	// Note we don't just wait for the last job. If we would and another job
	// would be scheduled in between there is the possibility of a deadlock.
	// The other job could try to e.g. add/remove a body which would try to
	// lock a body mutex while this thread has already locked the mutex
	inJobSystem->WaitForJobs(barrier);

	// We're done with the barrier for this update
	inJobSystem->DestroyBarrier(barrier);
	mBroadPhase->SetIncrementalMovingMode(false);

	// PlayForge v7-15 / v7-30 / v7-50: Remember step pair/manifold/island workload and still-body count for next step
	if (!context.mSteps.empty())
	{
		const PhysicsUpdateContext::Step &last_step = context.mSteps.back();
		mPreviousStepNumBodyPairs = max<uint32>(uint32(last_step.mNumBodyPairs.load(memory_order_relaxed)), last_step.mReplayCount);
		mPreviousStepNumManifolds = max<uint32>(uint32(last_step.mNumManifolds.load(memory_order_relaxed)), last_step.mReplayCount);
		mPreviousStepNumIslands = mIslandBuilder.GetNumIslands();
		mPrevStepStillCount = last_step.mStillBodyCount.load(memory_order_relaxed);
	}

#ifdef JPH_DEBUG
	// Validate that the cached bounds are correct
	mBodyManager.ValidateActiveBodyBounds();
#endif // JPH_DEBUG

#ifdef JPH_TRACK_SIMULATION_STATS
	// Gather stats from the islands and distribute them over the bodies
	GatherIslandStats();
#endif

	// Clear the large island splitter
	mLargeIslandSplitter.Reset(inTempAllocator);

	// Clear the island builder
	mIslandBuilder.ResetIslands(inTempAllocator);

	// Clear the contact manager
	mContactManager.FinishConstraintBuffer();

	// Free active constraints
	inTempAllocator->Free(context.mActiveConstraints, mConstraintManager.GetNumConstraints() * sizeof(Constraint *));
	context.mActiveConstraints = nullptr;

	// Free body pairs
	inTempAllocator->Free(context.mBodyPairs, sizeof(BodyPair) * mPhysicsSettings.mMaxInFlightBodyPairs);
	context.mBodyPairs = nullptr;

	// Unlock the broadphase
	mBroadPhase->UnlockModifications();

	// Unlock all constraints
	mConstraintManager.UnlockAllConstraints();

#ifdef JPH_ENABLE_ASSERTS
	// Allow write operations to the active bodies list
	mBodyManager.SetActiveBodiesLocked(false);
#endif

	// Unlock all bodies
	mBodyManager.UnlockAllBodies();

	// Unlock step listeners
	mStepListenersMutex.unlock();

	// Return any errors
	EPhysicsUpdateError errors = static_cast<EPhysicsUpdateError>(context.mErrors.load(memory_order_acquire));
	JPH_ASSERT(errors == EPhysicsUpdateError::None, "An error occurred during the physics update, see EPhysicsUpdateError for more information");
	return errors;
}

void PhysicsSystem::JobStepListeners(PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// Read positions (broadphase updates concurrently so we can't write), read/write velocities
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::Read);

	// Can activate bodies only (we cache the amount of active bodies at the beginning of the step in mNumActiveBodiesAtStepStart so we cannot deactivate here)
	BodyManager::GrantActiveBodiesAccess grant_active(true, false);
#endif

	PhysicsStepListenerContext context;
	context.mDeltaTime = ioStep->mContext->mStepDeltaTime;
	context.mIsFirstStep = ioStep->mIsFirst;
	context.mIsLastStep = ioStep->mIsLast;
	context.mPhysicsSystem = this;

	uint32 batch_size = mPhysicsSettings.mStepListenersBatchSize;
	for (;;)
	{
		// Get the start of a new batch
		uint32 batch = ioStep->mStepListenerReadIdx.fetch_add(batch_size);
		if (batch >= mStepListeners.size())
			break;

		// Call the listeners
		for (uint32 i = batch, i_end = min((uint32)mStepListeners.size(), batch + batch_size); i < i_end; ++i)
			mStepListeners[i]->OnStep(context);
	}
}

void PhysicsSystem::JobDetermineActiveConstraints(PhysicsUpdateContext::Step *ioStep) const
{
#ifdef JPH_ENABLE_ASSERTS
	// No body access
	BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::None);
#endif

	uint32 num_constraints = mConstraintManager.GetNumConstraints();
	uint32 num_active_constraints;
	Constraint **active_constraints = (Constraint **)JPH_STACK_ALLOC(cDetermineActiveConstraintsBatchSize * sizeof(Constraint *));

	for (;;)
	{
		// Atomically fetch a batch of constraints
		uint32 constraint_idx = ioStep->mDetermineActiveConstraintReadIdx.fetch_add(cDetermineActiveConstraintsBatchSize);
		if (constraint_idx >= num_constraints)
			break;

		// Calculate the end of the batch
		uint32 constraint_idx_end = min(num_constraints, constraint_idx + cDetermineActiveConstraintsBatchSize);

		// Store the active constraints at the start of the step (bodies get activated during the step which in turn may activate constraints leading to an inconsistent shapshot)
		mConstraintManager.GetActiveConstraints(constraint_idx, constraint_idx_end, active_constraints, num_active_constraints);

		// Copy the block of active constraints to the global list of active constraints
		if (num_active_constraints > 0)
		{
			uint32 active_constraint_idx = ioStep->mNumActiveConstraints.fetch_add(num_active_constraints);
			memcpy(ioStep->mContext->mActiveConstraints + active_constraint_idx, active_constraints, num_active_constraints * sizeof(Constraint *));
		}
	}
}

void PhysicsSystem::JobApplyGravity(const PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// We update velocities and need the rotation to do so
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::Read);
#endif

	// Get list of active bodies that we had at the start of the physics update.
	// Any body that is activated as part of the simulation step does not receive gravity this frame.
	// Note that bodies may be activated during this job but not deactivated, this means that only elements
	// will be added to the array. Since the array is made to not reallocate, this is a safe operation.
	const BodyID *active_bodies = mBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody);
	uint32 num_active_bodies_at_step_start = ioStep->mNumActiveBodiesAtStepStart;

	// Fetch delta time once outside the loop
	float delta_time = ioContext->mStepDeltaTime;
	const float pre_lin_mul = (mPlayForgePreLinearDamp > 0.0f) ? max(1.0f - mPlayForgePreLinearDamp * delta_time, 0.0f) : 1.0f;
	const float pre_ang_mul = (mPlayForgePreAngularDamp > 0.0f) ? max(1.0f - mPlayForgePreAngularDamp * delta_time, 0.0f) : 1.0f;
	const bool apply_pre_damp = (pre_lin_mul != 1.0f || pre_ang_mul != 1.0f);

	// Update velocities from forces (PlayForge v7-30: cooperatively partition moving active bodies + populate L1-hot SolverBodyVel!)
	const bool collect_moving = ioStep->mUseIncrementalBP;
	const bool fill_sb = mContactManager.IsGravitySolverBodyPrepArmed();
	const Body *const *all_bodies_grav = mBodyManager.GetBodies().data();
	BodyID loc_moving[cApplyGravityBatchSize];
	uint32 loc_sb_iso = 0u, loc_sb_gen = 0u;
	uint8 loc_sb_flags = 0u;
	float loc_min_im = FLT_MAX, loc_max_im = 0.0f;
	for (;;)
	{
		// Atomically fetch a batch of bodies
		uint32 active_body_idx = ioStep->mApplyGravityReadIdx.fetch_add(cApplyGravityBatchSize);
		if (active_body_idx >= num_active_bodies_at_step_start)
			break;

		// Calculate the end of the batch
		uint32 active_body_idx_end = min(num_active_bodies_at_step_start, active_body_idx + cApplyGravityBatchSize);
		uint32 loc_moving_n = 0u;

		// Process the batch
		while (active_body_idx < active_body_idx_end)
		{
			if (active_body_idx + 4u < active_body_idx_end)
			{
				const Body *pf_b = all_bodies_grav[active_bodies[active_body_idx + 4u].GetIndex()];
				PlayForgePrefetch(pf_b);
				PlayForgePrefetch(pf_b->GetMotionPropertiesUnchecked());
			}
			const BodyID bid = active_bodies[active_body_idx];
			Body &body = mBodyManager.GetBody(bid);
			if (collect_moving)
			{
				if (!(body.IsDynamic() && body.IsPoseStaticStep() && !body.IsSensor() && !body.IsCollisionCacheInvalid()))
				{
					body.SetPoseStaticStepInternal(false);
					loc_moving[loc_moving_n++] = bid;
				}
			}
			MotionProperties *mp = body.GetMotionPropertiesUnchecked();
			if (body.IsDynamic())
			{
				const float im = mp->GetInverseMassUnchecked();
				if (im > 0.0f)
				{
					if (im < loc_min_im) loc_min_im = im;
					if (im > loc_max_im) loc_max_im = im;
				}
				if (apply_pre_damp)
				{
					mp->SetLinearVelocity(mp->GetLinearVelocity() * pre_lin_mul);
					mp->SetAngularVelocity(mp->GetAngularVelocity() * pre_ang_mul);
				}
				Quat rotation = body.GetRotation();

				if (body.GetApplyGyroscopicForce())
					mp->ApplyGyroscopicForceInternal(rotation, delta_time);

				mp->ApplyForceTorqueAndDragInternal(rotation, mGravity, delta_time);
			}
			if (fill_sb)
				mContactManager.FillGravitySolverBody(active_body_idx, body, mp, loc_sb_iso, loc_sb_gen, loc_sb_flags);
			active_body_idx++;
		}
		if (loc_moving_n > 0u)
		{
			const uint32 dst = ioStep->mNumMovingBodies.fetch_add(loc_moving_n, memory_order_relaxed);
			memcpy(mMovingActiveBodies.data() + dst, loc_moving, loc_moving_n * sizeof(BodyID));
		}
	}
	if (loc_max_im > 0.0f)
		mContactManager.RecordStepDynamicInvMassRange(loc_min_im, loc_max_im);
	if (fill_sb)
		mContactManager.AccumulateGravitySolverBodyStats(loc_sb_iso, loc_sb_gen, loc_sb_flags);
}

void PhysicsSystem::JobSetupVelocityConstraints(float inDeltaTime, PhysicsUpdateContext::Step *ioStep) const
{
#ifdef JPH_ENABLE_ASSERTS
	// We only read positions
	BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::Read);
#endif

	uint32 num_constraints = ioStep->mNumActiveConstraints;

	for (;;)
	{
		// Atomically fetch a batch of constraints
		uint32 constraint_idx = ioStep->mSetupVelocityConstraintsReadIdx.fetch_add(cSetupVelocityConstraintsBatchSize);
		if (constraint_idx >= num_constraints)
			break;

		ConstraintManager::sSetupVelocityConstraints(ioStep->mContext->mActiveConstraints + constraint_idx, min<uint32>(cSetupVelocityConstraintsBatchSize, num_constraints - constraint_idx), inDeltaTime);
	}
}

void PhysicsSystem::JobBuildIslandsFromConstraints(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// We read constraints and positions
	BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::Read);

	// Can only activate bodies
	BodyManager::GrantActiveBodiesAccess grant_active(true, false);
#endif

	// Prepare the island builder
	mIslandBuilder.PrepareNonContactConstraints(ioStep->mNumActiveConstraints, ioContext->mTempAllocator);

	// Build the islands
	ConstraintManager::sBuildIslands(ioStep->mContext->mActiveConstraints, ioStep->mNumActiveConstraints, mIslandBuilder, mBodyManager);
}

void PhysicsSystem::TrySpawnJobFindCollisions(PhysicsUpdateContext::Step *ioStep) const
{
	// Get how many jobs we can spawn and check if we can spawn more
	uint max_jobs = ioStep->mBodyPairQueues.size();
	if (CountBits(ioStep->mActiveFindCollisionJobs.load(memory_order_relaxed)) >= max_jobs)
		return;

	// Count how many body pairs we have waiting
	uint32 num_body_pairs = 0;
	for (const PhysicsUpdateContext::BodyPairQueue &queue : ioStep->mBodyPairQueues)
		num_body_pairs += queue.mWriteIdx - queue.mReadIdx;

	// Count how many active bodies (and pending pose-static replay batches) we have waiting
	const uint32 total_bp = ioStep->mUseIncrementalBP ? ioStep->mNumMovingBodies.load(memory_order_relaxed) : mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
	const uint32 read_bp = ioStep->mActiveBodyReadIdx.load(memory_order_relaxed);
	uint32 num_active_bodies = (total_bp > read_bp) ? (total_bp - read_bp) : 0u;
	uint32 num_replay_jobs = 0u;
	if (ioStep->mUseIncrementalBP)
	{
		const uint32 r_read = ioStep->mReplayReadIdx.load(memory_order_relaxed);
		if (ioStep->mReplayCount > r_read)
			num_replay_jobs = (ioStep->mReplayCount - r_read + 255u) / 256u;
	}

	// Calculate how many jobs we would like
	uint desired_num_jobs = min((num_body_pairs + cNarrowPhaseBatchSize - 1) / cNarrowPhaseBatchSize + (num_active_bodies + cActiveBodiesBatchSize - 1) / cActiveBodiesBatchSize + num_replay_jobs, max_jobs);

	// PlayForge v7-15: Bounded wake-up (up to 4 jobs per burst, finite attempts) so dense queues (#68/#44/#46/#47) wake idle cores without unbounded job-pool churn
	uint spawned = 0;
	const uint max_spawns = min<uint>(4u, desired_num_jobs);
	for (uint attempt = 0; attempt < max_jobs && spawned < max_spawns; ++attempt)
	{
		// Get the bit mask of active jobs and see if we can spawn more
		PhysicsUpdateContext::JobMask current_active_jobs = ioStep->mActiveFindCollisionJobs.load(memory_order_relaxed);
		uint job_index = CountTrailingZeros(~current_active_jobs);
		if (job_index >= desired_num_jobs)
			break;

		// Try to claim the job index
		PhysicsUpdateContext::JobMask job_mask = PhysicsUpdateContext::JobMask(1) << job_index;
		PhysicsUpdateContext::JobMask prev_value = ioStep->mActiveFindCollisionJobs.fetch_or(job_mask, memory_order_acquire);
		if ((prev_value & job_mask) == 0)
		{
			// Add dependencies from the find collisions job to the next jobs
			ioStep->mUpdateBroadphaseFinalize.AddDependency();
			ioStep->mFinalizeIslands.AddDependency();

			// Start the job
			JobHandle job = ioStep->mContext->mJobSystem->CreateJob("FindCollisions", cColorFindCollisions, [step = ioStep, job_index]()
				{
					step->mContext->mPhysicsSystem->JobFindCollisions(step, job_index);
				});

			// Add the job to the job barrier so the main updating thread can execute the job too
			ioStep->mContext->mBarrier->AddJob(job);

			++spawned;
		}
	}
}

static void sFinalizeContactAllocator(PhysicsUpdateContext::Step &ioStep, const ContactConstraintManager::ContactAllocator &inAllocator)
{
	// Atomically accumulate the number of found manifolds and body pairs
	ioStep.mNumBodyPairs.fetch_add(inAllocator.mNumBodyPairs, memory_order_relaxed);
	ioStep.mNumManifolds.fetch_add(inAllocator.mNumManifolds, memory_order_relaxed);

	// Combine update errors
	ioStep.mContext->mErrors.fetch_or((uint32)inAllocator.mErrors, memory_order_relaxed);
}

// Disable TSAN for this function. It detects a false positive race condition on mBodyPairs.
// We have written mBodyPairs before doing mWriteIdx++ and we check mWriteIdx before reading mBodyPairs, so this should be safe.
JPH_TSAN_NO_SANITIZE
void PhysicsSystem::JobFindCollisions(PhysicsUpdateContext::Step *ioStep, int inJobIndex)
{
#ifdef JPH_ENABLE_ASSERTS
	// We read positions and read velocities (for elastic collisions)
	BodyAccess::Grant grant(BodyAccess::EAccess::Read, BodyAccess::EAccess::Read);

	// Can only activate bodies
	BodyManager::GrantActiveBodiesAccess grant_active(true, false);
#endif

	// Allocation context for allocating new contact points
	ContactAllocator contact_allocator(mContactManager.GetContactAllocator());

	// Determine initial queue to read pairs from if no broadphase work can be done
	// (always start looking at results from the next job)
	int read_queue_idx = (inJobIndex + 1) % ioStep->mBodyPairQueues.size();

	// Allocate space to temporarily store a batch of active bodies (Stage 8D-2: up to 64 bodies per CAS claim)
	const bool coarse_batch = (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 256) != 0;
	static constexpr uint32 cCoarseActiveBodiesBatchSize = 64u;
	BodyID *active_bodies = (BodyID *)JPH_STACK_ALLOC(cCoarseActiveBodiesBatchSize * sizeof(BodyID));

	for (;;)
	{
		// Check if there are active bodies to be processed (PlayForge v7-30: moving bodies only when mUseIncrementalBP)
		uint32 active_bodies_read_idx = ioStep->mActiveBodyReadIdx;
		uint32 num_active_bodies = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
		const bool incr_bp = ioStep->mUseIncrementalBP;
		const uint32 start_n = ioStep->mNumActiveBodiesAtStepStart;
		const uint32 moving_n = ioStep->mNumMovingBodies.load(memory_order_relaxed);
		const uint32 extra_n = (incr_bp && num_active_bodies > start_n) ? (num_active_bodies - start_n) : 0u;
		const uint32 bp_total = incr_bp ? (moving_n + extra_n) : num_active_bodies;
		if (active_bodies_read_idx < bp_total)
		{
			const bool use_sap_batch = !incr_bp && ioStep->mUseActiveSap && active_bodies_read_idx < ioStep->mSapNumActive;
			const bool in_moving_slice = incr_bp && (active_bodies_read_idx < moving_n);
			const uint32 limit_idx = use_sap_batch ? ioStep->mSapNumActive : (in_moving_slice ? moving_n : bp_total);
			// PlayForge v7-15: Guided self-scheduling active-body claim avoids starving 16T on 512..1024-body scenes
			uint32 claim_size = uint32(cActiveBodiesBatchSize);
			if (coarse_batch && bp_total >= 512u)
			{
				const uint32 max_conc = uint32(max(1, ioStep->mContext->GetMaxConcurrency()));
				const uint32 rem_b = limit_idx - active_bodies_read_idx;
				claim_size = Clamp(rem_b / (max_conc * 2u), uint32(cActiveBodiesBatchSize), cCoarseActiveBodiesBatchSize);
			}
			uint32 active_bodies_read_idx_end = min(limit_idx, active_bodies_read_idx + claim_size);
			if (ioStep->mActiveBodyReadIdx.compare_exchange_strong(active_bodies_read_idx, active_bodies_read_idx_end))
			{
				// Callback when a new body pair is found
				class MyBodyPairCallback : public BodyPairCollector
				{
				public:
					// Constructor
											MyBodyPairCallback(PhysicsUpdateContext::Step *inStep, ContactAllocator &ioContactAllocator, int inJobIndex, bool inProf) :
						mStep(inStep),
						mContactAllocator(ioContactAllocator),
						mJobIndex(inJobIndex),
						mProf(inProf)
					{
					}

					// Callback function when a body pair is found
					virtual void			AddHit(const BodyPair &inPair) override
					{
						// Check if we have space in our write queue
						PhysicsUpdateContext::BodyPairQueue &queue = mStep->mBodyPairQueues[mJobIndex];
						uint32 body_pairs_in_queue = queue.mWriteIdx - queue.mReadIdx;
						if (body_pairs_in_queue >= mStep->mMaxBodyPairsPerQueue)
						{
							// PlayForge v7-19: Buffer overflow pairs in L1 stack array and flush through 3-stage pipelined ProcessBodyPairBatch
							// (keeps SAP broadphase L1-hot and overlaps 4 serial DRAM misses across 32 pairs in 1T & 16T!)
							mInlineBuf[mInlineCount++] = inPair;
							if (mInlineCount == 32u)
								FlushInline();
						}
						else
						{
							// Store the pair in our own queue
							mStep->mContext->mBodyPairs[mJobIndex * mStep->mMaxBodyPairsPerQueue + queue.mWriteIdx % mStep->mMaxBodyPairsPerQueue] = inPair;
							++queue.mWriteIdx;
						}
					}

					void					FlushInline()
					{
						if (mInlineCount == 0u)
							return;
						const uint32 n = mInlineCount;
						mInlineCount = 0u;
						const auto t0 = mProf ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
						mStep->mContext->mPhysicsSystem->ProcessBodyPairBatch(mContactAllocator, mInlineBuf, n);
						if (mProf)
							mInlineNpNs += std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t0).count();
					}

					int64_t					mInlineNpNs = 0;

				private:
					PhysicsUpdateContext::Step *	mStep;
					ContactAllocator &				mContactAllocator;
					int								mJobIndex;
					bool							mProf;
					uint32							mInlineCount = 0;
					BodyPair						mInlineBuf[32];
				};
				const bool pf_prof_bp = g_playforge_jolt_profile.load(std::memory_order_relaxed);
				MyBodyPairCallback add_pair(ioStep, contact_allocator, inJobIndex, pf_prof_bp);

				const auto bp_t0 = pf_prof_bp ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
				if (use_sap_batch)
				{
					mBroadPhase->FindCollidingPairsSapRange(active_bodies_read_idx, active_bodies_read_idx_end, mPhysicsSettings.mSpeculativeContactDistance, *mObjectVsBroadPhaseLayerFilter, *mObjectLayerPairFilter, add_pair);
				}
				else
				{
					// Copy active bodies to temporary array, broadphase will reorder them
					uint32 batch_size = active_bodies_read_idx_end - active_bodies_read_idx;
					const BodyID *src_ids = in_moving_slice
						? (mMovingActiveBodies.data() + active_bodies_read_idx)
						: (mBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody) + (incr_bp ? (start_n + (active_bodies_read_idx - moving_n)) : active_bodies_read_idx));
					memcpy(active_bodies, src_ids, batch_size * sizeof(BodyID));

					// Find pairs in the broadphase
					mBroadPhase->FindCollidingPairs(active_bodies, batch_size, mPhysicsSettings.mSpeculativeContactDistance, *mObjectVsBroadPhaseLayerFilter, *mObjectLayerPairFilter, add_pair);
				}
				add_pair.FlushInline();
				if (pf_prof_bp)
				{
					const int64_t total_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - bp_t0).count();
					const int64_t pure_bp_ns = max<int64_t>(0, total_ns - add_pair.mInlineNpNs);
					g_playforge_find_breakdown.bp_ns.fetch_add((uint64_t)pure_bp_ns, std::memory_order_relaxed);
				}

				// Check if we have enough pairs in the buffer to start a new job
				const PhysicsUpdateContext::BodyPairQueue &queue = ioStep->mBodyPairQueues[inJobIndex];
				uint32 body_pairs_in_queue = queue.mWriteIdx - queue.mReadIdx;
				if (body_pairs_in_queue >= cNarrowPhaseBatchSize)
					TrySpawnJobFindCollisions(ioStep);
			}
		}
		else
		{
			// PlayForge v7-30: Parallel zero-hash replay of previous step's pose-static persistent contacts
			if (incr_bp)
			{
				const uint32 r_idx = ioStep->mReplayReadIdx.fetch_add(256u, memory_order_relaxed);
				if (r_idx < ioStep->mReplayCount)
				{
					const uint32 r_end = min(ioStep->mReplayCount, r_idx + 256u);
					const ContactConstraintManager::PersistentContactEntry *entries = mContactManager.GetPrevPersistentContacts();
					Body **bodies_mut = mBodyManager.GetBodies().data();
					BodyPair fb_buf[32];
					uint32 fb_n = 0u;
					for (uint32 ri = r_idx; ri < r_end; ++ri)
					{
						if (ri + 6u < r_end && !entries[ri + 6u].mBody1.IsInvalid())
						{
							const auto &pe = entries[ri + 6u];
							const bool pf_zdef = (pe.mGeomIdx != 0xFFFFFFFFu) && ((pe.mGeomIdx & ContactConstraintManager::cEntryZeroDeferFlag) != 0u);
							PlayForgePrefetch(bodies_mut[pe.mBody1.GetIndex()]);
							PlayForgePrefetch(bodies_mut[pe.mBody2.GetIndex()]);
							if (pe.mCbpPtr != nullptr)
								PlayForgePrefetch(pe.mCbpPtr);
							const void *pf_geom = nullptr, *pf_mf = nullptr;
							mContactManager.GetReplayPrefetchPtrs(pe, pf_geom, pf_mf);
							if (pf_geom != nullptr)
								PlayForgePrefetch(pf_geom);
							if (pf_mf != nullptr)
							{
								const char *mpf = static_cast<const char *>(pf_mf);
								PlayForgePrefetch(mpf);
								if (!pf_zdef)
								{
									PlayForgePrefetch(mpf + 64);
									PlayForgePrefetch(mpf + 128);
								}
							}
						}
						const auto &e = entries[ri];
						if (e.mBody1.IsInvalid())
							continue;
						Body *b1 = bodies_mut[e.mBody1.GetIndex()];
						Body *b2 = bodies_mut[e.mBody2.GetIndex()];
						if (!(b1->IsStatic() || b1->IsPoseStaticStep()) || !(b2->IsStatic() || b2->IsPoseStaticStep()))
							continue;
						if (!mContactManager.ReplayPoseStaticContact(contact_allocator, *b1, *b2, e))
						{
							fb_buf[fb_n++] = BodyPair(e.mBody1, e.mBody2);
							if (fb_n == 32u)
							{
								ProcessBodyPairBatch(contact_allocator, fb_buf, 32u);
								fb_n = 0u;
							}
						}
					}
					if (fb_n > 0u)
						ProcessBodyPairBatch(contact_allocator, fb_buf, fb_n);
					continue;
				}
			}
			// Lockless loop to get the next body pair(s) from the pairs buffer
			const PhysicsUpdateContext *context = ioStep->mContext;
			const bool batch_claim = (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 1) != 0;
			const uint32 max_q = ioStep->mMaxBodyPairsPerQueue;
			int first_read_queue_idx = read_queue_idx;
			for (;;)
			{
				PhysicsUpdateContext::BodyPairQueue &queue = ioStep->mBodyPairQueues[read_queue_idx];

				// Get the next pair to process
				uint32 pair_idx = queue.mReadIdx;

				// If the pair hasn't been written yet
				uint32 write_idx = queue.mWriteIdx;
				if (pair_idx >= write_idx)
				{
					// Go to the next queue
					read_queue_idx = (read_queue_idx + 1) % ioStep->mBodyPairQueues.size();

					// If we're back at the first queue, we've looked at all of them and found nothing
					if (read_queue_idx == first_read_queue_idx)
					{
						// Stage 8D-1: Mark unused tail slots of thread-local constraint chunk as inactive sentinels
						mContactManager.FinalizeContactAllocator(contact_allocator);

						// Collect information from the contact allocator and accumulate it in the step.
						sFinalizeContactAllocator(*ioStep, contact_allocator);
						mContactManager.AddContactPointsCount(contact_allocator.mNumContactPoints);

						// Mark this job as inactive
						ioStep->mActiveFindCollisionJobs.fetch_and(~PhysicsUpdateContext::JobMask(1 << inJobIndex), memory_order_release);

						// Trigger the next jobs
						ioStep->mUpdateBroadphaseFinalize.RemoveDependency();
						ioStep->mFinalizeIslands.RemoveDependency();
						return;
					}

					// Try again reading from the next queue
					continue;
				}

				if (batch_claim)
				{
					uint32 avail = write_idx - pair_idx;
					// PlayForge v7-15: Keep low-CAS 32-pair batching on high-volume queues (#34/#40/#41) and drop smoothly to 4..16 on small/tail queues (#68/#44/#46/#47)
					const uint32 max_batch = coarse_batch ? ((avail >= 128u) ? 32u : Clamp(avail >> 2, 4u, 16u)) : 8u;
					uint32 batch = avail > max_batch ? max_batch : avail;
					BodyPair local_pairs[32];
					const BodyPair *q_base = context->mBodyPairs + read_queue_idx * max_q;
					for (uint32 k = 0; k < batch; ++k)
						local_pairs[k] = q_base[(pair_idx + k) % max_q];

					if (queue.mReadIdx.compare_exchange_strong(pair_idx, pair_idx + batch))
					{
						ProcessBodyPairBatch(contact_allocator, local_pairs, batch);
						break;
					}
				}
				else
				{
					// Copy the body pair out of the buffer
					const BodyPair bp = context->mBodyPairs[read_queue_idx * max_q + pair_idx % max_q];

					// Mark this pair as taken
					if (queue.mReadIdx.compare_exchange_strong(pair_idx, pair_idx + 1))
					{
						// Process the actual body pair
						ProcessBodyPair(contact_allocator, bp);
						break;
					}
				}
			}
		}
	}
}

void PhysicsSystem::sDefaultSimCollideBodyVsBody(const Body &inBody1, const Body &inBody2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, CollideShapeSettings &ioCollideShapeSettings, CollideShapeCollector &ioCollector, const ShapeFilter &inShapeFilter)
{
	SubShapeIDCreator part1, part2;

	// PlayForge v7-10: Unwrap pass-through DecoratedShape (e.g., Godot JoltCustomUserDataShape OVERRIDE_USER_DATA)
	// directly before table dispatch — eliminates 2 indirect dispatches + ERR_FAIL_COND per generic/Mesh/Compound pair.
	const Shape *s1 = inBody1.GetShape();
	const Shape *s2 = inBody2.GetShape();
	const uint8_t passthrough_sub = g_playforge_passthrough_decorated_subtype.load(std::memory_order_relaxed);
	if (uint8_t(s1->GetSubType()) == passthrough_sub)
		s1 = static_cast<const DecoratedShape *>(s1)->GetInnerShape();
	if (uint8_t(s2->GetSubType()) == passthrough_sub)
		s2 = static_cast<const DecoratedShape *>(s2)->GetInnerShape();

	// PlayForge v7-18: Single Convex-vs-Convex pairs never have internal edges (produce at most 1 contact);
	// bypass InternalEdgeRemovingCollector wrapper for them while keeping 100% welding on Mesh/HeightField/Compound.
	if (inBody1.GetEnhancedInternalEdgeRemovalWithBody(inBody2)
		&& !(s1->GetType() == EShapeType::Convex && s2->GetType() == EShapeType::Convex))
	{
		// Collide with enhanced internal edge removal
		ioCollideShapeSettings.mActiveEdgeMode = EActiveEdgeMode::CollideWithAll;
		InternalEdgeRemovingCollector::sCollideShapeVsShape(s1, s2, Vec3::sOne(), Vec3::sOne(), inCenterOfMassTransform1, inCenterOfMassTransform2, part1, part2, ioCollideShapeSettings, ioCollector, inShapeFilter
		#ifdef JPH_INTERNAL_EDGE_REMOVING_COLLECTOR_DEBUG
			, inBody1.GetCenterOfMassPosition() // Query is done relative to the position of body 1
		#endif // JPH_INTERNAL_EDGE_REMOVING_COLLECTOR_DEBUG
		);
	}
	else
	{
		// Regular collide
		CollisionDispatch::sCollideShapeVsShape(s1, s2, Vec3::sOne(), Vec3::sOne(), inCenterOfMassTransform1, inCenterOfMassTransform2, part1, part2, ioCollideShapeSettings, ioCollector, inShapeFilter);
	}
}

namespace
{
// Stage 6C: Direct analytical Sphere/Capsule/Box narrowphase colliders (zero GJK/EPA, zero virtual dispatch, zero 67KB stack)
static constexpr float cPlayForgeCapsuleProjSlop = 0.08715574f; // sin(5 deg), matches CapsuleShape

static JPH_INLINE bool sCollideSphereVsSphereDirect(
	const SphereShape *inS1,
	const SphereShape *inS2,
	Mat44Arg inTransform2,
	float inMaxSep,
	RVec3Arg inBaseOffset,
	ContactManifold &outManifold)
{
	const float r1 = inS1->GetRadius();
	const float r2 = inS2->GetRadius();
	const float r_sum = r1 + r2;
	const float max_dist = r_sum + inMaxSep;
	const Vec3 c2 = inTransform2.GetTranslation();
	const float dist_sq = c2.LengthSq();
	if (!(dist_sq <= max_dist * max_dist))
		return false;

	const float dist = std::sqrt(dist_sq);
	const Vec3 normal = (dist > 1.0e-6f) ? (c2 / dist) : Vec3::sAxisY();
	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mWorldSpaceNormal = normal;
	outManifold.mPenetrationDepth = r_sum - dist;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();
	outManifold.mRelativeContactPointsOn1.push_back(normal * r1);
	outManifold.mRelativeContactPointsOn2.push_back(c2 - normal * r2);
	return true;
}

static JPH_INLINE bool sCollideSphereVsCapsuleDirect(
	const SphereShape *inSphere,
	const CapsuleShape *inCapsule,
	Mat44Arg inSphereXf,
	Mat44Arg inCapsuleXf,
	bool inSwapOrder,
	float inMaxSep,
	RVec3Arg inBaseOffset,
	ContactManifold &outManifold)
{
	const float rS = inSphere->GetRadius();
	const float rC = inCapsule->GetRadius();
	const float hC = inCapsule->GetHalfHeightOfCylinder();
	const Vec3 cS = inSphereXf.GetTranslation();
	const Vec3 cC = inCapsuleXf.GetTranslation();
	const Vec3 uC = inCapsuleXf.GetColumn3(1);

	const float t = Clamp((cS - cC).Dot(uC), -hC, hC);
	const Vec3 qC = cC + uC * t;
	const Vec3 diff = qC - cS; // Sphere -> Capsule
	const float r_sum = rS + rC;
	const float max_dist = r_sum + inMaxSep;
	const float dist_sq = diff.LengthSq();
	if (!(dist_sq <= max_dist * max_dist))
		return false;

	const float dist = std::sqrt(dist_sq);
	Vec3 n = (dist > 1.0e-6f) ? (diff / dist) : uC.GetNormalizedPerpendicular();
	Vec3 pS = cS + n * rS;
	Vec3 pC = qC - n * rC;

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mPenetrationDepth = r_sum - dist;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();
	if (inSwapOrder)
	{
		outManifold.mWorldSpaceNormal = -n;
		outManifold.mRelativeContactPointsOn1.push_back(pC);
		outManifold.mRelativeContactPointsOn2.push_back(pS);
	}
	else
	{
		outManifold.mWorldSpaceNormal = n;
		outManifold.mRelativeContactPointsOn1.push_back(pS);
		outManifold.mRelativeContactPointsOn2.push_back(pC);
	}
	return true;
}

// Returns: 0 = separated, 1 = hit (outManifold filled), -1 = deep interior fallback to generic
static JPH_INLINE int sCollideSphereVsBoxDirect(
	const SphereShape *inSphere,
	const BoxShape *inBox,
	Mat44Arg inSphereXf,
	Mat44Arg inBoxXf,
	bool inSwapOrder,
	float inMaxSep,
	RVec3Arg inBaseOffset,
	ContactManifold &outManifold)
{
	const float rS = inSphere->GetRadius();
	const Vec3 he = inBox->GetHalfExtent();
	const float crB = inBox->GetConvexRadius();
	const Vec3 inner_he = Vec3::sMax(he - Vec3::sReplicate(crB), Vec3::sZero());

	const Mat44 inv_box = inBoxXf.InversedRotationTranslation();
	const Vec3 p_local = inv_box * inSphereXf.GetTranslation();
	const Vec3 q_local = Vec3::sClamp(p_local, -inner_he, inner_he);
	const Vec3 diff = q_local - p_local; // Sphere -> Box
	const float r_eff = rS + crB;
	const float max_dist = r_eff + inMaxSep;
	const float dist_sq = diff.LengthSq();
	if (!(dist_sq <= max_dist * max_dist))
		return 0;
	if (!(dist_sq > 1.0e-12f))
		return -1;

	const float dist = std::sqrt(dist_sq);
	const Vec3 n_local = diff / dist;
	const Vec3 pS_world = inBoxXf * (p_local + n_local * rS);
	const Vec3 pB_world = inBoxXf * (q_local - n_local * crB);
	const Vec3 n_world = inBoxXf.Multiply3x3(n_local);

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mPenetrationDepth = r_eff - dist;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();
	if (inSwapOrder)
	{
		outManifold.mWorldSpaceNormal = -n_world;
		outManifold.mRelativeContactPointsOn1.push_back(pB_world);
		outManifold.mRelativeContactPointsOn2.push_back(pS_world);
	}
	else
	{
		outManifold.mWorldSpaceNormal = n_world;
		outManifold.mRelativeContactPointsOn1.push_back(pS_world);
		outManifold.mRelativeContactPointsOn2.push_back(pB_world);
	}
	return 1;
}

static JPH_INLINE bool sCollideCapsuleVsCapsuleDirect(
	const CapsuleShape *inC1,
	const CapsuleShape *inC2,
	Mat44Arg inTransform1,
	Mat44Arg inTransform2,
	float inMaxSep,
	float inManifoldTol,
	RVec3Arg inBaseOffset,
	ContactManifold &outManifold)
{
	const float r1 = inC1->GetRadius();
	const float h1 = inC1->GetHalfHeightOfCylinder();
	const float r2 = inC2->GetRadius();
	const float h2 = inC2->GetHalfHeightOfCylinder();
	const float r_sum = r1 + r2;
	const float max_dist = r_sum + inMaxSep;
	const float max_dist_sq = max_dist * max_dist;

	const Vec3 c2 = inTransform2.GetTranslation();
	// Quick bounding-sphere reject before segment math
	const float bs_r = h1 + h2 + max_dist;
	if (!(c2.LengthSq() <= bs_r * bs_r))
		return false;

	const Vec3 u1 = inTransform1.GetColumn3(1);
	const Vec3 u2 = inTransform2.GetColumn3(1);

	const float b = u1.Dot(u2);
	const float e1 = u1.Dot(c2);
	const float e2 = u2.Dot(c2);
	const float denom = 1.0f - b * b;

	float s, t;
	if (denom > 1.0e-5f)
	{
		s = Clamp((e1 - b * e2) / denom, -h1, h1);
		t = b * s - e2;
		if (t < -h2)
		{
			t = -h2;
			s = Clamp(e1 + b * t, -h1, h1);
		}
		else if (t > h2)
		{
			t = h2;
			s = Clamp(e1 + b * t, -h1, h1);
		}
	}
	else
	{
		// Parallel capsule axes: pick midpoint of overlap interval
		const float s_b0 = e1 - b * h2;
		const float s_b1 = e1 + b * h2;
		const float lo = max(-h1, min(s_b0, s_b1));
		const float hi = min(h1, max(s_b0, s_b1));
		s = (lo <= hi) ? (0.5f * (lo + hi)) : Clamp(e1, -h1, h1);
		t = Clamp(b * s - e2, -h2, h2);
	}

	const Vec3 p_seg = u1 * s;
	const Vec3 q_seg = c2 + u2 * t;
	const Vec3 diff = q_seg - p_seg; // 1 -> 2
	const float dist_sq = diff.LengthSq();
	if (!(dist_sq <= max_dist_sq))
		return false;

	const float dist = std::sqrt(dist_sq);
	const Vec3 normal = (dist > 1.0e-6f) ? (diff / dist) : u1.GetNormalizedPerpendicular();

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mWorldSpaceNormal = normal;
	outManifold.mPenetrationDepth = r_sum - dist;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	// 2-point manifold when both capsule axes are nearly perpendicular to normal and parallel to each other
	if (std::fabs(u1.Dot(normal)) < cPlayForgeCapsuleProjSlop
		&& std::fabs(u2.Dot(normal)) < cPlayForgeCapsuleProjSlop
		&& std::fabs(b) > 0.985f)
	{
		const float s_b0 = (c2 - u2 * h2).Dot(u1);
		const float s_b1 = (c2 + u2 * h2).Dot(u1);
		const float s_lo = max(-h1, min(s_b0, s_b1));
		const float s_hi = min(h1, max(s_b0, s_b1));
		if (s_hi - s_lo > 1.0e-3f)
		{
			const Vec3 p_lo = u1 * s_lo + normal * r1;
			const float t_lo = Clamp((u1 * s_lo - c2).Dot(u2), -h2, h2);
			const Vec3 q_lo = c2 + u2 * t_lo - normal * r2;

			const Vec3 p_hi = u1 * s_hi + normal * r1;
			const float t_hi = Clamp((u1 * s_hi - c2).Dot(u2), -h2, h2);
			const Vec3 q_hi = c2 + u2 * t_hi - normal * r2;

			if ((p_lo - q_lo).Dot(normal) >= -inManifoldTol && (p_hi - q_hi).Dot(normal) >= -inManifoldTol)
			{
				outManifold.mRelativeContactPointsOn1.push_back(p_lo);
				outManifold.mRelativeContactPointsOn2.push_back(q_lo);
				outManifold.mRelativeContactPointsOn1.push_back(p_hi);
				outManifold.mRelativeContactPointsOn2.push_back(q_hi);
				return true;
			}
		}
	}

	outManifold.mRelativeContactPointsOn1.push_back(p_seg + normal * r1);
	outManifold.mRelativeContactPointsOn2.push_back(q_seg - normal * r2);
	return true;
}

// Returns: 0 = separated, 1 = hit (outManifold filled), -1 = segment enters inner box core (fallback to generic)
static JPH_INLINE int sCollideCapsuleVsBoxDirect(
	const CapsuleShape *inCapsule,
	const BoxShape *inBox,
	Mat44Arg inCapXf,
	Mat44Arg inBoxXf,
	bool inSwapOrder,
	float inMaxSep,
	float inManifoldTol,
	RVec3Arg inBaseOffset,
	ContactManifold &outManifold)
{
	const float rC = inCapsule->GetRadius();
	const float hC = inCapsule->GetHalfHeightOfCylinder();
	const Vec3 he = inBox->GetHalfExtent();
	const float crB = inBox->GetConvexRadius();
	const Vec3 inner_he = Vec3::sMax(he - Vec3::sReplicate(crB), Vec3::sZero());
	const float r_eff = rC + crB;
	const float max_dist = r_eff + inMaxSep;

	const Mat44 inv_box = inBoxXf.InversedRotationTranslation();
	const Vec3 C = inv_box * inCapXf.GetTranslation();
	const Vec3 d = inv_box.Multiply3x3(inCapXf.GetColumn3(1));

	// Fast AABB reject in box local space
	const Vec3 seg_ext = d.Abs() * hC;
	const Vec3 expanded = he + Vec3::sReplicate(rC + inMaxSep);
	if (C.GetX() - seg_ext.GetX() > expanded.GetX() || C.GetX() + seg_ext.GetX() < -expanded.GetX()
		|| C.GetY() - seg_ext.GetY() > expanded.GetY() || C.GetY() + seg_ext.GetY() < -expanded.GetY()
		|| C.GetZ() - seg_ext.GetZ() > expanded.GetZ() || C.GetZ() + seg_ext.GetZ() < -expanded.GetZ())
		return 0;

	// Exact piecewise-quadratic minimization of distSq(C + s*d, [-inner_he, +inner_he]) over s in [-hC, +hC]
	float ts[8];
	ts[0] = -hC;
	ts[1] = hC;
	int n = 2;
	const float cf[3] = { C.GetX(), C.GetY(), C.GetZ() };
	const float df[3] = { d.GetX(), d.GetY(), d.GetZ() };
	const float hf[3] = { inner_he.GetX(), inner_he.GetY(), inner_he.GetZ() };

	for (int k = 0; k < 3; ++k)
	{
		if (std::fabs(df[k]) > 1.0e-6f)
		{
			const float inv_dk = 1.0f / df[k];
			const float s_neg = (-hf[k] - cf[k]) * inv_dk;
			if (s_neg > -hC && s_neg < hC)
				ts[n++] = s_neg;
			const float s_pos = (hf[k] - cf[k]) * inv_dk;
			if (s_pos > -hC && s_pos < hC)
				ts[n++] = s_pos;
		}
	}
	for (int i = 1; i < n; ++i)
	{
		const float key = ts[i];
		int j = i - 1;
		while (j >= 0 && ts[j] > key)
		{
			ts[j + 1] = ts[j];
			--j;
		}
		ts[j + 1] = key;
	}

	float best_d2 = FLT_MAX;
	Vec3 best_P = Vec3::sZero();
	Vec3 best_Q = Vec3::sZero();

	for (int i = 0; i < n - 1; ++i)
	{
		const float a = ts[i];
		const float b = ts[i + 1];
		if (b - a <= 1.0e-7f)
			continue;
		const float mid = 0.5f * (a + b);
		float A = 0.0f, B = 0.0f;
		bool any_outside = false;
		for (int k = 0; k < 3; ++k)
		{
			const float pm = cf[k] + mid * df[k];
			if (pm > hf[k])
			{
				const float off = cf[k] - hf[k];
				A += df[k] * df[k];
				B += off * df[k];
				any_outside = true;
			}
			else if (pm < -hf[k])
			{
				const float off = cf[k] + hf[k];
				A += df[k] * df[k];
				B += off * df[k];
				any_outside = true;
			}
		}
		if (!any_outside)
			return -1; // Segment passes inside inner box core -> fallback to generic GJK/EPA

		const float s_opt = (A > 1.0e-12f) ? Clamp(-B / A, a, b) : a;
		const Vec3 P_cand = C + d * s_opt;
		const Vec3 Q_cand = Vec3::sClamp(P_cand, -inner_he, inner_he);
		const float d2 = (P_cand - Q_cand).LengthSq();
		if (d2 < best_d2)
		{
			best_d2 = d2;
			best_P = P_cand;
			best_Q = Q_cand;
		}
	}

	if (!(best_d2 <= max_dist * max_dist))
		return 0;
	if (!(best_d2 > 1.0e-12f))
		return -1;

	const float dist = std::sqrt(best_d2);
	const Vec3 n_local = (best_Q - best_P) / dist; // Capsule -> Box
	const Vec3 n_world = inBoxXf.Multiply3x3(n_local);

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mWorldSpaceNormal = inSwapOrder ? -n_world : n_world;
	outManifold.mPenetrationDepth = r_eff - dist;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	auto emit_point = [&](Vec3Arg pCapLocal, Vec3Arg pBoxLocal) {
		const Vec3 pCapW = inBoxXf * pCapLocal;
		const Vec3 pBoxW = inBoxXf * pBoxLocal;
		if (inSwapOrder)
		{
			outManifold.mRelativeContactPointsOn1.push_back(pBoxW);
			outManifold.mRelativeContactPointsOn2.push_back(pCapW);
		}
		else
		{
			outManifold.mRelativeContactPointsOn1.push_back(pCapW);
			outManifold.mRelativeContactPointsOn2.push_back(pBoxW);
		}
	};

	// 2-point manifold when capsule lies nearly parallel to a flat box face
	if (std::fabs(d.Dot(n_local)) < cPlayForgeCapsuleProjSlop)
	{
		const float nx = std::fabs(n_local.GetX());
		const float ny = std::fabs(n_local.GetY());
		const float nz = std::fabs(n_local.GetZ());
		int ax = -1;
		if (nx > 0.996f) ax = 0;
		else if (ny > 0.996f) ax = 1;
		else if (nz > 0.996f) ax = 2;

		if (ax >= 0)
		{
			float s_lo = -hC, s_hi = hC;
			const int lat[2] = { (ax + 1) % 3, (ax + 2) % 3 };
			for (int m = 0; m < 2; ++m)
			{
				const int k = lat[m];
				if (std::fabs(df[k]) > 1.0e-6f)
				{
					float t1 = (-hf[k] - cf[k]) / df[k];
					float t2 = (hf[k] - cf[k]) / df[k];
					if (t1 > t2) std::swap(t1, t2);
					s_lo = max(s_lo, t1);
					s_hi = min(s_hi, t2);
				}
				else if (std::fabs(cf[k]) > hf[k] + r_eff)
				{
					s_lo = 1.0f;
					s_hi = -1.0f;
					break;
				}
			}
			if (s_hi - s_lo > 1.0e-3f)
			{
				const Vec3 c_lo = C + d * s_lo;
				const Vec3 p_lo = c_lo + n_local * rC;
				const Vec3 q_lo = Vec3::sClamp(c_lo, -inner_he, inner_he) - n_local * crB;

				const Vec3 c_hi = C + d * s_hi;
				const Vec3 p_hi = c_hi + n_local * rC;
				const Vec3 q_hi = Vec3::sClamp(c_hi, -inner_he, inner_he) - n_local * crB;

				if ((p_lo - q_lo).Dot(n_local) >= -inManifoldTol && (p_hi - q_hi).Dot(n_local) >= -inManifoldTol)
				{
					emit_point(p_lo, q_lo);
					emit_point(p_hi, q_hi);
					return 1;
				}
			}
		}
	}

	emit_point(best_P + n_local * rC, best_Q - n_local * crB);
	return 1;
}
} // namespace

void PhysicsSystem::ProcessBodyPairBatch(ContactAllocator &ioContactAllocator, const BodyPair *inPairs, uint32 inCount)
{
	if (inCount == 0u)
		return;
	if (inCount == 1u)
	{
		ProcessBodyPair(ioContactAllocator, inPairs[0]);
		return;
	}

	const bool do_cache_pipe = mPhysicsSettings.mUseBodyPairContactCache && mContactManager.IsBodyPairCacheReadable();
	if (!do_cache_pipe)
	{
		for (uint32 k = 0u; k < inCount; ++k)
		{
			if (k + 2u < inCount)
			{
				PlayForgePrefetch(&mBodyManager.GetBody(inPairs[k + 2u].mBodyA));
				PlayForgePrefetch(&mBodyManager.GetBody(inPairs[k + 2u].mBodyB));
			}
			ProcessBodyPair(ioContactAllocator, inPairs[k]);
		}
		return;
	}

	// PlayForge v7-19: 3-stage software-pipelined batch narrow-phase (inCount <= 32).
	// Overlaps BodyA/B + hash bucket + BPKeyValue + MKeyValue DRAM/L3 misses across all pairs in the batch!
	const Body *bodies_a[32];
	const Body *bodies_b[32];
	BodyPair canon_keys[32];
	uint64 hashes[32];
	uint32 bucket_offs[32];
	PreFindPair pre_finds[32];

	// Stage 1: Canonicalize + hash + prefetch BodyA/B core lines (+0,+64) and hash bucket heads
	// PlayForge v7-27: Defer MotionProperties (+128) prefetch to Stage 3 only when mf_ptr != nullptr (skips 76k wasted prefetches on separated pairs!)
	for (uint32 k = 0u; k < inCount; ++k)
	{
		const BodyPair &p = inPairs[k];
		const Body *ba = &mBodyManager.GetBody(p.mBodyA);
		const Body *bb = &mBodyManager.GetBody(p.mBodyB);
		bodies_a[k] = ba;
		bodies_b[k] = bb;
		PlayForgePrefetch(ba);
		PlayForgePrefetch(reinterpret_cast<const char *>(ba) + 64);
		PlayForgePrefetch(bb);
		PlayForgePrefetch(reinterpret_cast<const char *>(bb) + 64);

		const BodyPair key = (p.mBodyA < p.mBodyB) ? p : BodyPair(p.mBodyB, p.mBodyA);
		const uint64 h = key.GetHash();
		canon_keys[k] = key;
		hashes[k] = h;
		PlayForgePrefetch(mContactManager.GetBodyPairBucketPtr(h));
	}

	// Stage 2: Load bucket heads (now L1/L2 hot) and prefetch 1st BPKeyValue node in parallel
	for (uint32 k = 0u; k < inCount; ++k)
	{
		const uint32 off = mContactManager.GetBodyPairBucketHeadOffset(hashes[k]);
		bucket_offs[k] = off;
		if (off != uint32(-1))
			PlayForgePrefetch(mContactManager.GetBodyPairNodePtr(off));
	}

	// Stage 3: Resolve BPKeyValue pointers (now L1/L2 hot) and prefetch CachedManifold + MotionProperties lines in parallel
	for (uint32 k = 0u; k < inCount; ++k)
	{
		const void *mf_ptr = nullptr;
		const void *kv = (bucket_offs[k] != uint32(-1))
			? mContactManager.FindBodyPairFromOffset(canon_keys[k], bucket_offs[k], mf_ptr)
			: nullptr;
		pre_finds[k] = { hashes[k], kv };
		if (mf_ptr != nullptr)
		{
			PlayForgePrefetch(mf_ptr);
			PlayForgePrefetch(reinterpret_cast<const char *>(mf_ptr) + 64);
			PlayForgePrefetch(reinterpret_cast<const char *>(mf_ptr) + 128);
			PlayForgePrefetch(reinterpret_cast<const char *>(bodies_a[k]) + 128);
			PlayForgePrefetch(reinterpret_cast<const char *>(bodies_b[k]) + 128);
		}
	}

	// Stage 4: Execute narrow phase with BodyA/B, BPKeyValue, and CachedManifold already hot in L1/L2
	for (uint32 k = 0u; k < inCount; ++k)
		ProcessBodyPair(ioContactAllocator, inPairs[k], &pre_finds[k]);
}

void PhysicsSystem::ProcessBodyPair(ContactAllocator &ioContactAllocator, const BodyPair &inBodyPair, const PreFindPair *inPreFind)
{
	JPH_PROFILE_FUNCTION();

	// Fetch body pair
	Body *body1 = &mBodyManager.GetBody(inBodyPair.mBodyA);
	Body *body2 = &mBodyManager.GetBody(inBodyPair.mBodyB);
	JPH_ASSERT(body1->IsActive());

	JPH_DET_LOG("ProcessBodyPair: id1: " << inBodyPair.mBodyA << " id2: " << inBodyPair.mBodyB << " p1: " << body1->GetCenterOfMassPosition() << " p2: " << body2->GetCenterOfMassPosition() << " r1: " << body1->GetRotation() << " r2: " << body2->GetRotation());

	// Check for soft bodies
	if (body2->IsSoftBody())
	{
		// If the 2nd body is a soft body and not active, we activate it now
		if (!body2->IsActive())
			mBodyManager.ActivateBodies(&inBodyPair.mBodyB, 1);

		// Soft body processing is done later in the pipeline
		return;
	}

	// Ensure that body1 has the higher motion type (i.e. dynamic trumps kinematic), this ensures that we do the collision detection in the space of a moving body,
	// which avoids accuracy problems when testing a very large static object against a small dynamic object
	// Ensure that body1 id < body2 id when motion types are the same.
	if (body1->GetMotionType() < body2->GetMotionType()
		|| (body1->GetMotionType() == body2->GetMotionType() && inBodyPair.mBodyB < inBodyPair.mBodyA))
		std::swap(body1, body2);

	// Stage 5B-2: Quiet-Boundary Partial Sleep - if a quietly settling active dynamic body touches a sleeping dynamic body,
	// keep the sleeping body asleep as a temporary static boundary instead of triggering a domino wake-up cascade across the whole pile.
	BodyID quiet_static_id;
	if (mPhysicsSettings.mAllowSleeping
		&& (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 32) != 0
		&& body1->IsDynamic() && body2->IsDynamic()
		&& (body1->IsActive() != body2->IsActive())
		&& !body1->IsSensor() && !body2->IsSensor())
	{
		const Body *active_b = body1->IsActive() ? body1 : body2;
		const Body *sleep_b = body1->IsActive() ? body2 : body1;
		const MotionProperties *amp = active_b->GetMotionPropertiesUnchecked();
		const float dt_g = (mPreviousStepDeltaTime > 0.0f) ? mPreviousStepDeltaTime : (1.0f / 60.0f);
		const Vec3 v_pre = amp->GetLinearVelocity() - (amp->GetGravityFactor() * dt_g) * mGravity;
		const Vec3 w_cur = amp->GetAngularVelocity();
		// Support-removal guard: if the sleeping body rests above an active body moving downward, wake it immediately so it never floats.
		const bool support_drop = (sleep_b->GetCenterOfMassPosition().GetY() > active_b->GetCenterOfMassPosition().GetY() + 0.05f)
			&& (v_pre.GetY() < -0.05f);
		if (!support_drop && v_pre.LengthSq() <= 0.0625f && w_cur.LengthSq() <= 0.16f)
			quiet_static_id = sleep_b->GetID();
	}
	struct QuietStaticScopeGuard
	{
		ContactAllocator &alloc;
		~QuietStaticScopeGuard() { alloc.mQuietStaticBodyID = BodyID(); }
	};
	ioContactAllocator.mQuietStaticBodyID = quiet_static_id;
	QuietStaticScopeGuard quiet_guard { ioContactAllocator };

	// Check if the contact points from the previous frame are reusable and if so copy them
	const bool track_stats = g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed);
	const bool pf_prof_np = false; // Keep Profile=1 distortion-free (coarse step/phase wall clocks only!)
	const auto np_t0 = track_stats ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
	g_playforge_gsk_tls.has_warm_axis = false;
	g_playforge_gsk_tls.has_out_axis = false;

	bool pair_handled = false, constraint_created = false;
	bool skip_cache_probe = false;
	bool skip_miss_sep_write = false;
	bool has_box_dv_sq = false;
	float box_dv_sq = 0.0f;
	const int pf_s10 = g_playforge_stage10_flags.load(std::memory_order_relaxed);
	const int pf_s11 = g_playforge_stage11_flags.load(std::memory_order_relaxed);
	if (!(body1->IsSensor() || body2->IsSensor()))
	{
		// PlayForge v7-2: Read cached shape subtype directly from Body padding (zero cold Shape dereferences on Box/Sphere/Capsule cache hits!)
		const EShapeSubType raw_st1 = body1->GetCachedShapeSubType();
		const EShapeSubType raw_st2 = body2->GetCachedShapeSubType();
		// PlayForge v7-27: When inPreFind != nullptr, the hash lookup is already resolved & L1-hot, so skip the 2x MotionProperties
		// velocity reads (eliminates ~208k cold MotionProperties reads/frame on #90; cache miss still populates cache_ctx delta for reuse!).
		if (inPreFind == nullptr
			&& (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 16) != 0
			&& raw_st1 == EShapeSubType::Box
			&& raw_st2 == EShapeSubType::Box)
		{
			// Stage 9B-2 / Stage 10A-2: When conservative separation margin + persistent manifolds are active (stage10 bit 1),
			// only bypass cache probe on very fast free-falling pairs (> 2 m/s), so settling/separating pairs get 15ns margin hits!
			const MotionProperties *mp1 = body1->GetMotionPropertiesUnchecked();
			const MotionProperties *mp2 = body2->GetMotionPropertiesUnchecked();
			const Vec3 v1 = mp1 != nullptr ? mp1->GetLinearVelocity() : Vec3::sZero();
			const Vec3 v2 = mp2 != nullptr ? mp2->GetLinearVelocity() : Vec3::sZero();
			const Vec3 dv = v1 - v2;
			box_dv_sq = dv.LengthSq();
			has_box_dv_sq = true;
			if ((pf_s10 & 2) != 0)
			{
				if (box_dv_sq > 4.0f)
				{
					skip_cache_probe = true;
				}
				else
				{
					const Vec3 w1 = mp1 != nullptr ? mp1->GetAngularVelocity() : Vec3::sZero();
					const Vec3 w2 = mp2 != nullptr ? mp2->GetAngularVelocity() : Vec3::sZero();
					if ((w1 - w2).LengthSq() > 64.0f)
						skip_cache_probe = true;
				}
			}
			else
			{
				const Vec3 w1 = mp1 != nullptr ? mp1->GetAngularVelocity() : Vec3::sZero();
				const Vec3 w2 = mp2 != nullptr ? mp2->GetAngularVelocity() : Vec3::sZero();
				if (dv.LengthSq() > 0.09f || (w1 - w2).LengthSq() > 16.0f)
					skip_cache_probe = true;
			}
		}
		else if ((pf_s11 & 2) != 0
			&& !body1->IsCachedMeshShape()
			&& !body2->IsCachedMeshShape()
			&& (raw_st1 == EShapeSubType::ConvexHull || raw_st2 == EShapeSubType::ConvexHull))
		{
			const uint8_t passthrough_sub = g_playforge_passthrough_decorated_subtype.load(std::memory_order_relaxed);
			const Shape *raw_s1 = body1->GetShape();
			const Shape *raw_s2 = body2->GetShape();
			while (raw_s1->GetType() == EShapeType::Decorated && uint8_t(raw_s1->GetSubType()) == passthrough_sub)
				raw_s1 = static_cast<const DecoratedShape *>(raw_s1)->GetInnerShape();
			while (raw_s2->GetType() == EShapeType::Decorated && uint8_t(raw_s2->GetSubType()) == passthrough_sub)
				raw_s2 = static_cast<const DecoratedShape *>(raw_s2)->GetInnerShape();
			// Stage 11B: Pre-cache O(1) conservative bounding-sphere (3ns) & tight enclosing-capsule (12ns) reject!
			// Skips 79ns LockFreeHashMap::Find + Mat44 + OrientedBox on wide misses while preserving 100% of cache & GSK warm-start on close pairs.
			const float max_sep = mPhysicsSettings.mSpeculativeContactDistance;
			const Vec3 delta_pos = Vec3(body2->GetCenterOfMassPosition() - body1->GetCenterOfMassPosition());
			const float d2 = delta_pos.LengthSq();
			auto pt_seg_d2 = [](Vec3Arg p, Vec3Arg c, Vec3Arg u, float h) -> float {
				const Vec3 dp = p - c;
				const float s = Clamp(dp.Dot(u), -h, h);
				return (dp - u * s).LengthSq();
			};
			auto seg_seg_d2 = [](Vec3Arg c1, Vec3Arg u1, float h1, Vec3Arg c2, Vec3Arg u2, float h2) -> float {
				const Vec3 dc = c2 - c1;
				const float b = u1.Dot(u2);
				const float e1 = u1.Dot(dc);
				const float e2 = u2.Dot(dc);
				const float denom = 1.0f - b * b;
				float s, t;
				if (denom > 1.0e-5f)
				{
					s = Clamp((e1 - b * e2) / denom, -h1, h1);
					t = b * s - e2;
					if (t < -h2) { t = -h2; s = Clamp(e1 + b * t, -h1, h1); }
					else if (t > h2) { t = h2; s = Clamp(e1 + b * t, -h1, h1); }
				}
				else
				{
					const float s0 = e1 - b * h2, s1 = e1 + b * h2;
					const float lo = max(-h1, min(s0, s1)), hi = min(h1, max(s0, s1));
					s = (lo <= hi) ? (0.5f * (lo + hi)) : Clamp(e1, -h1, h1);
					t = Clamp(b * s - e2, -h2, h2);
				}
				return (dc + u2 * t - u1 * s).LengthSq();
			};

			if (raw_st1 == EShapeSubType::ConvexHull && raw_st2 == EShapeSubType::ConvexHull)
			{
				const ConvexHullShape *h1 = static_cast<const ConvexHullShape *>(raw_s1);
				const ConvexHullShape *h2 = static_cast<const ConvexHullShape *>(raw_s2);
				const float r_sum = h1->GetBoundingRadius() + h2->GetBoundingRadius() + max_sep;
				if (!(d2 <= r_sum * r_sum))
					return;
				if (h1->HasTightCapsule() && h2->HasTightCapsule())
				{
					const Quat q1 = body1->GetRotation();
					const Quat q2 = body2->GetRotation();
					const float cap_d2 = seg_seg_d2(
						q1 * h1->GetCapsuleCenter(), q1 * h1->GetCapsuleAxis(), h1->GetCapsuleHalfLen(),
						delta_pos + q2 * h2->GetCapsuleCenter(), q2 * h2->GetCapsuleAxis(), h2->GetCapsuleHalfLen());
					const float cap_r = h1->GetCapsuleRadius() + h2->GetCapsuleRadius() + max_sep;
					if (!(cap_d2 <= cap_r * cap_r))
						return;
					skip_miss_sep_write = true;
				}
				else if (h1->HasTightCapsule())
				{
					const Quat q1 = body1->GetRotation();
					const float cap_d2 = pt_seg_d2(delta_pos, q1 * h1->GetCapsuleCenter(), q1 * h1->GetCapsuleAxis(), h1->GetCapsuleHalfLen());
					const float cap_r = h1->GetCapsuleRadius() + h2->GetBoundingRadius() + max_sep;
					if (!(cap_d2 <= cap_r * cap_r))
						return;
				}
				else if (h2->HasTightCapsule())
				{
					const Quat q2 = body2->GetRotation();
					const float cap_d2 = pt_seg_d2(Vec3::sZero(), delta_pos + q2 * h2->GetCapsuleCenter(), q2 * h2->GetCapsuleAxis(), h2->GetCapsuleHalfLen());
					const float cap_r = h1->GetBoundingRadius() + h2->GetCapsuleRadius() + max_sep;
					if (!(cap_d2 <= cap_r * cap_r))
						return;
				}
			}
			else if ((raw_st1 == EShapeSubType::ConvexHull && raw_st2 == EShapeSubType::Sphere)
				|| (raw_st1 == EShapeSubType::Sphere && raw_st2 == EShapeSubType::ConvexHull))
			{
				const bool h_is_1 = (raw_st1 == EShapeSubType::ConvexHull);
				const ConvexHullShape *h = static_cast<const ConvexHullShape *>(h_is_1 ? raw_s1 : raw_s2);
				const SphereShape *sp = static_cast<const SphereShape *>(h_is_1 ? raw_s2 : raw_s1);
				const float r_sum = h->GetBoundingRadius() + sp->GetRadius() + max_sep;
				if (!(d2 <= r_sum * r_sum))
					return;
				if (h->HasTightCapsule())
				{
					const Quat qh = (h_is_1 ? body1 : body2)->GetRotation();
					const Vec3 sp_rel = h_is_1 ? delta_pos : -delta_pos;
					const float cap_d2 = pt_seg_d2(sp_rel, qh * h->GetCapsuleCenter(), qh * h->GetCapsuleAxis(), h->GetCapsuleHalfLen());
					const float cap_r = h->GetCapsuleRadius() + sp->GetRadius() + max_sep;
					if (!(cap_d2 <= cap_r * cap_r))
						return;
				}
			}
			else if ((raw_st1 == EShapeSubType::ConvexHull && raw_st2 == EShapeSubType::Capsule)
				|| (raw_st1 == EShapeSubType::Capsule && raw_st2 == EShapeSubType::ConvexHull))
			{
				const bool h_is_1 = (raw_st1 == EShapeSubType::ConvexHull);
				const ConvexHullShape *h = static_cast<const ConvexHullShape *>(h_is_1 ? raw_s1 : raw_s2);
				const CapsuleShape *cap = static_cast<const CapsuleShape *>(h_is_1 ? raw_s2 : raw_s1);
				const float r_sum = h->GetBoundingRadius() + cap->GetHalfHeightOfCylinder() + cap->GetRadius() + max_sep;
				if (!(d2 <= r_sum * r_sum))
					return;
				if (h->HasTightCapsule())
				{
					const Quat qh = (h_is_1 ? body1 : body2)->GetRotation();
					const Quat qc = (h_is_1 ? body2 : body1)->GetRotation();
					const Vec3 cap_rel = h_is_1 ? delta_pos : -delta_pos;
					const float cap_d2 = seg_seg_d2(
						qh * h->GetCapsuleCenter(), qh * h->GetCapsuleAxis(), h->GetCapsuleHalfLen(),
						cap_rel, qc.RotateAxisY(), cap->GetHalfHeightOfCylinder());
					const float cap_r = h->GetCapsuleRadius() + cap->GetRadius() + max_sep;
					if (!(cap_d2 <= cap_r * cap_r))
						return;
				}
			}
		}
	}
	ContactConstraintManager::BodyPairCacheContext cache_ctx;
	cache_ctx.mSwapped = !(body1->GetID() < body2->GetID());
	if (inPreFind != nullptr)
	{
		cache_ctx.mHash = inPreFind->mHash;
		cache_ctx.mHasHash = true;
		cache_ctx.mPreFoundKV = inPreFind->mKV;
		cache_ctx.mHasPreFind = true;
	}
	if (!skip_cache_probe && mPhysicsSettings.mUseBodyPairContactCache && !(body1->IsCollisionCacheInvalid() || body2->IsCollisionCacheInvalid()))
		mContactManager.GetContactsFromCache(ioContactAllocator, *body1, *body2, pair_handled, constraint_created, &cache_ctx);

	if (pf_prof_np)
	{
		const auto cache_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - np_t0).count();
		g_playforge_find_breakdown.cache_ns.fetch_add((uint64_t)cache_ns, std::memory_order_relaxed);
		g_playforge_find_breakdown.bp_pairs.fetch_add(1u, std::memory_order_relaxed);
		if (pair_handled)
			g_playforge_find_breakdown.cache_hits.fetch_add(1u, std::memory_order_relaxed);
		else
			g_playforge_find_breakdown.cache_misses.fetch_add(1u, std::memory_order_relaxed);
	}

	if (track_stats)
	{
		g_playforge_gsk_stats.pair_total.fetch_add(1, std::memory_order_relaxed);
		if (pair_handled)
			g_playforge_gsk_stats.pair_cache_hits.fetch_add(1, std::memory_order_relaxed);
		else
			g_playforge_gsk_stats.pair_cache_misses.fetch_add(1, std::memory_order_relaxed);
	}

	// If the cache hasn't handled this body pair do actual collision detection
	if (!pair_handled)
	{
	#ifdef JPH_TRACK_SIMULATION_STATS
		uint64 start_ticks = GetProcessorTickCount();
	#endif

		// Stage 8C-1: Lazy AddBodyPair avoids LockFreeHashMap::Create atomic CAS + Quat delta on OBB-rejected direct collider misses
		const bool lazy_add_pair = (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 16) != 0;
		ContactConstraintManager::BodyPairHandle body_pair_handle = nullptr;
		auto ensure_body_pair = [&]() -> bool {
			if (body_pair_handle == nullptr)
				body_pair_handle = mContactManager.AddBodyPair(ioContactAllocator, *body1, *body2, &cache_ctx);
			return body_pair_handle != nullptr;
		};
		if (!lazy_add_pair)
		{
			if (!ensure_body_pair())
				return; // Out of cache space
		}

		// Stage 5C-1, Stage 6C & Stage 7B: Direct analytical/stackless fast-paths (Box/Capsule/Sphere/ConvexHull)
		// bypassing ReductionCollideShapeCollector, UserData DecoratedShape dispatch, and 16.6KB SupportBuffer.
		const auto pf_col_t0 = pf_prof_np ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
		bool used_direct = false;
		const int pf_s5 = g_playforge_stage5_flags.load(std::memory_order_relaxed);
		const int pf_s6 = g_playforge_stage6_flags.load(std::memory_order_relaxed);
		const int pf_s7 = g_playforge_stage7_flags.load(std::memory_order_relaxed);
		if (((pf_s5 & 16) != 0 || (pf_s6 & 4) != 0 || (pf_s7 & (4 | 16)) != 0)
			&& !(body1->IsSensor() || body2->IsSensor())
			&& mSimShapeFilter == nullptr
			&& g_playforge_default_non_sensor_collide.load(std::memory_order_relaxed)
			&& g_playforge_skip_contact_validate.load(std::memory_order_relaxed))
		{
			const uint8_t passthrough_sub = g_playforge_passthrough_decorated_subtype.load(std::memory_order_relaxed);
			const Shape *s1 = body1->GetShape();
			if ((uint8_t)s1->GetSubType() == passthrough_sub)
				s1 = static_cast<const DecoratedShape *>(s1)->GetInnerShape();
			const Shape *s2 = body2->GetShape();
			if ((uint8_t)s2->GetSubType() == passthrough_sub)
				s2 = static_cast<const DecoratedShape *>(s2)->GetInnerShape();

			const EShapeSubType st1 = s1->GetSubType();
			const EShapeSubType st2 = s2->GetSubType();

			if (st1 == EShapeSubType::Box && st2 == EShapeSubType::Box
				&& (pf_s5 & 16) != 0
				&& (g_playforge_stage4_flags.load(std::memory_order_relaxed) & 8) != 0)
			{
				used_direct = true;
				const RVec3 offset = body1->GetCenterOfMassPosition();
				ContactManifold manifold;
				bool box_hit = false;
				if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 16) != 0)
				{
					const Vec3 delta_pos = Vec3(body2->GetCenterOfMassPosition() - offset);
					float sep_margin = 0.0f;
					Vec3 swap_t;
					Quat swap_q;
					bool swap_valid = false;
					Vec3 *rel_t_ptr = nullptr;
					Quat *rel_q_ptr = nullptr;
					bool *rel_valid_ptr = nullptr;
					if (!cache_ctx.mSwapped)
					{
						rel_t_ptr = &cache_ctx.mDeltaPos;
						rel_q_ptr = &cache_ctx.mDeltaRot;
						rel_valid_ptr = &cache_ctx.mHasDelta;
					}
					else if (cache_ctx.mHasDelta)
					{
						swap_q = cache_ctx.mDeltaRot.Conjugated();
						swap_t = -(swap_q * cache_ctx.mDeltaPos);
						swap_valid = true;
						rel_t_ptr = &swap_t;
						rel_q_ptr = &swap_q;
						rel_valid_ptr = &swap_valid;
					}
					box_hit = BoxShape::sCollideBoxVsBoxDirectQuat(
						static_cast<const BoxShape *>(s1),
						static_cast<const BoxShape *>(s2),
						body1->GetRotation(),
						body2->GetRotation(),
						delta_pos,
						mPhysicsSettings.mSpeculativeContactDistance,
						mPhysicsSettings.mSpeculativeContactDistance + mPhysicsSettings.mManifoldTolerance,
						offset,
						manifold,
						((pf_s10 & 2) != 0 && !skip_cache_probe) ? &sep_margin : nullptr,
						rel_t_ptr,
						rel_q_ptr,
						rel_valid_ptr);
					if (!box_hit && (pf_s10 & 2) != 0 && !skip_cache_probe && sep_margin > 0.005f)
					{
						bool allow_sep_write = (cache_ctx.mLiveEntry != nullptr);
						if (!allow_sep_write)
						{
							if (!has_box_dv_sq)
							{
								const MotionProperties *mp1 = body1->GetMotionPropertiesUnchecked();
								const MotionProperties *mp2 = body2->GetMotionPropertiesUnchecked();
								const Vec3 v1 = mp1 != nullptr ? mp1->GetLinearVelocity() : Vec3::sZero();
								const Vec3 v2 = mp2 != nullptr ? mp2->GetLinearVelocity() : Vec3::sZero();
								box_dv_sq = (v1 - v2).LengthSq();
								has_box_dv_sq = true;
							}
							allow_sep_write = (box_dv_sq <= 0.25f);
						}
						if (allow_sep_write && ensure_body_pair())
							mContactManager.SetBodyPairSepMargin(body_pair_handle, sep_margin);
					}
				}
				else
				{
					const Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
					const Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
					box_hit = BoxShape::sCollideBoxVsBoxDirect(
						static_cast<const BoxShape *>(s1),
						static_cast<const BoxShape *>(s2),
						transform1,
						transform2,
						mPhysicsSettings.mSpeculativeContactDistance,
						mPhysicsSettings.mSpeculativeContactDistance + mPhysicsSettings.mManifoldTolerance,
						offset,
						manifold);
				}
				if (box_hit)
				{
					if (!ensure_body_pair())
						return;
					constraint_created |= mContactManager.AddContactConstraint(ioContactAllocator, body_pair_handle, *body1, *body2, manifold, &cache_ctx);
				}
			}
			else if ((pf_s7 & (4 | 16)) != 0
				&& ((st1 == EShapeSubType::ConvexHull && (st2 == EShapeSubType::ConvexHull || st2 == EShapeSubType::Box))
					|| (st1 == EShapeSubType::Box && st2 == EShapeSubType::ConvexHull)))
			{
				const RVec3 offset = body1->GetCenterOfMassPosition();
				const float max_sep = mPhysicsSettings.mSpeculativeContactDistance;

				if ((pf_s7 & 16) != 0)
				{
					const float man_tol = max_sep + mPhysicsSettings.mManifoldTolerance;
					ContactManifold manifold;
					int res = -1;
					float ch_sep_margin = 0.0f;
					float *ch_sep_ptr = ((pf_s10 & 10) == 10 && !skip_miss_sep_write) ? &ch_sep_margin : nullptr;
					if (st1 == EShapeSubType::ConvexHull && st2 == EShapeSubType::ConvexHull)
					{
						if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 16) != 0)
						{
							const Vec3 delta_pos = Vec3(body2->GetCenterOfMassPosition() - offset);
							Vec3 swap_t;
							Quat swap_q;
							bool swap_valid = false;
							Vec3 *rel_t_ptr = nullptr;
							Quat *rel_q_ptr = nullptr;
							bool *rel_valid_ptr = nullptr;
							if (!cache_ctx.mSwapped)
							{
								rel_t_ptr = &cache_ctx.mDeltaPos;
								rel_q_ptr = &cache_ctx.mDeltaRot;
								rel_valid_ptr = &cache_ctx.mHasDelta;
							}
							else if (cache_ctx.mHasDelta)
							{
								swap_q = cache_ctx.mDeltaRot.Conjugated();
								swap_t = -(swap_q * cache_ctx.mDeltaPos);
								swap_valid = true;
								rel_t_ptr = &swap_t;
								rel_q_ptr = &swap_q;
								rel_valid_ptr = &swap_valid;
							}
							res = ConvexHullShape::sCollideConvexHullVsConvexHullDirectQuat(
								static_cast<const ConvexHullShape *>(s1),
								static_cast<const ConvexHullShape *>(s2),
								body1->GetRotation(),
								body2->GetRotation(),
								delta_pos,
								max_sep,
								cDefaultCollisionTolerance,
								cDefaultPenetrationTolerance,
								man_tol,
								offset,
								manifold,
								ch_sep_ptr,
								rel_t_ptr,
								rel_q_ptr,
								rel_valid_ptr);
						}
						else
						{
							const Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
							const Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
							res = ConvexHullShape::sCollideConvexHullVsConvexHullDirect(
								static_cast<const ConvexHullShape *>(s1),
								static_cast<const ConvexHullShape *>(s2),
								transform1,
								transform2,
								max_sep,
								cDefaultCollisionTolerance,
								cDefaultPenetrationTolerance,
								man_tol,
								offset,
								manifold);
						}
					}
					else if (st1 == EShapeSubType::ConvexHull && st2 == EShapeSubType::Box)
					{
						if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 16) != 0)
						{
							const Vec3 delta_pos = Vec3(body2->GetCenterOfMassPosition() - offset);
							Vec3 swap_t;
							Quat swap_q;
							bool swap_valid = false;
							Vec3 *rel_t_ptr = nullptr;
							Quat *rel_q_ptr = nullptr;
							bool *rel_valid_ptr = nullptr;
							if (!cache_ctx.mSwapped)
							{
								rel_t_ptr = &cache_ctx.mDeltaPos;
								rel_q_ptr = &cache_ctx.mDeltaRot;
								rel_valid_ptr = &cache_ctx.mHasDelta;
							}
							else if (cache_ctx.mHasDelta)
							{
								swap_q = cache_ctx.mDeltaRot.Conjugated();
								swap_t = -(swap_q * cache_ctx.mDeltaPos);
								swap_valid = true;
								rel_t_ptr = &swap_t;
								rel_q_ptr = &swap_q;
								rel_valid_ptr = &swap_valid;
							}
							res = ConvexHullShape::sCollideConvexHullVsBoxDirectQuat(
								static_cast<const ConvexHullShape *>(s1),
								static_cast<const BoxShape *>(s2),
								body1->GetRotation(),
								body2->GetRotation(),
								delta_pos,
								false,
								max_sep,
								cDefaultCollisionTolerance,
								cDefaultPenetrationTolerance,
								man_tol,
								offset,
								manifold,
								ch_sep_ptr,
								rel_t_ptr,
								rel_q_ptr,
								rel_valid_ptr);
						}
						else
						{
							const Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
							const Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
							res = ConvexHullShape::sCollideConvexHullVsBoxDirect(
								static_cast<const ConvexHullShape *>(s1),
								static_cast<const BoxShape *>(s2),
								transform1,
								transform2,
								false,
								max_sep,
								cDefaultCollisionTolerance,
								cDefaultPenetrationTolerance,
								man_tol,
								offset,
								manifold,
								ch_sep_ptr);
						}
					}
					else
					{
						if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 16) != 0)
						{
							const Vec3 hull_to_box = Vec3(offset - body2->GetCenterOfMassPosition());
							Vec3 swap_t;
							Quat swap_q;
							bool swap_valid = false;
							Vec3 *rel_t_ptr = nullptr;
							Quat *rel_q_ptr = nullptr;
							bool *rel_valid_ptr = nullptr;
							if (cache_ctx.mSwapped)
							{
								rel_t_ptr = &cache_ctx.mDeltaPos;
								rel_q_ptr = &cache_ctx.mDeltaRot;
								rel_valid_ptr = &cache_ctx.mHasDelta;
							}
							else if (cache_ctx.mHasDelta)
							{
								swap_q = cache_ctx.mDeltaRot.Conjugated();
								swap_t = -(swap_q * cache_ctx.mDeltaPos);
								swap_valid = true;
								rel_t_ptr = &swap_t;
								rel_q_ptr = &swap_q;
								rel_valid_ptr = &swap_valid;
							}
							res = ConvexHullShape::sCollideConvexHullVsBoxDirectQuat(
								static_cast<const ConvexHullShape *>(s2),
								static_cast<const BoxShape *>(s1),
								body2->GetRotation(),
								body1->GetRotation(),
								hull_to_box,
								true,
								max_sep,
								cDefaultCollisionTolerance,
								cDefaultPenetrationTolerance,
								man_tol,
								offset,
								manifold,
								ch_sep_ptr,
								rel_t_ptr,
								rel_q_ptr,
								rel_valid_ptr);
						}
						else
						{
							const Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
							const Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
							res = ConvexHullShape::sCollideConvexHullVsBoxDirect(
								static_cast<const ConvexHullShape *>(s2),
								static_cast<const BoxShape *>(s1),
								transform2,
								transform1,
								true,
								max_sep,
								cDefaultCollisionTolerance,
								cDefaultPenetrationTolerance,
								man_tol,
								offset,
								manifold,
								ch_sep_ptr);
						}
					}

					if (res >= 0)
					{
						used_direct = true;
						if (res == 1)
						{
							if (!ensure_body_pair())
								return;
							constraint_created |= mContactManager.AddContactConstraint(ioContactAllocator, body_pair_handle, *body1, *body2, manifold, &cache_ctx);
						}
						else if (ch_sep_margin > 0.005f)
						{
							if (ensure_body_pair())
								mContactManager.SetBodyPairSepMargin(body_pair_handle, ch_sep_margin);
						}
					}
				}
				else
				{
					// Pure Stage 7B-1 1-axis early-out without 7B-3 direct collider
					const Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
					const Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
					bool separated = false;
					if (st1 == EShapeSubType::ConvexHull && st2 == EShapeSubType::ConvexHull)
						separated = ConvexHullShape::sEarlyOutConvexHullVsConvexHull(static_cast<const ConvexHullShape *>(s1), static_cast<const ConvexHullShape *>(s2), transform1, transform2, max_sep);
					else if (st1 == EShapeSubType::ConvexHull && st2 == EShapeSubType::Box)
						separated = ConvexHullShape::sEarlyOutConvexHullVsBox(static_cast<const ConvexHullShape *>(s1), static_cast<const BoxShape *>(s2), transform1, transform2, false, max_sep);
					else
						separated = ConvexHullShape::sEarlyOutConvexHullVsBox(static_cast<const ConvexHullShape *>(s2), static_cast<const BoxShape *>(s1), transform2, transform1, true, max_sep);

					if (separated)
						used_direct = true;
				}
			}
			else if ((g_playforge_stage11_flags.load(std::memory_order_relaxed) & 1) != 0
				&& ((st1 == EShapeSubType::ConvexHull && (st2 == EShapeSubType::Sphere || st2 == EShapeSubType::Capsule))
					|| ((st1 == EShapeSubType::Sphere || st1 == EShapeSubType::Capsule) && st2 == EShapeSubType::ConvexHull)))
			{
				const RVec3 offset = body1->GetCenterOfMassPosition();
				const float max_sep = mPhysicsSettings.mSpeculativeContactDistance;
				const float man_tol = max_sep + mPhysicsSettings.mManifoldTolerance;
				ContactManifold manifold;
				int res = -1;
				float ch_sep_margin = 0.0f;
				float *ch_sep_ptr = ((pf_s10 & 2) != 0 && !skip_miss_sep_write) ? &ch_sep_margin : nullptr;
				const Vec3 delta_1_to_2 = Vec3(body2->GetCenterOfMassPosition() - offset);

				if (st1 == EShapeSubType::ConvexHull && st2 == EShapeSubType::Sphere)
				{
					res = ConvexHullShape::sCollideConvexHullVsSphereDirect(
						static_cast<const ConvexHullShape *>(s1),
						static_cast<const SphereShape *>(s2),
						body1->GetRotation(),
						delta_1_to_2,
						false,
						max_sep,
						cDefaultCollisionTolerance,
						cDefaultPenetrationTolerance,
						offset,
						manifold,
						ch_sep_ptr);
				}
				else if (st1 == EShapeSubType::Sphere && st2 == EShapeSubType::ConvexHull)
				{
					res = ConvexHullShape::sCollideConvexHullVsSphereDirect(
						static_cast<const ConvexHullShape *>(s2),
						static_cast<const SphereShape *>(s1),
						body2->GetRotation(),
						-delta_1_to_2,
						true,
						max_sep,
						cDefaultCollisionTolerance,
						cDefaultPenetrationTolerance,
						offset,
						manifold,
						ch_sep_ptr);
				}
				else if (st1 == EShapeSubType::ConvexHull && st2 == EShapeSubType::Capsule)
				{
					res = ConvexHullShape::sCollideConvexHullVsCapsuleDirect(
						static_cast<const ConvexHullShape *>(s1),
						static_cast<const CapsuleShape *>(s2),
						body1->GetRotation(),
						body2->GetRotation(),
						delta_1_to_2,
						false,
						max_sep,
						cDefaultCollisionTolerance,
						cDefaultPenetrationTolerance,
						man_tol,
						offset,
						manifold,
						ch_sep_ptr);
				}
				else
				{
					res = ConvexHullShape::sCollideConvexHullVsCapsuleDirect(
						static_cast<const ConvexHullShape *>(s2),
						static_cast<const CapsuleShape *>(s1),
						body2->GetRotation(),
						body1->GetRotation(),
						-delta_1_to_2,
						true,
						max_sep,
						cDefaultCollisionTolerance,
						cDefaultPenetrationTolerance,
						man_tol,
						offset,
						manifold,
						ch_sep_ptr);
				}

				if (res >= 0)
				{
					used_direct = true;
					if (res == 1)
					{
						if (!ensure_body_pair())
							return;
						constraint_created |= mContactManager.AddContactConstraint(ioContactAllocator, body_pair_handle, *body1, *body2, manifold);
					}
					else if (ch_sep_margin > 0.005f)
					{
						if (ensure_body_pair())
							mContactManager.SetBodyPairSepMargin(body_pair_handle, ch_sep_margin);
					}
				}
			}
			else if ((pf_s6 & 4) != 0
				&& (st1 == EShapeSubType::Capsule || st1 == EShapeSubType::Sphere || st1 == EShapeSubType::Box)
				&& (st2 == EShapeSubType::Capsule || st2 == EShapeSubType::Sphere || st2 == EShapeSubType::Box)
				&& !(st1 == EShapeSubType::Box && st2 == EShapeSubType::Box))
			{
				const RVec3 offset = body1->GetCenterOfMassPosition();
				const Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
				const Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();
				const float max_sep = mPhysicsSettings.mSpeculativeContactDistance;
				const float man_tol = max_sep + mPhysicsSettings.mManifoldTolerance;
				ContactManifold manifold;
				int res = -1; // -1 = fallback, 0 = miss, 1 = hit

				if (st1 == EShapeSubType::Capsule && st2 == EShapeSubType::Capsule)
				{
					res = sCollideCapsuleVsCapsuleDirect(static_cast<const CapsuleShape *>(s1), static_cast<const CapsuleShape *>(s2), transform1, transform2, max_sep, man_tol, offset, manifold) ? 1 : 0;
				}
				else if (st1 == EShapeSubType::Capsule && st2 == EShapeSubType::Box)
				{
					res = sCollideCapsuleVsBoxDirect(static_cast<const CapsuleShape *>(s1), static_cast<const BoxShape *>(s2), transform1, transform2, false, max_sep, man_tol, offset, manifold);
				}
				else if (st1 == EShapeSubType::Box && st2 == EShapeSubType::Capsule)
				{
					res = sCollideCapsuleVsBoxDirect(static_cast<const CapsuleShape *>(s2), static_cast<const BoxShape *>(s1), transform2, transform1, true, max_sep, man_tol, offset, manifold);
				}
				else if (st1 == EShapeSubType::Sphere && st2 == EShapeSubType::Sphere)
				{
					res = sCollideSphereVsSphereDirect(static_cast<const SphereShape *>(s1), static_cast<const SphereShape *>(s2), transform2, max_sep, offset, manifold) ? 1 : 0;
				}
				else if (st1 == EShapeSubType::Sphere && st2 == EShapeSubType::Capsule)
				{
					res = sCollideSphereVsCapsuleDirect(static_cast<const SphereShape *>(s1), static_cast<const CapsuleShape *>(s2), transform1, transform2, false, max_sep, offset, manifold) ? 1 : 0;
				}
				else if (st1 == EShapeSubType::Capsule && st2 == EShapeSubType::Sphere)
				{
					res = sCollideSphereVsCapsuleDirect(static_cast<const SphereShape *>(s2), static_cast<const CapsuleShape *>(s1), transform2, transform1, true, max_sep, offset, manifold) ? 1 : 0;
				}
				else if (st1 == EShapeSubType::Sphere && st2 == EShapeSubType::Box)
				{
					res = sCollideSphereVsBoxDirect(static_cast<const SphereShape *>(s1), static_cast<const BoxShape *>(s2), transform1, transform2, false, max_sep, offset, manifold);
				}
				else if (st1 == EShapeSubType::Box && st2 == EShapeSubType::Sphere)
				{
					res = sCollideSphereVsBoxDirect(static_cast<const SphereShape *>(s2), static_cast<const BoxShape *>(s1), transform2, transform1, true, max_sep, offset, manifold);
				}

				if (res >= 0)
				{
					used_direct = true;
					if (res == 1)
					{
						if (!ensure_body_pair())
							return;
						constraint_created |= mContactManager.AddContactConstraint(ioContactAllocator, body_pair_handle, *body1, *body2, manifold);
					}
				}
			}
		}

		if (used_direct)
		{
			if (pf_prof_np)
			{
				const auto col_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - pf_col_t0).count();
				g_playforge_find_breakdown.direct_ns.fetch_add((uint64_t)col_ns, std::memory_order_relaxed);
				g_playforge_find_breakdown.direct_calls.fetch_add(1u, std::memory_order_relaxed);
				if (constraint_created)
					g_playforge_find_breakdown.direct_hits.fetch_add(1u, std::memory_order_relaxed);
			}
		}
		else
		{
			if (!ensure_body_pair())
				return;
			const auto pf_gen_t0 = pf_prof_np ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
			ProcessBodyPairGeneric(ioContactAllocator, body1, body2, body_pair_handle, constraint_created);
			if (pf_prof_np)
			{
				const auto gen_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - pf_gen_t0).count();
				g_playforge_find_breakdown.generic_ns.fetch_add((uint64_t)gen_ns, std::memory_order_relaxed);
				g_playforge_find_breakdown.generic_calls.fetch_add(1u, std::memory_order_relaxed);
			}
		}

		if (g_playforge_gsk_tls.has_out_axis)
		{
			if (ensure_body_pair())
				mContactManager.SetBodyPairGskAxis(body_pair_handle, *body1, *body2, g_playforge_gsk_tls.out_axis);
		}

	#ifdef JPH_TRACK_SIMULATION_STATS
		// Track time spent processing collision for this body pair
		uint64 num_ticks = GetProcessorTickCount() - start_ticks;
		if (body1->GetMotionType() > body2->GetMotionType())
		{
			// Assign all ticks to the body with the higher motion type
			body1->GetMotionProperties()->GetSimulationStats().mNarrowPhaseTicks.fetch_add(num_ticks, memory_order_relaxed);
		}
		else
		{
			// When two bodies with the same motion type are involved, we give both bodies half the ticks
			JPH_ASSERT(body1->GetMotionType() == body2->GetMotionType());
			num_ticks /= 2;
			body1->GetMotionProperties()->GetSimulationStats().mNarrowPhaseTicks.fetch_add(num_ticks, memory_order_relaxed);
			body1->GetMotionProperties()->GetSimulationStats().mNarrowPhaseTicks.fetch_add(num_ticks, memory_order_relaxed);
		}
	#endif
	}

	// If a contact constraint was created, we need to do some extra work
	if (constraint_created)
	{
		if (quiet_static_id.IsInvalid())
		{
			// Wake up sleeping bodies
			BodyID body_ids[2];
			int num_bodies = 0;
			if (body1->IsDynamic() && !body1->IsActive())
				body_ids[num_bodies++] = body1->GetID();
			if (body2->IsDynamic() && !body2->IsActive())
				body_ids[num_bodies++] = body2->GetID();
			if (num_bodies > 0)
				mBodyManager.ActivateBodies(body_ids, num_bodies);

			// Link the two bodies
			mIslandBuilder.LinkBodies(body1->GetIndexInActiveBodiesInternal(), body2->GetIndexInActiveBodiesInternal());
		}
	}

	if (track_stats)
	{
		const auto np_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - np_t0).count();
		g_playforge_gsk_stats.narrow_phase_ns.fetch_add((uint64_t)np_ns, std::memory_order_relaxed);
	}
}

void PhysicsSystem::ProcessBodyPairGeneric(ContactAllocator &ioContactAllocator, Body *body1, Body *body2, ContactConstraintManager::BodyPairHandle body_pair_handle, bool &constraint_created)
{
		// Create the query settings
		CollideShapeSettings settings;
		settings.mCollectFacesMode = ECollectFacesMode::CollectFaces;
		settings.mActiveEdgeMode = mPhysicsSettings.mCheckActiveEdges? EActiveEdgeMode::CollideOnlyWithActive : EActiveEdgeMode::CollideWithAll;
		settings.mMaxSeparationDistance = body1->IsSensor() || body2->IsSensor()? 0.0f : mPhysicsSettings.mSpeculativeContactDistance;
		settings.mActiveEdgeMovementDirection = body1->GetLinearVelocity() - body2->GetLinearVelocity();
		settings.mInternalEdgeRemovalVertexToleranceSq = mPhysicsSettings.mInternalEdgeRemovalVertexToleranceSq;

		// Create shape filter
		SimShapeFilterWrapper shape_filter(mSimShapeFilter, body1);
		shape_filter.SetBody2(body2);

		// Get transforms relative to body1
		RVec3 offset = body1->GetCenterOfMassPosition();
		Mat44 transform1 = Mat44::sRotation(body1->GetRotation());
		Mat44 transform2 = body2->GetCenterOfMassTransform().PostTranslated(-offset).ToMat44();

		// PlayForge v7-29: Bypass mSimCollideBodyVsBody std::function + Godot lambda for standard non-sensor pairs
		// (sDefaultSimCollideBodyVsBody unwraps OVERRIDE_USER_DATA and preserves InternalEdgeRemovingCollector on Mesh/Compound).
		const bool fast_non_sensor_dispatch = !(body1->IsSensor() || body2->IsSensor())
			&& mSimShapeFilter == nullptr
			&& g_playforge_default_non_sensor_collide.load(std::memory_order_relaxed);
		auto dispatch_body_pair = [&](CollideShapeCollector &ioCol) {
			if (fast_non_sensor_dispatch)
				sDefaultSimCollideBodyVsBody(*body1, *body2, transform1, transform2, settings, ioCol, shape_filter.GetFilter());
			else
				mSimCollideBodyVsBody(*body1, *body2, transform1, transform2, settings, ioCol, shape_filter.GetFilter());
		};

		if (mPhysicsSettings.mUseManifoldReduction				// Check global flag
			&& body1->GetUseManifoldReductionWithBody(*body2))	// Check body flag
		{
			// Version WITH contact manifold reduction

			class MyManifold : public ContactManifold
			{
			public:
				Vec3				mFirstWorldSpaceNormal;
			};

			// A temporary structure that allows us to keep track of the all manifolds between this body pair
			using Manifolds = StaticArray<MyManifold, 32>;

			struct ReductionManifoldsTLS
			{
				Manifolds	mManifolds;
				bool		mInUse = false;
			};
#if defined(JPH_CPU_WASM) && !defined(__EMSCRIPTEN_PTHREADS__)
			static ReductionManifoldsTLS s_pf_red_tls;
#else
			static thread_local ReductionManifoldsTLS s_pf_red_tls;
#endif

			// Create collector (Stage 6A: uses thread_local Manifolds buffer to eliminate 67KB stack __chkstk)
			class ReductionCollideShapeCollector : public CollideShapeCollector
			{
			public:
								ReductionCollideShapeCollector(PhysicsSystem *inSystem, const Body *inBody1, const Body *inBody2, Manifolds &ioManifolds) :
					mSystem(inSystem),
					mBody1(inBody1),
					mBody2(inBody2),
					mManifolds(ioManifolds)
				{
				}

				virtual void	AddHit(const CollideShapeResult &inResult) override
				{
					// The first body should be the one with the highest motion type
					JPH_ASSERT(mBody1->GetMotionType() >= mBody2->GetMotionType());
					JPH_ASSERT(!ShouldEarlyOut());

					// Test if we want to accept this hit
					if (mValidateBodyPair)
					{
						switch (mSystem->mContactManager.ValidateContactPoint(*mBody1, *mBody2, mBody1->GetCenterOfMassPosition(), inResult))
						{
						case ValidateResult::AcceptContact:
							// We're just accepting this one, nothing to do
							break;

						case ValidateResult::AcceptAllContactsForThisBodyPair:
							// Accept and stop calling the validate callback
							mValidateBodyPair = false;
							break;

						case ValidateResult::RejectContact:
							// Skip this contact
							return;

						case ValidateResult::RejectAllContactsForThisBodyPair:
							// Skip this and early out
							ForceEarlyOut();
							return;
						}
					}

					// Calculate normal
					Vec3 world_space_normal = inResult.mPenetrationAxis.Normalized();

					// Check if we can add it to an existing manifold
					Manifolds::iterator manifold;
					float contact_normal_cos_max_delta_rot = mSystem->mPhysicsSettings.mContactNormalCosMaxDeltaRotation;
					for (manifold = mManifolds.begin(); manifold != mManifolds.end(); ++manifold)
						if (world_space_normal.Dot(manifold->mFirstWorldSpaceNormal) >= contact_normal_cos_max_delta_rot)
						{
							// Update average normal
							manifold->mWorldSpaceNormal += world_space_normal;
							manifold->mPenetrationDepth = max(manifold->mPenetrationDepth, inResult.mPenetrationDepth);
							break;
						}
					if (manifold == mManifolds.end())
					{
						// Check if array is full
						if (mManifolds.size() == mManifolds.capacity())
						{
							// Full, find manifold with least amount of penetration
							manifold = mManifolds.begin();
							for (Manifolds::iterator m = mManifolds.begin() + 1; m < mManifolds.end(); ++m)
								if (m->mPenetrationDepth < manifold->mPenetrationDepth)
									manifold = m;

							// If this contacts penetration is smaller than the smallest manifold, we skip this contact
							if (inResult.mPenetrationDepth < manifold->mPenetrationDepth)
								return;

							// Replace the manifold
							*manifold = { { mBody1->GetCenterOfMassPosition(), world_space_normal, inResult.mPenetrationDepth, inResult.mSubShapeID1, inResult.mSubShapeID2, { }, { } }, world_space_normal };
						}
						else
						{
							// Not full, create new manifold
							mManifolds.push_back({ { mBody1->GetCenterOfMassPosition(), world_space_normal, inResult.mPenetrationDepth, inResult.mSubShapeID1, inResult.mSubShapeID2, { }, { } }, world_space_normal });
							manifold = mManifolds.end() - 1;
						}
					}

					// Determine contact points
					const PhysicsSettings &settings = mSystem->mPhysicsSettings;
					ManifoldBetweenTwoFaces(inResult.mContactPointOn1, inResult.mContactPointOn2, inResult.mPenetrationAxis, settings.mSpeculativeContactDistance + settings.mManifoldTolerance, inResult.mShape1Face, inResult.mShape2Face, manifold->mRelativeContactPointsOn1, manifold->mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, mBody1->GetCenterOfMassPosition()));

					// Prune if we have more than 32 points (this means we could run out of space in the next iteration)
					if (manifold->mRelativeContactPointsOn1.size() > 32)
						PruneContactPoints(manifold->mFirstWorldSpaceNormal, manifold->mRelativeContactPointsOn1, manifold->mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, manifold->mBaseOffset));
				}

				PhysicsSystem *		mSystem;
				const Body *		mBody1;
				const Body *		mBody2;
				bool				mValidateBodyPair = !g_playforge_skip_contact_validate.load(std::memory_order_relaxed);
				Manifolds &			mManifolds;
			};

			const bool use_tls = (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 1) != 0 && !s_pf_red_tls.mInUse;
			if (use_tls)
			{
				s_pf_red_tls.mInUse = true;
				s_pf_red_tls.mManifolds.clear();
				JPH_SCOPE_EXIT([&]() {
					s_pf_red_tls.mManifolds.clear();
					s_pf_red_tls.mInUse = false;
				});

				ReductionCollideShapeCollector collector(this, body1, body2, s_pf_red_tls.mManifolds);
				dispatch_body_pair(collector);

				for (ContactManifold &manifold : s_pf_red_tls.mManifolds)
				{
					manifold.mWorldSpaceNormal = manifold.mWorldSpaceNormal.Normalized();
					if (manifold.mRelativeContactPointsOn1.size() > 4)
						PruneContactPoints(manifold.mWorldSpaceNormal, manifold.mRelativeContactPointsOn1, manifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, manifold.mBaseOffset));
					constraint_created |= mContactManager.AddContactConstraint(ioContactAllocator, body_pair_handle, *body1, *body2, manifold);
				}
			}
			else
			{
				struct StackFallback
				{
					static PLAYFORGE_NOINLINE void Run(PhysicsSystem *inSelf, ContactAllocator &ioCA, Body *inB1, Body *inB2, ContactConstraintManager::BodyPairHandle inHandle, Mat44Arg inT1, Mat44Arg inT2, CollideShapeSettings &ioSettings, const ShapeFilter &inFilter, bool &ioCreated)
					{
						Manifolds stack_manifolds;
						ReductionCollideShapeCollector collector(inSelf, inB1, inB2, stack_manifolds);
						inSelf->mSimCollideBodyVsBody(*inB1, *inB2, inT1, inT2, ioSettings, collector, inFilter);

						for (ContactManifold &manifold : stack_manifolds)
						{
							manifold.mWorldSpaceNormal = manifold.mWorldSpaceNormal.Normalized();
							if (manifold.mRelativeContactPointsOn1.size() > 4)
								PruneContactPoints(manifold.mWorldSpaceNormal, manifold.mRelativeContactPointsOn1, manifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, manifold.mBaseOffset));
							ioCreated |= inSelf->mContactManager.AddContactConstraint(ioCA, inHandle, *inB1, *inB2, manifold);
						}
					}
				};
				StackFallback::Run(this, ioContactAllocator, body1, body2, body_pair_handle, transform1, transform2, settings, shape_filter.GetFilter(), constraint_created);
			}
		}
		else
		{
			// Version WITHOUT contact manifold reduction

			// Create collector
			class NonReductionCollideShapeCollector : public CollideShapeCollector
			{
			public:
								NonReductionCollideShapeCollector(PhysicsSystem *inSystem, ContactAllocator &ioContactAllocator, Body *inBody1, Body *inBody2, const ContactConstraintManager::BodyPairHandle &inPairHandle) :
					mSystem(inSystem),
					mContactAllocator(ioContactAllocator),
					mBody1(inBody1),
					mBody2(inBody2),
					mBodyPairHandle(inPairHandle)
				{
				}

				virtual void	AddHit(const CollideShapeResult &inResult) override
				{
					// The first body should be the one with the highest motion type
					JPH_ASSERT(mBody1->GetMotionType() >= mBody2->GetMotionType());
					JPH_ASSERT(!ShouldEarlyOut());

					// Test if we want to accept this hit
					if (mValidateBodyPair)
					{
						switch (mSystem->mContactManager.ValidateContactPoint(*mBody1, *mBody2, mBody1->GetCenterOfMassPosition(), inResult))
						{
						case ValidateResult::AcceptContact:
							// We're just accepting this one, nothing to do
							break;

						case ValidateResult::AcceptAllContactsForThisBodyPair:
							// Accept and stop calling the validate callback
							mValidateBodyPair = false;
							break;

						case ValidateResult::RejectContact:
							// Skip this contact
							return;

						case ValidateResult::RejectAllContactsForThisBodyPair:
							// Skip this and early out
							ForceEarlyOut();
							return;
						}
					}

					// Determine contact points
					ContactManifold manifold;
					manifold.mBaseOffset = mBody1->GetCenterOfMassPosition();
					const PhysicsSettings &settings = mSystem->mPhysicsSettings;
					ManifoldBetweenTwoFaces(inResult.mContactPointOn1, inResult.mContactPointOn2, inResult.mPenetrationAxis, settings.mSpeculativeContactDistance + settings.mManifoldTolerance, inResult.mShape1Face, inResult.mShape2Face, manifold.mRelativeContactPointsOn1, manifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, manifold.mBaseOffset));

					// Calculate normal
					manifold.mWorldSpaceNormal = inResult.mPenetrationAxis.Normalized();

					// Store penetration depth
					manifold.mPenetrationDepth = inResult.mPenetrationDepth;

					// Prune if we have more than 4 points
					if (manifold.mRelativeContactPointsOn1.size() > 4)
						PruneContactPoints(manifold.mWorldSpaceNormal, manifold.mRelativeContactPointsOn1, manifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, manifold.mBaseOffset));

					// Set other properties
					manifold.mSubShapeID1 = inResult.mSubShapeID1;
					manifold.mSubShapeID2 = inResult.mSubShapeID2;

					// Actually add the contact points to the manager
					mConstraintCreated |= mSystem->mContactManager.AddContactConstraint(mContactAllocator, mBodyPairHandle, *mBody1, *mBody2, manifold);
				}

				PhysicsSystem *		mSystem;
				ContactAllocator &	mContactAllocator;
				Body *				mBody1;
				Body *				mBody2;
				ContactConstraintManager::BodyPairHandle mBodyPairHandle;
				bool				mValidateBodyPair = !g_playforge_skip_contact_validate.load(std::memory_order_relaxed);
				bool				mConstraintCreated = false;
			};
			NonReductionCollideShapeCollector collector(this, ioContactAllocator, body1, body2, body_pair_handle);

			// Perform collision detection between the two shapes
			dispatch_body_pair(collector);

			constraint_created = collector.mConstraintCreated;
		}
}

void PhysicsSystem::JobFinalizeIslands(PhysicsUpdateContext *ioContext, const PhysicsUpdateContext::Step *inStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// Stage 8A-1 reads active body velocities into compact SolverBodyVel array after ApplyGravity & FindCollisions completed
	BodyAccess::Grant grant(BodyAccess::EAccess::Read, BodyAccess::EAccess::None);
#endif

	// Finish collecting the islands, at this point the active body list doesn't change so it's safe to access
	const bool pf_prof = g_playforge_jolt_profile.load(std::memory_order_relaxed);
	if (pf_prof)
		g_playforge_last_step_profile.t_find_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();

	mIslandBuilder.Finalize(mBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody), mBodyManager.GetNumActiveBodies(EBodyType::RigidBody), mContactManager.GetNumConstraints(), ioContext->mTempAllocator);

	// Prepare the large island splitter (Stage 9A-2: pass max concurrency for adaptive per-split batch sizing)
	if (mPhysicsSettings.mUseLargeIslandSplitter)
	{
		mLargeIslandSplitter.Prepare(mIslandBuilder, mBodyManager.GetNumActiveBodies(EBodyType::RigidBody), ioContext->mTempAllocator, uint(max(1, ioContext->GetMaxConcurrency())));
		if (mIslandBuilder.GetNumIslands() > 0)
			mLargeIslandSplitter.ArmCoopPrep(0, mIslandBuilder, mPhysicsSettings, mContactManager.HasMeshContact());
	}

	// Stage 6E/6F/8A / v7-26: Prepare compact sequential solver buffers (defers 512+ body gather to 16T cooperative Phase 0)
	mContactManager.PrepareSolverBuffer(mBodyManager, inStep->mNumActiveConstraints.load(memory_order_relaxed) == 0, uint(max(1, ioContext->GetMaxConcurrency())));

	if (pf_prof) {
		g_playforge_last_step_profile.t_fin_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
		g_playforge_last_step_profile.active_rb = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
		g_playforge_last_step_profile.num_contacts = mContactManager.GetNumConstraints();
		g_playforge_last_step_profile.num_islands = mIslandBuilder.GetNumIslands();
		if (mIslandBuilder.GetNumIslands() > 0) {
			BodyID *bb, *be;
			uint32 *cb, *ce;
			mIslandBuilder.GetBodiesInIsland(0, bb, be);
			mIslandBuilder.GetContactsInIsland(0, cb, ce);
			g_playforge_last_step_profile.max_island_bodies = (uint32_t)(be - bb);
			g_playforge_last_step_profile.max_island_contacts = (uint32_t)(ce - cb);
		}
	}
}

void PhysicsSystem::JobBodySetIslandIndex()
{
#if defined(JPH_DEBUG_RENDERER) || defined(JPH_TRACK_SIMULATION_STATS)
#ifdef JPH_ENABLE_ASSERTS
	// We only touch island data
	BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::None);
#endif

	// Loop through the result and tag all bodies with an island index
	for (uint32 island_idx = 0, n = mIslandBuilder.GetNumIslands(); island_idx < n; ++island_idx)
	{
		BodyID *body_start, *body_end;
		mIslandBuilder.GetBodiesInIsland(island_idx, body_start, body_end);
		for (const BodyID *body = body_start; body < body_end; ++body)
			mBodyManager.GetBody(*body).GetMotionProperties()->SetIslandIndexInternal(island_idx);
	}
#endif
}

JPH_SUPPRESS_WARNING_PUSH
JPH_CLANG_SUPPRESS_WARNING("-Wundefined-func-template") // ConstraintManager::sWarmStartVelocityConstraints / ContactConstraintManager::WarmStartVelocityConstraints is instantiated in the cpp file

void PhysicsSystem::JobSolveVelocityConstraints(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// We update velocities and need to read positions to do so
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::Read);
#endif

	float delta_time = ioContext->mStepDeltaTime;
	Constraint **active_constraints = ioContext->mActiveConstraints;

	// Only the first step to correct for the delta time difference in the previous update
	float warm_start_impulse_ratio = ioStep->mIsFirst? ioContext->mWarmStartImpulseRatio : 1.0f;

	bool check_islands = true, check_split_islands = mPhysicsSettings.mUseLargeIslandSplitter;
	const bool use_spin_backoff = (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 1) != 0;
	const bool use_sticky_affinity = (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 512) != 0;
	const int stage9_flags = g_playforge_stage9_flags.load(std::memory_order_relaxed);
	const bool use_small_island_fast = (stage9_flags & 1) != 0;
	const bool use_batch_island_claim = (stage9_flags & 4) != 0;
	const uint32 num_total_islands = mIslandBuilder.GetNumIslands();
	const uint max_concurrency = uint(max(1, ioContext->GetMaxConcurrency()));
	// PlayForge v7-26: Cooperative parallel SolverBodyVel table population before RunCoopPrep & WarmStart
	mContactManager.RunCoopPrepareSolverBuffer(mBodyManager);
	const bool coop_prepped_island0 = mLargeIslandSplitter.IsIsland0CoopPrepped();
	if (coop_prepped_island0)
		mLargeIslandSplitter.RunCoopPrep(mIslandBuilder, mBodyManager, mContactManager, active_constraints, mPhysicsSettings);

	uint32 batch_island_cur = 0, batch_island_end = 0;
	uint preferred_split_island = 0;
	bool prefer_new_island = false;
	uint32 wait_spins = 0;
	for (;;)
	{
		// First try to get work from large islands (Stage 8D-3: if we just finished an island and more unsplit islands remain, claim a fresh island first!)
		if (check_split_islands && !(prefer_new_island && check_islands))
		{
			bool first_iteration, is_parallel_split = false;
			uint split_island_index;
			uint32 solve_stamp = 0u;
			uint32 *constraints_begin, *constraints_end, *contacts_begin, *contacts_end;
			switch (mLargeIslandSplitter.FetchNextBatch(split_island_index, constraints_begin, constraints_end, contacts_begin, contacts_end, first_iteration, &is_parallel_split, use_sticky_affinity ? preferred_split_island : 0u, &solve_stamp))
			{
			case LargeIslandSplitter::EStatus::BatchRetrieved:
				{
					wait_spins = 0;
					if (use_sticky_affinity)
						preferred_split_island = split_island_index;
				#ifdef JPH_TRACK_SIMULATION_STATS
					uint64 start_tick = GetProcessorTickCount();
				#endif

					if (first_iteration)
					{
						// Iteration 0 is used to warm start the batch (we added 1 to the number of iterations in LargeIslandSplitter::SplitIsland)
						DummyCalculateSolverSteps dummy;
						ConstraintManager::sWarmStartVelocityConstraints(active_constraints, constraints_begin, constraints_end, warm_start_impulse_ratio, dummy);
						mContactManager.WarmStartVelocityConstraints(contacts_begin, contacts_end, warm_start_impulse_ratio, dummy, is_parallel_split);
					}
					else
					{
						// Solve velocity constraints (PlayForge v7-30: monotonic (iter, split) active-set skip on iter >= 2 pure-contact parallel splits)
						const bool has_reg_constraints = (constraints_begin != constraints_end);
						bool applied_impulse = has_reg_constraints && ConstraintManager::sSolveVelocityConstraints(active_constraints, constraints_begin, constraints_end, delta_time);
						const bool allow_active_skip = is_parallel_split && !has_reg_constraints && ((solve_stamp >> 6) >= 2u);
						applied_impulse |= mContactManager.SolveVelocityConstraints(contacts_begin, contacts_end, solve_stamp, allow_active_skip);
						if (applied_impulse)
							mLargeIslandSplitter.NotifyBatchAppliedImpulse(split_island_index);
					}

					// Mark the batch as processed
					bool last_iteration, final_batch;
					mLargeIslandSplitter.MarkBatchProcessed(split_island_index, constraints_begin, constraints_end, contacts_begin, contacts_end, last_iteration, final_batch);

					// Save back the lambdas in the contact cache for the warm start of the next physics update
					if (last_iteration)
						mContactManager.StoreAppliedImpulses(contacts_begin, contacts_end);

					if (final_batch && use_sticky_affinity && check_islands)
						prefer_new_island = true;

				#ifdef JPH_TRACK_SIMULATION_STATS
					uint64 num_ticks = GetProcessorTickCount() - start_tick;
					mIslandBuilder.GetIslandStats(mLargeIslandSplitter.GetIslandIndex(split_island_index)).mVelocityConstraintTicks.fetch_add(num_ticks, memory_order_relaxed);
				#endif

					// We processed work, loop again
					continue;
				}

			case LargeIslandSplitter::EStatus::WaitingForBatch:
				break;

			case LargeIslandSplitter::EStatus::AllBatchesDone:
				check_split_islands = false;
				break;
			}
		}

		// If that didn't succeed try to process an island
		if (check_islands)
		{
			prefer_new_island = false;
			// Stage 9A-3 / PlayForge v7-14: Guided self-scheduling batch-claim for small islands (<= 32 items),
			// capped by rem / (max_concurrency * 4) to avoid tail straggler imbalance across 16T/4T.
			if (batch_island_cur >= batch_island_end)
			{
				uint32 claim_count = 1u;
				if (use_batch_island_claim)
				{
					uint32 peek_idx = ioStep->mSolveVelocityConstraintsNextIsland.load(memory_order_relaxed);
					if (peek_idx < num_total_islands)
					{
						uint32 *pc_b, *pc_e, *pk_b, *pk_e;
						mIslandBuilder.GetConstraintsInIsland(peek_idx, pc_b, pc_e);
						mIslandBuilder.GetContactsInIsland(peek_idx, pk_b, pk_e);
						const uint peek_items = uint(pc_e - pc_b) + uint(pk_e - pk_b);
						uint32 base_claim = 1u;
						if (peek_items > 0u)
						{
							if (peek_items <= 8u)
								base_claim = 16u;
							else if (peek_items <= 16u)
								base_claim = 8u;
							else if (peek_items <= 32u)
								base_claim = 4u;
						}
						if (base_claim > 1u)
						{
							const uint32 rem = num_total_islands - peek_idx;
							const uint32 max_fair = max(1u, rem / (max_concurrency * 4u));
							claim_count = min(base_claim, max_fair);
						}
					}
				}
				batch_island_cur = ioStep->mSolveVelocityConstraintsNextIsland.fetch_add(claim_count, memory_order_relaxed);
				batch_island_end = min(batch_island_cur + claim_count, num_total_islands);
			}
			if (batch_island_cur >= batch_island_end)
			{
				// We processed all islands, stop checking islands
				check_islands = false;
				continue;
			}
			uint32 island_idx = batch_island_cur++;
			if (island_idx == 0u && coop_prepped_island0)
				continue;

			JPH_PROFILE("Island");

			// Get iterators for this island
			uint32 *constraints_begin, *constraints_end, *contacts_begin, *contacts_end;
			bool has_constraints = mIslandBuilder.GetConstraintsInIsland(island_idx, constraints_begin, constraints_end);
			bool has_contacts = mIslandBuilder.GetContactsInIsland(island_idx, contacts_begin, contacts_end);

			// If we don't have any contacts or constraints, we know that none of the following islands have any contacts or constraints
			// (because they're sorted by most constraints first). This means we're done.
			if (!has_contacts && !has_constraints)
			{
			#ifdef JPH_ENABLE_ASSERTS
				// Validate our assumption that the next islands don't have any constraints or contacts
				for (; island_idx < mIslandBuilder.GetNumIslands(); ++island_idx)
				{
					JPH_ASSERT(!mIslandBuilder.GetConstraintsInIsland(island_idx, constraints_begin, constraints_end));
					JPH_ASSERT(!mIslandBuilder.GetContactsInIsland(island_idx, contacts_begin, contacts_end));
				}
			#endif // JPH_ENABLE_ASSERTS

				check_islands = false;
				continue;
			}

		#ifdef JPH_TRACK_SIMULATION_STATS
			uint64 start_tick = GetProcessorTickCount();
		#endif

			const bool pf_prof_isl0 = (island_idx == 0) && g_playforge_jolt_profile.load(std::memory_order_relaxed);
			// Sorting is costly but needed for a deterministic simulation, allow the user to turn this off
			if (mPhysicsSettings.mDeterministicSimulation)
			{
				const auto t_sort0 = pf_prof_isl0 ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
				// Sort constraints to give a deterministic simulation
				ConstraintManager::sSortConstraints(active_constraints, constraints_begin, constraints_end);

				// Sort contacts to give a deterministic simulation
				mContactManager.SortContacts(contacts_begin, contacts_end);
				if (pf_prof_isl0)
					g_playforge_last_step_profile.sort0_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t_sort0).count();
			}

			// Split up large islands
		#ifdef JPH_TRACK_SIMULATION_STATS
			bool is_large_island = true;
		#endif
			CalculateSolverSteps steps_calculator(mPhysicsSettings);
			uint created_split_idx = 0;
			const auto t_split0 = pf_prof_isl0 ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
			const bool did_split = mPhysicsSettings.mUseLargeIslandSplitter
				&& mLargeIslandSplitter.SplitIsland(island_idx, mIslandBuilder, mBodyManager, mContactManager, active_constraints, steps_calculator, &created_split_idx);
			if (pf_prof_isl0 && did_split)
				g_playforge_last_step_profile.split0_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t_split0).count();
			if (!did_split)
			{
			#ifdef JPH_TRACK_SIMULATION_STATS
				is_large_island = false;
			#endif

				// Stage 9A-1: Direct inline SolverBodyVel velocity solver for pure-contact small islands (count 1..3)
				const uint num_contacts = uint(contacts_end - contacts_begin);
				if (use_small_island_fast && !has_constraints && num_contacts >= 1u && num_contacts <= 3u
					&& mContactManager.SolveSmallContactIslandVelocity(contacts_begin, contacts_end, warm_start_impulse_ratio, steps_calculator))
				{
					mIslandBuilder.SetNumPositionSteps(island_idx, steps_calculator.GetNumPositionSteps());
				}
				else
				{
					// We didn't create a split, just run the solver now for this entire island. Begin by warm starting.
					ConstraintManager::sWarmStartVelocityConstraints(active_constraints, constraints_begin, constraints_end, warm_start_impulse_ratio, steps_calculator);
					mContactManager.WarmStartVelocityConstraints(contacts_begin, contacts_end, warm_start_impulse_ratio, steps_calculator);
					steps_calculator.Finalize(!has_constraints, !mContactManager.HasMeshContact());

					// Store the number of position steps for later
					mIslandBuilder.SetNumPositionSteps(island_idx, steps_calculator.GetNumPositionSteps());

					// Solve velocity constraints
					for (uint velocity_step = 0; velocity_step < steps_calculator.GetNumVelocitySteps(); ++velocity_step)
					{
						bool applied_impulse = ConstraintManager::sSolveVelocityConstraints(active_constraints, constraints_begin, constraints_end, delta_time);
						applied_impulse |= mContactManager.SolveVelocityConstraints(contacts_begin, contacts_end);
						if (!applied_impulse)
							break;
					}

					// Save back the lambdas in the contact cache for the warm start of the next physics update
					mContactManager.StoreAppliedImpulses(contacts_begin, contacts_end);
				}
			}
			else if (use_sticky_affinity)
			{
				// Stage 8D-3: Stick to the island we just split so its bodies stay hot in this core's L1/L2 cache
				preferred_split_island = created_split_idx;
			}

		#ifdef JPH_TRACK_SIMULATION_STATS
			uint64 num_ticks = GetProcessorTickCount() - start_tick;
			IslandBuilder::IslandStats &stats = mIslandBuilder.GetIslandStats(island_idx);
			stats.mNumVelocitySteps = (uint8)steps_calculator.GetNumVelocitySteps();
			stats.mNumPositionSteps = (uint8)steps_calculator.GetNumPositionSteps();
			stats.mVelocityConstraintTicks.fetch_add(num_ticks, memory_order_relaxed);
			stats.mIsLargeIsland = is_large_island;
		#endif

			// We processed work, loop again
			wait_spins = 0;
			continue;
		}

		if (check_islands)
		{
			// If there are islands, we don't need to wait and can pick up new work
			continue;
		}
		else if (check_split_islands)
		{
			// Stage 5A-1: Short CPU pause spin before OS yield (avoids HT sibling starvation on 8P/16HT CPUs)
			if (use_spin_backoff && wait_spins < 128)
			{
				for (int s = 0; s < 4; ++s)
					PlayForgeCpuPause();
				++wait_spins;
			}
			else
			{
				std::this_thread::yield();
			}
		}
		else
		{
			// No more work
			break;
		}
	}
}

JPH_SUPPRESS_WARNING_POP

void PhysicsSystem::JobPreIntegrateVelocity(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
	// Reserve enough space for all bodies that may need a cast
	TempAllocator *temp_allocator = ioContext->mTempAllocator;
	JPH_ASSERT(ioStep->mCCDBodies == nullptr);
	ioStep->mCCDBodiesCapacity = mBodyManager.GetNumActiveCCDBodies();
	ioStep->mCCDBodies = ioStep->mCCDBodiesCapacity > 0u
		? (CCDBody *)temp_allocator->Allocate(ioStep->mCCDBodiesCapacity * sizeof(CCDBody))
		: nullptr;

	// Initialize the mapping table between active body and CCD body (PlayForge v7-28: skip 85KB alloc when 0 active CCD bodies!)
	JPH_ASSERT(ioStep->mActiveBodyToCCDBody == nullptr);
	if (ioStep->mCCDBodiesCapacity > 0u)
	{
		ioStep->mNumActiveBodyToCCDBody = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
		ioStep->mActiveBodyToCCDBody = (int *)temp_allocator->Allocate(ioStep->mNumActiveBodyToCCDBody * sizeof(int));
	}
	else
	{
		ioStep->mNumActiveBodyToCCDBody = 0u;
		ioStep->mActiveBodyToCCDBody = nullptr;
	}

	// PlayForge v7-28.1: When Stage 10B-1 Baumgarte skips all NGS position passes (no mesh, no joints, no CCD, no sleep, no step overrides)
	// AND active rigid bodies >= 768 (avoids multi-thread NotifyBodiesAABBChanged contention on small/medium scenes like #24),
	// fuse CalculateWorldSpaceBoundsInternal + Stage 10E NotifyChanged + ResetForce/Torque directly into L1-hot JobIntegrateVelocity!
	const bool use_stage10_baumgarte = ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0) && !mContactManager.HasMeshContact();
	const bool fuse_pos_bounds = use_stage10_baumgarte
		&& ioStep->mCCDBodiesCapacity == 0u
		&& mBodyManager.GetNumActiveBodies(EBodyType::RigidBody) >= 768u
		&& ioStep->mNumActiveConstraints.load(memory_order_relaxed) == 0u
		&& !mPhysicsSettings.mAllowSleeping
		&& !mContactManager.HasStepOverride();
	ioStep->mFusedPosBoundsInIntegrate = fuse_pos_bounds;

	// PlayForge v7-41: Solve Havok-style Sparse Split-Impulse pseudo-velocities (zero real-velocity energy injection)
	mContactManager.SolveSplitImpulseConstraints(mBodyManager.GetNumActiveBodies(EBodyType::RigidBody));

	// Prepare the split island builder for solving the position constraints
	if (!fuse_pos_bounds)
		mLargeIslandSplitter.PrepareForSolvePositions();
}

void PhysicsSystem::JobIntegrateVelocity(const PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// We update positions and need velocity to do so, we also clamp velocities so need to write to them
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::ReadWrite);
#endif

	float delta_time = ioContext->mStepDeltaTime;
	const BodyID *active_bodies = mBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody);
	uint32 num_active_bodies = mBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
	uint32 num_active_bodies_after_find_collisions = ioStep->mActiveBodyReadIdx;

	// We can move bodies that are not part of an island. In this case we need to notify the broadphase of the movement.
	static constexpr int cBodiesBatch = 64;
	BodyID bodies_to_update_bounds[cBodiesBatch];
	int num_bodies_to_update_bounds = 0;

	const bool fuse_pos_bounds = ioStep->mFusedPosBoundsInIntegrate;
	const bool use_stage10e = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 32) != 0;
	const bool has_split_pv = mContactManager.HasSplitPseudoVel();
	const bool reset_forces = ioStep->mIsLast;
	const bool has_ccd_map = (ioStep->mActiveBodyToCCDBody != nullptr);

	for (;;)
	{
		// Atomically fetch a batch of bodies
		uint32 active_body_idx = ioStep->mIntegrateVelocityReadIdx.fetch_add(cIntegrateVelocityBatchSize);
		if (active_body_idx >= num_active_bodies)
			break;

		// Calculate the end of the batch
		uint32 active_body_idx_end = min(num_active_bodies, active_body_idx + cIntegrateVelocityBatchSize);

		// Process the batch
		const bool has_solver_bodies = mContactManager.HasSolverBodies();
		const bool do_pf = (active_body_idx_end - active_body_idx) >= 32u;
		uint32 loc_still = 0u;
		while (active_body_idx < active_body_idx_end)
		{
			if (do_pf && active_body_idx + 4u < active_body_idx_end)
			{
				const char *pf_b = reinterpret_cast<const char *>(&mBodyManager.GetBody(active_bodies[active_body_idx + 4u]));
				PlayForgePrefetch(pf_b);
				PlayForgePrefetch(pf_b + 128);
			}
			// Update the positions using an Symplectic Euler step (which integrates using the updated velocity v1' rather
			// than the original velocity v1):
			// x1' = x1 + h * v1'
			// At this point the active bodies list does not change, so it is safe to access the array.
			BodyID body_id = active_bodies[active_body_idx];
			Body &body = mBodyManager.GetBody(body_id);
			MotionProperties *mp = body.GetMotionProperties();

			// Stage 8A-1 / v7-46: Parallel writeback from compact L1-resident SolverBodyVel into Body::MotionProperties
			bool body_has_contact = false;
			if (has_solver_bodies && body.IsDynamic())
				body_has_contact = mContactManager.WriteBackSolverBodyVel(active_body_idx, mp);

			JPH_DET_LOG("JobIntegrateVelocity: id: " << body_id << " v: " << body.GetLinearVelocity() << " w: " << body.GetAngularVelocity());

			// Clamp velocities (not for kinematic bodies)
			if (body.IsDynamic())
			{
				mp->ClampLinearVelocity();
				mp->ClampAngularVelocity();
			}

			// Update rotation and position (PlayForge v7-30; v7-34: 1e-6m/rad freeze gated by approx bit 3; Standard only skips exact 0)
			// PlayForge v7-41: Add Havok-style Split-Impulse pseudo-velocity to displacement ONLY (never modifies real linear/angular velocity!)
			Vec3 w_dt = body.GetAngularVelocity() * delta_time;
			Vec3 delta_pos = body.GetLinearVelocity() * delta_time;
			if (has_split_pv && body.IsDynamic())
			{
				Vec3 split_pv, split_pw;
				if (mContactManager.TryGetSplitPseudoVel(active_body_idx, split_pv, split_pw))
				{
					if (mp->GetAllowedDOFs() != EAllowedDOFs::All)
					{
						split_pv = Vec3::sAnd(split_pv, Vec3(mp->GetLinearDOFsMask().ReinterpretAsFloat()));
						split_pw = Vec3::sAnd(split_pw, Vec3(mp->GetAngularDOFsMask().ReinterpretAsFloat()));
					}
					delta_pos += split_pv * delta_time;
					w_dt += split_pw * delta_time;
				}
			}
			// PlayForge v7-46: Standard clamps sub-micrometer solver residual jitter (<= 1e-6 m/rad) ONLY on dynamic
			// bodies that participated in a contact constraint this step with zero external force/torque.
			// Free-floating bodies (e.g. C07 slow-motion drift) remain 100% bit-exact untouched.
			const bool allow_micro_freeze = ((g_playforge_approx_flags.load(std::memory_order_relaxed) & 8) != 0)
				|| (body_has_contact && mp->GetAccumulatedForce() == Vec3::sZero() && mp->GetAccumulatedTorque() == Vec3::sZero());
			const bool is_pose_static = allow_micro_freeze
				? ((delta_pos.LengthSq() <= 1.0e-12f) && (w_dt.LengthSq() <= 1.0e-12f))
				: ((delta_pos == Vec3::sZero()) && (w_dt == Vec3::sZero()));

			if (is_pose_static)
			{
				body.SetPoseStaticStepInternal(true);
				++loc_still;
				if (fuse_pos_bounds && reset_forces)
				{
					mp->ResetForce();
					mp->ResetTorque();
				}
				if (has_ccd_map)
					ioStep->mActiveBodyToCCDBody[active_body_idx] = -1;
				active_body_idx++;
				continue;
			}

			body.SetPoseStaticStepInternal(false);
			body.AddRotationStepFast(w_dt);

			// If the position should be updated (or if it is delayed because of CCD)
			bool update_position = true;

			if (has_ccd_map)
			{
				switch (mp->GetMotionQuality())
				{
				case EMotionQuality::Discrete:
					// No additional collision checking to be done
					break;

				case EMotionQuality::LinearCast:
					if (body.IsDynamic() // Kinematic bodies cannot be stopped
						&& !body.IsSensor()) // We don't support CCD sensors
					{
						// Determine inner radius (the smallest sphere that fits into the shape)
						float inner_radius = body.GetShape()->GetInnerRadius();
						JPH_ASSERT(inner_radius > 0.0f, "The shape has no inner radius, this makes the shape unsuitable for the linear cast motion quality as we cannot move it without risking tunneling.");

						// Measure translation in this step and check if it above the threshold to perform a linear cast
						float linear_cast_threshold_sq = Square(mPhysicsSettings.mLinearCastThreshold * inner_radius);
						if (delta_pos.LengthSq() > linear_cast_threshold_sq)
						{
							// This body needs a cast
							uint32 ccd_body_idx = ioStep->mNumCCDBodies++;
							JPH_ASSERT(active_body_idx < ioStep->mNumActiveBodyToCCDBody);
							ioStep->mActiveBodyToCCDBody[active_body_idx] = ccd_body_idx;
							new (&ioStep->mCCDBodies[ccd_body_idx]) CCDBody(body_id, delta_pos, linear_cast_threshold_sq, min(mPhysicsSettings.mPenetrationSlop, mPhysicsSettings.mLinearCastMaxPenetration * inner_radius));

							update_position = false;
						}
					}
					break;
				}
			}

			if (update_position)
			{
				// Move the body now
				body.AddPositionStep(delta_pos);

				if (fuse_pos_bounds)
				{
					// PlayForge v7-28: Fused L1-hot bounds refit + Stage 10E filter + force reset (eliminates entire JobSolvePositionConstraints sweep!)
					if (use_stage10e)
					{
						const AABox prev_bounds = body.GetWorldSpaceBounds();
						body.CalculateWorldSpaceBoundsInternal();
						if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
						{
							bodies_to_update_bounds[num_bodies_to_update_bounds++] = body_id;
							if (num_bodies_to_update_bounds == cBodiesBatch)
							{
								mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
								num_bodies_to_update_bounds = 0;
							}
						}
					}
					else
					{
						body.CalculateWorldSpaceBoundsInternal();
						bodies_to_update_bounds[num_bodies_to_update_bounds++] = body_id;
						if (num_bodies_to_update_bounds == cBodiesBatch)
						{
							mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
							num_bodies_to_update_bounds = 0;
						}
					}
					if (reset_forces)
					{
						mp->ResetForce();
						mp->ResetTorque();
					}
				}
				else if (mp->GetIndexInActiveBodiesInternal() >= num_active_bodies_after_find_collisions)
				{
					// If the body was activated due to an earlier CCD step it will have an index in the active
					// body list that it higher than the highest one we processed during FindCollisions
					// which means it hasn't been assigned an island and will not be updated by an island
					// this means that we need to update its bounds manually
					body.CalculateWorldSpaceBoundsInternal();
					bodies_to_update_bounds[num_bodies_to_update_bounds++] = body.GetID();
					if (num_bodies_to_update_bounds == cBodiesBatch)
					{
						// Buffer full, flush now
						mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
						num_bodies_to_update_bounds = 0;
					}
				}

				// We did not create a CCD body
				if (has_ccd_map)
					ioStep->mActiveBodyToCCDBody[active_body_idx] = -1;
			}

			active_body_idx++;
		}
		if (loc_still > 0u)
			ioStep->mStillBodyCount.fetch_add(loc_still, memory_order_relaxed);
	}

	// Notify change bounds on requested bodies
	if (num_bodies_to_update_bounds > 0)
		mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
}

void PhysicsSystem::JobPostIntegrateVelocity(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep) const
{
	// Validate that our reservations were correct
	JPH_ASSERT(ioStep->mNumCCDBodies <= mBodyManager.GetNumActiveCCDBodies());

	if (ioStep->mNumCCDBodies == 0)
	{
		// No continuous collision detection jobs -> kick the next job ourselves
		ioStep->mContactRemovedCallbacks.RemoveDependency();
	}
	else
	{
		// Run the continuous collision detection jobs
		int num_continuous_collision_jobs = min(int(ioStep->mNumCCDBodies + cNumCCDBodiesPerJob - 1) / cNumCCDBodiesPerJob, ioContext->GetMaxConcurrency());
		ioStep->mResolveCCDContacts.AddDependency(num_continuous_collision_jobs);
		ioStep->mContactRemovedCallbacks.AddDependency(num_continuous_collision_jobs - 1); // Already had 1 dependency
		for (int i = 0; i < num_continuous_collision_jobs; ++i)
		{
			JobHandle job = ioContext->mJobSystem->CreateJob("FindCCDContacts", cColorFindCCDContacts, [ioContext, ioStep]()
			{
				ioContext->mPhysicsSystem->JobFindCCDContacts(ioContext, ioStep);

				ioStep->mResolveCCDContacts.RemoveDependency();
				ioStep->mContactRemovedCallbacks.RemoveDependency();
			});
			ioContext->mBarrier->AddJob(job);
		}
	}
}

// Helper function to calculate the motion of a body during this CCD step
inline static Vec3 sCalculateBodyMotion(const Body &inBody, float inDeltaTime)
{
	// If the body is linear casting, the body has not yet moved so we need to calculate its motion
	if (inBody.IsDynamic() && inBody.GetMotionProperties()->GetMotionQuality() == EMotionQuality::LinearCast)
		return inDeltaTime * inBody.GetLinearVelocity();

	// Body has already moved, so we don't need to correct for anything
	return Vec3::sZero();
}

// Helper function that finds the CCD body corresponding to a body (if it exists)
inline static PhysicsUpdateContext::Step::CCDBody *sGetCCDBody(const Body &inBody, PhysicsUpdateContext::Step *inStep)
{
	// Only rigid bodies can have a CCD body
	if (!inBody.IsRigidBody())
		return nullptr;

	// If the body has no motion properties it cannot have a CCD body
	const MotionProperties *motion_properties = inBody.GetMotionPropertiesUnchecked();
	if (motion_properties == nullptr)
		return nullptr;

	// If it is not active it cannot have a CCD body
	uint32 active_index = motion_properties->GetIndexInActiveBodiesInternal();
	if (active_index == Body::cInactiveIndex)
		return nullptr;

	// Check if the active body has a corresponding CCD body
	JPH_ASSERT(active_index < inStep->mNumActiveBodyToCCDBody); // Ensure that the body has a mapping to CCD body
	int ccd_index = inStep->mActiveBodyToCCDBody[active_index];
	if (ccd_index < 0)
		return nullptr;

	PhysicsUpdateContext::Step::CCDBody *ccd_body = &inStep->mCCDBodies[ccd_index];
	JPH_ASSERT(ccd_body->mBodyID1 == inBody.GetID(), "We found the wrong CCD body!");
	return ccd_body;
}

void PhysicsSystem::JobFindCCDContacts(const PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// We only read positions, but the validate callback may read body positions and velocities
	BodyAccess::Grant grant(BodyAccess::EAccess::Read, BodyAccess::EAccess::Read);
#endif

	// Allocation context for allocating new contact points
	ContactAllocator contact_allocator(mContactManager.GetContactAllocator());

	// Settings
	ShapeCastSettings settings;
	settings.mUseShrunkenShapeAndConvexRadius = true;
	settings.mBackFaceModeTriangles = EBackFaceMode::IgnoreBackFaces;
	settings.mBackFaceModeConvex = EBackFaceMode::IgnoreBackFaces;
	settings.mReturnDeepestPoint = true;
	settings.mCollectFacesMode = ECollectFacesMode::CollectFaces;
	settings.mActiveEdgeMode = mPhysicsSettings.mCheckActiveEdges? EActiveEdgeMode::CollideOnlyWithActive : EActiveEdgeMode::CollideWithAll;

	const bool use_ccd_batch = (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 256) != 0;
	const uint32 total_ccd = ioStep->mNumCCDBodies;
	uint32 ccd_cur = 0, ccd_end = 0;
	for (;;)
	{
		// Stage 9C-3: Batch-claim 8 CCD bodies per atomic + prefetch next Body*
		if (ccd_cur >= ccd_end)
		{
			const uint32 claim = use_ccd_batch ? 8u : 1u;
			ccd_cur = ioStep->mNextCCDBody.fetch_add(claim, memory_order_relaxed);
			if (ccd_cur >= total_ccd)
				break;
			ccd_end = min(ccd_cur + claim, total_ccd);
		}
		const uint32 idx = ccd_cur++;
		if (use_ccd_batch && ccd_cur < ccd_end)
			PlayForgePrefetch(&mBodyManager.GetBody(ioStep->mCCDBodies[ccd_cur].mBodyID1));
		CCDBody &ccd_body = ioStep->mCCDBodies[idx];
		const Body &body = mBodyManager.GetBody(ccd_body.mBodyID1);

		// Filter out layers
		DefaultBroadPhaseLayerFilter broadphase_layer_filter = GetDefaultBroadPhaseLayerFilter(body.GetObjectLayer());
		DefaultObjectLayerFilter object_layer_filter = GetDefaultLayerFilter(body.GetObjectLayer());

	#ifdef JPH_DEBUG_RENDERER
		// Draw start and end shape of cast
		if (sDrawMotionQualityLinearCast)
		{
			RMat44 com = body.GetCenterOfMassTransform();
			body.GetShape()->Draw(DebugRenderer::sInstance, com, Vec3::sOne(), Color::sGreen, false, true);
			DebugRenderer::sInstance->DrawArrow(com.GetTranslation(), com.GetTranslation() + ccd_body.mDeltaPosition, Color::sGreen, 0.1f);
			body.GetShape()->Draw(DebugRenderer::sInstance, com.PostTranslated(ccd_body.mDeltaPosition), Vec3::sOne(), Color::sRed, false, true);
		}
	#endif // JPH_DEBUG_RENDERER

		// Create a collector that will find the maximum distance allowed to travel while not penetrating more than 'max penetration'
		class CCDNarrowPhaseCollector : public CastShapeCollector
		{
		public:
										CCDNarrowPhaseCollector(const BodyManager &inBodyManager, ContactConstraintManager &inContactConstraintManager, SoftBodyContactListener *inSoftBodyContactListener, CCDBody &inCCDBody, ShapeCastResult &inResult, float inDeltaTime) :
				mBodyManager(inBodyManager),
				mContactConstraintManager(inContactConstraintManager),
				mSoftBodyContactListener(inSoftBodyContactListener),
				mCCDBody(inCCDBody),
				mResult(inResult),
				mDeltaTime(inDeltaTime)
			{
			}

			virtual void				AddHit(const ShapeCastResult &inResult) override
			{
				JPH_PROFILE_FUNCTION();

				// Check if this is a possible earlier hit than the one before
				float fraction = inResult.mFraction;
				if (fraction < mCCDBody.mFractionPlusSlop)
				{
					// Normalize normal
					Vec3 normal = inResult.mPenetrationAxis.Normalized();

					// Calculate how much we can add to the fraction to penetrate the collision point by mMaxPenetration.
					// Note that the normal is pointing towards body 2!
					// Let the extra distance that we can travel along delta_pos be 'dist': mMaxPenetration / dist = cos(angle between normal and delta_pos) = normal . delta_pos / |delta_pos|
					// <=> dist = mMaxPenetration * |delta_pos| / normal . delta_pos
					// Converting to a faction: delta_fraction = dist / |delta_pos| = mLinearCastTreshold / normal . delta_pos
					float denominator = normal.Dot(mCCDBody.mDeltaPosition);
					if (denominator > mCCDBody.mMaxPenetration) // Avoid dividing by zero, if extra hit fraction > 1 there's also no point in continuing
					{
						float fraction_plus_slop = fraction + mCCDBody.mMaxPenetration / denominator;
						if (fraction_plus_slop < mCCDBody.mFractionPlusSlop)
						{
							const Body &body2 = mBodyManager.GetBody(inResult.mBodyID2);

							// Check if we've already accepted all hits from this body
							if (mValidateBodyPair)
							{
								// Validate the contact result
								const Body &body1 = mBodyManager.GetBody(mCCDBody.mBodyID1);
								if (body2.IsRigidBody())
								{
									ValidateResult validate_result = mContactConstraintManager.ValidateContactPoint(body1, body2, body1.GetCenterOfMassPosition(), inResult); // Note that the center of mass of body 1 is the start of the sweep and is used as base offset below
									switch (validate_result)
									{
									case ValidateResult::AcceptContact:
										// Just continue
										break;

									case ValidateResult::AcceptAllContactsForThisBodyPair:
										// Accept this and all following contacts from this body
										mValidateBodyPair = false;
										break;

									case ValidateResult::RejectContact:
										return;

									case ValidateResult::RejectAllContactsForThisBodyPair:
										// Reject this and all following contacts from this body
										mRejectAll = true;
										ForceEarlyOut();
										return;
									}
								}
								else
								{
									SoftBodyContactSettings sb_settings;
									sb_settings.mIsSensor = false;
									if ((mSoftBodyContactListener == nullptr
										|| mSoftBodyContactListener->OnSoftBodyContactValidate(body2, body1, sb_settings) == SoftBodyValidateResult::AcceptContact) // Note reversal, soft body needs to be first parameter
										&& !sb_settings.mIsSensor) // If the contact listener turned this into a sensor, we want to ignore it
									{
										// Convert the soft body contact settings (note bodies are swapped)
										mCCDBody.mContactSettings.mInvMassScale1 = sb_settings.mInvMassScale2;
										mCCDBody.mContactSettings.mInvMassScale2 = sb_settings.mInvMassScale1;
										mCCDBody.mContactSettings.mInvInertiaScale1 = sb_settings.mInvInertiaScale2;

										// Accept this and all following contacts from this body
										mValidateBodyPair = false;
									}
									else
									{
										// Reject this and all following contacts from this body
										mRejectAll = true;
										ForceEarlyOut();
										return;
									}
								}
							}

							// This is the earliest hit so far, store it
							mCCDBody.mContactNormal = normal;
							mCCDBody.mBodyID2 = inResult.mBodyID2;
							mCCDBody.mSubShapeID2 = inResult.mSubShapeID2;
							mCCDBody.mFraction = fraction;
							mCCDBody.mFractionPlusSlop = fraction_plus_slop;
							mResult = inResult;

							// Result was assuming body 2 is not moving, but it is, so we need to correct for it
							Vec3 movement2 = fraction * sCalculateBodyMotion(body2, mDeltaTime);
							if (!movement2.IsNearZero())
							{
								mResult.mContactPointOn1 += movement2;
								mResult.mContactPointOn2 += movement2;
								for (Vec3 &v : mResult.mShape1Face)
									v += movement2;
								for (Vec3 &v : mResult.mShape2Face)
									v += movement2;
							}

							// Update early out fraction
							UpdateEarlyOutFraction(fraction_plus_slop);
						}
					}
				}
			}

			bool						mValidateBodyPair;				///< If we still have to call the ValidateContactPoint for this body pair
			bool						mRejectAll;						///< Reject all further contacts between this body pair

		private:
			const BodyManager &			mBodyManager;
			ContactConstraintManager &	mContactConstraintManager;
			SoftBodyContactListener *	mSoftBodyContactListener;
			CCDBody &					mCCDBody;
			ShapeCastResult &			mResult;
			float						mDeltaTime;
			BodyID						mAcceptedBodyID;
		};

		// Narrowphase collector
		ShapeCastResult cast_shape_result;
		CCDNarrowPhaseCollector np_collector(mBodyManager, mContactManager, mSoftBodyContactListener, ccd_body, cast_shape_result, ioContext->mStepDeltaTime);

		// This collector wraps the narrowphase collector and collects the closest hit
		class CCDBroadPhaseCollector : public CastShapeBodyCollector
		{
		public:
										CCDBroadPhaseCollector(const CCDBody &inCCDBody, const Body &inBody1, const RShapeCast &inShapeCast, ShapeCastSettings &inShapeCastSettings, SimShapeFilterWrapper &inShapeFilter, CCDNarrowPhaseCollector &ioCollector, const BodyManager &inBodyManager, PhysicsUpdateContext::Step *inStep, float inDeltaTime) :
				mCCDBody(inCCDBody),
				mBody1(inBody1),
				mBody1Extent(inShapeCast.mShapeWorldBounds.GetExtent()),
				mShapeCast(inShapeCast),
				mShapeCastSettings(inShapeCastSettings),
				mShapeFilter(inShapeFilter),
				mCollector(ioCollector),
				mBodyManager(inBodyManager),
				mStep(inStep),
				mDeltaTime(inDeltaTime)
			{
			}

			virtual void				AddHit(const BroadPhaseCastResult &inResult) override
			{
				JPH_PROFILE_FUNCTION();

				JPH_ASSERT(inResult.mFraction <= GetEarlyOutFraction(), "This hit should not have been passed on to the collector");

				// Test if we're colliding with ourselves
				if (mBody1.GetID() == inResult.mBodyID)
					return;

				// Avoid treating duplicates, if both bodies are doing CCD then only consider collision if body ID < other body ID
				const Body &body2 = mBodyManager.GetBody(inResult.mBodyID);
				const CCDBody *ccd_body2 = sGetCCDBody(body2, mStep);
				if (ccd_body2 != nullptr && mCCDBody.mBodyID1 > ccd_body2->mBodyID1)
					return;

				// Test group filter
				if (!mBody1.GetCollisionGroup().CanCollide(body2.GetCollisionGroup()))
					return;

				// TODO: For now we ignore sensors
				if (body2.IsSensor())
					return;

				// Get relative movement of these two bodies
				Vec3 direction = mShapeCast.mDirection - sCalculateBodyMotion(body2, mDeltaTime);

				// Test if the remaining movement is less than our movement threshold
				if (direction.LengthSq() < mCCDBody.mLinearCastThresholdSq)
					return;

				// Get the bounds of 2, widen it by the extent of 1 and test a ray to see if it hits earlier than the current early out fraction
				AABox bounds = body2.GetWorldSpaceBounds();
				bounds.mMin -= mBody1Extent;
				bounds.mMax += mBody1Extent;
				float hit_fraction = RayAABox(Vec3(mShapeCast.mCenterOfMassStart.GetTranslation()), RayInvDirection(direction), bounds.mMin, bounds.mMax);
				if (hit_fraction > GetPositiveEarlyOutFraction()) // If early out fraction <= 0, we have the possibility of finding a deeper hit so we need to clamp the early out fraction
					return;

				// Reset collector (this is a new body pair)
				mCollector.ResetEarlyOutFraction(GetEarlyOutFraction());
				mCollector.mValidateBodyPair = true;
				mCollector.mRejectAll = false;

				// Set body ID on shape filter
				mShapeFilter.SetBody2(&body2);

				// Provide direction as hint for the active edges algorithm
				mShapeCastSettings.mActiveEdgeMovementDirection = direction;

				// Do narrow phase collision check
				RShapeCast relative_cast(mShapeCast.mShape, mShapeCast.mScale, mShapeCast.mCenterOfMassStart, direction, mShapeCast.mShapeWorldBounds);
				if (body2.IsRigidBody())
				{
					// PlayForge v7-11: Avoid atomic Shape RefConst add/release contention across threads & unwrap pass-through decorators
					const Shape *s2 = body2.GetShape();
					const uint8_t passthrough_sub = g_playforge_passthrough_decorated_subtype.load(std::memory_order_relaxed);
					if (passthrough_sub != 0xFF && s2->GetType() == EShapeType::Decorated && uint8_t(s2->GetSubType()) == passthrough_sub)
						s2 = static_cast<const DecoratedShape *>(s2)->GetInnerShape();
					const RVec3 base_offset = mShapeCast.mCenterOfMassStart.GetTranslation();
					TransformedShape body2_ctx(body2.GetCenterOfMassPosition(), body2.GetRotation(), nullptr, body2.GetID());
					mCollector.SetContext(&body2_ctx);
					const ShapeFilter &sf = mShapeFilter.GetFilter();
					sf.mBodyID2 = body2.GetID();
					ShapeCast local_cast(relative_cast.PostTranslated(-base_offset));
					Mat44 com2 = body2.GetCenterOfMassTransform().PostTranslated(-base_offset).ToMat44();
					SubShapeIDCreator sub_id1, sub_id2;
					CollisionDispatch::sCastShapeVsShapeWorldSpace(local_cast, mShapeCastSettings, s2, Vec3::sOne(), sf, com2, sub_id1, sub_id2, mCollector);
				}
				else
				{
					body2.GetTransformedShape().CastShape(relative_cast, mShapeCastSettings, mShapeCast.mCenterOfMassStart.GetTranslation(), mCollector, mShapeFilter.GetFilter());
				}

				// Update early out fraction based on narrow phase collector
				if (!mCollector.mRejectAll)
					UpdateEarlyOutFraction(mCollector.GetEarlyOutFraction());
			}

			const CCDBody &				mCCDBody;
			const Body &				mBody1;
			Vec3						mBody1Extent;
			RShapeCast					mShapeCast;
			ShapeCastSettings &			mShapeCastSettings;
			SimShapeFilterWrapper &		mShapeFilter;
			CCDNarrowPhaseCollector &	mCollector;
			const BodyManager &			mBodyManager;
			PhysicsUpdateContext::Step *mStep;
			float						mDeltaTime;
		};

		// Create shape filter
		SimShapeFilterWrapper shape_filter(mSimShapeFilter, &body);

	#ifdef JPH_TRACK_SIMULATION_STATS
		uint64 start_tick = GetProcessorTickCount();
	#endif

		// Check if we collide with any other body. Note that we use the non-locking interface as we know the broadphase cannot be modified at this point.
		const Shape *ccd_shape1 = body.GetShape();
		const uint8_t passthrough_sub = g_playforge_passthrough_decorated_subtype.load(std::memory_order_relaxed);
		if (passthrough_sub != 0xFF && ccd_shape1->GetType() == EShapeType::Decorated && uint8_t(ccd_shape1->GetSubType()) == passthrough_sub)
			ccd_shape1 = static_cast<const DecoratedShape *>(ccd_shape1)->GetInnerShape();
		RShapeCast shape_cast(ccd_shape1, Vec3::sOne(), body.GetCenterOfMassTransform(), ccd_body.mDeltaPosition);
		CCDBroadPhaseCollector bp_collector(ccd_body, body, shape_cast, settings, shape_filter, np_collector, mBodyManager, ioStep, ioContext->mStepDeltaTime);
		mBroadPhase->CastAABoxNoLock({ shape_cast.mShapeWorldBounds, shape_cast.mDirection }, bp_collector, broadphase_layer_filter, object_layer_filter);

	#ifdef JPH_TRACK_SIMULATION_STATS
		uint64 num_ticks = GetProcessorTickCount() - start_tick;
		const_cast<MotionProperties::SimulationStats &>(body.GetMotionPropertiesUnchecked()->GetSimulationStats()).mCCDTicks.fetch_add(num_ticks, memory_order_relaxed);
	#endif

		// Check if there was a hit
		if (ccd_body.mFractionPlusSlop < 1.0f)
		{
			const Body &body2 = mBodyManager.GetBody(ccd_body.mBodyID2);

			// Determine contact manifold
			ContactManifold manifold;
			manifold.mBaseOffset = shape_cast.mCenterOfMassStart.GetTranslation();
			ManifoldBetweenTwoFaces(cast_shape_result.mContactPointOn1, cast_shape_result.mContactPointOn2, cast_shape_result.mPenetrationAxis, mPhysicsSettings.mManifoldTolerance, cast_shape_result.mShape1Face, cast_shape_result.mShape2Face, manifold.mRelativeContactPointsOn1, manifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, manifold.mBaseOffset));
			manifold.mSubShapeID1 = cast_shape_result.mSubShapeID1;
			manifold.mSubShapeID2 = cast_shape_result.mSubShapeID2;
			manifold.mPenetrationDepth = cast_shape_result.mPenetrationDepth;
			manifold.mWorldSpaceNormal = ccd_body.mContactNormal;

			// Call contact point callbacks
			if (body2.IsRigidBody())
				mContactManager.OnCCDContactAdded(contact_allocator, body, body2, manifold, ccd_body.mContactSettings);
			else
			{
				// We already have mass and inertia scale from the OnSoftBodyContactValidate callback, but we need to fill in the rest of the contact settings
				ccd_body.mContactSettings.mCombinedFriction = 0.0f; // Soft bodies CCD contacts don't apply friction
				ccd_body.mContactSettings.mCombinedRestitution = mContactManager.GetCombineRestitution()(body, SubShapeID(), body2, SubShapeID()); // Soft bodies don't pass sub shape IDs because the restitution is uniform across the entire body
				ccd_body.mContactSettings.mIsSensor = false; // We've filtered out sensors already
			}

			if (ccd_body.mContactSettings.mIsSensor)
			{
				// If this is a sensor, we don't want to solve the contact
				ccd_body.mFractionPlusSlop = 1.0f;
				ccd_body.mBodyID2 = BodyID();
			}
			else
			{
				// Calculate the average position from the manifold (this will result in the same impulse applied as when we apply impulses to all contact points)
				if (manifold.mRelativeContactPointsOn2.size() > 1)
				{
					Vec3 average_contact_point = Vec3::sZero();
					for (const Vec3 &v : manifold.mRelativeContactPointsOn2)
						average_contact_point += v;
					average_contact_point /= (float)manifold.mRelativeContactPointsOn2.size();
					ccd_body.mContactPointOn2 = manifold.mBaseOffset + average_contact_point;
				}
				else
					ccd_body.mContactPointOn2 = manifold.mBaseOffset + cast_shape_result.mContactPointOn2;
			}
		}
	}

	// Collect information from the contact allocator and accumulate it in the step.
	sFinalizeContactAllocator(*ioStep, contact_allocator);
}

void PhysicsSystem::JobResolveCCDContacts(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// Read/write body access
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::ReadWrite);

	// We activate bodies that we collide with
	BodyManager::GrantActiveBodiesAccess grant_active(true, false);
#endif

	uint32 num_active_bodies_after_find_collisions = ioStep->mActiveBodyReadIdx;
	TempAllocator *temp_allocator = ioContext->mTempAllocator;

	// Check if there's anything to do
	uint num_ccd_bodies = ioStep->mNumCCDBodies;
	if (num_ccd_bodies > 0)
	{
		// Sort on fraction so that we process earliest collisions first
		// PlayForge v7-28: Partition CCD hits vs misses in O(N) and QuickSort ONLY hit bodies (misses have fraction=1.0 and zero collisions,
		// so sorting ~80 hits instead of ~1500 free-falling CCD bodies is 20x faster with 100% bit-exact deterministic order!).
		CCDBody **sorted_ccd_bodies = (CCDBody **)temp_allocator->Allocate(num_ccd_bodies * sizeof(CCDBody *));
		JPH_SCOPE_EXIT([temp_allocator, sorted_ccd_bodies, num_ccd_bodies]{ temp_allocator->Free(sorted_ccd_bodies, num_ccd_bodies * sizeof(CCDBody *)); });
		uint num_ccd_hits = 0;
		{
			JPH_PROFILE("Sort");

			CCDBody *src_ccd_bodies = ioStep->mCCDBodies;
			auto ccd_less = [](const CCDBody *inBody1, const CCDBody *inBody2)
			{
				if (inBody1->mFractionPlusSlop != inBody2->mFractionPlusSlop)
					return inBody1->mFractionPlusSlop < inBody2->mFractionPlusSlop;

				return inBody1->mBodyID1 < inBody2->mBodyID1;
			};

			// PlayForge v7-28.1: Gate O(N) hit/miss partition on num_ccd_bodies >= 128 so small high-hit-rate CCD scenes
			// (e.g. #14 Plunger) avoid extra 160B struct scans, while large sparse-hit scenes (#64 1600 convex) skip sorting misses.
			if (num_ccd_bodies >= 128u)
			{
				uint miss_write = num_ccd_bodies;
				for (uint i = 0; i < num_ccd_bodies; ++i)
				{
					CCDBody *cb = src_ccd_bodies + i;
					if (!cb->mBodyID2.IsInvalid())
						sorted_ccd_bodies[num_ccd_hits++] = cb;
					else
						sorted_ccd_bodies[--miss_write] = cb;
				}
				if (num_ccd_hits > 1u)
					QuickSort(sorted_ccd_bodies, sorted_ccd_bodies + num_ccd_hits, ccd_less);
			}
			else
			{
				CCDBody **dst_ccd_bodies = sorted_ccd_bodies;
				CCDBody **dst_ccd_bodies_end = dst_ccd_bodies + num_ccd_bodies;
				while (dst_ccd_bodies < dst_ccd_bodies_end)
					*(dst_ccd_bodies++) = src_ccd_bodies++;
				QuickSort(sorted_ccd_bodies, sorted_ccd_bodies + num_ccd_bodies, ccd_less);
			}
		}

		// We can collide with bodies that are not active, we track them here so we can activate them in one go at the end.
		// This is also needed because we can't modify the active body array while we iterate it.
		static constexpr int cBodiesBatch = 64;
		BodyID *bodies_to_activate = (BodyID *)JPH_STACK_ALLOC(cBodiesBatch * sizeof(BodyID));
		int num_bodies_to_activate = 0;

		// We can move bodies that are not part of an island. In this case we need to notify the broadphase of the movement.
		BodyID *bodies_to_update_bounds = (BodyID *)JPH_STACK_ALLOC(cBodiesBatch * sizeof(BodyID));
		int num_bodies_to_update_bounds = 0;

		for (uint i = 0; i < num_ccd_bodies; ++i)
		{
			if (i + 4u < num_ccd_bodies)
				PlayForgePrefetch(&mBodyManager.GetBody(sorted_ccd_bodies[i + 4u]->mBodyID1));
			const CCDBody *ccd_body = sorted_ccd_bodies[i];
			Body &body1 = mBodyManager.GetBody(ccd_body->mBodyID1);
			MotionProperties *body_mp = body1.GetMotionProperties();

			// If there was a hit
			if (!ccd_body->mBodyID2.IsInvalid())
			{
				Body &body2 = mBodyManager.GetBody(ccd_body->mBodyID2);

				// Determine if the other body has a CCD body
				CCDBody *ccd_body2 = sGetCCDBody(body2, ioStep);
				if (ccd_body2 != nullptr)
				{
					JPH_ASSERT(ccd_body2->mBodyID2 != ccd_body->mBodyID1, "If we collided with another body, that other body should have ignored collisions with us!");

					// Check if the other body found a hit that is further away
					if (ccd_body2->mFraction > ccd_body->mFraction)
					{
						// Reset the colliding body of the other CCD body. The other body will shorten its distance traveled and will not do any collision response (we'll do that).
						// This means that at this point we have triggered a contact point add/persist for our further hit by accident for the other body.
						// We accept this as calling the contact point callbacks here would require persisting the manifolds up to this point and doing the callbacks single threaded.
						ccd_body2->mBodyID2 = BodyID();
						ccd_body2->mFractionPlusSlop = ccd_body->mFraction;
					}
				}

				// If the other body moved less than us before hitting something, we're not colliding with it so we again have triggered contact point add/persist callbacks by accident.
				// We'll just move to the collision position anyway (as that's the last position we know is good), but we won't do any collision response.
				if (ccd_body2 == nullptr || ccd_body2->mFraction >= ccd_body->mFraction)
				{
					const ContactSettings &contact_settings = ccd_body->mContactSettings;

					// Calculate contact point velocity for body 1
					Vec3 r1_plus_u = Vec3(ccd_body->mContactPointOn2 - (body1.GetCenterOfMassPosition() + ccd_body->mFraction * ccd_body->mDeltaPosition));
					Vec3 v1 = body1.GetPointVelocityCOM(r1_plus_u);

					// Calculate inverse mass for body 1
					float inv_m1 = contact_settings.mInvMassScale1 * body_mp->GetInverseMass();

					if (body2.IsRigidBody())
					{
						// Calculate contact point velocity for body 2
						Vec3 r2 = Vec3(ccd_body->mContactPointOn2 - body2.GetCenterOfMassPosition());
						Vec3 v2 = body2.GetPointVelocityCOM(r2);

						// Calculate relative contact velocity
						Vec3 relative_velocity = v2 - v1;
						float normal_velocity = relative_velocity.Dot(ccd_body->mContactNormal);

						// Calculate velocity bias due to restitution
						float normal_velocity_bias;
						if (contact_settings.mCombinedRestitution > 0.0f && normal_velocity < -mPhysicsSettings.mMinVelocityForRestitution)
							normal_velocity_bias = contact_settings.mCombinedRestitution * normal_velocity;
						else
							normal_velocity_bias = 0.0f;

						// Get inverse mass of body 2
						float inv_m2 = body2.GetMotionPropertiesUnchecked() != nullptr? contact_settings.mInvMassScale2 * body2.GetMotionPropertiesUnchecked()->GetInverseMassUnchecked() : 0.0f;

						// Solve contact constraint
						AxisConstraintPart contact_constraint;
						contact_constraint.CalculateConstraintPropertiesWithMassOverride(body1, inv_m1, contact_settings.mInvInertiaScale1, r1_plus_u, body2, inv_m2, contact_settings.mInvInertiaScale2, r2, ccd_body->mContactNormal, normal_velocity_bias);
						contact_constraint.SolveVelocityConstraintWithMassOverride(body1, inv_m1, body2, inv_m2, ccd_body->mContactNormal, -FLT_MAX, FLT_MAX);

						// Apply friction
						if (contact_settings.mCombinedFriction > 0.0f)
						{
							// Calculate friction direction by removing normal velocity from the relative velocity
							Vec3 friction_direction = relative_velocity - normal_velocity * ccd_body->mContactNormal;
							float friction_direction_len_sq = friction_direction.LengthSq();
							if (friction_direction_len_sq > 1.0e-12f)
							{
								// Normalize friction direction
								friction_direction /= sqrt(friction_direction_len_sq);

								// Calculate max friction impulse
								float max_lambda_f = contact_settings.mCombinedFriction * contact_constraint.GetTotalLambda();

								AxisConstraintPart friction;
								friction.CalculateConstraintPropertiesWithMassOverride(body1, inv_m1, contact_settings.mInvInertiaScale1, r1_plus_u, body2, inv_m2, contact_settings.mInvInertiaScale2, r2, friction_direction);
								friction.SolveVelocityConstraintWithMassOverride(body1, inv_m1, body2, inv_m2, friction_direction, -max_lambda_f, max_lambda_f);
							}
						}

						// Clamp velocity of body 2
						if (body2.IsDynamic())
						{
							MotionProperties *body2_mp = body2.GetMotionProperties();
							body2_mp->ClampLinearVelocity();
							body2_mp->ClampAngularVelocity();
						}
					}
					else
					{
						SoftBodyMotionProperties *soft_mp = static_cast<SoftBodyMotionProperties *>(body2.GetMotionProperties());
						const SoftBodyShape *soft_shape = static_cast<const SoftBodyShape *>(body2.GetShape());

						// Convert the sub shape ID of the soft body to a face
						uint32 face_idx = soft_shape->GetFaceIndex(ccd_body->mSubShapeID2);
						const SoftBodyMotionProperties::Face &face = soft_mp->GetFace(face_idx);

						// Get vertices of the face
						SoftBodyMotionProperties::Vertex &vtx0 = soft_mp->GetVertex(face.mVertex[0]);
						SoftBodyMotionProperties::Vertex &vtx1 = soft_mp->GetVertex(face.mVertex[1]);
						SoftBodyMotionProperties::Vertex &vtx2 = soft_mp->GetVertex(face.mVertex[2]);

						// Inverse mass of the face
						float vtx0_mass = vtx0.mInvMass > 0.0f? 1.0f / vtx0.mInvMass : 1.0e10f;
						float vtx1_mass = vtx1.mInvMass > 0.0f? 1.0f / vtx1.mInvMass : 1.0e10f;
						float vtx2_mass = vtx2.mInvMass > 0.0f? 1.0f / vtx2.mInvMass : 1.0e10f;
						float inv_m2 = 1.0f / (vtx0_mass + vtx1_mass + vtx2_mass);

						// Calculate barycentric coordinates of the contact point on the soft body's face
						float u, v, w;
						RMat44 inv_body2_transform = body2.GetInverseCenterOfMassTransform();
						Vec3 local_contact = Vec3(inv_body2_transform * ccd_body->mContactPointOn2);
						ClosestPoint::GetBaryCentricCoordinates(vtx0.mPosition - local_contact, vtx1.mPosition - local_contact, vtx2.mPosition - local_contact, u, v, w);

						// Calculate contact point velocity for the face
						Vec3 v2 = inv_body2_transform.Multiply3x3Transposed(u * vtx0.mVelocity + v * vtx1.mVelocity + w * vtx2.mVelocity);
						float normal_velocity = (v2 - v1).Dot(ccd_body->mContactNormal);

						// Calculate velocity bias due to restitution
						float normal_velocity_bias;
						if (contact_settings.mCombinedRestitution > 0.0f && normal_velocity < -mPhysicsSettings.mMinVelocityForRestitution)
							normal_velocity_bias = contact_settings.mCombinedRestitution * normal_velocity;
						else
							normal_velocity_bias = 0.0f;

						// Calculate resulting velocity change (the math here is similar to AxisConstraintPart but without an inertia term for body 2 as we treat it as a point mass)
						Vec3 r1_plus_u_x_n = r1_plus_u.Cross(ccd_body->mContactNormal);
						Vec3 invi1_r1_plus_u_x_n = contact_settings.mInvInertiaScale1 * body1.GetInverseInertia().Multiply3x3(r1_plus_u_x_n);
						float jv = r1_plus_u_x_n.Dot(body_mp->GetAngularVelocity()) - normal_velocity - normal_velocity_bias;
						float inv_effective_mass = inv_m1 + inv_m2 + invi1_r1_plus_u_x_n.Dot(r1_plus_u_x_n);
						float lambda = jv / inv_effective_mass;
						body_mp->SubLinearVelocityStep((lambda * inv_m1) * ccd_body->mContactNormal);
						body_mp->SubAngularVelocityStep(lambda * invi1_r1_plus_u_x_n);
						Vec3 delta_v2 = inv_body2_transform.Multiply3x3(lambda * ccd_body->mContactNormal);
						vtx0.mVelocity += delta_v2 * vtx0.mInvMass;
						vtx1.mVelocity += delta_v2 * vtx1.mInvMass;
						vtx2.mVelocity += delta_v2 * vtx2.mInvMass;

						// If there's a contact listener, we need to flag this vertex as having had collision and force a contact callback.
						// Note that during the soft body update that follows this, it is likely that a new collision will be found and that this will be overwritten.
						if (mSoftBodyContactListener != nullptr)
						{
							BodyID body_id = ccd_body->mBodyID1;
							Vec3 local_normal = inv_body2_transform.Multiply3x3(ccd_body->mContactNormal);
							Plane contact_plane = Plane::sFromPointAndNormal(local_contact, local_normal);
							vtx0.MarkCCDContact(body_id, contact_plane);
							vtx1.MarkCCDContact(body_id, contact_plane);
							vtx2.MarkCCDContact(body_id, contact_plane);
							soft_mp->RequestContactCallback();
						}
					}

					// Clamp velocity of body 1
					body_mp->ClampLinearVelocity();
					body_mp->ClampAngularVelocity();

					// Activate the 2nd body if it is not already active
					if (body2.IsDynamic() && !body2.IsActive())
					{
						bodies_to_activate[num_bodies_to_activate++] = ccd_body->mBodyID2;
						if (num_bodies_to_activate == cBodiesBatch)
						{
							// Batch is full, activate now
							mBodyManager.ActivateBodies(bodies_to_activate, num_bodies_to_activate);
							num_bodies_to_activate = 0;
						}
					}

				#ifdef JPH_DEBUG_RENDERER
					if (sDrawMotionQualityLinearCast)
					{
						// Draw the collision location
						RMat44 collision_transform = body1.GetCenterOfMassTransform().PostTranslated(ccd_body->mFraction * ccd_body->mDeltaPosition);
						body1.GetShape()->Draw(DebugRenderer::sInstance, collision_transform, Vec3::sOne(), Color::sYellow, false, true);

						// Draw the collision location + slop
						RMat44 collision_transform_plus_slop = body1.GetCenterOfMassTransform().PostTranslated(ccd_body->mFractionPlusSlop * ccd_body->mDeltaPosition);
						body1.GetShape()->Draw(DebugRenderer::sInstance, collision_transform_plus_slop, Vec3::sOne(), Color::sOrange, false, true);

						// Draw contact normal
						DebugRenderer::sInstance->DrawArrow(ccd_body->mContactPointOn2, ccd_body->mContactPointOn2 - ccd_body->mContactNormal, Color::sYellow, 0.1f);

						// Draw post contact velocity
						DebugRenderer::sInstance->DrawArrow(collision_transform.GetTranslation(), collision_transform.GetTranslation() + body1.GetLinearVelocity(), Color::sOrange, 0.1f);
						DebugRenderer::sInstance->DrawArrow(collision_transform.GetTranslation(), collision_transform.GetTranslation() + body1.GetAngularVelocity(), Color::sPurple, 0.1f);
					}
				#endif // JPH_DEBUG_RENDERER
				}
			}

			// Update body position
			body1.AddPositionStep(ccd_body->mDeltaPosition * ccd_body->mFractionPlusSlop);

			// If the body was activated due to an earlier CCD step it will have an index in the active
			// body list that it higher than the highest one we processed during FindCollisions
			// which means it hasn't been assigned an island and will not be updated by an island
			// this means that we need to update its bounds manually
			if (body_mp->GetIndexInActiveBodiesInternal() >= num_active_bodies_after_find_collisions)
			{
				body1.CalculateWorldSpaceBoundsInternal();
				bodies_to_update_bounds[num_bodies_to_update_bounds++] = body1.GetID();
				if (num_bodies_to_update_bounds == cBodiesBatch)
				{
					// Buffer full, flush now
					mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
					num_bodies_to_update_bounds = 0;
				}
			}
		}

		// Activate the requested bodies
		if (num_bodies_to_activate > 0)
			mBodyManager.ActivateBodies(bodies_to_activate, num_bodies_to_activate);

		// Notify change bounds on requested bodies
		if (num_bodies_to_update_bounds > 0)
			mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
	}

	// Ensure we free the CCD bodies array now, will not call the destructor!
	if (ioStep->mActiveBodyToCCDBody != nullptr)
	{
		temp_allocator->Free(ioStep->mActiveBodyToCCDBody, ioStep->mNumActiveBodyToCCDBody * sizeof(int));
		ioStep->mActiveBodyToCCDBody = nullptr;
		ioStep->mNumActiveBodyToCCDBody = 0;
	}
	if (ioStep->mCCDBodies != nullptr)
	{
		temp_allocator->Free(ioStep->mCCDBodies, ioStep->mCCDBodiesCapacity * sizeof(CCDBody));
		ioStep->mCCDBodies = nullptr;
		ioStep->mCCDBodiesCapacity = 0;
	}
}

void PhysicsSystem::JobContactRemovedCallbacks(const PhysicsUpdateContext::Step *ioStep)
{
#ifdef JPH_ENABLE_ASSERTS
	// We don't touch any bodies
	BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::None);
#endif

	// Reset the Body::EFlags::InvalidateContactCache flag for all bodies
	mBodyManager.ValidateContactCacheForAllBodies();

	// Finalize the contact cache (this swaps the read and write versions of the contact cache)
	// Trigger all contact removed callbacks by looking at last step contact points that have not been flagged as reused
	mContactManager.FinalizeContactCacheAndCallContactPointRemovedCallbacks(ioStep->mNumBodyPairs, ioStep->mNumManifolds);
}

class PhysicsSystem::BodiesToSleep : public NonCopyable
{
public:
	static constexpr int	cBodiesToSleepSize = 512;
	static constexpr int	cMaxBodiesToPutInBuffer = 128;

	inline					BodiesToSleep(BodyManager &inBodyManager, BodyID *inBodiesToSleepBuffer) : mBodyManager(inBodyManager), mBodiesToSleepBuffer(inBodiesToSleepBuffer), mBodiesToSleepCur(inBodiesToSleepBuffer) { }

	inline					~BodiesToSleep()
	{
		// Flush the bodies to sleep buffer
		int num_bodies_in_buffer = int(mBodiesToSleepCur - mBodiesToSleepBuffer);
		if (num_bodies_in_buffer > 0)
			mBodyManager.DeactivateBodies(mBodiesToSleepBuffer, num_bodies_in_buffer);
	}

	inline void				PutToSleep(const BodyID *inBegin, const BodyID *inEnd)
	{
		int num_bodies_to_sleep = int(inEnd - inBegin);
		if (num_bodies_to_sleep > cMaxBodiesToPutInBuffer)
		{
			// Too many bodies, deactivate immediately
			mBodyManager.DeactivateBodies(inBegin, num_bodies_to_sleep);
		}
		else
		{
			// Check if there's enough space in the bodies to sleep buffer
			int num_bodies_in_buffer = int(mBodiesToSleepCur - mBodiesToSleepBuffer);
			if (num_bodies_in_buffer + num_bodies_to_sleep > cBodiesToSleepSize)
			{
				// Flush the bodies to sleep buffer
				mBodyManager.DeactivateBodies(mBodiesToSleepBuffer, num_bodies_in_buffer);
				mBodiesToSleepCur = mBodiesToSleepBuffer;
			}

			// Copy the bodies in the buffer
			memcpy(mBodiesToSleepCur, inBegin, num_bodies_to_sleep * sizeof(BodyID));
			mBodiesToSleepCur += num_bodies_to_sleep;
		}
	}

private:
	BodyManager &			mBodyManager;
	BodyID *				mBodiesToSleepBuffer;
	BodyID *				mBodiesToSleepCur;
};

class PhysicsSystem::BodiesToUpdateBounds
{
public:
	// PlayForge v7-14: Keep batching for tiny 1..8 body islands (#29/#30/#57/#60) while capping buffer to 64 (L1-resident)
	// and flushing 9+ body islands (#55/#58/#77) immediately while Body structs remain hot in L1 cache.
	static constexpr int	cBufferSize = 64;
	static constexpr int	cMaxBatchCount = 8;

	inline					BodiesToUpdateBounds(BroadPhase *inBroadPhase, BodyID *inBuffer, bool inEnabled) :
		mBroadPhase(inBroadPhase), mBuffer(inBuffer), mCur(inBuffer), mEnabled(inEnabled) { }

	inline					~BodiesToUpdateBounds()
	{
		Flush();
	}

	inline void				Flush()
	{
		int count = int(mCur - mBuffer);
		if (count > 0)
		{
			mBroadPhase->NotifyBodiesAABBChanged(mBuffer, count, false);
			mCur = mBuffer;
		}
	}

	inline void				NotifyChanged(BodyID *inBegin, int inCount)
	{
		if (!mEnabled || inCount > cMaxBatchCount)
		{
			mBroadPhase->NotifyBodiesAABBChanged(inBegin, inCount, false);
			return;
		}
		if (int(mCur - mBuffer) + inCount > cBufferSize)
			Flush();
		memcpy(mCur, inBegin, inCount * sizeof(BodyID));
		mCur += inCount;
	}

private:
	BroadPhase *			mBroadPhase;
	BodyID *				mBuffer;
	BodyID *				mCur;
	bool					mEnabled;
};

void PhysicsSystem::RunPartialIslandDeactivation(uint32 inIslandIndex, BodyID *inBodiesBegin, BodyID *inBodiesEnd, const PhysicsUpdateContext *ioContext, float inMaxMovement, float inTimeBeforeSleep, bool inProfIsl0, BodiesToSleep &ioBodiesToSleep, BodiesToUpdateBounds &ioBodiesToUpdateBounds, bool inUseStage10e)
{
#if defined(JPH_CPU_WASM) && !defined(__EMSCRIPTEN_PTHREADS__)
	static Array<uint32> s_ps_stamps;
	static uint32 s_ps_epoch = 4;
	static Array<BodyID> s_ps_sleep_ids;
#else
	thread_local Array<uint32> s_ps_stamps;
	thread_local uint32 s_ps_epoch = 4;
	thread_local Array<BodyID> s_ps_sleep_ids;
#endif
	const size_t max_bodies = mBodyManager.GetMaxBodies();
	if (s_ps_stamps.size() < max_bodies)
		s_ps_stamps.resize(max_bodies, 0);
	if (s_ps_epoch >= 0xFFFFFFF0u)
	{
		memset(s_ps_stamps.data(), 0, s_ps_stamps.size() * sizeof(uint32));
		s_ps_epoch = 4;
	}
	const uint32 ps_can_sleep = s_ps_epoch;
	const uint32 ps_hop1 = s_ps_epoch + 1;
	s_ps_epoch += 4;
	uint32 *ps_stamps = s_ps_stamps.data();

	int all_can_sleep = int(ECanSleep::CanSleep);
	uint32_t pf_can_sleep_cnt = 0;

	BodyID changed_buf[256];
	int changed_count = 0;
	auto flush_changed = [&]() {
		if (changed_count > 0)
		{
			ioBodiesToUpdateBounds.NotifyChanged(changed_buf, changed_count);
			changed_count = 0;
		}
	};

	for (const BodyID *body_id = inBodiesBegin; body_id < inBodiesEnd; ++body_id)
	{
		Body &body = mBodyManager.GetBody(*body_id);
		if (inUseStage10e)
		{
			const AABox prev_bounds = body.GetWorldSpaceBounds();
			body.CalculateWorldSpaceBoundsInternal();
			if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
			{
				changed_buf[changed_count++] = *body_id;
				if (changed_count == 256)
					flush_changed();
			}
		}
		else
		{
			body.CalculateWorldSpaceBoundsInternal();
		}
		const int cs = int(body.UpdateSleepStateInternal(ioContext->mStepDeltaTime, inMaxMovement, inTimeBeforeSleep));
		all_can_sleep &= cs;
		if (cs)
		{
			++pf_can_sleep_cnt;
			if (body.IsDynamic() && !body.IsSensor())
				ps_stamps[body_id->GetIndex()] = ps_can_sleep;
		}
		MotionProperties *mp = body.GetMotionProperties();
		mp->ResetForce();
		mp->ResetTorque();
	}
	if (inUseStage10e)
		flush_changed();
	else
		ioBodiesToUpdateBounds.NotifyChanged(inBodiesBegin, int(inBodiesEnd - inBodiesBegin));

	if (inProfIsl0)
		g_playforge_last_step_profile.can_sleep_in_max_island = pf_can_sleep_cnt;

	if (all_can_sleep == int(ECanSleep::CanSleep))
	{
		ioBodiesToSleep.PutToSleep(inBodiesBegin, inBodiesEnd);
	}
	else if (pf_can_sleep_cnt >= 8)
	{
		// Stage 5B-2: Only block sleeping for direct (1-hop) neighbors of truly moving/kinematic bodies.
		// Quietly settling neighbors (|v| <= 0.20 m/s, |w| <= 0.30 rad/s) won't wake sleeping bodies on the next frame (quiet boundary).
		uint32 *contacts_begin = nullptr, *contacts_end = nullptr;
		if (mIslandBuilder.GetContactsInIsland(inIslandIndex, contacts_begin, contacts_end))
		{
			auto is_moving_disturber = [&](const Body *b, uint32 st) -> bool {
				if (b->IsKinematic())
					return true;
				if (!b->IsDynamic() || !b->IsActive() || st == ps_can_sleep || st == ps_hop1)
					return false;
				const MotionProperties *mp = b->GetMotionPropertiesUnchecked();
				return mp->GetLinearVelocity().LengthSq() > 0.04f || mp->GetAngularVelocity().LengthSq() > 0.09f;
			};
			for (const uint32 *c = contacts_begin; c < contacts_end; ++c)
			{
				const Body *b1, *b2;
				mContactManager.GetAffectedBodies(*c, b1, b2);
				const uint32 idx1 = b1->GetID().GetIndex();
				const uint32 idx2 = b2->GetID().GetIndex();
				const uint32 st1 = ps_stamps[idx1];
				const uint32 st2 = ps_stamps[idx2];
				if (st2 == ps_can_sleep && is_moving_disturber(b1, st1))
					ps_stamps[idx2] = ps_hop1;
				if (st1 == ps_can_sleep && is_moving_disturber(b2, st2))
					ps_stamps[idx1] = ps_hop1;
			}
		}

		s_ps_sleep_ids.clear();
		for (const BodyID *body_id = inBodiesBegin; body_id < inBodiesEnd; ++body_id)
		{
			if (ps_stamps[body_id->GetIndex()] == ps_can_sleep)
				s_ps_sleep_ids.push_back(*body_id);
		}
		if (!s_ps_sleep_ids.empty())
			ioBodiesToSleep.PutToSleep(s_ps_sleep_ids.data(), s_ps_sleep_ids.data() + s_ps_sleep_ids.size());
	}
}

void PhysicsSystem::RunPartialIslandDeactivationPostSleep(uint32 inIslandIndex, const BodyID *inBodiesBegin, const BodyID *inBodiesEnd, float inTimeBeforeSleep, BodiesToSleep &ioBodiesToSleep)
{
#if defined(JPH_CPU_WASM) && !defined(__EMSCRIPTEN_PTHREADS__)
	static Array<uint32> s_ps_stamps;
	static uint32 s_ps_epoch = 4;
	static Array<BodyID> s_ps_sleep_ids;
#else
	thread_local Array<uint32> s_ps_stamps;
	thread_local uint32 s_ps_epoch = 4;
	thread_local Array<BodyID> s_ps_sleep_ids;
#endif
	const size_t max_bodies = mBodyManager.GetMaxBodies();
	if (s_ps_stamps.size() < max_bodies)
		s_ps_stamps.resize(max_bodies, 0);
	if (s_ps_epoch >= 0xFFFFFFF0u)
	{
		memset(s_ps_stamps.data(), 0, s_ps_stamps.size() * sizeof(uint32));
		s_ps_epoch = 4;
	}
	const uint32 ps_can_sleep = s_ps_epoch;
	const uint32 ps_hop1 = s_ps_epoch + 1;
	s_ps_epoch += 4;
	uint32 *ps_stamps = s_ps_stamps.data();

	for (const BodyID *body_id = inBodiesBegin; body_id < inBodiesEnd; ++body_id)
	{
		const Body &body = mBodyManager.GetBody(*body_id);
		if (body.IsDynamic() && !body.IsSensor() && body.GetAllowSleeping() && body.GetMotionPropertiesUnchecked()->GetSleepTestTimer() >= inTimeBeforeSleep)
			ps_stamps[body_id->GetIndex()] = ps_can_sleep;
	}

	uint32 *contacts_begin = nullptr, *contacts_end = nullptr;
	if (mIslandBuilder.GetContactsInIsland(inIslandIndex, contacts_begin, contacts_end))
	{
		auto is_moving_disturber = [&](const Body *b, uint32 st) -> bool {
			if (b->IsKinematic())
				return true;
			if (!b->IsDynamic() || !b->IsActive() || st == ps_can_sleep || st == ps_hop1)
				return false;
			const MotionProperties *mp = b->GetMotionPropertiesUnchecked();
			return mp->GetLinearVelocity().LengthSq() > 0.04f || mp->GetAngularVelocity().LengthSq() > 0.09f;
		};
		for (const uint32 *c = contacts_begin; c < contacts_end; ++c)
		{
			const Body *b1, *b2;
			mContactManager.GetAffectedBodies(*c, b1, b2);
			const uint32 idx1 = b1->GetID().GetIndex();
			const uint32 idx2 = b2->GetID().GetIndex();
			const uint32 st1 = ps_stamps[idx1];
			const uint32 st2 = ps_stamps[idx2];
			if (st2 == ps_can_sleep && is_moving_disturber(b1, st1))
				ps_stamps[idx2] = ps_hop1;
			if (st1 == ps_can_sleep && is_moving_disturber(b2, st2))
				ps_stamps[idx1] = ps_hop1;
		}
	}

	s_ps_sleep_ids.clear();
	for (const BodyID *body_id = inBodiesBegin; body_id < inBodiesEnd; ++body_id)
	{
		if (ps_stamps[body_id->GetIndex()] == ps_can_sleep)
			s_ps_sleep_ids.push_back(*body_id);
	}
	if (!s_ps_sleep_ids.empty())
		ioBodiesToSleep.PutToSleep(s_ps_sleep_ids.data(), s_ps_sleep_ids.data() + s_ps_sleep_ids.size());
}

void PhysicsSystem::CheckSleepAndUpdateBounds(uint32 inIslandIndex, const PhysicsUpdateContext *ioContext, const PhysicsUpdateContext::Step *ioStep, BodiesToSleep &ioBodiesToSleep, BodiesToUpdateBounds &ioBodiesToUpdateBounds)
{
	// Get the bodies that belong to this island
	BodyID *bodies_begin, *bodies_end;
	mIslandBuilder.GetBodiesInIsland(inIslandIndex, bodies_begin, bodies_end);

	// Stage 10E: Lazy QuadTree AABB refit skip - when a body's new AABB stays inside its previous AABB,
	// QuadTree leaf bounds (>= prev_bounds) already contain it, making NotifyBodiesAABBChanged a guaranteed no-op!
	const bool use_stage10e = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 32) != 0;
	BodyID changed_buf[256];
	int changed_count = 0;
	bool filtered_bounds = false;
	auto emit_changed_bound = [&](BodyID inID) {
		changed_buf[changed_count++] = inID;
		if (changed_count == 256)
		{
			ioBodiesToUpdateBounds.NotifyChanged(changed_buf, changed_count);
			changed_count = 0;
		}
	};

	// Only check sleeping in the last step
	// Also resets force and torque used during the apply gravity phase
	if (ioStep->mIsLast)
	{
		JPH_PROFILE("Check Sleeping");

		static_assert(int(ECanSleep::CannotSleep) == 0 && int(ECanSleep::CanSleep) == 1, "Loop below makes this assumption");
		const bool allow_sleep = mPhysicsSettings.mAllowSleeping;
		const bool fast_7d1 = (g_playforge_stage7_flags.load(std::memory_order_relaxed) & 1) != 0;

		if (fast_7d1 && !allow_sleep)
		{
			// Stage 7D-1: When sleeping is globally disabled, skip UpdateSleepStateInternal & TLS guards completely.
			filtered_bounds = use_stage10e;
			const bool do_isl_pf = (bodies_end - bodies_begin) >= 64;
			for (const BodyID *body_id = bodies_begin; body_id < bodies_end; ++body_id)
			{
				if (do_isl_pf && body_id + 4 < bodies_end)
					PlayForgePrefetch(&mBodyManager.GetBody(body_id[4]));
				Body &body = mBodyManager.GetBody(*body_id);
				if (use_stage10e)
				{
					const AABox prev_bounds = body.GetWorldSpaceBounds();
					body.CalculateWorldSpaceBoundsInternal();
					if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
						emit_changed_bound(*body_id);
				}
				else
				{
					body.CalculateWorldSpaceBoundsInternal();
				}
				MotionProperties *mp = body.GetMotionProperties();
				mp->ResetForce();
				mp->ResetTorque();
			}
		}
		else
		{
			const float time_before_sleep = mPhysicsSettings.mTimeBeforeSleep;
			const float max_movement = mPhysicsSettings.mPointVelocitySleepThreshold * time_before_sleep;
			const uint32 island_body_count = uint32(bodies_end - bodies_begin);
			const bool pf_prof_isl0 = (inIslandIndex == 0) && g_playforge_jolt_profile.load(std::memory_order_relaxed);
			bool pf_try_partial = allow_sleep
				&& island_body_count >= 32
				&& (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 32) != 0;
			if (pf_try_partial)
			{
				uint32 *jc_begin = nullptr, *jc_end = nullptr;
				if (mIslandBuilder.GetConstraintsInIsland(inIslandIndex, jc_begin, jc_end))
					pf_try_partial = false;
			}

			if (pf_try_partial)
			{
				RunPartialIslandDeactivation(inIslandIndex, bodies_begin, bodies_end, ioContext, max_movement, time_before_sleep, pf_prof_isl0, ioBodiesToSleep, ioBodiesToUpdateBounds, use_stage10e);
				return;
			}
			else
			{
				int all_can_sleep = allow_sleep ? int(ECanSleep::CanSleep) : int(ECanSleep::CannotSleep);
				uint32_t pf_can_sleep_cnt = 0;
				filtered_bounds = use_stage10e;

				for (const BodyID *body_id = bodies_begin; body_id < bodies_end; ++body_id)
				{
					Body &body = mBodyManager.GetBody(*body_id);
					if (use_stage10e)
					{
						const AABox prev_bounds = body.GetWorldSpaceBounds();
						body.CalculateWorldSpaceBoundsInternal();
						if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
							emit_changed_bound(*body_id);
					}
					else
					{
						body.CalculateWorldSpaceBoundsInternal();
					}
					const int cs = int(body.UpdateSleepStateInternal(ioContext->mStepDeltaTime, max_movement, time_before_sleep));
					all_can_sleep &= cs;
					if (cs)
						++pf_can_sleep_cnt;
					MotionProperties *mp = body.GetMotionProperties();
					mp->ResetForce();
					mp->ResetTorque();
				}
				if (pf_prof_isl0)
					g_playforge_last_step_profile.can_sleep_in_max_island = pf_can_sleep_cnt;

				if (all_can_sleep == int(ECanSleep::CanSleep))
					ioBodiesToSleep.PutToSleep(bodies_begin, bodies_end);
			}
		}
	}
	else
	{
		JPH_PROFILE("Update Bounds");

		// Update bounding box only for all other steps
		filtered_bounds = use_stage10e;
		for (const BodyID *body_id = bodies_begin; body_id < bodies_end; ++body_id)
		{
			Body &body = mBodyManager.GetBody(*body_id);
			if (use_stage10e)
			{
				const AABox prev_bounds = body.GetWorldSpaceBounds();
				body.CalculateWorldSpaceBoundsInternal();
				if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
					emit_changed_bound(*body_id);
			}
			else
			{
				body.CalculateWorldSpaceBoundsInternal();
			}
		}
	}

	// Notify broadphase of changed objects (find ccd contacts can do linear casts in the next step, so we need to do this every step)
	// Note: Shuffles the BodyID's around!!!
	if (filtered_bounds)
	{
		if (changed_count > 0)
			ioBodiesToUpdateBounds.NotifyChanged(changed_buf, changed_count);
	}
	else
	{
		ioBodiesToUpdateBounds.NotifyChanged(bodies_begin, int(bodies_end - bodies_begin));
	}
}

void PhysicsSystem::JobSolvePositionConstraints(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep, int inJobIndex)
{
	// PlayForge v7-28: Pure-contact non-CCD !allow_sleep steps already completed bounds + force reset L1-hot inside JobIntegrateVelocity!
	if (ioStep->mFusedPosBoundsInIntegrate)
		return;

#ifdef JPH_ENABLE_ASSERTS
	// We fix up position errors
	BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::ReadWrite);

	// Can only deactivate bodies
	BodyManager::GrantActiveBodiesAccess grant_active(false, true);
#endif

	float delta_time = ioContext->mStepDeltaTime;
	float baumgarte = mPhysicsSettings.mBaumgarte;
	Constraint **active_constraints = ioContext->mActiveConstraints;

	const int stage5_flags = g_playforge_stage5_flags.load(std::memory_order_relaxed);
	const bool use_spin_backoff = (stage5_flags & 1) != 0;
	const bool use_sticky_affinity = (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 512) != 0;
	const bool use_batch_island_claim = (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 4) != 0;
	const bool use_stage10_baumgarte = ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0) && !mContactManager.HasMeshContact();
	const bool use_stage10e = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 32) != 0;
	const bool batch_aabb = (stage5_flags & 4) != 0;
	const bool use_stage11c = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 4) != 0;
	const uint32 num_total_islands = mIslandBuilder.GetNumIslands();
	const uint max_concurrency = uint(max(1, ioContext->GetMaxConcurrency()));
	uint32 batch_island_cur = 0, batch_island_end = 0;
	uint preferred_split_island = use_sticky_affinity ? uint(inJobIndex) : 0u;

	// Keep a buffer of bodies that need to go to sleep in order to not constantly lock the active bodies mutex and create contention between all solving threads
	BodiesToSleep bodies_to_sleep(mBodyManager, (BodyID *)JPH_STACK_ALLOC(BodiesToSleep::cBodiesToSleepSize * sizeof(BodyID)));
	BodiesToUpdateBounds bodies_to_update_bounds(mBroadPhase, (BodyID *)JPH_STACK_ALLOC(BodiesToUpdateBounds::cBufferSize * sizeof(BodyID)), batch_aabb);

	// Stage 11C / PlayForge v7-10: Cooperative parallel bounds + sleep check for pure-contact mega-island
	// (island 0 with >= 512 bodies) works BOTH with allow_sleep=false AND allow_sleep=true (unlocks 16T/4T bounds +
	// Stage 10E lazy QuadTree skip in Godot default allow_sleep=true projects!).
	bool parallel_island0_bounds = false;
	BodyID *mega_bodies_begin = nullptr, *mega_bodies_end = nullptr;
	if (use_stage11c && use_stage10_baumgarte && max_concurrency > 1 && num_total_islands > 0)
	{
		uint32 *c0_b, *c0_e;
		if (!mIslandBuilder.GetConstraintsInIsland(0, c0_b, c0_e))
		{
			mIslandBuilder.GetBodiesInIsland(0, mega_bodies_begin, mega_bodies_end);
			if (uint32(mega_bodies_end - mega_bodies_begin) >= 512u)
				parallel_island0_bounds = true;
		}
	}
	if (parallel_island0_bounds)
	{
		const uint32 mega_count = uint32(mega_bodies_end - mega_bodies_begin);
		const uint32 total_chunks = (mega_count + 127u) >> 7;
		const bool reset_forces = ioStep->mIsLast;
		const bool check_sleep = reset_forces && mPhysicsSettings.mAllowSleeping;
		const float time_before_sleep = mPhysicsSettings.mTimeBeforeSleep;
		const float max_movement = mPhysicsSettings.mPointVelocitySleepThreshold * time_before_sleep;
		BodyID changed_buf[512];
		int changed_count = 0;
		auto flush_changed = [&]() {
			if (changed_count > 0)
			{
				bodies_to_update_bounds.NotifyChanged(changed_buf, changed_count);
				changed_count = 0;
			}
		};
		for (;;)
		{
			const uint32 start = ioStep->mMegaIslandBoundsReadIdx.fetch_add(128u, memory_order_relaxed);
			if (start >= mega_count)
				break;
			const uint32 end = min(start + 128u, mega_count);
			uint32 chunk_can_sleep = 0;
			for (uint32 i = start; i < end; ++i)
			{
				if (i + 4 < end)
					PlayForgePrefetch(&mBodyManager.GetBody(mega_bodies_begin[i + 4]));
				const BodyID bid = mega_bodies_begin[i];
				Body &body = mBodyManager.GetBody(bid);
				if (use_stage10e)
				{
					const AABox prev_bounds = body.GetWorldSpaceBounds();
					body.CalculateWorldSpaceBoundsInternal();
					if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
					{
						changed_buf[changed_count++] = bid;
						if (changed_count == 512)
							flush_changed();
					}
				}
				else
				{
					body.CalculateWorldSpaceBoundsInternal();
					changed_buf[changed_count++] = bid;
					if (changed_count == 512)
						flush_changed();
				}
				if (reset_forces)
				{
					if (check_sleep && body.UpdateSleepStateInternal(delta_time, max_movement, time_before_sleep) == ECanSleep::CanSleep)
						++chunk_can_sleep;
					MotionProperties *mp = body.GetMotionProperties();
					mp->ResetForce();
					mp->ResetTorque();
				}
			}
			if (chunk_can_sleep > 0)
				ioStep->mMegaIslandCanSleepCount.fetch_add(chunk_can_sleep, memory_order_relaxed);
			const uint32 done = ioStep->mMegaIslandChunksDone.fetch_add(1u, memory_order_acq_rel) + 1u;
			if (done == total_chunks && check_sleep)
			{
				const uint32 total_can_sleep = ioStep->mMegaIslandCanSleepCount.load(memory_order_relaxed);
				if (g_playforge_jolt_profile.load(std::memory_order_relaxed))
					g_playforge_last_step_profile.can_sleep_in_max_island = total_can_sleep;
				if (total_can_sleep == mega_count)
					bodies_to_sleep.PutToSleep(mega_bodies_begin, mega_bodies_end);
				else if (total_can_sleep >= 8u && (stage5_flags & 32) != 0)
					RunPartialIslandDeactivationPostSleep(0, mega_bodies_begin, mega_bodies_end, time_before_sleep, bodies_to_sleep);
			}
		}
		flush_changed();
	}

	bool check_islands = true, check_split_islands = mPhysicsSettings.mUseLargeIslandSplitter;
	uint32 wait_spins = 0;
	for (;;)
	{
		// First try to get work from large islands
		if (check_split_islands)
		{
			bool first_iteration;
			uint split_island_index;
			uint32 *constraints_begin, *constraints_end, *contacts_begin, *contacts_end;
			switch (mLargeIslandSplitter.FetchNextBatch(split_island_index, constraints_begin, constraints_end, contacts_begin, contacts_end, first_iteration, nullptr, use_sticky_affinity ? preferred_split_island : 0u))
			{
			case LargeIslandSplitter::EStatus::BatchRetrieved:
				{
					wait_spins = 0;
					if (use_sticky_affinity)
						preferred_split_island = split_island_index;
				#ifdef JPH_TRACK_SIMULATION_STATS
					uint64 start_tick = GetProcessorTickCount();
				#endif

					// Solve the batch (Stage 9C-1: track convergence to skip redundant 2nd NGS position iteration!)
					bool applied_impulse = ConstraintManager::sSolvePositionConstraints(active_constraints, constraints_begin, constraints_end, delta_time, baumgarte);
					applied_impulse |= mContactManager.SolvePositionConstraints(contacts_begin, contacts_end);
					if (applied_impulse)
						mLargeIslandSplitter.NotifyBatchAppliedImpulse(split_island_index);

					// Mark the batch as processed
					bool last_iteration, final_batch;
					mLargeIslandSplitter.MarkBatchProcessed(split_island_index, constraints_begin, constraints_end, contacts_begin, contacts_end, last_iteration, final_batch);

					// The final batch will update all bounds and check sleeping
					if (final_batch)
					{
						CheckSleepAndUpdateBounds(mLargeIslandSplitter.GetIslandIndex(split_island_index), ioContext, ioStep, bodies_to_sleep, bodies_to_update_bounds);
						if (use_sticky_affinity)
							preferred_split_island = split_island_index + max_concurrency;
					}

				#ifdef JPH_TRACK_SIMULATION_STATS
					uint64 num_ticks = GetProcessorTickCount() - start_tick;
					mIslandBuilder.GetIslandStats(mLargeIslandSplitter.GetIslandIndex(split_island_index)).mPositionConstraintTicks.fetch_add(num_ticks, memory_order_relaxed);
				#endif

					// We processed work, loop again
					continue;
				}

			case LargeIslandSplitter::EStatus::WaitingForBatch:
				break;

			case LargeIslandSplitter::EStatus::AllBatchesDone:
				check_split_islands = false;
				break;
			}
		}

		// If that didn't succeed try to process an island
		if (check_islands)
		{
			// Stage 9A-3 / PlayForge v5: Batch-claim 16 small islands (or 128 empty 0-item islands) per atomic
			if (batch_island_cur >= batch_island_end)
			{
				uint32 claim_count = 1u;
				bool claimed_empty_tail = false;
				if (use_batch_island_claim)
				{
					uint32 peek_idx = ioStep->mSolvePositionConstraintsNextIsland.load(memory_order_relaxed);
					if (peek_idx < num_total_islands)
					{
						uint32 *pc_b, *pc_e, *pk_b, *pk_e;
						mIslandBuilder.GetConstraintsInIsland(peek_idx, pc_b, pc_e);
						mIslandBuilder.GetContactsInIsland(peek_idx, pk_b, pk_e);
						const uint peek_items = uint(pc_e - pc_b) + uint(pk_e - pk_b);
						if (peek_items == 0u)
						{
							claim_count = 128u;
							claimed_empty_tail = true;
						}
						else
						{
							uint32 base_claim = 1u;
							if (peek_items <= 8u)
								base_claim = 16u;
							else if (peek_items <= 16u)
								base_claim = 8u;
							else if (peek_items <= 32u)
								base_claim = 4u;
							if (base_claim > 1u)
							{
								const uint32 rem = num_total_islands - peek_idx;
								const uint32 max_fair = max(1u, rem / (max_concurrency * 4u));
								claim_count = min(base_claim, max_fair);
							}
						}
					}
				}
				batch_island_cur = ioStep->mSolvePositionConstraintsNextIsland.fetch_add(claim_count, memory_order_relaxed);
				batch_island_end = min(batch_island_cur + claim_count, num_total_islands);

			#ifndef JPH_TRACK_SIMULATION_STATS
				// PlayForge v5 / v7-10: Fast flat bounds + sleep loop for empty 0-item island tail (works for both allow_sleep=false & true!)
				if (claimed_empty_tail && batch_island_cur < batch_island_end
					&& ioStep->mIsLast
					&& (g_playforge_stage7_flags.load(std::memory_order_relaxed) & 1) != 0)
				{
					uint32 *ec_b, *ec_e, *ek_b, *ek_e;
					mIslandBuilder.GetConstraintsInIsland(batch_island_cur, ec_b, ec_e);
					mIslandBuilder.GetContactsInIsland(batch_island_cur, ek_b, ek_e);
					if (ec_b == ec_e && ek_b == ek_e)
					{
						const bool allow_sleep = mPhysicsSettings.mAllowSleeping;
						const float time_before_sleep = mPhysicsSettings.mTimeBeforeSleep;
						const float max_movement = mPhysicsSettings.mPointVelocitySleepThreshold * time_before_sleep;
						BodyID changed_buf[256];
						int changed_count = 0;
						auto flush_empty = [&]() {
							if (changed_count > 0)
							{
								bodies_to_update_bounds.NotifyChanged(changed_buf, changed_count);
								changed_count = 0;
							}
						};
						for (uint32 ei = batch_island_cur; ei < batch_island_end; ++ei)
						{
							if (parallel_island0_bounds && ei == 0)
								continue;
							BodyID *eb_b, *eb_e;
							mIslandBuilder.GetBodiesInIsland(ei, eb_b, eb_e);
							int all_can_sleep = allow_sleep ? int(ECanSleep::CanSleep) : int(ECanSleep::CannotSleep);
							for (const BodyID *bid = eb_b; bid < eb_e; ++bid)
							{
								Body &body = mBodyManager.GetBody(*bid);
								if (use_stage10e)
								{
									const AABox prev_bounds = body.GetWorldSpaceBounds();
									body.CalculateWorldSpaceBoundsInternal();
									if (!prev_bounds.Contains(body.GetWorldSpaceBounds()))
									{
										changed_buf[changed_count++] = *bid;
										if (changed_count == 256)
											flush_empty();
									}
								}
								else
								{
									body.CalculateWorldSpaceBoundsInternal();
									changed_buf[changed_count++] = *bid;
									if (changed_count == 256)
										flush_empty();
								}
								if (allow_sleep)
									all_can_sleep &= int(body.UpdateSleepStateInternal(delta_time, max_movement, time_before_sleep));
								MotionProperties *mp = body.GetMotionProperties();
								mp->ResetForce();
								mp->ResetTorque();
							}
							if (all_can_sleep == int(ECanSleep::CanSleep))
								bodies_to_sleep.PutToSleep(eb_b, eb_e);
						}
						flush_empty();
						batch_island_cur = batch_island_end;
						wait_spins = 0;
						continue;
					}
				}
			#endif
			}
			if (batch_island_cur >= batch_island_end)
			{
				// We processed all islands, stop checking islands
				check_islands = false;
				continue;
			}
			uint32 island_idx = batch_island_cur++;
			if (parallel_island0_bounds && island_idx == 0)
				continue;

			JPH_PROFILE("Island");

			// Get iterators for this island
			uint32 *constraints_begin, *constraints_end, *contacts_begin, *contacts_end;
			const bool has_constraints = mIslandBuilder.GetConstraintsInIsland(island_idx, constraints_begin, constraints_end);
			mIslandBuilder.GetContactsInIsland(island_idx, contacts_begin, contacts_end);

			// Stage 10B-1: Pure-contact islands use velocity-level Baumgarte stabilization and skip NGS position passes,
			// so even large pure-contact islands bypass LargeIslandSplitter's position phase and run CheckSleepAndUpdateBounds directly here.
			const bool skip_pure_contact_pos = use_stage10_baumgarte && !has_constraints;

			// If this island is a large island, it will be picked up as a batch and we don't need to do anything here
			// PlayForge v7-34 (P0-1): Must match LargeIslandSplitter::GetEffectiveSplitThreshold() (not hardcoded 128)
			// so multi-island ragdoll/joint/mesh workloads (128..1535 items) are never silently skipped by both paths!
			uint num_items = uint(constraints_end - constraints_begin) + uint(contacts_end - contacts_begin);
			if (mPhysicsSettings.mUseLargeIslandSplitter
				&& num_items >= mLargeIslandSplitter.GetEffectiveSplitThreshold()
				&& !skip_pure_contact_pos)
				continue;

		#ifdef JPH_TRACK_SIMULATION_STATS
			uint64 start_tick = GetProcessorTickCount();
		#endif

			// Check if this island needs solving
			if (num_items > 0 && !skip_pure_contact_pos)
			{
				// Iterate
				uint num_position_steps = mIslandBuilder.GetNumPositionSteps(island_idx);
				for (uint position_step = 0; position_step < num_position_steps; ++position_step)
				{
					bool applied_impulse = ConstraintManager::sSolvePositionConstraints(active_constraints, constraints_begin, constraints_end, delta_time, baumgarte);
					applied_impulse |= mContactManager.SolvePositionConstraints(contacts_begin, contacts_end);
					if (!applied_impulse)
						break;
				}
			}

		#ifdef JPH_TRACK_SIMULATION_STATS
			// Accumulate time spent in solving position constraints
			uint64 solve_position_ticks = GetProcessorTickCount();
			IslandBuilder::IslandStats &stats = mIslandBuilder.GetIslandStats(island_idx);
			stats.mPositionConstraintTicks.fetch_add(solve_position_ticks - start_tick, memory_order_relaxed);
		#endif

			// After solving we will update all bounds and check sleeping
			CheckSleepAndUpdateBounds(island_idx, ioContext, ioStep, bodies_to_sleep, bodies_to_update_bounds);

		#ifdef JPH_TRACK_SIMULATION_STATS
			// Accumulate time spent in updating bounding box
			stats.mUpdateBoundsTicks.fetch_add(GetProcessorTickCount() - solve_position_ticks, memory_order_relaxed);
		#endif

			// We processed work, loop again
			wait_spins = 0;
			continue;
		}

		if (check_islands)
		{
			// If there are islands, we don't need to wait and can pick up new work
			continue;
		}
		else if (check_split_islands)
		{
			// Stage 5A-1: Short CPU pause spin before OS yield (avoids HT sibling starvation on 8P/16HT CPUs)
			if (use_spin_backoff && wait_spins < 128)
			{
				for (int s = 0; s < 4; ++s)
					PlayForgeCpuPause();
				++wait_spins;
			}
			else
			{
				std::this_thread::yield();
			}
		}
		else
		{
			// No more work
			break;
		}
	}
}

void PhysicsSystem::JobSoftBodyPrepare(PhysicsUpdateContext *ioContext, PhysicsUpdateContext::Step *ioStep)
{
	JPH_PROFILE_FUNCTION();

	{
	#ifdef JPH_ENABLE_ASSERTS
		// Reading soft body positions
		BodyAccess::Grant grant(BodyAccess::EAccess::None, BodyAccess::EAccess::Read);
	#endif

		// Get the active soft bodies
		BodyIDVector active_bodies;
		mBodyManager.GetActiveBodies(EBodyType::SoftBody, active_bodies);

		// Quit if there are no active soft bodies
		if (active_bodies.empty())
		{
			// Kick the next step
			if (ioStep->mStartNextStep.IsValid())
				ioStep->mStartNextStep.RemoveDependency();
			return;
		}

		// Sort to get a deterministic update order
		QuickSort(active_bodies.begin(), active_bodies.end());

		// Allocate soft body contexts
		ioContext->mNumSoftBodies = (uint)active_bodies.size();
		ioContext->mSoftBodyUpdateContexts = (SoftBodyUpdateContext *)ioContext->mTempAllocator->Allocate(ioContext->mNumSoftBodies * sizeof(SoftBodyUpdateContext));

		// Initialize soft body contexts
		for (SoftBodyUpdateContext *sb_ctx = ioContext->mSoftBodyUpdateContexts, *sb_ctx_end = ioContext->mSoftBodyUpdateContexts + ioContext->mNumSoftBodies; sb_ctx < sb_ctx_end; ++sb_ctx)
		{
			new (sb_ctx) SoftBodyUpdateContext;
			Body &body = mBodyManager.GetBody(active_bodies[sb_ctx - ioContext->mSoftBodyUpdateContexts]);
			SoftBodyMotionProperties *mp = static_cast<SoftBodyMotionProperties *>(body.GetMotionProperties());
			mp->InitializeUpdateContext(ioContext->mStepDeltaTime, body, *this, *sb_ctx);
		}
	}

	// We're ready to collide the first soft body
	ioContext->mSoftBodyToCollide.store(0, memory_order_release);

	// Determine number of jobs to spawn
	int num_soft_body_jobs = ioContext->GetMaxConcurrency();

	// Create finalize job
	ioStep->mSoftBodyFinalize = ioContext->mJobSystem->CreateJob("SoftBodyFinalize", cColorSoftBodyFinalize, [ioContext, ioStep]()
	{
		ioContext->mPhysicsSystem->JobSoftBodyFinalize(ioContext);

		// Kick the next step
		if (ioStep->mStartNextStep.IsValid())
			ioStep->mStartNextStep.RemoveDependency();
	}, num_soft_body_jobs); // depends on: soft body simulate
	ioContext->mBarrier->AddJob(ioStep->mSoftBodyFinalize);

	// Create simulate jobs
	ioStep->mSoftBodySimulate.resize(num_soft_body_jobs);
	for (int i = 0; i < num_soft_body_jobs; ++i)
		ioStep->mSoftBodySimulate[i] = ioContext->mJobSystem->CreateJob("SoftBodySimulate", cColorSoftBodySimulate, [ioStep, i]()
			{
				ioStep->mContext->mPhysicsSystem->JobSoftBodySimulate(ioStep->mContext, i);

				ioStep->mSoftBodyFinalize.RemoveDependency();
			}, num_soft_body_jobs); // depends on: soft body collide
	ioContext->mBarrier->AddJobs(ioStep->mSoftBodySimulate.data(), ioStep->mSoftBodySimulate.size());

	// Create collision jobs
	ioStep->mSoftBodyCollide.resize(num_soft_body_jobs);
	for (int i = 0; i < num_soft_body_jobs; ++i)
		ioStep->mSoftBodyCollide[i] = ioContext->mJobSystem->CreateJob("SoftBodyCollide", cColorSoftBodyCollide, [ioContext, ioStep]()
			{
				ioContext->mPhysicsSystem->JobSoftBodyCollide(ioContext);

				for (const JobHandle &h : ioStep->mSoftBodySimulate)
					h.RemoveDependency();
			}); // depends on: nothing
	ioContext->mBarrier->AddJobs(ioStep->mSoftBodyCollide.data(), ioStep->mSoftBodyCollide.size());
}

void PhysicsSystem::JobSoftBodyCollide(PhysicsUpdateContext *ioContext) const
{
#ifdef JPH_ENABLE_ASSERTS
	// Reading rigid body positions and velocities
	BodyAccess::Grant grant(BodyAccess::EAccess::Read, BodyAccess::EAccess::Read);
#endif

	for (;;)
	{
		// Fetch the next soft body
		uint sb_idx = ioContext->mSoftBodyToCollide.fetch_add(1, std::memory_order_acquire);
		if (sb_idx >= ioContext->mNumSoftBodies)
			break;

		// Do a broadphase check
		SoftBodyUpdateContext &sb_ctx = ioContext->mSoftBodyUpdateContexts[sb_idx];
		sb_ctx.mMotionProperties->DetermineCollidingShapes(sb_ctx, *this, GetBodyLockInterfaceNoLock());
	}
}

void PhysicsSystem::JobSoftBodySimulate(PhysicsUpdateContext *ioContext, uint inThreadIndex) const
{
#ifdef JPH_ENABLE_ASSERTS
	// Updating velocities of soft bodies, allow the contact listener to read the soft body state
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::Read);
#endif

	// Calculate at which body we start to distribute the workload across the threads
	uint num_soft_bodies = ioContext->mNumSoftBodies;
	uint start_idx = inThreadIndex * num_soft_bodies / ioContext->GetMaxConcurrency();

	// Keep running partial updates until everything has been updated
	uint status;
	do
	{
		// Reset status
		status = 0;

		// Update all soft bodies
		for (uint i = 0; i < num_soft_bodies; ++i)
		{
			// Fetch the soft body context
			SoftBodyUpdateContext &sb_ctx = ioContext->mSoftBodyUpdateContexts[(start_idx + i) % num_soft_bodies];

			// To avoid trashing the cache too much, we prefer to stick to one soft body until we cannot progress it any further
			uint sb_status;
			do
			{
				sb_status = (uint)sb_ctx.mMotionProperties->ParallelUpdate(sb_ctx, mPhysicsSettings);
				status |= sb_status;
			} while (sb_status == (uint)SoftBodyMotionProperties::EStatus::DidWork);
		}

		// If we didn't perform any work, yield the thread so that something else can run
		if (!(status & (uint)SoftBodyMotionProperties::EStatus::DidWork))
			std::this_thread::yield();
	}
	while (status != (uint)SoftBodyMotionProperties::EStatus::Done);
}

void PhysicsSystem::JobSoftBodyFinalize(PhysicsUpdateContext *ioContext)
{
#ifdef JPH_ENABLE_ASSERTS
	// Updating rigid body velocities and soft body positions / velocities
	BodyAccess::Grant grant(BodyAccess::EAccess::ReadWrite, BodyAccess::EAccess::ReadWrite);

	// Can activate and deactivate bodies
	BodyManager::GrantActiveBodiesAccess grant_active(true, true);
#endif

	static constexpr int cBodiesBatch = 64;
	BodyID *bodies_to_update_bounds = (BodyID *)JPH_STACK_ALLOC(cBodiesBatch * sizeof(BodyID));
	int num_bodies_to_update_bounds = 0;
	BodyID *bodies_to_put_to_sleep = (BodyID *)JPH_STACK_ALLOC(cBodiesBatch * sizeof(BodyID));
	int num_bodies_to_put_to_sleep = 0;

	for (SoftBodyUpdateContext *sb_ctx = ioContext->mSoftBodyUpdateContexts, *sb_ctx_end = ioContext->mSoftBodyUpdateContexts + ioContext->mNumSoftBodies; sb_ctx < sb_ctx_end; ++sb_ctx)
	{
		// Apply the rigid body velocity deltas
		sb_ctx->mMotionProperties->UpdateRigidBodyVelocities(*sb_ctx, GetBodyInterfaceNoLock());

		// Update the position
		sb_ctx->mBody->SetPositionAndRotationInternal(sb_ctx->mBody->GetPosition() + sb_ctx->mDeltaPosition, sb_ctx->mBody->GetRotation(), false);

		BodyID id = sb_ctx->mBody->GetID();
		bodies_to_update_bounds[num_bodies_to_update_bounds++] = id;
		if (num_bodies_to_update_bounds == cBodiesBatch)
		{
			// Buffer full, flush now
			mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);
			num_bodies_to_update_bounds = 0;
		}

		if (sb_ctx->mCanSleep == ECanSleep::CanSleep)
		{
			// This body should go to sleep
			bodies_to_put_to_sleep[num_bodies_to_put_to_sleep++] = id;
			if (num_bodies_to_put_to_sleep == cBodiesBatch)
			{
				mBodyManager.DeactivateBodies(bodies_to_put_to_sleep, num_bodies_to_put_to_sleep);
				num_bodies_to_put_to_sleep = 0;
			}
		}
	}

	// Notify change bounds on requested bodies
	if (num_bodies_to_update_bounds > 0)
		mBroadPhase->NotifyBodiesAABBChanged(bodies_to_update_bounds, num_bodies_to_update_bounds, false);

	// Notify bodies to go to sleep
	if (num_bodies_to_put_to_sleep > 0)
		mBodyManager.DeactivateBodies(bodies_to_put_to_sleep, num_bodies_to_put_to_sleep);

	// Free soft body contexts
	ioContext->mTempAllocator->Free(ioContext->mSoftBodyUpdateContexts, ioContext->mNumSoftBodies * sizeof(SoftBodyUpdateContext));
}

void PhysicsSystem::SaveState(StateRecorder &inStream, EStateRecorderState inState, const StateRecorderFilter *inFilter) const
{
	JPH_PROFILE_FUNCTION();

	inStream.Write(inState);

	if (uint8(inState) & uint8(EStateRecorderState::Global))
	{
		inStream.Write(mPreviousStepDeltaTime);
		inStream.Write(mGravity);
	}

	if (uint8(inState) & uint8(EStateRecorderState::Bodies))
		mBodyManager.SaveState(inStream, inFilter);

	if (uint8(inState) & uint8(EStateRecorderState::Contacts))
		mContactManager.SaveState(inStream, inFilter);

	if (uint8(inState) & uint8(EStateRecorderState::Constraints))
		mConstraintManager.SaveState(inStream, inFilter);
}

bool PhysicsSystem::RestoreState(StateRecorder &inStream, const StateRecorderFilter *inFilter)
{
	JPH_PROFILE_FUNCTION();

	EStateRecorderState state = EStateRecorderState::All; // Set this value for validation. If a partial state is saved, validation will not work anyway.
	inStream.Read(state);

	if (uint8(state) & uint8(EStateRecorderState::Global))
	{
		inStream.Read(mPreviousStepDeltaTime);
		inStream.Read(mGravity);
	}

	if (uint8(state) & uint8(EStateRecorderState::Bodies))
	{
		if (!mBodyManager.RestoreState(inStream))
			return false;

		// Update bounding boxes for all bodies in the broadphase
		if (inStream.IsLastPart())
		{
			Array<BodyID> bodies;
			for (const Body *b : mBodyManager.GetBodies())
				if (BodyManager::sIsValidBodyPointer(b) && b->IsInBroadPhase())
					bodies.push_back(b->GetID());
			if (!bodies.empty())
				mBroadPhase->NotifyBodiesAABBChanged(&bodies[0], (int)bodies.size());
		}
	}

	if (uint8(state) & uint8(EStateRecorderState::Contacts))
	{
		if (!mContactManager.RestoreState(inStream, inFilter))
			return false;
	}

	if (uint8(state) & uint8(EStateRecorderState::Constraints))
	{
		if (!mConstraintManager.RestoreState(inStream))
			return false;
	}

	return true;
}

void PhysicsSystem::SaveBodyState(const Body &inBody, StateRecorder &inStream) const
{
	mBodyManager.SaveBodyState(inBody, inStream);
}

void PhysicsSystem::RestoreBodyState(Body &ioBody, StateRecorder &inStream)
{
	mBodyManager.RestoreBodyState(ioBody, inStream);

	BodyID id = ioBody.GetID();
	mBroadPhase->NotifyBodiesAABBChanged(&id, 1);
}

JPH_NAMESPACE_END
