// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#pragma once

#include <Jolt/Core/StaticArray.h>
#include <Jolt/Core/LockFreeHashMap.h>
#include <Jolt/Physics/EPhysicsUpdateError.h>
#include <Jolt/Physics/Body/BodyPair.h>
#include <Jolt/Physics/Collision/Shape/SubShapeIDPair.h>
#include <Jolt/Physics/Collision/ManifoldBetweenTwoFaces.h>
#include <Jolt/Physics/Constraints/ConstraintPart/AxisConstraintPart.h>
#include <Jolt/Physics/Constraints/ConstraintPart/DualAxisConstraintPart.h>
#include <Jolt/Physics/Constraints/PlayForgeSimdContactSolver.h>
#include <Jolt/Core/HashCombine.h>
#include <Jolt/Core/NonCopyable.h>

JPH_SUPPRESS_WARNINGS_STD_BEGIN
#include <atomic>
JPH_SUPPRESS_WARNINGS_STD_END

JPH_NAMESPACE_BEGIN

struct PhysicsSettings;
class PhysicsUpdateContext;
class BodyManager;
class CalculateSolverSteps;

/// A contact constraint manager manages all contacts between two bodies
///
/// WARNING: This class is an internal part of PhysicsSystem, it has no functions that can be called by users of the library.
class JPH_EXPORT ContactConstraintManager : public NonCopyable
{
public:
	JPH_OVERRIDE_NEW_DELETE

	/// Constructor
	explicit					ContactConstraintManager(const PhysicsSettings &inPhysicsSettings);
								~ContactConstraintManager();

	/// Initialize the system.
	/// @param inMaxBodyPairs Maximum amount of body pairs to process (anything else will fall through the world), this number should generally be much higher than the max amount of contact points as there will be lots of bodies close that are not actually touching
	/// @param inMaxContactConstraints Maximum amount of contact constraints to process (anything else will fall through the world)
	void						Init(uint inMaxBodyPairs, uint inMaxContactConstraints);

	/// Listener that is notified whenever a contact point between two bodies is added/updated/removed
	void						SetContactListener(ContactListener *inListener)						{ mContactListener = inListener; }
	ContactListener *			GetContactListener() const											{ return mContactListener; }

	/// Callback function to combine the restitution or friction of two bodies
	/// Note that when merging manifolds (when PhysicsSettings::mUseManifoldReduction is true) you will only get a callback for the merged manifold.
	/// It is not possible in that case to get all sub shape ID pairs that were colliding, you'll get the first encountered pair.
	using CombineFunction = float (*)(const Body &inBody1, const SubShapeID &inSubShapeID1, const Body &inBody2, const SubShapeID &inSubShapeID2);

	/// Set the function that combines the friction of two bodies and returns it
	/// Default method is the geometric mean: sqrt(friction1 * friction2).
	void						SetCombineFriction(CombineFunction inCombineFriction)				{ mCombineFriction = inCombineFriction; mCombineFrictionMode = ECombineMode::Custom; }
	void						SetCombineFrictionMin()												{ mCombineFriction = [](const Body &inBody1, const SubShapeID &, const Body &inBody2, const SubShapeID &) { return min(inBody1.GetFriction(), inBody2.GetFriction()); }; mCombineFrictionMode = ECombineMode::Min; }
	void						SetCombineFrictionAbsMin()											{ mCombineFriction = [](const Body &inBody1, const SubShapeID &, const Body &inBody2, const SubShapeID &) { return abs(min(inBody1.GetFriction(), inBody2.GetFriction())); }; mCombineFrictionMode = ECombineMode::AbsMin; }
	CombineFunction				GetCombineFriction() const											{ return mCombineFriction; }

	/// Set the function that combines the restitution of two bodies and returns it
	/// Default method is max(restitution1, restitution1)
	void						SetCombineRestitution(CombineFunction inCombineRestitution)			{ mCombineRestitution = inCombineRestitution; mCombineRestitutionMode = ECombineMode::Custom; }
	void						SetCombineRestitutionMin()											{ mCombineRestitution = [](const Body &inBody1, const SubShapeID &, const Body &inBody2, const SubShapeID &) { return min(inBody1.GetRestitution(), inBody2.GetRestitution()); }; mCombineRestitutionMode = ECombineMode::Min; }
	void						SetCombineRestitutionClampedSum()									{ mCombineRestitution = [](const Body &inBody1, const SubShapeID &, const Body &inBody2, const SubShapeID &) { return Clamp(inBody1.GetRestitution() + inBody2.GetRestitution(), 0.0f, 1.0f); }; mCombineRestitutionMode = ECombineMode::ClampedSum; }
	CombineFunction				GetCombineRestitution() const										{ return mCombineRestitution; }

	/// Get the max number of contact constraints that are allowed
	uint32						GetMaxConstraints() const											{ return mMaxConstraints; }

	/// Check with the listener if inBody1 and inBody2 could collide, returns false if not
	inline ValidateResult		ValidateContactPoint(const Body &inBody1, const Body &inBody2, RVec3Arg inBaseOffset, const CollideShapeResult &inCollisionResult) const
	{
		if (mContactListener == nullptr)
			return ValidateResult::AcceptAllContactsForThisBodyPair;

		return mContactListener->OnContactValidate(inBody1, inBody2, inBaseOffset, inCollisionResult);
	}

	/// Sets up the constraint buffer. Should be called before starting collision detection.
	void						PrepareConstraintBuffer(PhysicsUpdateContext *inContext, bool inHasCCDBodies = false, uint32 inBodyIndexSpan = 0u);

	/// Max 4 contact points are needed for a stable manifold
	static const int			MaxContactPoints = 4;

	/// Contacts are allocated in a lock free hash map
	class ContactAllocator : public LFHMAllocatorContext
	{
	public:
		using LFHMAllocatorContext::LFHMAllocatorContext;

		uint					mNumBodyPairs = 0;													///< Total number of body pairs added using this allocator
		uint					mNumManifolds = 0;													///< Total number of manifolds added using this allocator
		uint					mNumContactPoints = 0;												///< Total number of contact points added using this allocator (Stage 6E)
		uint32					mConstraintSlotCur = 0;												///< Stage 8D-1: next thread-local pre-reserved constraint slot
		uint32					mConstraintSlotEnd = 0;												///< Stage 8D-1: end of thread-local pre-reserved constraint chunk
		BodyID					mQuietStaticBodyID;													///< Stage 5B-2: Sleeping dynamic body kept static on a quiet boundary contact
		EPhysicsUpdateError		mErrors = EPhysicsUpdateError::None;								///< Errors reported on this allocator
	};

	/// Stage 8D-1: Allocate a constraint index from thread-local 32-slot chunk (eliminates mNumConstraints atomic contention & false sharing)
	uint32						AllocateConstraintIndex(ContactAllocator &ioContactAllocator);

	/// Stage 8D-1: Mark unused tail slots of a thread's constraint chunk as inactive sentinel before FinalizeIslands
	void						FinalizeContactAllocator(ContactAllocator &ioContactAllocator);

	/// Get a new allocator context for storing contacts. Note that you should call this once and then add multiple contacts using the context.
	ContactAllocator			GetContactAllocator()												{ return mCache[mCacheWriteIdx].GetContactAllocator(); }

	/// Handle used to keep track of the current body pair
	using BodyPairHandle = void *;

	/// PlayForge v7-9 / v7-20: Shares canonical relative transform, pair hash, live in-place cache slot,
	/// and previous manifold handle across GetContactsFromCache -> direct narrow-phase -> AddBodyPair -> AddContactConstraint.
	struct BodyPairCacheContext
	{
		BodyPairHandle			mLiveEntry = nullptr;
		const void *			mPreFoundKV = nullptr;
		uint64					mHash = 0;
		Vec3					mDeltaPos = Vec3::sZero();
		Quat					mDeltaRot = Quat::sIdentity();
		uint32					mPrevFirstManifold = ~uint32(0);
		bool					mHasHash = false;
		bool					mHasDelta = false;
		bool					mSwapped = false;
		bool					mProbedLiveNotFound = false;
		bool					mHasPreFind = false;
	};

	/// PlayForge v7-19: Pipelined 3-stage cache prefetch/lookup helpers for ProcessBodyPairBatch
	inline bool					IsBodyPairCacheReadable() const										{ return mInPlaceCacheActive || (mCacheWriteIdx ^ 1) == 0 || mCache1Initialized; }
	inline const void *			GetBodyPairBucketPtr(uint64 inBodyPairHash) const;
	inline uint32				GetBodyPairBucketHeadOffset(uint64 inBodyPairHash) const;
	inline const void *			GetBodyPairNodePtr(uint32 inOffset) const;
	inline const void *			FindBodyPairFromOffset(const BodyPair &inCanonicalKey, uint32 inOffset, const void *&outManifoldPtr) const;

	/// PlayForge v7-30: Compact 24B persistent active-contact entry for zero-BroadPhase / zero-hash pose-static replay
	static constexpr uint32		cEntryZeroDeferFlag = 0x40000000u;	///< Hint in mGeomIdx: previous step was zero-lambda + non-neg-bias (prefetch CL 0 only!)
	static constexpr uint32		cEntryGeomMask = 0x3FFFFFFFu;
	struct PersistentContactEntry
	{
		BodyID					mBody1;				///< Canonical body1 (id1 < id2), invalid = skip
		BodyID					mBody2;				///< Canonical body2
		uint32					mManifoldHandle;	///< Exact MKeyValue handle in live in-place mCache
		uint32					mGeomIdx;			///< Exact CachedIsoGeom index | cEntryZeroDeferFlag (or 0xFFFFFFFFu)
		void *					mCbpPtr;			///< Exact live CachedBodyPair* in in-place mCache
	};

	/// PlayForge v7-30: Check/access previous step's persistent active-contact list for incremental pose-static replay
	inline bool					HasValidPersistentContacts() const									{ return mPrevPersistentValid && mInPlaceCacheActive; }
	inline const PersistentContactEntry *GetPrevPersistentContacts() const							{ return mPrevPersistentContacts.data(); }
	inline uint32				GetPrevPersistentContactCount() const								{ return mPrevPersistentCount; }
	inline bool					IsInPlaceCacheActive() const										{ return mInPlaceCacheActive; }
	inline bool					HasCustomCombineCallback() const									{ return mCombineFrictionMode == ECombineMode::Custom || mCombineRestitutionMode == ECombineMode::Custom; }
	inline bool					HasContactListener() const											{ return mContactListener != nullptr; }

	/// PlayForge v7-30: Zero-hash direct pose-static contact replay (returns true if emitted via CachedIsoGeom; false -> caller falls back to ProcessBodyPair)
	bool						ReplayPoseStaticContact(ContactAllocator &ioContactAllocator, Body &inBody1, Body &inBody2, const PersistentContactEntry &inEntry);

	/// PlayForge v7-30: Resolve pointers for upcoming Phase B replay prefetch (CachedIsoGeom + live MKeyValue/CachedManifold)
	inline void					GetReplayPrefetchPtrs(const PersistentContactEntry &inEntry, const void *&outGeom, const void *&outMf)
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		const uint32 raw_g = inEntry.mGeomIdx;
		const uint32 gidx = raw_g & cEntryGeomMask;
		outGeom = (raw_g != cInvalidIsoGeomIdx && gidx < mCachedIsoGeomCap) ? static_cast<const void *>(&mCachedIsoGeoms[gidx]) : nullptr;
#else
		outGeom = nullptr;
#endif
		outMf = (mInPlaceCacheActive && inEntry.mManifoldHandle != ManifoldMap::cInvalidHandle)
			? static_cast<const void *>(mCache[mCacheWriteIdx].FromHandleLive(inEntry.mManifoldHandle))
			: nullptr;
	}

	/// Check if the contact points from the previous frame are reusable and if so copy them.
	/// When the cache was usable and the pair has been handled: outPairHandled = true.
	/// When a contact constraint was produced: outConstraintCreated = true.
	void						GetContactsFromCache(ContactAllocator &ioContactAllocator, Body &inBody1, Body &inBody2, bool &outPairHandled, bool &outConstraintCreated, BodyPairCacheContext *ioCacheCtx = nullptr);

	/// Create a handle for a colliding body pair so that contact constraints can be added between them.
	/// Needs to be called once per body pair per frame before calling AddContactConstraint.
	BodyPairHandle				AddBodyPair(ContactAllocator &ioContactAllocator, const Body &inBody1, const Body &inBody2, BodyPairCacheContext *ioCacheCtx = nullptr);
	void						SetBodyPairGskAxis(BodyPairHandle inBodyPairHandle, const Body &inBody1, const Body &inBody2, Vec3Arg inAxisInBody1Space);
	void						SetBodyPairSepMargin(BodyPairHandle inBodyPairHandle, float inSepMargin);

	/// Add a contact constraint for this frame.
	///
	/// @param ioContactAllocator The allocator that reserves memory for the contacts
	/// @param inBodyPair The handle for the contact cache for this body pair
	/// @param inBody1 The first body that is colliding
	/// @param inBody2 The second body that is colliding
	/// @param inManifold The manifold that describes the collision
	/// @return true if a contact constraint was created (can be false in the case of a sensor)
	///
	/// This is using the approach described in 'Modeling and Solving Constraints' by Erin Catto presented at GDC 2009 (and later years with slight modifications).
	/// We're using the formulas from slide 50 - 53 combined.
	///
	/// Euler velocity integration:
	///
	/// v1' = v1 + M^-1 P
	///
	/// Impulse:
	///
	/// P = J^T lambda
	///
	/// Constraint force:
	///
	/// lambda = -K^-1 J v1
	///
	/// Inverse effective mass:
	///
	/// K = J M^-1 J^T
	///
	/// Constraint equation (limits movement in 1 axis):
	///
	/// C = (p2 - p1) . n
	///
	/// Jacobian (for position constraint)
	///
	/// J = [-n, -r1 x n, n, r2 x n]
	///
	/// n = contact normal (pointing away from body 1).
	/// p1, p2 = positions of collision on body 1 and 2.
	/// r1, r2 = contact point relative to center of mass of body 1 and body 2 (r1 = p1 - x1, r2 = p2 - x2).
	/// v1, v2 = (linear velocity, angular velocity): 6 vectors containing linear and angular velocity for body 1 and 2.
	/// M = mass matrix, a diagonal matrix of the mass and inertia with diagonal [m1, I1, m2, I2].
	bool						AddContactConstraint(ContactAllocator &ioContactAllocator, BodyPairHandle inBodyPair, Body &inBody1, Body &inBody2, const ContactManifold &inManifold, const BodyPairCacheContext *inCacheCtx = nullptr);

	/// Finalizes the contact cache, the contact cache that was generated during the calls to AddContactConstraint in this update
	/// will be used from now on to read from. After finalizing the contact cache, the contact removed callbacks will be called.
	/// inExpectedNumBodyPairs / inExpectedNumManifolds are the amount of body pairs / manifolds found in the previous step and is
	/// used to determine the amount of buckets the contact cache hash map will use in the next update.
	void						FinalizeContactCacheAndCallContactPointRemovedCallbacks(uint inExpectedNumBodyPairs, uint inExpectedNumManifolds);

	/// Check if 2 bodies were in contact during the last simulation step. Since contacts are only detected between active bodies, at least one of the bodies must be active.
	/// Uses the read collision cache to determine if 2 bodies are in contact.
	bool						WereBodiesInContact(const BodyID &inBody1ID, const BodyID &inBody2ID) const;

	/// Get the number of contact constraints that were found
	uint32						GetNumConstraints() const											{ return min<uint32>(mNumConstraints, mStepMaxConstraints > 0 ? mStepMaxConstraints : mMaxConstraints); }

	/// PlayForge v7-3: Dynamic per-step allocated constraint capacity (<= mMaxConstraints)
	uint32						GetStepMaxConstraints() const										{ return mStepMaxConstraints > 0 ? mStepMaxConstraints : mMaxConstraints; }

	/// PlayForge v7-30: Clear/compact stale in-place contact cache & CachedIsoGeom pool on empty-world transition or bulk destruction
	void						OnWorldEmptied();
	inline void					NotifyBulkBodiesDestroyed()											{ mForceCompactCache = true; }

	/// Sort contact constraints deterministically
	void						SortContacts(uint32 *inConstraintIdxBegin, uint32 *inConstraintIdxEnd) const;

	/// Stage 8A-1 / v7-16 / v7-30: Cache-line isolated 64-byte L1-resident active body velocity + scalar isotropic invI + max invI + active stamp (zero false sharing)
	struct alignas(64) SolverBodyVel
	{
		Vec3					mLinearVelocity;
		Vec3					mAngularVelocity;
		float					mIsoInvI;
		float					mMaxInvI;
		uint32					mLastActiveStamp; // PlayForge v7-30: monotonic (iter<<6)|split stamp of last significant impulse (> 1e-5 m/s)
		uint8					mNeedFp32;        // PlayForge v7-40: 1 if AABB half-extent > 16m (routes contacts to FP32 instead of FP16 lever-arms)
		uint8					mHasContact;      // PlayForge v7-46: 1 if dynamic body participated in any contact constraint this step
		uint8					mPad[18];
	};
	static_assert(sizeof(SolverBodyVel) == 64, "SolverBodyVel must be 64 bytes (1 cache line per body)");

	/// Prepare compact sequential solver buffers once contact count is finalized (Stage 6E/6F/8A)
	void						PrepareSolverBuffer(const BodyManager &inBodyManager, bool inAllowSolverBodies, uint inMaxConcurrency = 1u);

	/// PlayForge v7-26: Cooperative parallel SolverBodyVel table population at the start of JobSolveVelocityConstraints
	void						RunCoopPrepareSolverBuffer(const BodyManager &inBodyManager);

	/// PlayForge v7-30: Pre-populate L1-hot SolverBodyVel directly inside JobApplyGravity (eliminates RunCoopPrepareSolverBuffer cold reads & barrier!)
	void						BeginGravitySolverBodyPrep(uint32 inNumActiveAtStepStart);
	JPH_INLINE bool				IsGravitySolverBodyPrepArmed() const									{ return mGravityPrepArmed; }
	JPH_INLINE void				FillGravitySolverBody(uint32 inIdx, const Body &inBody, const MotionProperties *inMP, uint32 &ioIso, uint32 &ioGen, uint8 &ioFlags)
	{
		SolverBodyVel &sb = mSolverBodies[inIdx];
		sb.mLinearVelocity = inMP->mLinearVelocity;
		sb.mAngularVelocity = inMP->mAngularVelocity;
		if (inMP->GetNumPositionStepsOverride() != 0u)
			ioFlags |= 3u;
		if (inMP->GetNumVelocityStepsOverride() != 0u)
			ioFlags |= 2u;
		const uint8 allowed_dofs = uint8(inMP->GetAllowedDOFs());
		if ((allowed_dofs & 0x07u) != 0x07u)
			ioFlags |= 4u;
		float iso_inv_i = 0.0f;
		float max_inv_i = 0.0f;
		if (inBody.IsDynamic())
		{
			const Vec3 diag = inMP->GetInverseInertiaDiagonal();
			const float ix = diag.GetX();
			const float iy = diag.GetY();
			const float iz = diag.GetZ();
			max_inv_i = max(ix, max(iy, iz));
			if (mGravityPrepWantIso && (allowed_dofs & 0x38u) == 0x38u)
			{
				const float tol = 1.0e-5f * ix;
				if (ix > 0.0f && fabsf(ix - iy) <= tol && fabsf(ix - iz) <= tol)
					iso_inv_i = ix;
			}
		}
		sb.mIsoInvI = iso_inv_i;
		sb.mMaxInvI = max_inv_i;
		sb.mLastActiveStamp = 0u;
		sb.mNeedFp32 = (inBody.GetWorldSpaceBounds().GetExtent().ReduceMax() > 16.0f) ? 1u : 0u;
		sb.mHasContact = 0u;
		if (iso_inv_i > 0.0f)
			++ioIso;
		else
			++ioGen;
	}
	JPH_INLINE void				AccumulateGravitySolverBodyStats(uint32 inIso, uint32 inGen, uint8 inFlags)
	{
		if (inIso > 0u) mGravityPrepIsoCount.fetch_add(inIso, memory_order_relaxed);
		if (inGen > 0u) mGravityPrepGenCount.fetch_add(inGen, memory_order_relaxed);
		if (inFlags != 0u) mGravityPrepFlags.fetch_or(inFlags, memory_order_relaxed);
	}

	/// PlayForge v7-43: Lock-free positive-float min/max inverse mass range recorded during JobApplyGravity.
	/// Allows RecordSupportAndStabilizePinch to skip dynamic-dynamic cache-miss probes on homogeneous-mass worlds (exact).
	JPH_INLINE void				RecordStepDynamicInvMassRange(float inMinInvM, float inMaxInvM)
	{
		if (inMaxInvM <= 0.0f)
			return;
		uint32 min_bits = 0u, max_bits = 0u;
		memcpy(&min_bits, &inMinInvM, sizeof(uint32));
		memcpy(&max_bits, &inMaxInvM, sizeof(uint32));
		uint32 cur_min = mStepMinInvMassBits.load(memory_order_relaxed);
		while (min_bits < cur_min && !mStepMinInvMassBits.compare_exchange_weak(cur_min, min_bits, memory_order_relaxed)) { }
		uint32 cur_max = mStepMaxInvMassBits.load(memory_order_relaxed);
		while (max_bits > cur_max && !mStepMaxInvMassBits.compare_exchange_weak(cur_max, max_bits, memory_order_relaxed)) { }
	}
	JPH_INLINE bool				StepMayHaveHighMassRatio(float inMaxRatio) const
	{
		const uint32 min_bits = mStepMinInvMassBits.load(memory_order_relaxed);
		const uint32 max_bits = mStepMaxInvMassBits.load(memory_order_relaxed);
		if (min_bits == 0x7F7FFFFFu || max_bits == 0u)
			return true;
		float min_im = 0.0f, max_im = 0.0f;
		memcpy(&min_im, &min_bits, sizeof(float));
		memcpy(&max_im, &max_bits, sizeof(float));
		return max_im > inMaxRatio * min_im;
	}

	/// Stage 8A-1: Query compact solver body velocity table for parallel writeback in JobIntegrateVelocity
	inline bool					HasSolverBodies() const												{ return mUseSolverBodies; }
	inline bool					WriteBackSolverBodyVel(uint32 inActiveBodyIdx, MotionProperties *ioMP) const
	{
		const SolverBodyVel &sb = mSolverBodies[inActiveBodyIdx];
		ioMP->mLinearVelocity = sb.mLinearVelocity;
		ioMP->mAngularVelocity = sb.mAngularVelocity;
		return sb.mHasContact != 0u;
	}

	/// PlayForge v7-41: Havok-style Sparse Split-Impulse position stabilization (zero real-velocity energy injection)
	bool						SolveSplitImpulseConstraints(uint32 inNumActiveBodies);
	JPH_INLINE bool				HasSplitPseudoVel() const											{ return mHasSplitPseudoVel; }
	JPH_INLINE bool				TryGetSplitPseudoVel(uint32 inActiveBodyIdx, Vec3 &outLinVel, Vec3 &outAngVel) const
	{
		if (inActiveBodyIdx < uint32(mSplitPseudoVel.size()))
		{
			const SplitPseudoVel &sp = mSplitPseudoVel[inActiveBodyIdx];
			if (sp.mStamp == mSplitStepStamp)
			{
				outLinVel = sp.mLinearVelocity;
				outAngVel = sp.mAngularVelocity;
				return true;
			}
		}
		return false;
	}

	/// Accumulate contact point count from a finished ContactAllocator (Stage 6E/6F)
	void						AddContactPointsCount(uint inCount)									{ mTotalContactPoints.fetch_add(inCount, memory_order_relaxed); }

	/// Get the affected bodies for a given constraint
	inline void					GetAffectedBodies(uint32 inConstraintIdx, const Body *&outBody1, const Body *&outBody2) const
	{
		if ((inConstraintIdx & cPackedConstraintFlag) != 0)
		{
			const SolverPosHeader &pos_hdr = mSolverPosHeaders[inConstraintIdx & ~cPackedConstraintFlag];
			outBody1 = pos_hdr.mBody1;
			outBody2 = pos_hdr.mBody2;
			return;
		}
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(inConstraintIdx))
		{
			const CompactIsoContact &cc = mCompactIso[inConstraintIdx];
			outBody1 = cc.mBody1;
			outBody2 = cc.mBody2;
			return;
		}
#endif
		const ContactConstraint &constraint = GetFullConstraint(inConstraintIdx);
		outBody1 = constraint.mBody1;
		outBody2 = constraint.mBody2;
	}

	/// Stage 5B-2: Get affected bodies and quiet-static mask (bit0=body1 treated as static, bit1=body2 treated as static)
	inline void					GetAffectedBodiesWithQuietMask(uint32 inConstraintIdx, const Body *&outBody1, const Body *&outBody2, uint8 &outQuietMask) const
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(inConstraintIdx))
		{
			const CompactIsoContact &cc = mCompactIso[inConstraintIdx];
			outBody1 = cc.mBody1;
			outBody2 = cc.mBody2;
			outQuietMask = cc.mQuietStaticMask & 0x03u;
			return;
		}
#endif
		const ContactConstraint &constraint = GetFullConstraint(inConstraintIdx);
		outBody1 = constraint.mBody1;
		outBody2 = constraint.mBody2;
		outQuietMask = constraint.mQuietStaticMask;
	}

	/// PlayForge v7-19/v7-22/v7-23: Single-cache-line header address for software prefetching during fused Sort+Split
	inline const void *			GetConstraintHeaderPtr(uint32 inConstraintIdx) const
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(inConstraintIdx))
			return &mCompactIso[inConstraintIdx];
#endif
		return &GetFullConstraint(inConstraintIdx);
	}

	/// PlayForge v7-19/v7-22/v7-23: Single-cache-line read of sort key, affected bodies, and quiet-static mask for fused Sort+Split
	inline void					GetSortKeyAndAffectedBodies(uint32 inConstraintIdx, uint64 &outSortKey, const Body *&outBody1, const Body *&outBody2, uint8 &outQuietMask) const
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(inConstraintIdx))
		{
			const CompactIsoContact &cc = mCompactIso[inConstraintIdx];
			outSortKey = cc.mSortKey;
			outBody1 = cc.mBody1;
			outBody2 = cc.mBody2;
			outQuietMask = cc.mQuietStaticMask & 0x03u;
			return;
		}
#endif
		const ContactConstraint &constraint = GetFullConstraint(inConstraintIdx);
		outSortKey = constraint.mSortKey;
		outBody1 = constraint.mBody1;
		outBody2 = constraint.mBody2;
		outQuietMask = constraint.mQuietStaticMask;
	}

	/// PlayForge v7-25: Zero-Body*-dereference Cache-Line-0 read of sort key and active indices for RunCoopPrep Phase 1
	inline bool					HasStepOverride() const { return mAnyStepOverride; }
	inline bool					TryGetCompactSortKeyAndActiveIndices(uint32 inConstraintIdx, uint64 &outSortKey, uint32 &outAct1, uint32 &outAct2) const
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(inConstraintIdx))
		{
			const CompactIsoContact &cc = mCompactIso[inConstraintIdx];
			const uint8 pt = cc.GetPackedPairType();
			uint32 a1 = cc.GetPackedActIdx1();
			uint32 a2 = cc.GetPackedActIdx2();
			if ((pt == 0u || pt == 1u) && a1 == Body::cInactiveIndex)
				a1 = cc.mBody1->GetIndexInActiveBodiesInternal();
			if ((pt == 0u || pt == 2u) && a2 == Body::cInactiveIndex)
				a2 = cc.mBody2->GetIndexInActiveBodiesInternal();
			outSortKey = cc.mSortKey;
			outAct1 = a1;
			outAct2 = a2;
			return true;
		}
#endif
		return false;
	}

	/// PlayForge v7-19/v7-22: Exact deterministic tie-breaker matching ContactConstraintManager::SortContacts
	inline bool					CompareContactTieBreak(uint32 inLHSIdx, uint32 inRHSIdx) const
	{
		const Body *lb1, *lb2, *rb1, *rb2;
		GetAffectedBodies(inLHSIdx, lb1, lb2);
		GetAffectedBodies(inRHSIdx, rb1, rb2);
		if (lb1 != rb1)
			return lb1->GetID() < rb1->GetID();
		if (lb2 != rb2)
			return lb2->GetID() < rb2->GetID();
		return false;
	}

	/// Apply last frame's impulses as an initial guess for this frame's impulses
	template <class MotionPropertiesCallback>
	void						WarmStartVelocityConstraints(uint32 *inConstraintIdxBegin, uint32 *inConstraintIdxEnd, float inWarmStartImpulseRatio, MotionPropertiesCallback &ioCallback, bool inIsBodyDisjoint = false);

	/// Stage 9A-1: Fused WarmStart + SolveVelocity + StoreAppliedImpulses directly on SolverBodyVel for small contact-only islands (count 1..3)
	bool						SolveSmallContactIslandVelocity(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd, float inWarmStartImpulseRatio, CalculateSolverSteps &ioStepsCalculator);

	/// Solve velocity constraints, when almost nothing changes this should only apply very small impulses
	/// since we're warm starting with the total impulse applied in the last frame above.
	///
	/// Friction wise we're using the Coulomb friction model which says that:
	///
	/// |F_T| <= mu |F_N|
	///
	/// Where F_T is the tangential force, F_N is the normal force and mu is the friction coefficient
	///
	/// In impulse terms this becomes:
	///
	/// |lambda_T| <= mu |lambda_N|
	///
	/// And the constraint that needs to be applied is exactly the same as a non penetration constraint
	/// except that we use a tangent instead of a normal. The tangent should point in the direction of the
	/// tangential velocity of the point:
	///
	/// J = [-T, -r1 x T, T, r2 x T]
	///
	/// Where T is the tangent.
	///
	/// See slide 42 and 43.
	///
	/// Restitution is implemented as a velocity bias (see slide 41):
	///
	/// b = e v_n^-
	///
	/// e = the restitution coefficient, v_n^- is the normal velocity prior to the collision
	///
	/// Restitution is only applied when v_n^- is large enough and the points are moving towards collision
	bool						SolveVelocityConstraints(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd, uint32 inSolveStamp = 0u, bool inAllowSkip = false);

	/// Save back the lambdas to the contact cache for the next warm start
	void						StoreAppliedImpulses(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd) const;

	/// Solve position constraints.
	/// This is using the approach described in 'Modeling and Solving Constraints' by Erin Catto presented at GDC 2007.
	/// On slide 78 it is suggested to split up the Baumgarte stabilization for positional drift so that it does not
	/// actually add to the momentum. We combine an Euler velocity integrate + a position integrate and then discard the velocity
	/// change.
	///
	/// Constraint force:
	///
	/// lambda = -K^-1 b
	///
	/// Baumgarte stabilization:
	///
	/// b = beta / dt C
	///
	/// beta = baumgarte stabilization factor.
	/// dt = delta time.
	bool						SolvePositionConstraints(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd);

	/// Recycle the constraint buffer. Should be called between collision simulation steps.
	void						RecycleConstraintBuffer();

	/// Terminate the constraint buffer. Should be called after simulation ends.
	void						FinishConstraintBuffer();

	/// PlayForge v5: Returns true if the current or previous step contained thin MeshShape contacts (exempts from velocity-level Baumgarte rebound)
	JPH_INLINE bool				HasMeshContact() const												{ return mHasMeshContact.load(memory_order_relaxed) || mPrevStepHasMeshContact; }

	/// Called by continuous collision detection to notify the contact listener that a contact was added
	/// @param ioContactAllocator The allocator that reserves memory for the contacts
	/// @param inBody1 The first body that is colliding
	/// @param inBody2 The second body that is colliding
	/// @param inManifold The manifold that describes the collision
	/// @param outSettings The calculated contact settings (may be overridden by the contact listener)
	void						OnCCDContactAdded(ContactAllocator &ioContactAllocator, const Body &inBody1, const Body &inBody2, const ContactManifold &inManifold, ContactSettings &outSettings);

#ifdef JPH_DEBUG_RENDERER
	// Drawing properties
	static bool					sDrawContactPoint;
	static bool					sDrawSupportingFaces;
	static bool					sDrawContactPointReduction;
	static bool					sDrawContactManifolds;
#endif // JPH_DEBUG_RENDERER

	/// Saving state for replay
	void						SaveState(StateRecorder &inStream, const StateRecorderFilter *inFilter) const;

	/// Restoring state for replay. Returns false when failed.
	bool						RestoreState(StateRecorder &inStream, const StateRecorderFilter *inFilter);

private:
	/// Local space contact point, used for caching impulses
	class CachedContactPoint
	{
	public:
		/// Saving / restoring state for replay
		void					SaveState(StateRecorder &inStream) const;
		void					RestoreState(StateRecorder &inStream);

		/// Local space positions on body 1 and 2.
		/// Note: these values are read through sLoadFloat3Unsafe.
		Float3					mPosition1;
		Float3					mPosition2;

		/// Total applied impulse during the last update that it was used
		float					mNonPenetrationLambda;
		Vector<2>				mFrictionLambda;
	};

	static_assert(sizeof(CachedContactPoint) == 36, "Unexpected size");
	static_assert(alignof(CachedContactPoint) == 4, "Assuming 4 byte aligned");

	/// A single cached manifold
	class CachedManifold
	{
	public:
		/// Calculate size in bytes needed beyond the size of the class to store inNumContactPoints
		static int				sGetRequiredExtraSize(int inNumContactPoints)						{ return max(0, inNumContactPoints - 1) * sizeof(CachedContactPoint); }

		/// Calculate total class size needed for storing inNumContactPoints
		static int				sGetRequiredTotalSize(int inNumContactPoints)						{ return sizeof(CachedManifold) + sGetRequiredExtraSize(inNumContactPoints); }

		/// Saving / restoring state for replay
		void					SaveState(StateRecorder &inStream) const;
		void					RestoreState(StateRecorder &inStream);

		/// Handle to next cached contact points in ManifoldCache::mCachedManifolds for the same body pair
		uint32					mNextWithSameBodyPair;

		/// Contact normal in the space of 2.
		/// Note: this value is read through sLoadFloat3Unsafe.
		Float3					mContactNormal;

		/// Flags for this cached manifold
		enum class EFlags : uint16
		{
			ContactPersisted	= 1,																///< If this cache entry was reused in the next simulation update
			CCDContact			= 2																	///< This is a cached manifold reported by continuous collision detection and was only used to create a contact callback
		};

		/// @see EFlags
		mutable atomic<uint16>	mFlags { 0 };

		/// Number of contact points in the array below (Stage 10A: split uint16 into numPoints + allocated capacity, same 56B layout)
		uint8					mNumContactPoints;
		uint8					mCapacity;

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		/// PlayForge v7-30: Persistent CachedIsoGeom pool index (0xFFFFFFFF = none) for zero-recompute pose-static cache hits
		uint32					mCachedIsoGeomIdx;
#endif

		/// Contact points that this manifold consists of
		CachedContactPoint		mContactPoints[1];
	};

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	static_assert(sizeof(CachedManifold) == 60, "This structure is expect to not contain any waste due to alignment");
#else
	static_assert(sizeof(CachedManifold) == 56, "This structure is expect to not contain any waste due to alignment");
#endif
	static_assert(alignof(CachedManifold) == 4, "Assuming 4 byte aligned");

	static JPH_INLINE CachedManifold *sManifoldFromCachedPoints(CachedContactPoint *inPts0)
	{
		return reinterpret_cast<CachedManifold *>(reinterpret_cast<char *>(inPts0) - (sizeof(CachedManifold) - sizeof(CachedContactPoint)));
	}

	/// Define a map that maps SubShapeIDPair -> manifold
	using ManifoldMap = LockFreeHashMap<SubShapeIDPair, CachedManifold>;
	using MKeyValue = ManifoldMap::KeyValue;
	using MKVAndCreated = std::pair<MKeyValue *, bool>;

	/// Start of list of contact points for a particular pair of bodies
	class CachedBodyPair
	{
	public:
		/// Saving / restoring state for replay
		void					SaveState(StateRecorder &inStream) const;
		void					RestoreState(StateRecorder &inStream);

		/// Local space position difference from Body A to Body B.
		/// Note: this value is read through sLoadFloat3Unsafe
		Float3					mDeltaPosition;

		/// Local space rotation difference from Body A to Body B, fourth component of quaternion is not stored but is guaranteed >= 0.
		/// Note: this value is read through sLoadFloat3Unsafe
		Float3					mDeltaRotation;

		/// Handle to first manifold in ManifoldCache::mCachedManifolds
		uint32					mFirstCachedManifold;

		/// PlayForge compact 4-byte octahedral GSK warm-start axis (0 = empty)
		uint32					mGskOct = 0;

		/// Stage 10A-2: Exact conservative separating distance margin (> 0 for separated pairs: gap - max_sep)
		float					mSepMargin = 0.0f;

		/// Stage 10A-1: Step counter when this CachedBodyPair was last active (prevents stale reuse in in-place mode)
		uint32					mStepTag = 0;
	};

	static_assert(sizeof(CachedBodyPair) == 40, "Unexpected size");
	static_assert(alignof(CachedBodyPair) == 4, "Assuming 4 byte aligned");

	/// Define a map that maps BodyPair -> CachedBodyPair
	using BodyPairMap = LockFreeHashMap<BodyPair, CachedBodyPair>;
	using BPKeyValue = BodyPairMap::KeyValue;

	/// Holds all caches that are needed to quickly find cached body pairs / manifolds
	class ManifoldCache
	{
	public:
		/// Initialize the cache
		void					Init(uint inMaxBodyPairs, uint inMaxContactConstraints, uint inCachedManifoldsSize);

		/// Reset all entries from the cache
		void					Clear();

		/// Prepare cache before creating new contacts.
		/// inExpectedNumBodyPairs / inExpectedNumManifolds are the amount of body pairs / manifolds found in the previous step and is used to determine the amount of buckets the contact cache hash map will use.
		void					Prepare(uint inExpectedNumBodyPairs, uint inExpectedNumManifolds);

		/// Get a new allocator context for storing contacts. Note that you should call this once and then add multiple contacts using the context.
		ContactAllocator		GetContactAllocator()						{ return ContactAllocator(mAllocator, cAllocatorBlockSize); }

		/// Find / create cached entry for SubShapeIDPair -> CachedManifold
		const MKeyValue *		Find(const SubShapeIDPair &inKey, uint64 inKeyHash) const;
		MKeyValue *				Create(ContactAllocator &ioContactAllocator, const SubShapeIDPair &inKey, uint64 inKeyHash, int inNumContactPoints);
		MKeyValue *				CreateWithCapacity(ContactAllocator &ioContactAllocator, const SubShapeIDPair &inKey, uint64 inKeyHash, int inNumContactPoints, int inCapacity);
		MKVAndCreated			FindOrCreate(ContactAllocator &ioContactAllocator, const SubShapeIDPair &inKey, uint64 inKeyHash, int inNumContactPoints);
		uint32					ToHandle(const MKeyValue *inKeyValue) const;
		const MKeyValue *		FromHandle(uint32 inHandle) const;
		MKeyValue *				FindLive(const SubShapeIDPair &inKey, uint64 inKeyHash)				{ return const_cast<MKeyValue *>(mCachedManifolds.Find(inKey, inKeyHash)); }
		MKeyValue *				FromHandleLive(uint32 inHandle)										{ return const_cast<MKeyValue *>(mCachedManifolds.FromHandle(inHandle)); }

		/// Find / create entry for BodyPair -> CachedBodyPair
		const BPKeyValue *		Find(const BodyPair &inKey, uint64 inKeyHash) const;
		BPKeyValue *			Create(ContactAllocator &ioContactAllocator, const BodyPair &inKey, uint64 inKeyHash);
		BPKeyValue *			FindLive(const BodyPair &inKey, uint64 inKeyHash)					{ return const_cast<BPKeyValue *>(mCachedBodyPairs.Find(inKey, inKeyHash)); }
		const void *			GetBodyPairBucketPtr(uint64 inKeyHash) const						{ return mCachedBodyPairs.GetBucketPtr(inKeyHash); }
		uint32					GetBodyPairBucketHeadOffset(uint64 inKeyHash) const					{ return mCachedBodyPairs.GetBucketHeadOffset(inKeyHash); }
		const void *			GetBodyPairNodePtr(uint32 inOffset) const							{ return mCachedBodyPairs.FromHandle(inOffset); }
		const BPKeyValue *		FindBodyPairFromOffset(const BodyPair &inKey, uint32 inOffset) const{ return mCachedBodyPairs.FindFromOffset(inKey, inOffset); }
		const MKeyValue *		FromHandleUnchecked(uint32 inHandle) const							{ return mCachedManifolds.FromHandle(inHandle); }
		uint32					GetNumUsedBytes() const												{ return mAllocator.GetNumUsedBytes(); }
		uint32					GetMaxBytes() const													{ return mAllocator.GetMaxBytes(); }
		uint32					GetMaxCapacityBytes() const											{ return mAllocator.GetMaxCapacityBytes(); }
		void					EnsureCapacity(uint32 inTargetBytes)								{ mAllocator.EnsureCapacity(inTargetBytes); }
		void					ReleaseInactiveStorage();
		uint32					GetNumBodyPairBuckets() const										{ return mCachedBodyPairs.GetNumBuckets(); }
		uint32					GetNumManifoldBuckets() const										{ return mCachedManifolds.GetNumBuckets(); }
		void					GetAllBodyPairsSorted(Array<const BPKeyValue *> &outAll) const;
		void					GetAllManifoldsSorted(const CachedBodyPair &inBodyPair, Array<const MKeyValue *> &outAll) const;
		void					GetAllCCDManifoldsSorted(Array<const MKeyValue *> &outAll) const;
		void					ContactPointRemovedCallbacks(ContactListener *inListener);

#ifdef JPH_ENABLE_ASSERTS
		/// Get the amount of manifolds in the cache
		uint					GetNumManifolds() const						{ return mCachedManifolds.GetNumKeyValues(); }

		/// Get the amount of body pairs in the cache
		uint					GetNumBodyPairs() const						{ return mCachedBodyPairs.GetNumKeyValues(); }

		/// Before a cache is finalized you can only do Create(), after only Find() or Clear()
		void					Finalize();
#endif

		/// Saving / restoring state for replay
		void					SaveState(StateRecorder &inStream, const StateRecorderFilter *inFilter) const;
		bool					RestoreState(const ManifoldCache &inReadCache, StateRecorder &inStream, const StateRecorderFilter *inFilter);

	private:
		/// Block size used when allocating new blocks in the contact cache
		static constexpr uint32	cAllocatorBlockSize = 4096;

		/// Allocator used by both mCachedManifolds and mCachedBodyPairs, this makes it more likely that a body pair and its manifolds are close in memory
		LFHMAllocator			mAllocator;

		/// Simple hash map for SubShapeIDPair -> CachedManifold
		ManifoldMap				mCachedManifolds { mAllocator };

		/// Simple hash map for BodyPair -> CachedBodyPair
		BodyPairMap				mCachedBodyPairs { mAllocator };

#ifdef JPH_ENABLE_ASSERTS
		bool					mIsFinalized = false;						///< Marks if this buffer is complete
#endif
	};

	ManifoldCache				mCache[2];									///< We have one cache to read from and one to write to
	int							mCacheWriteIdx = 0;							///< Which cache we're currently writing to
	bool						mInPlaceCacheActive = false;				///< Stage 10A-1: Single-buffer zero-copy persistent cache active when mContactListener == nullptr
	uint32						mInPlaceStepCounter = 1;					///< Stage 10A-1: 14-bit rolling step tag to prevent duplicate subshape cycles
	uint						mCacheMaxBodyPairs = 0;						///< PlayForge v7-3: Deferred mCache[1] init parameters
	uint						mCacheManifoldsSize = 0;
	bool						mCache1Initialized = false;
	void						EnsureCache1Initialized();

	/// World space contact point, used for solving penetrations
	class WorldContactPoint
	{
	public:
		/// Calculate constraint properties below
		void					CalculateNonPenetrationConstraintProperties(const Body &inBody1, float inInvMass1, float inInvInertiaScale1, const Body &inBody2, float inInvMass2, float inInvInertiaScale2, RVec3Arg inWorldSpacePosition1, RVec3Arg inWorldSpacePosition2, Vec3Arg inWorldSpaceNormal);

		template <EMotionType Type1, EMotionType Type2>
		JPH_INLINE void			TemplatedCalculateFrictionAndNonPenetrationConstraintProperties(float inDeltaTime, Vec3Arg inGravity, const Body &inBody1, const Body &inBody2, float inInvM1, float inInvM2, Mat44Arg inInvI1, Mat44Arg inInvI2, RVec3Arg inWorldSpacePosition1, RVec3Arg inWorldSpacePosition2, Vec3Arg inWorldSpaceNormal, Vec3Arg inWorldSpaceTangent1, Vec3Arg inWorldSpaceTangent2, const ContactSettings &inSettings, float inMinVelocityForRestitution, float inBaumgartePenSlop = 0.0f, float inBaumgarteRate = 0.0f, float *outPenBias = nullptr);

		template <EMotionType Type1, EMotionType Type2>
		JPH_INLINE void			TemplatedCalculateFrictionAndNonPenetrationConstraintPropertiesIso(float inDeltaTime, Vec3Arg inGravity, const Body &inBody1, const Body &inBody2, float inInvM1, float inInvM2, float inIsoInvI1, float inIsoInvI2, RVec3Arg inWorldSpacePosition1, RVec3Arg inWorldSpacePosition2, Vec3Arg inWorldSpaceNormal, Vec3Arg inWorldSpaceTangent1, Vec3Arg inWorldSpaceTangent2, const ContactSettings &inSettings, float inMinVelocityForRestitution, float inBaumgartePenSlop = 0.0f, float inBaumgarteRate = 0.0f, float *outPenBias = nullptr);

		/// The constraint parts
		AxisConstraintPart		mNonPenetrationConstraint;
		AxisConstraintPart		mFrictionConstraint1;
		AxisConstraintPart		mFrictionConstraint2;

		/// Contact cache
		CachedContactPoint *	mContactPoint;
	};

	using WorldContactPoints = StaticArray<WorldContactPoint, MaxContactPoints>;

	/// Contact constraint class, used for solving penetrations
	class ContactConstraint
	{
	public:
	#ifdef JPH_DEBUG_RENDERER
		/// Draw the state of the contact constraint
		void					Draw(DebugRenderer *inRenderer, ColorArg inManifoldColor) const;
	#endif // JPH_DEBUG_RENDERER

		/// Convert the world space normal to a Vec3
		JPH_INLINE Vec3			GetWorldSpaceNormal() const
		{
			return Vec3::sLoadFloat3Unsafe(mWorldSpaceNormal);
		}

		/// Get the tangents for this contact constraint
		JPH_INLINE void			GetTangents(Vec3 &outTangent1, Vec3 &outTangent2) const
		{
			Vec3 ws_normal = GetWorldSpaceNormal();
			outTangent1 = ws_normal.GetNormalizedPerpendicular();
			outTangent2 = ws_normal.Cross(outTangent1);
		}

		inline EMotionType		GetEffectiveMotionType1() const
		{
			return (mQuietStaticMask & 1u) != 0 ? EMotionType::Static : mBody1->GetMotionType();
		}

		inline EMotionType		GetEffectiveMotionType2() const
		{
			return (mQuietStaticMask & 2u) != 0 ? EMotionType::Static : mBody2->GetMotionType();
		}

		Body *					mBody1;
		Body *					mBody2;
		uint64					mSortKey;
		Float3					mWorldSpaceNormal;
		float					mCombinedFriction;
		float					mInvMass1;
		float					mInvInertiaScale1;
		float					mInvMass2;
		float					mInvInertiaScale2;
		uint8					mQuietStaticMask = 0;												///< Stage 5B-2: bit0=mBody1 treated as static, bit1=mBody2 treated as static
		WorldContactPoints		mContactPoints;
	};

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	/// PlayForge v7-22: Ultra-compact 320B (5 cache lines vs 960B / 15 cache lines!) 4-point SoA FP16 intermediate contact
	/// Keeps 60,000+ contacts (19.2 MB vs 57.6 MB) 100% L3-resident between FindCollisions and WarmStartVelocityConstraints
	/// and eliminates 6x Mat44::Transposed() in narrow-phase + 18x FP32->FP16 conversions in WarmStart!
	/// PlayForge v7-30: Shared 208B (16B-aligned) geometry payload stored either in persistent CachedIsoGeom (offset 48)
	/// or per-step mInlineIsoGeoms[constraint_idx] (never touched on GeomRef Replay/CacheHit -> 0 TLB/cache footprint in Band 3!).
	struct alignas(16) CompactIsoGeomPayload
	{
		float					effMassN[4];
		float					biasN[4];
		float					effMassF1[4];
		float					effMassF2[4];
		uint16					r1xN_x[4],  r1xN_y[4],  r1xN_z[4];
		uint16					r2xN_x[4],  r2xN_y[4],  r2xN_z[4];
		uint16					r1xT1_x[4], r1xT1_y[4], r1xT1_z[4];
		uint16					r2xT1_x[4], r2xT1_y[4], r2xT1_z[4];
		uint16					r1xT2_x[4], r1xT2_y[4], r1xT2_z[4];
		uint16					r2xT2_x[4], r2xT2_y[4], r2xT2_z[4];
	};
	static_assert(sizeof(CompactIsoGeomPayload) == 208, "CompactIsoGeomPayload must be exactly 208 bytes");

	/// PlayForge v7-30: Ultra-dense 128B (2 cache lines) contact header + warm-start lambdas (-60% stride vs 320B -> 8.4MB fits L2 STLB & L3!)
	struct alignas(64) CompactIsoContact
	{
		// Cache line 0 (64B): Header (mWorldSpaceNormal + mCombinedFriction consecutive for PlayForgePackIsoNormalsMuTangents8!)
		Body *					mBody1;
		Body *					mBody2;
		CachedContactPoint *	mCachedPtsBase;
		uint64					mSortKey;
		Float3					mWorldSpaceNormal;
		float					mCombinedFriction;
		float					mInvMass1;
		float					mInvMass2;
		uint8					mNumPoints;
		uint8					mQuietStaticMask; // bits 0..1: quiet1/2, bits 2..3: pair_type, bit 4: both pose-static, bit 5: all non-neg biasN, bit 6: all zero lambda
		uint16					mActIdx1Lo;       // PlayForge v7-25: 24-bit packed active body index 1 (lo16)
		uint32					mActIdx2AndHi1;   // PlayForge v7-25: bits 0..23 = act2 (0xFFFFFF=inactive), bits 24..31 = act1[16..23]
		// Cache line 1 (64B): Warm-start lambdas (48B) + 16B pad (untouched on zero-lambda contacts!)
		float					lambdaN[4];
		float					lambdaF1[4];
		float					lambdaF2[4];
		uint32					mPadCL1[4];

		static constexpr uint32	cCompactInactive24 = 0x00FFFFFFu;
		JPH_INLINE void			SetPackedActiveIndices(uint32 inAct1, uint32 inAct2, uint8 inPairType)
		{
			const uint32 a1 = (inAct1 < cCompactInactive24) ? inAct1 : cCompactInactive24;
			const uint32 a2 = (inAct2 < cCompactInactive24) ? inAct2 : cCompactInactive24;
			mQuietStaticMask = uint8((mQuietStaticMask & 0xF3u) | ((inPairType & 0x03u) << 2));
			mActIdx1Lo = uint16(a1 & 0xFFFFu);
			mActIdx2AndHi1 = a2 | ((a1 & 0x00FF0000u) << 8);
		}
		JPH_INLINE void			SetPoseStatic(bool inStatic) { if (inStatic) mQuietStaticMask |= 0x10u; else mQuietStaticMask &= ~uint8(0x10u); }
		JPH_INLINE bool			IsPoseStatic() const { return (mQuietStaticMask & 0x10u) != 0u; }
		JPH_INLINE void			SetNonNegBias(bool inNonNeg) { if (inNonNeg) mQuietStaticMask |= 0x20u; else mQuietStaticMask &= ~uint8(0x20u); }
		JPH_INLINE bool			IsNonNegBias() const { return (mQuietStaticMask & 0x20u) != 0u; }
		JPH_INLINE void			SetZeroLambda(bool inZero) { if (inZero) mQuietStaticMask |= 0x40u; else mQuietStaticMask &= ~uint8(0x40u); }
		JPH_INLINE bool			IsZeroLambda() const { return (mQuietStaticMask & 0x40u) != 0u; }
		JPH_INLINE uint32		GetPackedActIdx1() const
		{
			const uint32 a1 = uint32(mActIdx1Lo) | ((mActIdx2AndHi1 >> 8) & 0x00FF0000u);
			return (a1 == cCompactInactive24) ? Body::cInactiveIndex : a1;
		}
		JPH_INLINE uint32		GetPackedActIdx2() const
		{
			const uint32 a2 = mActIdx2AndHi1 & 0x00FFFFFFu;
			return (a2 == cCompactInactive24) ? Body::cInactiveIndex : a2;
		}
		JPH_INLINE uint8		GetPackedPairType() const { return uint8((mQuietStaticMask >> 2) & 0x03u); }

		inline EMotionType		GetEffectiveMotionType1() const { return (mQuietStaticMask & 1u) != 0 ? EMotionType::Static : mBody1->GetMotionType(); }
		inline EMotionType		GetEffectiveMotionType2() const { return (mQuietStaticMask & 2u) != 0 ? EMotionType::Static : mBody2->GetMotionType(); }
	};
	static_assert(sizeof(CompactIsoContact) == 128, "CompactIsoContact must be exactly 128 bytes (2 cache lines)");
	static_assert(offsetof(CompactIsoContact, lambdaN) == 64, "CompactIsoContact::lambdaN must start at cache line 1 (offset 64)");
	static_assert(offsetof(CompactIsoContact, mCombinedFriction) == offsetof(CompactIsoContact, mWorldSpaceNormal) + 12, "Normal+mu must be consecutive 16B");

	/// PlayForge v7-30: Read-only 256B (4 cache lines) persistent geometry cache for pose-static & rigid-translating 1..4pt contacts.
	/// Referenced directly by WarmStart via cCompactIsoGeomRefBit | gidx (zero 208B memcpy in Replay/CacheHit!).
	static constexpr uint32		cInvalidIsoGeomIdx = 0xFFFFFFFFu;
	struct alignas(64) CachedIsoGeom
	{
		// Header (48B)
		uint32					mGen;
		uint8					mBody1Ver;
		uint8					mBody2Ver;
		uint8					mQuietMask;
		uint8					mPairType;
		Float3					mWorldSpaceNormal;
		float					mCombinedFriction;
		float					mInvMass1;
		float					mInvMass2;
		uint32					mManifoldHandle;
		uint32					mBody1ID;
		uint32					mBody2ID;
		uint8					mNumPoints;
		uint8					mBiasFlags; // bit 0: allZeroBias, bit 1: allNonNegBias (no biasN < 0), bit 2: built at exact dp_sq<=1e-12 (translation-invariant)
		uint8					mBody1RotVer;
		uint8					mBody2RotVer;
		// Geometry payload (208B, 16B-aligned at offset 48)
		CompactIsoGeomPayload	mGeom;
	};
	static_assert(sizeof(CachedIsoGeom) == 256, "CachedIsoGeom must be 256 bytes (4 cache lines)");
	static_assert(offsetof(CachedIsoGeom, mGeom) == 48, "CachedIsoGeom::mGeom must be 16B-aligned at offset 48");
#endif

public:
	/// The maximum value that can be passed to Init for inMaxContactConstraints. Note you should really use a lower value, using this value will cost a lot of memory!
	static constexpr uint		cMaxContactConstraintsLimit = ~uint(0) / sizeof(ContactConstraint);

	/// The maximum value that can be passed to Init for inMaxBodyPairs. Note you should really use a lower value, using this value will cost a lot of memory!
	static constexpr uint		cMaxBodyPairsLimit = ~uint(0) / sizeof(BodyPairMap::KeyValue);

private:
	/// PlayForge v6: Materialize deferred isotropic invI*rxAxis Jacobians ONLY on rare fallback paths
	static void					sMaterializeDeferredIsoInvI(ContactConstraint &ioConstraint);

	/// Internal helper function to calculate the friction and non-penetration constraint properties. Templated to the motion type to reduce the amount of branches and calculations.
	template <EMotionType Type1, EMotionType Type2>
	JPH_INLINE void				TemplatedCalculateFrictionAndNonPenetrationConstraintProperties(ContactConstraint &ioConstraint, const ContactSettings &inSettings, float inDeltaTime, Vec3Arg inGravity, RMat44Arg inTransformBody1, RMat44Arg inTransformBody2, const Body &inBody1, const Body &inBody2);

	/// Internal helper function to calculate the friction and non-penetration constraint properties.
	inline void					CalculateFrictionAndNonPenetrationConstraintProperties(ContactConstraint &ioConstraint, const ContactSettings &inSettings, float inDeltaTime, Vec3Arg inGravity, RMat44Arg inTransformBody1, RMat44Arg inTransformBody2, const Body &inBody1, const Body &inBody2);

	/// Internal helper function to add a contact constraint. Templated to the motion type to reduce the amount of branches and calculations.
	template <EMotionType Type1, EMotionType Type2>
	bool						TemplatedAddContactConstraint(ContactAllocator &ioContactAllocator, BodyPairHandle inBodyPairHandle, Body &inBody1, Body &inBody2, const ContactManifold &inManifold, const BodyPairCacheContext *inCacheCtx);

	/// Internal helper function to warm start contact constraint. Templated to the motion type to reduce the amount of branches and calculations.
	template <EMotionType Type1, EMotionType Type2>
	JPH_INLINE static void		sWarmStartConstraint(ContactConstraint &ioConstraint, MotionProperties *ioMotionProperties1, MotionProperties *ioMotionProperties2, float inWarmStartImpulseRatio);

	/// Internal helper function to solve a single contact constraint. Templated to the motion type to reduce the amount of branches and calculations.
	template <EMotionType Type1, EMotionType Type2>
	JPH_INLINE static bool		sSolveVelocityConstraint(ContactConstraint &ioConstraint, MotionProperties *ioMotionProperties1, MotionProperties *ioMotionProperties2);

	// Stage 6E/6F/8A: Compact sequential solver buffers (allocated persistently, reused each step with zero TempAllocator LIFO impact)
	static constexpr uint32		cPackedConstraintFlag = 0x80000000u;

	// Hot velocity header: exactly 1 cache line (64B)
	struct alignas(64) SolverVelHeader
	{
		uint32					mBodyIdx1;
		uint32					mBodyIdx2;
		uint32					mFirstPoint;
		uint8					mNumPoints;
		uint8					mMotionPairType; // 0=DynDyn, 1=DynStat, 2=StatDyn, 3=DynKin, 4=KinDyn
		uint8					mFlags;          // bit0=hasFriction, bit1=hasFrictionBias, bit2=hasDofLock, bit3=isIsoPoint, bit4=hasSimdBatch, bit5=hasDirectCachedPts
		uint8					mPad;
		Float3					mNormal;
		float					mCombinedFriction;
		Float3					mTangent1;
		float					mInvMass1;
		Float3					mTangent2;
		float					mInvMass2;
	};
	static_assert(sizeof(SolverVelHeader) == 64, "SolverVelHeader must be 64 bytes");

	// Cold header (PositionSolve, fallback when SolverBodyVel disabled, DOF mask lookup, Stage 8B SIMD batch desc, direct CachedContactPoint* writeback when mSkipPosPack)
	struct SolverPosHeader
	{
		MotionProperties *		mMP1;
		MotionProperties *		mMP2;
		Body *					mBody1;
		Body *					mBody2;
		union
		{
			struct
			{
				uint32			mFirstPosPoint;
				uint32			mSimdDescIdx;
			};
			CachedContactPoint *mCachedPtsBase;
		};
		float					mInvInertiaScale1;
		float					mInvInertiaScale2;
	};

	struct SolverVelPoint
	{
		// Normal non-penetration axis
		Float3					mR1xN;
		Float3					mR2xN;
		Float3					mInvI1_R1xN;
		Float3					mInvI2_R2xN;
		float					mEffMassN;
		float					mBiasN;
		float					mLambdaN;
		// Friction tangent 1
		Float3					mR1xT1;
		Float3					mR2xT1;
		Float3					mInvI1_R1xT1;
		Float3					mInvI2_R2xT1;
		float					mEffMassF1;
		float					mBiasF1;
		float					mLambdaF1;
		// Friction tangent 2
		Float3					mR1xT2;
		Float3					mR2xT2;
		Float3					mInvI1_R1xT2;
		Float3					mInvI2_R2xT2;
		float					mEffMassF2;
		float					mBiasF2;
		float					mLambdaF2;
	};

	// Stage 8A-2: 100B isotropic contact point (-44.4% vs 180B SolverVelPoint; eliminates redundant invI * rxN/T vectors)
	struct SolverVelPointIso
	{
		// Normal non-penetration axis (36B)
		Float3					mR1xN;
		Float3					mR2xN;
		float					mEffMassN;
		float					mBiasN;
		float					mLambdaN;
		// Friction tangent 1 (32B)
		Float3					mR1xT1;
		Float3					mR2xT1;
		float					mEffMassF1;
		float					mLambdaF1;
		// Friction tangent 2 (32B)
		Float3					mR1xT2;
		Float3					mR2xT2;
		float					mEffMassF2;
		float					mLambdaF2;
	};

	struct SolverPosPoint
	{
		Float3					mLocalPos1;
		Float3					mLocalPos2;
		CachedContactPoint *	mCachedPoint;
	};

	template <EMotionType Type1, EMotionType Type2>
	JPH_INLINE void				sWarmStartPacked(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPoint *ioPts, float inWarmStartImpulseRatio);

	template <EMotionType Type1, EMotionType Type2>
	JPH_INLINE void				sWarmStartPackedIso(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPointIso *ioPts, float inWarmStartImpulseRatio);

	template <EMotionType Type1, EMotionType Type2, bool HasDofLock, bool UseSolverBodies, bool UseFma, bool UseEpsRsqrt>
	JPH_INLINE bool				sSolveVelocityPackedImpl(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPoint *ioPts);

	template <EMotionType Type1, EMotionType Type2, bool HasDofLock, bool UseEpsRsqrt>
	JPH_INLINE bool				sSolveVelocityPackedIsoImpl(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPointIso *ioPts);

	template <EMotionType Type1, EMotionType Type2, bool UseSolverBodies, bool UseFma, bool UseEpsRsqrt>
	JPH_INLINE bool				sSolveVelocityPacked(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPoint *ioPts);

	/// The main physics settings instance
	const PhysicsSettings &		mPhysicsSettings;

	/// Listener that is notified whenever a contact point between two bodies is added/updated/removed
	ContactListener *			mContactListener = nullptr;

	/// Functions that are used to combine friction and restitution of 2 bodies
	enum class ECombineMode : uint8 { Default, Min, AbsMin, ClampedSum, Custom };
	CombineFunction				mCombineFriction = [](const Body &inBody1, const SubShapeID &, const Body &inBody2, const SubShapeID &) { return sqrt(inBody1.GetFriction() * inBody2.GetFriction()); };
	CombineFunction				mCombineRestitution = [](const Body &inBody1, const SubShapeID &, const Body &inBody2, const SubShapeID &) { return max(inBody1.GetRestitution(), inBody2.GetRestitution()); };
	ECombineMode				mCombineFrictionMode = ECombineMode::Default;
	ECombineMode				mCombineRestitutionMode = ECombineMode::Default;

	JPH_INLINE float			CombineFrictionFast(const Body &inBody1, const SubShapeID &inSub1, const Body &inBody2, const SubShapeID &inSub2) const
	{
		if (mCombineFrictionMode == ECombineMode::AbsMin)
			return abs(min(inBody1.GetFriction(), inBody2.GetFriction()));
		if (mCombineFrictionMode == ECombineMode::Default)
		{
			const float f1 = inBody1.GetFriction();
			const float f2 = inBody2.GetFriction();
			return (f1 == f2 && f1 >= 0.0f) ? f1 : sqrt(f1 * f2);
		}
		if (mCombineFrictionMode == ECombineMode::Min)
			return min(inBody1.GetFriction(), inBody2.GetFriction());
		return mCombineFriction(inBody1, inSub1, inBody2, inSub2);
	}

	JPH_INLINE float			CombineRestitutionFast(const Body &inBody1, const SubShapeID &inSub1, const Body &inBody2, const SubShapeID &inSub2) const
	{
		if (mCombineRestitutionMode == ECombineMode::ClampedSum)
			return Clamp(inBody1.GetRestitution() + inBody2.GetRestitution(), 0.0f, 1.0f);
		if (mCombineRestitutionMode == ECombineMode::Default)
			return max(inBody1.GetRestitution(), inBody2.GetRestitution());
		if (mCombineRestitutionMode == ECombineMode::Min)
			return min(inBody1.GetRestitution(), inBody2.GetRestitution());
		return mCombineRestitution(inBody1, inSub1, inBody2, inSub2);
	}

	/// The constraints that were added this frame
	ContactConstraint *			mConstraints = nullptr;
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	// PlayForge v7-23 / v7-30 / v7-32: Zero-double-allocation split pool for BOTH full 960B ContactConstraint and inline 208B CompactIsoGeomPayload:
	// - Bit 31 == 0: full ContactConstraint slot index (0 .. 0x7FFFFFFF)
	// - Bit 31 == 1, Bit 30 == 0: cached geom reference mCachedIsoGeoms[slot & cCompactIsoSlotMask].mGeom
	// - Bit 31 == 1, Bit 30 == 1: compact inline geom slot GetInlineIsoGeomBySlot(slot & cCompactIsoSlotMask)
	static constexpr uint32		cCompactIsoGeomRefBit = 0x80000000u;
	static constexpr uint32		cCompactIsoInlineBit = 0x40000000u;
	static constexpr uint32		cCompactIsoSlotMask = 0x3FFFFFFFu;
	static constexpr uint32		cFullOverflowChunkShift = 12u;
	static constexpr uint32		cFullOverflowChunkSize = 1u << cFullOverflowChunkShift; // 4096 slots (~3.9 MB)
	static constexpr uint32		cMaxFullOverflowChunks = 256u;                          // up to 1,048,576 overflow slots
	static constexpr uint32		cInlineOverflowChunkShift = 12u;
	static constexpr uint32		cInlineOverflowChunkSize = 1u << cInlineOverflowChunkShift; // 4096 slots (~0.81 MB)
	static constexpr uint32		cMaxInlineOverflowChunks = 256u;                            // up to 1,048,576 overflow slots

	CompactIsoContact *			mCompactIso = nullptr;
	CompactIsoGeomPayload *		mInlineIsoGeoms = nullptr;
	mutable uint32 *			mFullSlot = nullptr;
	uint32						mFullConstraintsCap = 0;
	uint32						mPrevStepFullConstraints = 0;
	uint32						mInlineIsoGeomsCap = 0;
	uint32						mPrevStepInlineIsoGeoms = 0;
	uint32						mInlineIsoGeomsPeakHold = 0;
	uint32						mInlineIsoGeomsLowFrames = 0;
	mutable atomic<uint32>		mNumFullConstraints { 0 };
	mutable atomic<uint32>		mNumInlineIsoGeoms { 0 };
	mutable atomic<ContactConstraint *> mFullOverflowChunks[cMaxFullOverflowChunks] = {};
	mutable atomic<uint32>		mFullOverflowLock { 0 };
	mutable atomic<CompactIsoGeomPayload *> mInlineOverflowChunks[cMaxInlineOverflowChunks] = {};
	mutable atomic<uint32>		mInlineOverflowLock { 0 };

	JPH_INLINE bool				IsCompactConstraint(uint32 inIdx) const
	{
		return mFullSlot != nullptr && (mFullSlot[inIdx] & cCompactIsoGeomRefBit) != 0u;
	}

	JPH_INLINE CompactIsoGeomPayload &GetInlineIsoGeomBySlot(uint32 inSlot) const
	{
		if (inSlot < mInlineIsoGeomsCap)
			return mInlineIsoGeoms[inSlot];
		const uint32 ov = inSlot - mInlineIsoGeomsCap;
		CompactIsoGeomPayload *chunk = mInlineOverflowChunks[ov >> cInlineOverflowChunkShift].load(memory_order_acquire);
		return chunk[ov & (cInlineOverflowChunkSize - 1u)];
	}

	JPH_INLINE const CompactIsoGeomPayload *GetCompactGeomPtrBySlot(uint32 inSlot) const
	{
		if ((inSlot & cCompactIsoInlineBit) != 0u)
			return &GetInlineIsoGeomBySlot(inSlot & cCompactIsoSlotMask);
		return &mCachedIsoGeoms[inSlot & cCompactIsoSlotMask].mGeom;
	}

	JPH_INLINE const CompactIsoGeomPayload *GetCompactGeomPtr(uint32 inIdx) const
	{
		return GetCompactGeomPtrBySlot(mFullSlot[inIdx]);
	}

	JPH_INLINE ContactConstraint &GetFullConstraintBySlot(uint32 inSlot) const
	{
		if (inSlot < mFullConstraintsCap)
			return mConstraints[inSlot];
		const uint32 ov = inSlot - mFullConstraintsCap;
		ContactConstraint *chunk = mFullOverflowChunks[ov >> cFullOverflowChunkShift].load(memory_order_acquire);
		return chunk[ov & (cFullOverflowChunkSize - 1u)];
	}

	JPH_INLINE ContactConstraint &GetFullConstraint(uint32 inIdx) const
	{
		return GetFullConstraintBySlot(mFullSlot[inIdx]);
	}

	uint32						AllocateFullConstraintSlot() const;
	void						FreeFullOverflowChunks();
	uint32						AllocateInlineIsoGeomSlot() const;
	void						FreeInlineOverflowChunks();
	void						MaterializeCompactIsoToFull(uint32 inIdx) const;
	void						MaterializeDeferredSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PlayForgeSimdPointIso *ioPts) const;
#else
	JPH_INLINE ContactConstraint &GetFullConstraint(uint32 inIdx) const { return mConstraints[inIdx]; }
#endif
	uint32						mMaxConstraints = 0;
	uint32						mStepMaxConstraints = 0;
	uint32						mPrevStepConstraints = 0;
	uint32						mSpatialBucketMul = 0; // PlayForge v7-30: fixed-point 24-bit reciprocal mapping priBodyIdx evenly across all 256 radix buckets
	atomic<uint32>				mNumConstraints { 0 };

	// PlayForge v7-39: Per-body packed static/kinematic support normal for directional pinch mass-ratio stabilization
	// (4 bytes/body, 10-bit signed fixed point per axis + bit 31 valid flag, lock-free tear-free atomic uint32).
	Array<uint32>				mSupportNormalPrev;
	mutable Array<uint32>		mSupportNormalCurr;
	uint32						mSupportNormalSpan = 0;
	atomic<uint32>				mStepMinInvMassBits { 0x7F7FFFFFu };
	atomic<uint32>				mStepMaxInvMassBits { 0u };

	static JPH_INLINE uint32	PackSupportNormal(Vec3Arg inNormal)
	{
		const int ix = Clamp(int(round(inNormal.GetX() * 511.0f)), -511, 511);
		const int iy = Clamp(int(round(inNormal.GetY() * 511.0f)), -511, 511);
		const int iz = Clamp(int(round(inNormal.GetZ() * 511.0f)), -511, 511);
		return 0x80000000u | (uint32(ix & 0x3FF) << 20) | (uint32(iy & 0x3FF) << 10) | uint32(iz & 0x3FF);
	}

	static JPH_INLINE Vec3		UnpackSupportNormal(uint32 inPacked)
	{
		const int ix = int(inPacked << 2) >> 22;
		const int iy = int(inPacked << 12) >> 22;
		const int iz = int(inPacked << 22) >> 22;
		constexpr float cInv = 1.0f / 511.0f;
		return Vec3(float(ix) * cInv, float(iy) * cInv, float(iz) * cInv);
	}

	JPH_INLINE void				RecordSupportNormalPacked(uint32 inBodyIdx, uint32 inPacked) const
	{
		if (inBodyIdx < mSupportNormalSpan)
			reinterpret_cast<atomic<uint32> &>(mSupportNormalCurr[inBodyIdx]).store(inPacked, memory_order_relaxed);
	}

	JPH_INLINE uint32			LoadSupportNormalPacked(uint32 inBodyIdx) const
	{
		if (inBodyIdx >= mSupportNormalSpan)
			return 0u;
		uint32 p = mSupportNormalPrev[inBodyIdx];
		if ((p & 0x80000000u) != 0u)
			return p;
		return reinterpret_cast<const atomic<uint32> &>(mSupportNormalCurr[inBodyIdx]).load(memory_order_relaxed);
	}

	void						RecordSupportAndStabilizePinch(const Body &inBody1, bool inDyn1, const Body &inBody2, bool inDyn2, Vec3Arg inWorldNormal, ContactSettings &ioSettings) const;

	/// PlayForge v7-30: Deterministic, spatially-coherent, order-preserving 64-bit sort key (clusters adjacent bodies in Phase 4 coloring & 8-wide SIMD batches!)
	JPH_INLINE uint64			MakeSpatialSortKey(const Body &inBody1, const Body &inBody2, const SubShapeID &inSub1, const SubShapeID &inSub2, uint64 inFallbackHash) const
	{
		const uint32 id1 = inBody1.GetID().GetIndex();
		const uint32 id2 = inBody2.GetID().GetIndex();
		const uint32 pri = inBody1.IsDynamic() ? id1 : id2;
		const uint32 sec = inBody1.IsDynamic() ? id2 : id1;
		const uint32 bkt = min<uint32>(255u, uint32((uint64(pri) * uint64(mSpatialBucketMul)) >> 24));
		const bool def_sub = (inSub1 == SubShapeID() && inSub2 == SubShapeID());
		const uint32 lo = def_sub ? (sec & 0x7FFFFFFFu) : (uint32(inFallbackHash) | 0x80000000u);
		return (uint64(bkt) << 56) | (uint64(pri & 0x00FFFFFFu) << 32) | uint64(lo);
	}
	atomic<uint32>				mTotalContactPoints { 0 };

	/// Compact sequential solver buffers (Stage 6E/6F/8A)
	Array<SolverVelHeader>		mSolverHeaders;
	Array<SolverPosHeader>		mSolverPosHeaders;
	Array<SolverVelPoint>		mSolverVelPoints;
	Array<SolverVelPointIso>	mSolverVelPointsIso;
	Array<SolverPosPoint>		mSolverPosPoints;
	Array<SolverBodyVel>		mSolverBodies;
	atomic<uint32>				mSolverHeaderCount { 0 };
	atomic<uint32>				mSolverPointCount { 0 };
	atomic<uint32>				mSolverIsoPointCount { 0 };
	atomic<uint32>				mSolverPosPointCount { 0 };
	uint32						mSolverHeaderCap = 0;
	uint32						mSolverPointCap = 0;
	uint32						mSolverIsoPointCap = 0;
	uint32						mSolverPosPointCap = 0;
	uint32						mPrevStepVelGenPts = 0;
	uint32						mPrevStepVelIsoPts = 0;
	uint32						mPrevStepPosPts = 0;
	bool						mPrevStepVelGenOvf = false;
	bool						mPrevStepVelIsoOvf = false;
	bool						mPrevStepPosOvf = false;
	uint32						mPrevStepSimdGenBatches = 0;
	uint32						mPrevStepSimdIsoBatches = 0;
	uint32						mSolverBodyCount = 0;
	uint32						mIdleShrinkFrames = 0;
	bool						mUseSolverBodies = false;
	bool						mSkipPosPack = false;
	bool						mStepHasCCDBodies = false;
	bool						mAnyStepOverride = true;
	bool						mAnyTransDofLock = true;

	void						ReleaseSolverBuffers();
	void						RecordPrevSolverBufferUsage();
	void						FinalizeSolverBufferArrays(uint32 inN, uint32 inTotalPts, int inStage8Flags, uint32 inPrevGenPts, uint32 inPrevIsoPts, bool inPrevGenOvf, bool inPrevIsoOvf, uint32 inPrevSimdGen, uint32 inPrevSimdIso, uint32 inNumIsoBodies, uint32 inNumGenBodies, bool inAnyPosOvr, bool inAnyStepOvr, bool inAnyDofLock);

	// PlayForge v7-26: Cooperative parallel SolverBodyVel population state (eliminates single-threaded JobFinalizeIslands bottleneck on 4K-21K body scenes)
	static constexpr uint32		cCoopSolverPrepMaxSlices = 32u;
	bool						mCoopSolverPrepArmed = false;
	uint32						mCoopSolverPrepSlices = 0;
	uint32						mCoopSolverPrepNumActive = 0;
	uint32						mCoopSolverPrepN = 0;
	uint32						mCoopSolverPrepTotalPts = 0;
	uint32						mCoopSolverPrepPrevGenPts = 0;
	uint32						mCoopSolverPrepPrevIsoPts = 0;
	bool						mCoopSolverPrepPrevGenOvf = false;
	bool						mCoopSolverPrepPrevIsoOvf = false;
	uint32						mCoopSolverPrepPrevSimdGen = 0;
	uint32						mCoopSolverPrepPrevSimdIso = 0;
	int							mCoopSolverPrepStage8Flags = 0;
	alignas(64) atomic<uint32>	mCoopSolverPrepNext { 0 };
	alignas(64) atomic<uint32>	mCoopSolverPrepDone { 0 };
	alignas(64) atomic<uint32>	mCoopSolverPrepReady { 0 };
	uint32						mCoopSolverPrepSliceIso[cCoopSolverPrepMaxSlices] = {};
	uint32						mCoopSolverPrepSliceGen[cCoopSolverPrepMaxSlices] = {};
	uint8						mCoopSolverPrepSliceFlags[cCoopSolverPrepMaxSlices] = {};

	// PlayForge v7-30: Gravity-fused SolverBodyVel pre-population state (zero cold Body*/MP* reads or barrier at vel start!)
	bool						mGravityPrepArmed = false;
	bool						mGravityPrepWantIso = false;
	uint32						mGravityPrepCount = 0;
	alignas(64) atomic<uint32>	mGravityPrepIsoCount { 0 };
	atomic<uint32>				mGravityPrepGenCount { 0 };
	atomic<uint8>				mGravityPrepFlags { 0 };

#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	/// Stage 8B / Stage 9D: 8-Wide AVX2 or 4-Wide ARM64 NEON / SSE4.2 AoSoA body-disjoint contact batch buffers (persistent, zero TempAllocator LIFO impact)
	Array<PlayForgeSimdBatchDesc>	mSimdBatchDescs;
	Array<PlayForgeSimdBatchIso>	mSimdIsoBatches;
	Array<PlayForgeSimdPointIso>	mSimdIsoPoints;
	Array<PlayForgeSimdBatchGen>	mSimdGenBatches;
	Array<PlayForgeSimdPointGen>	mSimdGenPoints;
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
	Array<PlayForgeSimdPointIsoFp32> mSimdIsoPointsFp32;
	Array<PlayForgeSimdPointGenFp32> mSimdGenPointsFp32;
	bool							mSimdUseFp32 = false;
#endif
	Array<uint32>					mSimdRemIndices;
	atomic<uint32>					mSimdDescCount { 0 };
	atomic<uint32>					mSimdIsoBatchCount { 0 };
	atomic<uint32>					mSimdIsoPointCount { 0 };
	atomic<uint32>					mSimdGenBatchCount { 0 };
	atomic<uint32>					mSimdGenPointCount { 0 };
	atomic<uint32>					mSimdRemCount { 0 };
	uint32							mSimdDescCap = 0;
	uint32							mSimdIsoBatchCap = 0;
	uint32							mSimdIsoPointCap = 0;
	uint32							mSimdGenBatchCap = 0;
	uint32							mSimdGenPointCap = 0;
	uint32							mSimdRemCap = 0;
#endif

	/// Context used for this physics update
	PhysicsUpdateContext *		mUpdateContext;

	/// PlayForge v5: Tracks whether this/previous step has MeshShape contacts (exempt from Stage 10B Baumgarte rebound)
	mutable atomic<bool>		mHasMeshContact { false };
	bool						mPrevStepHasMeshContact = false;

	/// PlayForge v7-41: Havok-style Sparse Split-Impulse buffers (populated ONLY when pen > mPenetrationSlop)
	struct SplitImpulsePoint
	{
		const Body *			mBody1;
		const Body *			mBody2;
		uint32					mIdx1;
		uint32					mIdx2;
		Float3					mNormal;
		float					mInvMass1;
		Float3					mR1xN;
		float					mInvMass2;
		Float3					mR2xN;
		float					mEffMassN;
		Float3					mInvI1_R1xN;
		float					mPenBias;
		Float3					mInvI2_R2xN;
		float					mLambda;
		uint8					mDynMask; // bit0=body1 dyn, bit1=body2 dyn
		uint8					mPad[3];
	};
	struct alignas(16) SplitPseudoVel
	{
		Vec3					mLinearVelocity;
		Vec3					mAngularVelocity;
		uint32					mStamp = 0;
	};
	mutable Array<SplitImpulsePoint> mSplitPoints;
	uint32						mSplitPointsCap = 0;
	mutable atomic<uint32>		mNumSplitPoints { 0 };
	Array<SplitPseudoVel>		mSplitPseudoVel;
	uint32						mSplitStepStamp = 0;
	bool						mHasSplitPseudoVel = false;

	JPH_INLINE void				PushSplitImpulsePoint(const Body *inBody1, const Body *inBody2, uint8 inDynMask, Vec3Arg inNormal,
									float inInvM1, float inInvM2, Vec3Arg inR1xN, Vec3Arg inR2xN, Vec3Arg inInvI1_R1xN, Vec3Arg inInvI2_R2xN,
									float inEffMassN, float inPenBias) const
	{
		if (inPenBias <= 0.0f || inEffMassN <= 0.0f || inDynMask == 0u || mSplitPointsCap == 0u)
			return;
		const uint32 idx = mNumSplitPoints.fetch_add(1u, memory_order_relaxed);
		if (idx >= mSplitPointsCap)
			return;
		SplitImpulsePoint &sp = mSplitPoints[idx];
		sp.mBody1 = inBody1;
		sp.mBody2 = inBody2;
		sp.mIdx1 = Body::cInactiveIndex;
		sp.mIdx2 = Body::cInactiveIndex;
		inNormal.StoreFloat3(&sp.mNormal);
		sp.mInvMass1 = inInvM1;
		inR1xN.StoreFloat3(&sp.mR1xN);
		sp.mInvMass2 = inInvM2;
		inR2xN.StoreFloat3(&sp.mR2xN);
		sp.mEffMassN = inEffMassN;
		inInvI1_R1xN.StoreFloat3(&sp.mInvI1_R1xN);
		sp.mPenBias = inPenBias;
		inInvI2_R2xN.StoreFloat3(&sp.mInvI2_R2xN);
		sp.mLambda = 0.0f;
		sp.mDynMask = inDynMask;
	}

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	/// PlayForge v7-30: Persistent pose-static CompactIsoContact geometry cache (freed on ReleaseSolverBuffers)
	mutable Array<CachedIsoGeom> mCachedIsoGeoms;
	atomic<uint32>				mCachedIsoGeomCount { 0 };
	uint32						mCachedIsoGeomCap = 0;
	uint32						mCachedIsoGeomGen = 0;
	float						mCachedIsoGeomDeltaTime = 0.0f;
	bool						mCachedIsoGeomMeshFlag = false;
	inline void					InvalidateCachedIsoGeoms()
	{
		if (++mCachedIsoGeomGen == 0u)
			mCachedIsoGeomGen = 1u;
		mCachedIsoGeomCount.store(0u, memory_order_relaxed);
	}
#endif

	/// PlayForge v7-30: Double-buffered persistent contact list for zero-BroadPhase / zero-hash pose-static replay
	Array<PersistentContactEntry> mPrevPersistentContacts;
	Array<PersistentContactEntry> mCurrPersistentContacts;
	uint32						mPrevPersistentCount = 0;
	bool						mPrevPersistentValid = false;
	bool						mRecordPersistentContacts = false;
	bool						mForceCompactCache = false;
	atomic<bool>				mCurrStepHasMultiManifold { false };
	inline void					InvalidatePersistentContacts()
	{
		mPrevPersistentValid = false;
		mPrevPersistentCount = 0;
		mRecordPersistentContacts = false;
	}
};

inline const void *ContactConstraintManager::GetBodyPairBucketPtr(uint64 inBodyPairHash) const
{
	const ManifoldCache &read_cache = mInPlaceCacheActive ? mCache[mCacheWriteIdx] : mCache[mCacheWriteIdx ^ 1];
	return read_cache.GetBodyPairBucketPtr(inBodyPairHash);
}

inline uint32 ContactConstraintManager::GetBodyPairBucketHeadOffset(uint64 inBodyPairHash) const
{
	const ManifoldCache &read_cache = mInPlaceCacheActive ? mCache[mCacheWriteIdx] : mCache[mCacheWriteIdx ^ 1];
	return read_cache.GetBodyPairBucketHeadOffset(inBodyPairHash);
}

inline const void *ContactConstraintManager::GetBodyPairNodePtr(uint32 inOffset) const
{
	const ManifoldCache &read_cache = mInPlaceCacheActive ? mCache[mCacheWriteIdx] : mCache[mCacheWriteIdx ^ 1];
	return read_cache.GetBodyPairNodePtr(inOffset);
}

inline const void *ContactConstraintManager::FindBodyPairFromOffset(const BodyPair &inCanonicalKey, uint32 inOffset, const void *&outManifoldPtr) const
{
	outManifoldPtr = nullptr;
	const ManifoldCache &read_cache = mInPlaceCacheActive ? mCache[mCacheWriteIdx] : mCache[mCacheWriteIdx ^ 1];
	const BPKeyValue *kv = read_cache.FindBodyPairFromOffset(inCanonicalKey, inOffset);
	if (kv != nullptr)
	{
		const CachedBodyPair &cbp = kv->GetValue();
		if ((!mInPlaceCacheActive || cbp.mStepTag == (mInPlaceStepCounter - 1u))
			&& cbp.mFirstCachedManifold != ManifoldMap::cInvalidHandle)
			outManifoldPtr = read_cache.FromHandleUnchecked(cbp.mFirstCachedManifold);
	}
	return kv;
}

JPH_NAMESPACE_END
