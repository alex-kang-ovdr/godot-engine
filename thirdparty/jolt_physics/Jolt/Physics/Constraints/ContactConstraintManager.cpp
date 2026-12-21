// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/Constraints/ContactConstraintManager.h>
#include <Jolt/Physics/Constraints/CalculateSolverSteps.h>
#include <Jolt/Physics/Body/Body.h>
#include <Jolt/Physics/Body/BodyManager.h>
#include <Jolt/Physics/PhysicsUpdateContext.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/IslandBuilder.h>
#include <Jolt/Physics/DeterminismLog.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && defined(PLAYFORGE_SIMD_SOLVER_FP32)
	#include <Jolt/Physics/Constraints/PlayForgeAvx2Kernels.h>
	#include <cstddef>
#endif
#include <Jolt/Physics/Collision/Shape/DecoratedShape.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/QuickSort.h>
#include <thread>
#ifdef JPH_DEBUG_RENDERER
	#include <Jolt/Renderer/DebugRenderer.h>
#endif // JPH_DEBUG_RENDERER
#ifdef __ANDROID__
	#include <dlfcn.h>
#endif

JPH_NAMESPACE_BEGIN

#ifdef __ANDROID__
static inline void sPlayForgePurgeAndroidAllocator()
{
	using MalloptFn = int (*)(int, int);
	static MalloptFn s_mallopt = reinterpret_cast<MalloptFn>(dlsym(RTLD_DEFAULT, "mallopt"));
	if (s_mallopt != nullptr)
		s_mallopt(-101 /* M_PURGE */, 0);
}
#else
static inline void sPlayForgePurgeAndroidAllocator() {}
#endif

// PlayForge v7-44: Hybrid Split-Impulse velocity bias cap.
// - Standard ((approx & 4) == 0): 0.45 m/s cap + zero-energy Split-Impulse for deep overlap (Havok-grade C04 <= 0.50 m/s).
// - MegaScale ((approx & 4) != 0): 2.0 m/s velocity Baumgarte directly in parallel SIMD solver (zero atomic Split-Impulse storm & 100% CachedIsoGeom hit rate on #40/#41/#88/#89).
static JPH_INLINE float sGetPlayForgeVelBiasCap()
{
	return ((g_playforge_approx_flags.load(std::memory_order_relaxed) & 4) != 0) ? 2.0f : 0.45f;
}

using namespace literals;

#ifdef JPH_DEBUG_RENDERER
bool ContactConstraintManager::sDrawContactPoint = false;
bool ContactConstraintManager::sDrawSupportingFaces = false;
bool ContactConstraintManager::sDrawContactPointReduction = false;
bool ContactConstraintManager::sDrawContactManifolds = false;
#endif // JPH_DEBUG_RENDERER

//#define JPH_MANIFOLD_CACHE_DEBUG

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager::WorldContactPoint
////////////////////////////////////////////////////////////////////////////////////////////////////////

void ContactConstraintManager::WorldContactPoint::CalculateNonPenetrationConstraintProperties(const Body &inBody1, float inInvMass1, float inInvInertiaScale1, const Body &inBody2, float inInvMass2, float inInvInertiaScale2, RVec3Arg inWorldSpacePosition1, RVec3Arg inWorldSpacePosition2, Vec3Arg inWorldSpaceNormal)
{
	// Calculate collision points relative to body
	RVec3 p = 0.5_r * (inWorldSpacePosition1 + inWorldSpacePosition2);
	Vec3 r1 = Vec3(p - inBody1.GetCenterOfMassPosition());
	Vec3 r2 = Vec3(p - inBody2.GetCenterOfMassPosition());

	mNonPenetrationConstraint.CalculateConstraintPropertiesWithMassOverride(inBody1, inInvMass1, inInvInertiaScale1, r1, inBody2, inInvMass2, inInvInertiaScale2, r2, inWorldSpaceNormal);
}

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE void ContactConstraintManager::WorldContactPoint::TemplatedCalculateFrictionAndNonPenetrationConstraintProperties(float inDeltaTime, Vec3Arg inGravity, const Body &inBody1, const Body &inBody2, float inInvM1, float inInvM2, Mat44Arg inInvI1, Mat44Arg inInvI2, RVec3Arg inWorldSpacePosition1, RVec3Arg inWorldSpacePosition2, Vec3Arg inWorldSpaceNormal, Vec3Arg inWorldSpaceTangent1, Vec3Arg inWorldSpaceTangent2, const ContactSettings &inSettings, float inMinVelocityForRestitution, float inBaumgartePenSlop, float inBaumgarteRate, float *outPenBias)
{
	JPH_DET_LOG("TemplatedCalculateFrictionAndNonPenetrationConstraintProperties: p1: " << inWorldSpacePosition1 << " p2: " << inWorldSpacePosition2
		<< " normal: " << inWorldSpaceNormal << " tangent1: " << inWorldSpaceTangent1 << " tangent2: " << inWorldSpaceTangent2
		<< " restitution: " << inSettings.mCombinedRestitution << " friction: " << inSettings.mCombinedFriction << " minv: " << inMinVelocityForRestitution
		<< " surface_vel: " << inSettings.mRelativeLinearSurfaceVelocity << " surface_ang: " << inSettings.mRelativeAngularSurfaceVelocity);

	// Calculate collision points relative to body
	RVec3 p = 0.5_r * (inWorldSpacePosition1 + inWorldSpacePosition2);
	Vec3 r1 = Vec3(p - inBody1.GetCenterOfMassPosition());
	Vec3 r2 = Vec3(p - inBody2.GetCenterOfMassPosition());

	const MotionProperties *mp1 = inBody1.GetMotionPropertiesUnchecked();
	const MotionProperties *mp2 = inBody2.GetMotionPropertiesUnchecked();

	// Calculate velocity of collision points
	Vec3 relative_velocity;
	if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
		relative_velocity = mp2->GetPointVelocityCOM(r2) - mp1->GetPointVelocityCOM(r1);
	else if constexpr (Type1 != EMotionType::Static)
		relative_velocity = -mp1->GetPointVelocityCOM(r1);
	else if constexpr (Type2 != EMotionType::Static)
		relative_velocity = mp2->GetPointVelocityCOM(r2);
	else
	{
		JPH_ASSERT(false, "Static vs static makes no sense");
		relative_velocity = Vec3::sZero();
	}
	float normal_velocity = relative_velocity.Dot(inWorldSpaceNormal);

	// How much the shapes are penetrating (> 0 if penetrating, < 0 if separated)
	float penetration = Vec3(inWorldSpacePosition1 - inWorldSpacePosition2).Dot(inWorldSpaceNormal);

	// If there is no penetration, this is a speculative contact and we will apply a bias to the contact constraint
	// so that the constraint becomes relative_velocity . contact normal > -penetration / delta_time
	// instead of relative_velocity . contact normal > 0
	// See: GDC 2013: "Physics for Game Programmers; Continuous Collision" - Erin Catto
	float speculative_contact_velocity_bias = max(0.0f, -penetration / inDeltaTime);

	// Determine if the velocity is big enough for restitution
	float normal_velocity_bias;
	if (inSettings.mCombinedRestitution > 0.0f && normal_velocity < -inMinVelocityForRestitution)
	{
		// We have a velocity that is big enough for restitution. This is where speculative contacts don't work
		// great as we have to decide now if we're going to apply the restitution or not. If the relative
		// velocity is big enough for a hit, we apply the restitution (in the end, due to other constraints,
		// the objects may actually not collide and we will have applied restitution incorrectly). Another
		// artifact that occurs because of this approximation is that the object will bounce from its current
		// position rather than from a position where it is touching the other object. This causes the object
		// to appear to move faster for 1 frame (the opposite of time stealing).
		if (normal_velocity < -speculative_contact_velocity_bias)
		{
			// The gravity / constant forces are applied in the beginning of the time step.
			// If we get here, there was a collision at the beginning of the time step, so we've applied too much force.
			// This means that our calculated restitution can be too high resulting in an increase in energy.
			// So, when we apply restitution, we cancel the added velocity due to these forces.
			Vec3 relative_acceleration;

			// Calculate effect of gravity
			if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
				relative_acceleration = inGravity * (mp2->GetGravityFactor() - mp1->GetGravityFactor());
			else if constexpr (Type1 != EMotionType::Static)
				relative_acceleration = -inGravity * mp1->GetGravityFactor();
			else if constexpr (Type2 != EMotionType::Static)
				relative_acceleration = inGravity * mp2->GetGravityFactor();
			else
			{
				JPH_ASSERT(false, "Static vs static makes no sense");
				relative_acceleration = Vec3::sZero();
			}

			// Calculate effect of accumulated forces
			if constexpr (Type1 == EMotionType::Dynamic)
				relative_acceleration -= mp1->GetAccumulatedForce() * mp1->GetInverseMass();
			if constexpr (Type2 == EMotionType::Dynamic)
				relative_acceleration += mp2->GetAccumulatedForce() * mp2->GetInverseMass();

			// We only compensate forces towards the contact normal.
			float force_delta_velocity = min(0.0f, relative_acceleration.Dot(inWorldSpaceNormal) * inDeltaTime);

			normal_velocity_bias = inSettings.mCombinedRestitution * (normal_velocity - force_delta_velocity);
		}
		else
		{
			// In this case we have predicted that we don't hit the other object, but if we do (due to other constraints changing velocities)
			// the speculative contact will prevent penetration but will not apply restitution leading to another artifact.
			normal_velocity_bias = speculative_contact_velocity_bias;
		}
	}
	else
	{
		// No restitution. We can safely apply our contact velocity bias.
		normal_velocity_bias = speculative_contact_velocity_bias;
	}

	// PlayForge v7-41: Hybrid Havok Split-Impulse — shallow penetration (<= 0.35 m/s) solved in SIMD velocity solver,
	// deep overlap excess (> 0.35 m/s) routed to zero-energy Split-Impulse pseudo-velocity (matches Havok C04 ~0.27 m/s!)
	float split_pb = 0.0f;
	if (inBaumgarteRate > 0.0f && penetration > inBaumgartePenSlop)
	{
		const float total_bvel = min((penetration - inBaumgartePenSlop) * inBaumgarteRate, 4.0f);
		const float vel_bvel = min(total_bvel, sGetPlayForgeVelBiasCap());
		normal_velocity_bias = min(normal_velocity_bias, -vel_bvel);
		split_pb = total_bvel - vel_bvel;
	}
	if (outPenBias != nullptr)
		*outPenBias = split_pb;

	mNonPenetrationConstraint.TemplatedCalculateConstraintProperties<Type1, Type2>(inInvM1, inInvI1, r1, inInvM2, inInvI2, r2, inWorldSpaceNormal, normal_velocity_bias);

	// Calculate friction part
	if (inSettings.mCombinedFriction > 0.0f)
	{
		// Get surface velocity relative to tangents (skip cross + 2 dots when both surface velocities are zero)
		float surface_velocity1 = 0.0f;
		float surface_velocity2 = 0.0f;
		if (inSettings.mRelativeLinearSurfaceVelocity != Vec3::sZero() || inSettings.mRelativeAngularSurfaceVelocity != Vec3::sZero())
		{
			Vec3 ws_surface_velocity = inSettings.mRelativeLinearSurfaceVelocity + inSettings.mRelativeAngularSurfaceVelocity.Cross(r1);
			surface_velocity1 = inWorldSpaceTangent1.Dot(ws_surface_velocity);
			surface_velocity2 = inWorldSpaceTangent2.Dot(ws_surface_velocity);
		}

		// Implement friction as 2 AxisConstraintParts
		mFrictionConstraint1.TemplatedCalculateConstraintProperties<Type1, Type2>(inInvM1, inInvI1, r1, inInvM2, inInvI2, r2, inWorldSpaceTangent1, surface_velocity1);
		mFrictionConstraint2.TemplatedCalculateConstraintProperties<Type1, Type2>(inInvM1, inInvI1, r1, inInvM2, inInvI2, r2, inWorldSpaceTangent2, surface_velocity2);
	}
	else
	{
		// Turn off friction constraint
		mFrictionConstraint1.Deactivate();
		mFrictionConstraint2.Deactivate();
	}
}

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE void ContactConstraintManager::WorldContactPoint::TemplatedCalculateFrictionAndNonPenetrationConstraintPropertiesIso(float inDeltaTime, Vec3Arg inGravity, const Body &inBody1, const Body &inBody2, float inInvM1, float inInvM2, float inIsoInvI1, float inIsoInvI2, RVec3Arg inWorldSpacePosition1, RVec3Arg inWorldSpacePosition2, Vec3Arg inWorldSpaceNormal, Vec3Arg inWorldSpaceTangent1, Vec3Arg inWorldSpaceTangent2, const ContactSettings &inSettings, float inMinVelocityForRestitution, float inBaumgartePenSlop, float inBaumgarteRate, float *outPenBias)
{
	RVec3 p = 0.5_r * (inWorldSpacePosition1 + inWorldSpacePosition2);
	Vec3 r1 = Vec3(p - inBody1.GetCenterOfMassPosition());
	Vec3 r2 = Vec3(p - inBody2.GetCenterOfMassPosition());

	const MotionProperties *mp1 = inBody1.GetMotionPropertiesUnchecked();
	const MotionProperties *mp2 = inBody2.GetMotionPropertiesUnchecked();

	Vec3 relative_velocity;
	if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
		relative_velocity = mp2->GetPointVelocityCOM(r2) - mp1->GetPointVelocityCOM(r1);
	else if constexpr (Type1 != EMotionType::Static)
		relative_velocity = -mp1->GetPointVelocityCOM(r1);
	else
		relative_velocity = mp2->GetPointVelocityCOM(r2);

	const float normal_velocity = relative_velocity.Dot(inWorldSpaceNormal);
	const float penetration = Vec3(inWorldSpacePosition1 - inWorldSpacePosition2).Dot(inWorldSpaceNormal);
	const float speculative_contact_velocity_bias = max(0.0f, -penetration / inDeltaTime);

	float normal_velocity_bias;
	if (inSettings.mCombinedRestitution > 0.0f && normal_velocity < -inMinVelocityForRestitution)
	{
		if (normal_velocity < -speculative_contact_velocity_bias)
		{
			Vec3 relative_acceleration;
			if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
				relative_acceleration = inGravity * (mp2->GetGravityFactor() - mp1->GetGravityFactor());
			else if constexpr (Type1 != EMotionType::Static)
				relative_acceleration = -inGravity * mp1->GetGravityFactor();
			else
				relative_acceleration = inGravity * mp2->GetGravityFactor();

			if constexpr (Type1 == EMotionType::Dynamic)
				relative_acceleration -= mp1->GetAccumulatedForce() * mp1->GetInverseMass();
			if constexpr (Type2 == EMotionType::Dynamic)
				relative_acceleration += mp2->GetAccumulatedForce() * mp2->GetInverseMass();

			float force_delta_velocity = min(0.0f, relative_acceleration.Dot(inWorldSpaceNormal) * inDeltaTime);
			normal_velocity_bias = inSettings.mCombinedRestitution * (normal_velocity - force_delta_velocity);
		}
		else
		{
			normal_velocity_bias = speculative_contact_velocity_bias;
		}
	}
	else
	{
		normal_velocity_bias = speculative_contact_velocity_bias;
	}

	// PlayForge v7-41: Hybrid Havok Split-Impulse — shallow penetration (<= 0.35 m/s) solved in SIMD velocity solver,
	// deep overlap excess (> 0.35 m/s) routed to zero-energy Split-Impulse pseudo-velocity
	float split_pb = 0.0f;
	if (inBaumgarteRate > 0.0f && penetration > inBaumgartePenSlop)
	{
		const float total_bvel = min((penetration - inBaumgartePenSlop) * inBaumgarteRate, 4.0f);
		const float vel_bvel = min(total_bvel, sGetPlayForgeVelBiasCap());
		normal_velocity_bias = min(normal_velocity_bias, -vel_bvel);
		split_pb = total_bvel - vel_bvel;
	}
	if (outPenBias != nullptr)
		*outPenBias = split_pb;

	mNonPenetrationConstraint.TemplatedCalculateConstraintPropertiesIso<Type1, Type2>(inInvM1, inIsoInvI1, r1, inInvM2, inIsoInvI2, r2, inWorldSpaceNormal, normal_velocity_bias);

	if (inSettings.mCombinedFriction > 0.0f)
	{
		float surface_velocity1 = 0.0f;
		float surface_velocity2 = 0.0f;
		if (inSettings.mRelativeLinearSurfaceVelocity != Vec3::sZero() || inSettings.mRelativeAngularSurfaceVelocity != Vec3::sZero())
		{
			Vec3 ws_surface_velocity = inSettings.mRelativeLinearSurfaceVelocity + inSettings.mRelativeAngularSurfaceVelocity.Cross(r1);
			surface_velocity1 = inWorldSpaceTangent1.Dot(ws_surface_velocity);
			surface_velocity2 = inWorldSpaceTangent2.Dot(ws_surface_velocity);
		}

		mFrictionConstraint1.TemplatedCalculateConstraintPropertiesIso<Type1, Type2>(inInvM1, inIsoInvI1, r1, inInvM2, inIsoInvI2, r2, inWorldSpaceTangent1, surface_velocity1);
		mFrictionConstraint2.TemplatedCalculateConstraintPropertiesIso<Type1, Type2>(inInvM1, inIsoInvI1, r1, inInvM2, inIsoInvI2, r2, inWorldSpaceTangent2, surface_velocity2);
	}
	else
	{
		mFrictionConstraint1.Deactivate();
		mFrictionConstraint2.Deactivate();
	}
}

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager::ContactConstraint
////////////////////////////////////////////////////////////////////////////////////////////////////////

#ifdef JPH_DEBUG_RENDERER
void ContactConstraintManager::ContactConstraint::Draw(DebugRenderer *inRenderer, ColorArg inManifoldColor) const
{
	if (mContactPoints.empty())
		return;

	// Get body transforms
	RMat44 transform_body1 = mBody1->GetCenterOfMassTransform();
	RMat44 transform_body2 = mBody2->GetCenterOfMassTransform();

	RVec3 prev_point = transform_body1 * Vec3::sLoadFloat3Unsafe(mContactPoints.back().mContactPoint->mPosition1);
	for (const WorldContactPoint &wcp : mContactPoints)
	{
		// Test if any lambda from the previous frame was transferred
		float radius = wcp.mNonPenetrationConstraint.GetTotalLambda() == 0.0f
					&& wcp.mFrictionConstraint1.GetTotalLambda() == 0.0f
					&& wcp.mFrictionConstraint2.GetTotalLambda() == 0.0f? 0.1f :  0.2f;

		RVec3 next_point = transform_body1 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition1);
		inRenderer->DrawMarker(next_point, Color::sCyan, radius);
		inRenderer->DrawMarker(transform_body2 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition2), Color::sPurple, radius);

		// Draw edge
		inRenderer->DrawArrow(prev_point, next_point, inManifoldColor, 0.05f);
		prev_point = next_point;
	}

	// Draw normal
	RVec3 wp = transform_body1 * Vec3::sLoadFloat3Unsafe(mContactPoints[0].mContactPoint->mPosition1);
	inRenderer->DrawArrow(wp, wp + GetWorldSpaceNormal(), Color::sRed, 0.05f);

	// Get tangents
	Vec3 t1, t2;
	GetTangents(t1, t2);

	// Draw tangents
	inRenderer->DrawLine(wp, wp + t1, Color::sGreen);
	inRenderer->DrawLine(wp, wp + t2, Color::sBlue);
}
#endif // JPH_DEBUG_RENDERER

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager::CachedContactPoint
////////////////////////////////////////////////////////////////////////////////////////////////////////

void ContactConstraintManager::CachedContactPoint::SaveState(StateRecorder &inStream) const
{
	inStream.Write(mPosition1);
	inStream.Write(mPosition2);
	inStream.Write(mNonPenetrationLambda);
	inStream.Write(mFrictionLambda);
}

void ContactConstraintManager::CachedContactPoint::RestoreState(StateRecorder &inStream)
{
	inStream.Read(mPosition1);
	inStream.Read(mPosition2);
	inStream.Read(mNonPenetrationLambda);
	inStream.Read(mFrictionLambda);
}

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager::CachedManifold
////////////////////////////////////////////////////////////////////////////////////////////////////////

void ContactConstraintManager::CachedManifold::SaveState(StateRecorder &inStream) const
{
	inStream.Write(mContactNormal);
}

void ContactConstraintManager::CachedManifold::RestoreState(StateRecorder &inStream)
{
	inStream.Read(mContactNormal);
}

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager::CachedBodyPair
////////////////////////////////////////////////////////////////////////////////////////////////////////

void ContactConstraintManager::CachedBodyPair::SaveState(StateRecorder &inStream) const
{
	inStream.Write(mDeltaPosition);
	inStream.Write(mDeltaRotation);
	inStream.Write(mGskOct);
	inStream.Write(mSepMargin);
}

void ContactConstraintManager::CachedBodyPair::RestoreState(StateRecorder &inStream)
{
	inStream.Read(mDeltaPosition);
	inStream.Read(mDeltaRotation);
	inStream.Read(mGskOct);
	inStream.Read(mSepMargin);
}

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager::ManifoldCache
////////////////////////////////////////////////////////////////////////////////////////////////////////

void ContactConstraintManager::ManifoldCache::Init(uint inMaxBodyPairs, uint inMaxContactConstraints, uint inCachedManifoldsSize)
{
	uint max_body_pairs = min(inMaxBodyPairs, cMaxBodyPairsLimit);
	JPH_ASSERT(max_body_pairs == inMaxBodyPairs, "Cannot support this many body pairs!");
	JPH_ASSERT(inMaxContactConstraints <= cMaxContactConstraintsLimit); // Should have been enforced by caller

	// PlayForge v7-32: Demand-grown ManifoldCache — start at 4 MiB object store + 4096 buckets (16 KB x 2)
	// instead of 60.7 MiB upfront (grows smoothly between steps up to full max capacity on mega-scenes).
	const uint max_store_bytes = uint(min(uint64(max_body_pairs) * sizeof(BodyPairMap::KeyValue) + inCachedManifoldsSize, uint64(~uint(0))));
	constexpr uint cInitialStoreBytes = 4u * 1024u * 1024u;
	mAllocator.InitDemand(min(max_store_bytes, cInitialStoreBytes), max_store_bytes);

	constexpr uint32 cInitialBuckets = 4096u;
	mCachedManifolds.Init(GetNextPowerOf2(inMaxContactConstraints), cInitialBuckets);
	mCachedBodyPairs.Init(GetNextPowerOf2(max_body_pairs), cInitialBuckets);
}

void ContactConstraintManager::ManifoldCache::Clear()
{
	JPH_PROFILE_FUNCTION();

	mCachedManifolds.Clear();
	mCachedBodyPairs.Clear();
	mAllocator.Clear();

#ifdef JPH_ENABLE_ASSERTS
	// Mark as incomplete
	mIsFinalized = false;
#endif
}

void ContactConstraintManager::ManifoldCache::ReleaseInactiveStorage()
{
	Clear();
	mAllocator.ReleaseStorage();
	mCachedManifolds.ShrinkBucketsTo(4096u);
	mCachedBodyPairs.ShrinkBucketsTo(4096u);
}

void ContactConstraintManager::ManifoldCache::Prepare(uint inExpectedNumBodyPairs, uint inExpectedNumManifolds)
{
	// Minimum amount of buckets to use in the hash map
	constexpr uint32 cMinBuckets = 1024;

	// Use the next higher power of 2 of amount of objects in the cache from last frame to determine the amount of buckets in this frame
	mCachedManifolds.SetNumBuckets(min(max(cMinBuckets, GetNextPowerOf2(inExpectedNumManifolds)), mCachedManifolds.GetMaxBuckets()));
	mCachedBodyPairs.SetNumBuckets(min(max(cMinBuckets, GetNextPowerOf2(inExpectedNumBodyPairs)), mCachedBodyPairs.GetMaxBuckets()));
}

const ContactConstraintManager::MKeyValue *ContactConstraintManager::ManifoldCache::Find(const SubShapeIDPair &inKey, uint64 inKeyHash) const
{
	JPH_ASSERT(mIsFinalized);
	return mCachedManifolds.Find(inKey, inKeyHash);
}

ContactConstraintManager::MKeyValue *ContactConstraintManager::ManifoldCache::Create(ContactAllocator &ioContactAllocator, const SubShapeIDPair &inKey, uint64 inKeyHash, int inNumContactPoints)
{
	return CreateWithCapacity(ioContactAllocator, inKey, inKeyHash, inNumContactPoints, inNumContactPoints);
}

ContactConstraintManager::MKeyValue *ContactConstraintManager::ManifoldCache::CreateWithCapacity(ContactAllocator &ioContactAllocator, const SubShapeIDPair &inKey, uint64 inKeyHash, int inNumContactPoints, int inCapacity)
{
	JPH_ASSERT(!mIsFinalized);
	const int cap = max(inNumContactPoints, inCapacity);
	MKeyValue *kv = mCachedManifolds.Create(ioContactAllocator, inKey, inKeyHash, CachedManifold::sGetRequiredExtraSize(cap));
	if (kv == nullptr)
	{
		ioContactAllocator.mErrors |= EPhysicsUpdateError::ManifoldCacheFull;
		return nullptr;
	}
	kv->GetValue().mNumContactPoints = uint8(inNumContactPoints);
	kv->GetValue().mCapacity = uint8(cap);
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	kv->GetValue().mCachedIsoGeomIdx = cInvalidIsoGeomIdx;
#endif
	++ioContactAllocator.mNumManifolds;
	return kv;
}

ContactConstraintManager::MKVAndCreated ContactConstraintManager::ManifoldCache::FindOrCreate(ContactAllocator &ioContactAllocator, const SubShapeIDPair &inKey, uint64 inKeyHash, int inNumContactPoints)
{
	MKeyValue *kv = const_cast<MKeyValue *>(mCachedManifolds.Find(inKey, inKeyHash));
	if (kv != nullptr)
		return { kv, false };

	return { Create(ioContactAllocator, inKey, inKeyHash, inNumContactPoints), true };
}

uint32 ContactConstraintManager::ManifoldCache::ToHandle(const MKeyValue *inKeyValue) const
{
	JPH_ASSERT(!mIsFinalized);
	return mCachedManifolds.ToHandle(inKeyValue);
}

const ContactConstraintManager::MKeyValue *ContactConstraintManager::ManifoldCache::FromHandle(uint32 inHandle) const
{
	JPH_ASSERT(mIsFinalized);
	return mCachedManifolds.FromHandle(inHandle);
}

const ContactConstraintManager::BPKeyValue *ContactConstraintManager::ManifoldCache::Find(const BodyPair &inKey, uint64 inKeyHash) const
{
	JPH_ASSERT(mIsFinalized);
	return mCachedBodyPairs.Find(inKey, inKeyHash);
}

ContactConstraintManager::BPKeyValue *ContactConstraintManager::ManifoldCache::Create(ContactAllocator &ioContactAllocator, const BodyPair &inKey, uint64 inKeyHash)
{
	JPH_ASSERT(!mIsFinalized);
	BPKeyValue *kv = mCachedBodyPairs.Create(ioContactAllocator, inKey, inKeyHash, 0);
	if (kv == nullptr)
	{
		ioContactAllocator.mErrors |= EPhysicsUpdateError::BodyPairCacheFull;
		return nullptr;
	}
	++ioContactAllocator.mNumBodyPairs;
	return kv;
}

void ContactConstraintManager::ManifoldCache::GetAllBodyPairsSorted(Array<const BPKeyValue *> &outAll) const
{
	JPH_ASSERT(mIsFinalized);
	mCachedBodyPairs.GetAllKeyValues(outAll);

	// Sort by key
	QuickSort(outAll.begin(), outAll.end(), [](const BPKeyValue *inLHS, const BPKeyValue *inRHS) {
		return inLHS->GetKey() < inRHS->GetKey();
	});
}

void ContactConstraintManager::ManifoldCache::GetAllManifoldsSorted(const CachedBodyPair &inBodyPair, Array<const MKeyValue *> &outAll) const
{
	JPH_ASSERT(mIsFinalized);

	// Iterate through the attached manifolds
	for (uint32 handle = inBodyPair.mFirstCachedManifold; handle != ManifoldMap::cInvalidHandle; handle = FromHandle(handle)->GetValue().mNextWithSameBodyPair)
	{
		const MKeyValue *kv = mCachedManifolds.FromHandle(handle);
		outAll.push_back(kv);
	}

	// Sort by key
	QuickSort(outAll.begin(), outAll.end(), [](const MKeyValue *inLHS, const MKeyValue *inRHS) {
		return inLHS->GetKey() < inRHS->GetKey();
	});
}

void ContactConstraintManager::ManifoldCache::GetAllCCDManifoldsSorted(Array<const MKeyValue *> &outAll) const
{
	mCachedManifolds.GetAllKeyValues(outAll);

	for (int i = (int)outAll.size() - 1; i >= 0; --i)
		if ((outAll[i]->GetValue().mFlags & (uint16)CachedManifold::EFlags::CCDContact) == 0)
		{
			outAll[i] = outAll.back();
			outAll.pop_back();
		}

	// Sort by key
	QuickSort(outAll.begin(), outAll.end(), [](const MKeyValue *inLHS, const MKeyValue *inRHS) {
		return inLHS->GetKey() < inRHS->GetKey();
	});
}

void ContactConstraintManager::ManifoldCache::ContactPointRemovedCallbacks(ContactListener *inListener)
{
	JPH_PROFILE_FUNCTION();

	for (MKeyValue &kv : mCachedManifolds)
		if ((kv.GetValue().mFlags & uint16(CachedManifold::EFlags::ContactPersisted)) == 0)
			inListener->OnContactRemoved(kv.GetKey());
}

#ifdef JPH_ENABLE_ASSERTS

void ContactConstraintManager::ManifoldCache::Finalize()
{
	mIsFinalized = true;

#ifdef JPH_MANIFOLD_CACHE_DEBUG
	Trace("ManifoldMap:");
	mCachedManifolds.TraceStats();
	Trace("BodyPairMap:");
	mCachedBodyPairs.TraceStats();
#endif // JPH_MANIFOLD_CACHE_DEBUG
}

#endif

void ContactConstraintManager::ManifoldCache::SaveState(StateRecorder &inStream, const StateRecorderFilter *inFilter) const
{
	JPH_ASSERT(mIsFinalized);

	// Get contents of cache
	Array<const BPKeyValue *> all_bp;
	GetAllBodyPairsSorted(all_bp);

	// Determine which ones to save
	Array<const BPKeyValue *> selected_bp;
	if (inFilter == nullptr)
		selected_bp = std::move(all_bp);
	else
	{
		selected_bp.reserve(all_bp.size());
		for (const BPKeyValue *bp_kv : all_bp)
			if (inFilter->ShouldSaveContact(bp_kv->GetKey().mBodyA, bp_kv->GetKey().mBodyB))
				selected_bp.push_back(bp_kv);
	}

	// Write body pairs
	uint32 num_body_pairs = uint32(selected_bp.size());
	inStream.Write(num_body_pairs);
	for (const BPKeyValue *bp_kv : selected_bp)
	{
		// Write body pair key
		inStream.Write(bp_kv->GetKey());

		// Write body pair
		const CachedBodyPair &bp = bp_kv->GetValue();
		bp.SaveState(inStream);

		// Get attached manifolds
		Array<const MKeyValue *> all_m;
		GetAllManifoldsSorted(bp, all_m);

		// Write num manifolds
		uint32 num_manifolds = uint32(all_m.size());
		inStream.Write(num_manifolds);

		// Write all manifolds
		for (const MKeyValue *m_kv : all_m)
		{
			// Write key
			inStream.Write(m_kv->GetKey());
			const CachedManifold &cm = m_kv->GetValue();
			JPH_ASSERT((cm.mFlags & (uint16)CachedManifold::EFlags::CCDContact) == 0);

			// Write amount of contacts
			inStream.Write(cm.mNumContactPoints);

			// Write manifold
			cm.SaveState(inStream);

			// Write contact points
			for (uint32 i = 0; i < cm.mNumContactPoints; ++i)
				cm.mContactPoints[i].SaveState(inStream);
		}
	}

	// Get CCD manifolds
	Array<const MKeyValue *> all_m;
	GetAllCCDManifoldsSorted(all_m);

	// Determine which ones to save
	Array<const MKeyValue *> selected_m;
	if (inFilter == nullptr)
		selected_m = std::move(all_m);
	else
	{
		selected_m.reserve(all_m.size());
		for (const MKeyValue *m_kv : all_m)
			if (inFilter->ShouldSaveContact(m_kv->GetKey().GetBody1ID(), m_kv->GetKey().GetBody2ID()))
				selected_m.push_back(m_kv);
	}

	// Write all CCD manifold keys
	uint32 num_manifolds = uint32(selected_m.size());
	inStream.Write(num_manifolds);
	for (const MKeyValue *m_kv : selected_m)
		inStream.Write(m_kv->GetKey());
}

bool ContactConstraintManager::ManifoldCache::RestoreState(const ManifoldCache &inReadCache, StateRecorder &inStream, const StateRecorderFilter *inFilter)
{
	JPH_ASSERT(!mIsFinalized);

	bool success = true;

	// When validating, get all existing body pairs
	Array<const BPKeyValue *> all_bp;
	if (inStream.IsValidating())
		inReadCache.GetAllBodyPairsSorted(all_bp);

	// Read amount of body pairs
	uint32 num_body_pairs;
	if (inStream.IsValidating())
		num_body_pairs = uint32(all_bp.size());
	inStream.Read(num_body_pairs);

	// PlayForge v7-32: Ensure demand-grown cache can hold restored state when starting empty
	if (mAllocator.GetNumUsedBytes() == 0 && num_body_pairs > 0)
	{
		const uint64 est_bytes = uint64(num_body_pairs) * 512ull + 1048576ull;
		mAllocator.EnsureCapacity(uint32(min<uint64>(est_bytes, uint64(mAllocator.GetMaxCapacityBytes()))));
		Prepare(num_body_pairs, num_body_pairs);
	}

	// Create a contact allocator for restoring the contact cache
	ContactAllocator contact_allocator(GetContactAllocator());

	// Read entire cache
	for (uint32 i = 0; i < num_body_pairs; ++i)
	{
		// Read key
		BodyPair body_pair_key;
		if (inStream.IsValidating() && i < all_bp.size())
			body_pair_key = all_bp[i]->GetKey();
		inStream.Read(body_pair_key);

		// Check if we want to restore this contact
		if (inFilter == nullptr || inFilter->ShouldRestoreContact(body_pair_key.mBodyA, body_pair_key.mBodyB))
		{
			// Create new entry for this body pair
			uint64 body_pair_hash = body_pair_key.GetHash();
			BPKeyValue *bp_kv = Create(contact_allocator, body_pair_key, body_pair_hash);
			if (bp_kv == nullptr)
			{
				// Out of cache space
				success = false;
				break;
			}
			CachedBodyPair &bp = bp_kv->GetValue();

			// Read body pair
			if (inStream.IsValidating() && i < all_bp.size())
				memcpy(&bp, &all_bp[i]->GetValue(), sizeof(CachedBodyPair));
			bp.RestoreState(inStream);

			// When validating, get all existing manifolds
			Array<const MKeyValue *> all_m;
			if (inStream.IsValidating())
				inReadCache.GetAllManifoldsSorted(all_bp[i]->GetValue(), all_m);

			// Read amount of manifolds
			uint32 num_manifolds = 0;
			if (inStream.IsValidating())
				num_manifolds = uint32(all_m.size());
			inStream.Read(num_manifolds);

			uint32 handle = ManifoldMap::cInvalidHandle;
			for (uint32 j = 0; j < num_manifolds; ++j)
			{
				// Read key
				SubShapeIDPair sub_shape_key;
				if (inStream.IsValidating() && j < all_m.size())
					sub_shape_key = all_m[j]->GetKey();
				inStream.Read(sub_shape_key);
				uint64 sub_shape_key_hash = sub_shape_key.GetHash();

				// Read amount of contact points
				uint16 num_contact_points = 0;
				if (inStream.IsValidating() && j < all_m.size())
					num_contact_points = all_m[j]->GetValue().mNumContactPoints;
				inStream.Read(num_contact_points);

				// Read manifold
				MKeyValue *m_kv = Create(contact_allocator, sub_shape_key, sub_shape_key_hash, num_contact_points);
				if (m_kv == nullptr)
				{
					// Out of cache space
					success = false;
					break;
				}
				CachedManifold &cm = m_kv->GetValue();
				if (inStream.IsValidating() && j < all_m.size())
				{
					memcpy(&cm, &all_m[j]->GetValue(), CachedManifold::sGetRequiredTotalSize(num_contact_points));
					cm.mNumContactPoints = uint16(num_contact_points); // Restore num contact points
				}
				cm.RestoreState(inStream);
				cm.mNextWithSameBodyPair = handle;
				handle = ToHandle(m_kv);

				// Read contact points
				for (uint32 k = 0; k < num_contact_points; ++k)
					cm.mContactPoints[k].RestoreState(inStream);
			}
			bp.mFirstCachedManifold = handle;
		}
		else
		{
			// Skip the contact
			CachedBodyPair bp;
			bp.RestoreState(inStream);
			uint32 num_manifolds = 0;
			inStream.Read(num_manifolds);
			for (uint32 j = 0; j < num_manifolds; ++j)
			{
				SubShapeIDPair sub_shape_key;
				inStream.Read(sub_shape_key);
				uint16 num_contact_points;
				inStream.Read(num_contact_points);
				CachedManifold cm;
				cm.RestoreState(inStream);
				for (uint32 k = 0; k < num_contact_points; ++k)
					cm.mContactPoints[0].RestoreState(inStream);
			}
		}
	}

	// When validating, get all existing CCD manifolds
	Array<const MKeyValue *> all_m;
	if (inStream.IsValidating())
		inReadCache.GetAllCCDManifoldsSorted(all_m);

	// Read amount of CCD manifolds
	uint32 num_manifolds;
	if (inStream.IsValidating())
		num_manifolds = uint32(all_m.size());
	inStream.Read(num_manifolds);

	for (uint32 j = 0; j < num_manifolds; ++j)
	{
		// Read key
		SubShapeIDPair sub_shape_key;
		if (inStream.IsValidating() && j < all_m.size())
			sub_shape_key = all_m[j]->GetKey();
		inStream.Read(sub_shape_key);

		// Check if we want to restore this contact
		if (inFilter == nullptr || inFilter->ShouldRestoreContact(sub_shape_key.GetBody1ID(), sub_shape_key.GetBody2ID()))
		{
			// Create CCD manifold
			uint64 sub_shape_key_hash = sub_shape_key.GetHash();
			MKeyValue *m_kv = Create(contact_allocator, sub_shape_key, sub_shape_key_hash, 0);
			if (m_kv == nullptr)
			{
				// Out of cache space
				success = false;
				break;
			}
			CachedManifold &cm = m_kv->GetValue();
			cm.mFlags |= (uint16)CachedManifold::EFlags::CCDContact;
		}
	}

#ifdef JPH_ENABLE_ASSERTS
	// We don't finalize until the last part is restored
	if (inStream.IsLastPart())
		mIsFinalized = true;
#endif

	return success;
}

////////////////////////////////////////////////////////////////////////////////////////////////////////
// ContactConstraintManager
////////////////////////////////////////////////////////////////////////////////////////////////////////

ContactConstraintManager::ContactConstraintManager(const PhysicsSettings &inPhysicsSettings) :
	mPhysicsSettings(inPhysicsSettings)
{
#ifdef JPH_ENABLE_ASSERTS
	// For the first frame mark this empty buffer as finalized
	mCache[mCacheWriteIdx ^ 1].Finalize();
#endif
}

ContactConstraintManager::~ContactConstraintManager()
{
	JPH_ASSERT(mConstraints == nullptr);
}

void ContactConstraintManager::EnsureCache1Initialized()
{
	if (!mCache1Initialized)
	{
		mCache[1].Init(mCacheMaxBodyPairs, mMaxConstraints, mCacheManifoldsSize);
		mCache1Initialized = true;
	}
}

void ContactConstraintManager::Init(uint inMaxBodyPairs, uint inMaxContactConstraints)
{
	// Limit the number of constraints so that the allocation size fits in an unsigned integer
	mMaxConstraints = min(inMaxContactConstraints, cMaxContactConstraintsLimit);
	JPH_ASSERT(mMaxConstraints == inMaxContactConstraints, "Cannot support this many contact constraints!");

	// Calculate worst case cache usage
	constexpr uint cMaxManifoldSizePerConstraint = sizeof(CachedManifold) + (MaxContactPoints - 1) * sizeof(CachedContactPoint);
	static_assert(cMaxManifoldSizePerConstraint < sizeof(ContactConstraint)); // If not true, then the next line can overflow
	uint cached_manifolds_size = mMaxConstraints * cMaxManifoldSizePerConstraint;

	// PlayForge v7-3: Initialize mCache[0] upfront and defer mCache[1] until double-buffer swap is actually needed
	mCacheMaxBodyPairs = inMaxBodyPairs;
	mCacheManifoldsSize = cached_manifolds_size;
	mCache1Initialized = false;
	mCache[0].Init(inMaxBodyPairs, mMaxConstraints, cached_manifolds_size);
}

void ContactConstraintManager::OnWorldEmptied()
{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	InvalidateCachedIsoGeoms();
	mPrevStepFullConstraints = 0u;
	mPrevStepInlineIsoGeoms = 0u;
	mInlineIsoGeomsPeakHold = 0u;
	mInlineIsoGeomsLowFrames = 0u;
#endif
	InvalidatePersistentContacts();
	mPrevStepConstraints = 0u;
	// PlayForge v7-32: Release heavy persistent solver/geom pools when world is emptied (e.g. scene switch after mega-scene)
	if (mSolverHeaders.size() > 8192u
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		|| mCachedIsoGeoms.size() > 8192u
#endif
	)
	{
		ReleaseSolverBuffers();
	}
	if (mInPlaceCacheActive && mContactListener == nullptr)
	{
		mCache[mCacheWriteIdx].Clear();
		mForceCompactCache = false;
	}
	else
	{
		mForceCompactCache = true;
	}
}

bool ContactConstraintManager::SolveSplitImpulseConstraints(uint32 inNumActiveBodies)
{
	const uint32 raw_count = mNumSplitPoints.load(memory_order_relaxed);
	if (raw_count == 0u || inNumActiveBodies == 0u)
	{
		mHasSplitPseudoVel = false;
		return false;
	}
	const uint32 count = min<uint32>(raw_count, mSplitPointsCap);
	if (mSplitPseudoVel.size() < inNumActiveBodies)
		mSplitPseudoVel.resize(inNumActiveBodies);

	++mSplitStepStamp;
	if (mSplitStepStamp == 0u)
	{
		for (SplitPseudoVel &spv : mSplitPseudoVel)
			spv.mStamp = 0u;
		mSplitStepStamp = 1u;
	}
	const uint32 stamp = mSplitStepStamp;
	SplitPseudoVel *pv_arr = mSplitPseudoVel.data();
	SplitImpulsePoint *pts = mSplitPoints.data();

	// Resolve active body indices once and stamp-zero only touched bodies (O(count), zero O(num_active) memset!)
	uint32 active_pts = 0u;
	for (uint32 i = 0u; i < count; ++i)
	{
		SplitImpulsePoint &sp = pts[i];
		uint8 dm = sp.mDynMask;
		uint32 idx1 = Body::cInactiveIndex;
		uint32 idx2 = Body::cInactiveIndex;
		if ((dm & 1u) != 0u)
		{
			idx1 = sp.mBody1->GetIndexInActiveBodiesInternal();
			if (idx1 >= inNumActiveBodies)
				dm &= ~1u;
			else if (pv_arr[idx1].mStamp != stamp)
			{
				pv_arr[idx1].mLinearVelocity = Vec3::sZero();
				pv_arr[idx1].mAngularVelocity = Vec3::sZero();
				pv_arr[idx1].mStamp = stamp;
			}
		}
		if ((dm & 2u) != 0u)
		{
			idx2 = sp.mBody2->GetIndexInActiveBodiesInternal();
			if (idx2 >= inNumActiveBodies)
				dm &= ~2u;
			else if (pv_arr[idx2].mStamp != stamp)
			{
				pv_arr[idx2].mLinearVelocity = Vec3::sZero();
				pv_arr[idx2].mAngularVelocity = Vec3::sZero();
				pv_arr[idx2].mStamp = stamp;
			}
		}
		sp.mDynMask = dm;
		sp.mIdx1 = idx1;
		sp.mIdx2 = idx2;
		if (dm != 0u)
			++active_pts;
	}
	if (active_pts == 0u)
	{
		mHasSplitPseudoVel = false;
		return false;
	}

	const uint32 num_iters = (count <= 128u) ? 4u : 2u;
	bool any_applied = false;
	for (uint32 iter = 0u; iter < num_iters; ++iter)
	{
		bool iter_changed = false;
		for (uint32 i = 0u; i < count; ++i)
		{
			SplitImpulsePoint &sp = pts[i];
			const uint8 dm = sp.mDynMask;
			if (dm == 0u)
				continue;

			const Vec3 n = Vec3::sLoadFloat3Unsafe(sp.mNormal);
			float jv = 0.0f;
			if (dm == 3u)
			{
				const SplitPseudoVel &b1 = pv_arr[sp.mIdx1];
				const SplitPseudoVel &b2 = pv_arr[sp.mIdx2];
				jv = n.Dot(b1.mLinearVelocity - b2.mLinearVelocity)
					+ Vec3::sLoadFloat3Unsafe(sp.mR1xN).Dot(b1.mAngularVelocity)
					- Vec3::sLoadFloat3Unsafe(sp.mR2xN).Dot(b2.mAngularVelocity);
			}
			else if (dm == 1u)
			{
				const SplitPseudoVel &b1 = pv_arr[sp.mIdx1];
				jv = n.Dot(b1.mLinearVelocity) + Vec3::sLoadFloat3Unsafe(sp.mR1xN).Dot(b1.mAngularVelocity);
			}
			else
			{
				const SplitPseudoVel &b2 = pv_arr[sp.mIdx2];
				jv = -n.Dot(b2.mLinearVelocity) - Vec3::sLoadFloat3Unsafe(sp.mR2xN).Dot(b2.mAngularVelocity);
			}

			const float new_l = max(0.0f, sp.mLambda + sp.mEffMassN * (jv + sp.mPenBias));
			const float dl = new_l - sp.mLambda;
			if (dl != 0.0f)
			{
				sp.mLambda = new_l;
				any_applied = true;
				if (abs(dl) * max(1.0f, sp.mInvMass1 + sp.mInvMass2) > 1.0e-4f)
					iter_changed = true;
				if ((dm & 1u) != 0u)
				{
					SplitPseudoVel &b1 = pv_arr[sp.mIdx1];
					b1.mLinearVelocity -= (dl * sp.mInvMass1) * n;
					b1.mAngularVelocity -= dl * Vec3::sLoadFloat3Unsafe(sp.mInvI1_R1xN);
				}
				if ((dm & 2u) != 0u)
				{
					SplitPseudoVel &b2 = pv_arr[sp.mIdx2];
					b2.mLinearVelocity += (dl * sp.mInvMass2) * n;
					b2.mAngularVelocity += dl * Vec3::sLoadFloat3Unsafe(sp.mInvI2_R2xN);
				}
			}
		}
		if (!iter_changed)
			break;
	}

	mHasSplitPseudoVel = any_applied;
	return any_applied;
}

void ContactConstraintManager::RecordSupportAndStabilizePinch(const Body &inBody1, bool inDyn1, const Body &inBody2, bool inDyn2, Vec3Arg inWorldNormal, ContactSettings &ioSettings) const
{
	const uint32 id1 = inBody1.GetID().GetIndex();
	const uint32 id2 = inBody2.GetID().GetIndex();
	if (inDyn1 && !inDyn2)
	{
		RecordSupportNormalPacked(id1, PackSupportNormal(-inWorldNormal));
		return;
	}
	if (!inDyn1 && inDyn2)
	{
		RecordSupportNormalPacked(id2, PackSupportNormal(inWorldNormal));
		return;
	}
	if (!inDyn1 || !inDyn2)
		return;

	// PlayForge v7-43: Exact O(1) short-circuit on homogeneous-mass worlds (zero random mSupportNormalPrev cache misses on #33/#34/#40/#41/#88-#91!)
	const bool global_mega_clamp = (g_playforge_approx_flags.load(std::memory_order_relaxed) & 1) != 0;
	const float grounded_max = mPhysicsSettings.mMaxGroundedMassRatio;
	const float max_ratio = global_mega_clamp ? 8.0f : grounded_max;
	if (max_ratio <= 0.0f || !StepMayHaveHighMassRatio(max_ratio))
		return;

	// 1-hop stack propagation: if Body 1 rests on a static support and pushes Body 2 in the same direction, propagate support to Body 2 (and vice versa).
	if (id1 < mSupportNormalSpan && id2 < mSupportNormalSpan)
	{
		const uint32 sp1 = mSupportNormalPrev[id1];
		if ((sp1 & 0x80000000u) != 0u && inWorldNormal.Dot(UnpackSupportNormal(sp1)) > 0.5f)
			RecordSupportNormalPacked(id2, sp1);
		const uint32 sp2 = mSupportNormalPrev[id2];
		if ((sp2 & 0x80000000u) != 0u && (-inWorldNormal).Dot(UnpackSupportNormal(sp2)) > 0.5f)
			RecordSupportNormalPacked(id1, sp2);
	}

	const MotionProperties *mp1 = inBody1.GetMotionPropertiesUnchecked();
	const MotionProperties *mp2 = inBody2.GetMotionPropertiesUnchecked();
	if (mp1 == nullptr || mp2 == nullptr)
		return;
	const float raw_im1 = ioSettings.mInvMassScale1 * mp1->GetInverseMassUnchecked();
	const float raw_im2 = ioSettings.mInvMassScale2 * mp2->GetInverseMassUnchecked();
	if (raw_im1 <= 0.0f || raw_im2 <= 0.0f)
		return;

	const bool can_pinch_clamp = !global_mega_clamp && grounded_max > 0.0f
		&& ioSettings.mInvMassScale1 == 1.0f && ioSettings.mInvMassScale2 == 1.0f;
	if (!global_mega_clamp && !can_pinch_clamp)
		return;
	if (raw_im1 > max_ratio * raw_im2)
	{
		bool do_clamp = global_mega_clamp;
		if (!do_clamp)
		{
			// Heavy Body 2 pushes light Body 1 along -inWorldNormal; pinch iff dot(-inWorldNormal, support1) < -0.5 => dot(inWorldNormal, support1) > 0.5
			const uint32 sp1 = LoadSupportNormalPacked(id1);
			do_clamp = ((sp1 & 0x80000000u) != 0u) && (inWorldNormal.Dot(UnpackSupportNormal(sp1)) > 0.5f);
		}
		if (do_clamp)
		{
			const float scale = (max_ratio * raw_im2) / raw_im1;
			ioSettings.mInvMassScale1 *= scale;
			ioSettings.mInvInertiaScale1 *= scale;
		}
	}
	else if (raw_im2 > max_ratio * raw_im1)
	{
		bool do_clamp = global_mega_clamp;
		if (!do_clamp)
		{
			// Heavy Body 1 pushes light Body 2 along +inWorldNormal; pinch iff dot(+inWorldNormal, support2) < -0.5 => dot(-inWorldNormal, support2) > 0.5
			const uint32 sp2 = LoadSupportNormalPacked(id2);
			do_clamp = ((sp2 & 0x80000000u) != 0u) && ((-inWorldNormal).Dot(UnpackSupportNormal(sp2)) > 0.5f);
		}
		if (do_clamp)
		{
			const float scale = (max_ratio * raw_im1) / raw_im2;
			ioSettings.mInvMassScale2 *= scale;
			ioSettings.mInvInertiaScale2 *= scale;
		}
	}
}

void ContactConstraintManager::PrepareConstraintBuffer(PhysicsUpdateContext *inContext, bool inHasCCDBodies, uint32 inBodyIndexSpan)
{
	// Store context
	mUpdateContext = inContext;
	mStepHasCCDBodies = inHasCCDBodies;

	// PlayForge v7-30: Compute order-preserving 256-bucket fixed-point reciprocal for spatial (priBodyIdx, secBodyIdx) sort key (lock-free; mBodiesMutex is already held!)
	{
		const uint32 span_raw = (inBodyIndexSpan > 0u) ? inBodyIndexSpan : inContext->mPhysicsSystem->GetNumActiveBodies(EBodyType::RigidBody);
		const uint32 max_body_span = max<uint32>(256u, span_raw);
		mSpatialBucketMul = uint32((256ull << 24) / uint64(max_body_span));

		// PlayForge v7-39: Maintain per-body packed static support normal buffers for directional pinch stabilization
		const uint32 support_span = max<uint32>(span_raw, 1u);
		if (mSupportNormalCurr.size() < support_span)
			mSupportNormalCurr.resize(support_span, 0u);
		if (mSupportNormalPrev.size() < support_span)
			mSupportNormalPrev.resize(support_span, 0u);
		memset(mSupportNormalCurr.data(), 0, support_span * sizeof(uint32));
		mSupportNormalSpan = support_span;
		mStepMinInvMassBits.store(0x7F7FFFFFu, memory_order_relaxed);
		mStepMaxInvMassBits.store(0u, memory_order_relaxed);
	}

	// PlayForge v7-3: Start in-place immediately on step 1 when no contact listener is attached (avoids allocating mCache[1] on small/medium scenes)
	if (!mCache1Initialized && mInPlaceStepCounter == 1u && mCacheWriteIdx == 0
		&& mContactListener == nullptr && (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 1) != 0)
		mInPlaceCacheActive = true;

	// PlayForge v7-3 / v7-18 / v7-32: Dynamically size per-step ContactConstraint buffer to active workload
	// On mega-scenes (> 4096 active bodies), cap step-1 blind estimate to active_rb*2+4096 (saves ~40k ghost slots / ~28 MB on 21k-body scenes).
	JPH_ASSERT(mConstraints == nullptr);
	const uint32 active_rb = inContext->mPhysicsSystem->GetNumActiveBodies(EBodyType::RigidBody);
	const uint32 init_est = (active_rb > 4096u) ? (active_rb * 2u + 4096u) : (active_rb * 4u + 1024u);
	// PlayForge v7-24 / v7-32: Use 1.25x + 2048 headroom (and zero redundant floor_cap) above 16k contacts
	const uint32 floor_cap = (mPrevStepConstraints > 16384u) ? 0u : max<uint32>(2048u, init_est);
	const uint32 prev_cap = (mPrevStepConstraints > 0u)
		? ((mPrevStepConstraints > 16384u) ? (mPrevStepConstraints + (mPrevStepConstraints >> 2) + 2048u) : (mPrevStepConstraints * 2u + 1024u))
		: init_est;
	mStepMaxConstraints = min<uint32>(mMaxConstraints, max<uint32>(floor_cap, prev_cap));
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	// PlayForge v7-34 (P0-6): Guarantee mStepMaxConstraints can never exceed primary + overflow chunk array capacity
	constexpr uint32 cMaxOverflowSlots = min<uint32>(cMaxFullOverflowChunks * cFullOverflowChunkSize, cMaxInlineOverflowChunks * cInlineOverflowChunkSize);
	if (mStepMaxConstraints > cMaxOverflowSlots)
		mStepMaxConstraints = cMaxOverflowSlots;
#endif

	// PlayForge v7-41: Reset and size Sparse Split-Impulse buffer when Stage 10B is enabled
	mNumSplitPoints.store(0u, memory_order_relaxed);
	mHasSplitPseudoVel = false;
	if ((g_playforge_stage10_flags.load(memory_order_relaxed) & 4) != 0)
	{
		const uint32 want_split = min<uint32>(max<uint32>(mStepMaxConstraints, 4096u), 262144u);
		if (mSplitPoints.size() < want_split)
			mSplitPoints.resize(want_split);
		mSplitPointsCap = uint32(mSplitPoints.size());
	}
	else
	{
		mSplitPointsCap = 0u;
	}

	// PlayForge v7-32: Pre-size empty active ManifoldCache once on step 1 for large scenes (prevents mid-step full & mCache[1] swap)
	{
		ManifoldCache &cur_cache = mCache[mCacheWriteIdx];
		if (cur_cache.GetNumUsedBytes() == 0u && mStepMaxConstraints > 4096u)
		{
			const uint64 want_bytes = uint64(mStepMaxConstraints) * 320ull;
			if (want_bytes > uint64(cur_cache.GetMaxBytes()))
				cur_cache.EnsureCapacity(uint32(min<uint64>(want_bytes, uint64(cur_cache.GetMaxCapacityBytes()))));
			const uint32 want_buckets = mStepMaxConstraints * 2u;
			if (want_buckets > cur_cache.GetNumBodyPairBuckets())
				cur_cache.Prepare(want_buckets, want_buckets);
		}
	}

	// PlayForge v7-30: Rotate double-buffered persistent contact list for zero-BroadPhase / zero-hash pose-static replay
	{
		const bool prev_rec = mRecordPersistentContacts;
		const bool had_multi = mCurrStepHasMultiManifold.exchange(false, memory_order_relaxed);
		mPrevPersistentContacts.swap(mCurrPersistentContacts);
		if (prev_rec && mInPlaceCacheActive && !had_multi && mContactListener == nullptr && !inHasCCDBodies
			&& mPrevStepConstraints <= uint32(mPrevPersistentContacts.size()))
		{
			mPrevPersistentValid = true;
			mPrevPersistentCount = mPrevStepConstraints;
		}
		else
		{
			mPrevPersistentValid = false;
			mPrevPersistentCount = 0u;
		}

		mRecordPersistentContacts = mInPlaceCacheActive && mContactListener == nullptr && !inHasCCDBodies && active_rb >= 512u;
		if (mRecordPersistentContacts && mCurrPersistentContacts.size() < mStepMaxConstraints)
		{
			const uint32 next_pc = min<uint32>(mMaxConstraints, (mStepMaxConstraints + 4095u) & ~4095u);
			mCurrPersistentContacts.resize(next_pc);
		}
	}
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	// PlayForge v7-30 / v7-32: Manage persistent 256B pose-static CachedIsoGeom pool
	// Trigger resize only on actual demand (mPrevStepConstraints + 512) and grow in 1.25x + 4096-quantized steps
	// to prevent per-frame tiny reallocs from churning Android scudo Secondary Cache (+150 MB VmHWM spike!).
	if (mInPlaceCacheActive && mContactListener == nullptr && !inHasCCDBodies && mPrevStepConstraints > 0u
		&& mCombineFrictionMode != ECombineMode::Custom && mCombineRestitutionMode != ECombineMode::Custom)
	{
		const uint32 need_geom = min<uint32>(mMaxConstraints, max<uint32>(2048u, mPrevStepConstraints + 512u));
		const bool need_reset = (mCachedIsoGeomGen == 0u)
			|| (mCachedIsoGeomDeltaTime != inContext->mStepDeltaTime)
			|| (mCachedIsoGeomMeshFlag != mPrevStepHasMeshContact)
			|| (mCachedIsoGeoms.size() < need_geom)
			|| (mCachedIsoGeomCap > 0u && mCachedIsoGeomCount.load(memory_order_relaxed) >= (mCachedIsoGeomCap * 7u) / 8u);
		if (need_reset)
		{
			if (mCachedIsoGeoms.size() < need_geom)
			{
				const uint64 old_bytes = uint64(mCachedIsoGeoms.capacity()) * sizeof(CachedIsoGeom);
				const uint32 raw_cap = max<uint32>(mPrevStepConstraints + (mPrevStepConstraints >> 3) + 2048u, 4096u);
				const uint32 next_cap = min<uint32>(mMaxConstraints, (raw_cap + 4095u) & ~4095u);
				Array<CachedIsoGeom>().swap(mCachedIsoGeoms);
				if (old_bytes >= 2ull * 1024ull * 1024ull)
					sPlayForgePurgeAndroidAllocator();
				mCachedIsoGeoms.resize(next_cap);
				mCachedIsoGeomCap = uint32(mCachedIsoGeoms.size());
			}
			InvalidateCachedIsoGeoms();
			mCachedIsoGeomDeltaTime = inContext->mStepDeltaTime;
			mCachedIsoGeomMeshFlag = mPrevStepHasMeshContact;
		}
	}
	else if (mCachedIsoGeomCount.load(memory_order_relaxed) != 0u)
	{
		InvalidateCachedIsoGeoms();
	}
	// PlayForge v7-23 / v7-32 / v7-33: Zero-double-allocation split pools for BOTH full 960B ContactConstraint and inline 208B CompactIsoGeomPayload
	uint32 full_cap = 0u;
	if (mPrevStepFullConstraints > 0u)
		full_cap = max<uint32>(1024u, mPrevStepFullConstraints * 2u + 512u);
	else
		full_cap = 1024u; // ~0.96 MB upfront (saves 6.9 MB Step-1 TempAllocator peak on 21K-body scenes; lock-free overflow chunks handle any Step-1 full contacts)
	mFullConstraintsCap = min<uint32>(mStepMaxConstraints, full_cap);
	mNumFullConstraints.store(0u, memory_order_relaxed);

	// PlayForge v7-32 / v7-33: Fast-decay inline peak-hold once CachedIsoGeom actively absorbs cached contacts
	const bool cached_iso_active = (mCachedIsoGeomCap > 0u && mCachedIsoGeomCount.load(memory_order_relaxed) > 0u);
	const uint32 inline_decay_frames = cached_iso_active ? 4u : 60u;
	if (mPrevStepInlineIsoGeoms >= mInlineIsoGeomsPeakHold)
	{
		mInlineIsoGeomsPeakHold = mPrevStepInlineIsoGeoms;
		mInlineIsoGeomsLowFrames = 0u;
	}
	else if (mPrevStepInlineIsoGeoms <= (mInlineIsoGeomsPeakHold >> 2))
	{
		if (++mInlineIsoGeomsLowFrames >= inline_decay_frames)
		{
			mInlineIsoGeomsPeakHold = cached_iso_active
				? max<uint32>(mPrevStepInlineIsoGeoms * 2u, 2048u)
				: max<uint32>(mPrevStepInlineIsoGeoms, mInlineIsoGeomsPeakHold >> 1);
			mInlineIsoGeomsLowFrames = 0u;
		}
	}
	else
	{
		mInlineIsoGeomsLowFrames = 0u;
	}
	const uint32 eff_inline = max<uint32>(mPrevStepInlineIsoGeoms, mInlineIsoGeomsPeakHold);
	uint32 inline_cap = 0u;
	if (eff_inline > 0u)
		inline_cap = (eff_inline > 16384u)
			? (eff_inline + (eff_inline >> 3) + 2048u)
			: max<uint32>(2048u, eff_inline * 2u + 1024u);
	else if (mPrevStepConstraints > 0u)
		inline_cap = 2048u; // Previous step was 100% CachedIsoGeom -> only ~0.4 MB reserve
	else
		inline_cap = max<uint32>(2048u, min<uint32>(mStepMaxConstraints, active_rb >> 1)); // Step 1 modest reserve; lock-free overflow handles initial impact without inflating TempAllocator
	mInlineIsoGeomsCap = min<uint32>(mStepMaxConstraints, inline_cap);
	mNumInlineIsoGeoms.store(0u, memory_order_relaxed);

	mConstraints = (ContactConstraint *)inContext->mTempAllocator->Allocate(mFullConstraintsCap * sizeof(ContactConstraint));
	mCompactIso = (CompactIsoContact *)inContext->mTempAllocator->Allocate(mStepMaxConstraints * sizeof(CompactIsoContact));
	mInlineIsoGeoms = (CompactIsoGeomPayload *)inContext->mTempAllocator->Allocate(mInlineIsoGeomsCap * sizeof(CompactIsoGeomPayload));
	mFullSlot = (uint32 *)inContext->mTempAllocator->Allocate(mStepMaxConstraints * sizeof(uint32));
#else
	mConstraints = (ContactConstraint *)inContext->mTempAllocator->Allocate(mStepMaxConstraints * sizeof(ContactConstraint));
#endif
	mTotalContactPoints.store(0, memory_order_relaxed);
	mSolverHeaderCount.store(0, memory_order_relaxed);
	mSolverPointCount.store(0, memory_order_relaxed);
	mSolverIsoPointCount.store(0, memory_order_relaxed);
	mSolverPosPointCount.store(0, memory_order_relaxed);
	mSolverHeaderCap = 0;
	mSolverPointCap = 0;
	mSolverIsoPointCap = 0;
	mSolverPosPointCap = 0;
	mSolverBodyCount = 0;
	mUseSolverBodies = false;
	mGravityPrepArmed = false;
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	mSimdDescCount.store(0, memory_order_relaxed);
	mSimdIsoBatchCount.store(0, memory_order_relaxed);
	mSimdIsoPointCount.store(0, memory_order_relaxed);
	mSimdGenBatchCount.store(0, memory_order_relaxed);
	mSimdGenPointCount.store(0, memory_order_relaxed);
	mSimdRemCount.store(0, memory_order_relaxed);
	mSimdDescCap = 0;
	mSimdIsoBatchCap = 0;
	mSimdIsoPointCap = 0;
	mSimdGenBatchCap = 0;
	mSimdGenPointCap = 0;
	mSimdRemCap = 0;
#endif
}

void ContactConstraintManager::ReleaseSolverBuffers()
{
	mPrevStepVelGenPts = 0;
	mPrevStepVelIsoPts = 0;
	mPrevStepPosPts = 0;
	mPrevStepVelGenOvf = false;
	mPrevStepVelIsoOvf = false;
	mPrevStepPosOvf = false;
	mPrevStepSimdGenBatches = 0;
	mPrevStepSimdIsoBatches = 0;
	mSolverHeaders = Array<SolverVelHeader>();
	mSolverPosHeaders = Array<SolverPosHeader>();
	mSolverVelPoints = Array<SolverVelPoint>();
	mSolverVelPointsIso = Array<SolverVelPointIso>();
	mSolverPosPoints = Array<SolverPosPoint>();
	mSolverBodies = Array<SolverBodyVel>();
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	mSimdBatchDescs = Array<PlayForgeSimdBatchDesc>();
	mSimdIsoBatches = Array<PlayForgeSimdBatchIso>();
	mSimdIsoPoints = Array<PlayForgeSimdPointIso>();
	mSimdGenBatches = Array<PlayForgeSimdBatchGen>();
	mSimdGenPoints = Array<PlayForgeSimdPointGen>();
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
	mSimdIsoPointsFp32 = Array<PlayForgeSimdPointIsoFp32>();
	mSimdGenPointsFp32 = Array<PlayForgeSimdPointGenFp32>();
	mSimdUseFp32 = false;
#endif
	mSimdRemIndices = Array<uint32>();
#endif
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	mCachedIsoGeoms = Array<CachedIsoGeom>();
	mCachedIsoGeomCap = 0u;
	InvalidateCachedIsoGeoms();
#endif
	mPrevPersistentContacts = Array<PersistentContactEntry>();
	mCurrPersistentContacts = Array<PersistentContactEntry>();
	InvalidatePersistentContacts();
}

template <typename T>
static void sEnsureSolverBufCap(Array<T> &ioArr, uint32 inNeed, uint32 inMinCap)
{
	if (inNeed == 0)
		return;
	if (ioArr.size() < inNeed)
	{
		const uint64 old_bytes = uint64(ioArr.capacity()) * sizeof(T);
		// PlayForge v7-33: Gentle 1.125x headroom on large buffers (>8192) and immediate scudo purge on Android
		const uint32 pad = (inNeed > 8192u) ? ((inNeed >> 3) + 256u) : ((inNeed >> 2) + 64u);
		const uint32 next_cap = max<uint32>(inNeed + pad, inMinCap);
		Array<T>().swap(ioArr);
		if (old_bytes >= 2ull * 1024ull * 1024ull)
			sPlayForgePurgeAndroidAllocator();
		ioArr.resize(next_cap);
	}
}

void ContactConstraintManager::FinalizeSolverBufferArrays(
	uint32 inN, uint32 inTotalPts, int inStage8Flags,
	uint32 inPrevGenPts, uint32 inPrevIsoPts, bool inPrevGenOvf, bool inPrevIsoOvf,
	uint32 inPrevSimdGen, uint32 inPrevSimdIso,
	uint32 inNumIsoBodies, uint32 inNumGenBodies,
	bool inAnyPosOvr, bool inAnyStepOvr, bool inAnyDofLock)
{
	const uint32 max_batches = (inN / 4u) + 16u;
	const uint32 need_hdrs = inN + max_batches;
	const uint32 need_pos_pts = inTotalPts + max_batches * 2u;
	const bool want_iso = (inStage8Flags & 2) != 0;

	if (mUseSolverBodies)
	{
		mAnyStepOverride = inAnyStepOvr;
		mAnyTransDofLock = inAnyDofLock;
		mSkipPosPack = !inAnyPosOvr && !HasMeshContact() && ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0);
	}

	sEnsureSolverBufCap(mSolverHeaders, need_hdrs, 256u);
	sEnsureSolverBufCap(mSolverPosHeaders, need_hdrs, 256u);
	// PlayForge v7-24 / v7-50: Tighten unused scalar remainder & skipped pos-point initial reserve from 1/4 -> 1/16 (~14.5 MB saved on #90; auto-grows on overflow)
	uint32 need_pos_pts_alloc = need_pos_pts;
	if (mSkipPosPack && (inStage8Flags & 8) != 0 && inN >= 8u)
	{
		const uint32 base_pos_budget = max<uint32>(need_pos_pts / 16u, 1024u);
		const uint32 demanded_pos = mPrevStepPosPts + (mPrevStepPosPts >> 2) + 256u;
		need_pos_pts_alloc = mPrevStepPosOvf
			? min<uint32>(need_pos_pts, max<uint32>(demanded_pos, need_pos_pts))
			: min<uint32>(need_pos_pts, max<uint32>(demanded_pos, base_pos_budget));
	}
	sEnsureSolverBufCap(mSolverPosPoints, need_pos_pts_alloc, 1024u);

	bool simd_active = false;
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	// Stage 8B / Stage 9D / P3: Prepare persistent 8-wide AVX2 / 4-wide ARM64 NEON AoSoA batch buffers.
	if (mUseSolverBodies && (inStage8Flags & 8) != 0 && inN >= cPlayForgeSimdWidth)
	{
		simd_active = true;
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
		mSimdUseFp32 = ((g_playforge_stage11_flags.load(memory_order_relaxed) & 8) == 0) || !PlayForgeCpuHasAvx2();
#else
		mSimdUseFp32 = ((g_playforge_stage11_flags.load(memory_order_relaxed) & 8) == 0);
#endif
#endif
		const uint32 full_batches = inN / cPlayForgeSimdWidth;
		const uint32 partial_headroom = min<uint32>(inN / 2u, 2048u) + 16u;
		const uint32 max_simd_batches = full_batches + partial_headroom + 1u;
		const uint32 need_descs = max_simd_batches + 1u;
		const uint32 need_rem = inN;

		sEnsureSolverBufCap(mSimdBatchDescs, need_descs, 64u);
		sEnsureSolverBufCap(mSimdRemIndices, need_rem, 256u);

		const bool need_iso_simd = want_iso && (inNumIsoBodies > 0 || inPrevSimdIso > 0);
		if (need_iso_simd)
		{
			const uint32 est_iso_pts = (inTotalPts / cPlayForgeSimdWidth) + partial_headroom * 2u + 256u;
			const uint32 prev_iso_pts = (inPrevSimdIso > 0u) ? (inPrevSimdIso + (inPrevSimdIso >> 3) + 256u) : est_iso_pts;
			const uint32 need_iso_pts = min<uint32>(max<uint32>(est_iso_pts, prev_iso_pts), max_simd_batches * MaxContactPoints);
			sEnsureSolverBufCap(mSimdIsoBatches, max_simd_batches, 64u);
			mSimdIsoBatchCap = uint32(mSimdIsoBatches.size());
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
			if (mSimdUseFp32)
			{
				sEnsureSolverBufCap(mSimdIsoPointsFp32, need_iso_pts, 256u);
				mSimdIsoPointCap = uint32(mSimdIsoPointsFp32.size());
			}
			else
#endif
			{
				sEnsureSolverBufCap(mSimdIsoPoints, need_iso_pts, 256u);
				mSimdIsoPointCap = uint32(mSimdIsoPoints.size());
			}
		}

		const bool need_gen_simd = (!want_iso) || (inNumGenBodies > 0) || (inPrevSimdGen > 0);
		if (need_gen_simd)
		{
			const uint32 need_gen_pts = min<uint32>(inTotalPts + MaxContactPoints, max_simd_batches * MaxContactPoints);
			sEnsureSolverBufCap(mSimdGenBatches, max_simd_batches, 64u);
			mSimdGenBatchCap = uint32(mSimdGenBatches.size());
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
			if (mSimdUseFp32)
			{
				sEnsureSolverBufCap(mSimdGenPointsFp32, need_gen_pts, 256u);
				mSimdGenPointCap = uint32(mSimdGenPointsFp32.size());
			}
			else
#endif
			{
				sEnsureSolverBufCap(mSimdGenPoints, need_gen_pts, 256u);
				mSimdGenPointCap = uint32(mSimdGenPoints.size());
			}
		}

		mSimdDescCap = uint32(mSimdBatchDescs.size());
		mSimdRemCap = uint32(mSimdRemIndices.size());

		mSimdDescCount.store(0, memory_order_relaxed);
		mSimdIsoBatchCount.store(0, memory_order_relaxed);
		mSimdIsoPointCount.store(0, memory_order_relaxed);
		mSimdGenBatchCount.store(0, memory_order_relaxed);
		mSimdGenPointCount.store(0, memory_order_relaxed);
		mSimdRemCount.store(0, memory_order_relaxed);
	}
#else
	(void)inPrevSimdGen;
	(void)inPrevSimdIso;
#endif

	uint32 need_vel_gen_pts = 0;
	uint32 need_vel_iso_pts = 0;
	if (!mUseSolverBodies || !want_iso)
	{
		need_vel_gen_pts = need_pos_pts;
		need_vel_iso_pts = 0;
	}
	else if (simd_active)
	{
		const uint32 base_rem_budget = max<uint32>(need_pos_pts / 16u, 512u);
		const uint32 demanded_gen = inPrevGenPts + (inPrevGenPts >> 2) + 256u;
		need_vel_gen_pts = inPrevGenOvf ? min<uint32>(need_pos_pts, max<uint32>(demanded_gen, need_pos_pts / 2u)) : min<uint32>(need_pos_pts, max<uint32>(demanded_gen, base_rem_budget));
		if (inNumIsoBodies > 0 || inPrevIsoPts > 0)
		{
			const uint32 demanded_iso = inPrevIsoPts + (inPrevIsoPts >> 2) + 256u;
			need_vel_iso_pts = inPrevIsoOvf ? min<uint32>(need_pos_pts, max<uint32>(demanded_iso, need_pos_pts)) : min<uint32>(need_pos_pts, max<uint32>(demanded_iso, base_rem_budget));
		}
	}
	else
	{
		if (inNumIsoBodies > 0 && inNumGenBodies == 0)
		{
			need_vel_iso_pts = need_pos_pts;
			need_vel_gen_pts = inPrevGenOvf ? need_pos_pts : min<uint32>(need_pos_pts, max<uint32>(inPrevGenPts + 256u, need_pos_pts / 8u));
		}
		else if (inNumGenBodies > 0 && inNumIsoBodies == 0)
		{
			need_vel_gen_pts = need_pos_pts;
			need_vel_iso_pts = 0;
		}
		else
		{
			need_vel_gen_pts = need_pos_pts;
			need_vel_iso_pts = need_pos_pts;
		}
	}

	sEnsureSolverBufCap(mSolverVelPoints, need_vel_gen_pts, 512u);
	sEnsureSolverBufCap(mSolverVelPointsIso, need_vel_iso_pts, 512u);

	mSolverHeaderCap = uint32(mSolverHeaders.size());
	mSolverPointCap = (need_vel_gen_pts > 0) ? uint32(mSolverVelPoints.size()) : 0u;
	mSolverIsoPointCap = (need_vel_iso_pts > 0) ? uint32(mSolverVelPointsIso.size()) : 0u;
	mSolverPosPointCap = uint32(mSolverPosPoints.size());
	mSolverHeaderCount.store(0, memory_order_relaxed);
	mSolverPointCount.store(0, memory_order_relaxed);
	mSolverIsoPointCount.store(0, memory_order_relaxed);
	mSolverPosPointCount.store(0, memory_order_relaxed);
}

void ContactConstraintManager::BeginGravitySolverBodyPrep(uint32 inNumActiveAtStepStart)
{
	mGravityPrepArmed = false;
	mGravityPrepCount = 0u;
	if (inNumActiveAtStepStart < 64u)
		return;
	if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 16) == 0)
		return;
	const int stage8_flags = g_playforge_stage8_flags.load(std::memory_order_relaxed);
	if ((stage8_flags & 1) == 0)
		return;
	sEnsureSolverBufCap(mSolverBodies, inNumActiveAtStepStart + 1u, 256u);
	mGravityPrepWantIso = (stage8_flags & 2) != 0;
	mGravityPrepCount = inNumActiveAtStepStart;
	mGravityPrepIsoCount.store(0u, memory_order_relaxed);
	mGravityPrepGenCount.store(0u, memory_order_relaxed);
	mGravityPrepFlags.store(0u, memory_order_relaxed);
	mGravityPrepArmed = true;
}

void ContactConstraintManager::RecordPrevSolverBufferUsage()
{
	if (mSolverHeaderCap == 0)
		return;
	const uint32 gen_pts = mSolverPointCount.load(memory_order_relaxed);
	const uint32 iso_pts = mSolverIsoPointCount.load(memory_order_relaxed);
	const uint32 pos_pts = mSolverPosPointCount.load(memory_order_relaxed);
	mPrevStepVelGenPts = gen_pts;
	mPrevStepVelIsoPts = iso_pts;
	mPrevStepPosPts = pos_pts;
	mPrevStepVelGenOvf = (mSolverPointCap > 0 && gen_pts > mSolverPointCap);
	mPrevStepVelIsoOvf = (mSolverIsoPointCap > 0 && iso_pts > mSolverIsoPointCap);
	mPrevStepPosOvf = (mSolverPosPointCap > 0 && pos_pts > mSolverPosPointCap);
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	mPrevStepSimdGenBatches = mSimdGenBatchCount.load(memory_order_relaxed);
	mPrevStepSimdIsoBatches = mSimdIsoBatchCount.load(memory_order_relaxed);
#else
	mPrevStepSimdGenBatches = 0;
	mPrevStepSimdIsoBatches = 0;
#endif
}

void ContactConstraintManager::PrepareSolverBuffer(const BodyManager &inBodyManager, bool inAllowSolverBodies, uint inMaxConcurrency)
{
	mCoopSolverPrepArmed = false;

	// PlayForge v7-50: Read persistent previous-step watermarks captured BEFORE FinishConstraintBuffer/RecycleConstraintBuffer
	// zeroed mSolver*Count and mSolver*Cap (fixes perpetual 704-pt overflow on multi-island scenes like #36..#39 & #24!).
	const uint32 prev_vel_gen_pts = mPrevStepVelGenPts;
	const uint32 prev_vel_iso_pts = mPrevStepVelIsoPts;
	const bool prev_vel_gen_overflow = mPrevStepVelGenOvf;
	const bool prev_vel_iso_overflow = mPrevStepVelIsoOvf;
	const uint32 prev_simd_gen_batches = mPrevStepSimdGenBatches;
	const uint32 prev_simd_iso_batches = mPrevStepSimdIsoBatches;

	mUseSolverBodies = false;
	mSkipPosPack = false;
	mSolverBodyCount = 0;
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	mSimdDescCap = 0;
	mSimdIsoBatchCap = 0;
	mSimdIsoPointCap = 0;
	mSimdGenBatchCap = 0;
	mSimdGenPointCap = 0;
	mSimdRemCap = 0;
#endif

	if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 16) == 0)
	{
		mSolverHeaderCap = 0;
		mSolverPointCap = 0;
		mSolverIsoPointCap = 0;
		mSolverPosPointCap = 0;
		return;
	}

	const uint32 n = GetNumConstraints();
	if (n == 0)
	{
		mSolverHeaderCap = 0;
		mSolverPointCap = 0;
		mSolverIsoPointCap = 0;
		mSolverPosPointCap = 0;
		mSolverPointCount.store(0, memory_order_relaxed);
		mSolverIsoPointCount.store(0, memory_order_relaxed);
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
		mSimdIsoBatchCount.store(0, memory_order_relaxed);
		mSimdGenBatchCount.store(0, memory_order_relaxed);
#endif
		// Release persistent solver arrays after 30 idle frames (0.5s) so scene unload / sleep returns RAM to OS
		if (++mIdleShrinkFrames == 30u)
			ReleaseSolverBuffers();
		return;
	}
	mIdleShrinkFrames = 0;

	// PlayForge: Skip scalar packed-buffer copy overhead on joint-heavy scenes (where SolverBodyVel & SIMD AoSoA are
	// disabled) or very small contact counts (< 32) — in-place Jolt solver avoids pack/unpack overhead and extra RAM.
	if (!inAllowSolverBodies || n < 32u)
	{
		mSolverHeaderCap = 0;
		mSolverPointCap = 0;
		mSolverIsoPointCap = 0;
		mSolverPosPointCap = 0;
		return;
	}

	uint32 total_pts = mTotalContactPoints.load(memory_order_relaxed);
	if (total_pts < n)
		total_pts = n * MaxContactPoints;

	const int stage8_flags = g_playforge_stage8_flags.load(std::memory_order_relaxed);
	const bool want_iso = (stage8_flags & 2) != 0;

	// Stage 8A-1: Populate cache-line isolated 64B SolverBodyVel table FIRST so we know exact iso vs gen body counts
	// before sizing any velocity point or SIMD AoSoA buffers (prevents committing unused 1,376B/688B Gen buffers on Iso scenes).
	uint32 num_iso_bodies = 0;
	uint32 num_gen_bodies = 0;
	bool any_pos_override = false;
	bool any_step_override = false;
	bool any_trans_dof_lock = false;
	mAnyStepOverride = true;
	mAnyTransDofLock = true;
	if (inAllowSolverBodies && (stage8_flags & 1) != 0)
	{
		const uint32 num_active = inBodyManager.GetNumActiveBodies(EBodyType::RigidBody);
		// PlayForge v6: On very sparse free-fall scenes (e.g. #41 early frames: 3200 active bodies, < 64 contacts),
		// copying all 3200 MotionProperties into SolverBodyVel costs more than solving < 64 contacts in-place.
		if (num_active > 0 && !(n < 64u && num_active >= 512u))
		{
			// +1 trailing read-only zeroed slot for static bodies in Stage 8B/9D SIMD batches
			const uint32 need_bodies = num_active + 1u;
			const bool reuse_grav = mGravityPrepArmed && (num_active >= mGravityPrepCount) && (mSolverBodies.size() >= need_bodies)
				&& (mGravityPrepWantIso == want_iso);
			mGravityPrepArmed = false;
			if (!reuse_grav)
				sEnsureSolverBufCap(mSolverBodies, need_bodies, 256u);

			SolverBodyVel *sb_out = mSolverBodies.data();
			// Read-only zeroed static dummy slot (never written back by scatter)
			sb_out[num_active].mLinearVelocity = Vec3::sZero();
			sb_out[num_active].mAngularVelocity = Vec3::sZero();
			sb_out[num_active].mIsoInvI = 0.0f;
			sb_out[num_active].mMaxInvI = 0.0f;
			sb_out[num_active].mLastActiveStamp = 0u;
			sb_out[num_active].mHasContact = 0u;

			mSolverBodyCount = num_active;
			mUseSolverBodies = true;

			if (reuse_grav)
			{
				// PlayForge v7-30: [0 .. mGravityPrepCount) already L1-populated inside JobApplyGravity!
				// Only fill newly activated tail [mGravityPrepCount .. num_active) (0 bodies in 99.9% of ticks!).
				num_iso_bodies = mGravityPrepIsoCount.load(memory_order_relaxed);
				num_gen_bodies = mGravityPrepGenCount.load(memory_order_relaxed);
				uint8 all_flags = mGravityPrepFlags.load(memory_order_relaxed);
				if (num_active > mGravityPrepCount)
				{
					const BodyID *active_ids = inBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody);
					const Body *const *all_bodies = inBodyManager.GetBodies().data();
					for (uint32 i = mGravityPrepCount; i < num_active; ++i)
					{
						const Body *b = all_bodies[active_ids[i].GetIndex()];
						FillGravitySolverBody(i, *b, b->GetMotionPropertiesUnchecked(), num_iso_bodies, num_gen_bodies, all_flags);
					}
				}
				any_pos_override = (all_flags & 1u) != 0u;
				any_step_override = (all_flags & 2u) != 0u;
				any_trans_dof_lock = (all_flags & 4u) != 0u;
			}
			else
			{
				// PlayForge v7-26: For large active body counts (>= 512) with multiple worker threads, defer the
				// 2*num_active random Body*/MotionProperties* gather loop to cooperative parallel Phase 0 at the start
				// of JobSolveVelocityConstraints (eliminates ~0.45ms single-threaded JobFinalizeIslands stall on #90!).
				if (inMaxConcurrency > 1u && num_active >= 512u)
				{
					mCoopSolverPrepNumActive = num_active;
					mCoopSolverPrepN = n;
					mCoopSolverPrepTotalPts = total_pts;
					mCoopSolverPrepPrevGenPts = prev_vel_gen_pts;
					mCoopSolverPrepPrevIsoPts = prev_vel_iso_pts;
					mCoopSolverPrepPrevGenOvf = prev_vel_gen_overflow;
					mCoopSolverPrepPrevIsoOvf = prev_vel_iso_overflow;
					mCoopSolverPrepPrevSimdGen = prev_simd_gen_batches;
					mCoopSolverPrepPrevSimdIso = prev_simd_iso_batches;
					mCoopSolverPrepStage8Flags = stage8_flags;
					mCoopSolverPrepSlices = Clamp(num_active / 256u, 1u, cCoopSolverPrepMaxSlices);
					mCoopSolverPrepNext.store(0u, memory_order_relaxed);
					mCoopSolverPrepDone.store(0u, memory_order_relaxed);
					mCoopSolverPrepReady.store(0u, memory_order_relaxed);
					mCoopSolverPrepArmed = true;
					return;
				}

				const BodyID *active_ids = inBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody);
				const Body *const *all_bodies = inBodyManager.GetBodies().data();
				for (uint32 i = 0; i < num_active; ++i)
				{
					if (i + 8u < num_active)
						PlayForgePrefetch(all_bodies[active_ids[i + 8u].GetIndex()]);
					if (i + 4u < num_active)
						PlayForgePrefetch(all_bodies[active_ids[i + 4u].GetIndex()]->GetMotionPropertiesUnchecked());
					const Body *b = all_bodies[active_ids[i].GetIndex()];
					const MotionProperties *mp = b->GetMotionPropertiesUnchecked();
					sb_out[i].mLinearVelocity = mp->mLinearVelocity;
					sb_out[i].mAngularVelocity = mp->mAngularVelocity;
					const uint8 pos_ovr = mp->GetNumPositionStepsOverride();
					if (pos_ovr != 0u)
					{
						any_pos_override = true;
						any_step_override = true;
					}
					if (mp->GetNumVelocityStepsOverride() != 0u)
						any_step_override = true;
					const uint8 allowed_dofs = uint8(mp->GetAllowedDOFs());
					if ((allowed_dofs & 0x07u) != 0x07u)
						any_trans_dof_lock = true;
					float iso_inv_i = 0.0f;
					float max_inv_i = 0.0f;
					if (b->IsDynamic())
					{
						const Vec3 diag = mp->GetInverseInertiaDiagonal();
						const float ix = diag.GetX();
						const float iy = diag.GetY();
						const float iz = diag.GetZ();
						max_inv_i = max(ix, max(iy, iz));
						if (want_iso && (allowed_dofs & 0x38u) == 0x38u)
						{
							const float tol = 1.0e-5f * ix;
							if (ix > 0.0f && fabsf(ix - iy) <= tol && fabsf(ix - iz) <= tol)
								iso_inv_i = ix;
						}
					}
					sb_out[i].mIsoInvI = iso_inv_i;
					sb_out[i].mMaxInvI = max_inv_i;
					sb_out[i].mLastActiveStamp = 0u;
					sb_out[i].mNeedFp32 = (b->GetWorldSpaceBounds().GetExtent().ReduceMax() > 16.0f) ? 1u : 0u;
					sb_out[i].mHasContact = 0u;
					if (iso_inv_i > 0.0f)
						++num_iso_bodies;
					else
						++num_gen_bodies;
				}
			}
		}
	}

	FinalizeSolverBufferArrays(n, total_pts, stage8_flags,
		prev_vel_gen_pts, prev_vel_iso_pts, prev_vel_gen_overflow, prev_vel_iso_overflow,
		prev_simd_gen_batches, prev_simd_iso_batches,
		num_iso_bodies, num_gen_bodies, any_pos_override, any_step_override, any_trans_dof_lock);
}

void ContactConstraintManager::RunCoopPrepareSolverBuffer(const BodyManager &inBodyManager)
{
	if (!mCoopSolverPrepArmed)
		return;
	if (mCoopSolverPrepReady.load(memory_order_acquire) != 0u)
		return;

	const uint32 num_slices = mCoopSolverPrepSlices;
	const uint32 num_active = mCoopSolverPrepNumActive;
	const bool want_iso = (mCoopSolverPrepStage8Flags & 2) != 0;
	const BodyID *active_ids = inBodyManager.GetActiveBodiesUnsafe(EBodyType::RigidBody);
	const Body *const *all_bodies = inBodyManager.GetBodies().data();
	SolverBodyVel *sb_out = mSolverBodies.data();

	for (;;)
	{
		const uint32 s = mCoopSolverPrepNext.fetch_add(1u, memory_order_relaxed);
		if (s >= num_slices)
			break;

		const uint32 begin = uint32((uint64(s) * uint64(num_active)) / uint64(num_slices));
		const uint32 end = uint32((uint64(s + 1u) * uint64(num_active)) / uint64(num_slices));
		uint32 loc_iso = 0u;
		uint32 loc_gen = 0u;
		uint8 loc_flags = 0u;

		for (uint32 i = begin; i < end; ++i)
		{
			if (i + 8u < end)
				PlayForgePrefetch(all_bodies[active_ids[i + 8u].GetIndex()]);
			if (i + 4u < end)
				PlayForgePrefetch(all_bodies[active_ids[i + 4u].GetIndex()]->GetMotionPropertiesUnchecked());
			const Body *b = all_bodies[active_ids[i].GetIndex()];
			const MotionProperties *mp = b->GetMotionPropertiesUnchecked();
			sb_out[i].mLinearVelocity = mp->mLinearVelocity;
			sb_out[i].mAngularVelocity = mp->mAngularVelocity;
			if (mp->GetNumPositionStepsOverride() != 0u)
				loc_flags |= 3u;
			if (mp->GetNumVelocityStepsOverride() != 0u)
				loc_flags |= 2u;
			const uint8 allowed_dofs = uint8(mp->GetAllowedDOFs());
			if ((allowed_dofs & 0x07u) != 0x07u)
				loc_flags |= 4u;
			float iso_inv_i = 0.0f;
			float max_inv_i = 0.0f;
			if (b->IsDynamic())
			{
				const Vec3 diag = mp->GetInverseInertiaDiagonal();
				const float ix = diag.GetX();
				const float iy = diag.GetY();
				const float iz = diag.GetZ();
				max_inv_i = max(ix, max(iy, iz));
				if (want_iso && (allowed_dofs & 0x38u) == 0x38u)
				{
					const float tol = 1.0e-5f * ix;
					if (ix > 0.0f && fabsf(ix - iy) <= tol && fabsf(ix - iz) <= tol)
						iso_inv_i = ix;
				}
			}
			sb_out[i].mIsoInvI = iso_inv_i;
			sb_out[i].mMaxInvI = max_inv_i;
			sb_out[i].mLastActiveStamp = 0u;
			sb_out[i].mNeedFp32 = (b->GetWorldSpaceBounds().GetExtent().ReduceMax() > 16.0f) ? 1u : 0u;
			sb_out[i].mHasContact = 0u;
			if (iso_inv_i > 0.0f)
				++loc_iso;
			else
				++loc_gen;
		}

		mCoopSolverPrepSliceIso[s] = loc_iso;
		mCoopSolverPrepSliceGen[s] = loc_gen;
		mCoopSolverPrepSliceFlags[s] = loc_flags;

		if (mCoopSolverPrepDone.fetch_add(1u, memory_order_acq_rel) + 1u == num_slices)
		{
			uint32 total_iso = 0u;
			uint32 total_gen = 0u;
			uint8 all_flags = 0u;
			for (uint32 sl = 0u; sl < num_slices; ++sl)
			{
				total_iso += mCoopSolverPrepSliceIso[sl];
				total_gen += mCoopSolverPrepSliceGen[sl];
				all_flags |= mCoopSolverPrepSliceFlags[sl];
			}
			FinalizeSolverBufferArrays(
				mCoopSolverPrepN, mCoopSolverPrepTotalPts, mCoopSolverPrepStage8Flags,
				mCoopSolverPrepPrevGenPts, mCoopSolverPrepPrevIsoPts, mCoopSolverPrepPrevGenOvf, mCoopSolverPrepPrevIsoOvf,
				mCoopSolverPrepPrevSimdGen, mCoopSolverPrepPrevSimdIso,
				total_iso, total_gen,
				(all_flags & 1u) != 0u, (all_flags & 2u) != 0u, (all_flags & 4u) != 0u);
			mCoopSolverPrepReady.store(1u, memory_order_release);
			return;
		}
	}

	for (uint32 spin = 0; mCoopSolverPrepReady.load(memory_order_acquire) == 0u; ++spin)
	{
		if (spin < cPlayForgeCoopSpinThreshold || (spin & 63u) != 0u)
			PlayForgeCpuPause();
		else
			std::this_thread::yield();
	}
}

static JPH_INLINE float sTryGetIsoInvIFromMP(const MotionProperties *inMP, float inInvInertiaScale)
{
	if ((uint8(inMP->GetAllowedDOFs()) & 0x38u) != 0x38u)
		return 0.0f;
	const Vec3 diag = inMP->GetInverseInertiaDiagonal();
	const float ix = diag.GetX();
	const float tol = 1.0e-5f * ix;
	if (ix > 0.0f && fabsf(ix - diag.GetY()) <= tol && fabsf(ix - diag.GetZ()) <= tol)
		return ix * inInvInertiaScale;
	return 0.0f;
}

static JPH_INLINE float sTryGetIsoInvI(const Body &inBody, float inInvInertiaScale)
{
	return sTryGetIsoInvIFromMP(inBody.GetMotionPropertiesUnchecked(), inInvInertiaScale);
}

// Fast 16-byte unaligned SIMD store for contiguous Float3 fields in AxisConstraintPart.
// Safe ONLY when fields are written in strictly ascending offset order followed by mEffectiveMass.
static JPH_INLINE void PlayForgeStoreFloat3Unsafe16(Vec4Arg inV, Float3 *outDst)
{
#if defined(JPH_USE_SSE)
	_mm_storeu_ps(&outDst->x, inV.mValue);
#elif defined(JPH_USE_NEON)
	vst1q_f32(&outDst->x, inV.mValue);
#else
	outDst->x = inV.GetX();
	outDst->y = inV.GetY();
	outDst->z = inV.GetZ();
#endif
}

// PlayForge v6: Materialize deferred isotropic invI*rxAxis Jacobians ONLY on rare fallback paths (< 0.5% of contacts).
void ContactConstraintManager::sMaterializeDeferredIsoInvI(ContactConstraint &ioConstraint)
{
	if ((ioConstraint.mQuietStaticMask & 0x80u) == 0u)
		return;
	const EMotionType mt1 = ioConstraint.GetEffectiveMotionType1();
	const EMotionType mt2 = ioConstraint.GetEffectiveMotionType2();
	const float iso1 = (mt1 == EMotionType::Dynamic) ? sTryGetIsoInvI(*ioConstraint.mBody1, ioConstraint.mInvInertiaScale1) : 0.0f;
	const float iso2 = (mt2 == EMotionType::Dynamic) ? sTryGetIsoInvI(*ioConstraint.mBody2, ioConstraint.mInvInertiaScale2) : 0.0f;
	for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
	{
		if (mt1 == EMotionType::Dynamic)
		{
			(Vec3::sLoadFloat3Unsafe(wcp.mNonPenetrationConstraint.mR1PlusUxAxis) * iso1).StoreFloat3(&wcp.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis);
			if (wcp.mFrictionConstraint1.IsActive() || wcp.mFrictionConstraint2.IsActive())
			{
				(Vec3::sLoadFloat3Unsafe(wcp.mFrictionConstraint1.mR1PlusUxAxis) * iso1).StoreFloat3(&wcp.mFrictionConstraint1.mInvI1_R1PlusUxAxis);
				(Vec3::sLoadFloat3Unsafe(wcp.mFrictionConstraint2.mR1PlusUxAxis) * iso1).StoreFloat3(&wcp.mFrictionConstraint2.mInvI1_R1PlusUxAxis);
			}
		}
		if (mt2 == EMotionType::Dynamic)
		{
			(Vec3::sLoadFloat3Unsafe(wcp.mNonPenetrationConstraint.mR2xAxis) * iso2).StoreFloat3(&wcp.mNonPenetrationConstraint.mInvI2_R2xAxis);
			if (wcp.mFrictionConstraint1.IsActive() || wcp.mFrictionConstraint2.IsActive())
			{
				(Vec3::sLoadFloat3Unsafe(wcp.mFrictionConstraint1.mR2xAxis) * iso2).StoreFloat3(&wcp.mFrictionConstraint1.mInvI2_R2xAxis);
				(Vec3::sLoadFloat3Unsafe(wcp.mFrictionConstraint2.mR2xAxis) * iso2).StoreFloat3(&wcp.mFrictionConstraint2.mInvI2_R2xAxis);
			}
		}
	}
	ioConstraint.mQuietStaticMask &= ~uint8(0x80u);
}

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
// PlayForge v7-23: Lock-free full 960B ContactConstraint slot allocator (primary TempAllocator + rare spike overflow chunks)
uint32 ContactConstraintManager::AllocateFullConstraintSlot() const
{
	const uint32 slot = mNumFullConstraints.fetch_add(1u, memory_order_relaxed);
	if (slot < mFullConstraintsCap)
		return slot;
	const uint32 ov = slot - mFullConstraintsCap;
	const uint32 ci = ov >> cFullOverflowChunkShift;
	JPH_ASSERT(ci < cMaxFullOverflowChunks);
	if (mFullOverflowChunks[ci].load(memory_order_acquire) == nullptr)
	{
		while (mFullOverflowLock.exchange(1u, memory_order_acquire) != 0u)
			PlayForgeCpuPause();
		if (mFullOverflowChunks[ci].load(memory_order_relaxed) == nullptr)
		{
			ContactConstraint *chunk = static_cast<ContactConstraint *>(AlignedAllocate(cFullOverflowChunkSize * sizeof(ContactConstraint), 64));
			mFullOverflowChunks[ci].store(chunk, memory_order_release);
		}
		mFullOverflowLock.store(0u, memory_order_release);
	}
	return slot;
}

void ContactConstraintManager::FreeFullOverflowChunks()
{
	for (uint32 ci = 0; ci < cMaxFullOverflowChunks; ++ci)
	{
		ContactConstraint *chunk = mFullOverflowChunks[ci].exchange(nullptr, memory_order_relaxed);
		if (chunk != nullptr)
			AlignedFree(chunk);
	}
}

// PlayForge v7-32: Lock-free inline 208B CompactIsoGeomPayload slot allocator (primary TempAllocator + rare spike overflow chunks)
uint32 ContactConstraintManager::AllocateInlineIsoGeomSlot() const
{
	const uint32 slot = mNumInlineIsoGeoms.fetch_add(1u, memory_order_relaxed);
	if (slot < mInlineIsoGeomsCap)
		return slot;
	const uint32 ov = slot - mInlineIsoGeomsCap;
	const uint32 ci = ov >> cInlineOverflowChunkShift;
	JPH_ASSERT(ci < cMaxInlineOverflowChunks);
	if (mInlineOverflowChunks[ci].load(memory_order_acquire) == nullptr)
	{
		while (mInlineOverflowLock.exchange(1u, memory_order_acquire) != 0u)
			PlayForgeCpuPause();
		if (mInlineOverflowChunks[ci].load(memory_order_relaxed) == nullptr)
		{
			CompactIsoGeomPayload *chunk = static_cast<CompactIsoGeomPayload *>(AlignedAllocate(cInlineOverflowChunkSize * sizeof(CompactIsoGeomPayload), 64));
			mInlineOverflowChunks[ci].store(chunk, memory_order_release);
		}
		mInlineOverflowLock.store(0u, memory_order_release);
	}
	return slot;
}

void ContactConstraintManager::FreeInlineOverflowChunks()
{
	for (uint32 ci = 0; ci < cMaxInlineOverflowChunks; ++ci)
	{
		CompactIsoGeomPayload *chunk = mInlineOverflowChunks[ci].exchange(nullptr, memory_order_relaxed);
		if (chunk != nullptr)
			AlignedFree(chunk);
	}
}

// PlayForge v7-22/v7-23/v7-30/v7-32: Expand CompactIsoContact into full 960B ContactConstraint ONLY on rare fallback paths (< 1% of contacts)
void ContactConstraintManager::MaterializeCompactIsoToFull(uint32 inIdx) const
{
	if (!IsCompactConstraint(inIdx))
		return;
	CompactIsoContact &cc = mCompactIso[inIdx];
	if (cc.IsZeroLambda())
	{
#if defined(__AVX2__) || defined(JPH_USE_SSE)
		const __m128 z4 = _mm_setzero_ps();
		_mm_storeu_ps(cc.lambdaN, z4);
		_mm_storeu_ps(cc.lambdaF1, z4);
		_mm_storeu_ps(cc.lambdaF2, z4);
#elif defined(__aarch64__)
		const float32x4_t z4 = vdupq_n_f32(0.0f);
		vst1q_f32(cc.lambdaN, z4);
		vst1q_f32(cc.lambdaF1, z4);
		vst1q_f32(cc.lambdaF2, z4);
#else
		for (int i = 0; i < 4; ++i)
		{
			cc.lambdaN[i] = 0.0f;
			cc.lambdaF1[i] = 0.0f;
			cc.lambdaF2[i] = 0.0f;
		}
#endif
	}
	const CompactIsoGeomPayload &cg_src = *GetCompactGeomPtr(inIdx);
	const uint32 fslot = AllocateFullConstraintSlot();
	ContactConstraint &dst = GetFullConstraintBySlot(fslot);
	dst.mBody1 = cc.mBody1;
	dst.mBody2 = cc.mBody2;
	dst.mSortKey = cc.mSortKey;
	dst.mWorldSpaceNormal = cc.mWorldSpaceNormal;
	dst.mCombinedFriction = cc.mCombinedFriction;
	dst.mInvMass1 = cc.mInvMass1;
	dst.mInvInertiaScale1 = 1.0f;
	dst.mInvMass2 = cc.mInvMass2;
	dst.mInvInertiaScale2 = 1.0f;
	dst.mQuietStaticMask = cc.mQuietStaticMask & 0x13u;

	const EMotionType mt1 = cc.GetEffectiveMotionType1();
	const EMotionType mt2 = cc.GetEffectiveMotionType2();
	const float iso1 = (mt1 == EMotionType::Dynamic) ? sTryGetIsoInvI(*cc.mBody1, 1.0f) : 0.0f;
	const float iso2 = (mt2 == EMotionType::Dynamic) ? sTryGetIsoInvI(*cc.mBody2, 1.0f) : 0.0f;
	const bool dyn1 = (mt1 == EMotionType::Dynamic);
	const bool dyn2 = (mt2 == EMotionType::Dynamic);

	const uint32 np = cc.mNumPoints;
	dst.mContactPoints.resize_uninitialized(np);
	WorldContactPoint *wcps = dst.mContactPoints.data();

	auto unpack_axis = [&](const uint16 *x1, const uint16 *y1, const uint16 *z1,
		const uint16 *x2, const uint16 *y2, const uint16 *z2,
		const float *eff, const float *bias, const float *lam,
		AxisConstraintPart WorldContactPoint::*part_ptr)
	{
		alignas(16) float fx1[4], fy1[4], fz1[4], fx2[4], fy2[4], fz2[4];
		if (mt1 != EMotionType::Static)
		{
			PlayForgeLoad4F16(x1).StoreFloat4(reinterpret_cast<Float4 *>(fx1));
			PlayForgeLoad4F16(y1).StoreFloat4(reinterpret_cast<Float4 *>(fy1));
			PlayForgeLoad4F16(z1).StoreFloat4(reinterpret_cast<Float4 *>(fz1));
		}
		if (mt2 != EMotionType::Static)
		{
			PlayForgeLoad4F16(x2).StoreFloat4(reinterpret_cast<Float4 *>(fx2));
			PlayForgeLoad4F16(y2).StoreFloat4(reinterpret_cast<Float4 *>(fy2));
			PlayForgeLoad4F16(z2).StoreFloat4(reinterpret_cast<Float4 *>(fz2));
		}
		for (uint32 i = 0; i < np; ++i)
		{
			AxisConstraintPart &part = wcps[i].*part_ptr;
			if (mt1 != EMotionType::Static)
			{
				part.mR1PlusUxAxis = Float3(fx1[i], fy1[i], fz1[i]);
				if (dyn1)
					part.mInvI1_R1PlusUxAxis = Float3(fx1[i] * iso1, fy1[i] * iso1, fz1[i] * iso1);
			}
			if (mt2 != EMotionType::Static)
			{
				part.mR2xAxis = Float3(fx2[i], fy2[i], fz2[i]);
				if (dyn2)
					part.mInvI2_R2xAxis = Float3(fx2[i] * iso2, fy2[i] * iso2, fz2[i] * iso2);
			}
			part.mEffectiveMass = eff[i];
			part.mSpringPart.CalculateSpringPropertiesWithBias(bias != nullptr ? bias[i] : 0.0f);
			part.mTotalLambda = lam[i];
		}
	};
	const CompactIsoGeomPayload &cg = cg_src;
	unpack_axis(cg.r1xN_x, cg.r1xN_y, cg.r1xN_z, cg.r2xN_x, cg.r2xN_y, cg.r2xN_z, cg.effMassN, cg.biasN, cc.lambdaN, &WorldContactPoint::mNonPenetrationConstraint);
	unpack_axis(cg.r1xT1_x, cg.r1xT1_y, cg.r1xT1_z, cg.r2xT1_x, cg.r2xT1_y, cg.r2xT1_z, cg.effMassF1, nullptr, cc.lambdaF1, &WorldContactPoint::mFrictionConstraint1);
	unpack_axis(cg.r1xT2_x, cg.r1xT2_y, cg.r1xT2_z, cg.r2xT2_x, cg.r2xT2_y, cg.r2xT2_z, cg.effMassF2, nullptr, cc.lambdaF2, &WorldContactPoint::mFrictionConstraint2);
	for (uint32 i = 0; i < np; ++i)
		wcps[i].mContactPoint = cc.mCachedPtsBase + i;
	mFullSlot[inIdx] = fslot;
}

// PlayForge v7-30/v7-31: On-demand materialization of a lazy-deferred zero-lambda isotropic SIMD batch (8-wide AVX2 / 4-wide ARM64 NEON).
// Called ONLY when a deferred batch fails the L2 AM-GM zero-velocity test during SolveVelocityConstraints!
void ContactConstraintManager::MaterializeDeferredSimdBatchIso(PlayForgeSimdBatchIso &ioBatch, PlayForgeSimdPointIso *ioPts) const
{
	static_assert(offsetof(CompactIsoGeomPayload, r2xT2_z) - offsetof(CompactIsoGeomPayload, r1xN_x) == 68u * sizeof(uint16), "CompactIsoGeomPayload arms must be contiguous 72*u16");
#if defined(__AVX2__)
	uint32 cidxs[8];
	memcpy(cidxs, ioBatch.nx, sizeof(cidxs));

	const bool c_is_dd = (ioBatch.dynMask2 != 0u);
	const bool c_is_sd = (ioBatch.allPoseStatic & 4u) != 0u;
	const uint32 max_np = ioBatch.numPoints;

	const CompactIsoContact *csrcs[8];
	const CompactIsoGeomPayload *gsrcs[8];
	for (uint32 lane = 0; lane < 8u; ++lane)
	{
		const CompactIsoContact &cc = mCompactIso[cidxs[lane]];
		csrcs[lane] = &cc;
		gsrcs[lane] = GetCompactGeomPtr(cidxs[lane]);
		ioBatch.cachedPtBase[lane] = static_cast<void *>(cc.mCachedPtsBase);
	}

	if (c_is_sd)
	{
		PlayForgePackIsoNormalsMuTangents8<true>(
			&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
			&csrcs[4]->mWorldSpaceNormal.x, &csrcs[5]->mWorldSpaceNormal.x, &csrcs[6]->mWorldSpaceNormal.x, &csrcs[7]->mWorldSpaceNormal.x,
			ioBatch.nx, ioBatch.ny, ioBatch.nz, ioBatch.mu,
			ioBatch.t1x, ioBatch.t1y, ioBatch.t1z,
			ioBatch.t2x, ioBatch.t2y, ioBatch.t2z);
	}
	else
	{
		PlayForgePackIsoNormalsMuTangents8<false>(
			&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
			&csrcs[4]->mWorldSpaceNormal.x, &csrcs[5]->mWorldSpaceNormal.x, &csrcs[6]->mWorldSpaceNormal.x, &csrcs[7]->mWorldSpaceNormal.x,
			ioBatch.nx, ioBatch.ny, ioBatch.nz, ioBatch.mu,
			ioBatch.t1x, ioBatch.t1y, ioBatch.t1z,
			ioBatch.t2x, ioBatch.t2y, ioBatch.t2z);
	}

	const __m256 vz = _mm256_setzero_ps();
	if (max_np == 4u)
	{
		PlayForgeTranspose8x4F32(gsrcs[0]->effMassN,  gsrcs[1]->effMassN,  gsrcs[2]->effMassN,  gsrcs[3]->effMassN,  gsrcs[4]->effMassN,  gsrcs[5]->effMassN,  gsrcs[6]->effMassN,  gsrcs[7]->effMassN,  ioPts[0].effMassN,  ioPts[1].effMassN,  ioPts[2].effMassN,  ioPts[3].effMassN);
		__m256 b0, b1, b2, b3;
		PlayForgeTranspose8x4F32Out(gsrcs[0]->biasN,  gsrcs[1]->biasN,     gsrcs[2]->biasN,     gsrcs[3]->biasN,     gsrcs[4]->biasN,     gsrcs[5]->biasN,     gsrcs[6]->biasN,     gsrcs[7]->biasN,     ioPts[0].biasN,     ioPts[1].biasN,     ioPts[2].biasN,     ioPts[3].biasN, b0, b1, b2, b3);
		PlayForgeTranspose8x4F32(gsrcs[0]->effMassF1, gsrcs[1]->effMassF1, gsrcs[2]->effMassF1, gsrcs[3]->effMassF1, gsrcs[4]->effMassF1, gsrcs[5]->effMassF1, gsrcs[6]->effMassF1, gsrcs[7]->effMassF1, ioPts[0].effMassF1, ioPts[1].effMassF1, ioPts[2].effMassF1, ioPts[3].effMassF1);
		PlayForgeTranspose8x4F32(gsrcs[0]->effMassF2, gsrcs[1]->effMassF2, gsrcs[2]->effMassF2, gsrcs[3]->effMassF2, gsrcs[4]->effMassF2, gsrcs[5]->effMassF2, gsrcs[6]->effMassF2, gsrcs[7]->effMassF2, ioPts[0].effMassF2, ioPts[1].effMassF2, ioPts[2].effMassF2, ioPts[3].effMassF2);
		for (uint32 i = 0; i < 4u; ++i)
		{
			_mm256_storeu_ps(ioPts[i].lambdaN, vz);
			_mm256_storeu_ps(ioPts[i].lambdaF1, vz);
			_mm256_storeu_ps(ioPts[i].lambdaF2, vz);
		}
		const __m256i bm = _mm256_set1_epi32(0x7FFFFFFF);
		const __m256i bo = _mm256_or_si256(
			_mm256_or_si256(_mm256_castps_si256(b0), _mm256_castps_si256(b1)),
			_mm256_or_si256(_mm256_castps_si256(b2), _mm256_castps_si256(b3)));
		ioBatch.allZeroBias = (_mm256_testz_si256(bo, bm) != 0) ? 1u : 0u;

		auto tr_arm = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
		{
			PlayForgeTranspose8x4U16(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, gsrcs[4]->r1xN_x + off, gsrcs[5]->r1xN_x + off, gsrcs[6]->r1xN_x + off, gsrcs[7]->r1xN_x + off, o0, o1, o2, o3);
		};
		auto tr_arm_neg = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
		{
			PlayForgeTranspose8x4U16Neg(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, gsrcs[4]->r1xN_x + off, gsrcs[5]->r1xN_x + off, gsrcs[6]->r1xN_x + off, gsrcs[7]->r1xN_x + off, o0, o1, o2, o3);
		};
		if (c_is_sd)
		{
			tr_arm_neg(12u, ioPts[0].r1xN_x,  ioPts[1].r1xN_x,  ioPts[2].r1xN_x,  ioPts[3].r1xN_x);
			tr_arm_neg(16u, ioPts[0].r1xN_y,  ioPts[1].r1xN_y,  ioPts[2].r1xN_y,  ioPts[3].r1xN_y);
			tr_arm_neg(20u, ioPts[0].r1xN_z,  ioPts[1].r1xN_z,  ioPts[2].r1xN_z,  ioPts[3].r1xN_z);
			tr_arm_neg(36u, ioPts[0].r1xT1_x, ioPts[1].r1xT1_x, ioPts[2].r1xT1_x, ioPts[3].r1xT1_x);
			tr_arm_neg(40u, ioPts[0].r1xT1_y, ioPts[1].r1xT1_y, ioPts[2].r1xT1_y, ioPts[3].r1xT1_y);
			tr_arm_neg(44u, ioPts[0].r1xT1_z, ioPts[1].r1xT1_z, ioPts[2].r1xT1_z, ioPts[3].r1xT1_z);
			tr_arm_neg(60u, ioPts[0].r1xT2_x, ioPts[1].r1xT2_x, ioPts[2].r1xT2_x, ioPts[3].r1xT2_x);
			tr_arm_neg(64u, ioPts[0].r1xT2_y, ioPts[1].r1xT2_y, ioPts[2].r1xT2_y, ioPts[3].r1xT2_y);
			tr_arm_neg(68u, ioPts[0].r1xT2_z, ioPts[1].r1xT2_z, ioPts[2].r1xT2_z, ioPts[3].r1xT2_z);
		}
		else
		{
			tr_arm(0u,  ioPts[0].r1xN_x,  ioPts[1].r1xN_x,  ioPts[2].r1xN_x,  ioPts[3].r1xN_x);
			tr_arm(4u,  ioPts[0].r1xN_y,  ioPts[1].r1xN_y,  ioPts[2].r1xN_y,  ioPts[3].r1xN_y);
			tr_arm(8u,  ioPts[0].r1xN_z,  ioPts[1].r1xN_z,  ioPts[2].r1xN_z,  ioPts[3].r1xN_z);
			tr_arm(24u, ioPts[0].r1xT1_x, ioPts[1].r1xT1_x, ioPts[2].r1xT1_x, ioPts[3].r1xT1_x);
			tr_arm(28u, ioPts[0].r1xT1_y, ioPts[1].r1xT1_y, ioPts[2].r1xT1_y, ioPts[3].r1xT1_y);
			tr_arm(32u, ioPts[0].r1xT1_z, ioPts[1].r1xT1_z, ioPts[2].r1xT1_z, ioPts[3].r1xT1_z);
			tr_arm(48u, ioPts[0].r1xT2_x, ioPts[1].r1xT2_x, ioPts[2].r1xT2_x, ioPts[3].r1xT2_x);
			tr_arm(52u, ioPts[0].r1xT2_y, ioPts[1].r1xT2_y, ioPts[2].r1xT2_y, ioPts[3].r1xT2_y);
			tr_arm(56u, ioPts[0].r1xT2_z, ioPts[1].r1xT2_z, ioPts[2].r1xT2_z, ioPts[3].r1xT2_z);
		}
		if (c_is_dd)
		{
			tr_arm(12u, ioPts[0].r2xN_x,  ioPts[1].r2xN_x,  ioPts[2].r2xN_x,  ioPts[3].r2xN_x);
			tr_arm(16u, ioPts[0].r2xN_y,  ioPts[1].r2xN_y,  ioPts[2].r2xN_y,  ioPts[3].r2xN_y);
			tr_arm(20u, ioPts[0].r2xN_z,  ioPts[1].r2xN_z,  ioPts[2].r2xN_z,  ioPts[3].r2xN_z);
			tr_arm(36u, ioPts[0].r2xT1_x, ioPts[1].r2xT1_x, ioPts[2].r2xT1_x, ioPts[3].r2xT1_x);
			tr_arm(40u, ioPts[0].r2xT1_y, ioPts[1].r2xT1_y, ioPts[2].r2xT1_y, ioPts[3].r2xT1_y);
			tr_arm(44u, ioPts[0].r2xT1_z, ioPts[1].r2xT1_z, ioPts[2].r2xT1_z, ioPts[3].r2xT1_z);
			tr_arm(60u, ioPts[0].r2xT2_x, ioPts[1].r2xT2_x, ioPts[2].r2xT2_x, ioPts[3].r2xT2_x);
			tr_arm(64u, ioPts[0].r2xT2_y, ioPts[1].r2xT2_y, ioPts[2].r2xT2_y, ioPts[3].r2xT2_y);
			tr_arm(68u, ioPts[0].r2xT2_z, ioPts[1].r2xT2_z, ioPts[2].r2xT2_z, ioPts[3].r2xT2_z);
		}
	}
	else
	{
		__m256i bo = _mm256_setzero_si256();
		for (uint32 i = 0; i < max_np; ++i)
		{
			PlayForgeSimdPointIso &pt = ioPts[i];
			PlayForgeStore8Floats(pt.effMassN,  gsrcs[0]->effMassN[i],  gsrcs[1]->effMassN[i],  gsrcs[2]->effMassN[i],  gsrcs[3]->effMassN[i],  gsrcs[4]->effMassN[i],  gsrcs[5]->effMassN[i],  gsrcs[6]->effMassN[i],  gsrcs[7]->effMassN[i]);
			const __m256 vb = _mm256_setr_ps(gsrcs[0]->biasN[i], gsrcs[1]->biasN[i], gsrcs[2]->biasN[i], gsrcs[3]->biasN[i], gsrcs[4]->biasN[i], gsrcs[5]->biasN[i], gsrcs[6]->biasN[i], gsrcs[7]->biasN[i]);
			_mm256_storeu_ps(pt.biasN, vb);
			bo = _mm256_or_si256(bo, _mm256_castps_si256(vb));
			PlayForgeStore8Floats(pt.effMassF1, gsrcs[0]->effMassF1[i], gsrcs[1]->effMassF1[i], gsrcs[2]->effMassF1[i], gsrcs[3]->effMassF1[i], gsrcs[4]->effMassF1[i], gsrcs[5]->effMassF1[i], gsrcs[6]->effMassF1[i], gsrcs[7]->effMassF1[i]);
			PlayForgeStore8Floats(pt.effMassF2, gsrcs[0]->effMassF2[i], gsrcs[1]->effMassF2[i], gsrcs[2]->effMassF2[i], gsrcs[3]->effMassF2[i], gsrcs[4]->effMassF2[i], gsrcs[5]->effMassF2[i], gsrcs[6]->effMassF2[i], gsrcs[7]->effMassF2[i]);
			_mm256_storeu_ps(pt.lambdaN, vz);
			_mm256_storeu_ps(pt.lambdaF1, vz);
			_mm256_storeu_ps(pt.lambdaF2, vz);
			auto st_arm = [&](uint32 off, uint16 *dst)
			{
				PlayForgeStore8U16(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i], gsrcs[4]->r1xN_x[off + i], gsrcs[5]->r1xN_x[off + i], gsrcs[6]->r1xN_x[off + i], gsrcs[7]->r1xN_x[off + i]);
			};
			auto st_arm_neg = [&](uint32 off, uint16 *dst)
			{
				PlayForgeStore8U16Neg(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i], gsrcs[4]->r1xN_x[off + i], gsrcs[5]->r1xN_x[off + i], gsrcs[6]->r1xN_x[off + i], gsrcs[7]->r1xN_x[off + i]);
			};
			if (c_is_sd)
			{
				st_arm_neg(12u, pt.r1xN_x);  st_arm_neg(16u, pt.r1xN_y);  st_arm_neg(20u, pt.r1xN_z);
				st_arm_neg(36u, pt.r1xT1_x); st_arm_neg(40u, pt.r1xT1_y); st_arm_neg(44u, pt.r1xT1_z);
				st_arm_neg(60u, pt.r1xT2_x); st_arm_neg(64u, pt.r1xT2_y); st_arm_neg(68u, pt.r1xT2_z);
			}
			else
			{
				st_arm(0u,  pt.r1xN_x);  st_arm(4u,  pt.r1xN_y);  st_arm(8u,  pt.r1xN_z);
				st_arm(24u, pt.r1xT1_x); st_arm(28u, pt.r1xT1_y); st_arm(32u, pt.r1xT1_z);
				st_arm(48u, pt.r1xT2_x); st_arm(52u, pt.r1xT2_y); st_arm(56u, pt.r1xT2_z);
			}
			if (c_is_dd)
			{
				st_arm(12u, pt.r2xN_x);  st_arm(16u, pt.r2xN_y);  st_arm(20u, pt.r2xN_z);
				st_arm(36u, pt.r2xT1_x); st_arm(40u, pt.r2xT1_y); st_arm(44u, pt.r2xT1_z);
				st_arm(60u, pt.r2xT2_x); st_arm(64u, pt.r2xT2_y); st_arm(68u, pt.r2xT2_z);
			}
		}
		const __m256i bm = _mm256_set1_epi32(0x7FFFFFFF);
		ioBatch.allZeroBias = (_mm256_testz_si256(bo, bm) != 0) ? 1u : 0u;
	}
#elif defined(__aarch64__)
	uint32 cidxs[4];
	static_assert(sizeof(ioBatch.nx) >= sizeof(cidxs), "ioBatch.nx must hold 4x uint32 deferred indices");
	memcpy(cidxs, ioBatch.nx, sizeof(cidxs));

	const bool c_is_dd = (ioBatch.dynMask2 != 0u);
	const bool c_is_sd = (ioBatch.allPoseStatic & 4u) != 0u;
	const uint32 max_np = ioBatch.numPoints;

	const CompactIsoContact *csrcs[4];
	const CompactIsoGeomPayload *gsrcs[4];
	for (uint32 lane = 0; lane < 4u; ++lane)
	{
		const CompactIsoContact &cc = mCompactIso[cidxs[lane]];
		csrcs[lane] = &cc;
		gsrcs[lane] = GetCompactGeomPtr(cidxs[lane]);
		ioBatch.cachedPtBase[lane] = static_cast<void *>(cc.mCachedPtsBase);
	}

	if (c_is_sd)
	{
		PlayForgePackIsoNormalsMuTangents4<true>(
			&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
			ioBatch.nx, ioBatch.ny, ioBatch.nz, ioBatch.mu,
			ioBatch.t1x, ioBatch.t1y, ioBatch.t1z,
			ioBatch.t2x, ioBatch.t2y, ioBatch.t2z);
	}
	else
	{
		PlayForgePackIsoNormalsMuTangents4<false>(
			&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
			ioBatch.nx, ioBatch.ny, ioBatch.nz, ioBatch.mu,
			ioBatch.t1x, ioBatch.t1y, ioBatch.t1z,
			ioBatch.t2x, ioBatch.t2y, ioBatch.t2z);
	}

	const float32x4_t vz = vdupq_n_f32(0.0f);
	const uint32x4_t bm = vdupq_n_u32(0x7FFFFFFFu);
	if (max_np == 4u)
	{
		PlayForgeTranspose4x4F32(gsrcs[0]->effMassN,  gsrcs[1]->effMassN,  gsrcs[2]->effMassN,  gsrcs[3]->effMassN,  ioPts[0].effMassN,  ioPts[1].effMassN,  ioPts[2].effMassN,  ioPts[3].effMassN);
		float32x4_t b0, b1, b2, b3;
		PlayForgeTranspose4x4F32Out(gsrcs[0]->biasN,  gsrcs[1]->biasN,     gsrcs[2]->biasN,     gsrcs[3]->biasN,     ioPts[0].biasN,     ioPts[1].biasN,     ioPts[2].biasN,     ioPts[3].biasN, b0, b1, b2, b3);
		PlayForgeTranspose4x4F32(gsrcs[0]->effMassF1, gsrcs[1]->effMassF1, gsrcs[2]->effMassF1, gsrcs[3]->effMassF1, ioPts[0].effMassF1, ioPts[1].effMassF1, ioPts[2].effMassF1, ioPts[3].effMassF1);
		PlayForgeTranspose4x4F32(gsrcs[0]->effMassF2, gsrcs[1]->effMassF2, gsrcs[2]->effMassF2, gsrcs[3]->effMassF2, ioPts[0].effMassF2, ioPts[1].effMassF2, ioPts[2].effMassF2, ioPts[3].effMassF2);
		for (uint32 i = 0; i < 4u; ++i)
		{
			vst1q_f32(ioPts[i].lambdaN, vz);
			vst1q_f32(ioPts[i].lambdaF1, vz);
			vst1q_f32(ioPts[i].lambdaF2, vz);
		}
		const uint32x4_t bo = vorrq_u32(
			vorrq_u32(vreinterpretq_u32_f32(b0), vreinterpretq_u32_f32(b1)),
			vorrq_u32(vreinterpretq_u32_f32(b2), vreinterpretq_u32_f32(b3)));
		ioBatch.allZeroBias = (vmaxvq_u32(vandq_u32(bo, bm)) == 0u) ? 1u : 0u;

		auto tr_arm = [&](uint32 off, float16_t *o0, float16_t *o1, float16_t *o2, float16_t *o3)
		{
			PlayForgeTranspose4x4U16(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
		};
		auto tr_arm_neg = [&](uint32 off, float16_t *o0, float16_t *o1, float16_t *o2, float16_t *o3)
		{
			PlayForgeTranspose4x4U16Neg(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
		};
		if (c_is_sd)
		{
			tr_arm_neg(12u, ioPts[0].r1xN_x,  ioPts[1].r1xN_x,  ioPts[2].r1xN_x,  ioPts[3].r1xN_x);
			tr_arm_neg(16u, ioPts[0].r1xN_y,  ioPts[1].r1xN_y,  ioPts[2].r1xN_y,  ioPts[3].r1xN_y);
			tr_arm_neg(20u, ioPts[0].r1xN_z,  ioPts[1].r1xN_z,  ioPts[2].r1xN_z,  ioPts[3].r1xN_z);
			tr_arm_neg(36u, ioPts[0].r1xT1_x, ioPts[1].r1xT1_x, ioPts[2].r1xT1_x, ioPts[3].r1xT1_x);
			tr_arm_neg(40u, ioPts[0].r1xT1_y, ioPts[1].r1xT1_y, ioPts[2].r1xT1_y, ioPts[3].r1xT1_y);
			tr_arm_neg(44u, ioPts[0].r1xT1_z, ioPts[1].r1xT1_z, ioPts[2].r1xT1_z, ioPts[3].r1xT1_z);
			tr_arm_neg(60u, ioPts[0].r1xT2_x, ioPts[1].r1xT2_x, ioPts[2].r1xT2_x, ioPts[3].r1xT2_x);
			tr_arm_neg(64u, ioPts[0].r1xT2_y, ioPts[1].r1xT2_y, ioPts[2].r1xT2_y, ioPts[3].r1xT2_y);
			tr_arm_neg(68u, ioPts[0].r1xT2_z, ioPts[1].r1xT2_z, ioPts[2].r1xT2_z, ioPts[3].r1xT2_z);
		}
		else
		{
			tr_arm(0u,  ioPts[0].r1xN_x,  ioPts[1].r1xN_x,  ioPts[2].r1xN_x,  ioPts[3].r1xN_x);
			tr_arm(4u,  ioPts[0].r1xN_y,  ioPts[1].r1xN_y,  ioPts[2].r1xN_y,  ioPts[3].r1xN_y);
			tr_arm(8u,  ioPts[0].r1xN_z,  ioPts[1].r1xN_z,  ioPts[2].r1xN_z,  ioPts[3].r1xN_z);
			tr_arm(24u, ioPts[0].r1xT1_x, ioPts[1].r1xT1_x, ioPts[2].r1xT1_x, ioPts[3].r1xT1_x);
			tr_arm(28u, ioPts[0].r1xT1_y, ioPts[1].r1xT1_y, ioPts[2].r1xT1_y, ioPts[3].r1xT1_y);
			tr_arm(32u, ioPts[0].r1xT1_z, ioPts[1].r1xT1_z, ioPts[2].r1xT1_z, ioPts[3].r1xT1_z);
			tr_arm(48u, ioPts[0].r1xT2_x, ioPts[1].r1xT2_x, ioPts[2].r1xT2_x, ioPts[3].r1xT2_x);
			tr_arm(52u, ioPts[0].r1xT2_y, ioPts[1].r1xT2_y, ioPts[2].r1xT2_y, ioPts[3].r1xT2_y);
			tr_arm(56u, ioPts[0].r1xT2_z, ioPts[1].r1xT2_z, ioPts[2].r1xT2_z, ioPts[3].r1xT2_z);
		}
		if (c_is_dd)
		{
			tr_arm(12u, ioPts[0].r2xN_x,  ioPts[1].r2xN_x,  ioPts[2].r2xN_x,  ioPts[3].r2xN_x);
			tr_arm(16u, ioPts[0].r2xN_y,  ioPts[1].r2xN_y,  ioPts[2].r2xN_y,  ioPts[3].r2xN_y);
			tr_arm(20u, ioPts[0].r2xN_z,  ioPts[1].r2xN_z,  ioPts[2].r2xN_z,  ioPts[3].r2xN_z);
			tr_arm(36u, ioPts[0].r2xT1_x, ioPts[1].r2xT1_x, ioPts[2].r2xT1_x, ioPts[3].r2xT1_x);
			tr_arm(40u, ioPts[0].r2xT1_y, ioPts[1].r2xT1_y, ioPts[2].r2xT1_y, ioPts[3].r2xT1_y);
			tr_arm(44u, ioPts[0].r2xT1_z, ioPts[1].r2xT1_z, ioPts[2].r2xT1_z, ioPts[3].r2xT1_z);
			tr_arm(60u, ioPts[0].r2xT2_x, ioPts[1].r2xT2_x, ioPts[2].r2xT2_x, ioPts[3].r2xT2_x);
			tr_arm(64u, ioPts[0].r2xT2_y, ioPts[1].r2xT2_y, ioPts[2].r2xT2_y, ioPts[3].r2xT2_y);
			tr_arm(68u, ioPts[0].r2xT2_z, ioPts[1].r2xT2_z, ioPts[2].r2xT2_z, ioPts[3].r2xT2_z);
		}
	}
	else
	{
		uint32x4_t bo = vdupq_n_u32(0u);
		for (uint32 i = 0; i < max_np; ++i)
		{
			PlayForgeSimdPointIso &pt = ioPts[i];
			PlayForgeStore4Floats(pt.effMassN,  gsrcs[0]->effMassN[i],  gsrcs[1]->effMassN[i],  gsrcs[2]->effMassN[i],  gsrcs[3]->effMassN[i]);
			const float vb_arr[4] = { gsrcs[0]->biasN[i], gsrcs[1]->biasN[i], gsrcs[2]->biasN[i], gsrcs[3]->biasN[i] };
			const float32x4_t vb = vld1q_f32(vb_arr);
			vst1q_f32(pt.biasN, vb);
			bo = vorrq_u32(bo, vreinterpretq_u32_f32(vb));
			PlayForgeStore4Floats(pt.effMassF1, gsrcs[0]->effMassF1[i], gsrcs[1]->effMassF1[i], gsrcs[2]->effMassF1[i], gsrcs[3]->effMassF1[i]);
			PlayForgeStore4Floats(pt.effMassF2, gsrcs[0]->effMassF2[i], gsrcs[1]->effMassF2[i], gsrcs[2]->effMassF2[i], gsrcs[3]->effMassF2[i]);
			vst1q_f32(pt.lambdaN, vz);
			vst1q_f32(pt.lambdaF1, vz);
			vst1q_f32(pt.lambdaF2, vz);
			auto st_arm = [&](uint32 off, float16_t *dst)
			{
				PlayForgeStore4U16(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
			};
			auto st_arm_neg = [&](uint32 off, float16_t *dst)
			{
				PlayForgeStore4U16Neg(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
			};
			if (c_is_sd)
			{
				st_arm_neg(12u, pt.r1xN_x);  st_arm_neg(16u, pt.r1xN_y);  st_arm_neg(20u, pt.r1xN_z);
				st_arm_neg(36u, pt.r1xT1_x); st_arm_neg(40u, pt.r1xT1_y); st_arm_neg(44u, pt.r1xT1_z);
				st_arm_neg(60u, pt.r1xT2_x); st_arm_neg(64u, pt.r1xT2_y); st_arm_neg(68u, pt.r1xT2_z);
			}
			else
			{
				st_arm(0u,  pt.r1xN_x);  st_arm(4u,  pt.r1xN_y);  st_arm(8u,  pt.r1xN_z);
				st_arm(24u, pt.r1xT1_x); st_arm(28u, pt.r1xT1_y); st_arm(32u, pt.r1xT1_z);
				st_arm(48u, pt.r1xT2_x); st_arm(52u, pt.r1xT2_y); st_arm(56u, pt.r1xT2_z);
			}
			if (c_is_dd)
			{
				st_arm(12u, pt.r2xN_x);  st_arm(16u, pt.r2xN_y);  st_arm(20u, pt.r2xN_z);
				st_arm(36u, pt.r2xT1_x); st_arm(40u, pt.r2xT1_y); st_arm(44u, pt.r2xT1_z);
				st_arm(60u, pt.r2xT2_x); st_arm(64u, pt.r2xT2_y); st_arm(68u, pt.r2xT2_z);
			}
		}
		ioBatch.allZeroBias = (vmaxvq_u32(vandq_u32(bo, bm)) == 0u) ? 1u : 0u;
	}
#elif defined(JPH_USE_SSE)
	uint32 cidxs[4];
	static_assert(sizeof(ioBatch.nx) >= sizeof(cidxs), "ioBatch.nx must hold 4x uint32 deferred indices");
	memcpy(cidxs, ioBatch.nx, sizeof(cidxs));

	const bool c_is_dd = (ioBatch.dynMask2 != 0u);
	const bool c_is_sd = (ioBatch.allPoseStatic & 4u) != 0u;
	const uint32 max_np = ioBatch.numPoints;

	const CompactIsoContact *csrcs[4];
	const CompactIsoGeomPayload *gsrcs[4];
	for (uint32 lane = 0; lane < 4u; ++lane)
	{
		const CompactIsoContact &cc = mCompactIso[cidxs[lane]];
		csrcs[lane] = &cc;
		gsrcs[lane] = GetCompactGeomPtr(cidxs[lane]);
		ioBatch.cachedPtBase[lane] = static_cast<void *>(cc.mCachedPtsBase);
	}

	if (c_is_sd)
	{
		PlayForgePackIsoNormalsMuTangents4<true>(
			&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
			ioBatch.nx, ioBatch.ny, ioBatch.nz, ioBatch.mu,
			ioBatch.t1x, ioBatch.t1y, ioBatch.t1z,
			ioBatch.t2x, ioBatch.t2y, ioBatch.t2z);
	}
	else
	{
		PlayForgePackIsoNormalsMuTangents4<false>(
			&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
			ioBatch.nx, ioBatch.ny, ioBatch.nz, ioBatch.mu,
			ioBatch.t1x, ioBatch.t1y, ioBatch.t1z,
			ioBatch.t2x, ioBatch.t2y, ioBatch.t2z);
	}

	const __m128 vz = _mm_setzero_ps();
	const __m128i bm = _mm_set1_epi32(0x7FFFFFFF);
	const __m128i iz0 = _mm_setzero_si128();
	if (max_np == 4u)
	{
		PlayForgeTranspose4x4F32(gsrcs[0]->effMassN,  gsrcs[1]->effMassN,  gsrcs[2]->effMassN,  gsrcs[3]->effMassN,  ioPts[0].effMassN,  ioPts[1].effMassN,  ioPts[2].effMassN,  ioPts[3].effMassN);
		__m128 b0, b1, b2, b3;
		PlayForgeTranspose4x4F32Out(gsrcs[0]->biasN,  gsrcs[1]->biasN,     gsrcs[2]->biasN,     gsrcs[3]->biasN,     ioPts[0].biasN,     ioPts[1].biasN,     ioPts[2].biasN,     ioPts[3].biasN, b0, b1, b2, b3);
		PlayForgeTranspose4x4F32(gsrcs[0]->effMassF1, gsrcs[1]->effMassF1, gsrcs[2]->effMassF1, gsrcs[3]->effMassF1, ioPts[0].effMassF1, ioPts[1].effMassF1, ioPts[2].effMassF1, ioPts[3].effMassF1);
		PlayForgeTranspose4x4F32(gsrcs[0]->effMassF2, gsrcs[1]->effMassF2, gsrcs[2]->effMassF2, gsrcs[3]->effMassF2, ioPts[0].effMassF2, ioPts[1].effMassF2, ioPts[2].effMassF2, ioPts[3].effMassF2);
		for (uint32 i = 0; i < 4u; ++i)
		{
			_mm_storeu_ps(ioPts[i].lambdaN, vz);
			_mm_storeu_ps(ioPts[i].lambdaF1, vz);
			_mm_storeu_ps(ioPts[i].lambdaF2, vz);
		}
		const __m128i bo = _mm_or_si128(
			_mm_or_si128(_mm_castps_si128(b0), _mm_castps_si128(b1)),
			_mm_or_si128(_mm_castps_si128(b2), _mm_castps_si128(b3)));
		ioBatch.allZeroBias = (_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(bo, bm), iz0)) == 0xFFFF) ? 1u : 0u;

		auto tr_arm = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
		{
			PlayForgeTranspose4x4U16(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
		};
		auto tr_arm_neg = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
		{
			PlayForgeTranspose4x4U16Neg(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
		};
		if (c_is_sd)
		{
			tr_arm_neg(12u, ioPts[0].r1xN_x,  ioPts[1].r1xN_x,  ioPts[2].r1xN_x,  ioPts[3].r1xN_x);
			tr_arm_neg(16u, ioPts[0].r1xN_y,  ioPts[1].r1xN_y,  ioPts[2].r1xN_y,  ioPts[3].r1xN_y);
			tr_arm_neg(20u, ioPts[0].r1xN_z,  ioPts[1].r1xN_z,  ioPts[2].r1xN_z,  ioPts[3].r1xN_z);
			tr_arm_neg(36u, ioPts[0].r1xT1_x, ioPts[1].r1xT1_x, ioPts[2].r1xT1_x, ioPts[3].r1xT1_x);
			tr_arm_neg(40u, ioPts[0].r1xT1_y, ioPts[1].r1xT1_y, ioPts[2].r1xT1_y, ioPts[3].r1xT1_y);
			tr_arm_neg(44u, ioPts[0].r1xT1_z, ioPts[1].r1xT1_z, ioPts[2].r1xT1_z, ioPts[3].r1xT1_z);
			tr_arm_neg(60u, ioPts[0].r1xT2_x, ioPts[1].r1xT2_x, ioPts[2].r1xT2_x, ioPts[3].r1xT2_x);
			tr_arm_neg(64u, ioPts[0].r1xT2_y, ioPts[1].r1xT2_y, ioPts[2].r1xT2_y, ioPts[3].r1xT2_y);
			tr_arm_neg(68u, ioPts[0].r1xT2_z, ioPts[1].r1xT2_z, ioPts[2].r1xT2_z, ioPts[3].r1xT2_z);
		}
		else
		{
			tr_arm(0u,  ioPts[0].r1xN_x,  ioPts[1].r1xN_x,  ioPts[2].r1xN_x,  ioPts[3].r1xN_x);
			tr_arm(4u,  ioPts[0].r1xN_y,  ioPts[1].r1xN_y,  ioPts[2].r1xN_y,  ioPts[3].r1xN_y);
			tr_arm(8u,  ioPts[0].r1xN_z,  ioPts[1].r1xN_z,  ioPts[2].r1xN_z,  ioPts[3].r1xN_z);
			tr_arm(24u, ioPts[0].r1xT1_x, ioPts[1].r1xT1_x, ioPts[2].r1xT1_x, ioPts[3].r1xT1_x);
			tr_arm(28u, ioPts[0].r1xT1_y, ioPts[1].r1xT1_y, ioPts[2].r1xT1_y, ioPts[3].r1xT1_y);
			tr_arm(32u, ioPts[0].r1xT1_z, ioPts[1].r1xT1_z, ioPts[2].r1xT1_z, ioPts[3].r1xT1_z);
			tr_arm(48u, ioPts[0].r1xT2_x, ioPts[1].r1xT2_x, ioPts[2].r1xT2_x, ioPts[3].r1xT2_x);
			tr_arm(52u, ioPts[0].r1xT2_y, ioPts[1].r1xT2_y, ioPts[2].r1xT2_y, ioPts[3].r1xT2_y);
			tr_arm(56u, ioPts[0].r1xT2_z, ioPts[1].r1xT2_z, ioPts[2].r1xT2_z, ioPts[3].r1xT2_z);
		}
		if (c_is_dd)
		{
			tr_arm(12u, ioPts[0].r2xN_x,  ioPts[1].r2xN_x,  ioPts[2].r2xN_x,  ioPts[3].r2xN_x);
			tr_arm(16u, ioPts[0].r2xN_y,  ioPts[1].r2xN_y,  ioPts[2].r2xN_y,  ioPts[3].r2xN_y);
			tr_arm(20u, ioPts[0].r2xN_z,  ioPts[1].r2xN_z,  ioPts[2].r2xN_z,  ioPts[3].r2xN_z);
			tr_arm(36u, ioPts[0].r2xT1_x, ioPts[1].r2xT1_x, ioPts[2].r2xT1_x, ioPts[3].r2xT1_x);
			tr_arm(40u, ioPts[0].r2xT1_y, ioPts[1].r2xT1_y, ioPts[2].r2xT1_y, ioPts[3].r2xT1_y);
			tr_arm(44u, ioPts[0].r2xT1_z, ioPts[1].r2xT1_z, ioPts[2].r2xT1_z, ioPts[3].r2xT1_z);
			tr_arm(60u, ioPts[0].r2xT2_x, ioPts[1].r2xT2_x, ioPts[2].r2xT2_x, ioPts[3].r2xT2_x);
			tr_arm(64u, ioPts[0].r2xT2_y, ioPts[1].r2xT2_y, ioPts[2].r2xT2_y, ioPts[3].r2xT2_y);
			tr_arm(68u, ioPts[0].r2xT2_z, ioPts[1].r2xT2_z, ioPts[2].r2xT2_z, ioPts[3].r2xT2_z);
		}
	}
	else
	{
		__m128i bo = iz0;
		for (uint32 i = 0; i < max_np; ++i)
		{
			PlayForgeSimdPointIso &pt = ioPts[i];
			PlayForgeStore4Floats(pt.effMassN,  gsrcs[0]->effMassN[i],  gsrcs[1]->effMassN[i],  gsrcs[2]->effMassN[i],  gsrcs[3]->effMassN[i]);
			const __m128 vb = _mm_set_ps(gsrcs[3]->biasN[i], gsrcs[2]->biasN[i], gsrcs[1]->biasN[i], gsrcs[0]->biasN[i]);
			_mm_storeu_ps(pt.biasN, vb);
			bo = _mm_or_si128(bo, _mm_castps_si128(vb));
			PlayForgeStore4Floats(pt.effMassF1, gsrcs[0]->effMassF1[i], gsrcs[1]->effMassF1[i], gsrcs[2]->effMassF1[i], gsrcs[3]->effMassF1[i]);
			PlayForgeStore4Floats(pt.effMassF2, gsrcs[0]->effMassF2[i], gsrcs[1]->effMassF2[i], gsrcs[2]->effMassF2[i], gsrcs[3]->effMassF2[i]);
			_mm_storeu_ps(pt.lambdaN, vz);
			_mm_storeu_ps(pt.lambdaF1, vz);
			_mm_storeu_ps(pt.lambdaF2, vz);
			auto st_arm = [&](uint32 off, uint16 *dst)
			{
				PlayForgeStore4U16(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
			};
			auto st_arm_neg = [&](uint32 off, uint16 *dst)
			{
				PlayForgeStore4U16Neg(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
			};
			if (c_is_sd)
			{
				st_arm_neg(12u, pt.r1xN_x);  st_arm_neg(16u, pt.r1xN_y);  st_arm_neg(20u, pt.r1xN_z);
				st_arm_neg(36u, pt.r1xT1_x); st_arm_neg(40u, pt.r1xT1_y); st_arm_neg(44u, pt.r1xT1_z);
				st_arm_neg(60u, pt.r1xT2_x); st_arm_neg(64u, pt.r1xT2_y); st_arm_neg(68u, pt.r1xT2_z);
			}
			else
			{
				st_arm(0u,  pt.r1xN_x);  st_arm(4u,  pt.r1xN_y);  st_arm(8u,  pt.r1xN_z);
				st_arm(24u, pt.r1xT1_x); st_arm(28u, pt.r1xT1_y); st_arm(32u, pt.r1xT1_z);
				st_arm(48u, pt.r1xT2_x); st_arm(52u, pt.r1xT2_y); st_arm(56u, pt.r1xT2_z);
			}
			if (c_is_dd)
			{
				st_arm(12u, pt.r2xN_x);  st_arm(16u, pt.r2xN_y);  st_arm(20u, pt.r2xN_z);
				st_arm(36u, pt.r2xT1_x); st_arm(40u, pt.r2xT1_y); st_arm(44u, pt.r2xT1_z);
				st_arm(60u, pt.r2xT2_x); st_arm(64u, pt.r2xT2_y); st_arm(68u, pt.r2xT2_z);
			}
		}
		ioBatch.allZeroBias = (_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(bo, bm), iz0)) == 0xFFFF) ? 1u : 0u;
	}
#endif
	ioBatch.allPoseStatic &= ~uint8(2u);
}
#endif

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE void ContactConstraintManager::TemplatedCalculateFrictionAndNonPenetrationConstraintProperties(ContactConstraint &ioConstraint, const ContactSettings &inSettings, float inDeltaTime, Vec3Arg inGravity, RMat44Arg inTransformBody1, RMat44Arg inTransformBody2, const Body &inBody1, const Body &inBody2)
{
	static_assert(offsetof(AxisConstraintPart, mR1PlusUxAxis) == 0
		&& offsetof(AxisConstraintPart, mR2xAxis) == 12
		&& offsetof(AxisConstraintPart, mInvI1_R1PlusUxAxis) == 24
		&& offsetof(AxisConstraintPart, mInvI2_R2xAxis) == 36
		&& offsetof(AxisConstraintPart, mEffectiveMass) == 48,
		"PlayForgeStoreFloat3Unsafe16 requires contiguous AxisConstraintPart layout");
	// Calculate tangents
	Vec3 t1, t2;
	ioConstraint.GetTangents(t1, t2);
	Vec3 ws_normal = ioConstraint.GetWorldSpaceNormal();
	float min_velocity_for_restitution = mPhysicsSettings.mMinVelocityForRestitution;
	// PlayForge v7-2: Dynamic bodies never hold MeshShape; read cached 1-byte flag from Body padding (zero cold GetShape() derefs!)
	bool is_mesh_contact = false;
	if constexpr (Type1 != EMotionType::Dynamic)
		is_mesh_contact |= inBody1.IsCachedMeshShape();
	if constexpr (Type2 != EMotionType::Dynamic)
		is_mesh_contact |= inBody2.IsCachedMeshShape();
	if (is_mesh_contact && !mHasMeshContact.load(memory_order_relaxed))
		mHasMeshContact.store(true, memory_order_relaxed);
	const bool stage10_baumgarte = ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0) && !is_mesh_contact && !mPrevStepHasMeshContact;
	const float pf_pen_slop = mPhysicsSettings.mPenetrationSlop;
	const float pf_baumgarte_rate = stage10_baumgarte ? (mPhysicsSettings.mBaumgarte / inDeltaTime) : 0.0f;

	// Stage 8C-2: Isotropic scalar-invI fast-path (eliminates 2x GetInverseInertiaForRotation + 24x Multiply3x3 per contact)
	if ((g_playforge_stage8_flags.load(std::memory_order_relaxed) & 32) != 0)
	{
		float iso1 = 0.0f, iso2 = 0.0f;
		bool ok1 = true, ok2 = true;
		if constexpr (Type1 == EMotionType::Dynamic)
		{
			iso1 = sTryGetIsoInvI(inBody1, inSettings.mInvInertiaScale1);
			ok1 = (iso1 > 0.0f);
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			iso2 = sTryGetIsoInvI(inBody2, inSettings.mInvInertiaScale2);
			ok2 = (iso2 > 0.0f);
		}
		if (ok1 && ok2)
		{
			if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 32) != 0)
			{
				// Stage 9B-3 / Stage 11D / v6 / v7-2: Reuse transform translations (already in registers) + SIMD splats + deferred invI*rxAxis stores
				const RVec3 com1 = inTransformBody1.GetTranslation();
				const RVec3 com2 = inTransformBody2.GetTranslation();
				const Vec3 d_com = Vec3(com2 - com1);
				const bool use_stage11d = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 8) != 0;
				const float inv_m1 = ioConstraint.mInvMass1;
				const float inv_m2 = ioConstraint.mInvMass2;
				const float inv_m_sum = ((Type1 == EMotionType::Dynamic) ? inv_m1 : 0.0f) + ((Type2 == EMotionType::Dynamic) ? inv_m2 : 0.0f);
				const float inv_dt = 1.0f / inDeltaTime;
				const bool has_friction = inSettings.mCombinedFriction > 0.0f;
				const bool has_surf_vel = has_friction && (inSettings.mRelativeLinearSurfaceVelocity != Vec3::sZero() || inSettings.mRelativeAngularSurfaceVelocity != Vec3::sZero());
				const bool has_restitution = inSettings.mCombinedRestitution > 0.0f;

				// PlayForge v5/v6: 4-wide SIMD SoA contact Jacobian setup for 4-point isotropic contacts (95%+ of stacked box/pyramid contacts)
				// Computes all 4 points in parallel (0 cross-product shuffles, direct SIMD splats, 3 vector reciprocals, deferred invI*rx stores)
				if (use_stage11d && ioConstraint.mContactPoints.size() == 4 && has_friction && !has_surf_vel && !has_restitution && inv_m_sum > 0.0f)
				{
					WorldContactPoint *wcps = ioConstraint.mContactPoints.data();
					// Load & transpose 4x3 local positions on body 1 and body 2 into 4-wide SoA (x, y, z)
					const Mat44 p1_t = Mat44(
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[0].mContactPoint->mPosition1)),
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[1].mContactPoint->mPosition1)),
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[2].mContactPoint->mPosition1)),
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[3].mContactPoint->mPosition1))).Transposed();
					const Vec4 p1x = p1_t.GetColumn4(0), p1y = p1_t.GetColumn4(1), p1z = p1_t.GetColumn4(2);

					const Mat44 p2_t = Mat44(
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[0].mContactPoint->mPosition2)),
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[1].mContactPoint->mPosition2)),
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[2].mContactPoint->mPosition2)),
						Vec4(Vec3::sLoadFloat3Unsafe(wcps[3].mContactPoint->mPosition2))).Transposed();
					const Vec4 p2x = p2_t.GetColumn4(0), p2y = p2_t.GetColumn4(1), p2z = p2_t.GetColumn4(2);

					// Rotate all 4 points by R1 and R2 using pure SIMD splats (zero scalar extract/broadcast roundtrips)
					const Vec4 r1c0 = inTransformBody1.GetColumn4(0), r1c1 = inTransformBody1.GetColumn4(1), r1c2 = inTransformBody1.GetColumn4(2);
					const Vec4 v1x = r1c0.SplatX() * p1x + r1c1.SplatX() * p1y + r1c2.SplatX() * p1z;
					const Vec4 v1y = r1c0.SplatY() * p1x + r1c1.SplatY() * p1y + r1c2.SplatY() * p1z;
					const Vec4 v1z = r1c0.SplatZ() * p1x + r1c1.SplatZ() * p1y + r1c2.SplatZ() * p1z;

					const Vec4 r2c0 = inTransformBody2.GetColumn4(0), r2c1 = inTransformBody2.GetColumn4(1), r2c2 = inTransformBody2.GetColumn4(2);
					const Vec4 dc4(d_com);
					const Vec4 dcx = dc4.SplatX(), dcy = dc4.SplatY(), dcz = dc4.SplatZ();
					const Vec4 v2x = dcx + r2c0.SplatX() * p2x + r2c1.SplatX() * p2y + r2c2.SplatX() * p2z;
					const Vec4 v2y = dcy + r2c0.SplatY() * p2x + r2c1.SplatY() * p2y + r2c2.SplatY() * p2z;
					const Vec4 v2z = dcz + r2c0.SplatZ() * p2x + r2c1.SplatZ() * p2y + r2c2.SplatZ() * p2z;

					const Vec4 half = Vec4::sReplicate(0.5f);
					const Vec4 r1x = half * (v1x + v2x), r1y = half * (v1y + v2y), r1z = half * (v1z + v2z);
					const Vec4 r2x = r1x - dcx, r2y = r1y - dcy, r2z = r1z - dcz;

					const Vec4 n4(ws_normal);
					const Vec4 nx = n4.SplatX(), ny = n4.SplatY(), nz = n4.SplatZ();
					const Vec4 pen = (v1x - v2x) * nx + (v1y - v2y) * ny + (v1z - v2z) * nz;
					Vec4 nbias = Vec4::sMax(Vec4::sZero(), -pen * Vec4::sReplicate(inv_dt));
					Vec4 split_bvel = Vec4::sZero();
					bool any_split = false;
					if (pf_baumgarte_rate > 0.0f)
					{
						const Vec4 excess = pen - Vec4::sReplicate(pf_pen_slop);
						const UVec4 has_ex = Vec4::sGreater(excess, Vec4::sZero());
						if (has_ex.TestAnyTrue())
						{
							const Vec4 total_bv = Vec4::sMin(Vec4::sMax(Vec4::sZero(), excess * Vec4::sReplicate(pf_baumgarte_rate)), Vec4::sReplicate(4.0f));
							const Vec4 vel_bv = Vec4::sMin(total_bv, Vec4::sReplicate(sGetPlayForgeVelBiasCap()));
							nbias = Vec4::sSelect(nbias, Vec4::sMin(nbias, -vel_bv), has_ex);
							split_bvel = total_bv - vel_bv;
							any_split = Vec4::sGreater(split_bvel, Vec4::sZero()).TestAnyTrue();
						}
					}

					const Vec4 t1_4(t1), t2_4(t2);
					const Vec4 t1x = t1_4.SplatX(), t1y = t1_4.SplatY(), t1z = t1_4.SplatZ();
					const Vec4 t2x = t2_4.SplatX(), t2y = t2_4.SplatY(), t2z = t2_4.SplatZ();
					const Vec4 v_zero = Vec4::sZero();
					const Vec4 v_invm = Vec4::sReplicate(inv_m_sum);
					const Vec4 v_iso1 = Vec4::sReplicate(iso1);
					const Vec4 v_iso2 = Vec4::sReplicate(iso2);

					// PlayForge v6: Defer mInvI1_R1PlusUxAxis / mInvI2_R2xAxis writes when isotropic solver consumes mR1PlusUxAxis directly
					// (saves 6 Mat44::Transposed() + 24 vector muls + 384B dead stores per contact = 3.5 MB/frame on #34!)
					const bool defer_inv_i = (inSettings.mInvInertiaScale1 == 1.0f && inSettings.mInvInertiaScale2 == 1.0f);
					if (defer_inv_i)
						ioConstraint.mQuietStaticMask |= uint8(0x80u);

					auto emit_axis4 = [&](auto has_bias_tag, Vec4Arg ax, Vec4Arg ay, Vec4Arg az, Vec4Arg bias, AxisConstraintPart WorldContactPoint::*part_ptr) {
						constexpr bool cHasBias = decltype(has_bias_tag)::value;
						Vec4 inv_eff = v_invm;
						Vec4 c1x = v_zero, c1y = v_zero, c1z = v_zero;
						Vec4 c2x = v_zero, c2y = v_zero, c2z = v_zero;
						if constexpr (Type1 != EMotionType::Static)
						{
							c1x = r1y * az - r1z * ay;
							c1y = r1z * ax - r1x * az;
							c1z = r1x * ay - r1y * ax;
							const Mat44 m1 = Mat44(c1x, c1y, c1z, v_zero).Transposed();
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(0), &(wcps[0].*part_ptr).mR1PlusUxAxis);
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(1), &(wcps[1].*part_ptr).mR1PlusUxAxis);
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(2), &(wcps[2].*part_ptr).mR1PlusUxAxis);
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(3), &(wcps[3].*part_ptr).mR1PlusUxAxis);
							if constexpr (Type1 == EMotionType::Dynamic)
								inv_eff += v_iso1 * (c1x * c1x + c1y * c1y + c1z * c1z);
						}
						if constexpr (Type2 != EMotionType::Static)
						{
							c2x = r2y * az - r2z * ay;
							c2y = r2z * ax - r2x * az;
							c2z = r2x * ay - r2y * ax;
							const Mat44 m2 = Mat44(c2x, c2y, c2z, v_zero).Transposed();
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(0), &(wcps[0].*part_ptr).mR2xAxis);
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(1), &(wcps[1].*part_ptr).mR2xAxis);
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(2), &(wcps[2].*part_ptr).mR2xAxis);
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(3), &(wcps[3].*part_ptr).mR2xAxis);
							if constexpr (Type2 == EMotionType::Dynamic)
								inv_eff += v_iso2 * (c2x * c2x + c2y * c2y + c2z * c2z);
						}
						if (!defer_inv_i)
						{
							if constexpr (Type1 == EMotionType::Dynamic)
							{
								const Mat44 mi1 = Mat44(c1x * v_iso1, c1y * v_iso1, c1z * v_iso1, v_zero).Transposed();
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(0), &(wcps[0].*part_ptr).mInvI1_R1PlusUxAxis);
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(1), &(wcps[1].*part_ptr).mInvI1_R1PlusUxAxis);
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(2), &(wcps[2].*part_ptr).mInvI1_R1PlusUxAxis);
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(3), &(wcps[3].*part_ptr).mInvI1_R1PlusUxAxis);
							}
							if constexpr (Type2 == EMotionType::Dynamic)
							{
								const Mat44 mi2 = Mat44(c2x * v_iso2, c2y * v_iso2, c2z * v_iso2, v_zero).Transposed();
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(0), &(wcps[0].*part_ptr).mInvI2_R2xAxis);
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(1), &(wcps[1].*part_ptr).mInvI2_R2xAxis);
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(2), &(wcps[2].*part_ptr).mInvI2_R2xAxis);
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(3), &(wcps[3].*part_ptr).mInvI2_R2xAxis);
							}
						}
						const Vec4 eff = PlayForgeFastRcp4(inv_eff);
						alignas(16) float eff_arr[4];
						eff.StoreFloat4(reinterpret_cast<Float4 *>(eff_arr));
						if constexpr (cHasBias)
						{
							alignas(16) float bias_arr[4];
							bias.StoreFloat4(reinterpret_cast<Float4 *>(bias_arr));
							for (int k = 0; k < 4; ++k)
							{
								AxisConstraintPart &part = wcps[k].*part_ptr;
								part.mEffectiveMass = eff_arr[k];
								part.mSpringPart.CalculateSpringPropertiesWithBias(bias_arr[k]);
							}
						}
						else
						{
							for (int k = 0; k < 4; ++k)
							{
								AxisConstraintPart &part = wcps[k].*part_ptr;
								part.mEffectiveMass = eff_arr[k];
								part.mSpringPart.CalculateSpringPropertiesWithBias(0.0f);
							}
						}
					};

					emit_axis4(std::true_type {}, nx, ny, nz, nbias, &WorldContactPoint::mNonPenetrationConstraint);
					if (any_split)
					{
						alignas(16) float sb[4];
						split_bvel.StoreFloat4(reinterpret_cast<Float4 *>(sb));
						const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
						for (int k = 0; k < 4; ++k)
						{
							if (sb[k] > 0.0f)
							{
								const AxisConstraintPart &np = wcps[k].mNonPenetrationConstraint;
								const Vec3 r1n = Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis);
								const Vec3 r2n = Vec3::sLoadFloat3Unsafe(np.mR2xAxis);
								PushSplitImpulsePoint(&inBody1, &inBody2, dm, ws_normal, inv_m1, inv_m2, r1n, r2n, r1n * iso1, r2n * iso2, np.mEffectiveMass, sb[k]);
							}
						}
					}
					emit_axis4(std::false_type {}, t1x, t1y, t1z, v_zero, &WorldContactPoint::mFrictionConstraint1);
					emit_axis4(std::false_type {}, t2x, t2y, t2z, v_zero, &WorldContactPoint::mFrictionConstraint2);
					return;
				}

				const MotionProperties *mp1 = (Type1 != EMotionType::Static) ? inBody1.GetMotionPropertiesUnchecked() : nullptr;
				const MotionProperties *mp2 = (Type2 != EMotionType::Static) ? inBody2.GetMotionPropertiesUnchecked() : nullptr;
				Vec3 v1 = Vec3::sZero(), w1 = Vec3::sZero(), v2 = Vec3::sZero(), w2 = Vec3::sZero();
				if (has_restitution)
				{
					if constexpr (Type1 != EMotionType::Static) { v1 = mp1->GetLinearVelocity(); w1 = mp1->GetAngularVelocity(); }
					if constexpr (Type2 != EMotionType::Static) { v2 = mp2->GetLinearVelocity(); w2 = mp2->GetAngularVelocity(); }
				}

				const bool defer_inv_i_scalar = use_stage11d && has_friction && !has_surf_vel && inv_m_sum > 0.0f
					&& inSettings.mInvInertiaScale1 == 1.0f && inSettings.mInvInertiaScale2 == 1.0f;
				if (defer_inv_i_scalar)
					ioConstraint.mQuietStaticMask |= uint8(0x80u);

				for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
				{
					Vec3 r1, r2;
					float penetration;
					if (use_stage11d)
					{
						const Vec3 v1_rel = inTransformBody1.Multiply3x3(Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition1));
						const Vec3 v2_rel = d_com + inTransformBody2.Multiply3x3(Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition2));
						r1 = 0.5f * (v1_rel + v2_rel);
						r2 = r1 - d_com;
						penetration = (v1_rel - v2_rel).Dot(ws_normal);
					}
					else
					{
						const RVec3 p1 = inTransformBody1 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition1);
						const RVec3 p2 = inTransformBody2 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition2);
						const RVec3 p = 0.5_r * (p1 + p2);
						r1 = Vec3(p - com1);
						r2 = Vec3(p - com2);
						penetration = Vec3(p1 - p2).Dot(ws_normal);
					}
					const float spec_bias = max(0.0f, -penetration * inv_dt);
					float normal_bias = spec_bias;
					if (has_restitution)
					{
						Vec3 rel_v;
						if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
							rel_v = (v2 + w2.Cross(r2)) - (v1 + w1.Cross(r1));
						else if constexpr (Type1 != EMotionType::Static)
							rel_v = -(v1 + w1.Cross(r1));
						else
							rel_v = v2 + w2.Cross(r2);
						const float nv = rel_v.Dot(ws_normal);
						if (nv < -min_velocity_for_restitution && nv < -spec_bias)
						{
							Vec3 rel_acc;
							if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
								rel_acc = inGravity * (mp2->GetGravityFactor() - mp1->GetGravityFactor());
							else if constexpr (Type1 != EMotionType::Static)
								rel_acc = -inGravity * mp1->GetGravityFactor();
							else
								rel_acc = inGravity * mp2->GetGravityFactor();
							if constexpr (Type1 == EMotionType::Dynamic)
								rel_acc -= mp1->GetAccumulatedForce() * mp1->GetInverseMass();
							if constexpr (Type2 == EMotionType::Dynamic)
								rel_acc += mp2->GetAccumulatedForce() * mp2->GetInverseMass();
							const float fdv = min(0.0f, rel_acc.Dot(ws_normal) * inDeltaTime);
							normal_bias = inSettings.mCombinedRestitution * (nv - fdv);
						}
					}
					float split_pen_bias = 0.0f;
					if (pf_baumgarte_rate > 0.0f && penetration > pf_pen_slop)
					{
						const float total_bv = min((penetration - pf_pen_slop) * pf_baumgarte_rate, 4.0f);
						const float vel_bv = min(total_bv, sGetPlayForgeVelBiasCap());
						normal_bias = min(normal_bias, -vel_bv);
						split_pen_bias = total_bv - vel_bv;
					}

					// Normal Jacobian
					float inv_eff_n = inv_m_sum;
					if constexpr (Type1 != EMotionType::Static)
					{
						const Vec3 r1xN = r1.Cross(ws_normal);
						r1xN.StoreFloat3(&wcp.mNonPenetrationConstraint.mR1PlusUxAxis);
						if constexpr (Type1 == EMotionType::Dynamic)
						{
							if (!defer_inv_i_scalar)
								(r1xN * iso1).StoreFloat3(&wcp.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis);
							inv_eff_n += iso1 * r1xN.LengthSq();
						}
					}
					if constexpr (Type2 != EMotionType::Static)
					{
						const Vec3 r2xN = r2.Cross(ws_normal);
						r2xN.StoreFloat3(&wcp.mNonPenetrationConstraint.mR2xAxis);
						if constexpr (Type2 == EMotionType::Dynamic)
						{
							if (!defer_inv_i_scalar)
								(r2xN * iso2).StoreFloat3(&wcp.mNonPenetrationConstraint.mInvI2_R2xAxis);
							inv_eff_n += iso2 * r2xN.LengthSq();
						}
					}

					if (has_friction)
					{
						float inv_eff_f1 = inv_m_sum;
						float inv_eff_f2 = inv_m_sum;
						if constexpr (Type1 != EMotionType::Static)
						{
							const Vec3 r1xT1 = r1.Cross(t1);
							const Vec3 r1xT2 = r1.Cross(t2);
							r1xT1.StoreFloat3(&wcp.mFrictionConstraint1.mR1PlusUxAxis);
							r1xT2.StoreFloat3(&wcp.mFrictionConstraint2.mR1PlusUxAxis);
							if constexpr (Type1 == EMotionType::Dynamic)
							{
								if (!defer_inv_i_scalar)
								{
									(r1xT1 * iso1).StoreFloat3(&wcp.mFrictionConstraint1.mInvI1_R1PlusUxAxis);
									(r1xT2 * iso1).StoreFloat3(&wcp.mFrictionConstraint2.mInvI1_R1PlusUxAxis);
								}
								inv_eff_f1 += iso1 * r1xT1.LengthSq();
								inv_eff_f2 += iso1 * r1xT2.LengthSq();
							}
						}
						if constexpr (Type2 != EMotionType::Static)
						{
							const Vec3 r2xT1 = r2.Cross(t1);
							const Vec3 r2xT2 = r2.Cross(t2);
							r2xT1.StoreFloat3(&wcp.mFrictionConstraint1.mR2xAxis);
							r2xT2.StoreFloat3(&wcp.mFrictionConstraint2.mR2xAxis);
							if constexpr (Type2 == EMotionType::Dynamic)
							{
								if (!defer_inv_i_scalar)
								{
									(r2xT1 * iso2).StoreFloat3(&wcp.mFrictionConstraint1.mInvI2_R2xAxis);
									(r2xT2 * iso2).StoreFloat3(&wcp.mFrictionConstraint2.mInvI2_R2xAxis);
								}
								inv_eff_f1 += iso2 * r2xT1.LengthSq();
								inv_eff_f2 += iso2 * r2xT2.LengthSq();
							}
						}

						// Single 4-lane SIMD reciprocal (Stage 11D: 4-cycle NR rcp vs 14-cycle divps)
						const Vec4 inv_v(inv_eff_n, inv_eff_f1, inv_eff_f2, 1.0f);
						const Vec4 eff_v = use_stage11d ? PlayForgeFastRcp4(inv_v) : (Vec4::sReplicate(1.0f) / inv_v);

						if (inv_eff_n == 0.0f) wcp.mNonPenetrationConstraint.Deactivate();
						else
						{
							wcp.mNonPenetrationConstraint.mEffectiveMass = eff_v.GetX();
							wcp.mNonPenetrationConstraint.mSpringPart.CalculateSpringPropertiesWithBias(normal_bias);
						}

						float sv1 = 0.0f, sv2 = 0.0f;
						if (has_surf_vel)
						{
							const Vec3 ws_sv = inSettings.mRelativeLinearSurfaceVelocity + inSettings.mRelativeAngularSurfaceVelocity.Cross(r1);
							sv1 = t1.Dot(ws_sv);
							sv2 = t2.Dot(ws_sv);
						}
						if (inv_eff_f1 == 0.0f) wcp.mFrictionConstraint1.Deactivate();
						else
						{
							wcp.mFrictionConstraint1.mEffectiveMass = eff_v.GetY();
							wcp.mFrictionConstraint1.mSpringPart.CalculateSpringPropertiesWithBias(sv1);
						}
						if (inv_eff_f2 == 0.0f) wcp.mFrictionConstraint2.Deactivate();
						else
						{
							wcp.mFrictionConstraint2.mEffectiveMass = eff_v.GetZ();
							wcp.mFrictionConstraint2.mSpringPart.CalculateSpringPropertiesWithBias(sv2);
						}
					}
					else
					{
						if (inv_eff_n == 0.0f) wcp.mNonPenetrationConstraint.Deactivate();
						else
						{
							wcp.mNonPenetrationConstraint.mEffectiveMass = 1.0f / inv_eff_n;
							wcp.mNonPenetrationConstraint.mSpringPart.CalculateSpringPropertiesWithBias(normal_bias);
						}
						wcp.mFrictionConstraint1.Deactivate();
						wcp.mFrictionConstraint2.Deactivate();
					}
					if (split_pen_bias > 0.0f)
					{
						const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
						const AxisConstraintPart &np = wcp.mNonPenetrationConstraint;
						const Vec3 r1n = Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis);
						const Vec3 r2n = Vec3::sLoadFloat3Unsafe(np.mR2xAxis);
						PushSplitImpulsePoint(&inBody1, &inBody2, dm, ws_normal, inv_m1, inv_m2, r1n, r2n, r1n * iso1, r2n * iso2, np.mEffectiveMass, split_pen_bias);
					}
				}
				return;
			}

			for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
			{
				RVec3 p1 = inTransformBody1 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition1);
				RVec3 p2 = inTransformBody2 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition2);
				float split_pb = 0.0f;
				wcp.TemplatedCalculateFrictionAndNonPenetrationConstraintPropertiesIso<Type1, Type2>(inDeltaTime, inGravity, inBody1, inBody2, ioConstraint.mInvMass1, ioConstraint.mInvMass2, iso1, iso2, p1, p2, ws_normal, t1, t2, inSettings, min_velocity_for_restitution, pf_pen_slop, pf_baumgarte_rate, &split_pb);
				if (split_pb > 0.0f)
				{
					const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
					const AxisConstraintPart &np = wcp.mNonPenetrationConstraint;
					PushSplitImpulsePoint(&inBody1, &inBody2, dm, ws_normal, ioConstraint.mInvMass1, ioConstraint.mInvMass2,
						Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mR2xAxis),
						Vec3::sLoadFloat3Unsafe(np.mInvI1_R1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mInvI2_R2xAxis),
						np.mEffectiveMass, split_pb);
				}
			}
			return;
		}
	}

	// Calculate scaled mass and inertia
	Mat44 inv_i1;
	if constexpr (Type1 == EMotionType::Dynamic)
	{
		const MotionProperties *mp1 = inBody1.GetMotionPropertiesUnchecked();
		inv_i1 = inSettings.mInvInertiaScale1 * mp1->GetInverseInertiaForRotation(inTransformBody1.GetRotation());
	}
	else
	{
		inv_i1 = Mat44::sZero();
	}

	Mat44 inv_i2;
	if constexpr (Type2 == EMotionType::Dynamic)
	{
		const MotionProperties *mp2 = inBody2.GetMotionPropertiesUnchecked();
		inv_i2 = inSettings.mInvInertiaScale2 * mp2->GetInverseInertiaForRotation(inTransformBody2.GetRotation());
	}
	else
	{
		inv_i2 = Mat44::sZero();
	}

	// PlayForge v7-16: 4-wide SIMD SoA contact Jacobian setup for 4-point non-isotropic contacts
	// (convex hulls, toothpicks, rectangular bricks, compounds — replaces 12 scalar 1/inv_eff divisions & 24 scalar Multiply3x3 calls!)
	const bool use_stage11d_gen = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 8) != 0;
	const float inv_m_sum_gen = ((Type1 == EMotionType::Dynamic) ? ioConstraint.mInvMass1 : 0.0f) + ((Type2 == EMotionType::Dynamic) ? ioConstraint.mInvMass2 : 0.0f);
	const bool has_friction_gen = inSettings.mCombinedFriction > 0.0f;
	const bool has_surf_vel_gen = has_friction_gen && (inSettings.mRelativeLinearSurfaceVelocity != Vec3::sZero() || inSettings.mRelativeAngularSurfaceVelocity != Vec3::sZero());
	const bool has_restitution_gen = inSettings.mCombinedRestitution > 0.0f;
	if (use_stage11d_gen && ioConstraint.mContactPoints.size() == 4 && has_friction_gen && !has_surf_vel_gen && !has_restitution_gen && inv_m_sum_gen > 0.0f)
	{
		WorldContactPoint *wcps = ioConstraint.mContactPoints.data();
		const RVec3 com1 = inTransformBody1.GetTranslation();
		const RVec3 com2 = inTransformBody2.GetTranslation();
		const Vec3 d_com = Vec3(com2 - com1);
		const float inv_dt = 1.0f / inDeltaTime;

		const Mat44 p1_t = Mat44(
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[0].mContactPoint->mPosition1)),
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[1].mContactPoint->mPosition1)),
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[2].mContactPoint->mPosition1)),
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[3].mContactPoint->mPosition1))).Transposed();
		const Vec4 p1x = p1_t.GetColumn4(0), p1y = p1_t.GetColumn4(1), p1z = p1_t.GetColumn4(2);

		const Mat44 p2_t = Mat44(
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[0].mContactPoint->mPosition2)),
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[1].mContactPoint->mPosition2)),
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[2].mContactPoint->mPosition2)),
			Vec4(Vec3::sLoadFloat3Unsafe(wcps[3].mContactPoint->mPosition2))).Transposed();
		const Vec4 p2x = p2_t.GetColumn4(0), p2y = p2_t.GetColumn4(1), p2z = p2_t.GetColumn4(2);

		const Vec4 r1c0 = inTransformBody1.GetColumn4(0), r1c1 = inTransformBody1.GetColumn4(1), r1c2 = inTransformBody1.GetColumn4(2);
		const Vec4 v1x = r1c0.SplatX() * p1x + r1c1.SplatX() * p1y + r1c2.SplatX() * p1z;
		const Vec4 v1y = r1c0.SplatY() * p1x + r1c1.SplatY() * p1y + r1c2.SplatY() * p1z;
		const Vec4 v1z = r1c0.SplatZ() * p1x + r1c1.SplatZ() * p1y + r1c2.SplatZ() * p1z;

		const Vec4 r2c0 = inTransformBody2.GetColumn4(0), r2c1 = inTransformBody2.GetColumn4(1), r2c2 = inTransformBody2.GetColumn4(2);
		const Vec4 dc4(d_com);
		const Vec4 dcx = dc4.SplatX(), dcy = dc4.SplatY(), dcz = dc4.SplatZ();
		const Vec4 v2x = dcx + r2c0.SplatX() * p2x + r2c1.SplatX() * p2y + r2c2.SplatX() * p2z;
		const Vec4 v2y = dcy + r2c0.SplatY() * p2x + r2c1.SplatY() * p2y + r2c2.SplatY() * p2z;
		const Vec4 v2z = dcz + r2c0.SplatZ() * p2x + r2c1.SplatZ() * p2y + r2c2.SplatZ() * p2z;

		const Vec4 half = Vec4::sReplicate(0.5f);
		const Vec4 r1x = half * (v1x + v2x), r1y = half * (v1y + v2y), r1z = half * (v1z + v2z);
		const Vec4 r2x = r1x - dcx, r2y = r1y - dcy, r2z = r1z - dcz;

		const Vec4 n4(ws_normal);
		const Vec4 nx = n4.SplatX(), ny = n4.SplatY(), nz = n4.SplatZ();
		const Vec4 pen = (v1x - v2x) * nx + (v1y - v2y) * ny + (v1z - v2z) * nz;
		Vec4 nbias = Vec4::sMax(Vec4::sZero(), -pen * Vec4::sReplicate(inv_dt));
		Vec4 split_bvel_gen = Vec4::sZero();
		bool any_split_gen = false;
		if (pf_baumgarte_rate > 0.0f)
		{
			const Vec4 excess = pen - Vec4::sReplicate(pf_pen_slop);
			const UVec4 has_ex = Vec4::sGreater(excess, Vec4::sZero());
			if (has_ex.TestAnyTrue())
			{
				const Vec4 total_bv = Vec4::sMin(Vec4::sMax(Vec4::sZero(), excess * Vec4::sReplicate(pf_baumgarte_rate)), Vec4::sReplicate(4.0f));
				const Vec4 vel_bv = Vec4::sMin(total_bv, Vec4::sReplicate(sGetPlayForgeVelBiasCap()));
				nbias = Vec4::sSelect(nbias, Vec4::sMin(nbias, -vel_bv), has_ex);
				split_bvel_gen = total_bv - vel_bv;
				any_split_gen = Vec4::sGreater(split_bvel_gen, Vec4::sZero()).TestAnyTrue();
			}
		}

		const Vec4 t1_4(t1), t2_4(t2);
		const Vec4 t1x = t1_4.SplatX(), t1y = t1_4.SplatY(), t1z = t1_4.SplatZ();
		const Vec4 t2x = t2_4.SplatX(), t2y = t2_4.SplatY(), t2z = t2_4.SplatZ();
		const Vec4 v_zero = Vec4::sZero();
		const Vec4 v_invm = Vec4::sReplicate(inv_m_sum_gen);

		const Vec4 i1c0 = inv_i1.GetColumn4(0), i1c1 = inv_i1.GetColumn4(1), i1c2 = inv_i1.GetColumn4(2);
		const Vec4 m1_00 = i1c0.SplatX(), m1_01 = i1c1.SplatX(), m1_02 = i1c2.SplatX();
		const Vec4 m1_10 = i1c0.SplatY(), m1_11 = i1c1.SplatY(), m1_12 = i1c2.SplatY();
		const Vec4 m1_20 = i1c0.SplatZ(), m1_21 = i1c1.SplatZ(), m1_22 = i1c2.SplatZ();

		const Vec4 i2c0 = inv_i2.GetColumn4(0), i2c1 = inv_i2.GetColumn4(1), i2c2 = inv_i2.GetColumn4(2);
		const Vec4 m2_00 = i2c0.SplatX(), m2_01 = i2c1.SplatX(), m2_02 = i2c2.SplatX();
		const Vec4 m2_10 = i2c0.SplatY(), m2_11 = i2c1.SplatY(), m2_12 = i2c2.SplatY();
		const Vec4 m2_20 = i2c0.SplatZ(), m2_21 = i2c1.SplatZ(), m2_22 = i2c2.SplatZ();

		auto emit_axis4_gen = [&](auto has_bias_tag, Vec4Arg ax, Vec4Arg ay, Vec4Arg az, Vec4Arg bias, AxisConstraintPart WorldContactPoint::*part_ptr) {
			constexpr bool cHasBias = decltype(has_bias_tag)::value;
			Vec4 inv_eff = v_invm;
			Vec4 c1x = v_zero, c1y = v_zero, c1z = v_zero;
			Vec4 c2x = v_zero, c2y = v_zero, c2z = v_zero;
			// PlayForge v7-26: Strictly ascending offset order for PlayForgeStoreFloat3Unsafe16:
			// mR1PlusUxAxis (0..11) -> mR2xAxis (12..23) -> mInvI1_R1PlusUxAxis (24..35) -> mInvI2_R2xAxis (36..47) -> mEffectiveMass (48..51).
			// Previously mR2xAxis was written AFTER mInvI1_R1PlusUxAxis, clobbering mInvI1_R1PlusUxAxis.x with 0.0f on every 4pt DynDyn Gen contact (#42/#43/#68)!
			if constexpr (Type1 != EMotionType::Static)
			{
				c1x = r1y * az - r1z * ay;
				c1y = r1z * ax - r1x * az;
				c1z = r1x * ay - r1y * ax;
				const Mat44 m1 = Mat44(c1x, c1y, c1z, v_zero).Transposed();
				PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(0), &(wcps[0].*part_ptr).mR1PlusUxAxis);
				PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(1), &(wcps[1].*part_ptr).mR1PlusUxAxis);
				PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(2), &(wcps[2].*part_ptr).mR1PlusUxAxis);
				PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(3), &(wcps[3].*part_ptr).mR1PlusUxAxis);
			}
			if constexpr (Type2 != EMotionType::Static)
			{
				c2x = r2y * az - r2z * ay;
				c2y = r2z * ax - r2x * az;
				c2z = r2x * ay - r2y * ax;
				const Mat44 m2 = Mat44(c2x, c2y, c2z, v_zero).Transposed();
				PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(0), &(wcps[0].*part_ptr).mR2xAxis);
				PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(1), &(wcps[1].*part_ptr).mR2xAxis);
				PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(2), &(wcps[2].*part_ptr).mR2xAxis);
				PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(3), &(wcps[3].*part_ptr).mR2xAxis);
			}
			if constexpr (Type1 == EMotionType::Dynamic)
			{
				const Vec4 ic1x = m1_00 * c1x + m1_01 * c1y + m1_02 * c1z;
				const Vec4 ic1y = m1_10 * c1x + m1_11 * c1y + m1_12 * c1z;
				const Vec4 ic1z = m1_20 * c1x + m1_21 * c1y + m1_22 * c1z;
				inv_eff += c1x * ic1x + c1y * ic1y + c1z * ic1z;
				const Mat44 mi1 = Mat44(ic1x, ic1y, ic1z, v_zero).Transposed();
				PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(0), &(wcps[0].*part_ptr).mInvI1_R1PlusUxAxis);
				PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(1), &(wcps[1].*part_ptr).mInvI1_R1PlusUxAxis);
				PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(2), &(wcps[2].*part_ptr).mInvI1_R1PlusUxAxis);
				PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(3), &(wcps[3].*part_ptr).mInvI1_R1PlusUxAxis);
			}
			if constexpr (Type2 == EMotionType::Dynamic)
			{
				const Vec4 ic2x = m2_00 * c2x + m2_01 * c2y + m2_02 * c2z;
				const Vec4 ic2y = m2_10 * c2x + m2_11 * c2y + m2_12 * c2z;
				const Vec4 ic2z = m2_20 * c2x + m2_21 * c2y + m2_22 * c2z;
				inv_eff += c2x * ic2x + c2y * ic2y + c2z * ic2z;
				const Mat44 mi2 = Mat44(ic2x, ic2y, ic2z, v_zero).Transposed();
				PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(0), &(wcps[0].*part_ptr).mInvI2_R2xAxis);
				PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(1), &(wcps[1].*part_ptr).mInvI2_R2xAxis);
				PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(2), &(wcps[2].*part_ptr).mInvI2_R2xAxis);
				PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(3), &(wcps[3].*part_ptr).mInvI2_R2xAxis);
			}
			const Vec4 eff = PlayForgeFastRcp4(inv_eff);
			alignas(16) float eff_arr[4];
			eff.StoreFloat4(reinterpret_cast<Float4 *>(eff_arr));
			if constexpr (cHasBias)
			{
				alignas(16) float bias_arr[4];
				bias.StoreFloat4(reinterpret_cast<Float4 *>(bias_arr));
				for (int k = 0; k < 4; ++k)
				{
					AxisConstraintPart &part = wcps[k].*part_ptr;
					part.mEffectiveMass = eff_arr[k];
					part.mSpringPart.CalculateSpringPropertiesWithBias(bias_arr[k]);
				}
			}
			else
			{
				for (int k = 0; k < 4; ++k)
				{
					AxisConstraintPart &part = wcps[k].*part_ptr;
					part.mEffectiveMass = eff_arr[k];
					part.mSpringPart.CalculateSpringPropertiesWithBias(0.0f);
				}
			}
		};

		emit_axis4_gen(std::true_type {}, nx, ny, nz, nbias, &WorldContactPoint::mNonPenetrationConstraint);
		if (any_split_gen)
		{
			alignas(16) float sb[4];
			split_bvel_gen.StoreFloat4(reinterpret_cast<Float4 *>(sb));
			const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
			for (int k = 0; k < 4; ++k)
			{
				if (sb[k] > 0.0f)
				{
					const AxisConstraintPart &np = wcps[k].mNonPenetrationConstraint;
					PushSplitImpulsePoint(&inBody1, &inBody2, dm, ws_normal, ioConstraint.mInvMass1, ioConstraint.mInvMass2,
						Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mR2xAxis),
						Vec3::sLoadFloat3Unsafe(np.mInvI1_R1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mInvI2_R2xAxis),
						np.mEffectiveMass, sb[k]);
				}
			}
		}
		emit_axis4_gen(std::false_type {}, t1x, t1y, t1z, v_zero, &WorldContactPoint::mFrictionConstraint1);
		emit_axis4_gen(std::false_type {}, t2x, t2y, t2z, v_zero, &WorldContactPoint::mFrictionConstraint2);
		return;
	}

	// Setup velocity constraint properties
	for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
	{
		RVec3 p1 = inTransformBody1 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition1);
		RVec3 p2 = inTransformBody2 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition2);
		float split_pb = 0.0f;
		wcp.TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<Type1, Type2>(inDeltaTime, inGravity, inBody1, inBody2, ioConstraint.mInvMass1, ioConstraint.mInvMass2, inv_i1, inv_i2, p1, p2, ws_normal, t1, t2, inSettings, min_velocity_for_restitution, pf_pen_slop, pf_baumgarte_rate, &split_pb);
		if (split_pb > 0.0f)
		{
			const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
			const AxisConstraintPart &np = wcp.mNonPenetrationConstraint;
			PushSplitImpulsePoint(&inBody1, &inBody2, dm, ws_normal, ioConstraint.mInvMass1, ioConstraint.mInvMass2,
				Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mR2xAxis),
				Vec3::sLoadFloat3Unsafe(np.mInvI1_R1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mInvI2_R2xAxis),
				np.mEffectiveMass, split_pb);
		}
	}
}

inline void ContactConstraintManager::CalculateFrictionAndNonPenetrationConstraintProperties(ContactConstraint &ioConstraint, const ContactSettings &inSettings, float inDeltaTime, Vec3Arg inGravity, RMat44Arg inTransformBody1, RMat44Arg inTransformBody2, const Body &inBody1, const Body &inBody2)
{
	// Dispatch to the correct templated form (Stage 5B-2: respects quiet-static sleeping bodies)
	switch (ioConstraint.GetEffectiveMotionType1())
	{
	case EMotionType::Dynamic:
		switch (ioConstraint.GetEffectiveMotionType2())
		{
		case EMotionType::Dynamic:
			TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<EMotionType::Dynamic, EMotionType::Dynamic>(ioConstraint, inSettings, inDeltaTime, inGravity, inTransformBody1, inTransformBody2, inBody1, inBody2);
			break;

		case EMotionType::Kinematic:
			TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<EMotionType::Dynamic, EMotionType::Kinematic>(ioConstraint, inSettings, inDeltaTime, inGravity, inTransformBody1, inTransformBody2, inBody1, inBody2);
			break;

		case EMotionType::Static:
			TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<EMotionType::Dynamic, EMotionType::Static>(ioConstraint, inSettings, inDeltaTime, inGravity, inTransformBody1, inTransformBody2, inBody1, inBody2);
			break;

		default:
			JPH_ASSERT(false);
			break;
		}
		break;

	case EMotionType::Kinematic:
		JPH_ASSERT(ioConstraint.GetEffectiveMotionType2() == EMotionType::Dynamic);
		TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<EMotionType::Kinematic, EMotionType::Dynamic>(ioConstraint, inSettings, inDeltaTime, inGravity, inTransformBody1, inTransformBody2, inBody1, inBody2);
		break;

	case EMotionType::Static:
		JPH_ASSERT(ioConstraint.GetEffectiveMotionType2() == EMotionType::Dynamic);
		TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<EMotionType::Static, EMotionType::Dynamic>(ioConstraint, inSettings, inDeltaTime, inGravity, inTransformBody1, inTransformBody2, inBody1, inBody2);
		break;

	default:
		JPH_ASSERT(false);
		break;
	}
}

uint32 ContactConstraintManager::AllocateConstraintIndex(ContactAllocator &ioContactAllocator)
{
	if ((g_playforge_stage8_flags.load(std::memory_order_relaxed) & 128) == 0)
		return mNumConstraints.fetch_add(1u, memory_order_relaxed);

	if (ioContactAllocator.mConstraintSlotCur >= ioContactAllocator.mConstraintSlotEnd)
	{
		static constexpr uint32 cConstraintChunkSize = 32u;
		const uint32 base = mNumConstraints.fetch_add(cConstraintChunkSize, memory_order_relaxed);
		if (base >= mStepMaxConstraints)
			return mStepMaxConstraints;
		ioContactAllocator.mConstraintSlotCur = base;
		ioContactAllocator.mConstraintSlotEnd = min<uint32>(base + cConstraintChunkSize, mStepMaxConstraints);
	}
	return ioContactAllocator.mConstraintSlotCur++;
}

void ContactConstraintManager::FinalizeContactAllocator(ContactAllocator &ioContactAllocator)
{
	if (ioContactAllocator.mConstraintSlotCur < ioContactAllocator.mConstraintSlotEnd)
	{
		IslandBuilder *ib = mUpdateContext->mIslandBuilder;
		PersistentContactEntry *rec = mRecordPersistentContacts ? mCurrPersistentContacts.data() : nullptr;
		for (uint32 s = ioContactAllocator.mConstraintSlotCur; s < ioContactAllocator.mConstraintSlotEnd; ++s)
		{
			ib->LinkContact(s, Body::cInactiveIndex, Body::cInactiveIndex);
			if (rec != nullptr)
				rec[s].mBody1 = BodyID();
		}
		ioContactAllocator.mConstraintSlotCur = ioContactAllocator.mConstraintSlotEnd;
	}
}

bool ContactConstraintManager::ReplayPoseStaticContact(ContactAllocator &ioContactAllocator, Body &inBody1, Body &inBody2, const PersistentContactEntry &inEntry)
{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	const uint32 gidx = inEntry.mGeomIdx & cEntryGeomMask;
	if (!mInPlaceCacheActive || mContactListener != nullptr || mStepHasCCDBodies
		|| mCompactIso == nullptr || mCachedIsoGeomGen == 0u || mCachedIsoGeomCap == 0u
		|| inEntry.mGeomIdx == cInvalidIsoGeomIdx || gidx >= mCachedIsoGeomCap || inEntry.mCbpPtr == nullptr
		|| mUpdateContext->mStepDeltaTime != mCachedIsoGeomDeltaTime
		|| mPrevStepHasMeshContact != mCachedIsoGeomMeshFlag
		|| mCombineFrictionMode == ECombineMode::Custom
		|| mCombineRestitutionMode == ECombineMode::Custom
		|| inBody1.IsSensor() || inBody2.IsSensor())
		return false;

	const CachedIsoGeom &geom = mCachedIsoGeoms[gidx];
	const uint8 cur_quiet = uint8(((!ioContactAllocator.mQuietStaticBodyID.IsInvalid() && inBody1.GetID() == ioContactAllocator.mQuietStaticBodyID) ? 1u : 0u)
		| ((!ioContactAllocator.mQuietStaticBodyID.IsInvalid() && inBody2.GetID() == ioContactAllocator.mQuietStaticBodyID) ? 2u : 0u));
	if (geom.mGen != mCachedIsoGeomGen
		|| geom.mManifoldHandle != inEntry.mManifoldHandle
		|| geom.mBody1ID != inBody1.GetID().GetIndexAndSequenceNumber()
		|| geom.mBody2ID != inBody2.GetID().GetIndexAndSequenceNumber()
		|| geom.mBody1Ver != inBody1.GetPoseVersion()
		|| geom.mBody2Ver != inBody2.GetPoseVersion()
		|| geom.mQuietMask != cur_quiet)
		return false;

	ManifoldCache &write_cache = mCache[mCacheWriteIdx];
	MKeyValue *live_kv = write_cache.FromHandleLive(inEntry.mManifoldHandle);
	CachedManifold *cm = &live_kv->GetValue();
	const uint32 np_c = cm->mNumContactPoints;
	if (cm->mNextWithSameBodyPair != ManifoldMap::cInvalidHandle || cm->mCachedIsoGeomIdx != gidx || np_c < 1u || np_c > 4u || geom.mNumPoints != np_c)
		return false;

	CachedBodyPair *cbp = reinterpret_cast<CachedBodyPair *>(inEntry.mCbpPtr);
	cbp->mStepTag = mInPlaceStepCounter;
	const uint16 cur_mf_tag = uint16((mInPlaceStepCounter & 0x3FFFu) << 2);
	cm->mFlags.store(uint16(cur_mf_tag | uint16(CachedManifold::EFlags::ContactPersisted)), memory_order_relaxed);

	uint32 constraint_idx = AllocateConstraintIndex(ioContactAllocator);
	if (constraint_idx >= mStepMaxConstraints)
	{
		ioContactAllocator.mErrors |= EPhysicsUpdateError::ContactConstraintsFull;
		return true;
	}

	ioContactAllocator.mNumContactPoints += np_c;
	const SubShapeIDPair &input_key = live_kv->GetKey();
	CompactIsoContact &cc = mCompactIso[constraint_idx];
	cc.mBody1 = &inBody1;
	cc.mBody2 = &inBody2;
	cc.mCachedPtsBase = &cm->mContactPoints[0];
	cc.mSortKey = MakeSpatialSortKey(inBody1, inBody2, input_key.GetSubShapeID1(), input_key.GetSubShapeID2(), 0ull);
	cc.mWorldSpaceNormal = geom.mWorldSpaceNormal;
	cc.mCombinedFriction = geom.mCombinedFriction;
	cc.mInvMass1 = geom.mInvMass1;
	cc.mInvMass2 = geom.mInvMass2;
	cc.mNumPoints = uint8(np_c);
	cc.mQuietStaticMask = cur_quiet;
	const uint8 pt_c = geom.mPairType;
	const uint32 act1_c = (pt_c == 0u || pt_c == 1u) ? inBody1.GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
	const uint32 act2_c = (pt_c == 0u || pt_c == 2u) ? inBody2.GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
	cc.SetPackedActiveIndices(act1_c, act2_c, pt_c);
	cc.SetPoseStatic(true);
	const bool non_neg_b = (geom.mBiasFlags & 2u) != 0u;
	cc.SetNonNegBias(non_neg_b);
	// PlayForge v7-30: Zero-copy GeomRef for ALL replayed contacts (both zero-lambda AND non-zero-lambda)!
	// Never reads geom.mGeom (208B) and never writes cc.mGeom (208B): saves ~18.5 MB/tick DRAM traffic in Phase B Replay!
	if ((cm->mCapacity & 0x80u) != 0u)
	{
		cc.SetZeroLambda(true);
	}
	else
	{
		const CachedContactPoint *cpts = &cm->mContactPoints[0];
		if (np_c == 4u)
		{
#if defined(JPH_USE_SSE)
			__m128 l0 = _mm_loadu_ps(&cpts[0].mNonPenetrationLambda);
			__m128 l1 = _mm_loadu_ps(&cpts[1].mNonPenetrationLambda);
			__m128 l2 = _mm_loadu_ps(&cpts[2].mNonPenetrationLambda);
			__m128 l3 = _mm_setr_ps(cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f);
			_MM_TRANSPOSE4_PS(l0, l1, l2, l3);
			_mm_storeu_ps(cc.lambdaN, l0);
			_mm_storeu_ps(cc.lambdaF1, l1);
			_mm_storeu_ps(cc.lambdaF2, l2);
			const __m128i lo = _mm_or_si128(_mm_castps_si128(l0), _mm_or_si128(_mm_castps_si128(l1), _mm_castps_si128(l2)));
			cc.SetZeroLambda(_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(lo, _mm_set1_epi32(0x7FFFFFFF)), _mm_setzero_si128())) == 0xFFFF);
#elif defined(__aarch64__)
			const float32x4_t l0 = vld1q_f32(&cpts[0].mNonPenetrationLambda);
			const float32x4_t l1 = vld1q_f32(&cpts[1].mNonPenetrationLambda);
			const float32x4_t l2 = vld1q_f32(&cpts[2].mNonPenetrationLambda);
			const float l3_arr[4] = { cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f };
			const float32x4_t l3 = vld1q_f32(l3_arr);
			const float32x4_t t0 = vtrn1q_f32(l0, l1), t1 = vtrn2q_f32(l0, l1);
			const float32x4_t t2 = vtrn1q_f32(l2, l3), t3 = vtrn2q_f32(l2, l3);
			const float32x4_t ln = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
			const float32x4_t lf1 = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
			const float32x4_t lf2 = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
			vst1q_f32(cc.lambdaN, ln);
			vst1q_f32(cc.lambdaF1, lf1);
			vst1q_f32(cc.lambdaF2, lf2);
			const uint32x4_t lo = vorrq_u32(vreinterpretq_u32_f32(ln), vorrq_u32(vreinterpretq_u32_f32(lf1), vreinterpretq_u32_f32(lf2)));
			cc.SetZeroLambda(vmaxvq_u32(vandq_u32(lo, vdupq_n_u32(0x7FFFFFFFu))) == 0u);
#endif
		}
		else
		{
			bool all_zl = true;
			for (uint32 i = 0; i < np_c; ++i)
			{
				cc.lambdaN[i] = cpts[i].mNonPenetrationLambda;
				cc.lambdaF1[i] = cpts[i].mFrictionLambda[0];
				cc.lambdaF2[i] = cpts[i].mFrictionLambda[1];
				if (cc.lambdaN[i] != 0.0f || cc.lambdaF1[i] != 0.0f || cc.lambdaF2[i] != 0.0f)
					all_zl = false;
			}
			for (uint32 i = np_c; i < 4u; ++i)
			{
				cc.lambdaN[i] = 0.0f; cc.lambdaF1[i] = 0.0f; cc.lambdaF2[i] = 0.0f;
			}
			cc.SetZeroLambda(all_zl);
		}
	}
	mFullSlot[constraint_idx] = cCompactIsoGeomRefBit | gidx;
	if (mRecordPersistentContacts)
	{
		PersistentContactEntry rec = inEntry;
		rec.mGeomIdx = (cc.IsZeroLambda() && non_neg_b) ? (gidx | cEntryZeroDeferFlag) : gidx;
		mCurrPersistentContacts[constraint_idx] = rec;
	}
	mUpdateContext->mIslandBuilder->LinkContact(constraint_idx, act1_c, act2_c);
	if (pt_c == 0u)
		mUpdateContext->mIslandBuilder->LinkBodies(act1_c, act2_c);
	return true;
#else
	(void)ioContactAllocator; (void)inBody1; (void)inBody2; (void)inEntry;
	return false;
#endif
}

void ContactConstraintManager::GetContactsFromCache(ContactAllocator &ioContactAllocator, Body &inBody1, Body &inBody2, bool &outPairHandled, bool &outConstraintCreated, BodyPairCacheContext *ioCacheCtx)
{
	// Start with nothing found and not handled
	outConstraintCreated = false;
	outPairHandled = false;

	// Swap bodies so that body 1 id < body 2 id
	Body *body1, *body2;
	const bool swapped = !(inBody1.GetID() < inBody2.GetID());
	if (!swapped)
	{
		body1 = &inBody1;
		body2 = &inBody2;
	}
	else
	{
		body1 = &inBody2;
		body2 = &inBody1;
	}

	// Find the cached body pair (PlayForge v7-19: reuse 3-stage pipelined pre-find from ProcessBodyPairBatch!)
	const bool in_place = mInPlaceCacheActive;
	const bool has_pre_find = (ioCacheCtx != nullptr && ioCacheCtx->mHasPreFind);
	uint64 body_pair_hash;
	BodyPair body_pair_key(body1->GetID(), body2->GetID());
	if (has_pre_find)
	{
		body_pair_hash = ioCacheCtx->mHash;
		ioCacheCtx->mSwapped = swapped;
	}
	else
	{
		body_pair_hash = body_pair_key.GetHash();
		if (ioCacheCtx != nullptr)
		{
			ioCacheCtx->mHash = body_pair_hash;
			ioCacheCtx->mHasHash = true;
			ioCacheCtx->mSwapped = swapped;
		}
	}
	if (!in_place && (mCacheWriteIdx ^ 1) == 1 && !mCache1Initialized)
		return;
	ManifoldCache &write_cache = mCache[mCacheWriteIdx];
	const ManifoldCache &read_cache = in_place ? write_cache : mCache[mCacheWriteIdx ^ 1];
	const BPKeyValue *kv = has_pre_find
		? reinterpret_cast<const BPKeyValue *>(ioCacheCtx->mPreFoundKV)
		: (in_place ? write_cache.FindLive(body_pair_key, body_pair_hash) : read_cache.Find(body_pair_key, body_pair_hash));
	if (kv == nullptr)
	{
		if (ioCacheCtx != nullptr && in_place)
			ioCacheCtx->mProbedLiveNotFound = true;
		return;
	}
	const CachedBodyPair &input_cbp = kv->GetValue();
	if (ioCacheCtx != nullptr && in_place)
	{
		ioCacheCtx->mLiveEntry = const_cast<CachedBodyPair *>(&input_cbp);
		ioCacheCtx->mPrevFirstManifold = input_cbp.mFirstCachedManifold;
	}
	// Stage 10A-1: Reject stale entries that were not active on the immediately preceding step (100% double-buffer parity!)
	if (in_place && input_cbp.mStepTag != (mInPlaceStepCounter - 1u))
		return;

	// PlayForge v7-30: Zero-recompute pose-static cache fast path (100% bit-exact when neither body moved/mutated since previous step!)
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	if (in_place && mContactListener == nullptr && !mStepHasCCDBodies && gsk_mode != 1
		&& (body1->IsStatic() || body1->IsPoseStaticStep())
		&& (body2->IsStatic() || body2->IsPoseStaticStep()))
	{
		if (input_cbp.mFirstCachedManifold == ManifoldMap::cInvalidHandle)
		{
			outPairHandled = true;
			const_cast<CachedBodyPair &>(input_cbp).mStepTag = mInPlaceStepCounter;
			return;
		}
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (mCompactIso != nullptr && mCachedIsoGeomGen != 0u && mCachedIsoGeomCap > 0u
			&& mUpdateContext->mStepDeltaTime == mCachedIsoGeomDeltaTime
			&& mPrevStepHasMeshContact == mCachedIsoGeomMeshFlag
			&& mCombineFrictionMode != ECombineMode::Custom
			&& mCombineRestitutionMode != ECombineMode::Custom
			&& !body1->IsSensor() && !body2->IsSensor())
		{
			MKeyValue *live_kv = write_cache.FromHandleLive(input_cbp.mFirstCachedManifold);
			CachedManifold *cm = &live_kv->GetValue();
			const uint32 gidx = cm->mCachedIsoGeomIdx;
			const uint32 np_c = cm->mNumContactPoints;
			if (cm->mNextWithSameBodyPair == ManifoldMap::cInvalidHandle
				&& np_c >= 1u && np_c <= 4u
				&& gidx < mCachedIsoGeomCap)
			{
				const CachedIsoGeom &geom = mCachedIsoGeoms[gidx];
				const uint8 cur_quiet = uint8(((!ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body1->GetID() == ioContactAllocator.mQuietStaticBodyID) ? 1u : 0u)
					| ((!ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body2->GetID() == ioContactAllocator.mQuietStaticBodyID) ? 2u : 0u));
				if (geom.mGen == mCachedIsoGeomGen
					&& geom.mManifoldHandle == input_cbp.mFirstCachedManifold
					&& geom.mNumPoints == np_c
					&& geom.mBody1ID == body1->GetID().GetIndexAndSequenceNumber()
					&& geom.mBody2ID == body2->GetID().GetIndexAndSequenceNumber()
					&& geom.mBody1Ver == body1->GetPoseVersion()
					&& geom.mBody2Ver == body2->GetPoseVersion()
					&& geom.mQuietMask == cur_quiet)
				{
					outPairHandled = true;
					const_cast<CachedBodyPair &>(input_cbp).mStepTag = mInPlaceStepCounter;
					const uint16 cur_mf_tag = uint16((mInPlaceStepCounter & 0x3FFFu) << 2);
					cm->mFlags.store(uint16(cur_mf_tag | uint16(CachedManifold::EFlags::ContactPersisted)), memory_order_relaxed);
					uint32 constraint_idx = AllocateConstraintIndex(ioContactAllocator);
					if (constraint_idx >= mStepMaxConstraints)
					{
						ioContactAllocator.mErrors |= EPhysicsUpdateError::ContactConstraintsFull;
						return;
					}
					outConstraintCreated = true;
					ioContactAllocator.mNumContactPoints += np_c;
					const SubShapeIDPair &input_key = live_kv->GetKey();
					CompactIsoContact &cc = mCompactIso[constraint_idx];
					cc.mBody1 = body1;
					cc.mBody2 = body2;
					cc.mCachedPtsBase = &cm->mContactPoints[0];
					cc.mSortKey = MakeSpatialSortKey(*body1, *body2, input_key.GetSubShapeID1(), input_key.GetSubShapeID2(), body_pair_hash);
					cc.mWorldSpaceNormal = geom.mWorldSpaceNormal;
					cc.mCombinedFriction = geom.mCombinedFriction;
					cc.mInvMass1 = geom.mInvMass1;
					cc.mInvMass2 = geom.mInvMass2;
					cc.mNumPoints = uint8(np_c);
					cc.mQuietStaticMask = cur_quiet;
					const uint8 pt_c = geom.mPairType;
					const uint32 act1_c = (pt_c == 0u || pt_c == 1u) ? body1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
					const uint32 act2_c = (pt_c == 0u || pt_c == 2u) ? body2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
					cc.SetPackedActiveIndices(act1_c, act2_c, pt_c);
					cc.SetPoseStatic(true);
					const bool non_neg_b = (geom.mBiasFlags & 2u) != 0u;
					cc.SetNonNegBias(non_neg_b);
					if ((cm->mCapacity & 0x80u) != 0u)
					{
						cc.SetZeroLambda(true);
					}
					else
					{
						const CachedContactPoint *cpts = &cm->mContactPoints[0];
						if (np_c == 4u)
						{
#if defined(JPH_USE_SSE)
							__m128 l0 = _mm_loadu_ps(&cpts[0].mNonPenetrationLambda);
							__m128 l1 = _mm_loadu_ps(&cpts[1].mNonPenetrationLambda);
							__m128 l2 = _mm_loadu_ps(&cpts[2].mNonPenetrationLambda);
							__m128 l3 = _mm_setr_ps(cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f);
							_MM_TRANSPOSE4_PS(l0, l1, l2, l3);
							_mm_storeu_ps(cc.lambdaN, l0);
							_mm_storeu_ps(cc.lambdaF1, l1);
							_mm_storeu_ps(cc.lambdaF2, l2);
							const __m128i lo = _mm_or_si128(_mm_castps_si128(l0), _mm_or_si128(_mm_castps_si128(l1), _mm_castps_si128(l2)));
							cc.SetZeroLambda(_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(lo, _mm_set1_epi32(0x7FFFFFFF)), _mm_setzero_si128())) == 0xFFFF);
#elif defined(__aarch64__)
							const float32x4_t l0 = vld1q_f32(&cpts[0].mNonPenetrationLambda);
							const float32x4_t l1 = vld1q_f32(&cpts[1].mNonPenetrationLambda);
							const float32x4_t l2 = vld1q_f32(&cpts[2].mNonPenetrationLambda);
							const float l3_arr[4] = { cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f };
							const float32x4_t l3 = vld1q_f32(l3_arr);
							const float32x4_t t0 = vtrn1q_f32(l0, l1), t1 = vtrn2q_f32(l0, l1);
							const float32x4_t t2 = vtrn1q_f32(l2, l3), t3 = vtrn2q_f32(l2, l3);
							const float32x4_t ln = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
							const float32x4_t lf1 = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
							const float32x4_t lf2 = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
							vst1q_f32(cc.lambdaN, ln);
							vst1q_f32(cc.lambdaF1, lf1);
							vst1q_f32(cc.lambdaF2, lf2);
							const uint32x4_t lo = vorrq_u32(vreinterpretq_u32_f32(ln), vorrq_u32(vreinterpretq_u32_f32(lf1), vreinterpretq_u32_f32(lf2)));
							cc.SetZeroLambda(vmaxvq_u32(vandq_u32(lo, vdupq_n_u32(0x7FFFFFFFu))) == 0u);
#endif
						}
						else
						{
							bool all_zl = true;
							for (uint32 i = 0; i < np_c; ++i)
							{
								cc.lambdaN[i] = cpts[i].mNonPenetrationLambda;
								cc.lambdaF1[i] = cpts[i].mFrictionLambda[0];
								cc.lambdaF2[i] = cpts[i].mFrictionLambda[1];
								if (cc.lambdaN[i] != 0.0f || cc.lambdaF1[i] != 0.0f || cc.lambdaF2[i] != 0.0f)
									all_zl = false;
							}
							for (uint32 i = np_c; i < 4u; ++i)
							{
								cc.lambdaN[i] = 0.0f; cc.lambdaF1[i] = 0.0f; cc.lambdaF2[i] = 0.0f;
							}
							cc.SetZeroLambda(all_zl);
						}
					}
					mFullSlot[constraint_idx] = cCompactIsoGeomRefBit | gidx;
					if (mRecordPersistentContacts)
					{
						const uint32 rec_gidx = (cc.IsZeroLambda() && non_neg_b) ? (gidx | cEntryZeroDeferFlag) : gidx;
						mCurrPersistentContacts[constraint_idx] = { body1->GetID(), body2->GetID(), input_cbp.mFirstCachedManifold, rec_gidx, const_cast<CachedBodyPair *>(&input_cbp) };
					}
					mUpdateContext->mIslandBuilder->LinkContact(constraint_idx, act1_c, act2_c);
					return;
				}
			}
		}
#endif
	}

	// PlayForge v7-16: Prefetch CachedManifold before ~30cy quaternion cache-validity math (skipped if Stage-3 batch already prefetched!)
	if (!has_pre_find && input_cbp.mFirstCachedManifold != ManifoldMap::cInvalidHandle)
	{
		const MKeyValue *pf_mf = in_place
			? write_cache.FromHandleLive(input_cbp.mFirstCachedManifold)
			: read_cache.FromHandle(input_cbp.mFirstCachedManifold);
		PlayForgePrefetch(pf_mf);
		PlayForgePrefetch(reinterpret_cast<const char *>(pf_mf) + 64);
		PlayForgePrefetch(reinterpret_cast<const char *>(pf_mf) + 128);
	}

	// Stage 9B-3: Defer octahedral GSK warm-axis decode + Quat multiply until cache MISS (avoids 8500+ wasted decodes/frame on resting piles!)
	const bool defer_gsk = (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 32) != 0;
	auto decode_gsk_axis = [&](const Quat *inCanonicalDeltaRot) {
		if (gsk_mode >= 1 && input_cbp.mGskOct != 0u)
		{
			Vec3 cached_axis = PlayForgeDecodeOctAxis(input_cbp.mGskOct);
			if (swapped)
			{
				Quat q_2_to_1 = (inCanonicalDeltaRot != nullptr) ? inCanonicalDeltaRot->Conjugated() : (inBody1.GetRotation().Conjugated() * inBody2.GetRotation());
				cached_axis = -(q_2_to_1 * cached_axis);
			}
			g_playforge_gsk_tls.warm_axis = cached_axis;
			g_playforge_gsk_tls.has_warm_axis = true;
		}
	};
	if (!defer_gsk)
		decode_gsk_axis(nullptr);

	// Mode 1 (Pure GSK replacement): bypass Jolt's 1mm/2deg BodyPairContactCache early-out and always run warm-started GSK
	if (gsk_mode == 1)
	{
		if (defer_gsk) decode_gsk_axis(nullptr);
		return;
	}

	// Get relative translation (load body positions/rotations once and reuse for transform build on hit)
	const Quat rot1 = body1->GetRotation();
	const Quat rot2 = body2->GetRotation();
	const RVec3 com1 = body1->GetCenterOfMassPosition();
	const RVec3 com2 = body2->GetCenterOfMassPosition();
	Quat inv_r1 = rot1.Conjugated();
	Vec3 delta_position = inv_r1 * Vec3(com2 - com1);

	// Get old position delta
	Vec3 old_delta_position = Vec3::sLoadFloat3Unsafe(input_cbp.mDeltaPosition);
	const float dp_sq = (delta_position - old_delta_position).LengthSq();

	// Determine relative orientation
	Quat delta_rotation = inv_r1 * rot2;
	if (ioCacheCtx != nullptr)
	{
		ioCacheCtx->mDeltaPos = delta_position;
		ioCacheCtx->mDeltaRot = delta_rotation;
		ioCacheCtx->mHasDelta = true;
	}
	Quat old_delta_rotation = Quat::sLoadFloat3Unsafe(input_cbp.mDeltaRotation);
	const float cos_half = abs(delta_rotation.Dot(old_delta_rotation));

	// PlayForge v7-8/v7-13: Scale body-pair cache tolerance proportionally at low tick rates (e.g. 30fps dt=1/30s -> 2mm / 4deg,
	// preserving the exact same 0.06 m/s linear and 120 deg/s angular velocity threshold as 60fps; zero change at >=50fps).
	// Skip relaxation for LinearCast (CCD) bodies so critical-quality contacts always keep exact stock manifold precision.
	float max_dp_sq = mPhysicsSettings.mBodyPairCacheMaxDeltaPositionSq;
	float min_cos_half = mPhysicsSettings.mBodyPairCacheCosMaxDeltaRotationDiv2;
	if ((g_playforge_approx_flags.load(std::memory_order_relaxed) & 2) != 0
		&& mUpdateContext != nullptr && mUpdateContext->mStepDeltaTime > 0.020f)
	{
		const bool is_ccd_pair = (body1->IsDynamic() && body1->GetMotionPropertiesUnchecked()->GetMotionQuality() == EMotionQuality::LinearCast)
			|| (body2->IsDynamic() && body2->GetMotionPropertiesUnchecked()->GetMotionQuality() == EMotionQuality::LinearCast);
		if (!is_ccd_pair)
		{
			const float dt_scale = min(mUpdateContext->mStepDeltaTime * 60.0f, 2.0f);
			const float s2 = dt_scale * dt_scale;
			max_dp_sq *= s2;
			min_cos_half = 1.0f - (1.0f - min_cos_half) * s2;
		}
	}

	bool cache_valid = (dp_sq <= max_dp_sq)
		&& (cos_half >= min_cos_half);

	const bool use_stage10_margin = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 2) != 0;
	if (!cache_valid && use_stage10_margin && input_cbp.mFirstCachedManifold == ManifoldMap::cInvalidHandle && input_cbp.mSepMargin > 0.0f)
	{
		// Stage 10A-2: Exact conservative separating-distance check for cached misses (zero false negatives: |dp| + 2*R2*sin(dtheta/2) < mSepMargin)
		const AABox &b2_bounds = body2->GetWorldSpaceBounds();
		const Vec3 com_off = Vec3(b2_bounds.GetCenter() - com2).Abs();
		const float r2_sq = (b2_bounds.GetExtent() + com_off).LengthSq();
		const float rot_disp_sq = 4.0f * r2_sq * max(0.0f, 1.0f - cos_half * cos_half);
		const float margin = input_cbp.mSepMargin;
		if (2.0f * (dp_sq + rot_disp_sq) < margin * margin * 0.90f)
			cache_valid = true;
	}

	if (!cache_valid)
	{
		if (defer_gsk) decode_gsk_axis(&delta_rotation);
		return;
	}

	// The cache is valid, return that we've handled this body pair
	outPairHandled = true;

	// Stage 10A-1: Zero-copy in-place reuse when mInPlaceCacheActive (skips LockFreeHashMap::Create + memcpy!)
	CachedBodyPair *output_cbp = nullptr;
	if (!in_place)
	{
		BPKeyValue *output_bp_kv = write_cache.Create(ioContactAllocator, body_pair_key, body_pair_hash);
		if (output_bp_kv == nullptr)
			return; // Out of cache space
		output_cbp = &output_bp_kv->GetValue();
		memcpy(output_cbp, &input_cbp, sizeof(CachedBodyPair));
		output_cbp->mStepTag = mInPlaceStepCounter;
	}
	else
	{
		const_cast<CachedBodyPair &>(input_cbp).mStepTag = mInPlaceStepCounter;
	}

	// If there were no contacts, we have handled the contact
	if (input_cbp.mFirstCachedManifold == ManifoldMap::cInvalidHandle)
		return;

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	// PlayForge v7-30: Translation-invariant zero-copy CachedIsoGeom fast path (exact when relative COM delta unchanged & neither body rotated/mutated, e.g. falling blocks!)
	const bool exact_rel_pose = (dp_sq <= 1.0e-12f) && ((1.0f - cos_half) <= 1.0e-7f);
	if (in_place && exact_rel_pose && mContactListener == nullptr && !mStepHasCCDBodies
		&& mCompactIso != nullptr && mCachedIsoGeomGen != 0u && mCachedIsoGeomCap > 0u
		&& mUpdateContext->mStepDeltaTime == mCachedIsoGeomDeltaTime
		&& mPrevStepHasMeshContact == mCachedIsoGeomMeshFlag
		&& mCombineFrictionMode != ECombineMode::Custom
		&& mCombineRestitutionMode != ECombineMode::Custom
		&& !body1->IsSensor() && !body2->IsSensor())
	{
		MKeyValue *live_kv = write_cache.FromHandleLive(input_cbp.mFirstCachedManifold);
		CachedManifold *cm = &live_kv->GetValue();
		const uint32 gidx = cm->mCachedIsoGeomIdx;
		const uint32 np_c = cm->mNumContactPoints;
		if (cm->mNextWithSameBodyPair == ManifoldMap::cInvalidHandle
			&& np_c >= 1u && np_c <= 4u
			&& gidx < mCachedIsoGeomCap)
		{
			const CachedIsoGeom &geom = mCachedIsoGeoms[gidx];
			const uint8 cur_quiet = uint8(((!ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body1->GetID() == ioContactAllocator.mQuietStaticBodyID) ? 1u : 0u)
				| ((!ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body2->GetID() == ioContactAllocator.mQuietStaticBodyID) ? 2u : 0u));
			if (geom.mGen == mCachedIsoGeomGen
				&& (geom.mBiasFlags & 4u) != 0u
				&& geom.mManifoldHandle == input_cbp.mFirstCachedManifold
				&& geom.mNumPoints == np_c
				&& geom.mBody1ID == body1->GetID().GetIndexAndSequenceNumber()
				&& geom.mBody2ID == body2->GetID().GetIndexAndSequenceNumber()
				&& geom.mBody1RotVer == body1->GetRotVersion()
				&& geom.mBody2RotVer == body2->GetRotVersion()
				&& geom.mQuietMask == cur_quiet)
			{
				const uint16 cur_mf_tag = uint16((mInPlaceStepCounter & 0x3FFFu) << 2);
				cm->mFlags.store(uint16(cur_mf_tag | uint16(CachedManifold::EFlags::ContactPersisted)), memory_order_relaxed);
				uint32 constraint_idx = AllocateConstraintIndex(ioContactAllocator);
				if (constraint_idx >= mStepMaxConstraints)
				{
					ioContactAllocator.mErrors |= EPhysicsUpdateError::ContactConstraintsFull;
					return;
				}
				outConstraintCreated = true;
				ioContactAllocator.mNumContactPoints += np_c;
				const SubShapeIDPair &input_key = live_kv->GetKey();
				CompactIsoContact &cc = mCompactIso[constraint_idx];
				cc.mBody1 = body1;
				cc.mBody2 = body2;
				cc.mCachedPtsBase = &cm->mContactPoints[0];
				cc.mSortKey = MakeSpatialSortKey(*body1, *body2, input_key.GetSubShapeID1(), input_key.GetSubShapeID2(), body_pair_hash);
				cc.mWorldSpaceNormal = geom.mWorldSpaceNormal;
				cc.mCombinedFriction = geom.mCombinedFriction;
				cc.mInvMass1 = geom.mInvMass1;
				cc.mInvMass2 = geom.mInvMass2;
				cc.mNumPoints = uint8(np_c);
				cc.mQuietStaticMask = cur_quiet;
				const uint8 pt_c = geom.mPairType;
				const uint32 act1_c = (pt_c == 0u || pt_c == 1u) ? body1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
				const uint32 act2_c = (pt_c == 0u || pt_c == 2u) ? body2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
				cc.SetPackedActiveIndices(act1_c, act2_c, pt_c);
				cc.SetPoseStatic((body1->IsStatic() || body1->IsPoseStaticStep()) && (body2->IsStatic() || body2->IsPoseStaticStep()));
				const bool non_neg_b = (geom.mBiasFlags & 2u) != 0u;
				cc.SetNonNegBias(non_neg_b);
				if ((cm->mCapacity & 0x80u) != 0u)
				{
					cc.SetZeroLambda(true);
				}
				else
				{
					const CachedContactPoint *cpts = &cm->mContactPoints[0];
					if (np_c == 4u)
					{
#if defined(JPH_USE_SSE)
						__m128 l0 = _mm_loadu_ps(&cpts[0].mNonPenetrationLambda);
						__m128 l1 = _mm_loadu_ps(&cpts[1].mNonPenetrationLambda);
						__m128 l2 = _mm_loadu_ps(&cpts[2].mNonPenetrationLambda);
						__m128 l3 = _mm_setr_ps(cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f);
						_MM_TRANSPOSE4_PS(l0, l1, l2, l3);
						_mm_storeu_ps(cc.lambdaN, l0);
						_mm_storeu_ps(cc.lambdaF1, l1);
						_mm_storeu_ps(cc.lambdaF2, l2);
						const __m128i lo = _mm_or_si128(_mm_castps_si128(l0), _mm_or_si128(_mm_castps_si128(l1), _mm_castps_si128(l2)));
						cc.SetZeroLambda(_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(lo, _mm_set1_epi32(0x7FFFFFFF)), _mm_setzero_si128())) == 0xFFFF);
#elif defined(__aarch64__)
						const float32x4_t l0 = vld1q_f32(&cpts[0].mNonPenetrationLambda);
						const float32x4_t l1 = vld1q_f32(&cpts[1].mNonPenetrationLambda);
						const float32x4_t l2 = vld1q_f32(&cpts[2].mNonPenetrationLambda);
						const float l3_arr[4] = { cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f };
						const float32x4_t l3 = vld1q_f32(l3_arr);
						const float32x4_t t0 = vtrn1q_f32(l0, l1), t1 = vtrn2q_f32(l0, l1);
						const float32x4_t t2 = vtrn1q_f32(l2, l3), t3 = vtrn2q_f32(l2, l3);
						const float32x4_t ln = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
						const float32x4_t lf1 = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
						const float32x4_t lf2 = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
						vst1q_f32(cc.lambdaN, ln);
						vst1q_f32(cc.lambdaF1, lf1);
						vst1q_f32(cc.lambdaF2, lf2);
						const uint32x4_t lo = vorrq_u32(vreinterpretq_u32_f32(ln), vorrq_u32(vreinterpretq_u32_f32(lf1), vreinterpretq_u32_f32(lf2)));
						cc.SetZeroLambda(vmaxvq_u32(vandq_u32(lo, vdupq_n_u32(0x7FFFFFFFu))) == 0u);
#endif
					}
					else
					{
						bool all_zl = true;
						for (uint32 i = 0; i < np_c; ++i)
						{
							cc.lambdaN[i] = cpts[i].mNonPenetrationLambda;
							cc.lambdaF1[i] = cpts[i].mFrictionLambda[0];
							cc.lambdaF2[i] = cpts[i].mFrictionLambda[1];
							if (cc.lambdaN[i] != 0.0f || cc.lambdaF1[i] != 0.0f || cc.lambdaF2[i] != 0.0f)
								all_zl = false;
						}
						for (uint32 i = np_c; i < 4u; ++i)
						{
							cc.lambdaN[i] = 0.0f; cc.lambdaF1[i] = 0.0f; cc.lambdaF2[i] = 0.0f;
						}
						cc.SetZeroLambda(all_zl);
					}
				}
				mFullSlot[constraint_idx] = cCompactIsoGeomRefBit | gidx;
				if (mRecordPersistentContacts)
				{
					const uint32 rec_gidx = (cc.IsZeroLambda() && non_neg_b) ? (gidx | cEntryZeroDeferFlag) : gidx;
					mCurrPersistentContacts[constraint_idx] = { body1->GetID(), body2->GetID(), input_cbp.mFirstCachedManifold, rec_gidx, const_cast<CachedBodyPair *>(&input_cbp) };
				}
				mUpdateContext->mIslandBuilder->LinkContact(constraint_idx, act1_c, act2_c);
				return;
			}
		}
	}
#endif

	// Get body transforms directly from already-loaded rotations & COM positions
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	// PlayForge v7-26: Defer transform_body1 build when body1 is static with identity rotation (floor)
	const bool body1_static_identity = !body1->IsDynamic() && (rot1 == Quat::sIdentity());
	RMat44 transform_body1;
	bool has_transform_body1 = false;
	if (!body1_static_identity || mContactListener != nullptr)
	{
		transform_body1 = RMat44::sRotationTranslation(rot1, com1);
		has_transform_body1 = true;
	}
#else
	RMat44 transform_body1 = RMat44::sRotationTranslation(rot1, com1);
#endif
	RMat44 transform_body2 = RMat44::sRotationTranslation(rot2, com2);

	// Get time step and gravity
	float delta_time = mUpdateContext->mStepDeltaTime;
	Vec3 gravity = mUpdateContext->mPhysicsSystem->GetGravity();

	// Copy or reuse manifolds in-place
	const uint16 cur_mf_tag = uint16((mInPlaceStepCounter & 0x3FFFu) << 2);
	uint32 output_handle = ManifoldMap::cInvalidHandle;
	uint32 input_handle = input_cbp.mFirstCachedManifold;
	do
	{
		JPH_PROFILE("Add Constraint From Cached Manifold");

		// Find the existing manifold
		MKeyValue *live_kv = in_place ? write_cache.FromHandleLive(input_handle) : nullptr;
		const MKeyValue *input_kv = in_place ? live_kv : read_cache.FromHandle(input_handle);
		const SubShapeIDPair &input_key = input_kv->GetKey();
		const CachedManifold &input_cm = input_kv->GetValue();
		JPH_ASSERT(input_cm.mNumContactPoints > 0); // There should be contact points in this manifold!

		// PlayForge v7-27: In-place hits do not re-insert into write_cache; reuse body_pair_hash as mSortKey for default SubShapeIDs (saves ~65k 16B hashes/frame!)
		const uint64 input_hash = (in_place
			&& input_key.GetSubShapeID1() == SubShapeID()
			&& input_key.GetSubShapeID2() == SubShapeID())
			? body_pair_hash
			: input_key.GetHash();
		CachedManifold *output_cm = nullptr;
		if (in_place)
		{
			output_cm = &live_kv->GetValue();
			output_cm->mFlags.store(uint16(cur_mf_tag | uint16(CachedManifold::EFlags::ContactPersisted)), memory_order_relaxed);
		}
		else
		{
			// Create room for manifold in write buffer and copy data
			const bool alloc_max_cap = (mContactListener == nullptr) && ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 1) != 0);
			MKeyValue *output_kv = alloc_max_cap
				? write_cache.CreateWithCapacity(ioContactAllocator, input_key, input_hash, input_cm.mNumContactPoints, MaxContactPoints)
				: write_cache.Create(ioContactAllocator, input_key, input_hash, input_cm.mNumContactPoints);
			if (output_kv == nullptr)
				break; // Out of cache space
			output_cm = &output_kv->GetValue();
			const uint8 saved_cap = output_cm->mCapacity & 0x7Fu;
			memcpy(output_cm, &input_cm, CachedManifold::sGetRequiredTotalSize(input_cm.mNumContactPoints));
			output_cm->mCapacity = saved_cap;
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			output_cm->mCachedIsoGeomIdx = cInvalidIsoGeomIdx;
#endif
			output_cm->mFlags.store(cur_mf_tag, memory_order_relaxed);

			// Link the object under the body pairs
			output_cm->mNextWithSameBodyPair = output_handle;
			output_handle = write_cache.ToHandle(output_kv);
		}

		// Calculate default contact settings
		ContactSettings settings;
		if ((g_playforge_stage8_flags.load(std::memory_order_relaxed) & 32) != 0)
		{
			settings.mCombinedFriction = CombineFrictionFast(*body1, input_key.GetSubShapeID1(), *body2, input_key.GetSubShapeID2());
			settings.mCombinedRestitution = CombineRestitutionFast(*body1, input_key.GetSubShapeID1(), *body2, input_key.GetSubShapeID2());
		}
		else
		{
			settings.mCombinedFriction = mCombineFriction(*body1, input_key.GetSubShapeID1(), *body2, input_key.GetSubShapeID2());
			settings.mCombinedRestitution = mCombineRestitution(*body1, input_key.GetSubShapeID1(), *body2, input_key.GetSubShapeID2());
		}
		settings.mIsSensor = body1->IsSensor() || body2->IsSensor();

		// Calculate world space contact normal (Stage 11D: skip sqrt+div Normalized() when already unit-length!)
		const bool use_stage11d = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 8) != 0;
		Vec3 world_space_normal = transform_body2.Multiply3x3(Vec3::sLoadFloat3Unsafe(output_cm->mContactNormal));
		if (!use_stage11d || abs(world_space_normal.LengthSq() - 1.0f) > 1.0e-3f)
			world_space_normal = world_space_normal.Normalized();

		// Call contact listener to update settings
		if (mContactListener != nullptr)
		{
			// Convert constraint to manifold structure for callback
			ContactManifold manifold;
			manifold.mWorldSpaceNormal = world_space_normal;
			manifold.mSubShapeID1 = input_key.GetSubShapeID1();
			manifold.mSubShapeID2 = input_key.GetSubShapeID2();
			manifold.mBaseOffset = transform_body1.GetTranslation();
			manifold.mRelativeContactPointsOn1.resize(output_cm->mNumContactPoints);
			manifold.mRelativeContactPointsOn2.resize(output_cm->mNumContactPoints);
			Mat44 local_transform_body2 = transform_body2.PostTranslated(-manifold.mBaseOffset).ToMat44();
			float penetration_depth = -FLT_MAX;
			for (uint32 i = 0; i < output_cm->mNumContactPoints; ++i)
			{
				const CachedContactPoint &ccp = output_cm->mContactPoints[i];
				manifold.mRelativeContactPointsOn1[i] = transform_body1.Multiply3x3(Vec3::sLoadFloat3Unsafe(ccp.mPosition1));
				manifold.mRelativeContactPointsOn2[i] = local_transform_body2 * Vec3::sLoadFloat3Unsafe(ccp.mPosition2);
				penetration_depth = max(penetration_depth, (manifold.mRelativeContactPointsOn1[i] - manifold.mRelativeContactPointsOn2[i]).Dot(world_space_normal));
			}
			manifold.mPenetrationDepth = penetration_depth; // We don't have the penetration depth anymore, estimate it

			// Notify callback
			mContactListener->OnContactPersisted(*body1, *body2, manifold, settings);
		}

		const bool quiet1 = !ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body1->GetID() == ioContactAllocator.mQuietStaticBodyID;
		const bool quiet2 = !ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body2->GetID() == ioContactAllocator.mQuietStaticBodyID;
		if (quiet1)
		{
			settings.mInvMassScale1 = 0.0f;
			settings.mInvInertiaScale1 = 0.0f;
		}
		if (quiet2)
		{
			settings.mInvMassScale2 = 0.0f;
			settings.mInvInertiaScale2 = 0.0f;
		}

		JPH_ASSERT(settings.mIsSensor || !(body1->IsSensor() || body2->IsSensor()), "Sensors cannot be converted into regular bodies by a contact callback!");
		if (!settings.mIsSensor // If one of the bodies is a sensor, don't actually create the constraint
			&& ((!quiet1 && body1->IsDynamic() && settings.mInvMassScale1 != 0.0f) // One of the bodies must have mass to be able to create a contact constraint
				|| (!quiet2 && body2->IsDynamic() && settings.mInvMassScale2 != 0.0f)))
		{
			// Add contact constraint in world space for the solver
			uint32 constraint_idx = AllocateConstraintIndex(ioContactAllocator);
			if (constraint_idx >= mStepMaxConstraints)
			{
				ioContactAllocator.mErrors |= EPhysicsUpdateError::ContactConstraintsFull;
				break;
			}

			// A constraint will be created
			outConstraintCreated = true;
			ioContactAllocator.mNumContactPoints += output_cm->mNumContactPoints;

			const bool has_f_bias = (settings.mCombinedFriction > 0.0f)
				&& (settings.mRelativeLinearSurfaceVelocity != Vec3::sZero() || settings.mRelativeAngularSurfaceVelocity != Vec3::sZero());
			const MotionProperties *mp1 = (!quiet1) ? body1->GetMotionPropertiesUnchecked() : nullptr;
			const MotionProperties *mp2 = (!quiet2) ? body2->GetMotionPropertiesUnchecked() : nullptr;
			const bool dyn1_pair = (mp1 != nullptr) && body1->IsDynamic();
			const bool dyn2_pair = (mp2 != nullptr) && body2->IsDynamic();
			// PlayForge v7-39: Record static/kinematic support normals & apply Havok-style directional pinch mass-ratio stabilization
			RecordSupportAndStabilizePinch(*body1, dyn1_pair, *body2, dyn2_pair, world_space_normal, settings);
			const float eff_inv_m1 = (mp1 != nullptr) ? (settings.mInvMassScale1 * mp1->GetInverseMassUnchecked()) : 0.0f;
			const float eff_inv_m2 = (mp2 != nullptr) ? (settings.mInvMassScale2 * mp2->GetInverseMassUnchecked()) : 0.0f;

			const float eff_inv_i_scale1 = quiet1 ? 0.0f : settings.mInvInertiaScale1;
			const float eff_inv_i_scale2 = quiet2 ? 0.0f : settings.mInvInertiaScale2;

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			// PlayForge v7-22 / v7-30: Direct 320B CompactIsoContact path on 1..4-point isotropic cache hits (99%+ of #86-#91 & stacked/tilted boxes!)
			// Cuts intermediate contact memory 3.0x (57.6 MB -> 19.2 MB, L3-resident) and caches pose-static 1..4pt blast debris for zero-hash replay!
			bool wrote_compact = false;
			const uint32 np_c = output_cm->mNumContactPoints;
			if (use_stage11d && mCompactIso != nullptr && np_c >= 1u && np_c <= 4u
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
				&& PlayForgeCpuHasAvx2()
#endif
				&& !mStepHasCCDBodies
				&& settings.mCombinedFriction > 0.0f
				&& settings.mCombinedRestitution == 0.0f
				&& !has_f_bias
				&& ((g_playforge_stage8_flags.load(std::memory_order_relaxed) & 32) != 0)
				&& ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 32) != 0))
			{
				const EMotionType emt1 = quiet1 ? EMotionType::Static : body1->GetMotionType();
				const EMotionType emt2 = quiet2 ? EMotionType::Static : body2->GetMotionType();
				if (emt1 != EMotionType::Kinematic && emt2 != EMotionType::Kinematic)
				{
					bool is_mesh_c = false;
					if (emt1 != EMotionType::Dynamic) is_mesh_c |= body1->IsCachedMeshShape();
					if (emt2 != EMotionType::Dynamic) is_mesh_c |= body2->IsCachedMeshShape();
					if (is_mesh_c && !mHasMeshContact.load(memory_order_relaxed))
						mHasMeshContact.store(true, memory_order_relaxed);
					const bool scale_ok = (emt1 != EMotionType::Dynamic || eff_inv_i_scale1 == 1.0f)
						&& (emt2 != EMotionType::Dynamic || eff_inv_i_scale2 == 1.0f);
					const float inv_m_sum_c = ((emt1 == EMotionType::Dynamic) ? eff_inv_m1 : 0.0f)
						+ ((emt2 == EMotionType::Dynamic) ? eff_inv_m2 : 0.0f);
					const bool extent_ok = (emt1 != EMotionType::Dynamic || body1->GetWorldSpaceBounds().GetExtent().ReduceMax() <= 16.0f)
						&& (emt2 != EMotionType::Dynamic || body2->GetWorldSpaceBounds().GetExtent().ReduceMax() <= 16.0f);
					if (!is_mesh_c && scale_ok && extent_ok && inv_m_sum_c > 0.0f)
					{
						const float iso1 = (emt1 == EMotionType::Dynamic) ? sTryGetIsoInvIFromMP(mp1, 1.0f) : 0.0f;
						const float iso2 = (emt2 == EMotionType::Dynamic) ? sTryGetIsoInvIFromMP(mp2, 1.0f) : 0.0f;
						if ((emt1 != EMotionType::Dynamic || iso1 > 0.0f) && (emt2 != EMotionType::Dynamic || iso2 > 0.0f))
						{
							const bool both_pose_static = (body1->IsStatic() || body1->IsPoseStaticStep())
								&& (body2->IsStatic() || body2->IsPoseStaticStep());
							CompactIsoContact &cc = mCompactIso[constraint_idx];
							cc.mBody1 = body1;
							cc.mBody2 = body2;
							cc.mCachedPtsBase = &output_cm->mContactPoints[0];
							cc.mSortKey = MakeSpatialSortKey(*body1, *body2, input_key.GetSubShapeID1(), input_key.GetSubShapeID2(), input_hash);
							world_space_normal.StoreFloat3(&cc.mWorldSpaceNormal);
							cc.mCombinedFriction = settings.mCombinedFriction;
							cc.mInvMass1 = eff_inv_m1;
							cc.mInvMass2 = eff_inv_m2;
							cc.mNumPoints = uint8(np_c);
							cc.mQuietStaticMask = uint8((quiet1 ? 1u : 0u) | (quiet2 ? 2u : 0u));
							const uint32 act1_c = (emt1 == EMotionType::Dynamic) ? body1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
							const uint32 act2_c = (emt2 == EMotionType::Dynamic) ? body2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
							const uint8 pt_c = (emt1 == EMotionType::Dynamic) ? ((emt2 == EMotionType::Dynamic) ? 0u : 1u) : 2u;
							cc.SetPackedActiveIndices(act1_c, act2_c, pt_c);
							cc.SetPoseStatic(both_pose_static);

							const CachedContactPoint *cpts = output_cm->mContactPoints;
							bool all_zero_l = true;
							if (np_c == 4u)
							{
#if defined(JPH_USE_SSE)
								__m128 l0 = _mm_loadu_ps(&cpts[0].mNonPenetrationLambda);
								__m128 l1 = _mm_loadu_ps(&cpts[1].mNonPenetrationLambda);
								__m128 l2 = _mm_loadu_ps(&cpts[2].mNonPenetrationLambda);
								__m128 l3 = _mm_setr_ps(cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f);
								_MM_TRANSPOSE4_PS(l0, l1, l2, l3);
								_mm_store_ps(cc.lambdaN, l0);
								_mm_store_ps(cc.lambdaF1, l1);
								_mm_store_ps(cc.lambdaF2, l2);
								const __m128i lo = _mm_or_si128(_mm_castps_si128(l0), _mm_or_si128(_mm_castps_si128(l1), _mm_castps_si128(l2)));
								all_zero_l = (_mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(lo, _mm_set1_epi32(0x7FFFFFFF)), _mm_setzero_si128())) == 0xFFFF);
#elif defined(__aarch64__)
								const float32x4_t l0 = vld1q_f32(&cpts[0].mNonPenetrationLambda);
								const float32x4_t l1 = vld1q_f32(&cpts[1].mNonPenetrationLambda);
								const float32x4_t l2 = vld1q_f32(&cpts[2].mNonPenetrationLambda);
								const float l3_arr[4] = { cpts[3].mNonPenetrationLambda, cpts[3].mFrictionLambda[0], cpts[3].mFrictionLambda[1], 0.0f };
								const float32x4_t l3 = vld1q_f32(l3_arr);
								const float32x4_t t0 = vtrn1q_f32(l0, l1), t1 = vtrn2q_f32(l0, l1);
								const float32x4_t t2 = vtrn1q_f32(l2, l3), t3 = vtrn2q_f32(l2, l3);
								const float32x4_t ln = vcombine_f32(vget_low_f32(t0), vget_low_f32(t2));
								const float32x4_t lf1 = vcombine_f32(vget_low_f32(t1), vget_low_f32(t3));
								const float32x4_t lf2 = vcombine_f32(vget_high_f32(t0), vget_high_f32(t2));
								vst1q_f32(cc.lambdaN, ln);
								vst1q_f32(cc.lambdaF1, lf1);
								vst1q_f32(cc.lambdaF2, lf2);
								const uint32x4_t lo = vorrq_u32(vreinterpretq_u32_f32(ln), vorrq_u32(vreinterpretq_u32_f32(lf1), vreinterpretq_u32_f32(lf2)));
								all_zero_l = (vmaxvq_u32(vandq_u32(lo, vdupq_n_u32(0x7FFFFFFFu))) == 0u);
#else
								for (uint32 i = 0; i < 4u; ++i)
								{
									cc.lambdaN[i]  = cpts[i].mNonPenetrationLambda;
									cc.lambdaF1[i] = cpts[i].mFrictionLambda[0];
									cc.lambdaF2[i] = cpts[i].mFrictionLambda[1];
									if (cc.lambdaN[i] != 0.0f || cc.lambdaF1[i] != 0.0f || cc.lambdaF2[i] != 0.0f)
										all_zero_l = false;
								}
#endif
							}
							else
							{
								for (uint32 i = 0; i < np_c; ++i)
								{
									cc.lambdaN[i]  = cpts[i].mNonPenetrationLambda;
									cc.lambdaF1[i] = cpts[i].mFrictionLambda[0];
									cc.lambdaF2[i] = cpts[i].mFrictionLambda[1];
									if (cc.lambdaN[i] != 0.0f || cc.lambdaF1[i] != 0.0f || cc.lambdaF2[i] != 0.0f)
										all_zero_l = false;
								}
								for (uint32 i = np_c; i < 4u; ++i)
								{
									cc.lambdaN[i]  = 0.0f;
									cc.lambdaF1[i] = 0.0f;
									cc.lambdaF2[i] = 0.0f;
								}
							}

							const uint32 i1 = min<uint32>(1u, np_c - 1u);
							const uint32 i2 = min<uint32>(2u, np_c - 1u);
							const uint32 i3 = np_c - 1u;
							const Mat44 p1_t = Mat44(
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[0].mPosition1)),
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[i1].mPosition1)),
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[i2].mPosition1)),
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[i3].mPosition1))).Transposed();
							const Vec4 p1x = p1_t.GetColumn4(0), p1y = p1_t.GetColumn4(1), p1z = p1_t.GetColumn4(2);

							const Mat44 p2_t = Mat44(
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[0].mPosition2)),
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[i1].mPosition2)),
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[i2].mPosition2)),
								Vec4(Vec3::sLoadFloat3Unsafe(cpts[i3].mPosition2))).Transposed();
							const Vec4 p2x = p2_t.GetColumn4(0), p2y = p2_t.GetColumn4(1), p2z = p2_t.GetColumn4(2);

							Vec4 v1x, v1y, v1z;
							if (body1_static_identity)
							{
								v1x = p1x;
								v1y = p1y;
								v1z = p1z;
							}
							else
							{
								if (!has_transform_body1)
								{
									transform_body1 = RMat44::sRotationTranslation(rot1, com1);
									has_transform_body1 = true;
								}
								const Vec4 r1c0 = transform_body1.GetColumn4(0), r1c1 = transform_body1.GetColumn4(1), r1c2 = transform_body1.GetColumn4(2);
								v1x = r1c0.SplatX() * p1x + r1c1.SplatX() * p1y + r1c2.SplatX() * p1z;
								v1y = r1c0.SplatY() * p1x + r1c1.SplatY() * p1y + r1c2.SplatY() * p1z;
								v1z = r1c0.SplatZ() * p1x + r1c1.SplatZ() * p1y + r1c2.SplatZ() * p1z;
							}

							const Vec4 r2c0 = transform_body2.GetColumn4(0), r2c1 = transform_body2.GetColumn4(1), r2c2 = transform_body2.GetColumn4(2);
							const Vec4 dc4(Vec3(com2 - com1));
							const Vec4 dcx = dc4.SplatX(), dcy = dc4.SplatY(), dcz = dc4.SplatZ();
							const Vec4 v2x = dcx + r2c0.SplatX() * p2x + r2c1.SplatX() * p2y + r2c2.SplatX() * p2z;
							const Vec4 v2y = dcy + r2c0.SplatY() * p2x + r2c1.SplatY() * p2y + r2c2.SplatY() * p2z;
							const Vec4 v2z = dcz + r2c0.SplatZ() * p2x + r2c1.SplatZ() * p2y + r2c2.SplatZ() * p2z;

							const Vec4 half = Vec4::sReplicate(0.5f);
							const Vec4 r1x = half * (v1x + v2x), r1y = half * (v1y + v2y), r1z = half * (v1z + v2z);
							const Vec4 r2x = r1x - dcx, r2y = r1y - dcy, r2z = r1z - dcz;

							const Vec4 n4(world_space_normal);
							const Vec4 nx = n4.SplatX(), ny = n4.SplatY(), nz = n4.SplatZ();
							const Vec4 pen = (v1x - v2x) * nx + (v1y - v2y) * ny + (v1z - v2z) * nz;
							Vec4 nbias = Vec4::sMax(Vec4::sZero(), -pen * Vec4::sReplicate(1.0f / delta_time));
							const bool stage10_bg = ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0) && !mPrevStepHasMeshContact;
							Vec4 split_bvel_c = Vec4::sZero();
							bool any_split_c = false;
							if (stage10_bg)
							{
								const Vec4 excess = pen - Vec4::sReplicate(mPhysicsSettings.mPenetrationSlop);
								const UVec4 has_ex = Vec4::sGreater(excess, Vec4::sZero());
								if (has_ex.TestAnyTrue())
								{
									const Vec4 total_bv = Vec4::sMin(Vec4::sMax(Vec4::sZero(), excess * Vec4::sReplicate(mPhysicsSettings.mBaumgarte / delta_time)), Vec4::sReplicate(4.0f));
									const Vec4 vel_bv = Vec4::sMin(total_bv, Vec4::sReplicate(sGetPlayForgeVelBiasCap()));
									nbias = Vec4::sSelect(nbias, Vec4::sMin(nbias, -vel_bv), has_ex);
									split_bvel_c = total_bv - vel_bv;
									any_split_c = Vec4::sGreater(split_bvel_c, Vec4::sZero()).TestAnyTrue();
								}
							}
							// PlayForge v7-32: If this contact qualifies for CachedIsoGeom, write directly into mCachedIsoGeoms[gidx].mGeom
							// (0 inline slot consumed + eliminates 208B memcpy!)
							uint32 cache_gidx = cInvalidIsoGeomIdx;
							if (in_place && mContactListener == nullptr && mCachedIsoGeomGen != 0u && mCachedIsoGeomCap > 0u
								&& !any_split_c
								&& (both_pose_static || exact_rel_pose)
								&& delta_time == mCachedIsoGeomDeltaTime && mPrevStepHasMeshContact == mCachedIsoGeomMeshFlag
								&& mCombineFrictionMode != ECombineMode::Custom && mCombineRestitutionMode != ECombineMode::Custom)
							{
								uint32 gidx = output_cm->mCachedIsoGeomIdx;
								if (gidx >= mCachedIsoGeomCap
									|| mCachedIsoGeoms[gidx].mGen != mCachedIsoGeomGen
									|| mCachedIsoGeoms[gidx].mManifoldHandle != input_handle)
								{
									gidx = mCachedIsoGeomCount.fetch_add(1u, memory_order_relaxed);
									if (gidx >= mCachedIsoGeomCap)
									{
										output_cm->mCachedIsoGeomIdx = cInvalidIsoGeomIdx;
										gidx = cInvalidIsoGeomIdx;
									}
								}
								if (gidx < mCachedIsoGeomCap)
									cache_gidx = gidx;
							}
							const uint32 islot_c = (cache_gidx == cInvalidIsoGeomIdx) ? AllocateInlineIsoGeomSlot() : 0u;
							CompactIsoGeomPayload &cg = (cache_gidx != cInvalidIsoGeomIdx)
								? mCachedIsoGeoms[cache_gidx].mGeom
								: GetInlineIsoGeomBySlot(islot_c);
							nbias.StoreFloat4(reinterpret_cast<Float4 *>(cg.biasN));
							const bool all_non_neg_b = !Vec4::sLess(nbias, Vec4::sZero()).TestAnyTrue();
							const bool all_zero_b = Vec4::sEquals(nbias, Vec4::sZero()).TestAllTrue();
							cc.SetNonNegBias(all_non_neg_b);
							cc.SetZeroLambda(all_zero_l);
							if (all_zero_l)
								output_cm->mCapacity |= 0x80u;
							else
								output_cm->mCapacity &= 0x7Fu;

							const Vec3 t1 = world_space_normal.GetNormalizedPerpendicular();
							const Vec3 t2 = world_space_normal.Cross(t1);
							const Vec4 t1_4(t1), t2_4(t2);
							const Vec4 t1x = t1_4.SplatX(), t1y = t1_4.SplatY(), t1z = t1_4.SplatZ();
							const Vec4 t2x = t2_4.SplatX(), t2y = t2_4.SplatY(), t2z = t2_4.SplatZ();
							const Vec4 v_invm = Vec4::sReplicate(inv_m_sum_c);
							const Vec4 v_iso1 = Vec4::sReplicate(iso1);
							const Vec4 v_iso2 = Vec4::sReplicate(iso2);
							const bool dyn1_c = (emt1 == EMotionType::Dynamic);
							const bool dyn2_c = (emt2 == EMotionType::Dynamic);

							auto emit_compact4 = [&](Vec4Arg ax, Vec4Arg ay, Vec4Arg az,
								uint16 *o1x, uint16 *o1y, uint16 *o1z,
								uint16 *o2x, uint16 *o2y, uint16 *o2z,
								float *out_eff)
							{
								Vec4 inv_eff = v_invm;
								if (dyn1_c)
								{
									const Vec4 c1x = r1y * az - r1z * ay;
									const Vec4 c1y = r1z * ax - r1x * az;
									const Vec4 c1z = r1x * ay - r1y * ax;
									PlayForgeStore4F16(c1x, o1x);
									PlayForgeStore4F16(c1y, o1y);
									PlayForgeStore4F16(c1z, o1z);
									inv_eff += v_iso1 * (c1x * c1x + c1y * c1y + c1z * c1z);
								}
								if (dyn2_c)
								{
									const Vec4 c2x = r2y * az - r2z * ay;
									const Vec4 c2y = r2z * ax - r2x * az;
									const Vec4 c2z = r2x * ay - r2y * ax;
									PlayForgeStore4F16(c2x, o2x);
									PlayForgeStore4F16(c2y, o2y);
									PlayForgeStore4F16(c2z, o2z);
									inv_eff += v_iso2 * (c2x * c2x + c2y * c2y + c2z * c2z);
								}
								PlayForgeFastRcp4(inv_eff).StoreFloat4(reinterpret_cast<Float4 *>(out_eff));
							};

							emit_compact4(nx, ny, nz, cg.r1xN_x, cg.r1xN_y, cg.r1xN_z, cg.r2xN_x, cg.r2xN_y, cg.r2xN_z, cg.effMassN);
							if (any_split_c)
							{
								alignas(16) float sb[4];
								split_bvel_c.StoreFloat4(reinterpret_cast<Float4 *>(sb));
								const uint8 dm = uint8((dyn1_c ? 1u : 0u) | (dyn2_c ? 2u : 0u));
								alignas(16) float a1x[4], a1y[4], a1z[4], a2x[4], a2y[4], a2z[4];
								if (dyn1_c)
								{
									PlayForgeLoad4F16(cg.r1xN_x).StoreFloat4(reinterpret_cast<Float4 *>(a1x));
									PlayForgeLoad4F16(cg.r1xN_y).StoreFloat4(reinterpret_cast<Float4 *>(a1y));
									PlayForgeLoad4F16(cg.r1xN_z).StoreFloat4(reinterpret_cast<Float4 *>(a1z));
								}
								if (dyn2_c)
								{
									PlayForgeLoad4F16(cg.r2xN_x).StoreFloat4(reinterpret_cast<Float4 *>(a2x));
									PlayForgeLoad4F16(cg.r2xN_y).StoreFloat4(reinterpret_cast<Float4 *>(a2y));
									PlayForgeLoad4F16(cg.r2xN_z).StoreFloat4(reinterpret_cast<Float4 *>(a2z));
								}
								for (uint32 k = 0; k < np_c; ++k)
								{
									if (sb[k] > 0.0f)
									{
										const Vec3 r1n = dyn1_c ? Vec3(a1x[k], a1y[k], a1z[k]) : Vec3::sZero();
										const Vec3 r2n = dyn2_c ? Vec3(a2x[k], a2y[k], a2z[k]) : Vec3::sZero();
										PushSplitImpulsePoint(body1, body2, dm, world_space_normal, eff_inv_m1, eff_inv_m2, r1n, r2n, r1n * iso1, r2n * iso2, cg.effMassN[k], sb[k]);
									}
								}
							}
							emit_compact4(t1x, t1y, t1z, cg.r1xT1_x, cg.r1xT1_y, cg.r1xT1_z, cg.r2xT1_x, cg.r2xT1_y, cg.r2xT1_z, cg.effMassF1);
							emit_compact4(t2x, t2y, t2z, cg.r1xT2_x, cg.r1xT2_y, cg.r1xT2_z, cg.r2xT2_x, cg.r2xT2_y, cg.r2xT2_z, cg.effMassF2);

							if (np_c < 4u)
							{
								for (uint32 i = np_c; i < 4u; ++i)
								{
									cg.effMassN[i] = 0.0f; cg.biasN[i] = 0.0f;
									cg.effMassF1[i] = 0.0f; cg.effMassF2[i] = 0.0f;
									cg.r1xN_x[i] = 0u; cg.r1xN_y[i] = 0u; cg.r1xN_z[i] = 0u;
									cg.r2xN_x[i] = 0u; cg.r2xN_y[i] = 0u; cg.r2xN_z[i] = 0u;
									cg.r1xT1_x[i] = 0u; cg.r1xT1_y[i] = 0u; cg.r1xT1_z[i] = 0u;
									cg.r2xT1_x[i] = 0u; cg.r2xT1_y[i] = 0u; cg.r2xT1_z[i] = 0u;
									cg.r1xT2_x[i] = 0u; cg.r1xT2_y[i] = 0u; cg.r1xT2_z[i] = 0u;
									cg.r2xT2_x[i] = 0u; cg.r2xT2_y[i] = 0u; cg.r2xT2_z[i] = 0u;
								}
							}

							// PlayForge v7-30 / v7-32: Finalize CachedIsoGeom metadata (cg already written directly into geom.mGeom!)
							if (cache_gidx != cInvalidIsoGeomIdx)
							{
								CachedIsoGeom &geom = mCachedIsoGeoms[cache_gidx];
								geom.mBody1Ver = body1->GetPoseVersion();
								geom.mBody2Ver = body2->GetPoseVersion();
								geom.mBody1RotVer = body1->GetRotVersion();
								geom.mBody2RotVer = body2->GetRotVersion();
								geom.mQuietMask = uint8((quiet1 ? 1u : 0u) | (quiet2 ? 2u : 0u));
								geom.mPairType = pt_c;
								geom.mWorldSpaceNormal = cc.mWorldSpaceNormal;
								geom.mCombinedFriction = cc.mCombinedFriction;
								geom.mInvMass1 = cc.mInvMass1;
								geom.mInvMass2 = cc.mInvMass2;
								geom.mManifoldHandle = input_handle;
								geom.mBody1ID = body1->GetID().GetIndexAndSequenceNumber();
								geom.mBody2ID = body2->GetID().GetIndexAndSequenceNumber();
								geom.mNumPoints = uint8(np_c);
								geom.mBiasFlags = uint8((all_zero_b ? 1u : 0u) | (all_non_neg_b ? 2u : 0u) | (exact_rel_pose ? 4u : 0u));
								geom.mGen = mCachedIsoGeomGen;
								output_cm->mCachedIsoGeomIdx = cache_gidx;
								mFullSlot[constraint_idx] = cCompactIsoGeomRefBit | cache_gidx;
							}
							else
							{
								mFullSlot[constraint_idx] = cCompactIsoGeomRefBit | cCompactIsoInlineBit | islot_c;
							}
							if (mRecordPersistentContacts)
							{
								const uint32 raw_g = output_cm->mCachedIsoGeomIdx;
								const uint32 rec_gidx = (raw_g != cInvalidIsoGeomIdx && cc.IsZeroLambda() && cc.IsNonNegBias()) ? (raw_g | cEntryZeroDeferFlag) : raw_g;
								mCurrPersistentContacts[constraint_idx] = { body1->GetID(), body2->GetID(), input_handle, rec_gidx, const_cast<CachedBodyPair *>(&input_cbp) };
							}
							mUpdateContext->mIslandBuilder->LinkContact(constraint_idx, act1_c, act2_c);
							wrote_compact = true;
						}
					}
				}
			}
			if (!wrote_compact)
			{
				if (in_place)
				{
					output_cm->mCachedIsoGeomIdx = cInvalidIsoGeomIdx;
					output_cm->mCapacity &= 0x7Fu;
				}
				if (!has_transform_body1)
				{
					transform_body1 = RMat44::sRotationTranslation(rot1, com1);
					has_transform_body1 = true;
				}
				const uint32 fslot = AllocateFullConstraintSlot();
				mFullSlot[constraint_idx] = fslot;
				ContactConstraint &constraint = GetFullConstraintBySlot(fslot);
#else
				ContactConstraint &constraint = mConstraints[constraint_idx];
#endif
				if (!use_stage11d)
					new (&constraint) ContactConstraint();
				constraint.mBody1 = body1;
				constraint.mBody2 = body2;
				constraint.mSortKey = MakeSpatialSortKey(*body1, *body2, input_key.GetSubShapeID1(), input_key.GetSubShapeID2(), input_hash);
				world_space_normal.StoreFloat3(&constraint.mWorldSpaceNormal);
				constraint.mCombinedFriction = settings.mCombinedFriction;
				constraint.mQuietStaticMask = uint8((quiet1 ? 1u : 0u) | (quiet2 ? 2u : 0u) | (has_f_bias ? 0x40u : 0u));
				constraint.mInvMass1 = eff_inv_m1;
				constraint.mInvInertiaScale1 = eff_inv_i_scale1;
				constraint.mInvMass2 = eff_inv_m2;
				constraint.mInvInertiaScale2 = eff_inv_i_scale2;
				if (use_stage11d)
					constraint.mContactPoints.resize_uninitialized(output_cm->mNumContactPoints);
				else
					constraint.mContactPoints.resize(output_cm->mNumContactPoints);
				for (uint32 i = 0; i < output_cm->mNumContactPoints; ++i)
				{
					CachedContactPoint &ccp = output_cm->mContactPoints[i];
					WorldContactPoint &wcp = constraint.mContactPoints[i];
					wcp.mNonPenetrationConstraint.SetTotalLambda(ccp.mNonPenetrationLambda);
					wcp.mFrictionConstraint1.SetTotalLambda(ccp.mFrictionLambda[0]);
					wcp.mFrictionConstraint2.SetTotalLambda(ccp.mFrictionLambda[1]);
					wcp.mContactPoint = &ccp;
				}

				JPH_DET_LOG("GetContactsFromCache: id1: " << constraint.mBody1->GetID() << " id2: " << constraint.mBody2->GetID() << " key: " << constraint.mSortKey);

				// Calculate friction and non-penetration constraint properties for all contact points
				CalculateFrictionAndNonPenetrationConstraintProperties(constraint, settings, delta_time, gravity, transform_body1, transform_body2, *body1, *body2);

				// Notify island builder
				mUpdateContext->mIslandBuilder->LinkContact(constraint_idx,
					quiet1 ? Body::cInactiveIndex : body1->GetIndexInActiveBodiesInternal(),
					quiet2 ? Body::cInactiveIndex : body2->GetIndexInActiveBodiesInternal());
				if (mRecordPersistentContacts)
					mCurrPersistentContacts[constraint_idx] = { body1->GetID(), body2->GetID(), input_handle, 0xFFFFFFFFu, const_cast<CachedBodyPair *>(&input_cbp) };

			#ifdef JPH_DEBUG_RENDERER
				// Draw the manifold
				if (sDrawContactManifolds)
					constraint.Draw(DebugRenderer::sInstance, Color::sYellow);
			#endif // JPH_DEBUG_RENDERER
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			}
#endif

		#ifdef JPH_TRACK_SIMULATION_STATS
			// Track new contact constraints
			if (!body1->IsStatic())
				body1->GetMotionPropertiesUnchecked()->GetSimulationStats().mNumContactConstraints.fetch_add(1, memory_order_relaxed);
			if (!body2->IsStatic())
				body2->GetMotionPropertiesUnchecked()->GetSimulationStats().mNumContactConstraints.fetch_add(1, memory_order_relaxed);
		#endif
		}

		// Mark contact as persisted so that we won't fire OnContactRemoved callbacks
		if (!in_place)
			input_cm.mFlags |= (uint16)CachedManifold::EFlags::ContactPersisted;

		// Fetch the next manifold
		input_handle = input_cm.mNextWithSameBodyPair;
		if (mRecordPersistentContacts && input_handle != ManifoldMap::cInvalidHandle)
			mCurrStepHasMultiManifold.store(true, memory_order_relaxed);
	}
	while (input_handle != ManifoldMap::cInvalidHandle);
	if (!in_place)
		output_cbp->mFirstCachedManifold = output_handle;
}

ContactConstraintManager::BodyPairHandle ContactConstraintManager::AddBodyPair(ContactAllocator &ioContactAllocator, const Body &inBody1, const Body &inBody2, BodyPairCacheContext *ioCacheCtx)
{
	CachedBodyPair *cbp = nullptr;
	const Body *body1 = nullptr;
	const Body *body2 = nullptr;

	// PlayForge v7-9: Reuse live in-place cache entry found by GetContactsFromCache (skips re-hash & FindLive!)
	if (mInPlaceCacheActive && ioCacheCtx != nullptr && ioCacheCtx->mLiveEntry != nullptr)
	{
		cbp = reinterpret_cast<CachedBodyPair *>(ioCacheCtx->mLiveEntry);
	}
	else
	{
		// Swap bodies so that body 1 id < body 2 id
		if (inBody1.GetID() < inBody2.GetID())
		{
			body1 = &inBody1;
			body2 = &inBody2;
		}
		else
		{
			body1 = &inBody2;
			body2 = &inBody1;
		}

		// Add or reuse an entry in-place (Stage 10A-1)
		BodyPair body_pair_key(body1->GetID(), body2->GetID());
		uint64 body_pair_hash = (ioCacheCtx != nullptr && ioCacheCtx->mHasHash) ? ioCacheCtx->mHash : body_pair_key.GetHash();
		ManifoldCache &write_cache = mCache[mCacheWriteIdx];
		BPKeyValue *body_pair_kv = (mInPlaceCacheActive && !(ioCacheCtx != nullptr && ioCacheCtx->mProbedLiveNotFound))
			? write_cache.FindLive(body_pair_key, body_pair_hash)
			: nullptr;
		if (body_pair_kv == nullptr)
		{
			body_pair_kv = write_cache.Create(ioContactAllocator, body_pair_key, body_pair_hash);
			if (body_pair_kv == nullptr)
				return nullptr; // Out of cache space
			cbp = &body_pair_kv->GetValue();
			if (ioCacheCtx != nullptr && mInPlaceCacheActive)
			{
				ioCacheCtx->mProbedLiveNotFound = true;
				ioCacheCtx->mPrevFirstManifold = ManifoldMap::cInvalidHandle;
			}
		}
		else
		{
			cbp = &body_pair_kv->GetValue();
			if (ioCacheCtx != nullptr && mInPlaceCacheActive)
				ioCacheCtx->mPrevFirstManifold = cbp->mFirstCachedManifold;
		}
	}

	cbp->mFirstCachedManifold = ManifoldMap::cInvalidHandle;
	cbp->mGskOct = 0u;
	cbp->mSepMargin = 0.0f;
	cbp->mStepTag = mInPlaceStepCounter;

	// PlayForge v7-9: Reuse canonical relative transform already computed in GetContactsFromCache or DirectQuat
	if (ioCacheCtx != nullptr && ioCacheCtx->mHasDelta)
	{
		ioCacheCtx->mDeltaPos.StoreFloat3(&cbp->mDeltaPosition);
		ioCacheCtx->mDeltaRot.StoreFloat3(&cbp->mDeltaRotation);
		return cbp;
	}

	if (body1 == nullptr)
	{
		if (inBody1.GetID() < inBody2.GetID())
		{
			body1 = &inBody1;
			body2 = &inBody2;
		}
		else
		{
			body1 = &inBody2;
			body2 = &inBody1;
		}
	}

	// Get relative translation
	Quat inv_r1 = body1->GetRotation().Conjugated();
	Vec3 delta_position = inv_r1 * Vec3(body2->GetCenterOfMassPosition() - body1->GetCenterOfMassPosition());

	// Store it
	delta_position.StoreFloat3(&cbp->mDeltaPosition);

	// Determine relative orientation
	Quat delta_rotation = inv_r1 * body2->GetRotation();

	// Store it
	delta_rotation.StoreFloat3(&cbp->mDeltaRotation);

	return cbp;
}

void ContactConstraintManager::SetBodyPairGskAxis(BodyPairHandle inBodyPairHandle, const Body &inBody1, const Body &inBody2, Vec3Arg inAxisInBody1Space)
{
	if (inBodyPairHandle == nullptr)
		return;
	CachedBodyPair *cbp = reinterpret_cast<CachedBodyPair *>(inBodyPairHandle);
	Vec3 axis_canonical = inAxisInBody1Space;
	if (!(inBody1.GetID() < inBody2.GetID()))
	{
		Quat q_1_to_2 = inBody2.GetRotation().Conjugated() * inBody1.GetRotation();
		axis_canonical = -(q_1_to_2 * axis_canonical);
	}
	cbp->mGskOct = PlayForgeEncodeOctAxis(axis_canonical);
}

void ContactConstraintManager::SetBodyPairSepMargin(BodyPairHandle inBodyPairHandle, float inSepMargin)
{
	if (inBodyPairHandle == nullptr)
		return;
	reinterpret_cast<CachedBodyPair *>(inBodyPairHandle)->mSepMargin = inSepMargin;
}

template <EMotionType Type1, EMotionType Type2>
bool ContactConstraintManager::TemplatedAddContactConstraint(ContactAllocator &ioContactAllocator, BodyPairHandle inBodyPairHandle, Body &inBody1, Body &inBody2, const ContactManifold &inManifold, const BodyPairCacheContext *inCacheCtx)
{
	// Calculate hash
	SubShapeIDPair key { inBody1.GetID(), inManifold.mSubShapeID1, inBody2.GetID(), inManifold.mSubShapeID2 };
	uint64 key_hash = key.GetHash();

	// Determine number of contact points
	int num_contact_points = (int)inManifold.mRelativeContactPointsOn1.size();
	JPH_ASSERT(num_contact_points <= MaxContactPoints);
	JPH_ASSERT(num_contact_points == (int)inManifold.mRelativeContactPointsOn2.size());

	// Reserve space for new contact cache entry (Stage 10A-1: reuse existing CachedManifold in-place when mInPlaceCacheActive!)
	// Note that for dynamic vs dynamic we always require the first body to have a lower body id to get a consistent key
	// under which to look up the contact
	ManifoldCache &write_cache = mCache[mCacheWriteIdx];
	const bool in_place = mInPlaceCacheActive;
	const bool alloc_max_cap = (mContactListener == nullptr) && ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 1) != 0);
	CachedContactPoint saved_old_pts[MaxContactPoints];
	const CachedContactPoint *ccp_start = nullptr;
	const CachedContactPoint *ccp_end = nullptr;
	MKeyValue *new_manifold_kv = nullptr;
	bool link_manifold = true;
	const uint16 cur_tag = uint16((mInPlaceStepCounter & 0x3FFFu) << 2);
	const uint16 prev_tag = uint16(((mInPlaceStepCounter - 1u) & 0x3FFFu) << 2);
	if (in_place)
	{
		// PlayForge v7-20: Zero-hash direct CachedManifold reuse via mPrevFirstManifold (already L1-prefetched by ProcessBodyPairBatch!)
		MKeyValue *existing_kv = nullptr;
		bool probed_direct = false;
		if (inCacheCtx != nullptr)
		{
			if (inCacheCtx->mPrevFirstManifold != ManifoldMap::cInvalidHandle)
			{
				MKeyValue *cand_kv = write_cache.FromHandleLive(inCacheCtx->mPrevFirstManifold);
				if (cand_kv->GetKey() == key)
				{
					existing_kv = cand_kv;
					probed_direct = true;
				}
			}
			else if (inCacheCtx->mProbedLiveNotFound
				&& inManifold.mSubShapeID1 == SubShapeID()
				&& inManifold.mSubShapeID2 == SubShapeID()
				&& reinterpret_cast<const CachedBodyPair *>(inBodyPairHandle)->mFirstCachedManifold == ManifoldMap::cInvalidHandle)
			{
				probed_direct = true;
			}
		}
		if (!probed_direct)
			existing_kv = write_cache.FindLive(key, key_hash);
		if (existing_kv != nullptr)
		{
			CachedManifold *existing_cm = &existing_kv->GetValue();
			const uint16 prev_flags = existing_cm->mFlags.load(memory_order_relaxed);
			// Only inherit warm-start impulses if this manifold was active on the immediately preceding step (zero stale lambda leaks!)
			if ((prev_flags & 0xFFFCu) == prev_tag)
			{
				const int old_n = min<int>(existing_cm->mNumContactPoints, MaxContactPoints);
				if (old_n > 0)
				{
					memcpy(saved_old_pts, existing_cm->mContactPoints, sizeof(CachedContactPoint) * old_n);
					ccp_start = saved_old_pts;
					ccp_end = saved_old_pts + old_n;
				}
			}
			if ((existing_cm->mCapacity & 0x7Fu) >= num_contact_points)
			{
				new_manifold_kv = existing_kv;
				existing_cm->mNumContactPoints = uint8(num_contact_points);
				existing_cm->mCapacity &= 0x7Fu;
				existing_cm->mFlags.store(uint16(cur_tag | uint16(CachedManifold::EFlags::ContactPersisted)), memory_order_relaxed);
				// If already linked in this step (rare duplicate subshape), do not re-push onto cbp list (prevents cycle)
				if ((prev_flags & 0xFFFCu) == cur_tag)
					link_manifold = false;
			}
			else
			{
				new_manifold_kv = write_cache.CreateWithCapacity(ioContactAllocator, key, key_hash, num_contact_points, MaxContactPoints);
				if (new_manifold_kv == nullptr)
					return false;
				new_manifold_kv->GetValue().mFlags.store(cur_tag, memory_order_relaxed);
			}
		}
		else
		{
			new_manifold_kv = write_cache.CreateWithCapacity(ioContactAllocator, key, key_hash, num_contact_points, MaxContactPoints);
			if (new_manifold_kv == nullptr)
				return false;
			new_manifold_kv->GetValue().mFlags.store(cur_tag, memory_order_relaxed);
		}
	}
	else
	{
		new_manifold_kv = alloc_max_cap
			? write_cache.CreateWithCapacity(ioContactAllocator, key, key_hash, num_contact_points, MaxContactPoints)
			: write_cache.Create(ioContactAllocator, key, key_hash, num_contact_points);
		if (new_manifold_kv == nullptr)
			return false; // Out of cache space
		new_manifold_kv->GetValue().mFlags.store(cur_tag, memory_order_relaxed);
	}
	CachedManifold *new_manifold = &new_manifold_kv->GetValue();
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	new_manifold->mCachedIsoGeomIdx = cInvalidIsoGeomIdx;
#endif

	// PlayForge v7-20: Use direct 3x3 rotation matrix (skips GetInverseCenterOfMassTransform translation inversion + redundant Normalized sqrt)
	const Mat44 rot2 = Mat44::sRotation(inBody2.GetRotation());
	Vec3 n2_ls = rot2.Multiply3x3Transposed(inManifold.mWorldSpaceNormal);
	if (abs(n2_ls.LengthSq() - 1.0f) > 1.0e-3f)
		n2_ls = n2_ls.Normalized();
	n2_ls.StoreFloat3(&new_manifold->mContactNormal);

	// Settings object that gets passed to the callback
	ContactSettings settings;
	const bool pf_fast_setup = (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 32) != 0;
	if (pf_fast_setup)
	{
		settings.mCombinedFriction = CombineFrictionFast(inBody1, inManifold.mSubShapeID1, inBody2, inManifold.mSubShapeID2);
		settings.mCombinedRestitution = CombineRestitutionFast(inBody1, inManifold.mSubShapeID1, inBody2, inManifold.mSubShapeID2);
	}
	else
	{
		settings.mCombinedFriction = mCombineFriction(inBody1, inManifold.mSubShapeID1, inBody2, inManifold.mSubShapeID2);
		settings.mCombinedRestitution = mCombineRestitution(inBody1, inManifold.mSubShapeID1, inBody2, inManifold.mSubShapeID2);
	}
	settings.mIsSensor = inBody1.IsSensor() || inBody2.IsSensor();

	// Get the contact points for the old cache entry (in-place mode already fetched them above!)
	if (!in_place)
	{
		const MKeyValue *old_manifold_kv = ((mCacheWriteIdx ^ 1) == 1 && !mCache1Initialized)
			? nullptr
			: mCache[mCacheWriteIdx ^ 1].Find(key, key_hash);
		if (old_manifold_kv != nullptr)
		{
			// Call point persisted listener
			if (mContactListener != nullptr)
				mContactListener->OnContactPersisted(inBody1, inBody2, inManifold, settings);

			// Fetch the contact points from the old manifold
			const CachedManifold *old_manifold = &old_manifold_kv->GetValue();
			ccp_start = old_manifold->mContactPoints;
			ccp_end = ccp_start + old_manifold->mNumContactPoints;

			// Mark contact as persisted so that we won't fire OnContactRemoved callbacks
			old_manifold->mFlags |= (uint16)CachedManifold::EFlags::ContactPersisted;
		}
		else
		{
			// Call point added listener
			if (mContactListener != nullptr)
				mContactListener->OnContactAdded(inBody1, inBody2, inManifold, settings);
		}
	}

	// PlayForge v7-20: Use pure 3x3 rotation matrix & COM deltas directly (skips GetInverseCenterOfMassTransform translation inversion!)
	const Mat44 rot1 = Mat44::sRotation(inBody1.GetRotation());
	const RVec3 com1 = inBody1.GetCenterOfMassPosition();
	const RVec3 com2 = inBody2.GetCenterOfMassPosition();
	const Vec3 base_rel_com1 = Vec3(inManifold.mBaseOffset - com1);
	const Vec3 d_com = Vec3(com2 - com1);

	bool contact_constraint_created = false;

	// If one of the bodies is a sensor, don't actually create the constraint
	JPH_ASSERT(settings.mIsSensor || !(inBody1.IsSensor() || inBody2.IsSensor()), "Sensors cannot be converted into regular bodies by a contact callback!");
	if (!settings.mIsSensor
		&& ((Type1 == EMotionType::Dynamic && settings.mInvMassScale1 != 0.0f) // One of the bodies must have mass to be able to create a contact constraint
			|| (Type2 == EMotionType::Dynamic && settings.mInvMassScale2 != 0.0f)))
	{
		// Add contact constraint
		uint32 constraint_idx = AllocateConstraintIndex(ioContactAllocator);
		if (constraint_idx >= mStepMaxConstraints)
		{
			ioContactAllocator.mErrors |= EPhysicsUpdateError::ContactConstraintsFull;

			// Manifold has been created already, we're not filling it in, so we need to reset the contact number of points.
			// Note that we don't hook it up to the body pair cache so that it won't be used as a cache during the next simulation.
			new_manifold->mNumContactPoints = 0;
			return false;
		}

		// We will create a contact constraint
		contact_constraint_created = true;
		ioContactAllocator.mNumContactPoints += uint(num_contact_points);

		const bool has_f_bias = (settings.mCombinedFriction > 0.0f)
			&& (settings.mRelativeLinearSurfaceVelocity != Vec3::sZero() || settings.mRelativeAngularSurfaceVelocity != Vec3::sZero());
		const uint8 quiet_static_mask = uint8(((Type1 == EMotionType::Static && inBody1.IsDynamic()) ? 1u : 0u)
			| ((Type2 == EMotionType::Static && inBody2.IsDynamic()) ? 2u : 0u)
			| (has_f_bias ? 0x40u : 0u));
		// Get time step and gravity
		float delta_time = mUpdateContext->mStepDeltaTime;
		Vec3 gravity = mUpdateContext->mPhysicsSystem->GetGravity();

		// PlayForge v7-39: Record static/kinematic support normals & apply Havok-style directional pinch mass-ratio stabilization
		RecordSupportAndStabilizePinch(inBody1, Type1 == EMotionType::Dynamic, inBody2, Type2 == EMotionType::Dynamic, inManifold.mWorldSpaceNormal, settings);

		const float eff_inv_m1 = (Type1 != EMotionType::Static && inBody1.GetMotionPropertiesUnchecked() != nullptr) ? settings.mInvMassScale1 * inBody1.GetMotionPropertiesUnchecked()->GetInverseMassUnchecked() : 0.0f;
		const float eff_inv_i_scale1 = (Type1 != EMotionType::Static) ? settings.mInvInertiaScale1 : 0.0f;
		const float eff_inv_m2 = (Type2 != EMotionType::Static && inBody2.GetMotionPropertiesUnchecked() != nullptr) ? settings.mInvMassScale2 * inBody2.GetMotionPropertiesUnchecked()->GetInverseMassUnchecked() : 0.0f;
		const float eff_inv_i_scale2 = (Type2 != EMotionType::Static) ? settings.mInvInertiaScale2 : 0.0f;

		JPH_DET_LOG("TemplatedAddContactConstraint: id1: " << inBody1.GetID() << " id2: " << inBody2.GetID() << " key: " << key_hash);

		// Notify island builder
		mUpdateContext->mIslandBuilder->LinkContact(constraint_idx,
			Type1 == EMotionType::Static ? Body::cInactiveIndex : inBody1.GetIndexInActiveBodiesInternal(),
			Type2 == EMotionType::Static ? Body::cInactiveIndex : inBody2.GetIndexInActiveBodiesInternal());

		// Calculate scaled mass and inertia
		float inv_m1 = 0.0f, inv_m2 = 0.0f;
		float iso_inv_i1 = 0.0f, iso_inv_i2 = 0.0f;
		bool use_iso_setup = pf_fast_setup;
		if constexpr (Type1 == EMotionType::Dynamic)
		{
			const MotionProperties *mp1 = inBody1.GetMotionPropertiesUnchecked();
			inv_m1 = settings.mInvMassScale1 * mp1->GetInverseMass();
			if (use_iso_setup)
			{
				iso_inv_i1 = sTryGetIsoInvI(inBody1, settings.mInvInertiaScale1);
				if (iso_inv_i1 <= 0.0f) use_iso_setup = false;
			}
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			const MotionProperties *mp2 = inBody2.GetMotionPropertiesUnchecked();
			inv_m2 = settings.mInvMassScale2 * mp2->GetInverseMass();
			if (use_iso_setup)
			{
				iso_inv_i2 = sTryGetIsoInvI(inBody2, settings.mInvInertiaScale2);
				if (iso_inv_i2 <= 0.0f) use_iso_setup = false;
			}
		}

		Mat44 inv_i1, inv_i2;
		if (!use_iso_setup)
		{
			if constexpr (Type1 == EMotionType::Dynamic)
				inv_i1 = settings.mInvInertiaScale1 * inBody1.GetMotionPropertiesUnchecked()->GetInverseInertiaForRotation(rot1);
			else
				inv_i1 = Mat44::sZero();

			if constexpr (Type2 == EMotionType::Dynamic)
				inv_i2 = settings.mInvInertiaScale2 * inBody2.GetMotionPropertiesUnchecked()->GetInverseInertiaForRotation(rot2);
			else
				inv_i2 = Mat44::sZero();
		}

		// PlayForge v7-20: Mirror cache-hit Stage 10B mesh-contact detection & Baumgarte stabilization on cache-miss contacts!
		bool is_mesh_contact = false;
		if constexpr (Type1 != EMotionType::Dynamic)
			is_mesh_contact |= inBody1.IsCachedMeshShape();
		if constexpr (Type2 != EMotionType::Dynamic)
			is_mesh_contact |= inBody2.IsCachedMeshShape();
		if (is_mesh_contact && !mHasMeshContact.load(memory_order_relaxed))
			mHasMeshContact.store(true, memory_order_relaxed);
		bool is_ccd_pair = false;
		if constexpr (Type1 == EMotionType::Dynamic)
			is_ccd_pair |= (inBody1.GetMotionPropertiesUnchecked()->GetMotionQuality() == EMotionQuality::LinearCast);
		if constexpr (Type2 == EMotionType::Dynamic)
			is_ccd_pair |= (inBody2.GetMotionPropertiesUnchecked()->GetMotionQuality() == EMotionQuality::LinearCast);
		const bool stage10_baumgarte = ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0) && !is_mesh_contact && !mPrevStepHasMeshContact && !is_ccd_pair && !mStepHasCCDBodies;
		const float pf_pen_slop = mPhysicsSettings.mPenetrationSlop;
		const float pf_baumgarte_rate = stage10_baumgarte ? (mPhysicsSettings.mBaumgarte / delta_time) : 0.0f;

		// Calculate tangents directly from world-space normal (zero mConstraints touch!)
		const Vec3 t1 = inManifold.mWorldSpaceNormal.GetNormalizedPerpendicular();
		const Vec3 t2 = inManifold.mWorldSpaceNormal.Cross(t1);

		const bool use_stage11d_add = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 8) != 0;
		const float inv_m_sum_add = ((Type1 == EMotionType::Dynamic) ? inv_m1 : 0.0f) + ((Type2 == EMotionType::Dynamic) ? inv_m2 : 0.0f);
		const bool fast_common_base_add = use_stage11d_add
			&& !is_mesh_contact && !mStepHasCCDBodies
			&& settings.mCombinedFriction > 0.0f
			&& settings.mCombinedRestitution == 0.0f
			&& settings.mRelativeLinearSurfaceVelocity == Vec3::sZero()
			&& settings.mRelativeAngularSurfaceVelocity == Vec3::sZero()
			&& inv_m_sum_add > 0.0f;
		const bool fast_common4_add = fast_common_base_add && num_contact_points == 4;

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		// PlayForge v7-23 / v7-30: Zero-double-allocation 320B CompactIsoContact direct write for ALL 1..4-point isotropic collisions!
		// Eliminates 960B ContactConstraint allocation, mFullOverflowChunks heap spikes, and WarmStart MaterializeCompactIsoToFull cascades on tumbling blast cubes (#91)!
		const bool write_compact_add = fast_common_base_add && num_contact_points >= 1 && num_contact_points <= 4
			&& use_iso_setup && mCompactIso != nullptr
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH)
			&& PlayForgeCpuHasAvx2()
#endif
			&& Type1 != EMotionType::Kinematic && Type2 != EMotionType::Kinematic
			&& (Type1 != EMotionType::Dynamic || settings.mInvInertiaScale1 == 1.0f)
			&& (Type2 != EMotionType::Dynamic || settings.mInvInertiaScale2 == 1.0f);
		if (write_compact_add)
		{
			const uint32 np_add = uint32(num_contact_points);
			const uint32 i1 = min<uint32>(1u, np_add - 1u);
			const uint32 i2 = min<uint32>(2u, np_add - 1u);
			const uint32 i3 = np_add - 1u;
			const Vec4 brc4(base_rel_com1);
			const Vec4 brcx = brc4.SplatX(), brcy = brc4.SplatY(), brcz = brc4.SplatZ();
			const Mat44 q1_t = Mat44(
				Vec4(inManifold.mRelativeContactPointsOn1[0]),
				Vec4(inManifold.mRelativeContactPointsOn1[i1]),
				Vec4(inManifold.mRelativeContactPointsOn1[i2]),
				Vec4(inManifold.mRelativeContactPointsOn1[i3])).Transposed();
			const Vec4 v1x = brcx + q1_t.GetColumn4(0), v1y = brcy + q1_t.GetColumn4(1), v1z = brcz + q1_t.GetColumn4(2);

			const Mat44 q2_t = Mat44(
				Vec4(inManifold.mRelativeContactPointsOn2[0]),
				Vec4(inManifold.mRelativeContactPointsOn2[i1]),
				Vec4(inManifold.mRelativeContactPointsOn2[i2]),
				Vec4(inManifold.mRelativeContactPointsOn2[i3])).Transposed();
			const Vec4 v2x = brcx + q2_t.GetColumn4(0), v2y = brcy + q2_t.GetColumn4(1), v2z = brcz + q2_t.GetColumn4(2);

			const Vec4 dc4(d_com);
			const Vec4 dcx = dc4.SplatX(), dcy = dc4.SplatY(), dcz = dc4.SplatZ();

			const Vec4 r1c0 = rot1.GetColumn4(0), r1c1 = rot1.GetColumn4(1), r1c2 = rot1.GetColumn4(2);
			const Vec4 p1lx = r1c0.SplatX() * v1x + r1c0.SplatY() * v1y + r1c0.SplatZ() * v1z;
			const Vec4 p1ly = r1c1.SplatX() * v1x + r1c1.SplatY() * v1y + r1c1.SplatZ() * v1z;
			const Vec4 p1lz = r1c2.SplatX() * v1x + r1c2.SplatY() * v1y + r1c2.SplatZ() * v1z;
			const Mat44 p1l_m = Mat44(p1lx, p1ly, p1lz, Vec4::sZero()).Transposed();

			const Vec4 v2dx = v2x - dcx, v2dy = v2y - dcy, v2dz = v2z - dcz;
			const Vec4 r2c0 = rot2.GetColumn4(0), r2c1 = rot2.GetColumn4(1), r2c2 = rot2.GetColumn4(2);
			const Vec4 p2lx = r2c0.SplatX() * v2dx + r2c0.SplatY() * v2dy + r2c0.SplatZ() * v2dz;
			const Vec4 p2ly = r2c1.SplatX() * v2dx + r2c1.SplatY() * v2dy + r2c1.SplatZ() * v2dz;
			const Vec4 p2lz = r2c2.SplatX() * v2dx + r2c2.SplatY() * v2dy + r2c2.SplatZ() * v2dz;
			const Mat44 p2l_m = Mat44(p2lx, p2ly, p2lz, Vec4::sZero()).Transposed();

			CompactIsoContact &cc = mCompactIso[constraint_idx];
			cc.mBody1 = &inBody1;
			cc.mBody2 = &inBody2;
			cc.mCachedPtsBase = &new_manifold->mContactPoints[0];
			cc.mSortKey = MakeSpatialSortKey(inBody1, inBody2, inManifold.mSubShapeID1, inManifold.mSubShapeID2, key_hash);
			inManifold.mWorldSpaceNormal.StoreFloat3(&cc.mWorldSpaceNormal);
			cc.mCombinedFriction = settings.mCombinedFriction;
			cc.mInvMass1 = eff_inv_m1;
			cc.mInvMass2 = eff_inv_m2;
			cc.mNumPoints = uint8(np_add);
			cc.mQuietStaticMask = uint8(((Type1 == EMotionType::Static && inBody1.IsDynamic()) ? 1u : 0u)
				| ((Type2 == EMotionType::Static && inBody2.IsDynamic()) ? 2u : 0u));
			const uint32 act1_add = (Type1 == EMotionType::Dynamic) ? inBody1.GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
			const uint32 act2_add = (Type2 == EMotionType::Dynamic) ? inBody2.GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
			const uint8 pt_add = (Type1 == EMotionType::Dynamic) ? ((Type2 == EMotionType::Dynamic) ? 0u : 1u) : 2u;
			cc.SetPackedActiveIndices(act1_add, act2_add, pt_add);

			const float max_dist_sq = mPhysicsSettings.mContactPointPreserveLambdaMaxDistSq;
			bool all_zero_l = true;
			for (uint32 i = 0; i < np_add; ++i)
			{
				const Vec3 p1_ls = p1l_m.GetColumn3(int(i));
				const Vec3 p2_ls = p2l_m.GetColumn3(int(i));
				bool lambda_set = false;
				for (const CachedContactPoint *ccp = ccp_start; ccp < ccp_end; ccp++)
					if (Vec3::sLoadFloat3Unsafe(ccp->mPosition1).IsClose(p1_ls, max_dist_sq)
						&& Vec3::sLoadFloat3Unsafe(ccp->mPosition2).IsClose(p2_ls, max_dist_sq))
					{
						cc.lambdaN[i]  = ccp->mNonPenetrationLambda;
						cc.lambdaF1[i] = ccp->mFrictionLambda[0];
						cc.lambdaF2[i] = ccp->mFrictionLambda[1];
						if (cc.lambdaN[i] != 0.0f || cc.lambdaF1[i] != 0.0f || cc.lambdaF2[i] != 0.0f)
							all_zero_l = false;
						lambda_set = true;
						break;
					}
				if (!lambda_set)
				{
					cc.lambdaN[i] = 0.0f;
					cc.lambdaF1[i] = 0.0f;
					cc.lambdaF2[i] = 0.0f;
				}
				CachedContactPoint &cp = new_manifold->mContactPoints[i];
				p1_ls.StoreFloat3(&cp.mPosition1);
				p2_ls.StoreFloat3(&cp.mPosition2);
				cp.mNonPenetrationLambda = cc.lambdaN[i];
				cp.mFrictionLambda[0] = cc.lambdaF1[i];
				cp.mFrictionLambda[1] = cc.lambdaF2[i];
			}
			for (uint32 i = np_add; i < 4u; ++i)
			{
				cc.lambdaN[i] = 0.0f;
				cc.lambdaF1[i] = 0.0f;
				cc.lambdaF2[i] = 0.0f;
			}

			const Vec4 half = Vec4::sReplicate(0.5f);
			const Vec4 r1x = half * (v1x + v2x), r1y = half * (v1y + v2y), r1z = half * (v1z + v2z);
			const Vec4 r2x = r1x - dcx, r2y = r1y - dcy, r2z = r1z - dcz;

			const Vec4 n4(inManifold.mWorldSpaceNormal);
			const Vec4 nx = n4.SplatX(), ny = n4.SplatY(), nz = n4.SplatZ();
			const Vec4 pen = (v1x - v2x) * nx + (v1y - v2y) * ny + (v1z - v2z) * nz;
			Vec4 nbias = Vec4::sMax(Vec4::sZero(), -pen * Vec4::sReplicate(1.0f / delta_time));
			Vec4 split_bvel_ca = Vec4::sZero();
			bool any_split_ca = false;
			if (pf_baumgarte_rate > 0.0f)
			{
				const Vec4 excess = pen - Vec4::sReplicate(pf_pen_slop);
				const UVec4 has_ex = Vec4::sGreater(excess, Vec4::sZero());
				if (has_ex.TestAnyTrue())
				{
					const Vec4 total_bv = Vec4::sMin(Vec4::sMax(Vec4::sZero(), excess * Vec4::sReplicate(pf_baumgarte_rate)), Vec4::sReplicate(4.0f));
					const Vec4 vel_bv = Vec4::sMin(total_bv, Vec4::sReplicate(sGetPlayForgeVelBiasCap()));
					nbias = Vec4::sSelect(nbias, Vec4::sMin(nbias, -vel_bv), has_ex);
					split_bvel_ca = total_bv - vel_bv;
					any_split_ca = Vec4::sGreater(split_bvel_ca, Vec4::sZero()).TestAnyTrue();
				}
			}
			const uint32 islot_add = AllocateInlineIsoGeomSlot();
			CompactIsoGeomPayload &cg = GetInlineIsoGeomBySlot(islot_add);
			nbias.StoreFloat4(reinterpret_cast<Float4 *>(cg.biasN));
			const bool all_non_neg_b = !Vec4::sLess(nbias, Vec4::sZero()).TestAnyTrue();
			cc.SetPoseStatic(false);
			cc.SetNonNegBias(all_non_neg_b);
			cc.SetZeroLambda(all_zero_l);
			if (all_zero_l)
				new_manifold->mCapacity |= 0x80u;
			else
				new_manifold->mCapacity &= 0x7Fu;

			const Vec4 t1_4(t1), t2_4(t2);
			const Vec4 t1x = t1_4.SplatX(), t1y = t1_4.SplatY(), t1z = t1_4.SplatZ();
			const Vec4 t2x = t2_4.SplatX(), t2y = t2_4.SplatY(), t2z = t2_4.SplatZ();
			const Vec4 v_invm = Vec4::sReplicate(inv_m_sum_add);
			const Vec4 v_iso1 = Vec4::sReplicate(iso_inv_i1);
			const Vec4 v_iso2 = Vec4::sReplicate(iso_inv_i2);
			auto emit_compact4_add = [&](Vec4Arg ax, Vec4Arg ay, Vec4Arg az,
				uint16 *o1x, uint16 *o1y, uint16 *o1z,
				uint16 *o2x, uint16 *o2y, uint16 *o2z,
				float *out_eff)
			{
				Vec4 inv_eff = v_invm;
				if constexpr (Type1 == EMotionType::Dynamic)
				{
					const Vec4 c1x = r1y * az - r1z * ay;
					const Vec4 c1y = r1z * ax - r1x * az;
					const Vec4 c1z = r1x * ay - r1y * ax;
					PlayForgeStore4F16(c1x, o1x);
					PlayForgeStore4F16(c1y, o1y);
					PlayForgeStore4F16(c1z, o1z);
					inv_eff += v_iso1 * (c1x * c1x + c1y * c1y + c1z * c1z);
				}
				if constexpr (Type2 == EMotionType::Dynamic)
				{
					const Vec4 c2x = r2y * az - r2z * ay;
					const Vec4 c2y = r2z * ax - r2x * az;
					const Vec4 c2z = r2x * ay - r2y * ax;
					PlayForgeStore4F16(c2x, o2x);
					PlayForgeStore4F16(c2y, o2y);
					PlayForgeStore4F16(c2z, o2z);
					inv_eff += v_iso2 * (c2x * c2x + c2y * c2y + c2z * c2z);
				}
				PlayForgeFastRcp4(inv_eff).StoreFloat4(reinterpret_cast<Float4 *>(out_eff));
			};
			emit_compact4_add(nx, ny, nz, cg.r1xN_x, cg.r1xN_y, cg.r1xN_z, cg.r2xN_x, cg.r2xN_y, cg.r2xN_z, cg.effMassN);
			if (any_split_ca)
			{
				alignas(16) float sb[4];
				split_bvel_ca.StoreFloat4(reinterpret_cast<Float4 *>(sb));
				const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
				alignas(16) float a1x[4], a1y[4], a1z[4], a2x[4], a2y[4], a2z[4];
				if constexpr (Type1 == EMotionType::Dynamic)
				{
					PlayForgeLoad4F16(cg.r1xN_x).StoreFloat4(reinterpret_cast<Float4 *>(a1x));
					PlayForgeLoad4F16(cg.r1xN_y).StoreFloat4(reinterpret_cast<Float4 *>(a1y));
					PlayForgeLoad4F16(cg.r1xN_z).StoreFloat4(reinterpret_cast<Float4 *>(a1z));
				}
				if constexpr (Type2 == EMotionType::Dynamic)
				{
					PlayForgeLoad4F16(cg.r2xN_x).StoreFloat4(reinterpret_cast<Float4 *>(a2x));
					PlayForgeLoad4F16(cg.r2xN_y).StoreFloat4(reinterpret_cast<Float4 *>(a2y));
					PlayForgeLoad4F16(cg.r2xN_z).StoreFloat4(reinterpret_cast<Float4 *>(a2z));
				}
				for (uint32 k = 0; k < np_add; ++k)
				{
					if (sb[k] > 0.0f)
					{
						const Vec3 r1n = (Type1 == EMotionType::Dynamic) ? Vec3(a1x[k], a1y[k], a1z[k]) : Vec3::sZero();
						const Vec3 r2n = (Type2 == EMotionType::Dynamic) ? Vec3(a2x[k], a2y[k], a2z[k]) : Vec3::sZero();
						PushSplitImpulsePoint(&inBody1, &inBody2, dm, inManifold.mWorldSpaceNormal, eff_inv_m1, eff_inv_m2, r1n, r2n, r1n * iso_inv_i1, r2n * iso_inv_i2, cg.effMassN[k], sb[k]);
					}
				}
			}
			emit_compact4_add(t1x, t1y, t1z, cg.r1xT1_x, cg.r1xT1_y, cg.r1xT1_z, cg.r2xT1_x, cg.r2xT1_y, cg.r2xT1_z, cg.effMassF1);
			emit_compact4_add(t2x, t2y, t2z, cg.r1xT2_x, cg.r1xT2_y, cg.r1xT2_z, cg.r2xT2_x, cg.r2xT2_y, cg.r2xT2_z, cg.effMassF2);
			if (np_add < 4u)
			{
				for (uint32 i = np_add; i < 4u; ++i)
				{
					cg.effMassN[i] = 0.0f; cg.biasN[i] = 0.0f;
					cg.effMassF1[i] = 0.0f; cg.effMassF2[i] = 0.0f;
					cg.r1xN_x[i] = 0u; cg.r1xN_y[i] = 0u; cg.r1xN_z[i] = 0u;
					cg.r2xN_x[i] = 0u; cg.r2xN_y[i] = 0u; cg.r2xN_z[i] = 0u;
					cg.r1xT1_x[i] = 0u; cg.r1xT1_y[i] = 0u; cg.r1xT1_z[i] = 0u;
					cg.r2xT1_x[i] = 0u; cg.r2xT1_y[i] = 0u; cg.r2xT1_z[i] = 0u;
					cg.r1xT2_x[i] = 0u; cg.r1xT2_y[i] = 0u; cg.r1xT2_z[i] = 0u;
					cg.r2xT2_x[i] = 0u; cg.r2xT2_y[i] = 0u; cg.r2xT2_z[i] = 0u;
				}
			}
			mFullSlot[constraint_idx] = cCompactIsoGeomRefBit | cCompactIsoInlineBit | islot_add;
		}
		else
#endif
		{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		const uint32 fslot = AllocateFullConstraintSlot();
		mFullSlot[constraint_idx] = fslot;
		ContactConstraint &constraint = GetFullConstraintBySlot(fslot);
#else
		ContactConstraint &constraint = mConstraints[constraint_idx];
#endif
		constraint.mBody1 = &inBody1;
		constraint.mBody2 = &inBody2;
		constraint.mSortKey = MakeSpatialSortKey(inBody1, inBody2, inManifold.mSubShapeID1, inManifold.mSubShapeID2, key_hash);
		inManifold.mWorldSpaceNormal.StoreFloat3(&constraint.mWorldSpaceNormal);
		constraint.mCombinedFriction = settings.mCombinedFriction;
		constraint.mQuietStaticMask = quiet_static_mask;
		constraint.mInvMass1 = eff_inv_m1;
		constraint.mInvInertiaScale1 = eff_inv_i_scale1;
		constraint.mInvMass2 = eff_inv_m2;
		constraint.mInvInertiaScale2 = eff_inv_i_scale2;
		constraint.mContactPoints.resize_uninitialized(num_contact_points);

		if (fast_common4_add)
		{
			WorldContactPoint *wcps = constraint.mContactPoints.data();
			const Vec4 brc4(base_rel_com1);
			const Vec4 brcx = brc4.SplatX(), brcy = brc4.SplatY(), brcz = brc4.SplatZ();
			const Mat44 q1_t = Mat44(
				Vec4(inManifold.mRelativeContactPointsOn1[0]),
				Vec4(inManifold.mRelativeContactPointsOn1[1]),
				Vec4(inManifold.mRelativeContactPointsOn1[2]),
				Vec4(inManifold.mRelativeContactPointsOn1[3])).Transposed();
			const Vec4 v1x = brcx + q1_t.GetColumn4(0), v1y = brcy + q1_t.GetColumn4(1), v1z = brcz + q1_t.GetColumn4(2);

			const Mat44 q2_t = Mat44(
				Vec4(inManifold.mRelativeContactPointsOn2[0]),
				Vec4(inManifold.mRelativeContactPointsOn2[1]),
				Vec4(inManifold.mRelativeContactPointsOn2[2]),
				Vec4(inManifold.mRelativeContactPointsOn2[3])).Transposed();
			const Vec4 v2x = brcx + q2_t.GetColumn4(0), v2y = brcy + q2_t.GetColumn4(1), v2z = brcz + q2_t.GetColumn4(2);

			const Vec4 dc4(d_com);
			const Vec4 dcx = dc4.SplatX(), dcy = dc4.SplatY(), dcz = dc4.SplatZ();

			// PlayForge v7-20: 4-wide SIMD SoA inverse rotation (R^T * v) for all 4 local contact points on body 1 & body 2
			const Vec4 r1c0 = rot1.GetColumn4(0), r1c1 = rot1.GetColumn4(1), r1c2 = rot1.GetColumn4(2);
			const Vec4 p1lx = r1c0.SplatX() * v1x + r1c0.SplatY() * v1y + r1c0.SplatZ() * v1z;
			const Vec4 p1ly = r1c1.SplatX() * v1x + r1c1.SplatY() * v1y + r1c1.SplatZ() * v1z;
			const Vec4 p1lz = r1c2.SplatX() * v1x + r1c2.SplatY() * v1y + r1c2.SplatZ() * v1z;
			const Mat44 p1l_m = Mat44(p1lx, p1ly, p1lz, Vec4::sZero()).Transposed();

			const Vec4 v2dx = v2x - dcx, v2dy = v2y - dcy, v2dz = v2z - dcz;
			const Vec4 r2c0 = rot2.GetColumn4(0), r2c1 = rot2.GetColumn4(1), r2c2 = rot2.GetColumn4(2);
			const Vec4 p2lx = r2c0.SplatX() * v2dx + r2c0.SplatY() * v2dy + r2c0.SplatZ() * v2dz;
			const Vec4 p2ly = r2c1.SplatX() * v2dx + r2c1.SplatY() * v2dy + r2c1.SplatZ() * v2dz;
			const Vec4 p2lz = r2c2.SplatX() * v2dx + r2c2.SplatY() * v2dy + r2c2.SplatZ() * v2dz;
			const Mat44 p2l_m = Mat44(p2lx, p2ly, p2lz, Vec4::sZero()).Transposed();

			const float max_dist_sq = mPhysicsSettings.mContactPointPreserveLambdaMaxDistSq;
			for (int i = 0; i < 4; ++i)
			{
				WorldContactPoint &wcp = wcps[i];
				const Vec3 p1_ls = p1l_m.GetColumn3(i);
				const Vec3 p2_ls = p2l_m.GetColumn3(i);

				bool lambda_set = false;
				for (const CachedContactPoint *ccp = ccp_start; ccp < ccp_end; ccp++)
					if (Vec3::sLoadFloat3Unsafe(ccp->mPosition1).IsClose(p1_ls, max_dist_sq)
						&& Vec3::sLoadFloat3Unsafe(ccp->mPosition2).IsClose(p2_ls, max_dist_sq))
					{
						wcp.mNonPenetrationConstraint.SetTotalLambda(ccp->mNonPenetrationLambda);
						wcp.mFrictionConstraint1.SetTotalLambda(ccp->mFrictionLambda[0]);
						wcp.mFrictionConstraint2.SetTotalLambda(ccp->mFrictionLambda[1]);
						lambda_set = true;
						break;
					}
				if (!lambda_set)
				{
					wcp.mNonPenetrationConstraint.SetTotalLambda(0.0f);
					wcp.mFrictionConstraint1.SetTotalLambda(0.0f);
					wcp.mFrictionConstraint2.SetTotalLambda(0.0f);
				}

				CachedContactPoint &cp = new_manifold->mContactPoints[i];
				p1_ls.StoreFloat3(&cp.mPosition1);
				p2_ls.StoreFloat3(&cp.mPosition2);
				cp.mNonPenetrationLambda = wcp.mNonPenetrationConstraint.GetTotalLambda();
				cp.mFrictionLambda[0] = wcp.mFrictionConstraint1.GetTotalLambda();
				cp.mFrictionLambda[1] = wcp.mFrictionConstraint2.GetTotalLambda();
				wcp.mContactPoint = &cp;
			}

			const Vec4 half = Vec4::sReplicate(0.5f);
			const Vec4 r1x = half * (v1x + v2x), r1y = half * (v1y + v2y), r1z = half * (v1z + v2z);
			const Vec4 r2x = r1x - dcx, r2y = r1y - dcy, r2z = r1z - dcz;

			const Vec4 n4(inManifold.mWorldSpaceNormal);
			const Vec4 nx = n4.SplatX(), ny = n4.SplatY(), nz = n4.SplatZ();
			const Vec4 pen = (v1x - v2x) * nx + (v1y - v2y) * ny + (v1z - v2z) * nz;
			Vec4 nbias = Vec4::sMax(Vec4::sZero(), -pen * Vec4::sReplicate(1.0f / delta_time));
			Vec4 split_bvel_add = Vec4::sZero();
			bool any_split_add = false;
			if (pf_baumgarte_rate > 0.0f)
			{
				const Vec4 excess = pen - Vec4::sReplicate(pf_pen_slop);
				const UVec4 has_ex = Vec4::sGreater(excess, Vec4::sZero());
				if (has_ex.TestAnyTrue())
				{
					const Vec4 total_bv = Vec4::sMin(Vec4::sMax(Vec4::sZero(), excess * Vec4::sReplicate(pf_baumgarte_rate)), Vec4::sReplicate(4.0f));
					const Vec4 vel_bv = Vec4::sMin(total_bv, Vec4::sReplicate(sGetPlayForgeVelBiasCap()));
					nbias = Vec4::sSelect(nbias, Vec4::sMin(nbias, -vel_bv), has_ex);
					split_bvel_add = total_bv - vel_bv;
					any_split_add = Vec4::sGreater(split_bvel_add, Vec4::sZero()).TestAnyTrue();
				}
			}

			const Vec4 t1_4(t1), t2_4(t2);
			const Vec4 t1x = t1_4.SplatX(), t1y = t1_4.SplatY(), t1z = t1_4.SplatZ();
			const Vec4 t2x = t2_4.SplatX(), t2y = t2_4.SplatY(), t2z = t2_4.SplatZ();
			const Vec4 v_zero = Vec4::sZero();
			const Vec4 v_invm = Vec4::sReplicate(inv_m_sum_add);

			if (use_iso_setup)
			{
				{
					const Vec4 v_iso1 = Vec4::sReplicate(iso_inv_i1);
					const Vec4 v_iso2 = Vec4::sReplicate(iso_inv_i2);
					const bool defer_inv_i = (settings.mInvInertiaScale1 == 1.0f && settings.mInvInertiaScale2 == 1.0f);
					if (defer_inv_i)
						constraint.mQuietStaticMask |= uint8(0x80u);

					auto emit_axis4_add = [&](auto has_bias_tag, Vec4Arg ax, Vec4Arg ay, Vec4Arg az, Vec4Arg bias, AxisConstraintPart WorldContactPoint::*part_ptr) {
						constexpr bool cHasBias = decltype(has_bias_tag)::value;
						Vec4 inv_eff = v_invm;
						Vec4 c1x = v_zero, c1y = v_zero, c1z = v_zero;
						Vec4 c2x = v_zero, c2y = v_zero, c2z = v_zero;
						if constexpr (Type1 != EMotionType::Static)
						{
							c1x = r1y * az - r1z * ay;
							c1y = r1z * ax - r1x * az;
							c1z = r1x * ay - r1y * ax;
							const Mat44 m1 = Mat44(c1x, c1y, c1z, v_zero).Transposed();
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(0), &(wcps[0].*part_ptr).mR1PlusUxAxis);
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(1), &(wcps[1].*part_ptr).mR1PlusUxAxis);
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(2), &(wcps[2].*part_ptr).mR1PlusUxAxis);
							PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(3), &(wcps[3].*part_ptr).mR1PlusUxAxis);
							if constexpr (Type1 == EMotionType::Dynamic)
								inv_eff += v_iso1 * (c1x * c1x + c1y * c1y + c1z * c1z);
						}
						if constexpr (Type2 != EMotionType::Static)
						{
							c2x = r2y * az - r2z * ay;
							c2y = r2z * ax - r2x * az;
							c2z = r2x * ay - r2y * ax;
							const Mat44 m2 = Mat44(c2x, c2y, c2z, v_zero).Transposed();
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(0), &(wcps[0].*part_ptr).mR2xAxis);
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(1), &(wcps[1].*part_ptr).mR2xAxis);
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(2), &(wcps[2].*part_ptr).mR2xAxis);
							PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(3), &(wcps[3].*part_ptr).mR2xAxis);
							if constexpr (Type2 == EMotionType::Dynamic)
								inv_eff += v_iso2 * (c2x * c2x + c2y * c2y + c2z * c2z);
						}
						if (!defer_inv_i)
						{
							if constexpr (Type1 == EMotionType::Dynamic)
							{
								const Mat44 mi1 = Mat44(c1x * v_iso1, c1y * v_iso1, c1z * v_iso1, v_zero).Transposed();
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(0), &(wcps[0].*part_ptr).mInvI1_R1PlusUxAxis);
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(1), &(wcps[1].*part_ptr).mInvI1_R1PlusUxAxis);
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(2), &(wcps[2].*part_ptr).mInvI1_R1PlusUxAxis);
								PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(3), &(wcps[3].*part_ptr).mInvI1_R1PlusUxAxis);
							}
							if constexpr (Type2 == EMotionType::Dynamic)
							{
								const Mat44 mi2 = Mat44(c2x * v_iso2, c2y * v_iso2, c2z * v_iso2, v_zero).Transposed();
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(0), &(wcps[0].*part_ptr).mInvI2_R2xAxis);
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(1), &(wcps[1].*part_ptr).mInvI2_R2xAxis);
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(2), &(wcps[2].*part_ptr).mInvI2_R2xAxis);
								PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(3), &(wcps[3].*part_ptr).mInvI2_R2xAxis);
							}
						}
						const Vec4 eff = PlayForgeFastRcp4(inv_eff);
						alignas(16) float eff_arr[4];
						eff.StoreFloat4(reinterpret_cast<Float4 *>(eff_arr));
						if constexpr (cHasBias)
						{
							alignas(16) float bias_arr[4];
							bias.StoreFloat4(reinterpret_cast<Float4 *>(bias_arr));
							for (int k = 0; k < 4; ++k)
							{
								AxisConstraintPart &part = wcps[k].*part_ptr;
								part.mEffectiveMass = eff_arr[k];
								part.mSpringPart.CalculateSpringPropertiesWithBias(bias_arr[k]);
							}
						}
						else
						{
							for (int k = 0; k < 4; ++k)
							{
								AxisConstraintPart &part = wcps[k].*part_ptr;
								part.mEffectiveMass = eff_arr[k];
								part.mSpringPart.CalculateSpringPropertiesWithBias(0.0f);
							}
						}
					};

					emit_axis4_add(std::true_type {}, nx, ny, nz, nbias, &WorldContactPoint::mNonPenetrationConstraint);
					if (any_split_add)
					{
						alignas(16) float sb[4];
						split_bvel_add.StoreFloat4(reinterpret_cast<Float4 *>(sb));
						const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
						for (int k = 0; k < 4; ++k)
						{
							if (sb[k] > 0.0f)
							{
								const AxisConstraintPart &np = wcps[k].mNonPenetrationConstraint;
								const Vec3 r1n = Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis);
								const Vec3 r2n = Vec3::sLoadFloat3Unsafe(np.mR2xAxis);
								PushSplitImpulsePoint(&inBody1, &inBody2, dm, inManifold.mWorldSpaceNormal, eff_inv_m1, eff_inv_m2, r1n, r2n, r1n * iso_inv_i1, r2n * iso_inv_i2, np.mEffectiveMass, sb[k]);
							}
						}
					}
					emit_axis4_add(std::false_type {}, t1x, t1y, t1z, v_zero, &WorldContactPoint::mFrictionConstraint1);
					emit_axis4_add(std::false_type {}, t2x, t2y, t2z, v_zero, &WorldContactPoint::mFrictionConstraint2);
				}
			}
			else
			{
				// PlayForge v7-20: 4-wide SIMD SoA non-isotropic (Gen) contact Jacobian setup on cache-miss AddContactConstraint (#44/#46/#47/#43)
				const Vec4 i1c0 = inv_i1.GetColumn4(0), i1c1 = inv_i1.GetColumn4(1), i1c2 = inv_i1.GetColumn4(2);
				const Vec4 m1_00 = i1c0.SplatX(), m1_01 = i1c1.SplatX(), m1_02 = i1c2.SplatX();
				const Vec4 m1_10 = i1c0.SplatY(), m1_11 = i1c1.SplatY(), m1_12 = i1c2.SplatY();
				const Vec4 m1_20 = i1c0.SplatZ(), m1_21 = i1c1.SplatZ(), m1_22 = i1c2.SplatZ();

				const Vec4 i2c0 = inv_i2.GetColumn4(0), i2c1 = inv_i2.GetColumn4(1), i2c2 = inv_i2.GetColumn4(2);
				const Vec4 m2_00 = i2c0.SplatX(), m2_01 = i2c1.SplatX(), m2_02 = i2c2.SplatX();
				const Vec4 m2_10 = i2c0.SplatY(), m2_11 = i2c1.SplatY(), m2_12 = i2c2.SplatY();
				const Vec4 m2_20 = i2c0.SplatZ(), m2_21 = i2c1.SplatZ(), m2_22 = i2c2.SplatZ();

				auto emit_axis4_gen_add = [&](auto has_bias_tag, Vec4Arg ax, Vec4Arg ay, Vec4Arg az, Vec4Arg bias, AxisConstraintPart WorldContactPoint::*part_ptr) {
					constexpr bool cHasBias = decltype(has_bias_tag)::value;
					Vec4 inv_eff = v_invm;
					Vec4 c1x = v_zero, c1y = v_zero, c1z = v_zero;
					Vec4 c2x = v_zero, c2y = v_zero, c2z = v_zero;
					// PlayForge v7-26: Strictly ascending offset order for PlayForgeStoreFloat3Unsafe16
					// (prevents mR2xAxis 16B store from zeroing mInvI1_R1PlusUxAxis.x!)
					if constexpr (Type1 != EMotionType::Static)
					{
						c1x = r1y * az - r1z * ay;
						c1y = r1z * ax - r1x * az;
						c1z = r1x * ay - r1y * ax;
						const Mat44 m1 = Mat44(c1x, c1y, c1z, v_zero).Transposed();
						PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(0), &(wcps[0].*part_ptr).mR1PlusUxAxis);
						PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(1), &(wcps[1].*part_ptr).mR1PlusUxAxis);
						PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(2), &(wcps[2].*part_ptr).mR1PlusUxAxis);
						PlayForgeStoreFloat3Unsafe16(m1.GetColumn4(3), &(wcps[3].*part_ptr).mR1PlusUxAxis);
					}
					if constexpr (Type2 != EMotionType::Static)
					{
						c2x = r2y * az - r2z * ay;
						c2y = r2z * ax - r2x * az;
						c2z = r2x * ay - r2y * ax;
						const Mat44 m2 = Mat44(c2x, c2y, c2z, v_zero).Transposed();
						PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(0), &(wcps[0].*part_ptr).mR2xAxis);
						PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(1), &(wcps[1].*part_ptr).mR2xAxis);
						PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(2), &(wcps[2].*part_ptr).mR2xAxis);
						PlayForgeStoreFloat3Unsafe16(m2.GetColumn4(3), &(wcps[3].*part_ptr).mR2xAxis);
					}
					if constexpr (Type1 == EMotionType::Dynamic)
					{
						const Vec4 ic1x = m1_00 * c1x + m1_01 * c1y + m1_02 * c1z;
						const Vec4 ic1y = m1_10 * c1x + m1_11 * c1y + m1_12 * c1z;
						const Vec4 ic1z = m1_20 * c1x + m1_21 * c1y + m1_22 * c1z;
						inv_eff += c1x * ic1x + c1y * ic1y + c1z * ic1z;
						const Mat44 mi1 = Mat44(ic1x, ic1y, ic1z, v_zero).Transposed();
						PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(0), &(wcps[0].*part_ptr).mInvI1_R1PlusUxAxis);
						PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(1), &(wcps[1].*part_ptr).mInvI1_R1PlusUxAxis);
						PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(2), &(wcps[2].*part_ptr).mInvI1_R1PlusUxAxis);
						PlayForgeStoreFloat3Unsafe16(mi1.GetColumn4(3), &(wcps[3].*part_ptr).mInvI1_R1PlusUxAxis);
					}
					if constexpr (Type2 == EMotionType::Dynamic)
					{
						const Vec4 ic2x = m2_00 * c2x + m2_01 * c2y + m2_02 * c2z;
						const Vec4 ic2y = m2_10 * c2x + m2_11 * c2y + m2_12 * c2z;
						const Vec4 ic2z = m2_20 * c2x + m2_21 * c2y + m2_22 * c2z;
						inv_eff += c2x * ic2x + c2y * ic2y + c2z * ic2z;
						const Mat44 mi2 = Mat44(ic2x, ic2y, ic2z, v_zero).Transposed();
						PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(0), &(wcps[0].*part_ptr).mInvI2_R2xAxis);
						PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(1), &(wcps[1].*part_ptr).mInvI2_R2xAxis);
						PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(2), &(wcps[2].*part_ptr).mInvI2_R2xAxis);
						PlayForgeStoreFloat3Unsafe16(mi2.GetColumn4(3), &(wcps[3].*part_ptr).mInvI2_R2xAxis);
					}
					const Vec4 eff = PlayForgeFastRcp4(inv_eff);
					alignas(16) float eff_arr[4];
					eff.StoreFloat4(reinterpret_cast<Float4 *>(eff_arr));
					if constexpr (cHasBias)
					{
						alignas(16) float bias_arr[4];
						bias.StoreFloat4(reinterpret_cast<Float4 *>(bias_arr));
						for (int k = 0; k < 4; ++k)
						{
							AxisConstraintPart &part = wcps[k].*part_ptr;
							part.mEffectiveMass = eff_arr[k];
							part.mSpringPart.CalculateSpringPropertiesWithBias(bias_arr[k]);
						}
					}
					else
					{
						for (int k = 0; k < 4; ++k)
						{
							AxisConstraintPart &part = wcps[k].*part_ptr;
							part.mEffectiveMass = eff_arr[k];
							part.mSpringPart.CalculateSpringPropertiesWithBias(0.0f);
						}
					}
				};

				emit_axis4_gen_add(std::true_type {}, nx, ny, nz, nbias, &WorldContactPoint::mNonPenetrationConstraint);
				if (any_split_add)
				{
					alignas(16) float sb[4];
					split_bvel_add.StoreFloat4(reinterpret_cast<Float4 *>(sb));
					const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
					for (int k = 0; k < 4; ++k)
					{
						if (sb[k] > 0.0f)
						{
							const AxisConstraintPart &np = wcps[k].mNonPenetrationConstraint;
							PushSplitImpulsePoint(&inBody1, &inBody2, dm, inManifold.mWorldSpaceNormal, eff_inv_m1, eff_inv_m2,
								Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mR2xAxis),
								Vec3::sLoadFloat3Unsafe(np.mInvI1_R1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mInvI2_R2xAxis),
								np.mEffectiveMass, sb[k]);
						}
					}
				}
				emit_axis4_gen_add(std::false_type {}, t1x, t1y, t1z, v_zero, &WorldContactPoint::mFrictionConstraint1);
				emit_axis4_gen_add(std::false_type {}, t2x, t2y, t2z, v_zero, &WorldContactPoint::mFrictionConstraint2);
			}
		}
		else
		for (int i = 0; i < num_contact_points; ++i)
		{
			// Convert to world space and set positions
			WorldContactPoint &wcp = constraint.mContactPoints[i];
			const Vec3 v1_r = base_rel_com1 + inManifold.mRelativeContactPointsOn1[i];
			const Vec3 v2_r = base_rel_com1 + inManifold.mRelativeContactPointsOn2[i];
			RVec3 p1_ws = inManifold.mBaseOffset + inManifold.mRelativeContactPointsOn1[i];
			RVec3 p2_ws = inManifold.mBaseOffset + inManifold.mRelativeContactPointsOn2[i];

			// Convert to local space to the body (zero GetInverseCenterOfMassTransform)
			Vec3 p1_ls = rot1.Multiply3x3Transposed(v1_r);
			Vec3 p2_ls = rot2.Multiply3x3Transposed(v2_r - d_com);

			// Check if we have a close contact point from last update
			bool lambda_set = false;
			for (const CachedContactPoint *ccp = ccp_start; ccp < ccp_end; ccp++)
				if (Vec3::sLoadFloat3Unsafe(ccp->mPosition1).IsClose(p1_ls, mPhysicsSettings.mContactPointPreserveLambdaMaxDistSq)
					&& Vec3::sLoadFloat3Unsafe(ccp->mPosition2).IsClose(p2_ls, mPhysicsSettings.mContactPointPreserveLambdaMaxDistSq))
				{
					// Get lambdas from previous frame
					wcp.mNonPenetrationConstraint.SetTotalLambda(ccp->mNonPenetrationLambda);
					wcp.mFrictionConstraint1.SetTotalLambda(ccp->mFrictionLambda[0]);
					wcp.mFrictionConstraint2.SetTotalLambda(ccp->mFrictionLambda[1]);
					lambda_set = true;
					break;
				}
			if (!lambda_set)
			{
				wcp.mNonPenetrationConstraint.SetTotalLambda(0.0f);
				wcp.mFrictionConstraint1.SetTotalLambda(0.0f);
				wcp.mFrictionConstraint2.SetTotalLambda(0.0f);
			}

			// Create new contact point
			CachedContactPoint &cp = new_manifold->mContactPoints[i];
			p1_ls.StoreFloat3(&cp.mPosition1);
			p2_ls.StoreFloat3(&cp.mPosition2);
			cp.mNonPenetrationLambda = wcp.mNonPenetrationConstraint.GetTotalLambda();
			cp.mFrictionLambda[0] = wcp.mFrictionConstraint1.GetTotalLambda();
			cp.mFrictionLambda[1] = wcp.mFrictionConstraint2.GetTotalLambda();
			wcp.mContactPoint = &cp;

			// Setup velocity constraint (with PlayForge v7-41 Havok-style Sparse Split-Impulse!)
			float split_pb_add = 0.0f;
			if (use_iso_setup)
				wcp.TemplatedCalculateFrictionAndNonPenetrationConstraintPropertiesIso<Type1, Type2>(delta_time, gravity, inBody1, inBody2, inv_m1, inv_m2, iso_inv_i1, iso_inv_i2, p1_ws, p2_ws, inManifold.mWorldSpaceNormal, t1, t2, settings, mPhysicsSettings.mMinVelocityForRestitution, pf_pen_slop, pf_baumgarte_rate, &split_pb_add);
			else
				wcp.TemplatedCalculateFrictionAndNonPenetrationConstraintProperties<Type1, Type2>(delta_time, gravity, inBody1, inBody2, inv_m1, inv_m2, inv_i1, inv_i2, p1_ws, p2_ws, inManifold.mWorldSpaceNormal, t1, t2, settings, mPhysicsSettings.mMinVelocityForRestitution, pf_pen_slop, pf_baumgarte_rate, &split_pb_add);
			if (split_pb_add > 0.0f)
			{
				const uint8 dm = uint8((Type1 == EMotionType::Dynamic ? 1u : 0u) | (Type2 == EMotionType::Dynamic ? 2u : 0u));
				const AxisConstraintPart &np = wcp.mNonPenetrationConstraint;
				PushSplitImpulsePoint(&inBody1, &inBody2, dm, inManifold.mWorldSpaceNormal, inv_m1, inv_m2,
					Vec3::sLoadFloat3Unsafe(np.mR1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mR2xAxis),
					Vec3::sLoadFloat3Unsafe(np.mInvI1_R1PlusUxAxis), Vec3::sLoadFloat3Unsafe(np.mInvI2_R2xAxis),
					np.mEffectiveMass, split_pb_add);
			}
		}
		}

		if (mRecordPersistentContacts)
		{
			const BodyID id1 = (inBody1.GetID() < inBody2.GetID()) ? inBody1.GetID() : inBody2.GetID();
			const BodyID id2 = (inBody1.GetID() < inBody2.GetID()) ? inBody2.GetID() : inBody1.GetID();
			mCurrPersistentContacts[constraint_idx] = { id1, id2, write_cache.ToHandle(new_manifold_kv), 0xFFFFFFFFu, inBodyPairHandle };
		}

	#ifdef JPH_DEBUG_RENDERER
		// Draw the manifold
		if (sDrawContactManifolds)
		{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			if (IsCompactConstraint(constraint_idx))
				MaterializeCompactIsoToFull(constraint_idx);
#endif
			GetFullConstraint(constraint_idx).Draw(DebugRenderer::sInstance, Color::sOrange);
		}
	#endif // JPH_DEBUG_RENDERER

	#ifdef JPH_TRACK_SIMULATION_STATS
		// Track new contact constraints
		if constexpr (Type1 != EMotionType::Static)
			inBody1.GetMotionPropertiesUnchecked()->GetSimulationStats().mNumContactConstraints.fetch_add(1, memory_order_relaxed);
		if constexpr (Type2 != EMotionType::Static)
			inBody2.GetMotionPropertiesUnchecked()->GetSimulationStats().mNumContactConstraints.fetch_add(1, memory_order_relaxed);
	#endif
	}
	else
	{
		// Store the contact manifold in the cache
		for (int i = 0; i < num_contact_points; ++i)
		{
			// Convert to local space to the body
			Vec3 p1 = rot1.Multiply3x3Transposed(base_rel_com1 + inManifold.mRelativeContactPointsOn1[i]);
			Vec3 p2 = rot2.Multiply3x3Transposed((base_rel_com1 + inManifold.mRelativeContactPointsOn2[i]) - d_com);

			// Create new contact point
			CachedContactPoint &cp = new_manifold->mContactPoints[i];
			p1.StoreFloat3(&cp.mPosition1);
			p2.StoreFloat3(&cp.mPosition2);

			// Reset contact impulses, we haven't applied any
			cp.mNonPenetrationLambda = 0.0f;
			cp.mFrictionLambda[0] = 0.0f;
			cp.mFrictionLambda[1] = 0.0f;
		}
	}

	// Store cached contact point in body pair cache
	if (link_manifold)
	{
		CachedBodyPair *cbp = reinterpret_cast<CachedBodyPair *>(inBodyPairHandle);
		if (mRecordPersistentContacts && cbp->mFirstCachedManifold != ManifoldMap::cInvalidHandle)
			mCurrStepHasMultiManifold.store(true, memory_order_relaxed);
		new_manifold->mNextWithSameBodyPair = cbp->mFirstCachedManifold;
		cbp->mFirstCachedManifold = write_cache.ToHandle(new_manifold_kv);
	}
	else if (mRecordPersistentContacts && new_manifold->mNextWithSameBodyPair != ManifoldMap::cInvalidHandle)
	{
		mCurrStepHasMultiManifold.store(true, memory_order_relaxed);
	}

	// A contact constraint was added
	return contact_constraint_created;
}

bool ContactConstraintManager::AddContactConstraint(ContactAllocator &ioContactAllocator, BodyPairHandle inBodyPairHandle, Body &inBody1, Body &inBody2, const ContactManifold &inManifold, const BodyPairCacheContext *inCacheCtx)
{
	JPH_PROFILE_FUNCTION();

	const bool pf_prof = g_playforge_jolt_profile.load(std::memory_order_relaxed);
	const auto pf_t0 = pf_prof ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
	struct SetupProfGuard
	{
		bool active;
		std::chrono::steady_clock::time_point t0;
		~SetupProfGuard()
		{
			if (active)
			{
				const auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t0).count();
				g_playforge_find_breakdown.setup_ns.fetch_add((uint64_t)ns, std::memory_order_relaxed);
				g_playforge_find_breakdown.contacts_added.fetch_add(1u, std::memory_order_relaxed);
			}
		}
	};
	SetupProfGuard pf_guard { pf_prof, pf_t0 };

	JPH_DET_LOG("AddContactConstraint: id1: " << inBody1.GetID() << " id2: " << inBody2.GetID()
		<< " subshape1: " << inManifold.mSubShapeID1 << " subshape2: " << inManifold.mSubShapeID2
		<< " normal: " << inManifold.mWorldSpaceNormal << " pendepth: " << inManifold.mPenetrationDepth);

	JPH_ASSERT(inManifold.mWorldSpaceNormal.IsNormalized());

	// Swap bodies so that body 1 id < body 2 id
	const ContactManifold *manifold;
	Body *body1, *body2;
	ContactManifold temp;
	if (inBody2.GetID() < inBody1.GetID())
	{
		body1 = &inBody2;
		body2 = &inBody1;
		temp = inManifold.SwapShapes();
		manifold = &temp;
	}
	else
	{
		body1 = &inBody1;
		body2 = &inBody2;
		manifold = &inManifold;
	}

	// Dispatch to the correct templated form (Stage 5B-2: quiet-static sleeping body dispatches as Static)
	// Note: Non-dynamic vs non-dynamic can happen in this case due to one body being a sensor, so we need to have an extended switch case here
	const bool quiet1 = !ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body1->GetID() == ioContactAllocator.mQuietStaticBodyID;
	const bool quiet2 = !ioContactAllocator.mQuietStaticBodyID.IsInvalid() && body2->GetID() == ioContactAllocator.mQuietStaticBodyID;
	const EMotionType eff_mt1 = quiet1 ? EMotionType::Static : body1->GetMotionType();
	const EMotionType eff_mt2 = quiet2 ? EMotionType::Static : body2->GetMotionType();
	switch (eff_mt1)
	{
	case EMotionType::Dynamic:
		{
			switch (eff_mt2)
			{
			case EMotionType::Dynamic:
				return TemplatedAddContactConstraint<EMotionType::Dynamic, EMotionType::Dynamic>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

			case EMotionType::Kinematic:
				return TemplatedAddContactConstraint<EMotionType::Dynamic, EMotionType::Kinematic>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

			case EMotionType::Static:
				return TemplatedAddContactConstraint<EMotionType::Dynamic, EMotionType::Static>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

			default:
				JPH_ASSERT(false);
				break;
			}
			break;
		}

	case EMotionType::Kinematic:
		switch (eff_mt2)
		{
		case EMotionType::Dynamic:
			return TemplatedAddContactConstraint<EMotionType::Kinematic, EMotionType::Dynamic>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

		case EMotionType::Kinematic:
			return TemplatedAddContactConstraint<EMotionType::Kinematic, EMotionType::Kinematic>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

		case EMotionType::Static:
			return TemplatedAddContactConstraint<EMotionType::Kinematic, EMotionType::Static>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

		default:
			JPH_ASSERT(false);
			break;
		}
		break;

	case EMotionType::Static:
		switch (eff_mt2)
		{
		case EMotionType::Dynamic:
			return TemplatedAddContactConstraint<EMotionType::Static, EMotionType::Dynamic>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

		case EMotionType::Kinematic:
			return TemplatedAddContactConstraint<EMotionType::Static, EMotionType::Kinematic>(ioContactAllocator, inBodyPairHandle, *body1, *body2, *manifold, inCacheCtx);

		case EMotionType::Static: // Static vs static not possible
		default:
			JPH_ASSERT(false);
			break;
		}
		break;

	default:
		JPH_ASSERT(false);
		break;
	}

	return false;
}

void ContactConstraintManager::OnCCDContactAdded(ContactAllocator &ioContactAllocator, const Body &inBody1, const Body &inBody2, const ContactManifold &inManifold, ContactSettings &outSettings)
{
	JPH_ASSERT(inManifold.mWorldSpaceNormal.IsNormalized());

	// Calculate contact settings
	outSettings.mCombinedFriction = mCombineFriction(inBody1, inManifold.mSubShapeID1, inBody2, inManifold.mSubShapeID2);
	outSettings.mCombinedRestitution = mCombineRestitution(inBody1, inManifold.mSubShapeID1, inBody2, inManifold.mSubShapeID2);
	outSettings.mIsSensor = false; // For now, no sensors are supported during CCD

	// The remainder of this function only deals with calling contact callbacks, if there's no contact callback we also don't need to do this work
	if (mContactListener != nullptr)
	{
		// Swap bodies so that body 1 id < body 2 id
		const ContactManifold *manifold;
		const Body *body1, *body2;
		ContactManifold temp;
		if (inBody2.GetID() < inBody1.GetID())
		{
			body1 = &inBody2;
			body2 = &inBody1;
			temp = inManifold.SwapShapes();
			manifold = &temp;
		}
		else
		{
			body1 = &inBody1;
			body2 = &inBody2;
			manifold = &inManifold;
		}

		// Calculate hash
		SubShapeIDPair key { body1->GetID(), manifold->mSubShapeID1, body2->GetID(), manifold->mSubShapeID2 };
		uint64 key_hash = key.GetHash();

		// Check if we already created this contact this physics update
		ManifoldCache &write_cache = mCache[mCacheWriteIdx];
		MKVAndCreated new_manifold_kv = write_cache.FindOrCreate(ioContactAllocator, key, key_hash, 0);
		if (new_manifold_kv.second)
		{
			// This contact is new for this physics update, check if previous update we already had this contact.
			const MKeyValue *old_manifold_kv = ((mCacheWriteIdx ^ 1) == 1 && !mCache1Initialized)
				? nullptr
				: mCache[mCacheWriteIdx ^ 1].Find(key, key_hash);
			if (old_manifold_kv == nullptr)
			{
				// New contact
				mContactListener->OnContactAdded(*body1, *body2, *manifold, outSettings);
			}
			else
			{
				// Existing contact
				mContactListener->OnContactPersisted(*body1, *body2, *manifold, outSettings);

				// Mark contact as persisted so that we won't fire OnContactRemoved callbacks
				old_manifold_kv->GetValue().mFlags |= (uint16)CachedManifold::EFlags::ContactPersisted;
			}

			// Check if the cache is full
			if (new_manifold_kv.first != nullptr)
			{
				// We don't store any contact points in this manifold as it is not for caching impulses, we only need to know that the contact was created
				CachedManifold &new_manifold = new_manifold_kv.first->GetValue();
				new_manifold.mContactNormal = { 0, 0, 0 };
				new_manifold.mFlags |= (uint16)CachedManifold::EFlags::CCDContact;
			}
		}
		else
		{
			// Already found this contact this physics update.
			// Note that we can trigger OnContactPersisted multiple times per physics update, but otherwise we have no way of obtaining the settings
			mContactListener->OnContactPersisted(*body1, *body2, *manifold, outSettings);
		}

		// If we swapped body1 and body2 we need to swap the mass scales back
		if (manifold == &temp)
		{
			std::swap(outSettings.mInvMassScale1, outSettings.mInvMassScale2);
			std::swap(outSettings.mInvInertiaScale1, outSettings.mInvInertiaScale2);
			// Note we do not need to negate the relative surface velocity as it is not applied by the CCD collision constraint
		}
	}

	JPH_ASSERT(outSettings.mIsSensor || !(inBody1.IsSensor() || inBody2.IsSensor()), "Sensors cannot be converted into regular bodies by a contact callback!");
}

void ContactConstraintManager::SortContacts(uint32 *inConstraintIdxBegin, uint32 *inConstraintIdxEnd) const
{
	JPH_PROFILE_FUNCTION();

	const size_t count = size_t(inConstraintIdxEnd - inConstraintIdxBegin);
	if (count >= 64 && (g_playforge_stage4_flags.load(std::memory_order_relaxed) & 16) != 0)
	{
		struct SortEntry
		{
			uint64 mSortKey;
			uint32 mIdx;
		};
#if defined(JPH_CPU_WASM) && !defined(__EMSCRIPTEN_PTHREADS__)
		static Array<SortEntry> s_entries;
		static Array<SortEntry> s_radix_tmp;
#else
		thread_local Array<SortEntry> s_entries;
		thread_local Array<SortEntry> s_radix_tmp;
#endif
		auto get_sort_key = [this](uint32 idx) -> uint64 {
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			if (IsCompactConstraint(idx))
				return mCompactIso[idx].mSortKey;
#endif
			return GetFullConstraint(idx).mSortKey;
		};
		auto cmp_entry = [this](const SortEntry &inLHS, const SortEntry &inRHS) {
			if (inLHS.mSortKey != inRHS.mSortKey)
				return inLHS.mSortKey < inRHS.mSortKey;

			const Body *lb1, *lb2, *rb1, *rb2;
			GetAffectedBodies(inLHS.mIdx, lb1, lb2);
			GetAffectedBodies(inRHS.mIdx, rb1, rb2);
			if (lb1 != rb1)
				return lb1->GetID() < rb1->GetID();
			if (lb2 != rb2)
				return lb2->GetID() < rb2->GetID();

			JPH_ASSERT(inLHS.mIdx == inRHS.mIdx, "Hash collision, ordering will be inconsistent");
			return false;
		};

		s_entries.resize(count);
		SortEntry *entries = s_entries.data();

		// Stage 5A-4: 256-bucket MSD Radix partition on top 8 bits of the 64-bit hash key, then L1-hot QuickSort per bucket (100% bit-exact)
		if (count >= 512 && (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 8) != 0)
		{
			uint32 bucket_counts[256] = {};
			for (size_t i = 0; i < count; ++i)
			{
				const uint32 idx = inConstraintIdxBegin[i];
				const uint64 key = get_sort_key(idx);
				entries[i] = { key, idx };
				bucket_counts[uint32(key >> 56)]++;
			}

			uint32 bucket_offsets[256];
			uint32 running = 0;
			for (uint32 b = 0; b < 256; ++b)
			{
				bucket_offsets[b] = running;
				running += bucket_counts[b];
			}

			s_radix_tmp.resize(count);
			SortEntry *dst = s_radix_tmp.data();
			uint32 write_pos[256];
			memcpy(write_pos, bucket_offsets, sizeof(write_pos));
			for (size_t i = 0; i < count; ++i)
			{
				const SortEntry &e = entries[i];
				dst[write_pos[uint32(e.mSortKey >> 56)]++] = e;
			}

			for (uint32 b = 0; b < 256; ++b)
			{
				const uint32 n = bucket_counts[b];
				if (n > 1)
				{
					SortEntry *b_begin = dst + bucket_offsets[b];
					QuickSort(b_begin, b_begin + n, cmp_entry);
				}
			}

			for (size_t i = 0; i < count; ++i)
				inConstraintIdxBegin[i] = dst[i].mIdx;
			return;
		}

		for (size_t i = 0; i < count; ++i)
		{
			const uint32 idx = inConstraintIdxBegin[i];
			entries[i] = { get_sort_key(idx), idx };
		}

		QuickSort(entries, entries + count, cmp_entry);

		for (size_t i = 0; i < count; ++i)
			inConstraintIdxBegin[i] = entries[i].mIdx;
		return;
	}

	QuickSort(inConstraintIdxBegin, inConstraintIdxEnd, [this](uint32 inLHS, uint32 inRHS) {
		uint64 lkey, rkey;
		const Body *lb1, *lb2, *rb1, *rb2;
		uint8 lqm, rqm;
		GetSortKeyAndAffectedBodies(inLHS, lkey, lb1, lb2, lqm);
		GetSortKeyAndAffectedBodies(inRHS, rkey, rb1, rb2, rqm);

		// Most of the time the sort key will be different so we sort on that
		if (lkey != rkey)
			return lkey < rkey;

		// If they're equal we use the IDs of body 1 to order
		if (lb1 != rb1)
			return lb1->GetID() < rb1->GetID();

		// If they're still equal we use the IDs of body 2 to order
		if (lb2 != rb2)
			return lb2->GetID() < rb2->GetID();

		JPH_ASSERT(inLHS == inRHS, "Hash collision, ordering will be inconsistent");
		return false;
	});
}

void ContactConstraintManager::FinalizeContactCacheAndCallContactPointRemovedCallbacks(uint inExpectedNumBodyPairs, uint inExpectedNumManifolds)
{
	JPH_PROFILE_FUNCTION();

	// Stage 10A-1: Zero-copy in-place persistent ManifoldCache when no contact listener is attached.
	// Stay in-place across steps (zero LockFreeHashMap::Create / memcpy on cache hits!) until buckets need growth or allocator hits 75%.
	const bool want_in_place = (mContactListener == nullptr) && ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 1) != 0);
	const uint64 prev_used_bytes = mCache[mCacheWriteIdx].GetNumUsedBytes();
	bool prev_near_full = false;
	++mInPlaceStepCounter;
	if (mInPlaceStepCounter == 0u)
		mInPlaceStepCounter = 1u;
	if (want_in_place)
	{
		ManifoldCache &cur_cache = mCache[mCacheWriteIdx];
		const uint32 live_contacts = mNumConstraints.load(memory_order_relaxed);
		const uint32 eff_expected_bp = max<uint32>(inExpectedNumBodyPairs, live_contacts);
		const uint32 eff_expected_mf = max<uint32>(inExpectedNumManifolds, live_contacts);
		const bool need_grow_buckets = (eff_expected_bp > cur_cache.GetNumBodyPairBuckets())
			|| (eff_expected_mf > cur_cache.GetNumManifoldBuckets());
		const uint64 used_bytes = prev_used_bytes;
		const bool near_full = (used_bytes >= (uint64(cur_cache.GetMaxBytes()) * 3ull) / 4ull);
		prev_near_full = near_full;
		// Force a clean compaction swap once every 16,384 steps so 14-bit manifold tags never alias stale entries
		const bool tag_wrap = ((mInPlaceStepCounter & 0x3FFFu) == 0u);
		// PlayForge v7-27 / v7-30 / v7-32: Compact in-place cache on empty-world clear, bulk body removal, or when dead tombstones
		// exceed 2x live-contact byte footprint (accounting separately for multi-manifold mesh/compound pairs via eff_expected_mf!).
		const bool force_compact = mForceCompactCache;
		mForceCompactCache = false;
		const bool empty_clear = (eff_expected_bp == 0u && used_bytes > 262144ull);
		// PlayForge v7-32 / v7-33: When 0 live contacts remain, clear active cache in-place without initializing mCache[1]!
		if (eff_expected_bp == 0u && live_contacts == 0u && (empty_clear || force_compact || tag_wrap || near_full))
		{
			cur_cache.Clear();
			const int inactive_idx = mCacheWriteIdx ^ 1;
			if ((inactive_idx == 0 || mCache1Initialized) && mCache[inactive_idx].GetMaxBytes() > 0u)
				mCache[inactive_idx].ReleaseInactiveStorage();
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			InvalidateCachedIsoGeoms();
#endif
			InvalidatePersistentContacts();
			mInPlaceCacheActive = true;
			return;
		}
		const uint64 live_est_bytes = uint64(eff_expected_bp) * 64ull + uint64(eff_expected_mf) * 208ull;
		const bool high_dead_ratio = force_compact || empty_clear
			|| (used_bytes > live_est_bytes * 2ull + 1048576ull);
		if (!need_grow_buckets && !near_full && !tag_wrap && !high_dead_ratio)
		{
			// PlayForge v7-33: Once in-place single-buffer mode is active/resumed, release the unused inactive cache immediately!
			const int inactive_idx = mCacheWriteIdx ^ 1;
			if ((inactive_idx == 0 || mCache1Initialized) && mCache[inactive_idx].GetMaxBytes() > 0u)
				mCache[inactive_idx].ReleaseInactiveStorage();
			mInPlaceCacheActive = true;
			return;
		}
		// Swap once to freshly sized / compacted other buffer; next step migrates live pairs and resumes in-place.
		mInPlaceCacheActive = false;
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		InvalidateCachedIsoGeoms();
#endif
		InvalidatePersistentContacts();
		inExpectedNumBodyPairs = eff_expected_bp;
		inExpectedNumManifolds = eff_expected_mf;
	}
	else
	{
		prev_near_full = (prev_used_bytes >= (uint64(mCache[mCacheWriteIdx].GetMaxBytes()) * 3ull) / 4ull);
		mInPlaceCacheActive = false;
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		InvalidateCachedIsoGeoms();
#endif
		InvalidatePersistentContacts();
	}

#ifdef JPH_ENABLE_ASSERTS
	// Mark cache as finalized
	ManifoldCache &old_write_cache = mCache[mCacheWriteIdx];
	old_write_cache.Finalize();
#endif

	// Buffers are now complete, make write buffer the read buffer
	if ((mCacheWriteIdx ^ 1) == 1 && !mCache1Initialized)
		EnsureCache1Initialized();
	mCacheWriteIdx ^= 1;

	// Get the old read cache / new write cache
	ManifoldCache &old_read_cache = mCache[mCacheWriteIdx];

	// Call the contact point removal callbacks
	if (mContactListener != nullptr)
		old_read_cache.ContactPointRemovedCallbacks(mContactListener);

	// We're done with the old read cache now
	old_read_cache.Clear();

	// Use the amount of contacts from the last iteration to determine the amount of buckets to use in the hash map for the next iteration
	// Give 2x bucket headroom when preparing for in-place persistent reuse so chain length stays < 0.5
	const uint prep_bp = want_in_place ? max(inExpectedNumBodyPairs * 2u, 4096u) : inExpectedNumBodyPairs;
	const uint prep_mf = want_in_place ? max(inExpectedNumManifolds * 2u, 4096u) : inExpectedNumManifolds;
	// PlayForge v7-32 / v7-33: Demand-grow cleared write cache using UN-DOUBLED expected counts
	// (prep_bp/prep_mf are 2x bucket counts, NOT object counts — multiplying those caused 36-42 MB bloat!)
	{
		const uint64 live_bytes = uint64(inExpectedNumBodyPairs) * 64ull + uint64(inExpectedNumManifolds) * 208ull;
		const uint64 est_bytes = want_in_place
			? (live_bytes + (live_bytes >> 1) + 2ull * 1024ull * 1024ull)
			: (live_bytes + (live_bytes >> 2) + 1024ull * 1024ull);
		const uint64 prev_cap = uint64(mCache[mCacheWriteIdx ^ 1].GetMaxBytes());
		const uint64 grow_bytes = (prev_near_full && live_bytes * 2ull > prev_cap)
			? max<uint64>(est_bytes, prev_used_bytes + (prev_used_bytes >> 2))
			: est_bytes;
		const uint32 clamped_bytes = uint32(min<uint64>(max<uint64>(grow_bytes, 4ull * 1024ull * 1024ull), uint64(old_read_cache.GetMaxCapacityBytes())));
		if (clamped_bytes > old_read_cache.GetMaxBytes())
			old_read_cache.EnsureCapacity(clamped_bytes);
	}
	old_read_cache.Prepare(prep_bp, prep_mf);
}

bool ContactConstraintManager::WereBodiesInContact(const BodyID &inBody1ID, const BodyID &inBody2ID) const
{
	// The body pair needs to be in the cache and it needs to have a manifold (otherwise it's just a record indicating that there are no collisions)
	const int read_idx = mInPlaceCacheActive ? mCacheWriteIdx : (mCacheWriteIdx ^ 1);
	if (read_idx == 1 && !mCache1Initialized)
		return false;
	const ManifoldCache &read_cache = mCache[read_idx];
	BodyPair key;
	if (inBody1ID < inBody2ID)
		key = BodyPair(inBody1ID, inBody2ID);
	else
		key = BodyPair(inBody2ID, inBody1ID);
	uint64 key_hash = key.GetHash();
	const BPKeyValue *kv = mInPlaceCacheActive
		? const_cast<ManifoldCache &>(read_cache).FindLive(key, key_hash)
		: read_cache.Find(key, key_hash);
	if (kv == nullptr)
		return false;
	if (mInPlaceCacheActive && kv->GetValue().mStepTag != (mInPlaceStepCounter - 1u))
		return false;
	return kv->GetValue().mFirstCachedManifold != ManifoldMap::cInvalidHandle;
}

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE void ContactConstraintManager::sWarmStartConstraint(ContactConstraint &ioConstraint, MotionProperties *ioMotionProperties1, MotionProperties *ioMotionProperties2, float inWarmStartImpulseRatio)
{
	// Calculate tangents
	Vec3 t1, t2;
	ioConstraint.GetTangents(t1, t2);

	Vec3 ws_normal = ioConstraint.GetWorldSpaceNormal();

	for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
	{
		// Warm starting: Apply impulse from last frame
		if (wcp.mFrictionConstraint1.IsActive() || wcp.mFrictionConstraint2.IsActive())
		{
			wcp.mFrictionConstraint1.TemplatedWarmStart<Type1, Type2>(ioMotionProperties1, ioConstraint.mInvMass1, ioMotionProperties2, ioConstraint.mInvMass2, t1, inWarmStartImpulseRatio);
			wcp.mFrictionConstraint2.TemplatedWarmStart<Type1, Type2>(ioMotionProperties1, ioConstraint.mInvMass1, ioMotionProperties2, ioConstraint.mInvMass2, t2, inWarmStartImpulseRatio);
		}
		wcp.mNonPenetrationConstraint.TemplatedWarmStart<Type1, Type2>(ioMotionProperties1, ioConstraint.mInvMass1, ioMotionProperties2, ioConstraint.mInvMass2, ws_normal, inWarmStartImpulseRatio);
	}
}

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE void ContactConstraintManager::sWarmStartPacked(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPoint *ioPts, float inWarmStartImpulseRatio)
{
	const Vec3 ws_normal = Vec3::sLoadFloat3Unsafe(inHdr.mNormal);
	const Vec3 t1 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent1);
	const Vec3 t2 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent2);
	const bool has_friction = (inHdr.mFlags & 1) != 0;
	const bool has_dof_lock = (inHdr.mFlags & 4) != 0;
	const bool use_sb = mUseSolverBodies;

	Vec3 v1, w1, v2, w2;
	Vec3 mask1 = Vec3::sZero(), mask2 = Vec3::sZero();
	if constexpr (Type1 == EMotionType::Dynamic)
	{
		if (use_sb)
		{
			const SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
			v1 = sb1.mLinearVelocity;
			w1 = sb1.mAngularVelocity;
		}
		else
		{
			v1 = inPosHdr.mMP1->mLinearVelocity;
			w1 = inPosHdr.mMP1->mAngularVelocity;
		}
		if (has_dof_lock)
			mask1 = Vec3(inPosHdr.mMP1->GetLinearDOFsMask().ReinterpretAsFloat());
	}
	if constexpr (Type2 == EMotionType::Dynamic)
	{
		if (use_sb)
		{
			const SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
			v2 = sb2.mLinearVelocity;
			w2 = sb2.mAngularVelocity;
		}
		else
		{
			v2 = inPosHdr.mMP2->mLinearVelocity;
			w2 = inPosHdr.mMP2->mAngularVelocity;
		}
		if (has_dof_lock)
			mask2 = Vec3(inPosHdr.mMP2->GetLinearDOFsMask().ReinterpretAsFloat());
	}

	const uint32 num_pts = inHdr.mNumPoints;
	bool any_applied = false;
	for (uint32 i = 0; i < num_pts; ++i)
	{
		SolverVelPoint &pt = ioPts[i];
		if (has_friction)
		{
			const float lf1 = pt.mLambdaF1 * inWarmStartImpulseRatio;
			const float lf2 = pt.mLambdaF2 * inWarmStartImpulseRatio;
			pt.mLambdaF1 = lf1;
			pt.mLambdaF2 = lf2;
			if (lf1 != 0.0f || lf2 != 0.0f)
			{
				any_applied = true;
				const Vec3 lin_imp = t1 * lf1 + t2 * lf2;
				if constexpr (Type1 == EMotionType::Dynamic)
				{
					v1 -= inHdr.mInvMass1 * lin_imp;
					if (has_dof_lock) v1 = Vec3::sAnd(v1, mask1);
					w1 -= lf1 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT1) + lf2 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT2);
				}
				if constexpr (Type2 == EMotionType::Dynamic)
				{
					v2 += inHdr.mInvMass2 * lin_imp;
					if (has_dof_lock) v2 = Vec3::sAnd(v2, mask2);
					w2 += lf1 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT1) + lf2 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT2);
				}
			}
		}

		const float ln = pt.mLambdaN * inWarmStartImpulseRatio;
		pt.mLambdaN = ln;
		if (ln != 0.0f)
		{
			any_applied = true;
			if constexpr (Type1 == EMotionType::Dynamic)
			{
				v1 -= (ln * inHdr.mInvMass1) * ws_normal;
				if (has_dof_lock) v1 = Vec3::sAnd(v1, mask1);
				w1 -= ln * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xN);
			}
			if constexpr (Type2 == EMotionType::Dynamic)
			{
				v2 += (ln * inHdr.mInvMass2) * ws_normal;
				if (has_dof_lock) v2 = Vec3::sAnd(v2, mask2);
				w2 += ln * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xN);
			}
		}
	}

	if (any_applied)
	{
		if constexpr (Type1 == EMotionType::Dynamic)
		{
			if (use_sb)
			{
				SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
				sb1.mLinearVelocity = v1;
				sb1.mAngularVelocity = w1;
			}
			else
			{
				inPosHdr.mMP1->mLinearVelocity = v1;
				inPosHdr.mMP1->mAngularVelocity = w1;
			}
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			if (use_sb)
			{
				SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
				sb2.mLinearVelocity = v2;
				sb2.mAngularVelocity = w2;
			}
			else
			{
				inPosHdr.mMP2->mLinearVelocity = v2;
				inPosHdr.mMP2->mAngularVelocity = w2;
			}
		}
	}
}

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE void ContactConstraintManager::sWarmStartPackedIso(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPointIso *ioPts, float inWarmStartImpulseRatio)
{
	const Vec3 ws_normal = Vec3::sLoadFloat3Unsafe(inHdr.mNormal);
	const Vec3 t1 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent1);
	const Vec3 t2 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent2);
	const bool has_friction = (inHdr.mFlags & 1) != 0;
	const bool has_dof_lock = (inHdr.mFlags & 4) != 0;

	Vec3 v1, w1, v2, w2;
	Vec3 mask1 = Vec3::sZero(), mask2 = Vec3::sZero();
	float inv_i1 = 0.0f, inv_i2 = 0.0f;
	if constexpr (Type1 == EMotionType::Dynamic)
	{
		const SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
		v1 = sb1.mLinearVelocity;
		w1 = sb1.mAngularVelocity;
		inv_i1 = sb1.mIsoInvI;
		if (has_dof_lock)
			mask1 = Vec3(inPosHdr.mMP1->GetLinearDOFsMask().ReinterpretAsFloat());
	}
	if constexpr (Type2 == EMotionType::Dynamic)
	{
		const SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
		v2 = sb2.mLinearVelocity;
		w2 = sb2.mAngularVelocity;
		inv_i2 = sb2.mIsoInvI;
		if (has_dof_lock)
			mask2 = Vec3(inPosHdr.mMP2->GetLinearDOFsMask().ReinterpretAsFloat());
	}

	const uint32 num_pts = inHdr.mNumPoints;
	bool any_applied = false;
	for (uint32 i = 0; i < num_pts; ++i)
	{
		SolverVelPointIso &pt = ioPts[i];
		if (has_friction)
		{
			const float lf1 = pt.mLambdaF1 * inWarmStartImpulseRatio;
			const float lf2 = pt.mLambdaF2 * inWarmStartImpulseRatio;
			pt.mLambdaF1 = lf1;
			pt.mLambdaF2 = lf2;
			if (lf1 != 0.0f || lf2 != 0.0f)
			{
				any_applied = true;
				const Vec3 lin_imp = t1 * lf1 + t2 * lf2;
				if constexpr (Type1 == EMotionType::Dynamic)
				{
					v1 -= inHdr.mInvMass1 * lin_imp;
					if (has_dof_lock) v1 = Vec3::sAnd(v1, mask1);
					w1 -= (lf1 * inv_i1) * Vec3::sLoadFloat3Unsafe(pt.mR1xT1) + (lf2 * inv_i1) * Vec3::sLoadFloat3Unsafe(pt.mR1xT2);
				}
				if constexpr (Type2 == EMotionType::Dynamic)
				{
					v2 += inHdr.mInvMass2 * lin_imp;
					if (has_dof_lock) v2 = Vec3::sAnd(v2, mask2);
					w2 += (lf1 * inv_i2) * Vec3::sLoadFloat3Unsafe(pt.mR2xT1) + (lf2 * inv_i2) * Vec3::sLoadFloat3Unsafe(pt.mR2xT2);
				}
			}
		}

		const float ln = pt.mLambdaN * inWarmStartImpulseRatio;
		pt.mLambdaN = ln;
		if (ln != 0.0f)
		{
			any_applied = true;
			if constexpr (Type1 == EMotionType::Dynamic)
			{
				v1 -= (ln * inHdr.mInvMass1) * ws_normal;
				if (has_dof_lock) v1 = Vec3::sAnd(v1, mask1);
				w1 -= (ln * inv_i1) * Vec3::sLoadFloat3Unsafe(pt.mR1xN);
			}
			if constexpr (Type2 == EMotionType::Dynamic)
			{
				v2 += (ln * inHdr.mInvMass2) * ws_normal;
				if (has_dof_lock) v2 = Vec3::sAnd(v2, mask2);
				w2 += (ln * inv_i2) * Vec3::sLoadFloat3Unsafe(pt.mR2xN);
			}
		}
	}

	if (any_applied)
	{
		if constexpr (Type1 == EMotionType::Dynamic)
		{
			SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
			sb1.mLinearVelocity = v1;
			sb1.mAngularVelocity = w1;
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
			sb2.mLinearVelocity = v2;
			sb2.mAngularVelocity = w2;
		}
	}
}

template <EMotionType Type1, EMotionType Type2, bool HasDofLock, bool UseSolverBodies, bool UseFma, bool UseEpsRsqrt>
JPH_INLINE bool ContactConstraintManager::sSolveVelocityPackedImpl(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPoint *ioPts)
{
	Vec3 v1 = Vec3::sZero(), w1 = Vec3::sZero();
	Vec3 v2 = Vec3::sZero(), w2 = Vec3::sZero();
	Vec3 mask1 = Vec3::sZero(), mask2 = Vec3::sZero();

	if constexpr (Type1 != EMotionType::Static)
	{
		if constexpr (UseSolverBodies)
		{
			const SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
			v1 = sb1.mLinearVelocity;
			w1 = sb1.mAngularVelocity;
		}
		else
		{
			v1 = inPosHdr.mMP1->mLinearVelocity;
			w1 = inPosHdr.mMP1->mAngularVelocity;
		}
		if constexpr (Type1 == EMotionType::Dynamic && HasDofLock)
			mask1 = Vec3(inPosHdr.mMP1->GetLinearDOFsMask().ReinterpretAsFloat());
	}
	if constexpr (Type2 != EMotionType::Static)
	{
		if constexpr (UseSolverBodies)
		{
			const SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
			v2 = sb2.mLinearVelocity;
			w2 = sb2.mAngularVelocity;
		}
		else
		{
			v2 = inPosHdr.mMP2->mLinearVelocity;
			w2 = inPosHdr.mMP2->mAngularVelocity;
		}
		if constexpr (Type2 == EMotionType::Dynamic && HasDofLock)
			mask2 = Vec3(inPosHdr.mMP2->GetLinearDOFsMask().ReinterpretAsFloat());
	}

	const uint32 num_pts = inHdr.mNumPoints;
	bool any_changed = false;
	float max_delta_abs = 0.0f;

	// 1. Friction pass (skipped completely when friction is disabled)
	if ((inHdr.mFlags & 1) != 0)
	{
		const Vec3 t1 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent1);
		const Vec3 t2 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent2);
		const float mu = inHdr.mCombinedFriction;
		const bool has_f_bias = (inHdr.mFlags & 2) != 0;

		for (uint32 i = 0; i < num_pts; ++i)
		{
			SolverVelPoint &pt = ioPts[i];
			float jv1, jv2;
			if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
			{
				const Vec3 dv = v1 - v2;
				if constexpr (UseFma)
				{
					jv1 = PlayForgeFusedDot3Sub(t1, dv, Vec3::sLoadFloat3Unsafe(pt.mR1xT1), w1, Vec3::sLoadFloat3Unsafe(pt.mR2xT1), w2);
					jv2 = PlayForgeFusedDot3Sub(t2, dv, Vec3::sLoadFloat3Unsafe(pt.mR1xT2), w1, Vec3::sLoadFloat3Unsafe(pt.mR2xT2), w2);
				}
				else
				{
					jv1 = t1.Dot(dv) + Vec3::sLoadFloat3Unsafe(pt.mR1xT1).Dot(w1) - Vec3::sLoadFloat3Unsafe(pt.mR2xT1).Dot(w2);
					jv2 = t2.Dot(dv) + Vec3::sLoadFloat3Unsafe(pt.mR1xT2).Dot(w1) - Vec3::sLoadFloat3Unsafe(pt.mR2xT2).Dot(w2);
				}
			}
			else if constexpr (Type1 != EMotionType::Static)
			{
				if constexpr (UseFma)
				{
					jv1 = PlayForgeFusedDot2(t1, v1, Vec3::sLoadFloat3Unsafe(pt.mR1xT1), w1);
					jv2 = PlayForgeFusedDot2(t2, v1, Vec3::sLoadFloat3Unsafe(pt.mR1xT2), w1);
				}
				else
				{
					jv1 = t1.Dot(v1) + Vec3::sLoadFloat3Unsafe(pt.mR1xT1).Dot(w1);
					jv2 = t2.Dot(v1) + Vec3::sLoadFloat3Unsafe(pt.mR1xT2).Dot(w1);
				}
			}
			else
			{
				if constexpr (UseFma)
				{
					jv1 = -PlayForgeFusedDot2(t1, v2, Vec3::sLoadFloat3Unsafe(pt.mR2xT1), w2);
					jv2 = -PlayForgeFusedDot2(t2, v2, Vec3::sLoadFloat3Unsafe(pt.mR2xT2), w2);
				}
				else
				{
					jv1 = -(t1.Dot(v2) + Vec3::sLoadFloat3Unsafe(pt.mR2xT1).Dot(w2));
					jv2 = -(t2.Dot(v2) + Vec3::sLoadFloat3Unsafe(pt.mR2xT2).Dot(w2));
				}
			}

			if (has_f_bias)
			{
				jv1 -= pt.mBiasF1;
				jv2 -= pt.mBiasF2;
			}

			float l1 = pt.mLambdaF1 + pt.mEffMassF1 * jv1;
			float l2 = pt.mLambdaF2 + pt.mEffMassF2 * jv2;
			const float sq = l1 * l1 + l2 * l2;
			const float max_f = mu * pt.mLambdaN;
			if (sq > max_f * max_f)
			{
				const float scale = UseEpsRsqrt ? (max_f * PlayForgeFastRsqrt(sq)) : (max_f / sqrt(sq));
				l1 *= scale;
				l2 *= scale;
			}

			const float d1 = l1 - pt.mLambdaF1;
			const float d2 = l2 - pt.mLambdaF2;
			pt.mLambdaF1 = l1;
			pt.mLambdaF2 = l2;
			any_changed |= (d1 != 0.0f) | (d2 != 0.0f);
			if constexpr (UseEpsRsqrt)
				max_delta_abs = max(max_delta_abs, max(fabsf(d1), fabsf(d2)));

			const Vec3 lin_imp = t1 * d1 + t2 * d2;
			if constexpr (Type1 == EMotionType::Dynamic)
			{
				v1 -= inHdr.mInvMass1 * lin_imp;
				if constexpr (HasDofLock) v1 = Vec3::sAnd(v1, mask1);
				w1 -= d1 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT1) + d2 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT2);
			}
			if constexpr (Type2 == EMotionType::Dynamic)
			{
				v2 += inHdr.mInvMass2 * lin_imp;
				if constexpr (HasDofLock) v2 = Vec3::sAnd(v2, mask2);
				w2 += d1 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT1) + d2 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT2);
			}
		}
	}

	// 2. Non-penetration pass (branchless FMA in registers)
	const Vec3 ws_normal = Vec3::sLoadFloat3Unsafe(inHdr.mNormal);
	const Vec3 n_inv_m1 = ws_normal * inHdr.mInvMass1;
	const Vec3 n_inv_m2 = ws_normal * inHdr.mInvMass2;

	for (uint32 i = 0; i < num_pts; ++i)
	{
		SolverVelPoint &pt = ioPts[i];
		float jv;
		if constexpr (Type1 != EMotionType::Static && Type2 != EMotionType::Static)
		{
			if constexpr (UseFma)
				jv = PlayForgeFusedDot3Sub(ws_normal, v1 - v2, Vec3::sLoadFloat3Unsafe(pt.mR1xN), w1, Vec3::sLoadFloat3Unsafe(pt.mR2xN), w2);
			else
				jv = ws_normal.Dot(v1 - v2) + Vec3::sLoadFloat3Unsafe(pt.mR1xN).Dot(w1) - Vec3::sLoadFloat3Unsafe(pt.mR2xN).Dot(w2);
		}
		else if constexpr (Type1 != EMotionType::Static)
		{
			if constexpr (UseFma)
				jv = PlayForgeFusedDot2(ws_normal, v1, Vec3::sLoadFloat3Unsafe(pt.mR1xN), w1);
			else
				jv = ws_normal.Dot(v1) + Vec3::sLoadFloat3Unsafe(pt.mR1xN).Dot(w1);
		}
		else
		{
			if constexpr (UseFma)
				jv = -PlayForgeFusedDot2(ws_normal, v2, Vec3::sLoadFloat3Unsafe(pt.mR2xN), w2);
			else
				jv = -(ws_normal.Dot(v2) + Vec3::sLoadFloat3Unsafe(pt.mR2xN).Dot(w2));
		}

		const float new_l = max(0.0f, pt.mLambdaN + pt.mEffMassN * (jv - pt.mBiasN));
		const float dl = new_l - pt.mLambdaN;
		pt.mLambdaN = new_l;
		any_changed |= (dl != 0.0f);
		if constexpr (UseEpsRsqrt)
			max_delta_abs = max(max_delta_abs, fabsf(dl));

		if constexpr (Type1 == EMotionType::Dynamic)
		{
			v1 -= dl * n_inv_m1;
			if constexpr (HasDofLock) v1 = Vec3::sAnd(v1, mask1);
			w1 -= dl * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xN);
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			v2 += dl * n_inv_m2;
			if constexpr (HasDofLock) v2 = Vec3::sAnd(v2, mask2);
			w2 += dl * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xN);
		}
	}

	if (any_changed)
	{
		if constexpr (Type1 == EMotionType::Dynamic)
		{
			if constexpr (UseSolverBodies)
			{
				SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
				sb1.mLinearVelocity = v1;
				sb1.mAngularVelocity = w1;
			}
			else
			{
				inPosHdr.mMP1->mLinearVelocity = v1;
				inPosHdr.mMP1->mAngularVelocity = w1;
			}
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			if constexpr (UseSolverBodies)
			{
				SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
				sb2.mLinearVelocity = v2;
				sb2.mAngularVelocity = w2;
			}
			else
			{
				inPosHdr.mMP2->mLinearVelocity = v2;
				inPosHdr.mMP2->mAngularVelocity = w2;
			}
		}
	}

	if constexpr (UseEpsRsqrt)
	{
		const float inv_m_sum = ((Type1 == EMotionType::Dynamic) ? inHdr.mInvMass1 : 0.0f)
			+ ((Type2 == EMotionType::Dynamic) ? inHdr.mInvMass2 : 0.0f);
		return max_delta_abs * max(1.0f, inv_m_sum) > 1.0e-5f;
	}
	else
		return any_changed;
}

template <EMotionType Type1, EMotionType Type2, bool HasDofLock, bool UseEpsRsqrt>
JPH_INLINE bool ContactConstraintManager::sSolveVelocityPackedIsoImpl(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPointIso *ioPts)
{
	Vec3 v1 = Vec3::sZero(), w1 = Vec3::sZero();
	Vec3 v2 = Vec3::sZero(), w2 = Vec3::sZero();
	Vec3 mask1 = Vec3::sZero(), mask2 = Vec3::sZero();
	float inv_i1 = 0.0f, inv_i2 = 0.0f;

	if constexpr (Type1 == EMotionType::Dynamic)
	{
		const SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
		v1 = sb1.mLinearVelocity;
		w1 = sb1.mAngularVelocity;
		inv_i1 = sb1.mIsoInvI;
		if constexpr (HasDofLock)
			mask1 = Vec3(inPosHdr.mMP1->GetLinearDOFsMask().ReinterpretAsFloat());
	}
	if constexpr (Type2 == EMotionType::Dynamic)
	{
		const SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
		v2 = sb2.mLinearVelocity;
		w2 = sb2.mAngularVelocity;
		inv_i2 = sb2.mIsoInvI;
		if constexpr (HasDofLock)
			mask2 = Vec3(inPosHdr.mMP2->GetLinearDOFsMask().ReinterpretAsFloat());
	}

	const uint32 num_pts = inHdr.mNumPoints;
	bool any_changed = false;
	float max_delta_abs = 0.0f;

	// 1. Friction pass (isotropic 100B points, fused FMA dot, zero friction bias)
	if ((inHdr.mFlags & 1) != 0)
	{
		const Vec3 t1 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent1);
		const Vec3 t2 = Vec3::sLoadFloat3Unsafe(inHdr.mTangent2);
		const float mu = inHdr.mCombinedFriction;

		for (uint32 i = 0; i < num_pts; ++i)
		{
			SolverVelPointIso &pt = ioPts[i];
			const Vec3 r1xT1 = Vec3::sLoadFloat3Unsafe(pt.mR1xT1);
			const Vec3 r1xT2 = Vec3::sLoadFloat3Unsafe(pt.mR1xT2);
			const Vec3 r2xT1 = Vec3::sLoadFloat3Unsafe(pt.mR2xT1);
			const Vec3 r2xT2 = Vec3::sLoadFloat3Unsafe(pt.mR2xT2);

			float jv1, jv2;
			if constexpr (Type1 == EMotionType::Dynamic && Type2 == EMotionType::Dynamic)
			{
				const Vec3 dv = v1 - v2;
				jv1 = PlayForgeFusedDot3Sub(t1, dv, r1xT1, w1, r2xT1, w2);
				jv2 = PlayForgeFusedDot3Sub(t2, dv, r1xT2, w1, r2xT2, w2);
			}
			else if constexpr (Type1 == EMotionType::Dynamic)
			{
				jv1 = PlayForgeFusedDot2(t1, v1, r1xT1, w1);
				jv2 = PlayForgeFusedDot2(t2, v1, r1xT2, w1);
			}
			else
			{
				jv1 = -PlayForgeFusedDot2(t1, v2, r2xT1, w2);
				jv2 = -PlayForgeFusedDot2(t2, v2, r2xT2, w2);
			}

			float l1 = pt.mLambdaF1 + pt.mEffMassF1 * jv1;
			float l2 = pt.mLambdaF2 + pt.mEffMassF2 * jv2;
			const float sq = l1 * l1 + l2 * l2;
			const float max_f = mu * pt.mLambdaN;
			if (sq > max_f * max_f)
			{
				const float scale = UseEpsRsqrt ? (max_f * PlayForgeFastRsqrt(sq)) : (max_f / sqrt(sq));
				l1 *= scale;
				l2 *= scale;
			}

			const float d1 = l1 - pt.mLambdaF1;
			const float d2 = l2 - pt.mLambdaF2;
			pt.mLambdaF1 = l1;
			pt.mLambdaF2 = l2;
			any_changed |= (d1 != 0.0f) | (d2 != 0.0f);
			if constexpr (UseEpsRsqrt)
				max_delta_abs = max(max_delta_abs, max(fabsf(d1), fabsf(d2)));

			const Vec3 lin_imp = t1 * d1 + t2 * d2;
			if constexpr (Type1 == EMotionType::Dynamic)
			{
				v1 -= inHdr.mInvMass1 * lin_imp;
				if constexpr (HasDofLock) v1 = Vec3::sAnd(v1, mask1);
				w1 -= (d1 * inv_i1) * r1xT1 + (d2 * inv_i1) * r1xT2;
			}
			if constexpr (Type2 == EMotionType::Dynamic)
			{
				v2 += inHdr.mInvMass2 * lin_imp;
				if constexpr (HasDofLock) v2 = Vec3::sAnd(v2, mask2);
				w2 += (d1 * inv_i2) * r2xT1 + (d2 * inv_i2) * r2xT2;
			}
		}
	}

	// 2. Non-penetration pass (isotropic 100B points, fused FMA dot)
	const Vec3 ws_normal = Vec3::sLoadFloat3Unsafe(inHdr.mNormal);
	const Vec3 n_inv_m1 = ws_normal * inHdr.mInvMass1;
	const Vec3 n_inv_m2 = ws_normal * inHdr.mInvMass2;

	for (uint32 i = 0; i < num_pts; ++i)
	{
		SolverVelPointIso &pt = ioPts[i];
		const Vec3 r1xN = Vec3::sLoadFloat3Unsafe(pt.mR1xN);
		const Vec3 r2xN = Vec3::sLoadFloat3Unsafe(pt.mR2xN);

		float jv;
		if constexpr (Type1 == EMotionType::Dynamic && Type2 == EMotionType::Dynamic)
			jv = PlayForgeFusedDot3Sub(ws_normal, v1 - v2, r1xN, w1, r2xN, w2);
		else if constexpr (Type1 == EMotionType::Dynamic)
			jv = PlayForgeFusedDot2(ws_normal, v1, r1xN, w1);
		else
			jv = -PlayForgeFusedDot2(ws_normal, v2, r2xN, w2);

		const float new_l = max(0.0f, pt.mLambdaN + pt.mEffMassN * (jv - pt.mBiasN));
		const float dl = new_l - pt.mLambdaN;
		pt.mLambdaN = new_l;
		any_changed |= (dl != 0.0f);
		if constexpr (UseEpsRsqrt)
			max_delta_abs = max(max_delta_abs, fabsf(dl));

		if constexpr (Type1 == EMotionType::Dynamic)
		{
			v1 -= dl * n_inv_m1;
			if constexpr (HasDofLock) v1 = Vec3::sAnd(v1, mask1);
			w1 -= (dl * inv_i1) * r1xN;
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			v2 += dl * n_inv_m2;
			if constexpr (HasDofLock) v2 = Vec3::sAnd(v2, mask2);
			w2 += (dl * inv_i2) * r2xN;
		}
	}

	if (any_changed)
	{
		if constexpr (Type1 == EMotionType::Dynamic)
		{
			SolverBodyVel &sb1 = mSolverBodies[inHdr.mBodyIdx1];
			sb1.mLinearVelocity = v1;
			sb1.mAngularVelocity = w1;
		}
		if constexpr (Type2 == EMotionType::Dynamic)
		{
			SolverBodyVel &sb2 = mSolverBodies[inHdr.mBodyIdx2];
			sb2.mLinearVelocity = v2;
			sb2.mAngularVelocity = w2;
		}
	}

	if constexpr (UseEpsRsqrt)
	{
		const float inv_m_sum = ((Type1 == EMotionType::Dynamic) ? inHdr.mInvMass1 : 0.0f)
			+ ((Type2 == EMotionType::Dynamic) ? inHdr.mInvMass2 : 0.0f);
		return max_delta_abs * max(1.0f, inv_m_sum) > 1.0e-5f;
	}
	else
		return any_changed;
}

template <EMotionType Type1, EMotionType Type2, bool UseSolverBodies, bool UseFma, bool UseEpsRsqrt>
JPH_INLINE bool ContactConstraintManager::sSolveVelocityPacked(const SolverVelHeader &inHdr, const SolverPosHeader &inPosHdr, SolverVelPoint *ioPts)
{
	if ((inHdr.mFlags & 4) == 0)
		return sSolveVelocityPackedImpl<Type1, Type2, false, UseSolverBodies, UseFma, UseEpsRsqrt>(inHdr, inPosHdr, ioPts);
	return sSolveVelocityPackedImpl<Type1, Type2, true, UseSolverBodies, UseFma, UseEpsRsqrt>(inHdr, inPosHdr, ioPts);
}

#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
namespace
{
constexpr uint32 cPlayForgeMaxSimdCount = 1536u;
constexpr uint32 cPlayForgeMinPartialLanes = (cPlayForgeSimdWidth >= 8u) ? 4u : cPlayForgeSimdWidth;
constexpr uint32 cPlayForgeMaxSimdGroups = cPlayForgeMaxSimdCount / cPlayForgeMinPartialLanes;

struct PlayForgeSimdWarmScratch
{
	uint16 iso_dd4_still[cPlayForgeMaxSimdCount];
	uint16 iso_dd4_mov[cPlayForgeMaxSimdCount];
	uint16 iso_ds4_still[cPlayForgeMaxSimdCount];
	uint16 iso_ds4_mov[cPlayForgeMaxSimdCount];
	uint16 iso_sd4_still[cPlayForgeMaxSimdCount];
	uint16 iso_sd4_mov[cPlayForgeMaxSimdCount];
	uint16 iso_ds13_still[cPlayForgeMaxSimdCount];
	uint16 iso_ds13_mov[cPlayForgeMaxSimdCount];
	uint16 iso_sd13_still[cPlayForgeMaxSimdCount];
	uint16 iso_sd13_mov[cPlayForgeMaxSimdCount];
	uint16 iso3_still[cPlayForgeMaxSimdCount];
	uint16 iso3_mov[cPlayForgeMaxSimdCount];
	uint16 iso12_still[cPlayForgeMaxSimdCount];
	uint16 iso12_mov[cPlayForgeMaxSimdCount];
	uint16 gen_stat[cPlayForgeMaxSimdCount];
	uint16 gen34[cPlayForgeMaxSimdCount];
	uint16 gen12[cPlayForgeMaxSimdCount];
	uint16 rem_k[cPlayForgeMaxSimdCount];
	uint16 iso_leftover[cPlayForgeMaxSimdCount];
	uint32 k_b1[cPlayForgeMaxSimdCount];
	uint32 k_b2[cPlayForgeMaxSimdCount];
	uint32 orig_idx[cPlayForgeMaxSimdCount];
	Body *k_body1[cPlayForgeMaxSimdCount];
	Body *k_body2[cPlayForgeMaxSimdCount];
	MotionProperties *k_mp1[cPlayForgeMaxSimdCount];
	MotionProperties *k_mp2[cPlayForgeMaxSimdCount];
	uint8 k_np[cPlayForgeMaxSimdCount];
	uint8 k_pair_type[cPlayForgeMaxSimdCount];
	uint8 k_has_f[cPlayForgeMaxSimdCount];
	uint8 k_still[cPlayForgeMaxSimdCount];
	uint8 k_zero_defer[cPlayForgeMaxSimdCount];
	uint8 k_kind[cPlayForgeMaxSimdCount]; // 0 = rem, 1 = iso, 2 = gen
	uint16 k_wave[cPlayForgeMaxSimdCount];
	uint16 wave_order[cPlayForgeMaxSimdCount];
	static constexpr uint32 cWaveHTSize = 4096u;
	uint32 wave_ht_key[cWaveHTSize];
	uint16 wave_ht_gen[cWaveHTSize];
	uint16 wave_ht_val[cWaveHTSize];
	uint16 wave_cur_gen = 0;
	uint16 iso_groups[cPlayForgeMaxSimdGroups][cPlayForgeSimdWidth];
	uint8 iso_group_max_np[cPlayForgeMaxSimdGroups];
	uint16 gen_groups[cPlayForgeMaxSimdGroups][cPlayForgeSimdWidth];
	uint8 gen_group_max_np[cPlayForgeMaxSimdGroups];
};

struct PlayForgeSimdWarmScratchHolder
{
	PlayForgeSimdWarmScratch *mPtr = nullptr;
	~PlayForgeSimdWarmScratchHolder() { delete mPtr; }
	JPH_INLINE PlayForgeSimdWarmScratch &Get()
	{
		if (mPtr == nullptr)
			mPtr = new PlayForgeSimdWarmScratch();
		return *mPtr;
	}
};

#if defined(JPH_CPU_WASM) && !defined(__EMSCRIPTEN_PTHREADS__)
static PlayForgeSimdWarmScratchHolder s_pf_simd_warm_tls;
#else
static thread_local PlayForgeSimdWarmScratchHolder s_pf_simd_warm_tls;
#endif
} // namespace
#endif

template <class MotionPropertiesCallback>
void ContactConstraintManager::WarmStartVelocityConstraints(uint32 *inConstraintIdxBegin, uint32 *inConstraintIdxEnd, float inWarmStartImpulseRatio, MotionPropertiesCallback &ioCallback, bool inIsBodyDisjoint)
{
	JPH_PROFILE_FUNCTION();

	const uint32 count = uint32(inConstraintIdxEnd - inConstraintIdxBegin);
	if (count == 0)
		return;

	const bool do_prefetch = (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 2) != 0;
	const bool use_sb = mUseSolverBodies;
	const int stage8_flags = g_playforge_stage8_flags.load(std::memory_order_relaxed);
	const bool allow_iso = use_sb && mSolverIsoPointCap > 0 && (stage8_flags & 2) != 0;
	SolverBodyVel *sb_all_ws = use_sb ? mSolverBodies.data() : nullptr;

#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	// Stage 8B / Stage 9D / P3 / PlayForge v7-29: 8-Wide AVX2 or 4-Wide ARM64 NEON AoSoA packing & warm-start for
	// both LargeIslandSplitter body-disjoint splits AND greedy-colored non-split small/medium islands (count 16..1536).
	// Uses shared thread_local PlayForgeSimdWarmScratch to eliminate 40KB+ __chkstk stack frames.
	constexpr uint32 cSimdW = cPlayForgeSimdWidth;
	constexpr uint32 cMinPartialLanes = cPlayForgeMinPartialLanes;
	constexpr uint32 cMaxSimdCount = cPlayForgeMaxSimdCount;
	constexpr uint16 cSimdPadLane = 0xFFFFu;
	// PlayForge v7-50: Non-disjoint small/medium islands (< 192 contacts, e.g. H=5/H=10 pyramids #20..#24, #35..#39)
	// have narrow wavefronts that under-fill SIMD batches and suffer 1.5-4.2x atomic/transpose/padding overhead vs direct CompactIso -> SolverVelPointIso sequential solve.
	constexpr uint32 cNonDisjointMinSimdCount = 192u;
	if (((inIsBodyDisjoint && count >= cSimdW) || (!inIsBodyDisjoint && count >= cNonDisjointMinSimdCount))
		&& count <= cMaxSimdCount && use_sb
		&& (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 16) != 0
		&& (stage8_flags & 8) != 0 && mSimdDescCap > 0 && mSolverHeaderCap > 0)
	{
		PlayForgeSimdWarmScratch &tls = s_pf_simd_warm_tls.Get();
		uint16 *iso_dd4_still = tls.iso_dd4_still, *iso_dd4_mov = tls.iso_dd4_mov;
		uint16 *iso_ds4_still = tls.iso_ds4_still, *iso_ds4_mov = tls.iso_ds4_mov;
		uint16 *iso_sd4_still = tls.iso_sd4_still, *iso_sd4_mov = tls.iso_sd4_mov;
		uint16 *iso_ds13_still = tls.iso_ds13_still, *iso_ds13_mov = tls.iso_ds13_mov;
		uint16 *iso_sd13_still = tls.iso_sd13_still, *iso_sd13_mov = tls.iso_sd13_mov;
		uint16 *iso3_still = tls.iso3_still, *iso3_mov = tls.iso3_mov;
		uint16 *iso12_still = tls.iso12_still, *iso12_mov = tls.iso12_mov;
		uint16 *gen_stat = tls.gen_stat, *gen34 = tls.gen34, *gen12 = tls.gen12, *rem_k = tls.rem_k;
		uint32 *k_b1 = tls.k_b1, *k_b2 = tls.k_b2;
		Body **k_body1 = tls.k_body1, **k_body2 = tls.k_body2;
		MotionProperties **k_mp1 = tls.k_mp1, **k_mp2 = tls.k_mp2;
		uint8 *k_np = tls.k_np, *k_pair_type = tls.k_pair_type, *k_has_f = tls.k_has_f, *k_still = tls.k_still, *k_zero_defer = tls.k_zero_defer, *k_kind = tls.k_kind;
		uint32 n_iso_dd4_still_z = 0, b_iso_dd4_still_nz = cMaxSimdCount;
		uint32 n_iso_dd4_mov_z = 0, b_iso_dd4_mov_nz = cMaxSimdCount;
		uint32 n_iso_ds4_still = 0, n_iso_ds4_mov = 0;
		uint32 n_iso_sd4_still = 0, n_iso_sd4_mov = 0;
		uint32 n_iso_ds13_still = 0, n_iso_ds13_mov = 0;
		uint32 n_iso_sd13_still = 0, n_iso_sd13_mov = 0;
		uint32 n_iso3_still = 0, n_iso3_mov = 0;
		uint32 n_iso12_still = 0, n_iso12_mov = 0;
		uint32 n_gen_stat = 0, n_gen34 = 0, n_gen12 = 0, n_rem = 0;
		uint32 batch_pos_pts = 0;
		bool any_inactive_simd = false;

		// PlayForge v7-30: Zero-extra-TLS double-ended partition for iso_dd4_still & iso_dd4_mov
		// (front [0..n_z) = zero-lambda non-neg-bias -> pure 100%-deferred batches; back [b_nz..cMaxSimdCount) = active non-zero!)
		auto push_iso_bucket = [&](uint16 inK, uint8 inPairType, uint8 inNp, bool inStill, bool inZeroDefer)
		{
			k_kind[inK] = 1u;
			if (inPairType == 0u)
			{
				if (inNp == 4u)
				{
					if (inStill)
					{
						if (inZeroDefer) iso_dd4_still[n_iso_dd4_still_z++] = inK;
						else iso_dd4_still[--b_iso_dd4_still_nz] = inK;
					}
					else
					{
						if (inZeroDefer) iso_dd4_mov[n_iso_dd4_mov_z++] = inK;
						else iso_dd4_mov[--b_iso_dd4_mov_nz] = inK;
					}
				}
				else if (inNp == 3u)
				{
					if (inStill) iso3_still[n_iso3_still++] = inK;
					else iso3_mov[n_iso3_mov++] = inK;
				}
				else
				{
					if (inStill) iso12_still[n_iso12_still++] = inK;
					else iso12_mov[n_iso12_mov++] = inK;
				}
			}
			else if (inPairType == 1u)
			{
				if (inNp == 4u)
				{
					if (inStill) iso_ds4_still[n_iso_ds4_still++] = inK;
					else iso_ds4_mov[n_iso_ds4_mov++] = inK;
				}
				else
				{
					if (inStill) iso_ds13_still[n_iso_ds13_still++] = inK;
					else iso_ds13_mov[n_iso_ds13_mov++] = inK;
				}
			}
			else
			{
				if (inNp == 4u)
				{
					if (inStill) iso_sd4_still[n_iso_sd4_still++] = inK;
					else iso_sd4_mov[n_iso_sd4_mov++] = inK;
				}
				else
				{
					if (inStill) iso_sd13_still[n_iso_sd13_still++] = inK;
					else iso_sd13_mov[n_iso_sd13_mov++] = inK;
				}
			}
		};

		for (uint32 k = 0; k < count; ++k)
		{
			k_kind[k] = 0u;
			const uint32 cidx = inConstraintIdxBegin[k];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			if (do_prefetch && k + 6u < count)
			{
				const uint32 pf_idx = inConstraintIdxBegin[k + 6u];
				if (IsCompactConstraint(pf_idx))
					PlayForgePrefetch(&mCompactIso[pf_idx]);
				else
					PlayForgePrefetch(&GetFullConstraint(pf_idx));
			}
			if (IsCompactConstraint(cidx))
			{
				const CompactIsoContact &cc = mCompactIso[cidx];
				const uint8 np_c = cc.mNumPoints;
				const bool is_still = cc.IsPoseStatic();
				const bool is_zdef = cc.IsZeroLambda() && cc.IsNonNegBias();
				k_np[k] = np_c;
				batch_pos_pts += np_c;
				k_has_f[k] = 1u;
				k_still[k] = is_still ? 1u : 0u;
				k_zero_defer[k] = is_zdef ? 1u : 0u;
				// PlayForge v7-25 / v7-29 / v7-30: Zero-Body*-dereference Pass 1 on CompactIsoContact when (DummyCallback || !mAnyStepOverride) + skip_pos + no DOF lock!
				constexpr bool cIsDummyCb = std::is_same_v<MotionPropertiesCallback, DummyCalculateSolverSteps>;
				if ((cIsDummyCb || !mAnyStepOverride) && mSkipPosPack && !mAnyTransDofLock && allow_iso)
				{
					const uint8 pair_type = cc.GetPackedPairType();
					uint32 b1_idx = cc.GetPackedActIdx1();
					uint32 b2_idx = cc.GetPackedActIdx2();
					if ((pair_type == 0u || pair_type == 1u) && b1_idx == Body::cInactiveIndex)
					{
						b1_idx = cc.mBody1->GetIndexInActiveBodiesInternal();
						if (b1_idx == Body::cInactiveIndex)
						{
							any_inactive_simd = true;
							rem_k[n_rem++] = uint16(k);
							k_body1[k] = cc.mBody1;
							k_body2[k] = cc.mBody2;
							k_pair_type[k] = pair_type;
							k_b1[k] = b1_idx;
							k_b2[k] = b2_idx;
							continue;
						}
					}
					if ((pair_type == 0u || pair_type == 2u) && b2_idx == Body::cInactiveIndex)
					{
						b2_idx = cc.mBody2->GetIndexInActiveBodiesInternal();
						if (b2_idx == Body::cInactiveIndex)
						{
							any_inactive_simd = true;
							rem_k[n_rem++] = uint16(k);
							k_body1[k] = cc.mBody1;
							k_body2[k] = cc.mBody2;
							k_pair_type[k] = pair_type;
							k_b1[k] = b1_idx;
							k_b2[k] = b2_idx;
							continue;
						}
					}
					k_body1[k] = cc.mBody1;
					k_body2[k] = cc.mBody2;
					k_pair_type[k] = pair_type;
					k_b1[k] = b1_idx;
					k_b2[k] = b2_idx;
					push_iso_bucket(uint16(k), pair_type, np_c, is_still, is_zdef);
					continue;
				}

				Body *b1 = cc.mBody1;
				Body *b2 = cc.mBody2;
				k_body1[k] = b1;
				k_body2[k] = b2;
				const EMotionType mt1 = cc.GetEffectiveMotionType1();
				const EMotionType mt2 = cc.GetEffectiveMotionType2();
				MotionProperties *mp1 = (mt1 != EMotionType::Static) ? b1->GetMotionPropertiesUnchecked() : nullptr;
				MotionProperties *mp2 = (mt2 != EMotionType::Static) ? b2->GetMotionPropertiesUnchecked() : nullptr;
				k_mp1[k] = mp1;
				k_mp2[k] = mp2;
				const uint8 pair_type = (mt1 == EMotionType::Dynamic) ? ((mt2 == EMotionType::Dynamic) ? 0u : 1u) : 2u;
				k_pair_type[k] = pair_type;
				bool simd_ok = true;
				if ((mp1 != nullptr && (uint8(mp1->GetAllowedDOFs()) & 0x07u) != 0x07u)
					|| (mp2 != nullptr && (uint8(mp2->GetAllowedDOFs()) & 0x07u) != 0x07u))
					simd_ok = false;
				const uint32 b1_idx = (mt1 != EMotionType::Static) ? b1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
				const uint32 b2_idx = (mt2 != EMotionType::Static) ? b2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
				k_b1[k] = b1_idx;
				k_b2[k] = b2_idx;
				if ((mt1 != EMotionType::Static && b1_idx == Body::cInactiveIndex)
					|| (mt2 != EMotionType::Static && b2_idx == Body::cInactiveIndex))
				{
					simd_ok = false;
					any_inactive_simd = true;
				}
				if (!simd_ok)
				{
					rem_k[n_rem++] = uint16(k);
				}
				else if (allow_iso)
				{
					push_iso_bucket(uint16(k), pair_type, np_c, is_still, is_zdef);
				}
				else
				{
					k_kind[k] = 2u;
					if (mt2 == EMotionType::Static) gen_stat[n_gen_stat++] = uint16(k);
					else if (np_c >= 3u) gen34[n_gen34++] = uint16(k);
					else gen12[n_gen12++] = uint16(k);
				}
				continue;
			}
#else
			if (do_prefetch && k + 6u < count)
				PlayForgePrefetch(&GetFullConstraint(inConstraintIdxBegin[k + 6u]));
#endif
			const ContactConstraint &src = GetFullConstraint(cidx);
			const uint32 np = uint32(src.mContactPoints.size());
			k_np[k] = uint8(np);
			batch_pos_pts += np;

			Body *b1 = src.mBody1;
			Body *b2 = src.mBody2;
			k_body1[k] = b1;
			k_body2[k] = b2;
			const bool is_still = (b1->IsStatic() || b1->IsPoseStaticStep()) && (b2->IsStatic() || b2->IsPoseStaticStep());
			k_still[k] = is_still ? 1u : 0u;
			k_zero_defer[k] = 0u;
			const EMotionType mt1 = src.GetEffectiveMotionType1();
			const EMotionType mt2 = src.GetEffectiveMotionType2();
			MotionProperties *mp1 = (mt1 != EMotionType::Static) ? b1->GetMotionPropertiesUnchecked() : nullptr;
			MotionProperties *mp2 = (mt2 != EMotionType::Static) ? b2->GetMotionPropertiesUnchecked() : nullptr;
			k_mp1[k] = mp1;
			k_mp2[k] = mp2;
			uint8 pair_type = 0;
			if (mt1 == EMotionType::Dynamic)
				pair_type = (mt2 == EMotionType::Dynamic) ? 0 : ((mt2 == EMotionType::Static) ? 1 : 3);
			else
				pair_type = (mt1 == EMotionType::Static) ? 2 : 4;
			k_pair_type[k] = pair_type;
			k_has_f[k] = (src.mCombinedFriction > 0.0f && (src.mInvMass1 + src.mInvMass2) > 0.0f) ? 1u : 0u;

			bool simd_ok = (mt1 != EMotionType::Kinematic && mt2 != EMotionType::Kinematic)
				&& ((src.mQuietStaticMask & 0x40u) == 0u);
			if (simd_ok && ((mp1 != nullptr && (uint8(mp1->GetAllowedDOFs()) & 0x07u) != 0x07u)
				|| (mp2 != nullptr && (uint8(mp2->GetAllowedDOFs()) & 0x07u) != 0x07u)))
				simd_ok = false;

			const uint32 b1_idx = (mt1 != EMotionType::Static) ? b1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
			const uint32 b2_idx = (mt2 != EMotionType::Static) ? b2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
			k_b1[k] = b1_idx;
			k_b2[k] = b2_idx;
			if ((mt1 != EMotionType::Static && b1_idx == Body::cInactiveIndex)
				|| (mt2 != EMotionType::Static && b2_idx == Body::cInactiveIndex))
			{
				simd_ok = false;
				any_inactive_simd = true;
			}
			// PlayForge v7-40: Adaptive FP16/FP32 guard — route large bodies (> 16m half-extent) to FP32 remainder when FP16 SIMD is active
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
			const bool fp16_simd_active = !mSimdUseFp32;
#elif defined(PLAYFORGE_AVX2_FP16_SOLVER)
			constexpr bool fp16_simd_active = true;
#else
			constexpr bool fp16_simd_active = false;
#endif
			if (simd_ok && fp16_simd_active
				&& ((b1_idx != Body::cInactiveIndex && sb_all_ws[b1_idx].mNeedFp32 != 0u)
					|| (b2_idx != Body::cInactiveIndex && sb_all_ws[b2_idx].mNeedFp32 != 0u)))
			{
				simd_ok = false;
			}

			if (!simd_ok)
			{
				rem_k[n_rem++] = uint16(k);
			}
			else
			{
				const bool ok_iso1 = (mt1 == EMotionType::Static) || (src.mInvInertiaScale1 == 1.0f && sb_all_ws[b1_idx].mIsoInvI > 0.0f);
				const bool ok_iso2 = (mt2 == EMotionType::Static) || (src.mInvInertiaScale2 == 1.0f && sb_all_ws[b2_idx].mIsoInvI > 0.0f);
				if (allow_iso && ok_iso1 && ok_iso2)
				{
					push_iso_bucket(uint16(k), pair_type, uint8(np), is_still, false);
				}
				else
				{
					k_kind[k] = 2u;
					if (mt2 == EMotionType::Static) gen_stat[n_gen_stat++] = uint16(k);
					else if (np >= 3) gen34[n_gen34++] = uint16(k);
					else gen12[n_gen12++] = uint16(k);
				}
			}
		}

		// Form body-disjoint SIMD groups (either direct bucketing when already disjoint, or O(count) greedy coloring)
		auto &iso_groups = tls.iso_groups;
		uint8 *iso_group_max_np = tls.iso_group_max_np;
		uint32 n_iso_groups = 0;
		uint32 iso_pts_needed = 0;

		auto &gen_groups = tls.gen_groups;
		uint8 *gen_group_max_np = tls.gen_group_max_np;
		uint32 n_gen_groups = 0;
		uint32 gen_pts_needed = 0;
		uint32 simd_covered = 0;

		if (inIsBodyDisjoint)
		{
			auto emit_groups = [&](const uint16 *arr, uint32 n, uint32 &consumed, uint16 groups[][cSimdW], uint8 group_np[], uint32 &n_groups, uint32 &pts_needed)
			{
				consumed = 0;
				while (consumed + cSimdW <= n)
				{
					uint8 max_np = 1;
					for (uint32 lane = 0; lane < cSimdW; ++lane)
					{
						const uint16 k = arr[consumed + lane];
						groups[n_groups][lane] = k;
						if (k_np[k] > max_np) max_np = k_np[k];
					}
					group_np[n_groups] = max_np;
					pts_needed += max_np;
					++n_groups;
					consumed += cSimdW;
					simd_covered += cSimdW;
				}
			};

			// PlayForge v7-30: Pack pose-static (still) contacts strictly into pure 8-wide batches FIRST (with zero-defer separated in-place
			// from non-zero!) so ~95% of resting horizontal side contacts form 100%-deferred batches (0B point copy/transpose/solve!).
			const uint16 *iso_dd4_still_nz = iso_dd4_still + b_iso_dd4_still_nz;
			const uint32 n_iso_dd4_still_nz = cMaxSimdCount - b_iso_dd4_still_nz;
			const uint16 *iso_dd4_mov_nz = iso_dd4_mov + b_iso_dd4_mov_nz;
			const uint32 n_iso_dd4_mov_nz = cMaxSimdCount - b_iso_dd4_mov_nz;

			uint32 c_iso_ds4_s = 0, c_iso_sd4_s = 0, c_iso_dd4_sz = 0, c_iso_dd4_snz = 0, c_iso_ds13_s = 0, c_iso_sd13_s = 0, c_iso3_s = 0, c_iso12_s = 0;
			uint32 c_iso_ds4_m = 0, c_iso_sd4_m = 0, c_iso_dd4_mz = 0, c_iso_dd4_mnz = 0, c_iso_ds13_m = 0, c_iso_sd13_m = 0, c_iso3_m = 0, c_iso12_m = 0;
			uint32 c_gen_stat = 0, c_gen34 = 0, c_gen12 = 0;

			emit_groups(iso_ds4_still,    n_iso_ds4_still,    c_iso_ds4_s,   iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_sd4_still,    n_iso_sd4_still,    c_iso_sd4_s,   iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_dd4_still,    n_iso_dd4_still_z,  c_iso_dd4_sz,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_dd4_still_nz, n_iso_dd4_still_nz, c_iso_dd4_snz, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_ds13_still,   n_iso_ds13_still,   c_iso_ds13_s,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_sd13_still,   n_iso_sd13_still,   c_iso_sd13_s,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso3_still,       n_iso3_still,       c_iso3_s,      iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso12_still,      n_iso12_still,      c_iso12_s,     iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);

			emit_groups(iso_ds4_mov,    n_iso_ds4_mov,    c_iso_ds4_m,   iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_sd4_mov,    n_iso_sd4_mov,    c_iso_sd4_m,   iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_dd4_mov,    n_iso_dd4_mov_z,  c_iso_dd4_mz,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_dd4_mov_nz, n_iso_dd4_mov_nz, c_iso_dd4_mnz, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_ds13_mov,   n_iso_ds13_mov,   c_iso_ds13_m,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso_sd13_mov,   n_iso_sd13_mov,   c_iso_sd13_m,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso3_mov,       n_iso3_mov,       c_iso3_m,      iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
			emit_groups(iso12_mov,      n_iso12_mov,      c_iso12_m,     iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);

			// Combine still leftovers first, then moving leftovers
			uint16 iso_left_still[8u * cSimdW];
			uint32 n_iso_left_still = 0;
			for (uint32 i = c_iso_ds4_s;   i < n_iso_ds4_still;    ++i) iso_left_still[n_iso_left_still++] = iso_ds4_still[i];
			for (uint32 i = c_iso_sd4_s;   i < n_iso_sd4_still;    ++i) iso_left_still[n_iso_left_still++] = iso_sd4_still[i];
			for (uint32 i = c_iso_dd4_sz;  i < n_iso_dd4_still_z;  ++i) iso_left_still[n_iso_left_still++] = iso_dd4_still[i];
			for (uint32 i = c_iso_dd4_snz; i < n_iso_dd4_still_nz; ++i) iso_left_still[n_iso_left_still++] = iso_dd4_still_nz[i];
			for (uint32 i = c_iso_ds13_s;  i < n_iso_ds13_still;   ++i) iso_left_still[n_iso_left_still++] = iso_ds13_still[i];
			for (uint32 i = c_iso_sd13_s;  i < n_iso_sd13_still;   ++i) iso_left_still[n_iso_left_still++] = iso_sd13_still[i];
			for (uint32 i = c_iso3_s;      i < n_iso3_still;       ++i) iso_left_still[n_iso_left_still++] = iso3_still[i];
			for (uint32 i = c_iso12_s;     i < n_iso12_still;      ++i) iso_left_still[n_iso_left_still++] = iso12_still[i];
			uint32 c_iso_left_still = 0;
			emit_groups(iso_left_still, n_iso_left_still, c_iso_left_still, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);

			uint16 iso_left[9u * cSimdW];
			uint32 n_iso_left = 0;
			for (uint32 i = c_iso_ds4_m;   i < n_iso_ds4_mov;    ++i) iso_left[n_iso_left++] = iso_ds4_mov[i];
			for (uint32 i = c_iso_sd4_m;   i < n_iso_sd4_mov;    ++i) iso_left[n_iso_left++] = iso_sd4_mov[i];
			for (uint32 i = c_iso_dd4_mz;  i < n_iso_dd4_mov_z;  ++i) iso_left[n_iso_left++] = iso_dd4_mov[i];
			for (uint32 i = c_iso_dd4_mnz; i < n_iso_dd4_mov_nz; ++i) iso_left[n_iso_left++] = iso_dd4_mov_nz[i];
			for (uint32 i = c_iso_ds13_m;  i < n_iso_ds13_mov;   ++i) iso_left[n_iso_left++] = iso_ds13_mov[i];
			for (uint32 i = c_iso_sd13_m;  i < n_iso_sd13_mov;   ++i) iso_left[n_iso_left++] = iso_sd13_mov[i];
			for (uint32 i = c_iso3_m;      i < n_iso3_mov;       ++i) iso_left[n_iso_left++] = iso3_mov[i];
			for (uint32 i = c_iso12_m;     i < n_iso12_mov;      ++i) iso_left[n_iso_left++] = iso12_mov[i];
			for (uint32 i = c_iso_left_still; i < n_iso_left_still; ++i) iso_left[n_iso_left++] = iso_left_still[i];
			uint32 c_iso_left = 0;
			emit_groups(iso_left, n_iso_left, c_iso_left, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);

			emit_groups(gen_stat, n_gen_stat, c_gen_stat, gen_groups, gen_group_max_np, n_gen_groups, gen_pts_needed);
			emit_groups(gen34, n_gen34, c_gen34, gen_groups, gen_group_max_np, n_gen_groups, gen_pts_needed);
			emit_groups(gen12, n_gen12, c_gen12, gen_groups, gen_group_max_np, n_gen_groups, gen_pts_needed);

			// Combine leftover gen_stat + gen34 + gen12 + remaining iso_left into gen groups if >= cSimdW
			uint16 gen_left[4u * cSimdW];
			uint32 n_gen_left = 0;
			for (uint32 i = c_gen_stat; i < n_gen_stat; ++i) gen_left[n_gen_left++] = gen_stat[i];
			for (uint32 i = c_gen34; i < n_gen34; ++i) gen_left[n_gen_left++] = gen34[i];
			for (uint32 i = c_gen12; i < n_gen12; ++i) gen_left[n_gen_left++] = gen12[i];
			for (uint32 i = c_iso_left; i < n_iso_left; ++i) gen_left[n_gen_left++] = iso_left[i];
			uint32 c_gen_left = 0;
			emit_groups(gen_left, n_gen_left, c_gen_left, gen_groups, gen_group_max_np, n_gen_groups, gen_pts_needed);

			for (uint32 i = c_gen_left; i < n_gen_left; ++i)
				rem_k[n_rem++] = gen_left[i];
		}
		else
		{
			// PlayForge v7-31: Exact O(count) Topological Wavefront SIMD Colorer for non-split small/medium islands.
			// Preserves 100% of MakeSpatialSortKey bottom-up Gauss-Seidel dependency order (shock propagation)
			// while guaranteeing every wave is strictly body-disjoint (zero O(cMaxOpen*16) conflict scans!).
			constexpr uint32 cMaxWaves = 256u;
			constexpr uint32 cHTMask = PlayForgeSimdWarmScratch::cWaveHTSize - 1u;
			uint32 *ht_key = tls.wave_ht_key;
			uint16 *ht_gen = tls.wave_ht_gen;
			uint16 *ht_val = tls.wave_ht_val;
			uint16 cur_gen = ++tls.wave_cur_gen;
			if (cur_gen == 0u)
			{
				memset(ht_gen, 0, sizeof(tls.wave_ht_gen));
				cur_gen = tls.wave_cur_gen = 1u;
			}
			auto ht_get = [&](uint32 body_idx) -> uint32
			{
				if (body_idx == Body::cInactiveIndex)
					return 0u;
				uint32 slot = (body_idx * 2654435761u) >> 20;
				for (uint32 probe = 0; probe < PlayForgeSimdWarmScratch::cWaveHTSize; ++probe)
				{
					slot &= cHTMask;
					if (ht_gen[slot] != cur_gen)
						return 0u;
					if (ht_key[slot] == body_idx)
						return ht_val[slot];
					++slot;
				}
				return 0u;
			};
			auto ht_set = [&](uint32 body_idx, uint16 val)
			{
				if (body_idx == Body::cInactiveIndex)
					return;
				uint32 slot = (body_idx * 2654435761u) >> 20;
				for (uint32 probe = 0; probe < PlayForgeSimdWarmScratch::cWaveHTSize; ++probe)
				{
					slot &= cHTMask;
					if (ht_gen[slot] != cur_gen || ht_key[slot] == body_idx)
					{
						ht_gen[slot] = cur_gen;
						ht_key[slot] = body_idx;
						ht_val[slot] = val;
						return;
					}
					++slot;
				}
			};

			uint16 *k_wave = tls.k_wave;
			uint16 *wave_order = tls.wave_order;
			uint16 wave_cnt[cMaxWaves];
			uint16 wave_off[cMaxWaves + 1u];
			uint32 max_wave = 0u;
			bool any_wave = false;
			uint32 wave_cnt_inited = 0u;

			for (uint32 k = 0; k < count; ++k)
			{
				if (k_kind[k] == 0u)
				{
					k_wave[k] = 0xFFFFu;
					continue;
				}
				const uint32 b1 = k_b1[k];
				const uint32 b2 = k_b2[k];
				const uint32 w1 = ht_get(b1);
				const uint32 w2 = ht_get(b2);
				const uint32 w = (w1 > w2) ? w1 : w2;
				if (w >= cMaxWaves)
				{
					k_wave[k] = 0xFFFFu;
					rem_k[n_rem++] = uint16(k);
					continue;
				}
				const uint16 next_w = uint16(w + 1u);
				ht_set(b1, next_w);
				ht_set(b2, next_w);
				k_wave[k] = uint16(w);
				while (wave_cnt_inited <= w)
					wave_cnt[wave_cnt_inited++] = 0u;
				wave_cnt[w]++;
				if (!any_wave || w > max_wave)
				{
					max_wave = w;
					any_wave = true;
				}
			}

			if (any_wave)
			{
				uint16 running = 0u;
				for (uint32 w = 0u; w <= max_wave; ++w)
				{
					wave_off[w] = running;
					running = uint16(running + wave_cnt[w]);
				}
				wave_off[max_wave + 1u] = running;

				uint16 wave_cur[cMaxWaves];
				memcpy(wave_cur, wave_off, (max_wave + 1u) * sizeof(uint16));
				for (uint32 k = 0; k < count; ++k)
				{
					const uint16 w = k_wave[k];
					if (w != 0xFFFFu)
						wave_order[wave_cur[w]++] = uint16(k);
				}

				auto emit_wave_full = [&](const uint16 *arr, uint32 n, uint32 &consumed, uint16 groups[][cSimdW], uint8 group_np[], uint32 &n_groups, uint32 &pts_needed)
				{
					consumed = 0u;
					while (consumed + cSimdW <= n && n_groups < cPlayForgeMaxSimdGroups)
					{
						uint8 max_np = 1u;
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = arr[consumed + lane];
							groups[n_groups][lane] = k;
							if (k_np[k] > max_np) max_np = k_np[k];
						}
						group_np[n_groups] = max_np;
						pts_needed += max_np;
						++n_groups;
						consumed += cSimdW;
						simd_covered += cSimdW;
					}
				};
				auto emit_wave_partial = [&](const uint16 *arr, uint32 start, uint32 n, uint16 groups[][cSimdW], uint8 group_np[], uint32 &n_groups, uint32 &pts_needed)
				{
					uint32 rem = n - start;
					if (rem == 0u)
						return;
					if (n_groups < cPlayForgeMaxSimdGroups)
					{
						uint8 max_np = 1u;
						for (uint32 lane = 0; lane < rem; ++lane)
						{
							const uint16 k = arr[start + lane];
							groups[n_groups][lane] = k;
							if (k_np[k] > max_np) max_np = k_np[k];
						}
						for (uint32 lane = rem; lane < cSimdW; ++lane)
							groups[n_groups][lane] = cSimdPadLane;
						group_np[n_groups] = max_np;
						pts_needed += max_np;
						++n_groups;
						if (rem >= cMinPartialLanes)
							simd_covered += rem;
					}
					else
					{
						for (uint32 i = start; i < n; ++i)
							rem_k[n_rem++] = arr[i];
					}
				};

				uint16 *w_ds4 = iso_ds4_still;
				uint16 *w_sd4 = iso_sd4_still;
				uint16 *w_dd4_sz = iso_dd4_still;
				uint16 *w_dd4_snz = iso_ds13_still;
				uint16 *w_dd4_mz = iso_dd4_mov;
				uint16 *w_dd4_mnz = iso_ds13_mov;
				uint16 *w_iso_oth = iso3_still;
				uint16 *w_iso_rem = tls.iso_leftover;
				uint16 *w_gen = gen_stat;

				// Topological carry buffer: pairs wave (w-1)'s leftover iso contacts with non-conflicting
				// wave (w) leftover iso contacts before flushing wave (w-1) ahead of wave (w)'s full batches.
				// Preserves 100% strict topological dependency order while halving partial SIMD batches!
				uint16 carry_k[cSimdW];
				uint32 carry_bodies[2u * cSimdW];
				uint32 carry_n = 0u;
				uint32 carry_nb = 0u;
				auto flush_carry = [&]()
				{
					if (carry_n == 0u)
						return;
					emit_wave_partial(carry_k, 0u, carry_n, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					carry_n = 0u;
					carry_nb = 0u;
				};

				for (uint32 w = 0u; w <= max_wave; ++w)
				{
					const uint32 wb = wave_off[w];
					const uint32 we = wave_off[w + 1u];
					if (wb == we)
						continue;

					uint32 nw_ds4 = 0u, nw_sd4 = 0u, nw_dd4_sz = 0u, nw_dd4_snz = 0u, nw_dd4_mz = 0u, nw_dd4_mnz = 0u, nw_iso_oth = 0u, nw_gen = 0u;
					for (uint32 idx = wb; idx < we; ++idx)
					{
						const uint16 k = wave_order[idx];
						if (k_kind[k] == 1u)
						{
							const uint8 pt = k_pair_type[k];
							const uint8 np = k_np[k];
							if (pt == 0u && np == 4u)
							{
								if (k_still[k] != 0u)
								{
									if (k_zero_defer[k] != 0u) w_dd4_sz[nw_dd4_sz++] = k;
									else w_dd4_snz[nw_dd4_snz++] = k;
								}
								else
								{
									if (k_zero_defer[k] != 0u) w_dd4_mz[nw_dd4_mz++] = k;
									else w_dd4_mnz[nw_dd4_mnz++] = k;
								}
							}
							else if (pt == 1u && np == 4u) w_ds4[nw_ds4++] = k;
							else if (pt == 2u && np == 4u) w_sd4[nw_sd4++] = k;
							else w_iso_oth[nw_iso_oth++] = k;
						}
						else
						{
							w_gen[nw_gen++] = k;
						}
					}

					// Build wave w's non-full tails first so we can pair non-conflicting tail contacts with carry(w-1)
					const uint32 f_ds4     = (nw_ds4     / cSimdW) * cSimdW;
					const uint32 f_sd4     = (nw_sd4     / cSimdW) * cSimdW;
					const uint32 f_dd4_sz  = (nw_dd4_sz  / cSimdW) * cSimdW;
					const uint32 f_dd4_snz = (nw_dd4_snz / cSimdW) * cSimdW;
					const uint32 f_dd4_mz  = (nw_dd4_mz  / cSimdW) * cSimdW;
					const uint32 f_dd4_mnz = (nw_dd4_mnz / cSimdW) * cSimdW;
					const uint32 f_iso_oth = (nw_iso_oth / cSimdW) * cSimdW;

					uint32 nw_iso_rem = 0u;
					for (uint32 i = f_ds4;     i < nw_ds4;     ++i) w_iso_rem[nw_iso_rem++] = w_ds4[i];
					for (uint32 i = f_sd4;     i < nw_sd4;     ++i) w_iso_rem[nw_iso_rem++] = w_sd4[i];
					for (uint32 i = f_dd4_sz;  i < nw_dd4_sz;  ++i) w_iso_rem[nw_iso_rem++] = w_dd4_sz[i];
					for (uint32 i = f_dd4_snz; i < nw_dd4_snz; ++i) w_iso_rem[nw_iso_rem++] = w_dd4_snz[i];
					for (uint32 i = f_dd4_mz;  i < nw_dd4_mz;  ++i) w_iso_rem[nw_iso_rem++] = w_dd4_mz[i];
					for (uint32 i = f_dd4_mnz; i < nw_dd4_mnz; ++i) w_iso_rem[nw_iso_rem++] = w_dd4_mnz[i];
					for (uint32 i = f_iso_oth; i < nw_iso_oth; ++i) w_iso_rem[nw_iso_rem++] = w_iso_oth[i];

					if (carry_n > 0u)
					{
						uint32 keep_rem = 0u;
						for (uint32 i = 0u; i < nw_iso_rem; ++i)
						{
							const uint16 k = w_iso_rem[i];
							if (carry_n < cSimdW)
							{
								const uint32 b1 = k_b1[k];
								const uint32 b2 = k_b2[k];
								bool conflict = false;
								for (uint32 j = 0u; j < carry_nb; ++j)
								{
									const uint32 cb = carry_bodies[j];
									if (cb == b1 || cb == b2)
									{
										conflict = true;
										break;
									}
								}
								if (!conflict)
								{
									carry_k[carry_n++] = k;
									if (b1 != Body::cInactiveIndex) carry_bodies[carry_nb++] = b1;
									if (b2 != Body::cInactiveIndex) carry_bodies[carry_nb++] = b2;
									continue;
								}
							}
							w_iso_rem[keep_rem++] = k;
						}
						nw_iso_rem = keep_rem;
						flush_carry();
					}

					uint32 c_ds4 = 0u, c_sd4 = 0u, c_dd4_sz = 0u, c_dd4_snz = 0u, c_dd4_mz = 0u, c_dd4_mnz = 0u, c_iso_oth = 0u;
					emit_wave_full(w_ds4,     f_ds4,     c_ds4,     iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					emit_wave_full(w_sd4,     f_sd4,     c_sd4,     iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					emit_wave_full(w_dd4_sz,  f_dd4_sz,  c_dd4_sz,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					emit_wave_full(w_dd4_snz, f_dd4_snz, c_dd4_snz, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					emit_wave_full(w_dd4_mz,  f_dd4_mz,  c_dd4_mz,  iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					emit_wave_full(w_dd4_mnz, f_dd4_mnz, c_dd4_mnz, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					emit_wave_full(w_iso_oth, f_iso_oth, c_iso_oth, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					for (uint32 i = c_ds4;     i < f_ds4;     ++i) w_iso_rem[nw_iso_rem++] = w_ds4[i];
					for (uint32 i = c_sd4;     i < f_sd4;     ++i) w_iso_rem[nw_iso_rem++] = w_sd4[i];
					for (uint32 i = c_dd4_sz;  i < f_dd4_sz;  ++i) w_iso_rem[nw_iso_rem++] = w_dd4_sz[i];
					for (uint32 i = c_dd4_snz; i < f_dd4_snz; ++i) w_iso_rem[nw_iso_rem++] = w_dd4_snz[i];
					for (uint32 i = c_dd4_mz;  i < f_dd4_mz;  ++i) w_iso_rem[nw_iso_rem++] = w_dd4_mz[i];
					for (uint32 i = c_dd4_mnz; i < f_dd4_mnz; ++i) w_iso_rem[nw_iso_rem++] = w_dd4_mnz[i];
					for (uint32 i = c_iso_oth; i < f_iso_oth; ++i) w_iso_rem[nw_iso_rem++] = w_iso_oth[i];

					uint32 c_iso_rem = 0u;
					emit_wave_full(w_iso_rem, nw_iso_rem, c_iso_rem, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
					const uint32 rem_left = nw_iso_rem - c_iso_rem;
					if (rem_left > 0u)
					{
						if (rem_left < cSimdW)
						{
							for (uint32 i = c_iso_rem; i < nw_iso_rem; ++i)
							{
								const uint16 k = w_iso_rem[i];
								carry_k[carry_n++] = k;
								const uint32 b1 = k_b1[k];
								const uint32 b2 = k_b2[k];
								if (b1 != Body::cInactiveIndex) carry_bodies[carry_nb++] = b1;
								if (b2 != Body::cInactiveIndex) carry_bodies[carry_nb++] = b2;
							}
						}
						else
						{
							emit_wave_partial(w_iso_rem, c_iso_rem, nw_iso_rem, iso_groups, iso_group_max_np, n_iso_groups, iso_pts_needed);
						}
					}

					if (nw_gen > 0u)
					{
						uint32 c_gen = 0u;
						emit_wave_full(w_gen, nw_gen, c_gen, gen_groups, gen_group_max_np, n_gen_groups, gen_pts_needed);
						emit_wave_partial(w_gen, c_gen, nw_gen, gen_groups, gen_group_max_np, n_gen_groups, gen_pts_needed);
					}
				}
				flush_carry();
			}
		}

		// On non-split islands, only commit to SIMD if coloring achieved meaningful coverage (>= 50% of contacts)
		const bool simd_worthwhile = inIsBodyDisjoint ? (n_iso_groups + n_gen_groups > 0)
			: (n_iso_groups + n_gen_groups > 0 && simd_covered * 2u >= count);

		if (!any_inactive_simd && simd_worthwhile)
		{
			uint32 rem_vel_pts = 0;
			for (uint32 r = 0; r < n_rem; ++r)
				rem_vel_pts += uint32(k_np[rem_k[r]]);

			const bool skip_simd_pos = mSkipPosPack;
			const uint32 need_hdrs_batch = skip_simd_pos ? (1u + n_rem) : count;
			const uint32 need_pos_pts_batch = skip_simd_pos ? rem_vel_pts : batch_pos_pts;
			const uint32 hdr_base = mSolverHeaderCount.fetch_add(need_hdrs_batch + 1u, memory_order_relaxed);
			const uint32 pos_base = need_pos_pts_batch > 0 ? mSolverPosPointCount.fetch_add(need_pos_pts_batch + 2u, memory_order_relaxed) : 0u;
			const uint32 desc_idx = mSimdDescCount.fetch_add(1u, memory_order_relaxed);
			const uint32 iso_b_base = n_iso_groups > 0 ? mSimdIsoBatchCount.fetch_add(n_iso_groups, memory_order_relaxed) : 0u;
			const uint32 iso_p_base = iso_pts_needed > 0 ? mSimdIsoPointCount.fetch_add(iso_pts_needed, memory_order_relaxed) : 0u;
			const uint32 gen_b_base = n_gen_groups > 0 ? mSimdGenBatchCount.fetch_add(n_gen_groups, memory_order_relaxed) : 0u;
			const uint32 gen_p_base = gen_pts_needed > 0 ? mSimdGenPointCount.fetch_add(gen_pts_needed, memory_order_relaxed) : 0u;
			const uint32 rem_base = n_rem > 0 ? mSimdRemCount.fetch_add(n_rem, memory_order_relaxed) : 0u;
			const uint32 rem_vel_base = rem_vel_pts > 0 ? mSolverPointCount.fetch_add(rem_vel_pts + 2u, memory_order_relaxed) : 0u;

			if (hdr_base + need_hdrs_batch <= mSolverHeaderCap
				&& (need_pos_pts_batch == 0 || pos_base + need_pos_pts_batch <= mSolverPosPointCap)
				&& desc_idx < mSimdDescCap
				&& (n_iso_groups == 0 || (iso_b_base + n_iso_groups <= mSimdIsoBatchCap && iso_p_base + iso_pts_needed <= mSimdIsoPointCap))
				&& (n_gen_groups == 0 || (gen_b_base + n_gen_groups <= mSimdGenBatchCap && gen_p_base + gen_pts_needed <= mSimdGenPointCap))
				&& (n_rem == 0 || (rem_base + n_rem <= mSimdRemCap && rem_vel_base + rem_vel_pts <= mSolverPointCap)))
			{
				SolverVelHeader *hdr_out = mSolverHeaders.data() + hdr_base;
				SolverPosHeader *pos_hdr_out = mSolverPosHeaders.data() + hdr_base;
				SolverPosPoint *pos_out = need_pos_pts_batch > 0 ? (mSolverPosPoints.data() + pos_base) : nullptr;
				uint32 *orig_idx = tls.orig_idx;
				uint32 pos_cur = pos_base;

				// 1. Populate SolverVelHeader / SolverPosHeader
				// PlayForge v7-21 / v7-29: When skip_simd_pos is true, SIMD-covered contacts NEVER read SolverVelHeader or SolverPosHeader!
				// Skip all count * 112B dead header writes (only write slot 0 for cFlagHasSimdBatch + n_rem remainder slots).
				if (skip_simd_pos)
				{
					if constexpr (std::is_same_v<MotionPropertiesCallback, DummyCalculateSolverSteps>)
					{
						memcpy(orig_idx, inConstraintIdxBegin, count * sizeof(uint32));
					}
					else if (!mAnyStepOverride)
					{
						memcpy(orig_idx, inConstraintIdxBegin, count * sizeof(uint32));
						ioCallback.MergeRaw(0u, 0u, true, true);
					}
					else
					{
						for (uint32 k = 0; k < count; ++k)
						{
							orig_idx[k] = inConstraintIdxBegin[k];
							const uint8 pair_type = k_pair_type[k];
							if (pair_type == 0 || pair_type == 1 || pair_type == 3) ioCallback(k_mp1[k]);
							if (pair_type == 0 || pair_type == 2 || pair_type == 4) ioCallback(k_mp2[k]);
						}
					}
					hdr_out[0].mFlags = 0;
					pos_hdr_out[0].mBody1 = k_body1[0];
					pos_hdr_out[0].mBody2 = k_body2[0];
					inConstraintIdxBegin[0] = hdr_base | cPackedConstraintFlag;
				}
				else
				{
					for (uint32 k = 0; k < count; ++k)
					{
						orig_idx[k] = inConstraintIdxBegin[k];
						const uint8 pair_type = k_pair_type[k];
						const uint32 np = k_np[k];
						MotionProperties *mp1 = k_mp1[k];
						MotionProperties *mp2 = k_mp2[k];

						SolverVelHeader &hdr = hdr_out[k];
						SolverPosHeader &pos_hdr = pos_hdr_out[k];
						hdr.mBodyIdx1 = k_b1[k];
						hdr.mBodyIdx2 = k_b2[k];
						hdr.mFirstPoint = 0;
						hdr.mNumPoints = uint8(np);
						hdr.mMotionPairType = pair_type;
						hdr.mFlags = 0;

						pos_hdr.mBody1 = k_body1[k];
						pos_hdr.mBody2 = k_body2[k];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
						if (IsCompactConstraint(orig_idx[k]))
						{
							const CompactIsoContact &cc = mCompactIso[orig_idx[k]];
							hdr.mNormal = cc.mWorldSpaceNormal;
							hdr.mCombinedFriction = cc.mCombinedFriction;
							hdr.mInvMass1 = cc.mInvMass1;
							hdr.mInvMass2 = cc.mInvMass2;
							pos_hdr.mMP1 = mp1;
							pos_hdr.mMP2 = mp2;
							pos_hdr.mFirstPosPoint = pos_cur;
							pos_hdr.mSimdDescIdx = 0xFFFFFFFFu;
							pos_hdr.mInvInertiaScale1 = 1.0f;
							pos_hdr.mInvInertiaScale2 = 1.0f;

							SolverPosPoint *pp_base = pos_out + (pos_cur - pos_base);
							for (uint32 i = 0; i < np; ++i)
							{
								const CachedContactPoint *cp = cc.mCachedPtsBase + i;
								pp_base[i].mCachedPoint = const_cast<CachedContactPoint *>(cp);
								pp_base[i].mLocalPos1 = cp->mPosition1;
								pp_base[i].mLocalPos2 = cp->mPosition2;
							}
						}
						else
#endif
						{
							const ContactConstraint &src = GetFullConstraint(orig_idx[k]);
							hdr.mNormal = src.mWorldSpaceNormal;
							hdr.mCombinedFriction = src.mCombinedFriction;
							hdr.mInvMass1 = src.mInvMass1;
							hdr.mInvMass2 = src.mInvMass2;
							pos_hdr.mMP1 = mp1;
							pos_hdr.mMP2 = mp2;
							pos_hdr.mFirstPosPoint = pos_cur;
							pos_hdr.mSimdDescIdx = 0xFFFFFFFFu;
							pos_hdr.mInvInertiaScale1 = src.mInvInertiaScale1;
							pos_hdr.mInvInertiaScale2 = src.mInvInertiaScale2;

							SolverPosPoint *pp_base = pos_out + (pos_cur - pos_base);
							for (uint32 i = 0; i < np; ++i)
							{
								const CachedContactPoint *cp = src.mContactPoints[i].mContactPoint;
								pp_base[i].mCachedPoint = const_cast<CachedContactPoint *>(cp);
								pp_base[i].mLocalPos1 = cp->mPosition1;
								pp_base[i].mLocalPos2 = cp->mPosition2;
							}
						}
						pos_cur += np;
						inConstraintIdxBegin[k] = (hdr_base + k) | cPackedConstraintFlag;

						if (pair_type == 0 || pair_type == 1 || pair_type == 3) ioCallback(mp1);
						if (pair_type == 0 || pair_type == 2 || pair_type == 4) ioCallback(mp2);
					}
				}

				const uint32 dummy_static_idx = mSolverBodyCount;
				SolverBodyVel *sb_mut = mSolverBodies.data();
				static_assert(offsetof(ContactConstraint, mCombinedFriction) == offsetof(ContactConstraint, mWorldSpaceNormal) + 12,
					"PlayForgePackIsoNormalsMuTangents assumes mCombinedFriction immediately follows mWorldSpaceNormal");

				// 2. Pack & warm-start SIMD isotropic batches
				const bool use_vec_pack = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 8) != 0;
				uint32 iso_p_cur = iso_p_base;
				const bool prefetch_geom_far = do_prefetch && (mNumConstraints.load(memory_order_relaxed) >= 8192u);
				for (uint32 g = 0; g < n_iso_groups; ++g)
				{
					if (do_prefetch)
					{
						if (prefetch_geom_far && g + 2u < n_iso_groups)
						{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
							if (mFullSlot != nullptr)
							{
								for (uint32 lane = 0; lane < cSimdW; ++lane)
								{
									const uint16 nk = iso_groups[g + 2u][lane];
									if (nk != cSimdPadLane && k_zero_defer[nk] == 0u)
									{
										const uint32 nidx = orig_idx[nk];
										const uint32 nslot = mFullSlot[nidx];
										if ((nslot & cCompactIsoGeomRefBit) != 0u)
										{
											const char *gbase = reinterpret_cast<const char *>(GetCompactGeomPtrBySlot(nslot));
											PlayForgePrefetch(gbase);
											PlayForgePrefetch(gbase + 64);
											PlayForgePrefetch(gbase + 128);
											PlayForgePrefetch(gbase + 192);
										}
									}
								}
							}
#endif
						}
						if (g + 1u < n_iso_groups)
						{
							for (uint32 lane = 0; lane < cSimdW; ++lane)
							{
								const uint16 nk = iso_groups[g + 1u][lane];
								if (nk != cSimdPadLane)
								{
									const uint32 nidx = orig_idx[nk];
									const uint32 nb1 = k_b1[nk];
									const uint32 nb2 = k_b2[nk];
									if (nb1 != Body::cInactiveIndex) PlayForgePrefetch(&sb_mut[nb1]);
									if (nb2 != Body::cInactiveIndex) PlayForgePrefetch(&sb_mut[nb2]);
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
									const uint32 nslot = (mFullSlot != nullptr) ? mFullSlot[nidx] : 0u;
									if ((nslot & cCompactIsoGeomRefBit) != 0u)
									{
										const char *pf = reinterpret_cast<const char *>(&mCompactIso[nidx]);
										PlayForgePrefetch(pf);
										if (k_zero_defer[nk] == 0u)
											PlayForgePrefetch(pf + 64);
									}
									else
#endif
									{
										const char *pf = reinterpret_cast<const char *>(&GetFullConstraint(nidx));
										PlayForgePrefetch(pf);
										PlayForgePrefetch(pf + 256);
										PlayForgePrefetch(pf + 512);
									}
								}
							}
						}
					}
					PlayForgeSimdBatchIso &batch = mSimdIsoBatches[iso_b_base + g];
					// PlayForge v7-46: Mark dynamic bodies participating in this SIMD iso contact batch (L1-hot from prefetch above)
					for (uint32 lane = 0; lane < cSimdW; ++lane)
					{
						const uint16 kk = iso_groups[g][lane];
						if (kk != cSimdPadLane)
						{
							const uint8 pt = k_pair_type[kk];
							if (pt == 0u || pt == 1u || pt == 3u) sb_mut[k_b1[kk]].mHasContact = 1u;
							if (pt == 0u || pt == 2u || pt == 4u) sb_mut[k_b2[kk]].mHasContact = 1u;
						}
					}
					const uint32 max_np = iso_group_max_np[g];
					batch.numPoints = uint8(max_np);
					batch.firstPoint = iso_p_cur;
					batch.dynMask1 = 0;
					batch.dynMask2 = 0;
					batch.hasFriction = 0;
					batch.allZeroBias = 0;
					batch.allPoseStatic = 0;
					batch.allNoActiveBias = 0;

					PlayForgeSimdPointIso *bpts = mSimdIsoPoints.data() + iso_p_cur;
					bool all_full_dyndyn = false;
					bool all_full_dynstat = false;
					bool all_full_statdyn = false;
					bool all_lanes_still = true;
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
					bool all_compact_same_pt = use_vec_pack && (mFullSlot != nullptr) && (max_np >= 1u && max_np <= 4u);
					bool all_zero_defer = all_compact_same_pt;
					uint8 compact_pt = 0xFFu;
#endif
					if (use_vec_pack)
					{
						// PlayForge v7-2 / v7-22 / v7-30: Check Pass-1 cached metadata (zero mConstraints reads) for full DynDyn, DynStat, or StatDyn SIMD fast-pack
						bool ok_dd = true, ok_ds = true;
#if defined(__AVX2__) || defined(PLAYFORGE_SIMD_SOLVER_FP32)
						bool ok_sd = true;
#endif
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
							if (k == cSimdPadLane)
							{
								ok_dd = false;
								ok_ds = false;
#if defined(__AVX2__) || defined(PLAYFORGE_SIMD_SOLVER_FP32)
								ok_sd = false;
#endif
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
								all_compact_same_pt = false;
								all_zero_defer = false;
#endif
								all_lanes_still = false;
								break;
							}
							if (k_still[k] == 0u)
								all_lanes_still = false;
							const uint8 pt = k_pair_type[k];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
							if (k_zero_defer[k] == 0u)
								all_zero_defer = false;
							if (all_compact_same_pt)
							{
								if (!IsCompactConstraint(orig_idx[k]))
									all_compact_same_pt = false;
								else if (lane == 0u)
									compact_pt = pt;
								else if (pt != compact_pt)
									all_compact_same_pt = false;
							}
#endif
							if (k_np[k] != max_np || k_has_f[k] == 0u)
							{
								ok_dd = false;
								ok_ds = false;
#if defined(__AVX2__) || defined(PLAYFORGE_SIMD_SOLVER_FP32)
								ok_sd = false;
#endif
							}
							if (pt != 0u) ok_dd = false;
							if (pt != 1u) ok_ds = false;
#if defined(__AVX2__) || defined(PLAYFORGE_SIMD_SOLVER_FP32)
							if (pt != 2u) ok_sd = false;
#endif
						}
						all_full_dyndyn = ok_dd;
						all_full_dynstat = ok_ds;
#if defined(__AVX2__) || defined(PLAYFORGE_SIMD_SOLVER_FP32)
						all_full_statdyn = ok_sd;
#endif
					}
					else
					{
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
							if (k == cSimdPadLane || k_still[k] == 0u) { all_lanes_still = false; break; }
						}
					}

#if defined(PLAYFORGE_SIMD_DUAL_FP32)
					if (mSimdUseFp32)
					{
						PlayForgeSimdPointIsoFp32 *bpts32 = mSimdIsoPointsFp32.data() + iso_p_cur;
						if (all_full_dyndyn || all_full_dynstat)
						{
							batch.allPoseStatic = all_lanes_still ? 1u : 0u;
							const ContactConstraint *srcs[cSimdW];
							uint32 bi1[cSimdW], bi2[cSimdW];
							for (uint32 lane = 0; lane < cSimdW; ++lane)
							{
								const uint16 k = iso_groups[g][lane];
								if (IsCompactConstraint(orig_idx[k]))
									MaterializeCompactIsoToFull(orig_idx[k]);
								const ContactConstraint &src = GetFullConstraint(orig_idx[k]);
								srcs[lane] = &src;
								bi1[lane] = k_b1[k];
								bi2[lane] = all_full_dyndyn ? k_b2[k] : dummy_static_idx;
								batch.bodyIdx1[lane] = bi1[lane];
								batch.bodyIdx2[lane] = bi2[lane];
								batch.cachedPtBase[lane] = static_cast<void *>(src.mContactPoints[0].mContactPoint);
								batch.laneNumPoints[lane] = uint8(max_np);
							}
							batch.dynMask1 = 0x0Fu;
							batch.dynMask2 = all_full_dyndyn ? 0x0Fu : 0u;
							batch.hasFriction = 1u;

							PlayForgePackIsoNormalsMuTangents4(
								&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
							PlayForgeStore4Floats(batch.invM1,
								srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1);
							PlayForgeStore4Floats(batch.invI1,
								sb_mut[bi1[0]].mIsoInvI * srcs[0]->mInvInertiaScale1, sb_mut[bi1[1]].mIsoInvI * srcs[1]->mInvInertiaScale1,
								sb_mut[bi1[2]].mIsoInvI * srcs[2]->mInvInertiaScale1, sb_mut[bi1[3]].mIsoInvI * srcs[3]->mInvInertiaScale1);
							if (all_full_dyndyn)
							{
								PlayForgeStore4Floats(batch.invM2,
									srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
								PlayForgeStore4Floats(batch.invI2,
									sb_mut[bi2[0]].mIsoInvI * srcs[0]->mInvInertiaScale2, sb_mut[bi2[1]].mIsoInvI * srcs[1]->mInvInertiaScale2,
									sb_mut[bi2[2]].mIsoInvI * srcs[2]->mInvInertiaScale2, sb_mut[bi2[3]].mIsoInvI * srcs[3]->mInvInertiaScale2);
							}
							else
							{
#if defined(__aarch64__)
								const float32x4_t vz = vdupq_n_f32(0.0f);
								vst1q_f32(batch.invM2, vz);
								vst1q_f32(batch.invI2, vz);
#else
								const __m128 vz = _mm_setzero_ps();
								_mm_storeu_ps(batch.invM2, vz);
								_mm_storeu_ps(batch.invI2, vz);
#endif
							}

							for (uint32 i = 0; i < max_np; ++i)
							{
								const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
								const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
								const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
								const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
								PlayForgeSimdPointIsoFp32 &pt = bpts32[i];

								PlayForgeStore4Floats(pt.effMassN, w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass, w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass);
								PlayForgeStore4Floats(pt.biasN, w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
								PlayForgeStore4Floats(pt.lambdaN, w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda, w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda);
								PlayForgeStore4Floats(pt.effMassF1, w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass, w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass);
								PlayForgeStore4Floats(pt.lambdaF1, w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda, w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda);
								PlayForgeStore4Floats(pt.effMassF2, w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass, w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass);
								PlayForgeStore4Floats(pt.lambdaF2, w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda, w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda);

								PlayForgePackIsoArms4(&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x, pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
								PlayForgePackIsoArms4(&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x, &w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x, pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
								PlayForgePackIsoArms4(&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x, &w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x, pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);

								if (all_full_dyndyn)
								{
									PlayForgePackIsoArms4(&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x, &w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x, pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
									PlayForgePackIsoArms4(&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x, &w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x, pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
									PlayForgePackIsoArms4(&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x, &w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x, pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
								}
							}
						}
						else
						{
							std::memset(bpts32, 0, sizeof(PlayForgeSimdPointIsoFp32) * max_np);
							for (uint32 lane = 0; lane < cSimdW; ++lane)
							{
								const uint16 k = iso_groups[g][lane];
								if (k == cSimdPadLane)
								{
									batch.cachedPtBase[lane] = nullptr;
									batch.laneNumPoints[lane] = 0;
									batch.bodyIdx1[lane] = dummy_static_idx;
									batch.bodyIdx2[lane] = dummy_static_idx;
									batch.invM1[lane] = 0.0f; batch.invM2[lane] = 0.0f;
									batch.invI1[lane] = 0.0f; batch.invI2[lane] = 0.0f;
									batch.mu[lane] = 0.0f;
									batch.nx[lane] = 0.0f; batch.ny[lane] = 0.0f; batch.nz[lane] = 0.0f;
									batch.t1x[lane] = 0.0f; batch.t1y[lane] = 0.0f; batch.t1z[lane] = 0.0f;
									batch.t2x[lane] = 0.0f; batch.t2y[lane] = 0.0f; batch.t2z[lane] = 0.0f;
									continue;
								}
								if (IsCompactConstraint(orig_idx[k]))
									MaterializeCompactIsoToFull(orig_idx[k]);
								const ContactConstraint &src = GetFullConstraint(orig_idx[k]);
								const uint32 np = k_np[k];
								batch.cachedPtBase[lane] = (np > 0) ? static_cast<void *>(src.mContactPoints[0].mContactPoint) : nullptr;
								batch.laneNumPoints[lane] = uint8(np);
								const uint8 pt_k = k_pair_type[k];
								const uint32 b1_k = k_b1[k], b2_k = k_b2[k];
								const bool dyn1 = (pt_k == 0 || pt_k == 1), dyn2 = (pt_k == 0 || pt_k == 2);
								batch.bodyIdx1[lane] = dyn1 ? b1_k : dummy_static_idx;
								batch.bodyIdx2[lane] = dyn2 ? b2_k : dummy_static_idx;
								if (dyn1) batch.dynMask1 |= uint8(1u << lane);
								if (dyn2) batch.dynMask2 |= uint8(1u << lane);
								batch.invM1[lane] = dyn1 ? src.mInvMass1 : 0.0f;
								batch.invM2[lane] = dyn2 ? src.mInvMass2 : 0.0f;
								batch.invI1[lane] = dyn1 ? (sb_mut[b1_k].mIsoInvI * src.mInvInertiaScale1) : 0.0f;
								batch.invI2[lane] = dyn2 ? (sb_mut[b2_k].mIsoInvI * src.mInvInertiaScale2) : 0.0f;
								batch.mu[lane] = src.mCombinedFriction;
								Vec3 t1, t2;
								src.GetTangents(t1, t2);
								batch.nx[lane] = src.mWorldSpaceNormal.x; batch.ny[lane] = src.mWorldSpaceNormal.y; batch.nz[lane] = src.mWorldSpaceNormal.z;
								batch.t1x[lane] = t1.GetX(); batch.t1y[lane] = t1.GetY(); batch.t1z[lane] = t1.GetZ();
								batch.t2x[lane] = t2.GetX(); batch.t2y[lane] = t2.GetY(); batch.t2z[lane] = t2.GetZ();

								for (uint32 i = 0; i < np; ++i)
								{
									const WorldContactPoint &wcp = src.mContactPoints[i];
									const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
									const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
									const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;
									PlayForgeSimdPointIsoFp32 &pt = bpts32[i];
									if (dyn1) { pt.r1xN_x[lane] = np_c.mR1PlusUxAxis.x; pt.r1xN_y[lane] = np_c.mR1PlusUxAxis.y; pt.r1xN_z[lane] = np_c.mR1PlusUxAxis.z; }
									if (dyn2) { pt.r2xN_x[lane] = np_c.mR2xAxis.x; pt.r2xN_y[lane] = np_c.mR2xAxis.y; pt.r2xN_z[lane] = np_c.mR2xAxis.z; }
									pt.effMassN[lane] = np_c.mEffectiveMass;
									pt.biasN[lane] = np_c.mSpringPart.GetBias(0.0f);
									pt.lambdaN[lane] = np_c.mTotalLambda;
									if (f1_c.IsActive() || f2_c.IsActive())
									{
										batch.hasFriction = 1;
										if (dyn1)
										{
											pt.r1xT1_x[lane] = f1_c.mR1PlusUxAxis.x; pt.r1xT1_y[lane] = f1_c.mR1PlusUxAxis.y; pt.r1xT1_z[lane] = f1_c.mR1PlusUxAxis.z;
											pt.r1xT2_x[lane] = f2_c.mR1PlusUxAxis.x; pt.r1xT2_y[lane] = f2_c.mR1PlusUxAxis.y; pt.r1xT2_z[lane] = f2_c.mR1PlusUxAxis.z;
										}
										if (dyn2)
										{
											pt.r2xT1_x[lane] = f1_c.mR2xAxis.x; pt.r2xT1_y[lane] = f1_c.mR2xAxis.y; pt.r2xT1_z[lane] = f1_c.mR2xAxis.z;
											pt.r2xT2_x[lane] = f2_c.mR2xAxis.x; pt.r2xT2_y[lane] = f2_c.mR2xAxis.y; pt.r2xT2_z[lane] = f2_c.mR2xAxis.z;
										}
										pt.effMassF1[lane] = f1_c.mEffectiveMass; pt.lambdaF1[lane] = f1_c.mTotalLambda;
										pt.effMassF2[lane] = f2_c.mEffectiveMass; pt.lambdaF2[lane] = f2_c.mTotalLambda;
									}
								}
							}
						}
						PlayForgeWarmStartSimdBatchIso(batch, bpts32, sb_mut, inWarmStartImpulseRatio);
						iso_p_cur += max_np;
						continue;
					}
#endif

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
					if (all_compact_same_pt)
					{
						const bool c_is_dd = (compact_pt == 0u);
						const bool c_is_sd = (compact_pt == 2u);
#if defined(__AVX2__)
						// PlayForge v7-30: Single unified header gather + invM/invI store (eliminates duplicate work when moving zero-defer batches fail AM-GM!)
						uint32 cidxs[8];
						const CompactIsoContact *csrcs[8];
						uint32 bi1[8], bi2[8];
						bool all_zero_l = true;
						for (uint32 lane = 0; lane < 8u; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
							const uint32 cidx = orig_idx[k];
							const CompactIsoContact &cc = mCompactIso[cidx];
							cidxs[lane] = cidx;
							csrcs[lane] = &cc;
							bi1[lane] = c_is_sd ? k_b2[k] : k_b1[k];
							bi2[lane] = c_is_dd ? k_b2[k] : dummy_static_idx;
							batch.bodyIdx1[lane] = bi1[lane];
							batch.bodyIdx2[lane] = bi2[lane];
							batch.laneNumPoints[lane] = cc.mNumPoints;
							if (!all_zero_defer && !cc.IsZeroLambda())
								all_zero_l = false;
						}
						batch.dynMask1 = 0xFFu;
						batch.dynMask2 = c_is_dd ? 0xFFu : 0u;
						batch.hasFriction = 1u;

						const __m256 invM1 = c_is_sd
							? _mm256_setr_ps(csrcs[0]->mInvMass2, csrcs[1]->mInvMass2, csrcs[2]->mInvMass2, csrcs[3]->mInvMass2, csrcs[4]->mInvMass2, csrcs[5]->mInvMass2, csrcs[6]->mInvMass2, csrcs[7]->mInvMass2)
							: _mm256_setr_ps(csrcs[0]->mInvMass1, csrcs[1]->mInvMass1, csrcs[2]->mInvMass1, csrcs[3]->mInvMass1, csrcs[4]->mInvMass1, csrcs[5]->mInvMass1, csrcs[6]->mInvMass1, csrcs[7]->mInvMass1);
						const __m256 invI1 = _mm256_setr_ps(
							sb_mut[bi1[0]].mIsoInvI, sb_mut[bi1[1]].mIsoInvI, sb_mut[bi1[2]].mIsoInvI, sb_mut[bi1[3]].mIsoInvI,
							sb_mut[bi1[4]].mIsoInvI, sb_mut[bi1[5]].mIsoInvI, sb_mut[bi1[6]].mIsoInvI, sb_mut[bi1[7]].mIsoInvI);
						_mm256_storeu_ps(batch.invM1, invM1);
						_mm256_storeu_ps(batch.invI1, invI1);

						__m256 invM2 = _mm256_setzero_ps();
						__m256 invI2 = _mm256_setzero_ps();
						if (c_is_dd)
						{
							invM2 = _mm256_setr_ps(csrcs[0]->mInvMass2, csrcs[1]->mInvMass2, csrcs[2]->mInvMass2, csrcs[3]->mInvMass2, csrcs[4]->mInvMass2, csrcs[5]->mInvMass2, csrcs[6]->mInvMass2, csrcs[7]->mInvMass2);
							invI2 = _mm256_setr_ps(
								sb_mut[bi2[0]].mIsoInvI, sb_mut[bi2[1]].mIsoInvI, sb_mut[bi2[2]].mIsoInvI, sb_mut[bi2[3]].mIsoInvI,
								sb_mut[bi2[4]].mIsoInvI, sb_mut[bi2[5]].mIsoInvI, sb_mut[bi2[6]].mIsoInvI, sb_mut[bi2[7]].mIsoInvI);
						}
						_mm256_storeu_ps(batch.invM2, invM2);
						_mm256_storeu_ps(batch.invI2, invI2);

						if (all_zero_defer)
						{
							// PlayForge v7-30: Lazy-deferred zero-lambda non-neg-bias batch (128B header write only!).
							// For moving zero-lambda batches (iso_dd4_zmov), check L2 AM-GM immediately while sb_mut is L1-hot!
							bool do_defer = all_lanes_still;
							if (!do_defer)
							{
								__m256 v1x, v1y, v1z, w1x, w1y, w1z;
								PlayForgeGather8Bodies(sb_mut, bi1, v1x, v1y, v1z, w1x, w1y, w1z);
								if (c_is_dd)
								{
									__m256 v2x, v2y, v2z, w2x, w2y, w2z;
									PlayForgeGather8Bodies(sb_mut, bi2, v2x, v2y, v2z, w2x, w2y, w2z);
									const __m256 invM_sum = _mm256_add_ps(invM1, invM2);
									const __m256 dvx = _mm256_sub_ps(v1x, v2x), dvy = _mm256_sub_ps(v1y, v2y), dvz = _mm256_sub_ps(v1z, v2z);
									const __m256 dv_sq = _mm256_fmadd_ps(dvx, dvx, _mm256_fmadd_ps(dvy, dvy, _mm256_mul_ps(dvz, dvz)));
									const __m256 w1_sq = _mm256_fmadd_ps(w1x, w1x, _mm256_fmadd_ps(w1y, w1y, _mm256_mul_ps(w1z, w1z)));
									const __m256 w2_sq = _mm256_fmadd_ps(w2x, w2x, _mm256_fmadd_ps(w2y, w2y, _mm256_mul_ps(w2z, w2z)));
									const __m256 v_lim_s = _mm256_mul_ps(invM_sum, _mm256_set1_ps(3.0e-6f));
									const __m256 fail = _mm256_or_ps(_mm256_cmp_ps(dv_sq, _mm256_mul_ps(v_lim_s, v_lim_s), _CMP_NLE_UQ),
										_mm256_or_ps(_mm256_cmp_ps(w1_sq, _mm256_mul_ps(_mm256_mul_ps(invM_sum, invI1), _mm256_set1_ps(3.6e-11f)), _CMP_NLE_UQ),
											_mm256_cmp_ps(w2_sq, _mm256_mul_ps(_mm256_mul_ps(invM_sum, invI2), _mm256_set1_ps(3.6e-11f)), _CMP_NLE_UQ)));
									do_defer = (_mm256_movemask_ps(fail) == 0);
								}
								else
								{
									const __m256 v_sq = _mm256_fmadd_ps(v1x, v1x, _mm256_fmadd_ps(v1y, v1y, _mm256_mul_ps(v1z, v1z)));
									const __m256 w_sq = _mm256_fmadd_ps(w1x, w1x, _mm256_fmadd_ps(w1y, w1y, _mm256_mul_ps(w1z, w1z)));
									const __m256 v_lim_s = _mm256_mul_ps(invM1, _mm256_set1_ps(3.0e-6f));
									const __m256 fail = _mm256_or_ps(_mm256_cmp_ps(v_sq, _mm256_mul_ps(v_lim_s, v_lim_s), _CMP_NLE_UQ),
										_mm256_cmp_ps(w_sq, _mm256_mul_ps(_mm256_mul_ps(invM1, invI1), _mm256_set1_ps(3.6e-11f)), _CMP_NLE_UQ));
									do_defer = (_mm256_movemask_ps(fail) == 0);
								}
							}
							if (do_defer)
							{
								memcpy(batch.nx, cidxs, sizeof(cidxs));
								batch.lastConvStamp = 0u;
								batch.dirtyLaneMask = 0u;
								batch.allZeroBias = 0u;
								batch.allNoActiveBias = 1u;
								batch.allPoseStatic = uint8((all_lanes_still ? 1u : 0u) | 2u | (c_is_sd ? 4u : 0u));
								iso_p_cur += max_np;
								continue;
							}
						}

						// PlayForge v7-22 / v7-30: Zero-copy direct CompactIsoGeomPayload read (from CachedIsoGeom or inline CompactIsoContact — ZERO 208B copy!)
						alignas(16) static constexpr float cZero4[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
						const CompactIsoGeomPayload *gsrcs[8];
						const float *ln_p[8], *lf1_p[8], *lf2_p[8];
						for (uint32 lane = 0; lane < 8u; ++lane)
						{
							gsrcs[lane] = GetCompactGeomPtr(cidxs[lane]);
							batch.cachedPtBase[lane] = static_cast<void *>(csrcs[lane]->mCachedPtsBase);
							if (!all_zero_l)
							{
								const bool lane_zl = csrcs[lane]->IsZeroLambda();
								ln_p[lane]  = lane_zl ? cZero4 : csrcs[lane]->lambdaN;
								lf1_p[lane] = lane_zl ? cZero4 : csrcs[lane]->lambdaF1;
								lf2_p[lane] = lane_zl ? cZero4 : csrcs[lane]->lambdaF2;
							}
						}
						batch.allPoseStatic = all_lanes_still ? 1u : 0u;

						if (c_is_sd)
						{
							PlayForgePackIsoNormalsMuTangents8<true>(
								&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
								&csrcs[4]->mWorldSpaceNormal.x, &csrcs[5]->mWorldSpaceNormal.x, &csrcs[6]->mWorldSpaceNormal.x, &csrcs[7]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
						}
						else
						{
							PlayForgePackIsoNormalsMuTangents8<false>(
								&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
								&csrcs[4]->mWorldSpaceNormal.x, &csrcs[5]->mWorldSpaceNormal.x, &csrcs[6]->mWorldSpaceNormal.x, &csrcs[7]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
						}

						const __m256 vz0 = _mm256_setzero_ps();
						bool known_any_n = false;
						bool known_any_f = false;
						if (max_np == 4u)
						{
							PlayForgeTranspose8x4F32(gsrcs[0]->effMassN,  gsrcs[1]->effMassN,  gsrcs[2]->effMassN,  gsrcs[3]->effMassN,  gsrcs[4]->effMassN,  gsrcs[5]->effMassN,  gsrcs[6]->effMassN,  gsrcs[7]->effMassN,  bpts[0].effMassN,  bpts[1].effMassN,  bpts[2].effMassN,  bpts[3].effMassN);
							__m256 b0, b1, b2, b3;
							PlayForgeTranspose8x4F32Out(gsrcs[0]->biasN,  gsrcs[1]->biasN,     gsrcs[2]->biasN,     gsrcs[3]->biasN,     gsrcs[4]->biasN,     gsrcs[5]->biasN,     gsrcs[6]->biasN,     gsrcs[7]->biasN,     bpts[0].biasN,     bpts[1].biasN,     bpts[2].biasN,     bpts[3].biasN, b0, b1, b2, b3);
							PlayForgeTranspose8x4F32(gsrcs[0]->effMassF1, gsrcs[1]->effMassF1, gsrcs[2]->effMassF1, gsrcs[3]->effMassF1, gsrcs[4]->effMassF1, gsrcs[5]->effMassF1, gsrcs[6]->effMassF1, gsrcs[7]->effMassF1, bpts[0].effMassF1, bpts[1].effMassF1, bpts[2].effMassF1, bpts[3].effMassF1);
							PlayForgeTranspose8x4F32(gsrcs[0]->effMassF2, gsrcs[1]->effMassF2, gsrcs[2]->effMassF2, gsrcs[3]->effMassF2, gsrcs[4]->effMassF2, gsrcs[5]->effMassF2, gsrcs[6]->effMassF2, gsrcs[7]->effMassF2, bpts[0].effMassF2, bpts[1].effMassF2, bpts[2].effMassF2, bpts[3].effMassF2);

							const __m256i bm = _mm256_set1_epi32(0x7FFFFFFF);
							const __m256i bo = _mm256_or_si256(
								_mm256_or_si256(_mm256_castps_si256(b0), _mm256_castps_si256(b1)),
								_mm256_or_si256(_mm256_castps_si256(b2), _mm256_castps_si256(b3)));
							batch.allZeroBias = (_mm256_testz_si256(bo, bm) != 0) ? 1u : 0u;

							if (all_zero_l)
							{
								for (uint32 i = 0; i < 4u; ++i)
								{
									_mm256_storeu_ps(bpts[i].lambdaN, vz0);
									_mm256_storeu_ps(bpts[i].lambdaF1, vz0);
									_mm256_storeu_ps(bpts[i].lambdaF2, vz0);
								}
								if (all_zero_defer || batch.allZeroBias != 0u)
								{
									batch.allNoActiveBias = 1u;
								}
								else
								{
									const __m256 neg_b = _mm256_or_ps(
										_mm256_or_ps(_mm256_cmp_ps(b0, vz0, _CMP_NGE_UQ), _mm256_cmp_ps(b1, vz0, _CMP_NGE_UQ)),
										_mm256_or_ps(_mm256_cmp_ps(b2, vz0, _CMP_NGE_UQ), _mm256_cmp_ps(b3, vz0, _CMP_NGE_UQ)));
									batch.allNoActiveBias = (_mm256_movemask_ps(neg_b) == 0) ? 1u : 0u;
								}
							}
							else
							{
								__m256 l0, l1, l2, l3, f1_0, f1_1, f1_2, f1_3, f2_0, f2_1, f2_2, f2_3;
								PlayForgeTranspose8x4F32Out(ln_p[0], ln_p[1], ln_p[2], ln_p[3], ln_p[4], ln_p[5], ln_p[6], ln_p[7], bpts[0].lambdaN, bpts[1].lambdaN, bpts[2].lambdaN, bpts[3].lambdaN, l0, l1, l2, l3);
								PlayForgeTranspose8x4F32Out(lf1_p[0], lf1_p[1], lf1_p[2], lf1_p[3], lf1_p[4], lf1_p[5], lf1_p[6], lf1_p[7], bpts[0].lambdaF1, bpts[1].lambdaF1, bpts[2].lambdaF1, bpts[3].lambdaF1, f1_0, f1_1, f1_2, f1_3);
								PlayForgeTranspose8x4F32Out(lf2_p[0], lf2_p[1], lf2_p[2], lf2_p[3], lf2_p[4], lf2_p[5], lf2_p[6], lf2_p[7], bpts[0].lambdaF2, bpts[1].lambdaF2, bpts[2].lambdaF2, bpts[3].lambdaF2, f2_0, f2_1, f2_2, f2_3);
								const __m256i ln_or = _mm256_or_si256(
									_mm256_or_si256(_mm256_castps_si256(l0), _mm256_castps_si256(l1)),
									_mm256_or_si256(_mm256_castps_si256(l2), _mm256_castps_si256(l3)));
								const __m256i lf_or = _mm256_or_si256(
									_mm256_or_si256(
										_mm256_or_si256(_mm256_castps_si256(f1_0), _mm256_castps_si256(f1_1)),
										_mm256_or_si256(_mm256_castps_si256(f1_2), _mm256_castps_si256(f1_3))),
									_mm256_or_si256(
										_mm256_or_si256(_mm256_castps_si256(f2_0), _mm256_castps_si256(f2_1)),
										_mm256_or_si256(_mm256_castps_si256(f2_2), _mm256_castps_si256(f2_3))));
								known_any_n = (_mm256_testz_si256(ln_or, bm) == 0);
								known_any_f = (_mm256_testz_si256(lf_or, bm) == 0);
								if (batch.allZeroBias != 0u)
								{
									batch.allNoActiveBias = 1u;
								}
								else
								{
									auto act_lane = [&](__m256 vb, __m256 vl) {
										return _mm256_or_ps(_mm256_cmp_ps(vb, vz0, _CMP_NGE_UQ),
											_mm256_and_ps(_mm256_cmp_ps(vb, vz0, _CMP_GT_OQ), _mm256_cmp_ps(vl, vz0, _CMP_GT_OQ)));
									};
									const __m256 act_b = _mm256_or_ps(
										_mm256_or_ps(act_lane(b0, l0), act_lane(b1, l1)),
										_mm256_or_ps(act_lane(b2, l2), act_lane(b3, l3)));
									batch.allNoActiveBias = (_mm256_movemask_ps(act_b) == 0) ? 1u : 0u;
								}
							}

							auto tr_arm = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
							{
								PlayForgeTranspose8x4U16(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, gsrcs[4]->r1xN_x + off, gsrcs[5]->r1xN_x + off, gsrcs[6]->r1xN_x + off, gsrcs[7]->r1xN_x + off, o0, o1, o2, o3);
							};
							auto tr_arm_neg = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
							{
								PlayForgeTranspose8x4U16Neg(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, gsrcs[4]->r1xN_x + off, gsrcs[5]->r1xN_x + off, gsrcs[6]->r1xN_x + off, gsrcs[7]->r1xN_x + off, o0, o1, o2, o3);
							};
							if (c_is_sd)
							{
								tr_arm_neg(12u, bpts[0].r1xN_x,  bpts[1].r1xN_x,  bpts[2].r1xN_x,  bpts[3].r1xN_x);
								tr_arm_neg(16u, bpts[0].r1xN_y,  bpts[1].r1xN_y,  bpts[2].r1xN_y,  bpts[3].r1xN_y);
								tr_arm_neg(20u, bpts[0].r1xN_z,  bpts[1].r1xN_z,  bpts[2].r1xN_z,  bpts[3].r1xN_z);
								tr_arm_neg(36u, bpts[0].r1xT1_x, bpts[1].r1xT1_x, bpts[2].r1xT1_x, bpts[3].r1xT1_x);
								tr_arm_neg(40u, bpts[0].r1xT1_y, bpts[1].r1xT1_y, bpts[2].r1xT1_y, bpts[3].r1xT1_y);
								tr_arm_neg(44u, bpts[0].r1xT1_z, bpts[1].r1xT1_z, bpts[2].r1xT1_z, bpts[3].r1xT1_z);
								tr_arm_neg(60u, bpts[0].r1xT2_x, bpts[1].r1xT2_x, bpts[2].r1xT2_x, bpts[3].r1xT2_x);
								tr_arm_neg(64u, bpts[0].r1xT2_y, bpts[1].r1xT2_y, bpts[2].r1xT2_y, bpts[3].r1xT2_y);
								tr_arm_neg(68u, bpts[0].r1xT2_z, bpts[1].r1xT2_z, bpts[2].r1xT2_z, bpts[3].r1xT2_z);
							}
							else
							{
								tr_arm(0u,  bpts[0].r1xN_x,  bpts[1].r1xN_x,  bpts[2].r1xN_x,  bpts[3].r1xN_x);
								tr_arm(4u,  bpts[0].r1xN_y,  bpts[1].r1xN_y,  bpts[2].r1xN_y,  bpts[3].r1xN_y);
								tr_arm(8u,  bpts[0].r1xN_z,  bpts[1].r1xN_z,  bpts[2].r1xN_z,  bpts[3].r1xN_z);
								tr_arm(24u, bpts[0].r1xT1_x, bpts[1].r1xT1_x, bpts[2].r1xT1_x, bpts[3].r1xT1_x);
								tr_arm(28u, bpts[0].r1xT1_y, bpts[1].r1xT1_y, bpts[2].r1xT1_y, bpts[3].r1xT1_y);
								tr_arm(32u, bpts[0].r1xT1_z, bpts[1].r1xT1_z, bpts[2].r1xT1_z, bpts[3].r1xT1_z);
								tr_arm(48u, bpts[0].r1xT2_x, bpts[1].r1xT2_x, bpts[2].r1xT2_x, bpts[3].r1xT2_x);
								tr_arm(52u, bpts[0].r1xT2_y, bpts[1].r1xT2_y, bpts[2].r1xT2_y, bpts[3].r1xT2_y);
								tr_arm(56u, bpts[0].r1xT2_z, bpts[1].r1xT2_z, bpts[2].r1xT2_z, bpts[3].r1xT2_z);
							}

							if (c_is_dd)
							{
								tr_arm(12u, bpts[0].r2xN_x,  bpts[1].r2xN_x,  bpts[2].r2xN_x,  bpts[3].r2xN_x);
								tr_arm(16u, bpts[0].r2xN_y,  bpts[1].r2xN_y,  bpts[2].r2xN_y,  bpts[3].r2xN_y);
								tr_arm(20u, bpts[0].r2xN_z,  bpts[1].r2xN_z,  bpts[2].r2xN_z,  bpts[3].r2xN_z);
								tr_arm(36u, bpts[0].r2xT1_x, bpts[1].r2xT1_x, bpts[2].r2xT1_x, bpts[3].r2xT1_x);
								tr_arm(40u, bpts[0].r2xT1_y, bpts[1].r2xT1_y, bpts[2].r2xT1_y, bpts[3].r2xT1_y);
								tr_arm(44u, bpts[0].r2xT1_z, bpts[1].r2xT1_z, bpts[2].r2xT1_z, bpts[3].r2xT1_z);
								tr_arm(60u, bpts[0].r2xT2_x, bpts[1].r2xT2_x, bpts[2].r2xT2_x, bpts[3].r2xT2_x);
								tr_arm(64u, bpts[0].r2xT2_y, bpts[1].r2xT2_y, bpts[2].r2xT2_y, bpts[3].r2xT2_y);
								tr_arm(68u, bpts[0].r2xT2_z, bpts[1].r2xT2_z, bpts[2].r2xT2_z, bpts[3].r2xT2_z);
							}
						}
						else
						{
							__m256i bo = _mm256_setzero_si256();
							__m256i ln_or = _mm256_setzero_si256();
							__m256i lf_or = _mm256_setzero_si256();
							__m256 act_b = vz0;
							for (uint32 i = 0; i < max_np; ++i)
							{
								PlayForgeSimdPointIso &pt = bpts[i];
								PlayForgeStore8Floats(pt.effMassN,  gsrcs[0]->effMassN[i],  gsrcs[1]->effMassN[i],  gsrcs[2]->effMassN[i],  gsrcs[3]->effMassN[i],  gsrcs[4]->effMassN[i],  gsrcs[5]->effMassN[i],  gsrcs[6]->effMassN[i],  gsrcs[7]->effMassN[i]);
								const __m256 vb = _mm256_setr_ps(gsrcs[0]->biasN[i], gsrcs[1]->biasN[i], gsrcs[2]->biasN[i], gsrcs[3]->biasN[i], gsrcs[4]->biasN[i], gsrcs[5]->biasN[i], gsrcs[6]->biasN[i], gsrcs[7]->biasN[i]);
								_mm256_storeu_ps(pt.biasN, vb);
								bo = _mm256_or_si256(bo, _mm256_castps_si256(vb));
								PlayForgeStore8Floats(pt.effMassF1, gsrcs[0]->effMassF1[i], gsrcs[1]->effMassF1[i], gsrcs[2]->effMassF1[i], gsrcs[3]->effMassF1[i], gsrcs[4]->effMassF1[i], gsrcs[5]->effMassF1[i], gsrcs[6]->effMassF1[i], gsrcs[7]->effMassF1[i]);
								PlayForgeStore8Floats(pt.effMassF2, gsrcs[0]->effMassF2[i], gsrcs[1]->effMassF2[i], gsrcs[2]->effMassF2[i], gsrcs[3]->effMassF2[i], gsrcs[4]->effMassF2[i], gsrcs[5]->effMassF2[i], gsrcs[6]->effMassF2[i], gsrcs[7]->effMassF2[i]);
								if (all_zero_l)
								{
									_mm256_storeu_ps(pt.lambdaN, vz0);
									_mm256_storeu_ps(pt.lambdaF1, vz0);
									_mm256_storeu_ps(pt.lambdaF2, vz0);
									if (!all_zero_defer)
										act_b = _mm256_or_ps(act_b, _mm256_cmp_ps(vb, vz0, _CMP_NGE_UQ));
								}
								else
								{
									const __m256 vl = _mm256_setr_ps(ln_p[0][i], ln_p[1][i], ln_p[2][i], ln_p[3][i], ln_p[4][i], ln_p[5][i], ln_p[6][i], ln_p[7][i]);
									const __m256 vf1 = _mm256_setr_ps(lf1_p[0][i], lf1_p[1][i], lf1_p[2][i], lf1_p[3][i], lf1_p[4][i], lf1_p[5][i], lf1_p[6][i], lf1_p[7][i]);
									const __m256 vf2 = _mm256_setr_ps(lf2_p[0][i], lf2_p[1][i], lf2_p[2][i], lf2_p[3][i], lf2_p[4][i], lf2_p[5][i], lf2_p[6][i], lf2_p[7][i]);
									_mm256_storeu_ps(pt.lambdaN, vl);
									_mm256_storeu_ps(pt.lambdaF1, vf1);
									_mm256_storeu_ps(pt.lambdaF2, vf2);
									ln_or = _mm256_or_si256(ln_or, _mm256_castps_si256(vl));
									lf_or = _mm256_or_si256(lf_or, _mm256_or_si256(_mm256_castps_si256(vf1), _mm256_castps_si256(vf2)));
									const __m256 neg_b = _mm256_cmp_ps(vb, vz0, _CMP_NGE_UQ);
									const __m256 pos_bl = _mm256_and_ps(_mm256_cmp_ps(vb, vz0, _CMP_GT_OQ), _mm256_cmp_ps(vl, vz0, _CMP_GT_OQ));
									act_b = _mm256_or_ps(act_b, _mm256_or_ps(neg_b, pos_bl));
								}
								auto st_arm = [&](uint32 off, uint16 *dst)
								{
									PlayForgeStore8U16(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i], gsrcs[4]->r1xN_x[off + i], gsrcs[5]->r1xN_x[off + i], gsrcs[6]->r1xN_x[off + i], gsrcs[7]->r1xN_x[off + i]);
								};
								auto st_arm_neg = [&](uint32 off, uint16 *dst)
								{
									PlayForgeStore8U16Neg(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i], gsrcs[4]->r1xN_x[off + i], gsrcs[5]->r1xN_x[off + i], gsrcs[6]->r1xN_x[off + i], gsrcs[7]->r1xN_x[off + i]);
								};
								if (c_is_sd)
								{
									st_arm_neg(12u, pt.r1xN_x);  st_arm_neg(16u, pt.r1xN_y);  st_arm_neg(20u, pt.r1xN_z);
									st_arm_neg(36u, pt.r1xT1_x); st_arm_neg(40u, pt.r1xT1_y); st_arm_neg(44u, pt.r1xT1_z);
									st_arm_neg(60u, pt.r1xT2_x); st_arm_neg(64u, pt.r1xT2_y); st_arm_neg(68u, pt.r1xT2_z);
								}
								else
								{
									st_arm(0u,  pt.r1xN_x);  st_arm(4u,  pt.r1xN_y);  st_arm(8u,  pt.r1xN_z);
									st_arm(24u, pt.r1xT1_x); st_arm(28u, pt.r1xT1_y); st_arm(32u, pt.r1xT1_z);
									st_arm(48u, pt.r1xT2_x); st_arm(52u, pt.r1xT2_y); st_arm(56u, pt.r1xT2_z);
								}
								if (c_is_dd)
								{
									st_arm(12u, pt.r2xN_x);  st_arm(16u, pt.r2xN_y);  st_arm(20u, pt.r2xN_z);
									st_arm(36u, pt.r2xT1_x); st_arm(40u, pt.r2xT1_y); st_arm(44u, pt.r2xT1_z);
									st_arm(60u, pt.r2xT2_x); st_arm(64u, pt.r2xT2_y); st_arm(68u, pt.r2xT2_z);
								}
							}
							const __m256i bm = _mm256_set1_epi32(0x7FFFFFFF);
							batch.allZeroBias = (_mm256_testz_si256(bo, bm) != 0) ? 1u : 0u;
							batch.allNoActiveBias = (all_zero_defer || _mm256_movemask_ps(act_b) == 0) ? 1u : 0u;
							if (!all_zero_l)
							{
								known_any_n = (_mm256_testz_si256(ln_or, bm) == 0);
								known_any_f = (_mm256_testz_si256(lf_or, bm) == 0);
							}
						}
						if (known_any_n || known_any_f)
						{
							PlayForgeWarmStartSimdBatch8IsoCore(batch, bpts, sb_mut, inWarmStartImpulseRatio, known_any_n, known_any_f);
						}
						else
						{
							batch.lastConvStamp = 0u;
							batch.dirtyLaneMask = 0u;
						}
#elif defined(__aarch64__)
						// PlayForge v7-31: 4-wide ARM64 NEON CompactIsoContact + CachedIsoGeom + Lazy-Defer fast-pack
						uint32 cidxs[4];
						const CompactIsoContact *csrcs[4];
						uint32 bi1[4], bi2[4];
						bool all_zero_l = true;
						for (uint32 lane = 0; lane < 4u; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
							const uint32 cidx = orig_idx[k];
							const CompactIsoContact &cc = mCompactIso[cidx];
							cidxs[lane] = cidx;
							csrcs[lane] = &cc;
							bi1[lane] = c_is_sd ? k_b2[k] : k_b1[k];
							bi2[lane] = c_is_dd ? k_b2[k] : dummy_static_idx;
							batch.bodyIdx1[lane] = bi1[lane];
							batch.bodyIdx2[lane] = bi2[lane];
							batch.laneNumPoints[lane] = cc.mNumPoints;
							if (!all_zero_defer && !cc.IsZeroLambda())
								all_zero_l = false;
						}
						batch.dynMask1 = 0x0Fu;
						batch.dynMask2 = c_is_dd ? 0x0Fu : 0u;
						batch.hasFriction = 1u;

						const float invM1_arr[4] = {
							c_is_sd ? csrcs[0]->mInvMass2 : csrcs[0]->mInvMass1,
							c_is_sd ? csrcs[1]->mInvMass2 : csrcs[1]->mInvMass1,
							c_is_sd ? csrcs[2]->mInvMass2 : csrcs[2]->mInvMass1,
							c_is_sd ? csrcs[3]->mInvMass2 : csrcs[3]->mInvMass1
						};
						const float invI1_arr[4] = {
							sb_mut[bi1[0]].mIsoInvI, sb_mut[bi1[1]].mIsoInvI, sb_mut[bi1[2]].mIsoInvI, sb_mut[bi1[3]].mIsoInvI
						};
						const float32x4_t invM1 = vld1q_f32(invM1_arr);
						const float32x4_t invI1 = vld1q_f32(invI1_arr);
						vst1q_f32(batch.invM1, invM1);
						vst1q_f32(batch.invI1, invI1);

						float32x4_t invM2 = vdupq_n_f32(0.0f);
						float32x4_t invI2 = vdupq_n_f32(0.0f);
						if (c_is_dd)
						{
							const float invM2_arr[4] = { csrcs[0]->mInvMass2, csrcs[1]->mInvMass2, csrcs[2]->mInvMass2, csrcs[3]->mInvMass2 };
							const float invI2_arr[4] = { sb_mut[bi2[0]].mIsoInvI, sb_mut[bi2[1]].mIsoInvI, sb_mut[bi2[2]].mIsoInvI, sb_mut[bi2[3]].mIsoInvI };
							invM2 = vld1q_f32(invM2_arr);
							invI2 = vld1q_f32(invI2_arr);
						}
						vst1q_f32(batch.invM2, invM2);
						vst1q_f32(batch.invI2, invI2);

						if (all_zero_defer)
						{
							bool do_defer = all_lanes_still;
							if (!do_defer)
							{
								float32x4_t v1x, v1y, v1z, w1x, w1y, w1z;
								PlayForgeGather4Bodies(sb_mut, bi1, v1x, v1y, v1z, w1x, w1y, w1z);
								if (c_is_dd)
								{
									float32x4_t v2x, v2y, v2z, w2x, w2y, w2z;
									PlayForgeGather4Bodies(sb_mut, bi2, v2x, v2y, v2z, w2x, w2y, w2z);
									const float32x4_t invM_sum = vaddq_f32(invM1, invM2);
									const float32x4_t dvx = vsubq_f32(v1x, v2x), dvy = vsubq_f32(v1y, v2y), dvz = vsubq_f32(v1z, v2z);
									const float32x4_t dv_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(dvz, dvz), dvy, dvy), dvx, dvx);
									const float32x4_t w1_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w1z, w1z), w1y, w1y), w1x, w1x);
									const float32x4_t w2_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w2z, w2z), w2y, w2y), w2x, w2x);
									const float32x4_t v_lim_s = vmulq_f32(invM_sum, vdupq_n_f32(3.0e-6f));
									const uint32x4_t fail = vorrq_u32(
										vmvnq_u32(vcleq_f32(dv_sq, vmulq_f32(v_lim_s, v_lim_s))),
										vorrq_u32(
											vmvnq_u32(vcleq_f32(w1_sq, vmulq_f32(vmulq_f32(invM_sum, invI1), vdupq_n_f32(3.6e-11f)))),
											vmvnq_u32(vcleq_f32(w2_sq, vmulq_f32(vmulq_f32(invM_sum, invI2), vdupq_n_f32(3.6e-11f))))));
									do_defer = (vmaxvq_u32(fail) == 0u);
								}
								else
								{
									const float32x4_t v_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(v1z, v1z), v1y, v1y), v1x, v1x);
									const float32x4_t w_sq = vfmaq_f32(vfmaq_f32(vmulq_f32(w1z, w1z), w1y, w1y), w1x, w1x);
									const float32x4_t v_lim_s = vmulq_f32(invM1, vdupq_n_f32(3.0e-6f));
									const uint32x4_t fail = vorrq_u32(
										vmvnq_u32(vcleq_f32(v_sq, vmulq_f32(v_lim_s, v_lim_s))),
										vmvnq_u32(vcleq_f32(w_sq, vmulq_f32(vmulq_f32(invM1, invI1), vdupq_n_f32(3.6e-11f)))));
									do_defer = (vmaxvq_u32(fail) == 0u);
								}
							}
							if (do_defer)
							{
								static_assert(sizeof(batch.nx) >= sizeof(cidxs), "batch.nx must hold 4x uint32 deferred indices");
								memcpy(batch.nx, cidxs, sizeof(cidxs));
								batch.lastConvStamp = 0u;
								batch.dirtyLaneMask = 0u;
								batch.allZeroBias = 0u;
								batch.allNoActiveBias = 1u;
								batch.allPoseStatic = uint8((all_lanes_still ? 1u : 0u) | 2u | (c_is_sd ? 4u : 0u));
								iso_p_cur += max_np;
								continue;
							}
						}

						alignas(16) static constexpr float cZero4[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
						const CompactIsoGeomPayload *gsrcs[4];
						const float *ln_p[4], *lf1_p[4], *lf2_p[4];
						for (uint32 lane = 0; lane < 4u; ++lane)
						{
							gsrcs[lane] = GetCompactGeomPtr(cidxs[lane]);
							batch.cachedPtBase[lane] = static_cast<void *>(csrcs[lane]->mCachedPtsBase);
							if (!all_zero_l)
							{
								const bool lane_zl = csrcs[lane]->IsZeroLambda();
								ln_p[lane]  = lane_zl ? cZero4 : csrcs[lane]->lambdaN;
								lf1_p[lane] = lane_zl ? cZero4 : csrcs[lane]->lambdaF1;
								lf2_p[lane] = lane_zl ? cZero4 : csrcs[lane]->lambdaF2;
							}
						}
						batch.allPoseStatic = all_lanes_still ? 1u : 0u;

						if (c_is_sd)
						{
							PlayForgePackIsoNormalsMuTangents4<true>(
								&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
						}
						else
						{
							PlayForgePackIsoNormalsMuTangents4<false>(
								&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
						}

						const float32x4_t vz0 = vdupq_n_f32(0.0f);
						const uint32x4_t bm = vdupq_n_u32(0x7FFFFFFFu);
						bool known_any_n = false;
						bool known_any_f = false;
						if (max_np == 4u)
						{
							PlayForgeTranspose4x4F32(gsrcs[0]->effMassN,  gsrcs[1]->effMassN,  gsrcs[2]->effMassN,  gsrcs[3]->effMassN,  bpts[0].effMassN,  bpts[1].effMassN,  bpts[2].effMassN,  bpts[3].effMassN);
							float32x4_t b0, b1, b2, b3;
							PlayForgeTranspose4x4F32Out(gsrcs[0]->biasN,  gsrcs[1]->biasN,     gsrcs[2]->biasN,     gsrcs[3]->biasN,     bpts[0].biasN,     bpts[1].biasN,     bpts[2].biasN,     bpts[3].biasN, b0, b1, b2, b3);
							PlayForgeTranspose4x4F32(gsrcs[0]->effMassF1, gsrcs[1]->effMassF1, gsrcs[2]->effMassF1, gsrcs[3]->effMassF1, bpts[0].effMassF1, bpts[1].effMassF1, bpts[2].effMassF1, bpts[3].effMassF1);
							PlayForgeTranspose4x4F32(gsrcs[0]->effMassF2, gsrcs[1]->effMassF2, gsrcs[2]->effMassF2, gsrcs[3]->effMassF2, bpts[0].effMassF2, bpts[1].effMassF2, bpts[2].effMassF2, bpts[3].effMassF2);

							const uint32x4_t bo = vorrq_u32(
								vorrq_u32(vreinterpretq_u32_f32(b0), vreinterpretq_u32_f32(b1)),
								vorrq_u32(vreinterpretq_u32_f32(b2), vreinterpretq_u32_f32(b3)));
							batch.allZeroBias = (vmaxvq_u32(vandq_u32(bo, bm)) == 0u) ? 1u : 0u;

							if (all_zero_l)
							{
								for (uint32 i = 0; i < 4u; ++i)
								{
									vst1q_f32(bpts[i].lambdaN, vz0);
									vst1q_f32(bpts[i].lambdaF1, vz0);
									vst1q_f32(bpts[i].lambdaF2, vz0);
								}
								if (all_zero_defer || batch.allZeroBias != 0u)
								{
									batch.allNoActiveBias = 1u;
								}
								else
								{
									const uint32x4_t neg_b = vorrq_u32(
										vorrq_u32(vmvnq_u32(vcgeq_f32(b0, vz0)), vmvnq_u32(vcgeq_f32(b1, vz0))),
										vorrq_u32(vmvnq_u32(vcgeq_f32(b2, vz0)), vmvnq_u32(vcgeq_f32(b3, vz0))));
									batch.allNoActiveBias = (vmaxvq_u32(neg_b) == 0u) ? 1u : 0u;
								}
							}
							else
							{
								float32x4_t l0, l1, l2, l3, f1_0, f1_1, f1_2, f1_3, f2_0, f2_1, f2_2, f2_3;
								PlayForgeTranspose4x4F32Out(ln_p[0], ln_p[1], ln_p[2], ln_p[3], bpts[0].lambdaN, bpts[1].lambdaN, bpts[2].lambdaN, bpts[3].lambdaN, l0, l1, l2, l3);
								PlayForgeTranspose4x4F32Out(lf1_p[0], lf1_p[1], lf1_p[2], lf1_p[3], bpts[0].lambdaF1, bpts[1].lambdaF1, bpts[2].lambdaF1, bpts[3].lambdaF1, f1_0, f1_1, f1_2, f1_3);
								PlayForgeTranspose4x4F32Out(lf2_p[0], lf2_p[1], lf2_p[2], lf2_p[3], bpts[0].lambdaF2, bpts[1].lambdaF2, bpts[2].lambdaF2, bpts[3].lambdaF2, f2_0, f2_1, f2_2, f2_3);
								const uint32x4_t ln_or = vorrq_u32(
									vorrq_u32(vreinterpretq_u32_f32(l0), vreinterpretq_u32_f32(l1)),
									vorrq_u32(vreinterpretq_u32_f32(l2), vreinterpretq_u32_f32(l3)));
								const uint32x4_t lf_or = vorrq_u32(
									vorrq_u32(
										vorrq_u32(vreinterpretq_u32_f32(f1_0), vreinterpretq_u32_f32(f1_1)),
										vorrq_u32(vreinterpretq_u32_f32(f1_2), vreinterpretq_u32_f32(f1_3))),
									vorrq_u32(
										vorrq_u32(vreinterpretq_u32_f32(f2_0), vreinterpretq_u32_f32(f2_1)),
										vorrq_u32(vreinterpretq_u32_f32(f2_2), vreinterpretq_u32_f32(f2_3))));
								known_any_n = (vmaxvq_u32(vandq_u32(ln_or, bm)) != 0u);
								known_any_f = (vmaxvq_u32(vandq_u32(lf_or, bm)) != 0u);
								if (batch.allZeroBias != 0u)
								{
									batch.allNoActiveBias = 1u;
								}
								else
								{
									auto act_lane = [&](float32x4_t vb, float32x4_t vl) {
										return vorrq_u32(vmvnq_u32(vcgeq_f32(vb, vz0)),
											vandq_u32(vcgtq_f32(vb, vz0), vcgtq_f32(vl, vz0)));
									};
									const uint32x4_t act_b = vorrq_u32(
										vorrq_u32(act_lane(b0, l0), act_lane(b1, l1)),
										vorrq_u32(act_lane(b2, l2), act_lane(b3, l3)));
									batch.allNoActiveBias = (vmaxvq_u32(act_b) == 0u) ? 1u : 0u;
								}
							}

							auto tr_arm = [&](uint32 off, float16_t *o0, float16_t *o1, float16_t *o2, float16_t *o3)
							{
								PlayForgeTranspose4x4U16(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
							};
							auto tr_arm_neg = [&](uint32 off, float16_t *o0, float16_t *o1, float16_t *o2, float16_t *o3)
							{
								PlayForgeTranspose4x4U16Neg(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
							};
							if (c_is_sd)
							{
								tr_arm_neg(12u, bpts[0].r1xN_x,  bpts[1].r1xN_x,  bpts[2].r1xN_x,  bpts[3].r1xN_x);
								tr_arm_neg(16u, bpts[0].r1xN_y,  bpts[1].r1xN_y,  bpts[2].r1xN_y,  bpts[3].r1xN_y);
								tr_arm_neg(20u, bpts[0].r1xN_z,  bpts[1].r1xN_z,  bpts[2].r1xN_z,  bpts[3].r1xN_z);
								tr_arm_neg(36u, bpts[0].r1xT1_x, bpts[1].r1xT1_x, bpts[2].r1xT1_x, bpts[3].r1xT1_x);
								tr_arm_neg(40u, bpts[0].r1xT1_y, bpts[1].r1xT1_y, bpts[2].r1xT1_y, bpts[3].r1xT1_y);
								tr_arm_neg(44u, bpts[0].r1xT1_z, bpts[1].r1xT1_z, bpts[2].r1xT1_z, bpts[3].r1xT1_z);
								tr_arm_neg(60u, bpts[0].r1xT2_x, bpts[1].r1xT2_x, bpts[2].r1xT2_x, bpts[3].r1xT2_x);
								tr_arm_neg(64u, bpts[0].r1xT2_y, bpts[1].r1xT2_y, bpts[2].r1xT2_y, bpts[3].r1xT2_y);
								tr_arm_neg(68u, bpts[0].r1xT2_z, bpts[1].r1xT2_z, bpts[2].r1xT2_z, bpts[3].r1xT2_z);
							}
							else
							{
								tr_arm(0u,  bpts[0].r1xN_x,  bpts[1].r1xN_x,  bpts[2].r1xN_x,  bpts[3].r1xN_x);
								tr_arm(4u,  bpts[0].r1xN_y,  bpts[1].r1xN_y,  bpts[2].r1xN_y,  bpts[3].r1xN_y);
								tr_arm(8u,  bpts[0].r1xN_z,  bpts[1].r1xN_z,  bpts[2].r1xN_z,  bpts[3].r1xN_z);
								tr_arm(24u, bpts[0].r1xT1_x, bpts[1].r1xT1_x, bpts[2].r1xT1_x, bpts[3].r1xT1_x);
								tr_arm(28u, bpts[0].r1xT1_y, bpts[1].r1xT1_y, bpts[2].r1xT1_y, bpts[3].r1xT1_y);
								tr_arm(32u, bpts[0].r1xT1_z, bpts[1].r1xT1_z, bpts[2].r1xT1_z, bpts[3].r1xT1_z);
								tr_arm(48u, bpts[0].r1xT2_x, bpts[1].r1xT2_x, bpts[2].r1xT2_x, bpts[3].r1xT2_x);
								tr_arm(52u, bpts[0].r1xT2_y, bpts[1].r1xT2_y, bpts[2].r1xT2_y, bpts[3].r1xT2_y);
								tr_arm(56u, bpts[0].r1xT2_z, bpts[1].r1xT2_z, bpts[2].r1xT2_z, bpts[3].r1xT2_z);
							}

							if (c_is_dd)
							{
								tr_arm(12u, bpts[0].r2xN_x,  bpts[1].r2xN_x,  bpts[2].r2xN_x,  bpts[3].r2xN_x);
								tr_arm(16u, bpts[0].r2xN_y,  bpts[1].r2xN_y,  bpts[2].r2xN_y,  bpts[3].r2xN_y);
								tr_arm(20u, bpts[0].r2xN_z,  bpts[1].r2xN_z,  bpts[2].r2xN_z,  bpts[3].r2xN_z);
								tr_arm(36u, bpts[0].r2xT1_x, bpts[1].r2xT1_x, bpts[2].r2xT1_x, bpts[3].r2xT1_x);
								tr_arm(40u, bpts[0].r2xT1_y, bpts[1].r2xT1_y, bpts[2].r2xT1_y, bpts[3].r2xT1_y);
								tr_arm(44u, bpts[0].r2xT1_z, bpts[1].r2xT1_z, bpts[2].r2xT1_z, bpts[3].r2xT1_z);
								tr_arm(60u, bpts[0].r2xT2_x, bpts[1].r2xT2_x, bpts[2].r2xT2_x, bpts[3].r2xT2_x);
								tr_arm(64u, bpts[0].r2xT2_y, bpts[1].r2xT2_y, bpts[2].r2xT2_y, bpts[3].r2xT2_y);
								tr_arm(68u, bpts[0].r2xT2_z, bpts[1].r2xT2_z, bpts[2].r2xT2_z, bpts[3].r2xT2_z);
							}
						}
						else
						{
							uint32x4_t bo = vdupq_n_u32(0u);
							uint32x4_t ln_or = vdupq_n_u32(0u);
							uint32x4_t lf_or = vdupq_n_u32(0u);
							uint32x4_t act_b = vdupq_n_u32(0u);
							for (uint32 i = 0; i < max_np; ++i)
							{
								PlayForgeSimdPointIso &pt = bpts[i];
								PlayForgeStore4Floats(pt.effMassN,  gsrcs[0]->effMassN[i],  gsrcs[1]->effMassN[i],  gsrcs[2]->effMassN[i],  gsrcs[3]->effMassN[i]);
								const float vb_arr[4] = { gsrcs[0]->biasN[i], gsrcs[1]->biasN[i], gsrcs[2]->biasN[i], gsrcs[3]->biasN[i] };
								const float32x4_t vb = vld1q_f32(vb_arr);
								vst1q_f32(pt.biasN, vb);
								bo = vorrq_u32(bo, vreinterpretq_u32_f32(vb));
								PlayForgeStore4Floats(pt.effMassF1, gsrcs[0]->effMassF1[i], gsrcs[1]->effMassF1[i], gsrcs[2]->effMassF1[i], gsrcs[3]->effMassF1[i]);
								PlayForgeStore4Floats(pt.effMassF2, gsrcs[0]->effMassF2[i], gsrcs[1]->effMassF2[i], gsrcs[2]->effMassF2[i], gsrcs[3]->effMassF2[i]);
								if (all_zero_l)
								{
									vst1q_f32(pt.lambdaN, vz0);
									vst1q_f32(pt.lambdaF1, vz0);
									vst1q_f32(pt.lambdaF2, vz0);
									if (!all_zero_defer)
										act_b = vorrq_u32(act_b, vmvnq_u32(vcgeq_f32(vb, vz0)));
								}
								else
								{
									const float vl_arr[4] = { ln_p[0][i], ln_p[1][i], ln_p[2][i], ln_p[3][i] };
									const float vf1_arr[4] = { lf1_p[0][i], lf1_p[1][i], lf1_p[2][i], lf1_p[3][i] };
									const float vf2_arr[4] = { lf2_p[0][i], lf2_p[1][i], lf2_p[2][i], lf2_p[3][i] };
									const float32x4_t vl = vld1q_f32(vl_arr);
									const float32x4_t vf1 = vld1q_f32(vf1_arr);
									const float32x4_t vf2 = vld1q_f32(vf2_arr);
									vst1q_f32(pt.lambdaN, vl);
									vst1q_f32(pt.lambdaF1, vf1);
									vst1q_f32(pt.lambdaF2, vf2);
									ln_or = vorrq_u32(ln_or, vreinterpretq_u32_f32(vl));
									lf_or = vorrq_u32(lf_or, vorrq_u32(vreinterpretq_u32_f32(vf1), vreinterpretq_u32_f32(vf2)));
									const uint32x4_t neg_b = vmvnq_u32(vcgeq_f32(vb, vz0));
									const uint32x4_t pos_bl = vandq_u32(vcgtq_f32(vb, vz0), vcgtq_f32(vl, vz0));
									act_b = vorrq_u32(act_b, vorrq_u32(neg_b, pos_bl));
								}
								auto st_arm = [&](uint32 off, float16_t *dst)
								{
									PlayForgeStore4U16(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
								};
								auto st_arm_neg = [&](uint32 off, float16_t *dst)
								{
									PlayForgeStore4U16Neg(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
								};
								if (c_is_sd)
								{
									st_arm_neg(12u, pt.r1xN_x);  st_arm_neg(16u, pt.r1xN_y);  st_arm_neg(20u, pt.r1xN_z);
									st_arm_neg(36u, pt.r1xT1_x); st_arm_neg(40u, pt.r1xT1_y); st_arm_neg(44u, pt.r1xT1_z);
									st_arm_neg(60u, pt.r1xT2_x); st_arm_neg(64u, pt.r1xT2_y); st_arm_neg(68u, pt.r1xT2_z);
								}
								else
								{
									st_arm(0u,  pt.r1xN_x);  st_arm(4u,  pt.r1xN_y);  st_arm(8u,  pt.r1xN_z);
									st_arm(24u, pt.r1xT1_x); st_arm(28u, pt.r1xT1_y); st_arm(32u, pt.r1xT1_z);
									st_arm(48u, pt.r1xT2_x); st_arm(52u, pt.r1xT2_y); st_arm(56u, pt.r1xT2_z);
								}
								if (c_is_dd)
								{
									st_arm(12u, pt.r2xN_x);  st_arm(16u, pt.r2xN_y);  st_arm(20u, pt.r2xN_z);
									st_arm(36u, pt.r2xT1_x); st_arm(40u, pt.r2xT1_y); st_arm(44u, pt.r2xT1_z);
									st_arm(60u, pt.r2xT2_x); st_arm(64u, pt.r2xT2_y); st_arm(68u, pt.r2xT2_z);
								}
							}
							batch.allZeroBias = (vmaxvq_u32(vandq_u32(bo, bm)) == 0u) ? 1u : 0u;
							batch.allNoActiveBias = (all_zero_defer || vmaxvq_u32(act_b) == 0u) ? 1u : 0u;
							if (!all_zero_l)
							{
								known_any_n = (vmaxvq_u32(vandq_u32(ln_or, bm)) != 0u);
								known_any_f = (vmaxvq_u32(vandq_u32(lf_or, bm)) != 0u);
							}
						}
						if (known_any_n || known_any_f)
						{
							PlayForgeWarmStartSimdBatch4IsoCore(batch, bpts, sb_mut, inWarmStartImpulseRatio, known_any_n, known_any_f);
						}
						else
						{
							batch.lastConvStamp = 0u;
							batch.dirtyLaneMask = 0u;
						}
#elif defined(JPH_USE_SSE)
						uint32 cidxs[4];
						const CompactIsoContact *csrcs[4];
						uint32 bi1[4], bi2[4];
						bool all_zero_l = true;
						for (uint32 lane = 0; lane < 4u; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
							const uint32 cidx = orig_idx[k];
							const CompactIsoContact &cc = mCompactIso[cidx];
							cidxs[lane] = cidx;
							csrcs[lane] = &cc;
							bi1[lane] = c_is_sd ? k_b2[k] : k_b1[k];
							bi2[lane] = c_is_dd ? k_b2[k] : dummy_static_idx;
							batch.bodyIdx1[lane] = bi1[lane];
							batch.bodyIdx2[lane] = bi2[lane];
							batch.laneNumPoints[lane] = cc.mNumPoints;
							if (!all_zero_defer && !cc.IsZeroLambda())
								all_zero_l = false;
						}
						batch.dynMask1 = 0x0Fu;
						batch.dynMask2 = c_is_dd ? 0x0Fu : 0u;
						batch.hasFriction = 1u;

						const __m128 invM1 = c_is_sd
							? _mm_setr_ps(csrcs[0]->mInvMass2, csrcs[1]->mInvMass2, csrcs[2]->mInvMass2, csrcs[3]->mInvMass2)
							: _mm_setr_ps(csrcs[0]->mInvMass1, csrcs[1]->mInvMass1, csrcs[2]->mInvMass1, csrcs[3]->mInvMass1);
						const __m128 invI1 = _mm_setr_ps(sb_mut[bi1[0]].mIsoInvI, sb_mut[bi1[1]].mIsoInvI, sb_mut[bi1[2]].mIsoInvI, sb_mut[bi1[3]].mIsoInvI);
						_mm_storeu_ps(batch.invM1, invM1);
						_mm_storeu_ps(batch.invI1, invI1);

						__m128 invM2 = _mm_setzero_ps();
						__m128 invI2 = _mm_setzero_ps();
						if (c_is_dd)
						{
							invM2 = _mm_setr_ps(csrcs[0]->mInvMass2, csrcs[1]->mInvMass2, csrcs[2]->mInvMass2, csrcs[3]->mInvMass2);
							invI2 = _mm_setr_ps(sb_mut[bi2[0]].mIsoInvI, sb_mut[bi2[1]].mIsoInvI, sb_mut[bi2[2]].mIsoInvI, sb_mut[bi2[3]].mIsoInvI);
						}
						_mm_storeu_ps(batch.invM2, invM2);
						_mm_storeu_ps(batch.invI2, invI2);

						if (all_zero_defer)
						{
							bool do_defer = all_lanes_still;
							if (!do_defer)
							{
								__m128 v1x, v1y, v1z, w1x, w1y, w1z;
								PlayForgeGather4Bodies(sb_mut, bi1, v1x, v1y, v1z, w1x, w1y, w1z);
								if (c_is_dd)
								{
									__m128 v2x, v2y, v2z, w2x, w2y, w2z;
									PlayForgeGather4Bodies(sb_mut, bi2, v2x, v2y, v2z, w2x, w2y, w2z);
									const __m128 invM_sum = _mm_add_ps(invM1, invM2);
									const __m128 dvx = _mm_sub_ps(v1x, v2x), dvy = _mm_sub_ps(v1y, v2y), dvz = _mm_sub_ps(v1z, v2z);
									const __m128 dv_sq = PlayForgeSseFma(dvx, dvx, PlayForgeSseFma(dvy, dvy, _mm_mul_ps(dvz, dvz)));
									const __m128 w1_sq = PlayForgeSseFma(w1x, w1x, PlayForgeSseFma(w1y, w1y, _mm_mul_ps(w1z, w1z)));
									const __m128 w2_sq = PlayForgeSseFma(w2x, w2x, PlayForgeSseFma(w2y, w2y, _mm_mul_ps(w2z, w2z)));
									const __m128 v_lim_s = _mm_mul_ps(invM_sum, _mm_set1_ps(3.0e-6f));
									const __m128 fail = _mm_or_ps(
										_mm_cmpgt_ps(dv_sq, _mm_mul_ps(v_lim_s, v_lim_s)),
										_mm_or_ps(
											_mm_cmpgt_ps(w1_sq, _mm_mul_ps(_mm_mul_ps(invM_sum, invI1), _mm_set1_ps(3.6e-11f))),
											_mm_cmpgt_ps(w2_sq, _mm_mul_ps(_mm_mul_ps(invM_sum, invI2), _mm_set1_ps(3.6e-11f)))));
									do_defer = (_mm_movemask_ps(fail) == 0);
								}
								else
								{
									const __m128 v_sq = PlayForgeSseFma(v1x, v1x, PlayForgeSseFma(v1y, v1y, _mm_mul_ps(v1z, v1z)));
									const __m128 w_sq = PlayForgeSseFma(w1x, w1x, PlayForgeSseFma(w1y, w1y, _mm_mul_ps(w1z, w1z)));
									const __m128 v_lim_s = _mm_mul_ps(invM1, _mm_set1_ps(3.0e-6f));
									const __m128 fail = _mm_or_ps(
										_mm_cmpgt_ps(v_sq, _mm_mul_ps(v_lim_s, v_lim_s)),
										_mm_cmpgt_ps(w_sq, _mm_mul_ps(_mm_mul_ps(invM1, invI1), _mm_set1_ps(3.6e-11f))));
									do_defer = (_mm_movemask_ps(fail) == 0);
								}
							}
							if (do_defer)
							{
								static_assert(sizeof(batch.nx) >= sizeof(cidxs), "batch.nx must hold 4x uint32 deferred indices");
								memcpy(batch.nx, cidxs, sizeof(cidxs));
								batch.lastConvStamp = 0u;
								batch.dirtyLaneMask = 0u;
								batch.allZeroBias = 0u;
								batch.allNoActiveBias = 1u;
								batch.allPoseStatic = uint8((all_lanes_still ? 1u : 0u) | 2u | (c_is_sd ? 4u : 0u));
								iso_p_cur += max_np;
								continue;
							}
						}

						alignas(16) static constexpr float cZero4[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
						const CompactIsoGeomPayload *gsrcs[4];
						const float *ln_p[4], *lf1_p[4], *lf2_p[4];
						for (uint32 lane = 0; lane < 4u; ++lane)
						{
							gsrcs[lane] = GetCompactGeomPtr(cidxs[lane]);
							batch.cachedPtBase[lane] = static_cast<void *>(csrcs[lane]->mCachedPtsBase);
							if (!all_zero_l)
							{
								const bool lane_zl = csrcs[lane]->IsZeroLambda();
								ln_p[lane]  = lane_zl ? cZero4 : csrcs[lane]->lambdaN;
								lf1_p[lane] = lane_zl ? cZero4 : csrcs[lane]->lambdaF1;
								lf2_p[lane] = lane_zl ? cZero4 : csrcs[lane]->lambdaF2;
							}
						}
						batch.allPoseStatic = all_lanes_still ? 1u : 0u;

						if (c_is_sd)
						{
							PlayForgePackIsoNormalsMuTangents4<true>(
								&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
						}
						else
						{
							PlayForgePackIsoNormalsMuTangents4<false>(
								&csrcs[0]->mWorldSpaceNormal.x, &csrcs[1]->mWorldSpaceNormal.x, &csrcs[2]->mWorldSpaceNormal.x, &csrcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
						}

						const __m128 vz0 = _mm_setzero_ps();
						const __m128i bm = _mm_set1_epi32(0x7FFFFFFF);
						const __m128i iz0 = _mm_setzero_si128();
						auto is_all_zero_bits = [&](__m128i v) -> bool {
							return _mm_movemask_epi8(_mm_cmpeq_epi32(_mm_and_si128(v, bm), iz0)) == 0xFFFF;
						};
						bool known_any_n = false;
						bool known_any_f = false;
						if (max_np == 4u)
						{
							PlayForgeTranspose4x4F32(gsrcs[0]->effMassN,  gsrcs[1]->effMassN,  gsrcs[2]->effMassN,  gsrcs[3]->effMassN,  bpts[0].effMassN,  bpts[1].effMassN,  bpts[2].effMassN,  bpts[3].effMassN);
							__m128 b0, b1, b2, b3;
							PlayForgeTranspose4x4F32Out(gsrcs[0]->biasN,  gsrcs[1]->biasN,     gsrcs[2]->biasN,     gsrcs[3]->biasN,     bpts[0].biasN,     bpts[1].biasN,     bpts[2].biasN,     bpts[3].biasN, b0, b1, b2, b3);
							PlayForgeTranspose4x4F32(gsrcs[0]->effMassF1, gsrcs[1]->effMassF1, gsrcs[2]->effMassF1, gsrcs[3]->effMassF1, bpts[0].effMassF1, bpts[1].effMassF1, bpts[2].effMassF1, bpts[3].effMassF1);
							PlayForgeTranspose4x4F32(gsrcs[0]->effMassF2, gsrcs[1]->effMassF2, gsrcs[2]->effMassF2, gsrcs[3]->effMassF2, bpts[0].effMassF2, bpts[1].effMassF2, bpts[2].effMassF2, bpts[3].effMassF2);

							const __m128i bo = _mm_or_si128(
								_mm_or_si128(_mm_castps_si128(b0), _mm_castps_si128(b1)),
								_mm_or_si128(_mm_castps_si128(b2), _mm_castps_si128(b3)));
							batch.allZeroBias = is_all_zero_bits(bo) ? 1u : 0u;

							if (all_zero_l)
							{
								for (uint32 i = 0; i < 4u; ++i)
								{
									_mm_storeu_ps(bpts[i].lambdaN, vz0);
									_mm_storeu_ps(bpts[i].lambdaF1, vz0);
									_mm_storeu_ps(bpts[i].lambdaF2, vz0);
								}
								if (all_zero_defer || batch.allZeroBias != 0u)
								{
									batch.allNoActiveBias = 1u;
								}
								else
								{
									const __m128 neg_b = _mm_or_ps(
										_mm_or_ps(_mm_cmplt_ps(b0, vz0), _mm_cmplt_ps(b1, vz0)),
										_mm_or_ps(_mm_cmplt_ps(b2, vz0), _mm_cmplt_ps(b3, vz0)));
									batch.allNoActiveBias = (_mm_movemask_ps(neg_b) == 0) ? 1u : 0u;
								}
							}
							else
							{
								__m128 l0, l1, l2, l3, f1_0, f1_1, f1_2, f1_3, f2_0, f2_1, f2_2, f2_3;
								PlayForgeTranspose4x4F32Out(ln_p[0], ln_p[1], ln_p[2], ln_p[3], bpts[0].lambdaN, bpts[1].lambdaN, bpts[2].lambdaN, bpts[3].lambdaN, l0, l1, l2, l3);
								PlayForgeTranspose4x4F32Out(lf1_p[0], lf1_p[1], lf1_p[2], lf1_p[3], bpts[0].lambdaF1, bpts[1].lambdaF1, bpts[2].lambdaF1, bpts[3].lambdaF1, f1_0, f1_1, f1_2, f1_3);
								PlayForgeTranspose4x4F32Out(lf2_p[0], lf2_p[1], lf2_p[2], lf2_p[3], bpts[0].lambdaF2, bpts[1].lambdaF2, bpts[2].lambdaF2, bpts[3].lambdaF2, f2_0, f2_1, f2_2, f2_3);
								const __m128i ln_or = _mm_or_si128(
									_mm_or_si128(_mm_castps_si128(l0), _mm_castps_si128(l1)),
									_mm_or_si128(_mm_castps_si128(l2), _mm_castps_si128(l3)));
								const __m128i lf_or = _mm_or_si128(
									_mm_or_si128(
										_mm_or_si128(_mm_castps_si128(f1_0), _mm_castps_si128(f1_1)),
										_mm_or_si128(_mm_castps_si128(f1_2), _mm_castps_si128(f1_3))),
									_mm_or_si128(
										_mm_or_si128(_mm_castps_si128(f2_0), _mm_castps_si128(f2_1)),
										_mm_or_si128(_mm_castps_si128(f2_2), _mm_castps_si128(f2_3))));
								known_any_n = !is_all_zero_bits(ln_or);
								known_any_f = !is_all_zero_bits(lf_or);
								if (batch.allZeroBias != 0u)
								{
									batch.allNoActiveBias = 1u;
								}
								else
								{
									auto act_lane = [&](__m128 vb, __m128 vl) {
										return _mm_or_ps(_mm_cmplt_ps(vb, vz0), _mm_and_ps(_mm_cmpgt_ps(vb, vz0), _mm_cmpgt_ps(vl, vz0)));
									};
									const __m128 act_b = _mm_or_ps(
										_mm_or_ps(act_lane(b0, l0), act_lane(b1, l1)),
										_mm_or_ps(act_lane(b2, l2), act_lane(b3, l3)));
									batch.allNoActiveBias = (_mm_movemask_ps(act_b) == 0) ? 1u : 0u;
								}
							}

							auto tr_arm = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
							{
								PlayForgeTranspose4x4U16(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
							};
							auto tr_arm_neg = [&](uint32 off, uint16 *o0, uint16 *o1, uint16 *o2, uint16 *o3)
							{
								PlayForgeTranspose4x4U16Neg(gsrcs[0]->r1xN_x + off, gsrcs[1]->r1xN_x + off, gsrcs[2]->r1xN_x + off, gsrcs[3]->r1xN_x + off, o0, o1, o2, o3);
							};
							if (c_is_sd)
							{
								tr_arm_neg(12u, bpts[0].r1xN_x,  bpts[1].r1xN_x,  bpts[2].r1xN_x,  bpts[3].r1xN_x);
								tr_arm_neg(16u, bpts[0].r1xN_y,  bpts[1].r1xN_y,  bpts[2].r1xN_y,  bpts[3].r1xN_y);
								tr_arm_neg(20u, bpts[0].r1xN_z,  bpts[1].r1xN_z,  bpts[2].r1xN_z,  bpts[3].r1xN_z);
								tr_arm_neg(36u, bpts[0].r1xT1_x, bpts[1].r1xT1_x, bpts[2].r1xT1_x, bpts[3].r1xT1_x);
								tr_arm_neg(40u, bpts[0].r1xT1_y, bpts[1].r1xT1_y, bpts[2].r1xT1_y, bpts[3].r1xT1_y);
								tr_arm_neg(44u, bpts[0].r1xT1_z, bpts[1].r1xT1_z, bpts[2].r1xT1_z, bpts[3].r1xT1_z);
								tr_arm_neg(60u, bpts[0].r1xT2_x, bpts[1].r1xT2_x, bpts[2].r1xT2_x, bpts[3].r1xT2_x);
								tr_arm_neg(64u, bpts[0].r1xT2_y, bpts[1].r1xT2_y, bpts[2].r1xT2_y, bpts[3].r1xT2_y);
								tr_arm_neg(68u, bpts[0].r1xT2_z, bpts[1].r1xT2_z, bpts[2].r1xT2_z, bpts[3].r1xT2_z);
							}
							else
							{
								tr_arm(0u,  bpts[0].r1xN_x,  bpts[1].r1xN_x,  bpts[2].r1xN_x,  bpts[3].r1xN_x);
								tr_arm(4u,  bpts[0].r1xN_y,  bpts[1].r1xN_y,  bpts[2].r1xN_y,  bpts[3].r1xN_y);
								tr_arm(8u,  bpts[0].r1xN_z,  bpts[1].r1xN_z,  bpts[2].r1xN_z,  bpts[3].r1xN_z);
								tr_arm(24u, bpts[0].r1xT1_x, bpts[1].r1xT1_x, bpts[2].r1xT1_x, bpts[3].r1xT1_x);
								tr_arm(28u, bpts[0].r1xT1_y, bpts[1].r1xT1_y, bpts[2].r1xT1_y, bpts[3].r1xT1_y);
								tr_arm(32u, bpts[0].r1xT1_z, bpts[1].r1xT1_z, bpts[2].r1xT1_z, bpts[3].r1xT1_z);
								tr_arm(48u, bpts[0].r1xT2_x, bpts[1].r1xT2_x, bpts[2].r1xT2_x, bpts[3].r1xT2_x);
								tr_arm(52u, bpts[0].r1xT2_y, bpts[1].r1xT2_y, bpts[2].r1xT2_y, bpts[3].r1xT2_y);
								tr_arm(56u, bpts[0].r1xT2_z, bpts[1].r1xT2_z, bpts[2].r1xT2_z, bpts[3].r1xT2_z);
							}
							if (c_is_dd)
							{
								tr_arm(12u, bpts[0].r2xN_x,  bpts[1].r2xN_x,  bpts[2].r2xN_x,  bpts[3].r2xN_x);
								tr_arm(16u, bpts[0].r2xN_y,  bpts[1].r2xN_y,  bpts[2].r2xN_y,  bpts[3].r2xN_y);
								tr_arm(20u, bpts[0].r2xN_z,  bpts[1].r2xN_z,  bpts[2].r2xN_z,  bpts[3].r2xN_z);
								tr_arm(36u, bpts[0].r2xT1_x, bpts[1].r2xT1_x, bpts[2].r2xT1_x, bpts[3].r2xT1_x);
								tr_arm(40u, bpts[0].r2xT1_y, bpts[1].r2xT1_y, bpts[2].r2xT1_y, bpts[3].r2xT1_y);
								tr_arm(44u, bpts[0].r2xT1_z, bpts[1].r2xT1_z, bpts[2].r2xT1_z, bpts[3].r2xT1_z);
								tr_arm(60u, bpts[0].r2xT2_x, bpts[1].r2xT2_x, bpts[2].r2xT2_x, bpts[3].r2xT2_x);
								tr_arm(64u, bpts[0].r2xT2_y, bpts[1].r2xT2_y, bpts[2].r2xT2_y, bpts[3].r2xT2_y);
								tr_arm(68u, bpts[0].r2xT2_z, bpts[1].r2xT2_z, bpts[2].r2xT2_z, bpts[3].r2xT2_z);
							}
						}
						else
						{
							__m128i bo = iz0, ln_or = iz0, lf_or = iz0;
							__m128 act_b = vz0;
							for (uint32 i = 0; i < max_np; ++i)
							{
								PlayForgeSimdPointIso &pt = bpts[i];
								PlayForgeStore4Floats(pt.effMassN,  gsrcs[0]->effMassN[i],  gsrcs[1]->effMassN[i],  gsrcs[2]->effMassN[i],  gsrcs[3]->effMassN[i]);
								const __m128 vb = _mm_setr_ps(gsrcs[0]->biasN[i], gsrcs[1]->biasN[i], gsrcs[2]->biasN[i], gsrcs[3]->biasN[i]);
								_mm_storeu_ps(pt.biasN, vb);
								bo = _mm_or_si128(bo, _mm_castps_si128(vb));
								PlayForgeStore4Floats(pt.effMassF1, gsrcs[0]->effMassF1[i], gsrcs[1]->effMassF1[i], gsrcs[2]->effMassF1[i], gsrcs[3]->effMassF1[i]);
								PlayForgeStore4Floats(pt.effMassF2, gsrcs[0]->effMassF2[i], gsrcs[1]->effMassF2[i], gsrcs[2]->effMassF2[i], gsrcs[3]->effMassF2[i]);
								if (all_zero_l)
								{
									_mm_storeu_ps(pt.lambdaN, vz0);
									_mm_storeu_ps(pt.lambdaF1, vz0);
									_mm_storeu_ps(pt.lambdaF2, vz0);
									if (!all_zero_defer)
										act_b = _mm_or_ps(act_b, _mm_cmplt_ps(vb, vz0));
								}
								else
								{
									const __m128 vl = _mm_setr_ps(ln_p[0][i], ln_p[1][i], ln_p[2][i], ln_p[3][i]);
									const __m128 vf1 = _mm_setr_ps(lf1_p[0][i], lf1_p[1][i], lf1_p[2][i], lf1_p[3][i]);
									const __m128 vf2 = _mm_setr_ps(lf2_p[0][i], lf2_p[1][i], lf2_p[2][i], lf2_p[3][i]);
									_mm_storeu_ps(pt.lambdaN, vl);
									_mm_storeu_ps(pt.lambdaF1, vf1);
									_mm_storeu_ps(pt.lambdaF2, vf2);
									ln_or = _mm_or_si128(ln_or, _mm_castps_si128(vl));
									lf_or = _mm_or_si128(lf_or, _mm_or_si128(_mm_castps_si128(vf1), _mm_castps_si128(vf2)));
									act_b = _mm_or_ps(act_b, _mm_or_ps(_mm_cmplt_ps(vb, vz0), _mm_and_ps(_mm_cmpgt_ps(vb, vz0), _mm_cmpgt_ps(vl, vz0))));
								}
								auto st_arm = [&](uint32 off, uint16 *dst)
								{
									PlayForgeStore4U16(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
								};
								auto st_arm_neg = [&](uint32 off, uint16 *dst)
								{
									PlayForgeStore4U16Neg(dst, gsrcs[0]->r1xN_x[off + i], gsrcs[1]->r1xN_x[off + i], gsrcs[2]->r1xN_x[off + i], gsrcs[3]->r1xN_x[off + i]);
								};
								if (c_is_sd)
								{
									st_arm_neg(12u, pt.r1xN_x);  st_arm_neg(16u, pt.r1xN_y);  st_arm_neg(20u, pt.r1xN_z);
									st_arm_neg(36u, pt.r1xT1_x); st_arm_neg(40u, pt.r1xT1_y); st_arm_neg(44u, pt.r1xT1_z);
									st_arm_neg(60u, pt.r1xT2_x); st_arm_neg(64u, pt.r1xT2_y); st_arm_neg(68u, pt.r1xT2_z);
								}
								else
								{
									st_arm(0u,  pt.r1xN_x);  st_arm(4u,  pt.r1xN_y);  st_arm(8u,  pt.r1xN_z);
									st_arm(24u, pt.r1xT1_x); st_arm(28u, pt.r1xT1_y); st_arm(32u, pt.r1xT1_z);
									st_arm(48u, pt.r1xT2_x); st_arm(52u, pt.r1xT2_y); st_arm(56u, pt.r1xT2_z);
								}
								if (c_is_dd)
								{
									st_arm(12u, pt.r2xN_x);  st_arm(16u, pt.r2xN_y);  st_arm(20u, pt.r2xN_z);
									st_arm(36u, pt.r2xT1_x); st_arm(40u, pt.r2xT1_y); st_arm(44u, pt.r2xT1_z);
									st_arm(60u, pt.r2xT2_x); st_arm(64u, pt.r2xT2_y); st_arm(68u, pt.r2xT2_z);
								}
							}
							batch.allZeroBias = is_all_zero_bits(bo) ? 1u : 0u;
							batch.allNoActiveBias = (all_zero_defer || _mm_movemask_ps(act_b) == 0) ? 1u : 0u;
							if (!all_zero_l)
							{
								known_any_n = !is_all_zero_bits(ln_or);
								known_any_f = !is_all_zero_bits(lf_or);
							}
						}
						if (known_any_n || known_any_f)
						{
							PlayForgeWarmStartSimdBatch4IsoCore(batch, bpts, sb_mut, inWarmStartImpulseRatio, known_any_n, known_any_f);
						}
						else
						{
							batch.lastConvStamp = 0u;
							batch.dirtyLaneMask = 0u;
						}
#endif
						iso_p_cur += max_np;
						continue;
					}
					else
#endif
					if (all_full_dyndyn || all_full_dynstat || all_full_statdyn)
					{
						{
						batch.allPoseStatic = all_lanes_still ? 1u : 0u;
						const ContactConstraint *srcs[cSimdW];
						uint32 bi1[cSimdW], bi2[cSimdW];
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
							if (IsCompactConstraint(orig_idx[k]))
								MaterializeCompactIsoToFull(orig_idx[k]);
#endif
							const ContactConstraint &src = GetFullConstraint(orig_idx[k]);
							srcs[lane] = &src;
							bi1[lane] = all_full_statdyn ? k_b2[k] : k_b1[k];
							bi2[lane] = all_full_dyndyn ? k_b2[k] : dummy_static_idx;
							batch.bodyIdx1[lane] = bi1[lane];
							batch.bodyIdx2[lane] = bi2[lane];
							batch.cachedPtBase[lane] = static_cast<void *>(src.mContactPoints[0].mContactPoint);
							batch.laneNumPoints[lane] = uint8(max_np);
						}
						constexpr uint8 cFullMask = (cSimdW == 8u) ? 0xFFu : 0x0Fu;
						batch.dynMask1 = cFullMask;
						batch.dynMask2 = all_full_dyndyn ? cFullMask : 0u;
						batch.hasFriction = 1u;

#if defined(__AVX2__)
						if (all_full_statdyn)
						{
							PlayForgePackIsoNormalsMuTangents8<true>(
								&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
								&srcs[4]->mWorldSpaceNormal.x, &srcs[5]->mWorldSpaceNormal.x, &srcs[6]->mWorldSpaceNormal.x, &srcs[7]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
							PlayForgeStore8Floats(batch.invM1,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2,
								srcs[4]->mInvMass2, srcs[5]->mInvMass2, srcs[6]->mInvMass2, srcs[7]->mInvMass2);
							PlayForgeStore8Floats(batch.invI1,
								sb_mut[bi1[0]].mIsoInvI * srcs[0]->mInvInertiaScale2, sb_mut[bi1[1]].mIsoInvI * srcs[1]->mInvInertiaScale2,
								sb_mut[bi1[2]].mIsoInvI * srcs[2]->mInvInertiaScale2, sb_mut[bi1[3]].mIsoInvI * srcs[3]->mInvInertiaScale2,
								sb_mut[bi1[4]].mIsoInvI * srcs[4]->mInvInertiaScale2, sb_mut[bi1[5]].mIsoInvI * srcs[5]->mInvInertiaScale2,
								sb_mut[bi1[6]].mIsoInvI * srcs[6]->mInvInertiaScale2, sb_mut[bi1[7]].mIsoInvI * srcs[7]->mInvInertiaScale2);
						}
						else
						{
							PlayForgePackIsoNormalsMuTangents8<false>(
								&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
								&srcs[4]->mWorldSpaceNormal.x, &srcs[5]->mWorldSpaceNormal.x, &srcs[6]->mWorldSpaceNormal.x, &srcs[7]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
							PlayForgeStore8Floats(batch.invM1,
								srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1,
								srcs[4]->mInvMass1, srcs[5]->mInvMass1, srcs[6]->mInvMass1, srcs[7]->mInvMass1);
							PlayForgeStore8Floats(batch.invI1,
								sb_mut[bi1[0]].mIsoInvI * srcs[0]->mInvInertiaScale1, sb_mut[bi1[1]].mIsoInvI * srcs[1]->mInvInertiaScale1,
								sb_mut[bi1[2]].mIsoInvI * srcs[2]->mInvInertiaScale1, sb_mut[bi1[3]].mIsoInvI * srcs[3]->mInvInertiaScale1,
								sb_mut[bi1[4]].mIsoInvI * srcs[4]->mInvInertiaScale1, sb_mut[bi1[5]].mIsoInvI * srcs[5]->mInvInertiaScale1,
								sb_mut[bi1[6]].mIsoInvI * srcs[6]->mInvInertiaScale1, sb_mut[bi1[7]].mIsoInvI * srcs[7]->mInvInertiaScale1);
						}
						if (all_full_dyndyn)
						{
							PlayForgeStore8Floats(batch.invM2,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2,
								srcs[4]->mInvMass2, srcs[5]->mInvMass2, srcs[6]->mInvMass2, srcs[7]->mInvMass2);
							PlayForgeStore8Floats(batch.invI2,
								sb_mut[bi2[0]].mIsoInvI * srcs[0]->mInvInertiaScale2, sb_mut[bi2[1]].mIsoInvI * srcs[1]->mInvInertiaScale2,
								sb_mut[bi2[2]].mIsoInvI * srcs[2]->mInvInertiaScale2, sb_mut[bi2[3]].mIsoInvI * srcs[3]->mInvInertiaScale2,
								sb_mut[bi2[4]].mIsoInvI * srcs[4]->mInvInertiaScale2, sb_mut[bi2[5]].mIsoInvI * srcs[5]->mInvInertiaScale2,
								sb_mut[bi2[6]].mIsoInvI * srcs[6]->mInvInertiaScale2, sb_mut[bi2[7]].mIsoInvI * srcs[7]->mInvInertiaScale2);
						}
						else
						{
							_mm256_storeu_ps(batch.invM2, _mm256_setzero_ps());
							_mm256_storeu_ps(batch.invI2, _mm256_setzero_ps());
						}

						for (uint32 i = 0; i < max_np; ++i)
						{
							const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
							const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
							const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
							const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
							const WorldContactPoint &w4 = srcs[4]->mContactPoints[i];
							const WorldContactPoint &w5 = srcs[5]->mContactPoints[i];
							const WorldContactPoint &w6 = srcs[6]->mContactPoints[i];
							const WorldContactPoint &w7 = srcs[7]->mContactPoints[i];
							PlayForgeSimdPointIso &pt = bpts[i];

							PlayForgeStore8Floats(pt.effMassN,
								w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass,
								w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass,
								w4.mNonPenetrationConstraint.mEffectiveMass, w5.mNonPenetrationConstraint.mEffectiveMass,
								w6.mNonPenetrationConstraint.mEffectiveMass, w7.mNonPenetrationConstraint.mEffectiveMass);
							PlayForgeStore8Floats(pt.biasN,
								w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w4.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w5.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w6.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w7.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
							PlayForgeStore8Floats(pt.lambdaN,
								w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda,
								w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda,
								w4.mNonPenetrationConstraint.mTotalLambda, w5.mNonPenetrationConstraint.mTotalLambda,
								w6.mNonPenetrationConstraint.mTotalLambda, w7.mNonPenetrationConstraint.mTotalLambda);
							PlayForgeStore8Floats(pt.effMassF1,
								w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass,
								w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass,
								w4.mFrictionConstraint1.mEffectiveMass, w5.mFrictionConstraint1.mEffectiveMass,
								w6.mFrictionConstraint1.mEffectiveMass, w7.mFrictionConstraint1.mEffectiveMass);
							PlayForgeStore8Floats(pt.lambdaF1,
								w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda,
								w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda,
								w4.mFrictionConstraint1.mTotalLambda, w5.mFrictionConstraint1.mTotalLambda,
								w6.mFrictionConstraint1.mTotalLambda, w7.mFrictionConstraint1.mTotalLambda);
							PlayForgeStore8Floats(pt.effMassF2,
								w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass,
								w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass,
								w4.mFrictionConstraint2.mEffectiveMass, w5.mFrictionConstraint2.mEffectiveMass,
								w6.mFrictionConstraint2.mEffectiveMass, w7.mFrictionConstraint2.mEffectiveMass);
							PlayForgeStore8Floats(pt.lambdaF2,
								w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda,
								w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda,
								w4.mFrictionConstraint2.mTotalLambda, w5.mFrictionConstraint2.mTotalLambda,
								w6.mFrictionConstraint2.mTotalLambda, w7.mFrictionConstraint2.mTotalLambda);

							if (all_full_statdyn)
							{
								PlayForgePackIsoArms8Neg(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									&w4.mNonPenetrationConstraint.mR2xAxis.x, &w5.mNonPenetrationConstraint.mR2xAxis.x,
									&w6.mNonPenetrationConstraint.mR2xAxis.x, &w7.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
								PlayForgePackIsoArms8Neg(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									&w4.mFrictionConstraint1.mR2xAxis.x, &w5.mFrictionConstraint1.mR2xAxis.x,
									&w6.mFrictionConstraint1.mR2xAxis.x, &w7.mFrictionConstraint1.mR2xAxis.x,
									pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
								PlayForgePackIsoArms8Neg(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									&w4.mFrictionConstraint2.mR2xAxis.x, &w5.mFrictionConstraint2.mR2xAxis.x,
									&w6.mFrictionConstraint2.mR2xAxis.x, &w7.mFrictionConstraint2.mR2xAxis.x,
									pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							}
							else
							{
								PlayForgePackIsoArms8(
									&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x,
									&w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x,
									&w4.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w5.mNonPenetrationConstraint.mR1PlusUxAxis.x,
									&w6.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w7.mNonPenetrationConstraint.mR1PlusUxAxis.x,
									pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
								PlayForgePackIsoArms8(
									&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x,
									&w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x,
									&w4.mFrictionConstraint1.mR1PlusUxAxis.x, &w5.mFrictionConstraint1.mR1PlusUxAxis.x,
									&w6.mFrictionConstraint1.mR1PlusUxAxis.x, &w7.mFrictionConstraint1.mR1PlusUxAxis.x,
									pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
								PlayForgePackIsoArms8(
									&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x,
									&w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x,
									&w4.mFrictionConstraint2.mR1PlusUxAxis.x, &w5.mFrictionConstraint2.mR1PlusUxAxis.x,
									&w6.mFrictionConstraint2.mR1PlusUxAxis.x, &w7.mFrictionConstraint2.mR1PlusUxAxis.x,
									pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							}

							if (all_full_dyndyn)
							{
								PlayForgePackIsoArms8(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									&w4.mNonPenetrationConstraint.mR2xAxis.x, &w5.mNonPenetrationConstraint.mR2xAxis.x,
									&w6.mNonPenetrationConstraint.mR2xAxis.x, &w7.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
								PlayForgePackIsoArms8(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									&w4.mFrictionConstraint1.mR2xAxis.x, &w5.mFrictionConstraint1.mR2xAxis.x,
									&w6.mFrictionConstraint1.mR2xAxis.x, &w7.mFrictionConstraint1.mR2xAxis.x,
									pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
								PlayForgePackIsoArms8(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									&w4.mFrictionConstraint2.mR2xAxis.x, &w5.mFrictionConstraint2.mR2xAxis.x,
									&w6.mFrictionConstraint2.mR2xAxis.x, &w7.mFrictionConstraint2.mR2xAxis.x,
									pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
							}
						}
#elif defined(__aarch64__)
						PlayForgePackIsoNormalsMuTangents4(
							&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
							batch.nx, batch.ny, batch.nz, batch.mu,
							batch.t1x, batch.t1y, batch.t1z,
							batch.t2x, batch.t2y, batch.t2z);
						PlayForgeStore4Floats(batch.invM1,
							srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1);
						PlayForgeStore4Floats(batch.invI1,
							sb_mut[bi1[0]].mIsoInvI * srcs[0]->mInvInertiaScale1, sb_mut[bi1[1]].mIsoInvI * srcs[1]->mInvInertiaScale1,
							sb_mut[bi1[2]].mIsoInvI * srcs[2]->mInvInertiaScale1, sb_mut[bi1[3]].mIsoInvI * srcs[3]->mInvInertiaScale1);
						if (all_full_dyndyn)
						{
							PlayForgeStore4Floats(batch.invM2,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
							PlayForgeStore4Floats(batch.invI2,
								sb_mut[bi2[0]].mIsoInvI * srcs[0]->mInvInertiaScale2, sb_mut[bi2[1]].mIsoInvI * srcs[1]->mInvInertiaScale2,
								sb_mut[bi2[2]].mIsoInvI * srcs[2]->mInvInertiaScale2, sb_mut[bi2[3]].mIsoInvI * srcs[3]->mInvInertiaScale2);
						}
						else
						{
							const float32x4_t vz = vdupq_n_f32(0.0f);
							vst1q_f32(batch.invM2, vz);
							vst1q_f32(batch.invI2, vz);
						}

						for (uint32 i = 0; i < max_np; ++i)
						{
							const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
							const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
							const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
							const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
							PlayForgeSimdPointIso &pt = bpts[i];

							PlayForgeStore4Floats(pt.effMassN,
								w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass,
								w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass);
							PlayForgeStore4Floats(pt.biasN,
								w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
							PlayForgeStore4Floats(pt.lambdaN,
								w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda,
								w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF1,
								w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass,
								w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF1,
								w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda,
								w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF2,
								w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass,
								w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF2,
								w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda,
								w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda);

							PlayForgePackIsoArms4(
								&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
							PlayForgePackIsoArms4(
								&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x,
								pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
							PlayForgePackIsoArms4(
								&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x,
								pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);

							if (all_full_dyndyn)
							{
								PlayForgePackIsoArms4(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
							}
						}
#elif defined(PLAYFORGE_SIMD_SOLVER_FP32)
						if (all_full_statdyn)
						{
							PlayForgePackIsoNormalsMuTangents4<true>(
								&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
							PlayForgeStore4Floats(batch.invM1,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
							PlayForgeStore4Floats(batch.invI1,
								sb_mut[bi1[0]].mIsoInvI * srcs[0]->mInvInertiaScale2, sb_mut[bi1[1]].mIsoInvI * srcs[1]->mInvInertiaScale2,
								sb_mut[bi1[2]].mIsoInvI * srcs[2]->mInvInertiaScale2, sb_mut[bi1[3]].mIsoInvI * srcs[3]->mInvInertiaScale2);
						}
						else
						{
							PlayForgePackIsoNormalsMuTangents4<false>(
								&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
							PlayForgeStore4Floats(batch.invM1,
								srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1);
							PlayForgeStore4Floats(batch.invI1,
								sb_mut[bi1[0]].mIsoInvI * srcs[0]->mInvInertiaScale1, sb_mut[bi1[1]].mIsoInvI * srcs[1]->mInvInertiaScale1,
								sb_mut[bi1[2]].mIsoInvI * srcs[2]->mInvInertiaScale1, sb_mut[bi1[3]].mIsoInvI * srcs[3]->mInvInertiaScale1);
						}
						if (all_full_dyndyn)
						{
							PlayForgeStore4Floats(batch.invM2,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
							PlayForgeStore4Floats(batch.invI2,
								sb_mut[bi2[0]].mIsoInvI * srcs[0]->mInvInertiaScale2, sb_mut[bi2[1]].mIsoInvI * srcs[1]->mInvInertiaScale2,
								sb_mut[bi2[2]].mIsoInvI * srcs[2]->mInvInertiaScale2, sb_mut[bi2[3]].mIsoInvI * srcs[3]->mInvInertiaScale2);
						}
						else
						{
							const __m128 vz = _mm_setzero_ps();
							_mm_storeu_ps(batch.invM2, vz);
							_mm_storeu_ps(batch.invI2, vz);
						}

						for (uint32 i = 0; i < max_np; ++i)
						{
							const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
							const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
							const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
							const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
							PlayForgeSimdPointIso &pt = bpts[i];

							PlayForgeStore4Floats(pt.effMassN,
								w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass,
								w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass);
							PlayForgeStore4Floats(pt.biasN,
								w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
							PlayForgeStore4Floats(pt.lambdaN,
								w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda,
								w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF1,
								w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass,
								w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF1,
								w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda,
								w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF2,
								w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass,
								w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF2,
								w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda,
								w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda);

							if (all_full_statdyn)
							{
								PlayForgePackIsoArms4Neg(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
								PlayForgePackIsoArms4Neg(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
								PlayForgePackIsoArms4Neg(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							}
							else
							{
								PlayForgePackIsoArms4(
									&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x,
									&w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x,
									pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x,
									&w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x,
									pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x,
									&w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x,
									pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							}

							if (all_full_dyndyn)
							{
								PlayForgePackIsoArms4(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
							}
						}
#endif
						}
					}
					else
					{
						std::memset(bpts, 0, sizeof(PlayForgeSimdPointIso) * max_np);

						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = iso_groups[g][lane];
							if (k == cSimdPadLane)
							{
								batch.cachedPtBase[lane] = nullptr;
								batch.laneNumPoints[lane] = 0;
								batch.bodyIdx1[lane] = dummy_static_idx;
								batch.bodyIdx2[lane] = dummy_static_idx;
								batch.invM1[lane] = 0.0f;
								batch.invM2[lane] = 0.0f;
								batch.invI1[lane] = 0.0f;
								batch.invI2[lane] = 0.0f;
								batch.mu[lane] = 0.0f;
								batch.nx[lane] = 0.0f; batch.ny[lane] = 0.0f; batch.nz[lane] = 0.0f;
								batch.t1x[lane] = 0.0f; batch.t1y[lane] = 0.0f; batch.t1z[lane] = 0.0f;
								batch.t2x[lane] = 0.0f; batch.t2y[lane] = 0.0f; batch.t2z[lane] = 0.0f;
								continue;
							}
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
							if (IsCompactConstraint(orig_idx[k]))
								MaterializeCompactIsoToFull(orig_idx[k]);
#endif
							const ContactConstraint &src = GetFullConstraint(orig_idx[k]);
							const uint32 np = k_np[k];
							batch.cachedPtBase[lane] = (np > 0) ? static_cast<void *>(src.mContactPoints[0].mContactPoint) : nullptr;
							batch.laneNumPoints[lane] = uint8(np);

							const uint8 pt_k = k_pair_type[k];
							const uint32 b1_k = k_b1[k];
							const uint32 b2_k = k_b2[k];
							const bool dyn1 = (pt_k == 0 || pt_k == 1);
							const bool dyn2 = (pt_k == 0 || pt_k == 2);
							batch.bodyIdx1[lane] = dyn1 ? b1_k : dummy_static_idx;
							batch.bodyIdx2[lane] = dyn2 ? b2_k : dummy_static_idx;
							if (dyn1) batch.dynMask1 |= uint8(1u << lane);
							if (dyn2) batch.dynMask2 |= uint8(1u << lane);

							batch.invM1[lane] = dyn1 ? src.mInvMass1 : 0.0f;
							batch.invM2[lane] = dyn2 ? src.mInvMass2 : 0.0f;
							batch.invI1[lane] = dyn1 ? (sb_mut[b1_k].mIsoInvI * src.mInvInertiaScale1) : 0.0f;
							batch.invI2[lane] = dyn2 ? (sb_mut[b2_k].mIsoInvI * src.mInvInertiaScale2) : 0.0f;
							batch.mu[lane] = src.mCombinedFriction;

							Vec3 t1, t2;
							src.GetTangents(t1, t2);
							batch.nx[lane] = src.mWorldSpaceNormal.x;
							batch.ny[lane] = src.mWorldSpaceNormal.y;
							batch.nz[lane] = src.mWorldSpaceNormal.z;
							batch.t1x[lane] = t1.GetX(); batch.t1y[lane] = t1.GetY(); batch.t1z[lane] = t1.GetZ();
							batch.t2x[lane] = t2.GetX(); batch.t2y[lane] = t2.GetY(); batch.t2z[lane] = t2.GetZ();

							for (uint32 i = 0; i < np; ++i)
							{
								const WorldContactPoint &wcp = src.mContactPoints[i];
								const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
								const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
								const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;
								PlayForgeSimdPointIso &pt = bpts[i];

								if (dyn1)
								{
									pt.r1xN_x[lane] = PlayForgePackIsoArmScalar(np_c.mR1PlusUxAxis.x);
									pt.r1xN_y[lane] = PlayForgePackIsoArmScalar(np_c.mR1PlusUxAxis.y);
									pt.r1xN_z[lane] = PlayForgePackIsoArmScalar(np_c.mR1PlusUxAxis.z);
								}
								if (dyn2)
								{
									pt.r2xN_x[lane] = PlayForgePackIsoArmScalar(np_c.mR2xAxis.x);
									pt.r2xN_y[lane] = PlayForgePackIsoArmScalar(np_c.mR2xAxis.y);
									pt.r2xN_z[lane] = PlayForgePackIsoArmScalar(np_c.mR2xAxis.z);
								}
								pt.effMassN[lane] = np_c.mEffectiveMass;
								pt.biasN[lane] = np_c.mSpringPart.GetBias(0.0f);
								pt.lambdaN[lane] = np_c.mTotalLambda;

								if (f1_c.IsActive() || f2_c.IsActive())
								{
									batch.hasFriction = 1;
									if (dyn1)
									{
										pt.r1xT1_x[lane] = PlayForgePackIsoArmScalar(f1_c.mR1PlusUxAxis.x);
										pt.r1xT1_y[lane] = PlayForgePackIsoArmScalar(f1_c.mR1PlusUxAxis.y);
										pt.r1xT1_z[lane] = PlayForgePackIsoArmScalar(f1_c.mR1PlusUxAxis.z);
										pt.r1xT2_x[lane] = PlayForgePackIsoArmScalar(f2_c.mR1PlusUxAxis.x);
										pt.r1xT2_y[lane] = PlayForgePackIsoArmScalar(f2_c.mR1PlusUxAxis.y);
										pt.r1xT2_z[lane] = PlayForgePackIsoArmScalar(f2_c.mR1PlusUxAxis.z);
									}
									if (dyn2)
									{
										pt.r2xT1_x[lane] = PlayForgePackIsoArmScalar(f1_c.mR2xAxis.x);
										pt.r2xT1_y[lane] = PlayForgePackIsoArmScalar(f1_c.mR2xAxis.y);
										pt.r2xT1_z[lane] = PlayForgePackIsoArmScalar(f1_c.mR2xAxis.z);
										pt.r2xT2_x[lane] = PlayForgePackIsoArmScalar(f2_c.mR2xAxis.x);
										pt.r2xT2_y[lane] = PlayForgePackIsoArmScalar(f2_c.mR2xAxis.y);
										pt.r2xT2_z[lane] = PlayForgePackIsoArmScalar(f2_c.mR2xAxis.z);
									}
									pt.effMassF1[lane] = f1_c.mEffectiveMass;
									pt.lambdaF1[lane] = f1_c.mTotalLambda;
									pt.effMassF2[lane] = f2_c.mEffectiveMass;
									pt.lambdaF2[lane] = f2_c.mTotalLambda;
								}
							}
						}
					}

					PlayForgeWarmStartSimdBatchIso(batch, bpts, sb_mut, inWarmStartImpulseRatio);
					iso_p_cur += max_np;
				}

				// 3. Pack & warm-start SIMD general (non-isotropic) batches (PlayForge v7-16: vectorized FP16 + spectral-norm invI + DynStat fast-pack)
				uint32 gen_p_cur = gen_p_base;
				for (uint32 g = 0; g < n_gen_groups; ++g)
				{
					if (do_prefetch && g + 1u < n_gen_groups)
					{
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 nk = gen_groups[g + 1u][lane];
							if (nk != cSimdPadLane)
								PlayForgePrefetch(GetConstraintHeaderPtr(orig_idx[nk]));
						}
					}
					PlayForgeSimdBatchGen &batch = mSimdGenBatches[gen_b_base + g];
					// PlayForge v7-46: Mark dynamic bodies participating in this SIMD general contact batch
					for (uint32 lane = 0; lane < cSimdW; ++lane)
					{
						const uint16 kk = gen_groups[g][lane];
						if (kk != cSimdPadLane)
						{
							const uint8 pt = k_pair_type[kk];
							if (pt == 0u || pt == 1u || pt == 3u) sb_mut[k_b1[kk]].mHasContact = 1u;
							if (pt == 0u || pt == 2u || pt == 4u) sb_mut[k_b2[kk]].mHasContact = 1u;
						}
					}
					const uint32 max_np = gen_group_max_np[g];
					batch.numPoints = uint8(max_np);
					batch.firstPoint = gen_p_cur;
					batch.dynMask1 = 0;
					batch.dynMask2 = 0;
					batch.hasFriction = 0;

					PlayForgeSimdPointGen *bpts = mSimdGenPoints.data() + gen_p_cur;
					bool all_full_dyndyn = false;
					bool all_full_dynstat = false;
					if (use_vec_pack)
					{
						bool ok_dd = true, ok_ds = true;
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = gen_groups[g][lane];
							if (k == cSimdPadLane || k_np[k] != max_np || k_has_f[k] == 0u)
							{
								ok_dd = false;
								ok_ds = false;
								break;
							}
							const uint8 pt = k_pair_type[k];
							if (pt != 0u) ok_dd = false;
							if (pt != 1u) ok_ds = false;
						}
						all_full_dyndyn = ok_dd;
						all_full_dynstat = ok_ds;
					}

#if defined(PLAYFORGE_SIMD_DUAL_FP32)
					if (mSimdUseFp32)
					{
						PlayForgeSimdPointGenFp32 *bpts32 = mSimdGenPointsFp32.data() + gen_p_cur;
						if (all_full_dyndyn || all_full_dynstat)
						{
							const ContactConstraint *srcs[cSimdW];
							uint32 bi1[cSimdW], bi2[cSimdW];
							float s1[cSimdW], is1[cSimdW], s2[cSimdW], is2[cSimdW];
							for (uint32 lane = 0; lane < cSimdW; ++lane)
							{
								const uint16 k = gen_groups[g][lane];
								if (IsCompactConstraint(orig_idx[k]))
									MaterializeCompactIsoToFull(orig_idx[k]);
								ContactConstraint &src = GetFullConstraint(orig_idx[k]);
								if ((src.mQuietStaticMask & 0x80u) != 0u)
									sMaterializeDeferredIsoInvI(src);
								srcs[lane] = &src;
								bi1[lane] = k_b1[k];
								bi2[lane] = all_full_dyndyn ? k_b2[k] : dummy_static_idx;
								batch.bodyIdx1[lane] = bi1[lane];
								batch.bodyIdx2[lane] = bi2[lane];
								batch.cachedPtBase[lane] = static_cast<void *>(src.mContactPoints[0].mContactPoint);
								batch.laneNumPoints[lane] = uint8(max_np);
								const float sc1 = sb_mut[bi1[lane]].mMaxInvI * src.mInvInertiaScale1;
								s1[lane] = sc1;
								is1[lane] = (sc1 > 0.0f) ? (1.0f / sc1) : 0.0f;
								if (all_full_dyndyn)
								{
									const float sc2 = sb_mut[bi2[lane]].mMaxInvI * src.mInvInertiaScale2;
									s2[lane] = sc2;
									is2[lane] = (sc2 > 0.0f) ? (1.0f / sc2) : 0.0f;
								}
							}
							batch.dynMask1 = 0x0Fu;
							batch.dynMask2 = all_full_dyndyn ? 0x0Fu : 0u;
							batch.hasFriction = 1u;

							PlayForgePackIsoNormalsMuTangents4(
								&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
								batch.nx, batch.ny, batch.nz, batch.mu,
								batch.t1x, batch.t1y, batch.t1z,
								batch.t2x, batch.t2y, batch.t2z);
							PlayForgeStore4Floats(batch.invM1, srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1);
#if defined(__aarch64__)
							vst1q_f32(batch.invI1Scale, vld1q_f32(s1));
							const float32x4_t v_is1 = vld1q_f32(is1);
							float32x4_t v_is2 = vdupq_n_f32(0.0f);
							if (all_full_dyndyn)
							{
								PlayForgeStore4Floats(batch.invM2, srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
								vst1q_f32(batch.invI2Scale, vld1q_f32(s2));
								v_is2 = vld1q_f32(is2);
							}
							else
							{
								const float32x4_t vz = vdupq_n_f32(0.0f);
								vst1q_f32(batch.invM2, vz);
								vst1q_f32(batch.invI2Scale, vz);
							}
#else
							_mm_storeu_ps(batch.invI1Scale, _mm_loadu_ps(s1));
							const __m128 v_is1 = _mm_loadu_ps(is1);
							__m128 v_is2 = _mm_setzero_ps();
							if (all_full_dyndyn)
							{
								PlayForgeStore4Floats(batch.invM2, srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
								_mm_storeu_ps(batch.invI2Scale, _mm_loadu_ps(s2));
								v_is2 = _mm_loadu_ps(is2);
							}
							else
							{
								const __m128 vz = _mm_setzero_ps();
								_mm_storeu_ps(batch.invM2, vz);
								_mm_storeu_ps(batch.invI2Scale, vz);
							}
#endif

							for (uint32 i = 0; i < max_np; ++i)
							{
								const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
								const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
								const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
								const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
								PlayForgeSimdPointGenFp32 &pt = bpts32[i];

								PlayForgeStore4Floats(pt.effMassN, w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass, w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass);
								PlayForgeStore4Floats(pt.biasN, w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
								PlayForgeStore4Floats(pt.lambdaN, w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda, w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda);
								PlayForgeStore4Floats(pt.effMassF1, w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass, w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass);
								PlayForgeStore4Floats(pt.lambdaF1, w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda, w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda);
								PlayForgeStore4Floats(pt.effMassF2, w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass, w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass);
								PlayForgeStore4Floats(pt.lambdaF2, w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda, w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda);

								PlayForgePackIsoArms4(&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x, pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
								PlayForgePackScaledArms4(&w0.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w2.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, v_is1, pt.invI1_r1xN_x, pt.invI1_r1xN_y, pt.invI1_r1xN_z);
								PlayForgePackIsoArms4(&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x, &w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x, pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
								PlayForgePackScaledArms4(&w0.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w2.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, v_is1, pt.invI1_r1xT1_x, pt.invI1_r1xT1_y, pt.invI1_r1xT1_z);
								PlayForgePackIsoArms4(&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x, &w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x, pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
								PlayForgePackScaledArms4(&w0.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w2.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, v_is1, pt.invI1_r1xT2_x, pt.invI1_r1xT2_y, pt.invI1_r1xT2_z);

								if (all_full_dyndyn)
								{
									PlayForgePackIsoArms4(&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x, &w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x, pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
									PlayForgePackScaledArms4(&w0.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w1.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w2.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w3.mNonPenetrationConstraint.mInvI2_R2xAxis.x, v_is2, pt.invI2_r2xN_x, pt.invI2_r2xN_y, pt.invI2_r2xN_z);
									PlayForgePackIsoArms4(&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x, &w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x, pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
									PlayForgePackScaledArms4(&w0.mFrictionConstraint1.mInvI2_R2xAxis.x, &w1.mFrictionConstraint1.mInvI2_R2xAxis.x, &w2.mFrictionConstraint1.mInvI2_R2xAxis.x, &w3.mFrictionConstraint1.mInvI2_R2xAxis.x, v_is2, pt.invI2_r2xT1_x, pt.invI2_r2xT1_y, pt.invI2_r2xT1_z);
									PlayForgePackIsoArms4(&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x, &w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x, pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
									PlayForgePackScaledArms4(&w0.mFrictionConstraint2.mInvI2_R2xAxis.x, &w1.mFrictionConstraint2.mInvI2_R2xAxis.x, &w2.mFrictionConstraint2.mInvI2_R2xAxis.x, &w3.mFrictionConstraint2.mInvI2_R2xAxis.x, v_is2, pt.invI2_r2xT2_x, pt.invI2_r2xT2_y, pt.invI2_r2xT2_z);
								}
							}
						}
						else
						{
							std::memset(bpts32, 0, sizeof(PlayForgeSimdPointGenFp32) * max_np);
							for (uint32 lane = 0; lane < cSimdW; ++lane)
							{
								const uint16 k = gen_groups[g][lane];
								if (k == cSimdPadLane)
								{
									batch.cachedPtBase[lane] = nullptr;
									batch.laneNumPoints[lane] = 0;
									batch.bodyIdx1[lane] = dummy_static_idx;
									batch.bodyIdx2[lane] = dummy_static_idx;
									batch.invM1[lane] = 0.0f; batch.invM2[lane] = 0.0f;
									batch.invI1Scale[lane] = 0.0f; batch.invI2Scale[lane] = 0.0f;
									batch.mu[lane] = 0.0f;
									batch.nx[lane] = 0.0f; batch.ny[lane] = 0.0f; batch.nz[lane] = 0.0f;
									batch.t1x[lane] = 0.0f; batch.t1y[lane] = 0.0f; batch.t1z[lane] = 0.0f;
									batch.t2x[lane] = 0.0f; batch.t2y[lane] = 0.0f; batch.t2z[lane] = 0.0f;
									continue;
								}
								if (IsCompactConstraint(orig_idx[k]))
									MaterializeCompactIsoToFull(orig_idx[k]);
								ContactConstraint &src = GetFullConstraint(orig_idx[k]);
								if ((src.mQuietStaticMask & 0x80u) != 0u)
									sMaterializeDeferredIsoInvI(src);
								const uint32 np = k_np[k];
								batch.cachedPtBase[lane] = (np > 0) ? static_cast<void *>(src.mContactPoints[0].mContactPoint) : nullptr;
								batch.laneNumPoints[lane] = uint8(np);
								const uint8 pt_k = k_pair_type[k];
								const uint32 b1_k = k_b1[k], b2_k = k_b2[k];
								const bool dyn1 = (pt_k == 0 || pt_k == 1), dyn2 = (pt_k == 0 || pt_k == 2);
								batch.bodyIdx1[lane] = dyn1 ? b1_k : dummy_static_idx;
								batch.bodyIdx2[lane] = dyn2 ? b2_k : dummy_static_idx;
								if (dyn1) batch.dynMask1 |= uint8(1u << lane);
								if (dyn2) batch.dynMask2 |= uint8(1u << lane);
								batch.invM1[lane] = dyn1 ? src.mInvMass1 : 0.0f;
								batch.invM2[lane] = dyn2 ? src.mInvMass2 : 0.0f;
								const float sc1 = dyn1 ? (sb_mut[b1_k].mMaxInvI * src.mInvInertiaScale1) : 0.0f;
								const float sc2 = dyn2 ? (sb_mut[b2_k].mMaxInvI * src.mInvInertiaScale2) : 0.0f;
								const float is1 = (sc1 > 0.0f) ? (1.0f / sc1) : 0.0f;
								const float is2 = (sc2 > 0.0f) ? (1.0f / sc2) : 0.0f;
								batch.invI1Scale[lane] = sc1; batch.invI2Scale[lane] = sc2;
								batch.mu[lane] = src.mCombinedFriction;
								Vec3 t1, t2;
								src.GetTangents(t1, t2);
								batch.nx[lane] = src.mWorldSpaceNormal.x; batch.ny[lane] = src.mWorldSpaceNormal.y; batch.nz[lane] = src.mWorldSpaceNormal.z;
								batch.t1x[lane] = t1.GetX(); batch.t1y[lane] = t1.GetY(); batch.t1z[lane] = t1.GetZ();
								batch.t2x[lane] = t2.GetX(); batch.t2y[lane] = t2.GetY(); batch.t2z[lane] = t2.GetZ();

								for (uint32 i = 0; i < np; ++i)
								{
									const WorldContactPoint &wcp = src.mContactPoints[i];
									const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
									const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
									const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;
									PlayForgeSimdPointGenFp32 &pt = bpts32[i];
									if (dyn1)
									{
										pt.r1xN_x[lane] = np_c.mR1PlusUxAxis.x; pt.r1xN_y[lane] = np_c.mR1PlusUxAxis.y; pt.r1xN_z[lane] = np_c.mR1PlusUxAxis.z;
										pt.invI1_r1xN_x[lane] = np_c.mInvI1_R1PlusUxAxis.x * is1; pt.invI1_r1xN_y[lane] = np_c.mInvI1_R1PlusUxAxis.y * is1; pt.invI1_r1xN_z[lane] = np_c.mInvI1_R1PlusUxAxis.z * is1;
									}
									if (dyn2)
									{
										pt.r2xN_x[lane] = np_c.mR2xAxis.x; pt.r2xN_y[lane] = np_c.mR2xAxis.y; pt.r2xN_z[lane] = np_c.mR2xAxis.z;
										pt.invI2_r2xN_x[lane] = np_c.mInvI2_R2xAxis.x * is2; pt.invI2_r2xN_y[lane] = np_c.mInvI2_R2xAxis.y * is2; pt.invI2_r2xN_z[lane] = np_c.mInvI2_R2xAxis.z * is2;
									}
									pt.effMassN[lane] = np_c.mEffectiveMass;
									pt.biasN[lane] = np_c.mSpringPart.GetBias(0.0f);
									pt.lambdaN[lane] = np_c.mTotalLambda;
									if (f1_c.IsActive() || f2_c.IsActive())
									{
										batch.hasFriction = 1;
										if (dyn1)
										{
											pt.r1xT1_x[lane] = f1_c.mR1PlusUxAxis.x; pt.r1xT1_y[lane] = f1_c.mR1PlusUxAxis.y; pt.r1xT1_z[lane] = f1_c.mR1PlusUxAxis.z;
											pt.invI1_r1xT1_x[lane] = f1_c.mInvI1_R1PlusUxAxis.x * is1; pt.invI1_r1xT1_y[lane] = f1_c.mInvI1_R1PlusUxAxis.y * is1; pt.invI1_r1xT1_z[lane] = f1_c.mInvI1_R1PlusUxAxis.z * is1;
											pt.r1xT2_x[lane] = f2_c.mR1PlusUxAxis.x; pt.r1xT2_y[lane] = f2_c.mR1PlusUxAxis.y; pt.r1xT2_z[lane] = f2_c.mR1PlusUxAxis.z;
											pt.invI1_r1xT2_x[lane] = f2_c.mInvI1_R1PlusUxAxis.x * is1; pt.invI1_r1xT2_y[lane] = f2_c.mInvI1_R1PlusUxAxis.y * is1; pt.invI1_r1xT2_z[lane] = f2_c.mInvI1_R1PlusUxAxis.z * is1;
										}
										if (dyn2)
										{
											pt.r2xT1_x[lane] = f1_c.mR2xAxis.x; pt.r2xT1_y[lane] = f1_c.mR2xAxis.y; pt.r2xT1_z[lane] = f1_c.mR2xAxis.z;
											pt.invI2_r2xT1_x[lane] = f1_c.mInvI2_R2xAxis.x * is2; pt.invI2_r2xT1_y[lane] = f1_c.mInvI2_R2xAxis.y * is2; pt.invI2_r2xT1_z[lane] = f1_c.mInvI2_R2xAxis.z * is2;
											pt.r2xT2_x[lane] = f2_c.mR2xAxis.x; pt.r2xT2_y[lane] = f2_c.mR2xAxis.y; pt.r2xT2_z[lane] = f2_c.mR2xAxis.z;
											pt.invI2_r2xT2_x[lane] = f2_c.mInvI2_R2xAxis.x * is2; pt.invI2_r2xT2_y[lane] = f2_c.mInvI2_R2xAxis.y * is2; pt.invI2_r2xT2_z[lane] = f2_c.mInvI2_R2xAxis.z * is2;
										}
										pt.effMassF1[lane] = f1_c.mEffectiveMass; pt.lambdaF1[lane] = f1_c.mTotalLambda;
										pt.effMassF2[lane] = f2_c.mEffectiveMass; pt.lambdaF2[lane] = f2_c.mTotalLambda;
									}
								}
							}
						}
						PlayForgeWarmStartSimdBatchGen(batch, bpts32, sb_mut, inWarmStartImpulseRatio);
						gen_p_cur += max_np;
						continue;
					}
#endif

					if (all_full_dyndyn || all_full_dynstat)
					{
						const ContactConstraint *srcs[cSimdW];
						uint32 bi1[cSimdW], bi2[cSimdW];
						float s1[cSimdW], is1[cSimdW], s2[cSimdW], is2[cSimdW];
						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = gen_groups[g][lane];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
							if (IsCompactConstraint(orig_idx[k]))
								MaterializeCompactIsoToFull(orig_idx[k]);
#endif
							ContactConstraint &src = GetFullConstraint(orig_idx[k]);
							if ((src.mQuietStaticMask & 0x80u) != 0u)
								sMaterializeDeferredIsoInvI(src);
							srcs[lane] = &src;
							bi1[lane] = k_b1[k];
							bi2[lane] = all_full_dyndyn ? k_b2[k] : dummy_static_idx;
							batch.bodyIdx1[lane] = bi1[lane];
							batch.bodyIdx2[lane] = bi2[lane];
							batch.cachedPtBase[lane] = static_cast<void *>(src.mContactPoints[0].mContactPoint);
							batch.laneNumPoints[lane] = uint8(max_np);
							const float sc1 = sb_mut[bi1[lane]].mMaxInvI * src.mInvInertiaScale1;
							s1[lane] = sc1;
							is1[lane] = (sc1 > 0.0f) ? (1.0f / sc1) : 0.0f;
							if (all_full_dyndyn)
							{
								const float sc2 = sb_mut[bi2[lane]].mMaxInvI * src.mInvInertiaScale2;
								s2[lane] = sc2;
								is2[lane] = (sc2 > 0.0f) ? (1.0f / sc2) : 0.0f;
							}
						}
						constexpr uint8 cFullMask = (cSimdW == 8u) ? 0xFFu : 0x0Fu;
						batch.dynMask1 = cFullMask;
						batch.dynMask2 = all_full_dyndyn ? cFullMask : 0u;
						batch.hasFriction = 1u;

#if defined(__AVX2__)
						PlayForgePackIsoNormalsMuTangents8(
							&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
							&srcs[4]->mWorldSpaceNormal.x, &srcs[5]->mWorldSpaceNormal.x, &srcs[6]->mWorldSpaceNormal.x, &srcs[7]->mWorldSpaceNormal.x,
							batch.nx, batch.ny, batch.nz, batch.mu,
							batch.t1x, batch.t1y, batch.t1z,
							batch.t2x, batch.t2y, batch.t2z);
						PlayForgeStore8Floats(batch.invM1,
							srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1,
							srcs[4]->mInvMass1, srcs[5]->mInvMass1, srcs[6]->mInvMass1, srcs[7]->mInvMass1);
						_mm256_storeu_ps(batch.invI1Scale, _mm256_loadu_ps(s1));
						const __m256 v_is1 = _mm256_loadu_ps(is1);
						__m256 v_is2 = _mm256_setzero_ps();
						if (all_full_dyndyn)
						{
							PlayForgeStore8Floats(batch.invM2,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2,
								srcs[4]->mInvMass2, srcs[5]->mInvMass2, srcs[6]->mInvMass2, srcs[7]->mInvMass2);
							_mm256_storeu_ps(batch.invI2Scale, _mm256_loadu_ps(s2));
							v_is2 = _mm256_loadu_ps(is2);
						}
						else
						{
							_mm256_storeu_ps(batch.invM2, _mm256_setzero_ps());
							_mm256_storeu_ps(batch.invI2Scale, _mm256_setzero_ps());
						}

						for (uint32 i = 0; i < max_np; ++i)
						{
							const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
							const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
							const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
							const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
							const WorldContactPoint &w4 = srcs[4]->mContactPoints[i];
							const WorldContactPoint &w5 = srcs[5]->mContactPoints[i];
							const WorldContactPoint &w6 = srcs[6]->mContactPoints[i];
							const WorldContactPoint &w7 = srcs[7]->mContactPoints[i];
							PlayForgeSimdPointGen &pt = bpts[i];

							PlayForgeStore8Floats(pt.effMassN,
								w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass,
								w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass,
								w4.mNonPenetrationConstraint.mEffectiveMass, w5.mNonPenetrationConstraint.mEffectiveMass,
								w6.mNonPenetrationConstraint.mEffectiveMass, w7.mNonPenetrationConstraint.mEffectiveMass);
							PlayForgeStore8Floats(pt.biasN,
								w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w4.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w5.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w6.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w7.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
							PlayForgeStore8Floats(pt.lambdaN,
								w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda,
								w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda,
								w4.mNonPenetrationConstraint.mTotalLambda, w5.mNonPenetrationConstraint.mTotalLambda,
								w6.mNonPenetrationConstraint.mTotalLambda, w7.mNonPenetrationConstraint.mTotalLambda);
							PlayForgeStore8Floats(pt.effMassF1,
								w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass,
								w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass,
								w4.mFrictionConstraint1.mEffectiveMass, w5.mFrictionConstraint1.mEffectiveMass,
								w6.mFrictionConstraint1.mEffectiveMass, w7.mFrictionConstraint1.mEffectiveMass);
							PlayForgeStore8Floats(pt.lambdaF1,
								w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda,
								w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda,
								w4.mFrictionConstraint1.mTotalLambda, w5.mFrictionConstraint1.mTotalLambda,
								w6.mFrictionConstraint1.mTotalLambda, w7.mFrictionConstraint1.mTotalLambda);
							PlayForgeStore8Floats(pt.effMassF2,
								w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass,
								w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass,
								w4.mFrictionConstraint2.mEffectiveMass, w5.mFrictionConstraint2.mEffectiveMass,
								w6.mFrictionConstraint2.mEffectiveMass, w7.mFrictionConstraint2.mEffectiveMass);
							PlayForgeStore8Floats(pt.lambdaF2,
								w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda,
								w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda,
								w4.mFrictionConstraint2.mTotalLambda, w5.mFrictionConstraint2.mTotalLambda,
								w6.mFrictionConstraint2.mTotalLambda, w7.mFrictionConstraint2.mTotalLambda);

							PlayForgePackIsoArms8(
								&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								&w4.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w5.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								&w6.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w7.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
							PlayForgePackScaledArms8(
								&w0.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								&w4.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w5.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								&w6.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w7.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xN_x, pt.invI1_r1xN_y, pt.invI1_r1xN_z);
							PlayForgePackIsoArms8(
								&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x,
								&w4.mFrictionConstraint1.mR1PlusUxAxis.x, &w5.mFrictionConstraint1.mR1PlusUxAxis.x,
								&w6.mFrictionConstraint1.mR1PlusUxAxis.x, &w7.mFrictionConstraint1.mR1PlusUxAxis.x,
								pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
							PlayForgePackScaledArms8(
								&w0.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								&w4.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w5.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								&w6.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w7.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xT1_x, pt.invI1_r1xT1_y, pt.invI1_r1xT1_z);
							PlayForgePackIsoArms8(
								&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x,
								&w4.mFrictionConstraint2.mR1PlusUxAxis.x, &w5.mFrictionConstraint2.mR1PlusUxAxis.x,
								&w6.mFrictionConstraint2.mR1PlusUxAxis.x, &w7.mFrictionConstraint2.mR1PlusUxAxis.x,
								pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							PlayForgePackScaledArms8(
								&w0.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								&w4.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w5.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								&w6.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w7.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xT2_x, pt.invI1_r1xT2_y, pt.invI1_r1xT2_z);

							if (all_full_dyndyn)
							{
								PlayForgePackIsoArms8(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									&w4.mNonPenetrationConstraint.mR2xAxis.x, &w5.mNonPenetrationConstraint.mR2xAxis.x,
									&w6.mNonPenetrationConstraint.mR2xAxis.x, &w7.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
								PlayForgePackScaledArms8(
									&w0.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w1.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									&w2.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w3.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									&w4.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w5.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									&w6.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w7.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xN_x, pt.invI2_r2xN_y, pt.invI2_r2xN_z);
								PlayForgePackIsoArms8(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									&w4.mFrictionConstraint1.mR2xAxis.x, &w5.mFrictionConstraint1.mR2xAxis.x,
									&w6.mFrictionConstraint1.mR2xAxis.x, &w7.mFrictionConstraint1.mR2xAxis.x,
									pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
								PlayForgePackScaledArms8(
									&w0.mFrictionConstraint1.mInvI2_R2xAxis.x, &w1.mFrictionConstraint1.mInvI2_R2xAxis.x,
									&w2.mFrictionConstraint1.mInvI2_R2xAxis.x, &w3.mFrictionConstraint1.mInvI2_R2xAxis.x,
									&w4.mFrictionConstraint1.mInvI2_R2xAxis.x, &w5.mFrictionConstraint1.mInvI2_R2xAxis.x,
									&w6.mFrictionConstraint1.mInvI2_R2xAxis.x, &w7.mFrictionConstraint1.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xT1_x, pt.invI2_r2xT1_y, pt.invI2_r2xT1_z);
								PlayForgePackIsoArms8(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									&w4.mFrictionConstraint2.mR2xAxis.x, &w5.mFrictionConstraint2.mR2xAxis.x,
									&w6.mFrictionConstraint2.mR2xAxis.x, &w7.mFrictionConstraint2.mR2xAxis.x,
									pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
								PlayForgePackScaledArms8(
									&w0.mFrictionConstraint2.mInvI2_R2xAxis.x, &w1.mFrictionConstraint2.mInvI2_R2xAxis.x,
									&w2.mFrictionConstraint2.mInvI2_R2xAxis.x, &w3.mFrictionConstraint2.mInvI2_R2xAxis.x,
									&w4.mFrictionConstraint2.mInvI2_R2xAxis.x, &w5.mFrictionConstraint2.mInvI2_R2xAxis.x,
									&w6.mFrictionConstraint2.mInvI2_R2xAxis.x, &w7.mFrictionConstraint2.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xT2_x, pt.invI2_r2xT2_y, pt.invI2_r2xT2_z);
							}
						}
#elif defined(__aarch64__)
						PlayForgePackIsoNormalsMuTangents4(
							&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
							batch.nx, batch.ny, batch.nz, batch.mu,
							batch.t1x, batch.t1y, batch.t1z,
							batch.t2x, batch.t2y, batch.t2z);
						PlayForgeStore4Floats(batch.invM1,
							srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1);
						vst1q_f32(batch.invI1Scale, vld1q_f32(s1));
						const float32x4_t v_is1 = vld1q_f32(is1);
						float32x4_t v_is2 = vdupq_n_f32(0.0f);
						if (all_full_dyndyn)
						{
							PlayForgeStore4Floats(batch.invM2,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
							vst1q_f32(batch.invI2Scale, vld1q_f32(s2));
							v_is2 = vld1q_f32(is2);
						}
						else
						{
							const float32x4_t vz = vdupq_n_f32(0.0f);
							vst1q_f32(batch.invM2, vz);
							vst1q_f32(batch.invI2Scale, vz);
						}

						for (uint32 i = 0; i < max_np; ++i)
						{
							const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
							const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
							const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
							const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
							PlayForgeSimdPointGen &pt = bpts[i];

							PlayForgeStore4Floats(pt.effMassN,
								w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass,
								w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass);
							PlayForgeStore4Floats(pt.biasN,
								w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
							PlayForgeStore4Floats(pt.lambdaN,
								w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda,
								w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF1,
								w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass,
								w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF1,
								w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda,
								w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF2,
								w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass,
								w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF2,
								w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda,
								w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda);

							PlayForgePackIsoArms4(
								&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
							PlayForgePackScaledArms4(
								&w0.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xN_x, pt.invI1_r1xN_y, pt.invI1_r1xN_z);
							PlayForgePackIsoArms4(
								&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x,
								pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
							PlayForgePackScaledArms4(
								&w0.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xT1_x, pt.invI1_r1xT1_y, pt.invI1_r1xT1_z);
							PlayForgePackIsoArms4(
								&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x,
								pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							PlayForgePackScaledArms4(
								&w0.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xT2_x, pt.invI1_r1xT2_y, pt.invI1_r1xT2_z);

							if (all_full_dyndyn)
							{
								PlayForgePackIsoArms4(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
								PlayForgePackScaledArms4(
									&w0.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w1.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									&w2.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w3.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xN_x, pt.invI2_r2xN_y, pt.invI2_r2xN_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
								PlayForgePackScaledArms4(
									&w0.mFrictionConstraint1.mInvI2_R2xAxis.x, &w1.mFrictionConstraint1.mInvI2_R2xAxis.x,
									&w2.mFrictionConstraint1.mInvI2_R2xAxis.x, &w3.mFrictionConstraint1.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xT1_x, pt.invI2_r2xT1_y, pt.invI2_r2xT1_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
								PlayForgePackScaledArms4(
									&w0.mFrictionConstraint2.mInvI2_R2xAxis.x, &w1.mFrictionConstraint2.mInvI2_R2xAxis.x,
									&w2.mFrictionConstraint2.mInvI2_R2xAxis.x, &w3.mFrictionConstraint2.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xT2_x, pt.invI2_r2xT2_y, pt.invI2_r2xT2_z);
							}
						}
#elif defined(PLAYFORGE_SIMD_SOLVER_FP32)
						PlayForgePackIsoNormalsMuTangents4(
							&srcs[0]->mWorldSpaceNormal.x, &srcs[1]->mWorldSpaceNormal.x, &srcs[2]->mWorldSpaceNormal.x, &srcs[3]->mWorldSpaceNormal.x,
							batch.nx, batch.ny, batch.nz, batch.mu,
							batch.t1x, batch.t1y, batch.t1z,
							batch.t2x, batch.t2y, batch.t2z);
						PlayForgeStore4Floats(batch.invM1,
							srcs[0]->mInvMass1, srcs[1]->mInvMass1, srcs[2]->mInvMass1, srcs[3]->mInvMass1);
						_mm_storeu_ps(batch.invI1Scale, _mm_loadu_ps(s1));
						const __m128 v_is1 = _mm_loadu_ps(is1);
						__m128 v_is2 = _mm_setzero_ps();
						if (all_full_dyndyn)
						{
							PlayForgeStore4Floats(batch.invM2,
								srcs[0]->mInvMass2, srcs[1]->mInvMass2, srcs[2]->mInvMass2, srcs[3]->mInvMass2);
							_mm_storeu_ps(batch.invI2Scale, _mm_loadu_ps(s2));
							v_is2 = _mm_loadu_ps(is2);
						}
						else
						{
							const __m128 vz = _mm_setzero_ps();
							_mm_storeu_ps(batch.invM2, vz);
							_mm_storeu_ps(batch.invI2Scale, vz);
						}

						for (uint32 i = 0; i < max_np; ++i)
						{
							const WorldContactPoint &w0 = srcs[0]->mContactPoints[i];
							const WorldContactPoint &w1 = srcs[1]->mContactPoints[i];
							const WorldContactPoint &w2 = srcs[2]->mContactPoints[i];
							const WorldContactPoint &w3 = srcs[3]->mContactPoints[i];
							PlayForgeSimdPointGen &pt = bpts[i];

							PlayForgeStore4Floats(pt.effMassN,
								w0.mNonPenetrationConstraint.mEffectiveMass, w1.mNonPenetrationConstraint.mEffectiveMass,
								w2.mNonPenetrationConstraint.mEffectiveMass, w3.mNonPenetrationConstraint.mEffectiveMass);
							PlayForgeStore4Floats(pt.biasN,
								w0.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w1.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f),
								w2.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f), w3.mNonPenetrationConstraint.mSpringPart.GetBias(0.0f));
							PlayForgeStore4Floats(pt.lambdaN,
								w0.mNonPenetrationConstraint.mTotalLambda, w1.mNonPenetrationConstraint.mTotalLambda,
								w2.mNonPenetrationConstraint.mTotalLambda, w3.mNonPenetrationConstraint.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF1,
								w0.mFrictionConstraint1.mEffectiveMass, w1.mFrictionConstraint1.mEffectiveMass,
								w2.mFrictionConstraint1.mEffectiveMass, w3.mFrictionConstraint1.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF1,
								w0.mFrictionConstraint1.mTotalLambda, w1.mFrictionConstraint1.mTotalLambda,
								w2.mFrictionConstraint1.mTotalLambda, w3.mFrictionConstraint1.mTotalLambda);
							PlayForgeStore4Floats(pt.effMassF2,
								w0.mFrictionConstraint2.mEffectiveMass, w1.mFrictionConstraint2.mEffectiveMass,
								w2.mFrictionConstraint2.mEffectiveMass, w3.mFrictionConstraint2.mEffectiveMass);
							PlayForgeStore4Floats(pt.lambdaF2,
								w0.mFrictionConstraint2.mTotalLambda, w1.mFrictionConstraint2.mTotalLambda,
								w2.mFrictionConstraint2.mTotalLambda, w3.mFrictionConstraint2.mTotalLambda);

							PlayForgePackIsoArms4(
								&w0.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mR1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mR1PlusUxAxis.x,
								pt.r1xN_x, pt.r1xN_y, pt.r1xN_z);
							PlayForgePackScaledArms4(
								&w0.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w1.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								&w2.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x, &w3.mNonPenetrationConstraint.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xN_x, pt.invI1_r1xN_y, pt.invI1_r1xN_z);
							PlayForgePackIsoArms4(
								&w0.mFrictionConstraint1.mR1PlusUxAxis.x, &w1.mFrictionConstraint1.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mR1PlusUxAxis.x, &w3.mFrictionConstraint1.mR1PlusUxAxis.x,
								pt.r1xT1_x, pt.r1xT1_y, pt.r1xT1_z);
							PlayForgePackScaledArms4(
								&w0.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								&w2.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint1.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xT1_x, pt.invI1_r1xT1_y, pt.invI1_r1xT1_z);
							PlayForgePackIsoArms4(
								&w0.mFrictionConstraint2.mR1PlusUxAxis.x, &w1.mFrictionConstraint2.mR1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mR1PlusUxAxis.x, &w3.mFrictionConstraint2.mR1PlusUxAxis.x,
								pt.r1xT2_x, pt.r1xT2_y, pt.r1xT2_z);
							PlayForgePackScaledArms4(
								&w0.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w1.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								&w2.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x, &w3.mFrictionConstraint2.mInvI1_R1PlusUxAxis.x,
								v_is1, pt.invI1_r1xT2_x, pt.invI1_r1xT2_y, pt.invI1_r1xT2_z);

							if (all_full_dyndyn)
							{
								PlayForgePackIsoArms4(
									&w0.mNonPenetrationConstraint.mR2xAxis.x, &w1.mNonPenetrationConstraint.mR2xAxis.x,
									&w2.mNonPenetrationConstraint.mR2xAxis.x, &w3.mNonPenetrationConstraint.mR2xAxis.x,
									pt.r2xN_x, pt.r2xN_y, pt.r2xN_z);
								PlayForgePackScaledArms4(
									&w0.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w1.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									&w2.mNonPenetrationConstraint.mInvI2_R2xAxis.x, &w3.mNonPenetrationConstraint.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xN_x, pt.invI2_r2xN_y, pt.invI2_r2xN_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint1.mR2xAxis.x, &w1.mFrictionConstraint1.mR2xAxis.x,
									&w2.mFrictionConstraint1.mR2xAxis.x, &w3.mFrictionConstraint1.mR2xAxis.x,
									pt.r2xT1_x, pt.r2xT1_y, pt.r2xT1_z);
								PlayForgePackScaledArms4(
									&w0.mFrictionConstraint1.mInvI2_R2xAxis.x, &w1.mFrictionConstraint1.mInvI2_R2xAxis.x,
									&w2.mFrictionConstraint1.mInvI2_R2xAxis.x, &w3.mFrictionConstraint1.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xT1_x, pt.invI2_r2xT1_y, pt.invI2_r2xT1_z);
								PlayForgePackIsoArms4(
									&w0.mFrictionConstraint2.mR2xAxis.x, &w1.mFrictionConstraint2.mR2xAxis.x,
									&w2.mFrictionConstraint2.mR2xAxis.x, &w3.mFrictionConstraint2.mR2xAxis.x,
									pt.r2xT2_x, pt.r2xT2_y, pt.r2xT2_z);
								PlayForgePackScaledArms4(
									&w0.mFrictionConstraint2.mInvI2_R2xAxis.x, &w1.mFrictionConstraint2.mInvI2_R2xAxis.x,
									&w2.mFrictionConstraint2.mInvI2_R2xAxis.x, &w3.mFrictionConstraint2.mInvI2_R2xAxis.x,
									v_is2, pt.invI2_r2xT2_x, pt.invI2_r2xT2_y, pt.invI2_r2xT2_z);
							}
						}
#endif
					}
					else
					{
						std::memset(bpts, 0, sizeof(PlayForgeSimdPointGen) * max_np);

						for (uint32 lane = 0; lane < cSimdW; ++lane)
						{
							const uint16 k = gen_groups[g][lane];
							if (k == cSimdPadLane)
							{
								batch.cachedPtBase[lane] = nullptr;
								batch.laneNumPoints[lane] = 0;
								batch.bodyIdx1[lane] = dummy_static_idx;
								batch.bodyIdx2[lane] = dummy_static_idx;
								batch.invM1[lane] = 0.0f;
								batch.invM2[lane] = 0.0f;
								batch.invI1Scale[lane] = 0.0f;
								batch.invI2Scale[lane] = 0.0f;
								batch.mu[lane] = 0.0f;
								batch.nx[lane] = 0.0f; batch.ny[lane] = 0.0f; batch.nz[lane] = 0.0f;
								batch.t1x[lane] = 0.0f; batch.t1y[lane] = 0.0f; batch.t1z[lane] = 0.0f;
								batch.t2x[lane] = 0.0f; batch.t2y[lane] = 0.0f; batch.t2z[lane] = 0.0f;
								continue;
							}
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
							if (IsCompactConstraint(orig_idx[k]))
								MaterializeCompactIsoToFull(orig_idx[k]);
#endif
							ContactConstraint &src = GetFullConstraint(orig_idx[k]);
							if ((src.mQuietStaticMask & 0x80u) != 0u)
								sMaterializeDeferredIsoInvI(src);
							const uint32 np = k_np[k];
							batch.cachedPtBase[lane] = (np > 0) ? static_cast<void *>(src.mContactPoints[0].mContactPoint) : nullptr;
							batch.laneNumPoints[lane] = uint8(np);

							const uint8 pt_k = k_pair_type[k];
							const uint32 b1_k = k_b1[k];
							const uint32 b2_k = k_b2[k];
							const bool dyn1 = (pt_k == 0 || pt_k == 1);
							const bool dyn2 = (pt_k == 0 || pt_k == 2);
							batch.bodyIdx1[lane] = dyn1 ? b1_k : dummy_static_idx;
							batch.bodyIdx2[lane] = dyn2 ? b2_k : dummy_static_idx;
							if (dyn1) batch.dynMask1 |= uint8(1u << lane);
							if (dyn2) batch.dynMask2 |= uint8(1u << lane);

							batch.invM1[lane] = dyn1 ? src.mInvMass1 : 0.0f;
							batch.invM2[lane] = dyn2 ? src.mInvMass2 : 0.0f;
							const float sc1 = dyn1 ? (sb_mut[b1_k].mMaxInvI * src.mInvInertiaScale1) : 0.0f;
							const float sc2 = dyn2 ? (sb_mut[b2_k].mMaxInvI * src.mInvInertiaScale2) : 0.0f;
							const float is1 = (sc1 > 0.0f) ? (1.0f / sc1) : 0.0f;
							const float is2 = (sc2 > 0.0f) ? (1.0f / sc2) : 0.0f;
							batch.invI1Scale[lane] = sc1;
							batch.invI2Scale[lane] = sc2;
							batch.mu[lane] = src.mCombinedFriction;

							Vec3 t1, t2;
							src.GetTangents(t1, t2);
							batch.nx[lane] = src.mWorldSpaceNormal.x;
							batch.ny[lane] = src.mWorldSpaceNormal.y;
							batch.nz[lane] = src.mWorldSpaceNormal.z;
							batch.t1x[lane] = t1.GetX(); batch.t1y[lane] = t1.GetY(); batch.t1z[lane] = t1.GetZ();
							batch.t2x[lane] = t2.GetX(); batch.t2y[lane] = t2.GetY(); batch.t2z[lane] = t2.GetZ();

							for (uint32 i = 0; i < np; ++i)
							{
								const WorldContactPoint &wcp = src.mContactPoints[i];
								const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
								const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
								const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;
								PlayForgeSimdPointGen &pt = bpts[i];

								if (dyn1)
								{
									pt.r1xN_x[lane] = PlayForgePackIsoArmScalar(np_c.mR1PlusUxAxis.x);
									pt.r1xN_y[lane] = PlayForgePackIsoArmScalar(np_c.mR1PlusUxAxis.y);
									pt.r1xN_z[lane] = PlayForgePackIsoArmScalar(np_c.mR1PlusUxAxis.z);
									pt.invI1_r1xN_x[lane] = PlayForgePackIsoArmScalar(np_c.mInvI1_R1PlusUxAxis.x * is1);
									pt.invI1_r1xN_y[lane] = PlayForgePackIsoArmScalar(np_c.mInvI1_R1PlusUxAxis.y * is1);
									pt.invI1_r1xN_z[lane] = PlayForgePackIsoArmScalar(np_c.mInvI1_R1PlusUxAxis.z * is1);
								}
								if (dyn2)
								{
									pt.r2xN_x[lane] = PlayForgePackIsoArmScalar(np_c.mR2xAxis.x);
									pt.r2xN_y[lane] = PlayForgePackIsoArmScalar(np_c.mR2xAxis.y);
									pt.r2xN_z[lane] = PlayForgePackIsoArmScalar(np_c.mR2xAxis.z);
									pt.invI2_r2xN_x[lane] = PlayForgePackIsoArmScalar(np_c.mInvI2_R2xAxis.x * is2);
									pt.invI2_r2xN_y[lane] = PlayForgePackIsoArmScalar(np_c.mInvI2_R2xAxis.y * is2);
									pt.invI2_r2xN_z[lane] = PlayForgePackIsoArmScalar(np_c.mInvI2_R2xAxis.z * is2);
								}
								pt.effMassN[lane] = np_c.mEffectiveMass;
								pt.biasN[lane] = np_c.mSpringPart.GetBias(0.0f);
								pt.lambdaN[lane] = np_c.mTotalLambda;

								if (f1_c.IsActive() || f2_c.IsActive())
								{
									batch.hasFriction = 1;
									if (dyn1)
									{
										pt.r1xT1_x[lane] = PlayForgePackIsoArmScalar(f1_c.mR1PlusUxAxis.x);
										pt.r1xT1_y[lane] = PlayForgePackIsoArmScalar(f1_c.mR1PlusUxAxis.y);
										pt.r1xT1_z[lane] = PlayForgePackIsoArmScalar(f1_c.mR1PlusUxAxis.z);
										pt.invI1_r1xT1_x[lane] = PlayForgePackIsoArmScalar(f1_c.mInvI1_R1PlusUxAxis.x * is1);
										pt.invI1_r1xT1_y[lane] = PlayForgePackIsoArmScalar(f1_c.mInvI1_R1PlusUxAxis.y * is1);
										pt.invI1_r1xT1_z[lane] = PlayForgePackIsoArmScalar(f1_c.mInvI1_R1PlusUxAxis.z * is1);
										pt.r1xT2_x[lane] = PlayForgePackIsoArmScalar(f2_c.mR1PlusUxAxis.x);
										pt.r1xT2_y[lane] = PlayForgePackIsoArmScalar(f2_c.mR1PlusUxAxis.y);
										pt.r1xT2_z[lane] = PlayForgePackIsoArmScalar(f2_c.mR1PlusUxAxis.z);
										pt.invI1_r1xT2_x[lane] = PlayForgePackIsoArmScalar(f2_c.mInvI1_R1PlusUxAxis.x * is1);
										pt.invI1_r1xT2_y[lane] = PlayForgePackIsoArmScalar(f2_c.mInvI1_R1PlusUxAxis.y * is1);
										pt.invI1_r1xT2_z[lane] = PlayForgePackIsoArmScalar(f2_c.mInvI1_R1PlusUxAxis.z * is1);
									}
									if (dyn2)
									{
										pt.r2xT1_x[lane] = PlayForgePackIsoArmScalar(f1_c.mR2xAxis.x);
										pt.r2xT1_y[lane] = PlayForgePackIsoArmScalar(f1_c.mR2xAxis.y);
										pt.r2xT1_z[lane] = PlayForgePackIsoArmScalar(f1_c.mR2xAxis.z);
										pt.invI2_r2xT1_x[lane] = PlayForgePackIsoArmScalar(f1_c.mInvI2_R2xAxis.x * is2);
										pt.invI2_r2xT1_y[lane] = PlayForgePackIsoArmScalar(f1_c.mInvI2_R2xAxis.y * is2);
										pt.invI2_r2xT1_z[lane] = PlayForgePackIsoArmScalar(f1_c.mInvI2_R2xAxis.z * is2);
										pt.r2xT2_x[lane] = PlayForgePackIsoArmScalar(f2_c.mR2xAxis.x);
										pt.r2xT2_y[lane] = PlayForgePackIsoArmScalar(f2_c.mR2xAxis.y);
										pt.r2xT2_z[lane] = PlayForgePackIsoArmScalar(f2_c.mR2xAxis.z);
										pt.invI2_r2xT2_x[lane] = PlayForgePackIsoArmScalar(f2_c.mInvI2_R2xAxis.x * is2);
										pt.invI2_r2xT2_y[lane] = PlayForgePackIsoArmScalar(f2_c.mInvI2_R2xAxis.y * is2);
										pt.invI2_r2xT2_z[lane] = PlayForgePackIsoArmScalar(f2_c.mInvI2_R2xAxis.z * is2);
									}
									pt.effMassF1[lane] = f1_c.mEffectiveMass;
									pt.lambdaF1[lane] = f1_c.mTotalLambda;
									pt.effMassF2[lane] = f2_c.mEffectiveMass;
									pt.lambdaF2[lane] = f2_c.mTotalLambda;
								}
							}
						}
					}

					PlayForgeWarmStartSimdBatchGen(batch, bpts, sb_mut, inWarmStartImpulseRatio);
					gen_p_cur += max_np;
				}

				// 4. Pack & warm-start scalar remainder contacts (0..7 leftovers + rare kinematic/DOF-locked contacts)
				uint32 rem_vel_cur = rem_vel_base;
				SolverVelPoint *rem_vel_out = rem_vel_pts > 0 ? (mSolverVelPoints.data() + rem_vel_base) : nullptr;
				for (uint32 r = 0; r < n_rem; ++r)
				{
					const uint32 k = rem_k[r];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
					if (IsCompactConstraint(orig_idx[k]))
						MaterializeCompactIsoToFull(orig_idx[k]);
#endif
					ContactConstraint &src = GetFullConstraint(orig_idx[k]);
					if ((src.mQuietStaticMask & 0x80u) != 0u)
						sMaterializeDeferredIsoInvI(src);
					const uint32 rem_slot = skip_simd_pos ? (1u + r) : k;
					SolverVelHeader &hdr = hdr_out[rem_slot];
					SolverPosHeader &pos_hdr = pos_hdr_out[rem_slot];
					mSimdRemIndices[rem_base + r] = hdr_base + rem_slot;

					const uint32 np = k_np[k];
					if (skip_simd_pos)
					{
						hdr.mBodyIdx1 = k_b1[k];
						hdr.mBodyIdx2 = k_b2[k];
						hdr.mNumPoints = uint8(np);
						hdr.mMotionPairType = k_pair_type[k];
						hdr.mFlags = 0;
						pos_hdr.mBody1 = k_body1[k];
						pos_hdr.mBody2 = k_body2[k];
						const EMotionType mt1 = src.GetEffectiveMotionType1();
						const EMotionType mt2 = src.GetEffectiveMotionType2();
						hdr.mNormal = src.mWorldSpaceNormal;
						hdr.mCombinedFriction = src.mCombinedFriction;
						hdr.mInvMass1 = src.mInvMass1;
						hdr.mInvMass2 = src.mInvMass2;
						pos_hdr.mMP1 = (mt1 != EMotionType::Static) ? src.mBody1->GetMotionPropertiesUnchecked() : nullptr;
						pos_hdr.mMP2 = (mt2 != EMotionType::Static) ? src.mBody2->GetMotionPropertiesUnchecked() : nullptr;
						pos_hdr.mFirstPosPoint = pos_cur;
						pos_hdr.mInvInertiaScale1 = src.mInvInertiaScale1;
						pos_hdr.mInvInertiaScale2 = src.mInvInertiaScale2;
						SolverPosPoint *pp_base = pos_out + (pos_cur - pos_base);
						for (uint32 i = 0; i < np; ++i)
						{
							const CachedContactPoint *cp = src.mContactPoints[i].mContactPoint;
							pp_base[i].mCachedPoint = const_cast<CachedContactPoint *>(cp);
						}
						pos_cur += np;
					}

					Vec3 t1, t2;
					src.GetTangents(t1, t2);
					t1.StoreFloat3(&hdr.mTangent1);
					t2.StoreFloat3(&hdr.mTangent2);
					hdr.mFirstPoint = rem_vel_cur;

					uint8 flags = 0;
					if ((pos_hdr.mMP1 != nullptr && (uint8(pos_hdr.mMP1->GetAllowedDOFs()) & 0x07u) != 0x07u)
						|| (pos_hdr.mMP2 != nullptr && (uint8(pos_hdr.mMP2->GetAllowedDOFs()) & 0x07u) != 0x07u))
						flags |= 4;

					SolverVelPoint *vp_base = rem_vel_out + (rem_vel_cur - rem_vel_base);
					for (uint32 i = 0; i < np; ++i)
					{
						const WorldContactPoint &wcp = src.mContactPoints[i];
						SolverVelPoint &vp = vp_base[i];
						const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
						const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
						const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;

						vp.mR1xN = np_c.mR1PlusUxAxis;
						vp.mR2xN = np_c.mR2xAxis;
						vp.mInvI1_R1xN = np_c.mInvI1_R1PlusUxAxis;
						vp.mInvI2_R2xN = np_c.mInvI2_R2xAxis;
						vp.mEffMassN = np_c.mEffectiveMass;
						vp.mBiasN = np_c.mSpringPart.GetBias(0.0f);
						vp.mLambdaN = np_c.mTotalLambda;

						if (f1_c.IsActive() || f2_c.IsActive())
						{
							flags |= 1;
							vp.mR1xT1 = f1_c.mR1PlusUxAxis;
							vp.mR2xT1 = f1_c.mR2xAxis;
							vp.mInvI1_R1xT1 = f1_c.mInvI1_R1PlusUxAxis;
							vp.mInvI2_R2xT1 = f1_c.mInvI2_R2xAxis;
							vp.mEffMassF1 = f1_c.mEffectiveMass;
							vp.mBiasF1 = f1_c.mSpringPart.GetBias(0.0f);
							vp.mLambdaF1 = f1_c.mTotalLambda;

							vp.mR1xT2 = f2_c.mR1PlusUxAxis;
							vp.mR2xT2 = f2_c.mR2xAxis;
							vp.mInvI1_R1xT2 = f2_c.mInvI1_R1PlusUxAxis;
							vp.mInvI2_R2xT2 = f2_c.mInvI2_R2xAxis;
							vp.mEffMassF2 = f2_c.mEffectiveMass;
							vp.mBiasF2 = f2_c.mSpringPart.GetBias(0.0f);
							vp.mLambdaF2 = f2_c.mTotalLambda;

							if (vp.mBiasF1 != 0.0f || vp.mBiasF2 != 0.0f)
								flags |= 2;
						}
						else
						{
							vp.mEffMassF1 = 0.0f; vp.mBiasF1 = 0.0f; vp.mLambdaF1 = 0.0f;
							vp.mEffMassF2 = 0.0f; vp.mBiasF2 = 0.0f; vp.mLambdaF2 = 0.0f;
						}
					}
					hdr.mFlags = flags;
					rem_vel_cur += np;

					if (hdr.mMotionPairType == 0)
					{
						if (hdr.mBodyIdx1 != Body::cInactiveIndex) sb_mut[hdr.mBodyIdx1].mHasContact = 1u;
						if (hdr.mBodyIdx2 != Body::cInactiveIndex) sb_mut[hdr.mBodyIdx2].mHasContact = 1u;
						sWarmStartPacked<EMotionType::Dynamic, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
					}
					else if (hdr.mMotionPairType == 1 || hdr.mMotionPairType == 3)
					{
						if (hdr.mBodyIdx1 != Body::cInactiveIndex) sb_mut[hdr.mBodyIdx1].mHasContact = 1u;
						sWarmStartPacked<EMotionType::Dynamic, EMotionType::Static>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
					}
					else
					{
						if (hdr.mBodyIdx2 != Body::cInactiveIndex) sb_mut[hdr.mBodyIdx2].mHasContact = 1u;
						sWarmStartPacked<EMotionType::Static, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
					}
				}

				PlayForgeSimdBatchDesc &desc = mSimdBatchDescs[desc_idx];
				desc.isoBatchBegin = iso_b_base;
				desc.isoBatchEnd = iso_b_base + n_iso_groups;
				desc.genBatchBegin = gen_b_base;
				desc.genBatchEnd = gen_b_base + n_gen_groups;
				desc.remBegin = rem_base;
				desc.remEnd = rem_base + n_rem;
				desc.batchCount = count;
#if defined(PLAYFORGE_SIMD_SOLVER_FP32)
				desc.isBodyDisjoint = inIsBodyDisjoint ? 1u : 0u;
#endif

				// PlayForge v7-25.1: Store batch count in PlayForgeSimdBatchDesc::batchCount instead of
				// hdr_out[0].mFirstPoint — when skip_simd_pos == false (e.g. MeshShape scenes #49/#50) and
				// constraint k == 0 lands in rem_k, overwriting hdr_out[0].mFirstPoint clobbered its
				// mSolverVelPoints offset with `count`, causing alien SolverVelPoint reads and blowups/NaNs!
				hdr_out[0].mFlags |= 16; // cFlagHasSimdBatch
				pos_hdr_out[0].mSimdDescIdx = desc_idx;
				return;
			}
		}
	}
#else
	(void)inIsBodyDisjoint;
#endif

	// Stage 6E/8A: Pack batch sequentially into compact solver buffers during WarmStart (1 pass)
	// so all subsequent velocity iterations, StoreAppliedImpulses, and PositionSolve walk linearly with zero Body* chases.
	if (count >= 4 && (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 16) != 0 && mSolverHeaderCap > 0)
	{
		uint32 batch_pos_pts = 0;
		uint32 batch_gen_pts = 0;
		uint32 batch_iso_pts = 0;
		bool any_inactive_nonstatic = false;
		const bool allow_direct_compact_iso = allow_iso && use_sb && mSkipPosPack;
		for (uint32 k = 0; k < count; ++k)
		{
			const uint32 cidx = inConstraintIdxBegin[k];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
			if (IsCompactConstraint(cidx))
			{
				if (allow_direct_compact_iso)
				{
					if (do_prefetch && k + 6u < count)
					{
						const uint32 pf_cidx = inConstraintIdxBegin[k + 6u];
						if (IsCompactConstraint(pf_cidx))
							PlayForgePrefetch(&mCompactIso[pf_cidx]);
						else
							PlayForgePrefetch(&GetFullConstraint(pf_cidx));
					}
					const CompactIsoContact &cc = mCompactIso[cidx];
					const uint8 pair_type = cc.GetPackedPairType();
					uint32 b1i = cc.GetPackedActIdx1();
					uint32 b2i = cc.GetPackedActIdx2();
					if ((pair_type == 0u || pair_type == 1u) && b1i == Body::cInactiveIndex)
						b1i = cc.mBody1->GetIndexInActiveBodiesInternal();
					if ((pair_type == 0u || pair_type == 2u) && b2i == Body::cInactiveIndex)
						b2i = cc.mBody2->GetIndexInActiveBodiesInternal();
					if (((pair_type == 0u || pair_type == 1u) && b1i == Body::cInactiveIndex)
						|| ((pair_type == 0u || pair_type == 2u) && b2i == Body::cInactiveIndex))
					{
						any_inactive_nonstatic = true;
						break;
					}
					const uint32 np = cc.mNumPoints;
					batch_iso_pts += np;
					continue;
				}
				MaterializeCompactIsoToFull(cidx);
			}
#endif
			if (do_prefetch && k + 6u < count)
				PlayForgePrefetch(GetConstraintHeaderPtr(inConstraintIdxBegin[k + 6u]));
			const ContactConstraint &src = GetFullConstraint(cidx);
			const Body *b1 = src.mBody1;
			const Body *b2 = src.mBody2;
			const EMotionType mt1 = src.GetEffectiveMotionType1();
			const EMotionType mt2 = src.GetEffectiveMotionType2();
			const uint32 b1i = (mt1 != EMotionType::Static) ? b1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
			const uint32 b2i = (mt2 != EMotionType::Static) ? b2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
			if ((mt1 != EMotionType::Static && b1i == Body::cInactiveIndex)
				|| (mt2 != EMotionType::Static && b2i == Body::cInactiveIndex))
			{
				any_inactive_nonstatic = true;
				break;
			}
			const uint32 np = uint32(src.mContactPoints.size());
			batch_pos_pts += np;
			bool is_iso = false;
			if (allow_iso)
			{
				const bool ok1 = (mt1 == EMotionType::Static) || (mt1 == EMotionType::Dynamic && src.mInvInertiaScale1 == 1.0f && sb_all_ws[b1i].mIsoInvI > 0.0f);
				const bool ok2 = (mt2 == EMotionType::Static) || (mt2 == EMotionType::Dynamic && src.mInvInertiaScale2 == 1.0f && sb_all_ws[b2i].mIsoInvI > 0.0f);
				if (ok1 && ok2)
				{
					is_iso = true;
					for (uint32 i = 0; i < np; ++i)
					{
						const WorldContactPoint &wcp = src.mContactPoints[i];
						if ((wcp.mFrictionConstraint1.IsActive() && wcp.mFrictionConstraint1.mSpringPart.GetBias(0.0f) != 0.0f)
							|| (wcp.mFrictionConstraint2.IsActive() && wcp.mFrictionConstraint2.mSpringPart.GetBias(0.0f) != 0.0f))
						{
							is_iso = false;
							break;
						}
					}
				}
			}
			if (is_iso)
				batch_iso_pts += np;
			else
				batch_gen_pts += np;
		}

		const uint32 hdr_base = any_inactive_nonstatic ? mSolverHeaderCap : mSolverHeaderCount.fetch_add(count + 1u, memory_order_relaxed);
		const uint32 pos_base = (!any_inactive_nonstatic && batch_pos_pts > 0) ? mSolverPosPointCount.fetch_add(batch_pos_pts + 2u, memory_order_relaxed) : 0u;
		const uint32 gen_base = (!any_inactive_nonstatic && batch_gen_pts > 0) ? mSolverPointCount.fetch_add(batch_gen_pts + 2u, memory_order_relaxed) : 0u;
		const uint32 iso_base = (!any_inactive_nonstatic && batch_iso_pts > 0) ? mSolverIsoPointCount.fetch_add(batch_iso_pts + 2u, memory_order_relaxed) : 0u;

		if (!any_inactive_nonstatic
			&& hdr_base + count <= mSolverHeaderCap
			&& (batch_pos_pts == 0 || pos_base + batch_pos_pts <= mSolverPosPointCap)
			&& (batch_gen_pts == 0 || gen_base + batch_gen_pts <= mSolverPointCap)
			&& (batch_iso_pts == 0 || iso_base + batch_iso_pts <= mSolverIsoPointCap))
		{
			SolverVelHeader *hdr_out = mSolverHeaders.data() + hdr_base;
			SolverPosHeader *pos_hdr_out = mSolverPosHeaders.data() + hdr_base;
			SolverVelPoint *vel_out = batch_gen_pts > 0 ? (mSolverVelPoints.data() + gen_base) : nullptr;
			SolverVelPointIso *iso_out = batch_iso_pts > 0 ? (mSolverVelPointsIso.data() + iso_base) : nullptr;
			SolverPosPoint *pos_out = batch_pos_pts > 0 ? (mSolverPosPoints.data() + pos_base) : nullptr;
			uint32 pos_cur = pos_base;
			uint32 gen_cur = gen_base;
			uint32 iso_cur = iso_base;

			for (uint32 k = 0; k < count; ++k)
			{
				const uint32 cidx = inConstraintIdxBegin[k];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
				if (allow_direct_compact_iso && IsCompactConstraint(cidx))
				{
					if (do_prefetch && k + 2u < count)
					{
						const uint32 pf_cidx = inConstraintIdxBegin[k + 2u];
						if (IsCompactConstraint(pf_cidx))
						{
							const char *pf_cc = reinterpret_cast<const char *>(&mCompactIso[pf_cidx]);
							PlayForgePrefetch(pf_cc);
							PlayForgePrefetch(pf_cc + 64);
							const char *pf_cg = reinterpret_cast<const char *>(GetCompactGeomPtr(pf_cidx));
							PlayForgePrefetch(pf_cg);
							PlayForgePrefetch(pf_cg + 64);
							PlayForgePrefetch(pf_cg + 128);
						}
					}
					const CompactIsoContact &cc = mCompactIso[cidx];
					const CompactIsoGeomPayload &cg = *GetCompactGeomPtr(cidx);
					const uint8 pair_type = cc.GetPackedPairType();
					const bool dyn1 = (pair_type == 0u || pair_type == 1u);
					const bool dyn2 = (pair_type == 0u || pair_type == 2u);
					uint32 bidx1 = dyn1 ? cc.GetPackedActIdx1() : Body::cInactiveIndex;
					uint32 bidx2 = dyn2 ? cc.GetPackedActIdx2() : Body::cInactiveIndex;
					if (dyn1 && bidx1 == Body::cInactiveIndex) bidx1 = cc.mBody1->GetIndexInActiveBodiesInternal();
					if (dyn2 && bidx2 == Body::cInactiveIndex) bidx2 = cc.mBody2->GetIndexInActiveBodiesInternal();
					if (dyn1 && bidx1 != Body::cInactiveIndex) sb_all_ws[bidx1].mHasContact = 1u;
					if (dyn2 && bidx2 != Body::cInactiveIndex) sb_all_ws[bidx2].mHasContact = 1u;

					Body *body1 = cc.mBody1;
					Body *body2 = cc.mBody2;
					MotionProperties *mp1 = dyn1 ? body1->GetMotionPropertiesUnchecked() : nullptr;
					MotionProperties *mp2 = dyn2 ? body2->GetMotionPropertiesUnchecked() : nullptr;

					const Vec3 ws_n = Vec3::sLoadFloat3Unsafe(cc.mWorldSpaceNormal);
					const Vec3 t1 = ws_n.GetNormalizedPerpendicular();
					const Vec3 t2 = ws_n.Cross(t1);

					SolverVelHeader &hdr = hdr_out[k];
					SolverPosHeader &pos_hdr = pos_hdr_out[k];
					hdr.mBodyIdx1 = bidx1;
					hdr.mBodyIdx2 = bidx2;
					hdr.mNormal = cc.mWorldSpaceNormal;
					hdr.mCombinedFriction = cc.mCombinedFriction;
					t1.StoreFloat3(&hdr.mTangent1);
					hdr.mInvMass1 = cc.mInvMass1;
					t2.StoreFloat3(&hdr.mTangent2);
					hdr.mInvMass2 = cc.mInvMass2;
					const uint32 np = cc.mNumPoints;
					hdr.mNumPoints = uint8(np);
					hdr.mMotionPairType = pair_type;

					pos_hdr.mMP1 = mp1;
					pos_hdr.mMP2 = mp2;
					pos_hdr.mBody1 = body1;
					pos_hdr.mBody2 = body2;
					pos_hdr.mCachedPtsBase = cc.mCachedPtsBase;
					pos_hdr.mInvInertiaScale1 = 1.0f;
					pos_hdr.mInvInertiaScale2 = 1.0f;

					uint8 flags = 8u | 32u;
					if (mAnyTransDofLock
						&& ((mp1 != nullptr && (uint8(mp1->GetAllowedDOFs()) & 0x07u) != 0x07u)
							|| (mp2 != nullptr && (uint8(mp2->GetAllowedDOFs()) & 0x07u) != 0x07u)))
						flags |= 4u;

					hdr.mFirstPoint = iso_cur;
					SolverVelPointIso *vp_base = iso_out + (iso_cur - iso_base);
					const bool zero_lam = cc.IsZeroLambda();

					alignas(16) float rn1x[4], rn1y[4], rn1z[4], rn2x[4], rn2y[4], rn2z[4];
					alignas(16) float rt1_1x[4], rt1_1y[4], rt1_1z[4], rt1_2x[4], rt1_2y[4], rt1_2z[4];
					alignas(16) float rt2_1x[4], rt2_1y[4], rt2_1z[4], rt2_2x[4], rt2_2y[4], rt2_2z[4];
					if (dyn1)
					{
						PlayForgeLoad4F16(cg.r1xN_x).StoreFloat4(reinterpret_cast<Float4 *>(rn1x));
						PlayForgeLoad4F16(cg.r1xN_y).StoreFloat4(reinterpret_cast<Float4 *>(rn1y));
						PlayForgeLoad4F16(cg.r1xN_z).StoreFloat4(reinterpret_cast<Float4 *>(rn1z));
						PlayForgeLoad4F16(cg.r1xT1_x).StoreFloat4(reinterpret_cast<Float4 *>(rt1_1x));
						PlayForgeLoad4F16(cg.r1xT1_y).StoreFloat4(reinterpret_cast<Float4 *>(rt1_1y));
						PlayForgeLoad4F16(cg.r1xT1_z).StoreFloat4(reinterpret_cast<Float4 *>(rt1_1z));
						PlayForgeLoad4F16(cg.r1xT2_x).StoreFloat4(reinterpret_cast<Float4 *>(rt2_1x));
						PlayForgeLoad4F16(cg.r1xT2_y).StoreFloat4(reinterpret_cast<Float4 *>(rt2_1y));
						PlayForgeLoad4F16(cg.r1xT2_z).StoreFloat4(reinterpret_cast<Float4 *>(rt2_1z));
					}
					if (dyn2)
					{
						PlayForgeLoad4F16(cg.r2xN_x).StoreFloat4(reinterpret_cast<Float4 *>(rn2x));
						PlayForgeLoad4F16(cg.r2xN_y).StoreFloat4(reinterpret_cast<Float4 *>(rn2y));
						PlayForgeLoad4F16(cg.r2xN_z).StoreFloat4(reinterpret_cast<Float4 *>(rn2z));
						PlayForgeLoad4F16(cg.r2xT1_x).StoreFloat4(reinterpret_cast<Float4 *>(rt1_2x));
						PlayForgeLoad4F16(cg.r2xT1_y).StoreFloat4(reinterpret_cast<Float4 *>(rt1_2y));
						PlayForgeLoad4F16(cg.r2xT1_z).StoreFloat4(reinterpret_cast<Float4 *>(rt1_2z));
						PlayForgeLoad4F16(cg.r2xT2_x).StoreFloat4(reinterpret_cast<Float4 *>(rt2_2x));
						PlayForgeLoad4F16(cg.r2xT2_y).StoreFloat4(reinterpret_cast<Float4 *>(rt2_2y));
						PlayForgeLoad4F16(cg.r2xT2_z).StoreFloat4(reinterpret_cast<Float4 *>(rt2_2z));
					}

					for (uint32 i = 0; i < np; ++i)
					{
						SolverVelPointIso &vp = vp_base[i];
						vp.mR1xN = dyn1 ? Float3(rn1x[i], rn1y[i], rn1z[i]) : Float3(0.0f, 0.0f, 0.0f);
						vp.mR2xN = dyn2 ? Float3(rn2x[i], rn2y[i], rn2z[i]) : Float3(0.0f, 0.0f, 0.0f);
						vp.mEffMassN = cg.effMassN[i];
						vp.mBiasN = cg.biasN[i];
						vp.mLambdaN = zero_lam ? 0.0f : cc.lambdaN[i];

						if (cg.effMassF1[i] > 0.0f || cg.effMassF2[i] > 0.0f)
						{
							flags |= 1u;
							vp.mR1xT1 = dyn1 ? Float3(rt1_1x[i], rt1_1y[i], rt1_1z[i]) : Float3(0.0f, 0.0f, 0.0f);
							vp.mR2xT1 = dyn2 ? Float3(rt1_2x[i], rt1_2y[i], rt1_2z[i]) : Float3(0.0f, 0.0f, 0.0f);
							vp.mEffMassF1 = cg.effMassF1[i];
							vp.mLambdaF1 = zero_lam ? 0.0f : cc.lambdaF1[i];

							vp.mR1xT2 = dyn1 ? Float3(rt2_1x[i], rt2_1y[i], rt2_1z[i]) : Float3(0.0f, 0.0f, 0.0f);
							vp.mR2xT2 = dyn2 ? Float3(rt2_2x[i], rt2_2y[i], rt2_2z[i]) : Float3(0.0f, 0.0f, 0.0f);
							vp.mEffMassF2 = cg.effMassF2[i];
							vp.mLambdaF2 = zero_lam ? 0.0f : cc.lambdaF2[i];
						}
						else
						{
							vp.mEffMassF1 = 0.0f;
							vp.mLambdaF1 = 0.0f;
							vp.mEffMassF2 = 0.0f;
							vp.mLambdaF2 = 0.0f;
						}
					}

					hdr.mFlags = flags;
					iso_cur += np;
					inConstraintIdxBegin[k] = (hdr_base + k) | cPackedConstraintFlag;

					if (!zero_lam)
					{
						if (dyn1 && dyn2)
							sWarmStartPackedIso<EMotionType::Dynamic, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
						else if (dyn1)
							sWarmStartPackedIso<EMotionType::Dynamic, EMotionType::Static>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
						else
							sWarmStartPackedIso<EMotionType::Static, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
					}
					if constexpr (!std::is_same_v<MotionPropertiesCallback, DummyCalculateSolverSteps>)
					{
						if (!mAnyStepOverride)
							ioCallback.MergeRaw(0u, 0u, true, true);
						else
						{
							if (dyn1) ioCallback(mp1);
							if (dyn2) ioCallback(mp2);
						}
					}
					continue;
				}
#endif
				if (do_prefetch)
				{
					if (k + 2 < count)
					{
						const uint32 pf_cidx2 = inConstraintIdxBegin[k + 2];
						const char *pf_c = reinterpret_cast<const char *>(GetConstraintHeaderPtr(pf_cidx2));
						PlayForgePrefetch(pf_c);
						PlayForgePrefetch(pf_c + 64);
						PlayForgePrefetch(pf_c + 128);
					}
					if (k + 1 < count)
					{
						const uint32 pf_cidx1 = inConstraintIdxBegin[k + 1];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
						if (!IsCompactConstraint(pf_cidx1))
#endif
						{
							const ContactConstraint &next_c = GetFullConstraint(pf_cidx1);
							PlayForgePrefetch(next_c.mBody1);
							PlayForgePrefetch(next_c.mBody2);
						}
					}
				}

				const ContactConstraint &src = GetFullConstraint(inConstraintIdxBegin[k]);
				Body *body1 = src.mBody1;
				Body *body2 = src.mBody2;
				const EMotionType mt1 = src.GetEffectiveMotionType1();
				const EMotionType mt2 = src.GetEffectiveMotionType2();
				MotionProperties *mp1 = (mt1 != EMotionType::Static) ? body1->GetMotionPropertiesUnchecked() : nullptr;
				MotionProperties *mp2 = (mt2 != EMotionType::Static) ? body2->GetMotionPropertiesUnchecked() : nullptr;
				const uint32 bidx1 = (mt1 != EMotionType::Static) ? body1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
				const uint32 bidx2 = (mt2 != EMotionType::Static) ? body2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
				if (use_sb)
				{
					if (mt1 == EMotionType::Dynamic && bidx1 != Body::cInactiveIndex) sb_all_ws[bidx1].mHasContact = 1u;
					if (mt2 == EMotionType::Dynamic && bidx2 != Body::cInactiveIndex) sb_all_ws[bidx2].mHasContact = 1u;
				}

				Vec3 t1, t2;
				src.GetTangents(t1, t2);

				SolverVelHeader &hdr = hdr_out[k];
				SolverPosHeader &pos_hdr = pos_hdr_out[k];
				hdr.mBodyIdx1 = bidx1;
				hdr.mBodyIdx2 = bidx2;
				hdr.mNormal = src.mWorldSpaceNormal;
				hdr.mCombinedFriction = src.mCombinedFriction;
				t1.StoreFloat3(&hdr.mTangent1);
				hdr.mInvMass1 = src.mInvMass1;
				t2.StoreFloat3(&hdr.mTangent2);
				hdr.mInvMass2 = src.mInvMass2;
				const uint32 np = uint32(src.mContactPoints.size());
				hdr.mNumPoints = uint8(np);

				pos_hdr.mMP1 = mp1;
				pos_hdr.mMP2 = mp2;
				pos_hdr.mBody1 = body1;
				pos_hdr.mBody2 = body2;
				pos_hdr.mFirstPosPoint = pos_cur;
				pos_hdr.mInvInertiaScale1 = src.mInvInertiaScale1;
				pos_hdr.mInvInertiaScale2 = src.mInvInertiaScale2;

				uint8 pair_type = 0;
				if (mt1 == EMotionType::Dynamic)
				{
					if (mt2 == EMotionType::Dynamic) pair_type = 0;
					else if (mt2 == EMotionType::Static) pair_type = 1;
					else pair_type = 3;
				}
				else if (mt1 == EMotionType::Static)
				{
					pair_type = 2;
				}
				else
				{
					pair_type = 4;
				}
				hdr.mMotionPairType = pair_type;

				uint8 flags = 0;
				if ((mp1 != nullptr && (uint8(mp1->GetAllowedDOFs()) & 0x07u) != 0x07u)
					|| (mp2 != nullptr && (uint8(mp2->GetAllowedDOFs()) & 0x07u) != 0x07u))
					flags |= 4;

				bool is_iso = false;
				if (allow_iso && batch_iso_pts > 0)
				{
					const bool ok1 = (mt1 == EMotionType::Static) || (mt1 == EMotionType::Dynamic && src.mInvInertiaScale1 == 1.0f && sb_all_ws[bidx1].mIsoInvI > 0.0f);
					const bool ok2 = (mt2 == EMotionType::Static) || (mt2 == EMotionType::Dynamic && src.mInvInertiaScale2 == 1.0f && sb_all_ws[bidx2].mIsoInvI > 0.0f);
					if (ok1 && ok2)
						is_iso = ((src.mQuietStaticMask & 0x40u) == 0u);
				}

				SolverPosPoint *pp_base = pos_out + (pos_cur - pos_base);
				if (is_iso)
				{
					flags |= 8;
					hdr.mFirstPoint = iso_cur;
					SolverVelPointIso *vp_base = iso_out + (iso_cur - iso_base);
					for (uint32 i = 0; i < np; ++i)
					{
						const WorldContactPoint &wcp = src.mContactPoints[i];
						SolverVelPointIso &vp = vp_base[i];
						const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
						const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
						const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;

						vp.mR1xN = np_c.mR1PlusUxAxis;
						vp.mR2xN = np_c.mR2xAxis;
						vp.mEffMassN = np_c.mEffectiveMass;
						vp.mBiasN = np_c.mSpringPart.GetBias(0.0f);
						vp.mLambdaN = np_c.mTotalLambda;

						if (f1_c.IsActive() || f2_c.IsActive())
						{
							flags |= 1;
							vp.mR1xT1 = f1_c.mR1PlusUxAxis;
							vp.mR2xT1 = f1_c.mR2xAxis;
							vp.mEffMassF1 = f1_c.mEffectiveMass;
							vp.mLambdaF1 = f1_c.mTotalLambda;

							vp.mR1xT2 = f2_c.mR1PlusUxAxis;
							vp.mR2xT2 = f2_c.mR2xAxis;
							vp.mEffMassF2 = f2_c.mEffectiveMass;
							vp.mLambdaF2 = f2_c.mTotalLambda;
						}
						else
						{
							vp.mEffMassF1 = 0.0f;
							vp.mLambdaF1 = 0.0f;
							vp.mEffMassF2 = 0.0f;
							vp.mLambdaF2 = 0.0f;
						}

						SolverPosPoint &pp = pp_base[i];
						pp.mCachedPoint = wcp.mContactPoint;
						pp.mLocalPos1 = wcp.mContactPoint->mPosition1;
						pp.mLocalPos2 = wcp.mContactPoint->mPosition2;
					}
					hdr.mFlags = flags;
					iso_cur += np;
					pos_cur += np;

					inConstraintIdxBegin[k] = (hdr_base + k) | cPackedConstraintFlag;

					if (mt1 == EMotionType::Dynamic)
					{
						if (mt2 == EMotionType::Dynamic)
						{
							sWarmStartPackedIso<EMotionType::Dynamic, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
							ioCallback(mp2);
						}
						else
						{
							sWarmStartPackedIso<EMotionType::Dynamic, EMotionType::Static>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
						}
						ioCallback(mp1);
					}
					else
					{
						JPH_ASSERT(mt2 == EMotionType::Dynamic);
						sWarmStartPackedIso<EMotionType::Static, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
						ioCallback(mp2);
					}
				}
				else
				{
					if ((src.mQuietStaticMask & 0x80u) != 0u)
						sMaterializeDeferredIsoInvI(const_cast<ContactConstraint &>(src));
					hdr.mFirstPoint = gen_cur;
					SolverVelPoint *vp_base = vel_out + (gen_cur - gen_base);
					for (uint32 i = 0; i < np; ++i)
					{
						const WorldContactPoint &wcp = src.mContactPoints[i];
						SolverVelPoint &vp = vp_base[i];
						const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
						const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
						const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;

						vp.mR1xN = np_c.mR1PlusUxAxis;
						vp.mR2xN = np_c.mR2xAxis;
						vp.mInvI1_R1xN = np_c.mInvI1_R1PlusUxAxis;
						vp.mInvI2_R2xN = np_c.mInvI2_R2xAxis;
						vp.mEffMassN = np_c.mEffectiveMass;
						vp.mBiasN = np_c.mSpringPart.GetBias(0.0f);
						vp.mLambdaN = np_c.mTotalLambda;

						const bool pt_has_f = f1_c.IsActive() || f2_c.IsActive();
						if (pt_has_f)
						{
							flags |= 1;
							vp.mR1xT1 = f1_c.mR1PlusUxAxis;
							vp.mR2xT1 = f1_c.mR2xAxis;
							vp.mInvI1_R1xT1 = f1_c.mInvI1_R1PlusUxAxis;
							vp.mInvI2_R2xT1 = f1_c.mInvI2_R2xAxis;
							vp.mEffMassF1 = f1_c.mEffectiveMass;
							vp.mBiasF1 = f1_c.mSpringPart.GetBias(0.0f);
							vp.mLambdaF1 = f1_c.mTotalLambda;

							vp.mR1xT2 = f2_c.mR1PlusUxAxis;
							vp.mR2xT2 = f2_c.mR2xAxis;
							vp.mInvI1_R1xT2 = f2_c.mInvI1_R1PlusUxAxis;
							vp.mInvI2_R2xT2 = f2_c.mInvI2_R2xAxis;
							vp.mEffMassF2 = f2_c.mEffectiveMass;
							vp.mBiasF2 = f2_c.mSpringPart.GetBias(0.0f);
							vp.mLambdaF2 = f2_c.mTotalLambda;

							if (vp.mBiasF1 != 0.0f || vp.mBiasF2 != 0.0f)
								flags |= 2;
						}
						else
						{
							vp.mEffMassF1 = 0.0f;
							vp.mBiasF1 = 0.0f;
							vp.mLambdaF1 = 0.0f;
							vp.mEffMassF2 = 0.0f;
							vp.mBiasF2 = 0.0f;
							vp.mLambdaF2 = 0.0f;
						}

						SolverPosPoint &pp = pp_base[i];
						pp.mCachedPoint = wcp.mContactPoint;
						pp.mLocalPos1 = wcp.mContactPoint->mPosition1;
						pp.mLocalPos2 = wcp.mContactPoint->mPosition2;
					}
					hdr.mFlags = flags;
					gen_cur += np;
					pos_cur += np;

					inConstraintIdxBegin[k] = (hdr_base + k) | cPackedConstraintFlag;

					if (mt1 == EMotionType::Dynamic)
					{
						if (mt2 == EMotionType::Dynamic)
						{
							sWarmStartPacked<EMotionType::Dynamic, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
							ioCallback(mp2);
						}
						else
						{
							sWarmStartPacked<EMotionType::Dynamic, EMotionType::Static>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
						}
						ioCallback(mp1);
					}
					else
					{
						JPH_ASSERT(mt2 == EMotionType::Dynamic);
						sWarmStartPacked<EMotionType::Static, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
						ioCallback(mp2);
					}
				}
			}
			return;
		}
	}

	for (const uint32 *constraint_idx = inConstraintIdxBegin; constraint_idx < inConstraintIdxEnd; ++constraint_idx)
	{
		if (do_prefetch)
		{
			if (constraint_idx + 2 < inConstraintIdxEnd)
			{
				const char *pf_c = reinterpret_cast<const char *>(GetConstraintHeaderPtr(constraint_idx[2]));
				PlayForgePrefetch(pf_c);
				PlayForgePrefetch(pf_c + 64);
				PlayForgePrefetch(pf_c + 128);
			}
			if (constraint_idx + 1 < inConstraintIdxEnd)
			{
				const Body *nb1, *nb2;
				GetAffectedBodies(constraint_idx[1], nb1, nb2);
				PlayForgePrefetch(nb1);
				PlayForgePrefetch(nb2);
			}
		}

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(*constraint_idx))
			MaterializeCompactIsoToFull(*constraint_idx);
#endif
		ContactConstraint &constraint = GetFullConstraint(*constraint_idx);
		if ((constraint.mQuietStaticMask & 0x80u) != 0u)
			sMaterializeDeferredIsoInvI(constraint);

		// Fetch bodies
		Body &body1 = *constraint.mBody1;
		EMotionType motion_type1 = constraint.GetEffectiveMotionType1();
		MotionProperties *motion_properties1 = (motion_type1 != EMotionType::Static) ? body1.GetMotionPropertiesUnchecked() : nullptr;

		Body &body2 = *constraint.mBody2;
		EMotionType motion_type2 = constraint.GetEffectiveMotionType2();
		MotionProperties *motion_properties2 = (motion_type2 != EMotionType::Static) ? body2.GetMotionPropertiesUnchecked() : nullptr;

		uint32 idx1 = Body::cInactiveIndex, idx2 = Body::cInactiveIndex;
		if (use_sb)
		{
			if (motion_type1 != EMotionType::Static)
			{
				idx1 = body1.GetIndexInActiveBodiesInternal();
				if (idx1 != Body::cInactiveIndex)
				{
					motion_properties1->mLinearVelocity = mSolverBodies[idx1].mLinearVelocity;
					motion_properties1->mAngularVelocity = mSolverBodies[idx1].mAngularVelocity;
				}
			}
			if (motion_type2 != EMotionType::Static)
			{
				idx2 = body2.GetIndexInActiveBodiesInternal();
				if (idx2 != Body::cInactiveIndex)
				{
					motion_properties2->mLinearVelocity = mSolverBodies[idx2].mLinearVelocity;
					motion_properties2->mAngularVelocity = mSolverBodies[idx2].mAngularVelocity;
				}
			}
		}

		// Dispatch to the correct templated form
		// Note: Warm starting doesn't differentiate between kinematic/static bodies so we handle both as static bodies
		if (motion_type1 == EMotionType::Dynamic)
		{
			if (motion_type2 == EMotionType::Dynamic)
			{
				sWarmStartConstraint<EMotionType::Dynamic, EMotionType::Dynamic>(constraint, motion_properties1, motion_properties2, inWarmStartImpulseRatio);

				ioCallback(motion_properties2);
			}
			else
				sWarmStartConstraint<EMotionType::Dynamic, EMotionType::Static>(constraint, motion_properties1, motion_properties2, inWarmStartImpulseRatio);

			ioCallback(motion_properties1);
		}
		else
		{
			JPH_ASSERT(motion_type2 == EMotionType::Dynamic);

			sWarmStartConstraint<EMotionType::Static, EMotionType::Dynamic>(constraint, motion_properties1, motion_properties2, inWarmStartImpulseRatio);

			ioCallback(motion_properties2);
		}

		if (use_sb)
		{
			if (motion_type1 == EMotionType::Dynamic && idx1 != Body::cInactiveIndex)
			{
				mSolverBodies[idx1].mLinearVelocity = motion_properties1->mLinearVelocity;
				mSolverBodies[idx1].mAngularVelocity = motion_properties1->mAngularVelocity;
				mSolverBodies[idx1].mHasContact = 1u;
			}
			if (motion_type2 == EMotionType::Dynamic && idx2 != Body::cInactiveIndex)
			{
				mSolverBodies[idx2].mLinearVelocity = motion_properties2->mLinearVelocity;
				mSolverBodies[idx2].mAngularVelocity = motion_properties2->mAngularVelocity;
				mSolverBodies[idx2].mHasContact = 1u;
			}
		}
	}
}

// Specialize for the two body callback types
template void ContactConstraintManager::WarmStartVelocityConstraints<CalculateSolverSteps>(uint32 *inConstraintIdxBegin, uint32 *inConstraintIdxEnd, float inWarmStartImpulseRatio, CalculateSolverSteps &ioCallback, bool inIsBodyDisjoint);
template void ContactConstraintManager::WarmStartVelocityConstraints<DummyCalculateSolverSteps>(uint32 *inConstraintIdxBegin, uint32 *inConstraintIdxEnd, float inWarmStartImpulseRatio, DummyCalculateSolverSteps &ioCallback, bool inIsBodyDisjoint);

bool ContactConstraintManager::SolveSmallContactIslandVelocity(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd, float inWarmStartImpulseRatio, CalculateSolverSteps &ioStepsCalculator)
{
	const uint32 count = uint32(inConstraintIdxEnd - inConstraintIdxBegin);
	if (count == 0 || count > 3 || !mUseSolverBodies)
		return false;

	// Validate all constraints in this small island are dynamic/static with full linear DOFs
	for (uint32 k = 0; k < count; ++k)
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(inConstraintIdxBegin[k]))
			MaterializeCompactIsoToFull(inConstraintIdxBegin[k]);
#endif
		ContactConstraint &src = GetFullConstraint(inConstraintIdxBegin[k]);
		if ((src.mQuietStaticMask & 0x80u) != 0u)
			sMaterializeDeferredIsoInvI(src);
		const EMotionType mt1 = src.GetEffectiveMotionType1();
		const EMotionType mt2 = src.GetEffectiveMotionType2();
		if (mt1 == EMotionType::Kinematic || mt2 == EMotionType::Kinematic)
			return false;
		if (mt1 == EMotionType::Dynamic && (src.mBody1->GetIndexInActiveBodiesInternal() == Body::cInactiveIndex || (uint8(src.mBody1->GetMotionPropertiesUnchecked()->GetAllowedDOFs()) & 0x07u) != 0x07u))
			return false;
		if (mt2 == EMotionType::Dynamic && (src.mBody2->GetIndexInActiveBodiesInternal() == Body::cInactiveIndex || (uint8(src.mBody2->GetMotionPropertiesUnchecked()->GetAllowedDOFs()) & 0x07u) != 0x07u))
			return false;
	}

	const int stage8_flags = g_playforge_stage8_flags.load(std::memory_order_relaxed);
	const bool use_eps_rsqrt = (stage8_flags & 4) != 0;

	// Ultra-fast 1-contact specialization: keeps v1/w1 (and v2/w2) in registers across ALL iterations (zero SolverBodyVel reload/store inside loop!)
	if (count == 1)
	{
		const ContactConstraint &src = GetFullConstraint(inConstraintIdxBegin[0]);
		const uint32 np = uint32(src.mContactPoints.size());
		if (np == 0)
			return false;

		const EMotionType mt1 = src.GetEffectiveMotionType1();
		const EMotionType mt2 = src.GetEffectiveMotionType2();
		const bool dyn1 = (mt1 == EMotionType::Dynamic);
		const bool dyn2 = (mt2 == EMotionType::Dynamic);

		uint32 idx1 = Body::cInactiveIndex, idx2 = Body::cInactiveIndex;
		Vec3 v1 = Vec3::sZero(), w1 = Vec3::sZero();
		Vec3 v2 = Vec3::sZero(), w2 = Vec3::sZero();
		if (dyn1)
		{
			idx1 = src.mBody1->GetIndexInActiveBodiesInternal();
			ioStepsCalculator(src.mBody1->GetMotionPropertiesUnchecked());
			const SolverBodyVel &sb1 = mSolverBodies[idx1];
			v1 = sb1.mLinearVelocity;
			w1 = sb1.mAngularVelocity;
		}
		if (dyn2)
		{
			idx2 = src.mBody2->GetIndexInActiveBodiesInternal();
			ioStepsCalculator(src.mBody2->GetMotionPropertiesUnchecked());
			const SolverBodyVel &sb2 = mSolverBodies[idx2];
			v2 = sb2.mLinearVelocity;
			w2 = sb2.mAngularVelocity;
		}
		ioStepsCalculator.Finalize(true, !HasMeshContact());
		const uint num_vel_steps = ioStepsCalculator.GetNumVelocitySteps();

		const Vec3 ws_normal = src.GetWorldSpaceNormal();
		Vec3 t1, t2;
		src.GetTangents(t1, t2);
		const float inv_m1 = src.mInvMass1;
		const float inv_m2 = src.mInvMass2;
		const Vec3 n_inv_m1 = ws_normal * inv_m1;
		const Vec3 n_inv_m2 = ws_normal * inv_m2;
		const float mu = src.mCombinedFriction;

		SolverVelPoint pts[MaxContactPoints];
		CachedContactPoint *cached_pts[MaxContactPoints];
		bool has_friction = false;
		bool has_f_bias = false;
		for (uint32 i = 0; i < np; ++i)
		{
			const WorldContactPoint &wcp = src.mContactPoints[i];
			cached_pts[i] = wcp.mContactPoint;
			SolverVelPoint &pt = pts[i];
			const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
			pt.mR1xN = np_c.mR1PlusUxAxis;
			pt.mR2xN = np_c.mR2xAxis;
			pt.mInvI1_R1xN = np_c.mInvI1_R1PlusUxAxis;
			pt.mInvI2_R2xN = np_c.mInvI2_R2xAxis;
			pt.mEffMassN = np_c.mEffectiveMass;
			pt.mBiasN = np_c.mSpringPart.GetBias(0.0f);
			pt.mLambdaN = np_c.mTotalLambda * inWarmStartImpulseRatio;

			const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
			const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;
			if (f1_c.IsActive() || f2_c.IsActive())
			{
				has_friction = true;
				pt.mR1xT1 = f1_c.mR1PlusUxAxis;
				pt.mR2xT1 = f1_c.mR2xAxis;
				pt.mInvI1_R1xT1 = f1_c.mInvI1_R1PlusUxAxis;
				pt.mInvI2_R2xT1 = f1_c.mInvI2_R2xAxis;
				pt.mEffMassF1 = f1_c.mEffectiveMass;
				pt.mBiasF1 = f1_c.mSpringPart.GetBias(0.0f);
				pt.mLambdaF1 = f1_c.mTotalLambda * inWarmStartImpulseRatio;

				pt.mR1xT2 = f2_c.mR1PlusUxAxis;
				pt.mR2xT2 = f2_c.mR2xAxis;
				pt.mInvI1_R1xT2 = f2_c.mInvI1_R1PlusUxAxis;
				pt.mInvI2_R2xT2 = f2_c.mInvI2_R2xAxis;
				pt.mEffMassF2 = f2_c.mEffectiveMass;
				pt.mBiasF2 = f2_c.mSpringPart.GetBias(0.0f);
				pt.mLambdaF2 = f2_c.mTotalLambda * inWarmStartImpulseRatio;

				if (pt.mBiasF1 != 0.0f || pt.mBiasF2 != 0.0f)
					has_f_bias = true;

				if (pt.mLambdaF1 != 0.0f || pt.mLambdaF2 != 0.0f)
				{
					const Vec3 lin_imp = t1 * pt.mLambdaF1 + t2 * pt.mLambdaF2;
					if (dyn1)
					{
						v1 -= inv_m1 * lin_imp;
						w1 -= pt.mLambdaF1 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT1) + pt.mLambdaF2 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT2);
					}
					if (dyn2)
					{
						v2 += inv_m2 * lin_imp;
						w2 += pt.mLambdaF1 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT1) + pt.mLambdaF2 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT2);
					}
				}
			}
			else
			{
				pt.mEffMassF1 = 0.0f; pt.mBiasF1 = 0.0f; pt.mLambdaF1 = 0.0f;
				pt.mEffMassF2 = 0.0f; pt.mBiasF2 = 0.0f; pt.mLambdaF2 = 0.0f;
			}

			if (pt.mLambdaN != 0.0f)
			{
				if (dyn1)
				{
					v1 -= pt.mLambdaN * n_inv_m1;
					w1 -= pt.mLambdaN * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xN);
				}
				if (dyn2)
				{
					v2 += pt.mLambdaN * n_inv_m2;
					w2 += pt.mLambdaN * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xN);
				}
			}
		}

		auto run_single_loop = [&](auto is_dyn1, auto is_dyn2)
		{
			constexpr bool D1 = decltype(is_dyn1)::value;
			constexpr bool D2 = decltype(is_dyn2)::value;
			for (uint step = 0; step < num_vel_steps; ++step)
			{
				bool any_changed = false;
				float max_delta_abs = 0.0f;
				if (has_friction)
				{
					for (uint32 i = 0; i < np; ++i)
					{
						SolverVelPoint &pt = pts[i];
						float jv1, jv2;
						if constexpr (D1 && D2)
						{
							const Vec3 dv = v1 - v2;
							jv1 = PlayForgeFusedDot3Sub(t1, dv, Vec3::sLoadFloat3Unsafe(pt.mR1xT1), w1, Vec3::sLoadFloat3Unsafe(pt.mR2xT1), w2);
							jv2 = PlayForgeFusedDot3Sub(t2, dv, Vec3::sLoadFloat3Unsafe(pt.mR1xT2), w1, Vec3::sLoadFloat3Unsafe(pt.mR2xT2), w2);
						}
						else if constexpr (D1)
						{
							jv1 = PlayForgeFusedDot2(t1, v1, Vec3::sLoadFloat3Unsafe(pt.mR1xT1), w1);
							jv2 = PlayForgeFusedDot2(t2, v1, Vec3::sLoadFloat3Unsafe(pt.mR1xT2), w1);
						}
						else
						{
							jv1 = -PlayForgeFusedDot2(t1, v2, Vec3::sLoadFloat3Unsafe(pt.mR2xT1), w2);
							jv2 = -PlayForgeFusedDot2(t2, v2, Vec3::sLoadFloat3Unsafe(pt.mR2xT2), w2);
						}
						if (has_f_bias)
						{
							jv1 -= pt.mBiasF1;
							jv2 -= pt.mBiasF2;
						}
						float l1 = pt.mLambdaF1 + pt.mEffMassF1 * jv1;
						float l2 = pt.mLambdaF2 + pt.mEffMassF2 * jv2;
						const float sq = l1 * l1 + l2 * l2;
						const float max_f = mu * pt.mLambdaN;
						if (sq > max_f * max_f)
						{
							const float scale = use_eps_rsqrt ? (max_f * PlayForgeFastRsqrt(sq)) : (max_f / sqrt(sq));
							l1 *= scale;
							l2 *= scale;
						}
						const float d1 = l1 - pt.mLambdaF1;
						const float d2 = l2 - pt.mLambdaF2;
						pt.mLambdaF1 = l1;
						pt.mLambdaF2 = l2;
						any_changed |= (d1 != 0.0f) | (d2 != 0.0f);
						max_delta_abs = max(max_delta_abs, max(fabsf(d1), fabsf(d2)));
						const Vec3 lin_imp = t1 * d1 + t2 * d2;
						if constexpr (D1)
						{
							v1 -= inv_m1 * lin_imp;
							w1 -= d1 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT1) + d2 * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xT2);
						}
						if constexpr (D2)
						{
							v2 += inv_m2 * lin_imp;
							w2 += d1 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT1) + d2 * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xT2);
						}
					}
				}
				for (uint32 i = 0; i < np; ++i)
				{
					SolverVelPoint &pt = pts[i];
					float jv;
					if constexpr (D1 && D2)
						jv = PlayForgeFusedDot3Sub(ws_normal, v1 - v2, Vec3::sLoadFloat3Unsafe(pt.mR1xN), w1, Vec3::sLoadFloat3Unsafe(pt.mR2xN), w2);
					else if constexpr (D1)
						jv = PlayForgeFusedDot2(ws_normal, v1, Vec3::sLoadFloat3Unsafe(pt.mR1xN), w1);
					else
						jv = -PlayForgeFusedDot2(ws_normal, v2, Vec3::sLoadFloat3Unsafe(pt.mR2xN), w2);

					const float new_l = max(0.0f, pt.mLambdaN + pt.mEffMassN * (jv - pt.mBiasN));
					const float dl = new_l - pt.mLambdaN;
					pt.mLambdaN = new_l;
					any_changed |= (dl != 0.0f);
					max_delta_abs = max(max_delta_abs, fabsf(dl));
					if constexpr (D1)
					{
						v1 -= dl * n_inv_m1;
						w1 -= dl * Vec3::sLoadFloat3Unsafe(pt.mInvI1_R1xN);
					}
					if constexpr (D2)
					{
						v2 += dl * n_inv_m2;
						w2 += dl * Vec3::sLoadFloat3Unsafe(pt.mInvI2_R2xN);
					}
				}
				const float inv_m_sum_si = (D1 ? inv_m1 : 0.0f) + (D2 ? inv_m2 : 0.0f);
				if (use_eps_rsqrt ? (max_delta_abs * max(1.0f, inv_m_sum_si) <= 1.0e-5f) : !any_changed)
					break;
			}
		};

		if (dyn1 && dyn2)
			run_single_loop(std::true_type {}, std::true_type {});
		else if (dyn1)
			run_single_loop(std::true_type {}, std::false_type {});
		else
			run_single_loop(std::false_type {}, std::true_type {});

		if (dyn1)
		{
			mSolverBodies[idx1].mLinearVelocity = v1;
			mSolverBodies[idx1].mAngularVelocity = w1;
		}
		if (dyn2)
		{
			mSolverBodies[idx2].mLinearVelocity = v2;
			mSolverBodies[idx2].mAngularVelocity = w2;
		}
		for (uint32 i = 0; i < np; ++i)
		{
			cached_pts[i]->mNonPenetrationLambda = pts[i].mLambdaN;
			cached_pts[i]->mFrictionLambda[0] = pts[i].mLambdaF1;
			cached_pts[i]->mFrictionLambda[1] = pts[i].mLambdaF2;
		}
		return true;
	}

	// Stack-packed 2..3 contact small-island solver: zero heap/atomic alloc, zero MotionProperties copy
	SolverVelHeader hdrs[3];
	SolverPosHeader pos_hdrs[3];
	SolverVelPoint pts[3 * MaxContactPoints];
	CachedContactPoint *cached_pts[3 * MaxContactPoints];
	uint32 pt_cur = 0;

	for (uint32 k = 0; k < count; ++k)
	{
		ContactConstraint &src = GetFullConstraint(inConstraintIdxBegin[k]);
		if ((src.mQuietStaticMask & 0x80u) != 0u)
			sMaterializeDeferredIsoInvI(src);
		const uint32 np = uint32(src.mContactPoints.size());
		SolverVelHeader &hdr = hdrs[k];
		SolverPosHeader &pos_hdr = pos_hdrs[k];
		const EMotionType mt1 = src.GetEffectiveMotionType1();
		const EMotionType mt2 = src.GetEffectiveMotionType2();
		const bool dyn1 = (mt1 == EMotionType::Dynamic);
		const bool dyn2 = (mt2 == EMotionType::Dynamic);

		pos_hdr.mBody1 = src.mBody1;
		pos_hdr.mBody2 = src.mBody2;
		pos_hdr.mMP1 = dyn1 ? src.mBody1->GetMotionPropertiesUnchecked() : nullptr;
		pos_hdr.mMP2 = dyn2 ? src.mBody2->GetMotionPropertiesUnchecked() : nullptr;
		if (dyn1) ioStepsCalculator(pos_hdr.mMP1);
		if (dyn2) ioStepsCalculator(pos_hdr.mMP2);

		hdr.mBodyIdx1 = dyn1 ? src.mBody1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
		hdr.mBodyIdx2 = dyn2 ? src.mBody2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
		hdr.mInvMass1 = src.mInvMass1;
		hdr.mInvMass2 = src.mInvMass2;
		hdr.mCombinedFriction = src.mCombinedFriction;
		src.GetWorldSpaceNormal().StoreFloat3(&hdr.mNormal);
		Vec3 t1, t2;
		src.GetTangents(t1, t2);
		t1.StoreFloat3(&hdr.mTangent1);
		t2.StoreFloat3(&hdr.mTangent2);
		hdr.mFirstPoint = pt_cur;
		hdr.mNumPoints = uint8(np);
		hdr.mMotionPairType = dyn1 ? (dyn2 ? 0u : 1u) : 2u;

		uint8 flags = 0;
		for (uint32 i = 0; i < np; ++i)
		{
			const WorldContactPoint &wcp = src.mContactPoints[i];
			cached_pts[pt_cur + i] = wcp.mContactPoint;
			SolverVelPoint &vp = pts[pt_cur + i];
			const AxisConstraintPart &np_c = wcp.mNonPenetrationConstraint;
			vp.mR1xN = np_c.mR1PlusUxAxis;
			vp.mR2xN = np_c.mR2xAxis;
			vp.mInvI1_R1xN = np_c.mInvI1_R1PlusUxAxis;
			vp.mInvI2_R2xN = np_c.mInvI2_R2xAxis;
			vp.mEffMassN = np_c.mEffectiveMass;
			vp.mBiasN = np_c.mSpringPart.GetBias(0.0f);
			vp.mLambdaN = np_c.mTotalLambda;

			const AxisConstraintPart &f1_c = wcp.mFrictionConstraint1;
			const AxisConstraintPart &f2_c = wcp.mFrictionConstraint2;
			if (f1_c.IsActive() || f2_c.IsActive())
			{
				flags |= 1u;
				vp.mR1xT1 = f1_c.mR1PlusUxAxis;
				vp.mR2xT1 = f1_c.mR2xAxis;
				vp.mInvI1_R1xT1 = f1_c.mInvI1_R1PlusUxAxis;
				vp.mInvI2_R2xT1 = f1_c.mInvI2_R2xAxis;
				vp.mEffMassF1 = f1_c.mEffectiveMass;
				vp.mBiasF1 = f1_c.mSpringPart.GetBias(0.0f);
				vp.mLambdaF1 = f1_c.mTotalLambda;

				vp.mR1xT2 = f2_c.mR1PlusUxAxis;
				vp.mR2xT2 = f2_c.mR2xAxis;
				vp.mInvI1_R1xT2 = f2_c.mInvI1_R1PlusUxAxis;
				vp.mInvI2_R2xT2 = f2_c.mInvI2_R2xAxis;
				vp.mEffMassF2 = f2_c.mEffectiveMass;
				vp.mBiasF2 = f2_c.mSpringPart.GetBias(0.0f);
				vp.mLambdaF2 = f2_c.mTotalLambda;

				if (vp.mBiasF1 != 0.0f || vp.mBiasF2 != 0.0f)
					flags |= 2u;
			}
			else
			{
				vp.mEffMassF1 = 0.0f; vp.mBiasF1 = 0.0f; vp.mLambdaF1 = 0.0f;
				vp.mEffMassF2 = 0.0f; vp.mBiasF2 = 0.0f; vp.mLambdaF2 = 0.0f;
			}
		}
		hdr.mFlags = flags;

		SolverVelPoint *vp_base = pts + pt_cur;
		if (hdr.mMotionPairType == 0)
			sWarmStartPacked<EMotionType::Dynamic, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
		else if (hdr.mMotionPairType == 1)
			sWarmStartPacked<EMotionType::Dynamic, EMotionType::Static>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);
		else
			sWarmStartPacked<EMotionType::Static, EMotionType::Dynamic>(hdr, pos_hdr, vp_base, inWarmStartImpulseRatio);

		pt_cur += np;
	}

	ioStepsCalculator.Finalize(true, !HasMeshContact());
	const uint num_vel_steps = ioStepsCalculator.GetNumVelocitySteps();

	for (uint step = 0; step < num_vel_steps; ++step)
	{
		bool any_impulse = false;
		for (uint32 k = 0; k < count; ++k)
		{
			const SolverVelHeader &hdr = hdrs[k];
			const SolverPosHeader &pos_hdr = pos_hdrs[k];
			SolverVelPoint *vp_base = pts + hdr.mFirstPoint;
			if (use_eps_rsqrt)
			{
				switch (hdr.mMotionPairType)
				{
				case 0: any_impulse |= sSolveVelocityPackedImpl<EMotionType::Dynamic, EMotionType::Dynamic, false, true, true, true>(hdr, pos_hdr, vp_base); break;
				case 1: any_impulse |= sSolveVelocityPackedImpl<EMotionType::Dynamic, EMotionType::Static, false, true, true, true>(hdr, pos_hdr, vp_base); break;
				default: any_impulse |= sSolveVelocityPackedImpl<EMotionType::Static, EMotionType::Dynamic, false, true, true, true>(hdr, pos_hdr, vp_base); break;
				}
			}
			else
			{
				switch (hdr.mMotionPairType)
				{
				case 0: any_impulse |= sSolveVelocityPackedImpl<EMotionType::Dynamic, EMotionType::Dynamic, false, true, true, false>(hdr, pos_hdr, vp_base); break;
				case 1: any_impulse |= sSolveVelocityPackedImpl<EMotionType::Dynamic, EMotionType::Static, false, true, true, false>(hdr, pos_hdr, vp_base); break;
				default: any_impulse |= sSolveVelocityPackedImpl<EMotionType::Static, EMotionType::Dynamic, false, true, true, false>(hdr, pos_hdr, vp_base); break;
				}
			}
		}
		if (!any_impulse)
			break;
	}

	for (uint32 i = 0; i < pt_cur; ++i)
	{
		cached_pts[i]->mNonPenetrationLambda = pts[i].mLambdaN;
		cached_pts[i]->mFrictionLambda[0] = pts[i].mLambdaF1;
		cached_pts[i]->mFrictionLambda[1] = pts[i].mLambdaF2;
	}
	for (uint32 k = 0; k < count; ++k)
	{
		if (hdrs[k].mNumPoints > 0u)
			sManifoldFromCachedPoints(cached_pts[hdrs[k].mFirstPoint])->mCapacity &= 0x7Fu;
	}
	return true;
}

template <EMotionType Type1, EMotionType Type2>
JPH_INLINE bool ContactConstraintManager::sSolveVelocityConstraint(ContactConstraint &ioConstraint, MotionProperties *ioMotionProperties1, MotionProperties *ioMotionProperties2)
{
	bool any_impulse_applied = false;

	// Calculate tangents
	Vec3 t1, t2;
	ioConstraint.GetTangents(t1, t2);

	// First apply all friction constraints (non-penetration is more important than friction)
	for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
	{
		// Check if friction is enabled
		if (wcp.mFrictionConstraint1.IsActive() || wcp.mFrictionConstraint2.IsActive())
		{
			// Calculate impulse to stop motion in tangential direction
			float lambda1 = wcp.mFrictionConstraint1.TemplatedSolveVelocityConstraintGetTotalLambda<Type1, Type2>(ioMotionProperties1, ioMotionProperties2, t1);
			float lambda2 = wcp.mFrictionConstraint2.TemplatedSolveVelocityConstraintGetTotalLambda<Type1, Type2>(ioMotionProperties1, ioMotionProperties2, t2);
			float total_lambda_sq = Square(lambda1) + Square(lambda2);

			// Calculate max impulse that can be applied. Note that we're using the non-penetration impulse from the previous iteration here.
			// We do this because non-penetration is more important so is solved last (the last things that are solved in an iterative solver
			// contribute the most).
			float max_lambda_f = ioConstraint.mCombinedFriction * wcp.mNonPenetrationConstraint.GetTotalLambda();

			// If the total lambda that we will apply is too large, scale it back
			if (total_lambda_sq > Square(max_lambda_f))
			{
				float scale = max_lambda_f / sqrt(total_lambda_sq);
				lambda1 *= scale;
				lambda2 *= scale;
			}

			// Apply the friction impulse
			if (wcp.mFrictionConstraint1.TemplatedSolveVelocityConstraintApplyLambda<Type1, Type2>(ioMotionProperties1, ioConstraint.mInvMass1, ioMotionProperties2, ioConstraint.mInvMass2, t1, lambda1))
				any_impulse_applied = true;
			if (wcp.mFrictionConstraint2.TemplatedSolveVelocityConstraintApplyLambda<Type1, Type2>(ioMotionProperties1, ioConstraint.mInvMass1, ioMotionProperties2, ioConstraint.mInvMass2, t2, lambda2))
				any_impulse_applied = true;
		}
	}

	Vec3 ws_normal = ioConstraint.GetWorldSpaceNormal();

	// Then apply all non-penetration constraints
	for (WorldContactPoint &wcp : ioConstraint.mContactPoints)
	{
		// Solve non penetration velocities
		if (wcp.mNonPenetrationConstraint.TemplatedSolveVelocityConstraint<Type1, Type2>(ioMotionProperties1, ioConstraint.mInvMass1, ioMotionProperties2, ioConstraint.mInvMass2, ws_normal, 0.0f, FLT_MAX))
			any_impulse_applied = true;
	}

	return any_impulse_applied;
}

bool ContactConstraintManager::SolveVelocityConstraints(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd, uint32 inSolveStamp, bool inAllowSkip)
{
	JPH_PROFILE_FUNCTION();

	const uint32 count = uint32(inConstraintIdxEnd - inConstraintIdxBegin);
	if (count == 0)
		return false;

	bool any_impulse_applied = false;
	const bool do_prefetch = (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 2) != 0;
	const int stage8_flags = g_playforge_stage8_flags.load(std::memory_order_relaxed);
	const bool use_fma = (stage8_flags & 2) != 0;
	const bool use_eps_rsqrt = (stage8_flags & 4) != 0;
	const bool use_sb = mUseSolverBodies;

	// Stage 6E/8A: Zero-indirection sequential register-cached velocity solver
	if ((inConstraintIdxBegin[0] & cPackedConstraintFlag) != 0)
	{
		const uint32 base = inConstraintIdxBegin[0] & ~cPackedConstraintFlag;
		const bool contiguous = ((inConstraintIdxBegin[count - 1] & ~cPackedConstraintFlag) == base + count - 1);
		const SolverVelHeader *hdr_all = mSolverHeaders.data();
		const SolverPosHeader *pos_hdr_all = mSolverPosHeaders.data();
		SolverVelPoint *pts_all = mSolverVelPoints.data();
		SolverVelPointIso *iso_all = mSolverVelPointsIso.data();

		if (use_sb)
		{
			SolverBodyVel *sb_mut = mSolverBodies.data();
			auto stamp_hdr_bodies = [&](const SolverVelHeader &inH) {
				if (inSolveStamp != 0u)
				{
					const uint8 mt = inH.mMotionPairType;
					if ((mt == 0u || mt == 1u || mt == 3u) && inH.mBodyIdx1 < mSolverBodyCount)
						sb_mut[inH.mBodyIdx1].mLastActiveStamp = inSolveStamp;
					if ((mt == 0u || mt == 2u || mt == 4u) && inH.mBodyIdx2 < mSolverBodyCount)
						sb_mut[inH.mBodyIdx2].mLastActiveStamp = inSolveStamp;
				}
			};
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
			// Stage 8B / Stage 9D / v7-30: 8-Wide AVX2 or 4-Wide ARM64 NEON AoSoA batch velocity solve + monotonic active-set skip
			if ((hdr_all[base].mFlags & 16) != 0 && mSimdBatchDescs[pos_hdr_all[base].mSimdDescIdx].batchCount == count)
			{
				const PlayForgeSimdBatchDesc &desc = mSimdBatchDescs[pos_hdr_all[base].mSimdDescIdx];
				PlayForgeSimdBatchIso *iso_batches = mSimdIsoBatches.data();
				PlayForgeSimdPointIso *iso_pts = mSimdIsoPoints.data();
				const bool prefetch_simd = (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 128) != 0;
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
				if (mSimdUseFp32)
				{
					PlayForgeSimdPointIsoFp32 *iso_pts32 = mSimdIsoPointsFp32.data();
					const PlayForgeSimdBatchGen *gen_batches32 = mSimdGenBatches.data();
					PlayForgeSimdPointGenFp32 *gen_pts32 = mSimdGenPointsFp32.data();
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && defined(PLAYFORGE_SIMD_SOLVER_FP32)
					static_assert(sizeof(SolverBodyVel) == sizeof(PlayForgeAvx2SolverBody), "SolverBodyVel size mismatch");
					static_assert(offsetof(SolverBodyVel, mAngularVelocity) == offsetof(PlayForgeAvx2SolverBody, angVel), "SolverBodyVel angVel offset mismatch");
					static_assert(offsetof(SolverBodyVel, mLastActiveStamp) == offsetof(PlayForgeAvx2SolverBody, lastActiveStamp), "SolverBodyVel stamp offset mismatch");
					static_assert(sizeof(PlayForgeSimdBatchIso) == sizeof(PlayForgeAvx2Batch4Iso), "SimdBatch4Iso size mismatch");
					static_assert(sizeof(PlayForgeSimdPointIsoFp32) == sizeof(PlayForgeAvx2Point4Iso), "SimdPoint4IsoFp32 size mismatch");
					static_assert(sizeof(PlayForgeSimdBatchGen) == sizeof(PlayForgeAvx2Batch4Gen), "SimdBatch4Gen size mismatch");
					static_assert(sizeof(PlayForgeSimdPointGenFp32) == sizeof(PlayForgeAvx2Point4Gen), "SimdPoint4Gen size mismatch");
					if (PlayForgeCpuHasAvx2())
					{
						if (desc.isoBatchBegin < desc.isoBatchEnd)
						{
							any_impulse_applied |= PlayForgeAvx2SolveIsoRange(
								reinterpret_cast<PlayForgeAvx2Batch4Iso *>(iso_batches),
								reinterpret_cast<PlayForgeAvx2Point4Iso *>(iso_pts32),
								desc.isoBatchBegin, desc.isoBatchEnd, desc.isBodyDisjoint != 0u,
								reinterpret_cast<PlayForgeAvx2SolverBody *>(sb_mut),
								use_eps_rsqrt, inSolveStamp, inAllowSkip, prefetch_simd);
						}
						if (desc.genBatchBegin < desc.genBatchEnd)
						{
							any_impulse_applied |= PlayForgeAvx2SolveGenRange(
								reinterpret_cast<const PlayForgeAvx2Batch4Gen *>(gen_batches32),
								reinterpret_cast<PlayForgeAvx2Point4Gen *>(gen_pts32),
								desc.genBatchBegin, desc.genBatchEnd, desc.isBodyDisjoint != 0u,
								reinterpret_cast<PlayForgeAvx2SolverBody *>(sb_mut),
								use_eps_rsqrt, inSolveStamp, prefetch_simd);
						}
					}
					else
#endif
					{
						for (uint32 b = desc.isoBatchBegin; b < desc.isoBatchEnd; ++b)
						{
							if (prefetch_simd && b + 1u < desc.isoBatchEnd)
							{
								const PlayForgeSimdBatchIso &next_b = iso_batches[b + 1u];
								for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
								{
									PlayForgePrefetch(&sb_mut[next_b.bodyIdx1[lane]]);
									if ((next_b.dynMask2 & (1u << lane)) != 0u)
										PlayForgePrefetch(&sb_mut[next_b.bodyIdx2[lane]]);
								}
							}
							PlayForgeSimdBatchIso &batch = iso_batches[b];
							any_impulse_applied |= PlayForgeSolveSimdBatchIso(batch, iso_pts32 + batch.firstPoint, sb_mut, use_eps_rsqrt, inSolveStamp, inAllowSkip);
						}
						for (uint32 b = desc.genBatchBegin; b < desc.genBatchEnd; ++b)
						{
							if (prefetch_simd && b + 1u < desc.genBatchEnd)
							{
								const PlayForgeSimdBatchGen &next_b = gen_batches32[b + 1u];
								for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
								{
									PlayForgePrefetch(&sb_mut[next_b.bodyIdx1[lane]]);
									if ((next_b.dynMask2 & (1u << lane)) != 0u)
										PlayForgePrefetch(&sb_mut[next_b.bodyIdx2[lane]]);
								}
							}
							const PlayForgeSimdBatchGen &batch = gen_batches32[b];
							any_impulse_applied |= PlayForgeSolveSimdBatchGen(batch, gen_pts32 + batch.firstPoint, sb_mut, use_eps_rsqrt, inSolveStamp);
						}
					}
				}
				else
#endif
#if defined(PLAYFORGE_RUNTIME_AVX2_DISPATCH) && defined(PLAYFORGE_SIMD_SOLVER_FP32)
				if (PlayForgeCpuHasAvx2())
				{
					static_assert(sizeof(PlayForgeSimdPointIso) == sizeof(PlayForgeAvx2Point4IsoFp16), "SimdPoint4IsoFp16 size mismatch");
					auto mat_thunk = [](const void *inCtx, PlayForgeAvx2Batch4Iso &ioB, PlayForgeAvx2Point4IsoFp16 *ioP) {
						static_cast<const ContactConstraintManager *>(inCtx)->MaterializeDeferredSimdBatchIso(
							reinterpret_cast<PlayForgeSimdBatchIso &>(ioB),
							reinterpret_cast<PlayForgeSimdPointIso *>(ioP));
					};
					if (desc.isoBatchBegin < desc.isoBatchEnd)
					{
						any_impulse_applied |= PlayForgeAvx2SolveIsoRangeFp16(
							reinterpret_cast<PlayForgeAvx2Batch4Iso *>(iso_batches),
							reinterpret_cast<PlayForgeAvx2Point4IsoFp16 *>(iso_pts),
							desc.isoBatchBegin, desc.isoBatchEnd, desc.isBodyDisjoint != 0u,
							reinterpret_cast<PlayForgeAvx2SolverBody *>(sb_mut),
							use_eps_rsqrt, inSolveStamp, inAllowSkip, prefetch_simd,
							mat_thunk, this);
					}
					if (desc.genBatchBegin < desc.genBatchEnd)
					{
						any_impulse_applied |= PlayForgeAvx2SolveGenRange(
							reinterpret_cast<const PlayForgeAvx2Batch4Gen *>(mSimdGenBatches.data()),
							reinterpret_cast<PlayForgeAvx2Point4Gen *>(mSimdGenPoints.data()),
							desc.genBatchBegin, desc.genBatchEnd, desc.isBodyDisjoint != 0u,
							reinterpret_cast<PlayForgeAvx2SolverBody *>(sb_mut),
							use_eps_rsqrt, inSolveStamp, prefetch_simd);
					}
				}
				else
#endif
				{
				for (uint32 b = desc.isoBatchBegin; b < desc.isoBatchEnd; ++b)
				{
					if (prefetch_simd && b + 1u < desc.isoBatchEnd)
					{
						const PlayForgeSimdBatchIso &next_b = iso_batches[b + 1u];
						for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
						{
							PlayForgePrefetchWrite(&sb_mut[next_b.bodyIdx1[lane]]);
							if ((next_b.dynMask2 & (1u << lane)) != 0u)
								PlayForgePrefetchWrite(&sb_mut[next_b.bodyIdx2[lane]]);
						}
						if ((next_b.allPoseStatic & 2u) == 0u)
						{
							const char *pf_pt = reinterpret_cast<const char *>(iso_pts + next_b.firstPoint);
							PlayForgePrefetch(pf_pt);
							PlayForgePrefetch(pf_pt + 64);
							PlayForgePrefetch(pf_pt + 128);
							PlayForgePrefetch(pf_pt + 192);
						}
						if (b + 2u < desc.isoBatchEnd)
						{
							const char *pf_b2 = reinterpret_cast<const char *>(&iso_batches[b + 2u]);
							PlayForgePrefetch(pf_b2);
							PlayForgePrefetch(pf_b2 + 64);
						}
					}
					PlayForgeSimdBatchIso &batch = iso_batches[b];
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
					if ((batch.allPoseStatic & 2u) != 0u)
					{
						if (PlayForgeTrySkipDeferredSimdBatchIso(batch, sb_mut, use_eps_rsqrt, inSolveStamp, inAllowSkip))
							continue;
						MaterializeDeferredSimdBatchIso(batch, iso_pts + batch.firstPoint);
					}
#endif
					any_impulse_applied |= PlayForgeSolveSimdBatchIso(batch, iso_pts + batch.firstPoint, sb_mut, use_eps_rsqrt, inSolveStamp, inAllowSkip);
				}

				const PlayForgeSimdBatchGen *gen_batches = mSimdGenBatches.data();
				PlayForgeSimdPointGen *gen_pts = mSimdGenPoints.data();
				for (uint32 b = desc.genBatchBegin; b < desc.genBatchEnd; ++b)
				{
					if (prefetch_simd && b + 1u < desc.genBatchEnd)
					{
						const PlayForgeSimdBatchGen &next_b = gen_batches[b + 1u];
						for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
						{
							PlayForgePrefetchWrite(&sb_mut[next_b.bodyIdx1[lane]]);
							if ((next_b.dynMask2 & (1u << lane)) != 0u)
								PlayForgePrefetchWrite(&sb_mut[next_b.bodyIdx2[lane]]);
						}
						const char *pf_pt = reinterpret_cast<const char *>(gen_pts + next_b.firstPoint);
						PlayForgePrefetch(pf_pt);
						PlayForgePrefetch(pf_pt + 64);
						PlayForgePrefetch(pf_pt + 128);
						PlayForgePrefetch(pf_pt + 192);
						if (b + 2u < desc.genBatchEnd)
						{
							const char *pf_b2 = reinterpret_cast<const char *>(&gen_batches[b + 2u]);
							PlayForgePrefetch(pf_b2);
							PlayForgePrefetch(pf_b2 + 64);
						}
					}
					const PlayForgeSimdBatchGen &batch = gen_batches[b];
					any_impulse_applied |= PlayForgeSolveSimdBatchGen(batch, gen_pts + batch.firstPoint, sb_mut, use_eps_rsqrt, inSolveStamp);
				}
				}

				if (desc.remBegin < desc.remEnd)
				{
					const uint32 *rem_all = mSimdRemIndices.data();
					for (uint32 r = desc.remBegin; r < desc.remEnd; ++r)
					{
						const uint32 hdr_idx = rem_all[r];
						const SolverVelHeader &hdr = hdr_all[hdr_idx];
						const SolverPosHeader &pos_hdr = pos_hdr_all[hdr_idx];
						SolverVelPoint *pts = pts_all + hdr.mFirstPoint;
						bool rem_act = false;
						if (use_eps_rsqrt)
						{
							switch (hdr.mMotionPairType)
							{
							case 0: rem_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Dynamic, true, true, true>(hdr, pos_hdr, pts); break;
							case 1: rem_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Static, true, true, true>(hdr, pos_hdr, pts); break;
							case 2: rem_act = sSolveVelocityPacked<EMotionType::Static, EMotionType::Dynamic, true, true, true>(hdr, pos_hdr, pts); break;
							case 3: rem_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Kinematic, true, true, true>(hdr, pos_hdr, pts); break;
							case 4: rem_act = sSolveVelocityPacked<EMotionType::Kinematic, EMotionType::Dynamic, true, true, true>(hdr, pos_hdr, pts); break;
							default: JPH_ASSERT(false); break;
							}
						}
						else
						{
							switch (hdr.mMotionPairType)
							{
							case 0: rem_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Dynamic, true, true, false>(hdr, pos_hdr, pts); break;
							case 1: rem_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Static, true, true, false>(hdr, pos_hdr, pts); break;
							case 2: rem_act = sSolveVelocityPacked<EMotionType::Static, EMotionType::Dynamic, true, true, false>(hdr, pos_hdr, pts); break;
							case 3: rem_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Kinematic, true, true, false>(hdr, pos_hdr, pts); break;
							case 4: rem_act = sSolveVelocityPacked<EMotionType::Kinematic, EMotionType::Dynamic, true, true, false>(hdr, pos_hdr, pts); break;
							default: JPH_ASSERT(false); break;
							}
						}
						if (rem_act)
						{
							any_impulse_applied = true;
							stamp_hdr_bodies(hdr);
						}
					}
				}
				return any_impulse_applied;
			}
#endif
			const SolverBodyVel *sb_all = sb_mut;
			auto solve_sb_batch = [&](auto use_fma_tag, auto use_eps_tag)
			{
				constexpr bool cUseFma = decltype(use_fma_tag)::value;
				constexpr bool cUseEps = decltype(use_eps_tag)::value;
				for (uint32 k = 0; k < count; ++k)
				{
					const uint32 hdr_idx = contiguous ? (base + k) : (inConstraintIdxBegin[k] & ~cPackedConstraintFlag);
					if (do_prefetch && k + 2 < count)
					{
						const uint32 pf_idx = contiguous ? (base + k + 2) : (inConstraintIdxBegin[k + 2] & ~cPackedConstraintFlag);
						const SolverVelHeader &pf = hdr_all[pf_idx];
						if (pf.mBodyIdx1 != Body::cInactiveIndex) PlayForgePrefetchWrite(&sb_mut[pf.mBodyIdx1]);
						if (pf.mBodyIdx2 != Body::cInactiveIndex) PlayForgePrefetchWrite(&sb_mut[pf.mBodyIdx2]);
					}

					const SolverVelHeader &hdr = hdr_all[hdr_idx];
					const SolverPosHeader &pos_hdr = pos_hdr_all[hdr_idx];
					bool hdr_act = false;
					if ((hdr.mFlags & 8) != 0)
					{
						SolverVelPointIso *ipts = iso_all + hdr.mFirstPoint;
						const bool has_dof = (hdr.mFlags & 4) != 0;
						switch (hdr.mMotionPairType)
						{
						case 0:
							hdr_act = has_dof
								? sSolveVelocityPackedIsoImpl<EMotionType::Dynamic, EMotionType::Dynamic, true, cUseEps>(hdr, pos_hdr, ipts)
								: sSolveVelocityPackedIsoImpl<EMotionType::Dynamic, EMotionType::Dynamic, false, cUseEps>(hdr, pos_hdr, ipts);
							break;
						case 1:
							hdr_act = has_dof
								? sSolveVelocityPackedIsoImpl<EMotionType::Dynamic, EMotionType::Static, true, cUseEps>(hdr, pos_hdr, ipts)
								: sSolveVelocityPackedIsoImpl<EMotionType::Dynamic, EMotionType::Static, false, cUseEps>(hdr, pos_hdr, ipts);
							break;
						default:
							hdr_act = has_dof
								? sSolveVelocityPackedIsoImpl<EMotionType::Static, EMotionType::Dynamic, true, cUseEps>(hdr, pos_hdr, ipts)
								: sSolveVelocityPackedIsoImpl<EMotionType::Static, EMotionType::Dynamic, false, cUseEps>(hdr, pos_hdr, ipts);
							break;
						}
					}
					else
					{
						SolverVelPoint *pts = pts_all + hdr.mFirstPoint;
						switch (hdr.mMotionPairType)
						{
						case 0: hdr_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Dynamic, true, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
						case 1: hdr_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Static, true, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
						case 2: hdr_act = sSolveVelocityPacked<EMotionType::Static, EMotionType::Dynamic, true, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
						case 3: hdr_act = sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Kinematic, true, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
						case 4: hdr_act = sSolveVelocityPacked<EMotionType::Kinematic, EMotionType::Dynamic, true, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
						default: JPH_ASSERT(false); break;
						}
					}
					if (hdr_act)
					{
						any_impulse_applied = true;
						stamp_hdr_bodies(hdr);
					}
				}
			};
			if (use_fma && use_eps_rsqrt)
				solve_sb_batch(std::true_type {}, std::true_type {});
			else if (use_fma)
				solve_sb_batch(std::true_type {}, std::false_type {});
			else if (use_eps_rsqrt)
				solve_sb_batch(std::false_type {}, std::true_type {});
			else
				solve_sb_batch(std::false_type {}, std::false_type {});
		}
		else
		{
			auto solve_mp_batch = [&](auto use_fma_tag, auto use_eps_tag)
			{
				constexpr bool cUseFma = decltype(use_fma_tag)::value;
				constexpr bool cUseEps = decltype(use_eps_tag)::value;
				for (uint32 k = 0; k < count; ++k)
				{
					const uint32 hdr_idx = contiguous ? (base + k) : (inConstraintIdxBegin[k] & ~cPackedConstraintFlag);
					if (do_prefetch && k + 2 < count)
					{
						const uint32 pf_idx = contiguous ? (base + k + 2) : (inConstraintIdxBegin[k + 2] & ~cPackedConstraintFlag);
						const SolverPosHeader &pf = pos_hdr_all[pf_idx];
						if (pf.mMP1 != nullptr) PlayForgePrefetch(pf.mMP1);
						if (pf.mMP2 != nullptr) PlayForgePrefetch(pf.mMP2);
					}

					const SolverVelHeader &hdr = hdr_all[hdr_idx];
					const SolverPosHeader &pos_hdr = pos_hdr_all[hdr_idx];
					SolverVelPoint *pts = pts_all + hdr.mFirstPoint;
					switch (hdr.mMotionPairType)
					{
					case 0: any_impulse_applied |= sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Dynamic, false, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
					case 1: any_impulse_applied |= sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Static, false, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
					case 2: any_impulse_applied |= sSolveVelocityPacked<EMotionType::Static, EMotionType::Dynamic, false, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
					case 3: any_impulse_applied |= sSolveVelocityPacked<EMotionType::Dynamic, EMotionType::Kinematic, false, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
					case 4: any_impulse_applied |= sSolveVelocityPacked<EMotionType::Kinematic, EMotionType::Dynamic, false, cUseFma, cUseEps>(hdr, pos_hdr, pts); break;
					default: JPH_ASSERT(false); break;
					}
				}
			};
			if (use_fma && use_eps_rsqrt)
				solve_mp_batch(std::true_type {}, std::true_type {});
			else if (use_fma)
				solve_mp_batch(std::true_type {}, std::false_type {});
			else if (use_eps_rsqrt)
				solve_mp_batch(std::false_type {}, std::true_type {});
			else
				solve_mp_batch(std::false_type {}, std::false_type {});
		}
		return any_impulse_applied;
	}

	for (const uint32 *constraint_idx = inConstraintIdxBegin; constraint_idx < inConstraintIdxEnd; ++constraint_idx)
	{
		if (do_prefetch)
		{
			if (constraint_idx + 2 < inConstraintIdxEnd)
			{
				const char *pf_c = reinterpret_cast<const char *>(GetConstraintHeaderPtr(constraint_idx[2]));
				PlayForgePrefetch(pf_c);
				PlayForgePrefetch(pf_c + 64);
				PlayForgePrefetch(pf_c + 128);
			}
			if (constraint_idx + 1 < inConstraintIdxEnd)
			{
				const Body *nb1, *nb2;
				GetAffectedBodies(constraint_idx[1], nb1, nb2);
				PlayForgePrefetch(nb1);
				PlayForgePrefetch(nb2);
			}
		}

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(*constraint_idx))
			MaterializeCompactIsoToFull(*constraint_idx);
#endif
		ContactConstraint &constraint = GetFullConstraint(*constraint_idx);
		if ((constraint.mQuietStaticMask & 0x80u) != 0u)
			sMaterializeDeferredIsoInvI(constraint);

		// Fetch bodies
		Body &body1 = *constraint.mBody1;
		EMotionType motion_type1 = constraint.GetEffectiveMotionType1();
		MotionProperties *motion_properties1 = (motion_type1 != EMotionType::Static) ? body1.GetMotionPropertiesUnchecked() : nullptr;

		Body &body2 = *constraint.mBody2;
		EMotionType motion_type2 = constraint.GetEffectiveMotionType2();
		MotionProperties *motion_properties2 = (motion_type2 != EMotionType::Static) ? body2.GetMotionPropertiesUnchecked() : nullptr;

		uint32 idx1 = Body::cInactiveIndex, idx2 = Body::cInactiveIndex;
		if (use_sb)
		{
			if (motion_type1 != EMotionType::Static)
			{
				idx1 = body1.GetIndexInActiveBodiesInternal();
				if (idx1 != Body::cInactiveIndex)
				{
					motion_properties1->mLinearVelocity = mSolverBodies[idx1].mLinearVelocity;
					motion_properties1->mAngularVelocity = mSolverBodies[idx1].mAngularVelocity;
				}
			}
			if (motion_type2 != EMotionType::Static)
			{
				idx2 = body2.GetIndexInActiveBodiesInternal();
				if (idx2 != Body::cInactiveIndex)
				{
					motion_properties2->mLinearVelocity = mSolverBodies[idx2].mLinearVelocity;
					motion_properties2->mAngularVelocity = mSolverBodies[idx2].mAngularVelocity;
				}
			}
		}

		// Dispatch to the correct templated form
		bool constraint_applied = false;
		switch (motion_type1)
		{
		case EMotionType::Dynamic:
			switch (motion_type2)
			{
			case EMotionType::Dynamic:
				constraint_applied = sSolveVelocityConstraint<EMotionType::Dynamic, EMotionType::Dynamic>(constraint, motion_properties1, motion_properties2);
				break;

			case EMotionType::Kinematic:
				constraint_applied = sSolveVelocityConstraint<EMotionType::Dynamic, EMotionType::Kinematic>(constraint, motion_properties1, motion_properties2);
				break;

			case EMotionType::Static:
				constraint_applied = sSolveVelocityConstraint<EMotionType::Dynamic, EMotionType::Static>(constraint, motion_properties1, motion_properties2);
				break;

			default:
				JPH_ASSERT(false);
				break;
			}
			break;

		case EMotionType::Kinematic:
			JPH_ASSERT(motion_type2 == EMotionType::Dynamic);
			constraint_applied = sSolveVelocityConstraint<EMotionType::Kinematic, EMotionType::Dynamic>(constraint, motion_properties1, motion_properties2);
			break;

		case EMotionType::Static:
			JPH_ASSERT(motion_type2 == EMotionType::Dynamic);
			constraint_applied = sSolveVelocityConstraint<EMotionType::Static, EMotionType::Dynamic>(constraint, motion_properties1, motion_properties2);
			break;

		default:
			JPH_ASSERT(false);
			break;
		}
		any_impulse_applied |= constraint_applied;

		if (use_sb && constraint_applied)
		{
			if (motion_type1 == EMotionType::Dynamic && idx1 != Body::cInactiveIndex)
			{
				mSolverBodies[idx1].mLinearVelocity = motion_properties1->mLinearVelocity;
				mSolverBodies[idx1].mAngularVelocity = motion_properties1->mAngularVelocity;
				if (inSolveStamp != 0u)
					mSolverBodies[idx1].mLastActiveStamp = inSolveStamp;
			}
			if (motion_type2 == EMotionType::Dynamic && idx2 != Body::cInactiveIndex)
			{
				mSolverBodies[idx2].mLinearVelocity = motion_properties2->mLinearVelocity;
				mSolverBodies[idx2].mAngularVelocity = motion_properties2->mAngularVelocity;
				if (inSolveStamp != 0u)
					mSolverBodies[idx2].mLastActiveStamp = inSolveStamp;
			}
		}
	}

	return any_impulse_applied;
}

void ContactConstraintManager::StoreAppliedImpulses(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd) const
{
	const uint32 count = uint32(inConstraintIdxEnd - inConstraintIdxBegin);
	if (count == 0)
		return;

	if ((inConstraintIdxBegin[0] & cPackedConstraintFlag) != 0)
	{
		const uint32 base = inConstraintIdxBegin[0] & ~cPackedConstraintFlag;
		const bool contiguous = ((inConstraintIdxBegin[count - 1] & ~cPackedConstraintFlag) == base + count - 1);
		const SolverVelHeader *hdr_all = mSolverHeaders.data();
		const SolverPosHeader *pos_hdr_all = mSolverPosHeaders.data();
		const SolverVelPoint *vp_all = mSolverVelPoints.data();
		const SolverVelPointIso *iso_all = mSolverVelPointsIso.data();
		const SolverPosPoint *pp_all = mSolverPosPoints.data();

#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
		if ((hdr_all[base].mFlags & 16) != 0 && mSimdBatchDescs[pos_hdr_all[base].mSimdDescIdx].batchCount == count)
		{
			const PlayForgeSimdBatchDesc &desc = mSimdBatchDescs[pos_hdr_all[base].mSimdDescIdx];
			const PlayForgeSimdBatchIso *iso_batches = mSimdIsoBatches.data();
			auto writeback_iso_gen = [&](const auto *iso_pts, const auto *gen_pts)
			{
			for (uint32 b = desc.isoBatchBegin; b < desc.isoBatchEnd; ++b)
			{
				if (b + 1u < desc.isoBatchEnd)
				{
					const PlayForgeSimdBatchIso &nb = iso_batches[b + 1u];
					const uint8 n_dm = nb.dirtyLaneMask;
					if (n_dm != 0u)
					{
						for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
						{
							if ((n_dm & (1u << lane)) != 0u && nb.cachedPtBase[lane] != nullptr)
							{
								const char *pf_cp = static_cast<const char *>(nb.cachedPtBase[lane]);
								PlayForgePrefetch(pf_cp);
								if (nb.laneNumPoints[lane] >= 3u)
								{
									PlayForgePrefetch(pf_cp + 64);
									PlayForgePrefetch(pf_cp + 128);
								}
							}
						}
					}
				}
				const PlayForgeSimdBatchIso &batch = iso_batches[b];
				const uint8 dm = batch.dirtyLaneMask;
				if (dm == 0u)
					continue;
				const auto *bpts = iso_pts + batch.firstPoint;
				for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
				{
					if ((dm & (1u << lane)) == 0u)
						continue;
					CachedContactPoint *cp = static_cast<CachedContactPoint *>(batch.cachedPtBase[lane]);
					const uint32 np = batch.laneNumPoints[lane];
					if (cp == nullptr)
						continue;
					bool lane_zero = true;
					for (uint32 i = 0; i < np; ++i)
					{
						const float ln = bpts[i].lambdaN[lane];
						const float lf1 = bpts[i].lambdaF1[lane];
						const float lf2 = bpts[i].lambdaF2[lane];
						cp[i].mNonPenetrationLambda = ln;
						cp[i].mFrictionLambda[0] = lf1;
						cp[i].mFrictionLambda[1] = lf2;
						if (ln != 0.0f || lf1 != 0.0f || lf2 != 0.0f)
							lane_zero = false;
					}
					CachedManifold *cm = sManifoldFromCachedPoints(cp);
					if (lane_zero)
						cm->mCapacity |= 0x80u;
					else
						cm->mCapacity &= 0x7Fu;
				}
			}

			const PlayForgeSimdBatchGen *gen_batches = mSimdGenBatches.data();
			for (uint32 b = desc.genBatchBegin; b < desc.genBatchEnd; ++b)
			{
				if (b + 1u < desc.genBatchEnd)
				{
					const PlayForgeSimdBatchGen &nb = gen_batches[b + 1u];
					for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
					{
						if (nb.cachedPtBase[lane] != nullptr)
						{
							const char *pf_cp = static_cast<const char *>(nb.cachedPtBase[lane]);
							PlayForgePrefetch(pf_cp);
							if (nb.laneNumPoints[lane] >= 3u)
								PlayForgePrefetch(pf_cp + 64);
						}
					}
				}
				const PlayForgeSimdBatchGen &batch = gen_batches[b];
				const auto *bpts = gen_pts + batch.firstPoint;
				for (uint32 lane = 0; lane < cPlayForgeSimdWidth; ++lane)
				{
					CachedContactPoint *cp = static_cast<CachedContactPoint *>(batch.cachedPtBase[lane]);
					const uint32 np = batch.laneNumPoints[lane];
					if (cp == nullptr)
						continue;
					for (uint32 i = 0; i < np; ++i)
					{
						cp[i].mNonPenetrationLambda = bpts[i].lambdaN[lane];
						cp[i].mFrictionLambda[0] = bpts[i].lambdaF1[lane];
						cp[i].mFrictionLambda[1] = bpts[i].lambdaF2[lane];
					}
					sManifoldFromCachedPoints(cp)->mCapacity &= 0x7Fu;
				}
			}
			};
#if defined(PLAYFORGE_SIMD_DUAL_FP32)
			if (mSimdUseFp32)
				writeback_iso_gen(mSimdIsoPointsFp32.data(), mSimdGenPointsFp32.data());
			else
#endif
				writeback_iso_gen(mSimdIsoPoints.data(), mSimdGenPoints.data());

			const uint32 *rem_all = mSimdRemIndices.data();
			for (uint32 r = desc.remBegin; r < desc.remEnd; ++r)
			{
				const uint32 hdr_idx = rem_all[r];
				const SolverVelHeader &hdr = hdr_all[hdr_idx];
				const SolverPosHeader &pos_hdr = pos_hdr_all[hdr_idx];
				const uint32 np = hdr.mNumPoints;
				const SolverPosPoint *pp = pp_all + pos_hdr.mFirstPosPoint;
				const SolverVelPoint *vp = vp_all + hdr.mFirstPoint;
				for (uint32 i = 0; i < np; ++i)
				{
					CachedContactPoint *cp = pp[i].mCachedPoint;
					cp->mNonPenetrationLambda = vp[i].mLambdaN;
					cp->mFrictionLambda[0] = vp[i].mLambdaF1;
					cp->mFrictionLambda[1] = vp[i].mLambdaF2;
				}
				if (np > 0u)
					sManifoldFromCachedPoints(pp[0].mCachedPoint)->mCapacity &= 0x7Fu;
			}
			return;
		}
#endif

		for (uint32 k = 0; k < count; ++k)
		{
			const uint32 hdr_idx = contiguous ? (base + k) : (inConstraintIdxBegin[k] & ~cPackedConstraintFlag);
			const SolverVelHeader &hdr = hdr_all[hdr_idx];
			const SolverPosHeader &pos_hdr = pos_hdr_all[hdr_idx];
			const uint32 np = hdr.mNumPoints;
			if ((hdr.mFlags & 32u) != 0u)
			{
				if (k + 1u < count)
				{
					const uint32 next_idx = contiguous ? (base + k + 1u) : (inConstraintIdxBegin[k + 1u] & ~cPackedConstraintFlag);
					if ((hdr_all[next_idx].mFlags & 32u) != 0u)
					{
						const char *pf_cp = reinterpret_cast<const char *>(pos_hdr_all[next_idx].mCachedPtsBase);
						PlayForgePrefetchWrite(pf_cp);
						if (hdr_all[next_idx].mNumPoints >= 3u)
							PlayForgePrefetchWrite(pf_cp + 64);
					}
				}
				CachedContactPoint *cp_base = pos_hdr.mCachedPtsBase;
				const SolverVelPointIso *vp = iso_all + hdr.mFirstPoint;
				bool all_zero = true;
				for (uint32 i = 0; i < np; ++i)
				{
					const float ln = vp[i].mLambdaN;
					const float lf1 = vp[i].mLambdaF1;
					const float lf2 = vp[i].mLambdaF2;
					cp_base[i].mNonPenetrationLambda = ln;
					cp_base[i].mFrictionLambda[0] = lf1;
					cp_base[i].mFrictionLambda[1] = lf2;
					if (ln != 0.0f || lf1 != 0.0f || lf2 != 0.0f)
						all_zero = false;
				}
				if (np > 0u)
				{
					CachedManifold *cm = sManifoldFromCachedPoints(cp_base);
					if (all_zero)
						cm->mCapacity |= 0x80u;
					else
						cm->mCapacity &= 0x7Fu;
				}
				continue;
			}
			const SolverPosPoint *pp = pp_all + pos_hdr.mFirstPosPoint;
			if ((hdr.mFlags & 8) != 0)
			{
				const SolverVelPointIso *vp = iso_all + hdr.mFirstPoint;
				bool all_zero = true;
				for (uint32 i = 0; i < np; ++i)
				{
					CachedContactPoint *cp = pp[i].mCachedPoint;
					const float ln = vp[i].mLambdaN;
					const float lf1 = vp[i].mLambdaF1;
					const float lf2 = vp[i].mLambdaF2;
					cp->mNonPenetrationLambda = ln;
					cp->mFrictionLambda[0] = lf1;
					cp->mFrictionLambda[1] = lf2;
					if (ln != 0.0f || lf1 != 0.0f || lf2 != 0.0f)
						all_zero = false;
				}
				if (np > 0u)
				{
					CachedManifold *cm = sManifoldFromCachedPoints(pp[0].mCachedPoint);
					if (all_zero)
						cm->mCapacity |= 0x80u;
					else
						cm->mCapacity &= 0x7Fu;
				}
			}
			else
			{
				const SolverVelPoint *vp = vp_all + hdr.mFirstPoint;
				for (uint32 i = 0; i < np; ++i)
				{
					CachedContactPoint *cp = pp[i].mCachedPoint;
					cp->mNonPenetrationLambda = vp[i].mLambdaN;
					cp->mFrictionLambda[0] = vp[i].mLambdaF1;
					cp->mFrictionLambda[1] = vp[i].mLambdaF2;
				}
				if (np > 0u)
					sManifoldFromCachedPoints(pp[0].mCachedPoint)->mCapacity &= 0x7Fu;
			}
		}
		return;
	}

	// Copy back total applied impulse to cache for the next frame
	for (const uint32 *constraint_idx = inConstraintIdxBegin; constraint_idx < inConstraintIdxEnd; ++constraint_idx)
	{
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(*constraint_idx))
			MaterializeCompactIsoToFull(*constraint_idx);
#endif
		const ContactConstraint &constraint = GetFullConstraint(*constraint_idx);

		for (const WorldContactPoint &wcp : constraint.mContactPoints)
		{
			wcp.mContactPoint->mNonPenetrationLambda = wcp.mNonPenetrationConstraint.GetTotalLambda();
			wcp.mContactPoint->mFrictionLambda[0] = wcp.mFrictionConstraint1.GetTotalLambda();
			wcp.mContactPoint->mFrictionLambda[1] = wcp.mFrictionConstraint2.GetTotalLambda();
		}
		if (!constraint.mContactPoints.empty())
			sManifoldFromCachedPoints(constraint.mContactPoints[0].mContactPoint)->mCapacity &= 0x7Fu;
	}
}

template <bool Dyn1, bool Dyn2, bool Stage8Pos>
static JPH_INLINE bool sSolvePositionFastPoints(
	Body &body1,
	Body &body2,
	float inv_m1,
	float inv_i_scale1,
	float inv_m2,
	float inv_i_scale2,
	float iso_inv_i1,
	float iso_inv_i2,
	Vec3Arg ws_normal,
	uint32 num_pts,
	const Float3 *inLocalPos1,
	const Float3 *inLocalPos2,
	size_t inPosStrideBytes,
	float inPenSlop,
	float inMaxPenDist,
	float inBaumgarte)
{
	if constexpr (Stage8Pos)
	{
		// Stage 8C-3: Exact projection early-out (dot(p2-p1, N) == dot(c2-c1, N) + dot(l2, q2^-1*N) - dot(l1, q1^-1*N))
		// Skips BOTH Mat44 transform builds and ALL 8 matrix-vector multiplies when separation >= 0 (80-95% of contacts!)
		const RVec3 c1 = body1.GetCenterOfMassPosition();
		const RVec3 c2 = body2.GetCenterOfMassPosition();
		const Quat q1 = body1.GetRotation();
		const Quat q2 = body2.GetRotation();
		const Vec3 n_loc1 = q1.Conjugated() * ws_normal;
		const Vec3 n_loc2 = q2.Conjugated() * ws_normal;
		const float base_sep = Vec3(c2 - c1).Dot(ws_normal) + inPenSlop;

		bool have_xf = false;
		RMat44 transform1, transform2;
		bool have_inv_i1 = false;
		bool have_inv_i2 = false;
		bool rot1_dirty = false;
		bool rot2_dirty = false;
		Mat44 inv_i1;
		Mat44 inv_i2;
		bool any_applied = false;

		const char *p1_ptr = reinterpret_cast<const char *>(inLocalPos1);
		const char *p2_ptr = reinterpret_cast<const char *>(inLocalPos2);

		for (uint32 i = 0; i < num_pts; ++i, p1_ptr += inPosStrideBytes, p2_ptr += inPosStrideBytes)
		{
			const Vec3 lp1 = Vec3::sLoadFloat3Unsafe(*reinterpret_cast<const Float3 *>(p1_ptr));
			const Vec3 lp2 = Vec3::sLoadFloat3Unsafe(*reinterpret_cast<const Float3 *>(p2_ptr));
			const float raw_sep = base_sep + PlayForgeFusedDot2(lp2, n_loc2, -lp1, n_loc1);
			if (raw_sep >= 0.0f)
				continue;

			const float separation = max(raw_sep, -inMaxPenDist);
			if (!have_xf)
			{
				transform1 = RMat44::sRotationTranslation(q1, c1);
				transform2 = RMat44::sRotationTranslation(q2, c2);
				have_xf = true;
			}

			const RVec3 p1 = transform1 * lp1;
			const RVec3 p2 = transform2 * lp2;
			const RVec3 p = 0.5_r * (p1 + p2);
			float inv_eff_mass = 0.0f;
			Vec3 invI1_r1xN, invI2_r2xN;

			if constexpr (Dyn1)
			{
				const Vec3 r1 = Vec3(p - body1.GetCenterOfMassPosition());
				const Vec3 r1xN = r1.Cross(ws_normal);
				if (iso_inv_i1 > 0.0f)
				{
					invI1_r1xN = iso_inv_i1 * r1xN;
					inv_eff_mass += inv_m1 + iso_inv_i1 * r1xN.LengthSq();
				}
				else
				{
					if (!have_inv_i1)
					{
						const MotionProperties *mp1 = body1.GetMotionPropertiesUnchecked();
						inv_i1 = inv_i_scale1 * mp1->GetInverseInertiaForRotation(rot1_dirty ? Mat44::sRotation(body1.GetRotation()) : transform1.GetRotation());
						have_inv_i1 = true;
					}
					invI1_r1xN = inv_i1.Multiply3x3(r1xN);
					inv_eff_mass += inv_m1 + invI1_r1xN.Dot(r1xN);
				}
			}
			if constexpr (Dyn2)
			{
				const Vec3 r2 = Vec3(p - body2.GetCenterOfMassPosition());
				const Vec3 r2xN = r2.Cross(ws_normal);
				if (iso_inv_i2 > 0.0f)
				{
					invI2_r2xN = iso_inv_i2 * r2xN;
					inv_eff_mass += inv_m2 + iso_inv_i2 * r2xN.LengthSq();
				}
				else
				{
					if (!have_inv_i2)
					{
						const MotionProperties *mp2 = body2.GetMotionPropertiesUnchecked();
						inv_i2 = inv_i_scale2 * mp2->GetInverseInertiaForRotation(rot2_dirty ? Mat44::sRotation(body2.GetRotation()) : transform2.GetRotation());
						have_inv_i2 = true;
					}
					invI2_r2xN = inv_i2.Multiply3x3(r2xN);
					inv_eff_mass += inv_m2 + invI2_r2xN.Dot(r2xN);
				}
			}

			if (inv_eff_mass != 0.0f)
			{
				const float eff_mass = 1.0f / inv_eff_mass;
				// PlayForge v7-5: Negative inBaumgarte signals 30Hz Dynamic-vs-Static adaptive recovery
				// (use stock |inBaumgarte| for normal shallow contacts, boost to 0.55 only on deep sink < -0.04m).
				const float eff_baumgarte = (inBaumgarte < 0.0f)
					? ((separation < -0.04f) ? max(-inBaumgarte, 0.55f) : -inBaumgarte)
					: inBaumgarte;
				const float lambda = -eff_mass * eff_baumgarte * separation;
				if constexpr (Dyn1)
				{
					body1.SubPositionStep((lambda * inv_m1) * ws_normal);
					const Vec3 d_rot1 = lambda * invI1_r1xN;
					if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 64) != 0)
						body1.SubRotationStepFast(d_rot1);
					else
						body1.SubRotationStep(d_rot1);
					if (iso_inv_i1 <= 0.0f && i + 1 < num_pts && d_rot1.LengthSq() > 1.0e-4f)
					{
						rot1_dirty = true;
						have_inv_i1 = false;
					}
				}
				if constexpr (Dyn2)
				{
					body2.AddPositionStep((lambda * inv_m2) * ws_normal);
					const Vec3 d_rot2 = lambda * invI2_r2xN;
					if ((g_playforge_stage9_flags.load(std::memory_order_relaxed) & 64) != 0)
						body2.AddRotationStepFast(d_rot2);
					else
						body2.AddRotationStep(d_rot2);
					if (iso_inv_i2 <= 0.0f && i + 1 < num_pts && d_rot2.LengthSq() > 1.0e-4f)
					{
						rot2_dirty = true;
						have_inv_i2 = false;
					}
				}
				any_applied = true;
			}
		}

		return any_applied;
	}

	const RMat44 transform1 = body1.GetCenterOfMassTransform();
	const RMat44 transform2 = body2.GetCenterOfMassTransform();

	bool have_inv_i1 = false;
	bool have_inv_i2 = false;
	bool rot1_dirty = false;
	bool rot2_dirty = false;
	Mat44 inv_i1;
	Mat44 inv_i2;
	bool any_applied = false;

	const char *p1_ptr = reinterpret_cast<const char *>(inLocalPos1);
	const char *p2_ptr = reinterpret_cast<const char *>(inLocalPos2);

	for (uint32 i = 0; i < num_pts; ++i, p1_ptr += inPosStrideBytes, p2_ptr += inPosStrideBytes)
	{
		const RVec3 p1 = transform1 * Vec3::sLoadFloat3Unsafe(*reinterpret_cast<const Float3 *>(p1_ptr));
		const RVec3 p2 = transform2 * Vec3::sLoadFloat3Unsafe(*reinterpret_cast<const Float3 *>(p2_ptr));
		const float separation = max(Vec3(p2 - p1).Dot(ws_normal) + inPenSlop, -inMaxPenDist);
		if (separation < 0.0f)
		{
			const RVec3 p = 0.5_r * (p1 + p2);
			float inv_eff_mass = 0.0f;
			Vec3 invI1_r1xN, invI2_r2xN;

			if constexpr (Dyn1)
			{
				if (!have_inv_i1)
				{
					const MotionProperties *mp1 = body1.GetMotionPropertiesUnchecked();
					inv_i1 = inv_i_scale1 * mp1->GetInverseInertiaForRotation(rot1_dirty ? Mat44::sRotation(body1.GetRotation()) : transform1.GetRotation());
					have_inv_i1 = true;
				}
				const Vec3 r1 = Vec3(p - body1.GetCenterOfMassPosition());
				const Vec3 r1xN = r1.Cross(ws_normal);
				invI1_r1xN = inv_i1.Multiply3x3(r1xN);
				inv_eff_mass += inv_m1 + invI1_r1xN.Dot(r1xN);
			}
			if constexpr (Dyn2)
			{
				if (!have_inv_i2)
				{
					const MotionProperties *mp2 = body2.GetMotionPropertiesUnchecked();
					inv_i2 = inv_i_scale2 * mp2->GetInverseInertiaForRotation(rot2_dirty ? Mat44::sRotation(body2.GetRotation()) : transform2.GetRotation());
					have_inv_i2 = true;
				}
				const Vec3 r2 = Vec3(p - body2.GetCenterOfMassPosition());
				const Vec3 r2xN = r2.Cross(ws_normal);
				invI2_r2xN = inv_i2.Multiply3x3(r2xN);
				inv_eff_mass += inv_m2 + invI2_r2xN.Dot(r2xN);
			}

			if (inv_eff_mass != 0.0f)
			{
				const float eff_mass = 1.0f / inv_eff_mass;
				// PlayForge v7-5: Negative inBaumgarte signals 30Hz Dynamic-vs-Static adaptive recovery
				// (use stock |inBaumgarte| for normal shallow contacts, boost to 0.55 only on deep sink < -0.04m).
				const float eff_baumgarte = (inBaumgarte < 0.0f)
					? ((separation < -0.04f) ? max(-inBaumgarte, 0.55f) : -inBaumgarte)
					: inBaumgarte;
				const float lambda = -eff_mass * eff_baumgarte * separation;
				if constexpr (Dyn1)
				{
					body1.SubPositionStep((lambda * inv_m1) * ws_normal);
					const Vec3 d_rot1 = lambda * invI1_r1xN;
					body1.SubRotationStep(d_rot1);
					if (i + 1 < num_pts && d_rot1.LengthSq() > 1.0e-4f)
					{
						rot1_dirty = true;
						have_inv_i1 = false;
					}
				}
				if constexpr (Dyn2)
				{
					body2.AddPositionStep((lambda * inv_m2) * ws_normal);
					const Vec3 d_rot2 = lambda * invI2_r2xN;
					body2.AddRotationStep(d_rot2);
					if (i + 1 < num_pts && d_rot2.LengthSq() > 1.0e-4f)
					{
						rot2_dirty = true;
						have_inv_i2 = false;
					}
				}
				any_applied = true;
			}
		}
	}

	return any_applied;
}

bool ContactConstraintManager::SolvePositionConstraints(const uint32 *inConstraintIdxBegin, const uint32 *inConstraintIdxEnd)
{
	JPH_PROFILE_FUNCTION();

	const uint32 count = uint32(inConstraintIdxEnd - inConstraintIdxBegin);
	if (count == 0)
		return false;

	bool any_impulse_applied = false;
	const bool do_prefetch = (g_playforge_stage5_flags.load(std::memory_order_relaxed) & 2) != 0;
	const bool fast_pos = (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 32) != 0;
	const bool stage8_pos = (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 64) != 0;
	const bool use_sb = mUseSolverBodies;
	const SolverBodyVel *sb_all = use_sb ? mSolverBodies.data() : nullptr;
	const float pen_slop = mPhysicsSettings.mPenetrationSlop;
	const float max_pen = mPhysicsSettings.mMaxPenetrationDistance;
	const float baumgarte = mPhysicsSettings.mBaumgarte;
	// PlayForge v7-5/v7-13 (v7-34 MegaScale opt-in): Pass negated baumgarte for Dynamic-vs-Static when approx bit 2 is enabled
	// so shallow contacts keep stock baumgarte while deep sink (< -0.04m) recovers at 0.55; Standard profile uses exact user baumgarte.
	const float baumgarte_static = ((g_playforge_approx_flags.load(std::memory_order_relaxed) & 4) != 0) ? -baumgarte : baumgarte;

	// Packed path (when Stage 6E packed constraints during WarmStart)
	if ((inConstraintIdxBegin[0] & cPackedConstraintFlag) != 0)
	{
		const uint32 base = inConstraintIdxBegin[0] & ~cPackedConstraintFlag;
		const bool contiguous = ((inConstraintIdxBegin[count - 1] & ~cPackedConstraintFlag) == base + count - 1);
		const SolverVelHeader *hdr_all = mSolverHeaders.data();
		const SolverPosHeader *pos_hdr_all = mSolverPosHeaders.data();
		const SolverPosPoint *pp_all = mSolverPosPoints.data();

		for (uint32 k = 0; k < count; ++k)
		{
			const uint32 hdr_idx = contiguous ? (base + k) : (inConstraintIdxBegin[k] & ~cPackedConstraintFlag);
			if (do_prefetch && k + 2 < count)
			{
				const uint32 pf_idx = contiguous ? (base + k + 2) : (inConstraintIdxBegin[k + 2] & ~cPackedConstraintFlag);
				const SolverPosHeader &pf = pos_hdr_all[pf_idx];
				PlayForgePrefetch(pf.mBody1);
				PlayForgePrefetch(pf.mBody2);
			}

			const SolverVelHeader &hdr = hdr_all[hdr_idx];
			const SolverPosHeader &pos_hdr = pos_hdr_all[hdr_idx];
			const SolverPosPoint *pp = pp_all + pos_hdr.mFirstPosPoint;
			if (fast_pos)
			{
				const Vec3 ws_normal = Vec3::sLoadFloat3Unsafe(hdr.mNormal);
				if (stage8_pos)
				{
					const float iso1 = (use_sb && hdr.mBodyIdx1 != Body::cInactiveIndex) ? (sb_all[hdr.mBodyIdx1].mIsoInvI * pos_hdr.mInvInertiaScale1) : 0.0f;
					const float iso2 = (use_sb && hdr.mBodyIdx2 != Body::cInactiveIndex) ? (sb_all[hdr.mBodyIdx2].mIsoInvI * pos_hdr.mInvInertiaScale2) : 0.0f;
					switch (hdr.mMotionPairType)
					{
					case 0:
						any_impulse_applied |= sSolvePositionFastPoints<true, true, true>(*pos_hdr.mBody1, *pos_hdr.mBody2, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, iso1, iso2, ws_normal, hdr.mNumPoints, &pp[0].mLocalPos1, &pp[0].mLocalPos2, sizeof(SolverPosPoint), pen_slop, max_pen, baumgarte);
						break;
					case 1:
					case 3:
						any_impulse_applied |= sSolvePositionFastPoints<true, false, true>(*pos_hdr.mBody1, *pos_hdr.mBody2, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, iso1, 0.0f, ws_normal, hdr.mNumPoints, &pp[0].mLocalPos1, &pp[0].mLocalPos2, sizeof(SolverPosPoint), pen_slop, max_pen, baumgarte_static);
						break;
					default:
						any_impulse_applied |= sSolvePositionFastPoints<false, true, true>(*pos_hdr.mBody1, *pos_hdr.mBody2, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, 0.0f, iso2, ws_normal, hdr.mNumPoints, &pp[0].mLocalPos1, &pp[0].mLocalPos2, sizeof(SolverPosPoint), pen_slop, max_pen, baumgarte_static);
						break;
					}
				}
				else
				{
					switch (hdr.mMotionPairType)
					{
					case 0:
						any_impulse_applied |= sSolvePositionFastPoints<true, true, false>(*pos_hdr.mBody1, *pos_hdr.mBody2, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, 0.0f, 0.0f, ws_normal, hdr.mNumPoints, &pp[0].mLocalPos1, &pp[0].mLocalPos2, sizeof(SolverPosPoint), pen_slop, max_pen, baumgarte);
						break;
					case 1:
					case 3:
						any_impulse_applied |= sSolvePositionFastPoints<true, false, false>(*pos_hdr.mBody1, *pos_hdr.mBody2, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, 0.0f, 0.0f, ws_normal, hdr.mNumPoints, &pp[0].mLocalPos1, &pp[0].mLocalPos2, sizeof(SolverPosPoint), pen_slop, max_pen, baumgarte_static);
						break;
					default:
						any_impulse_applied |= sSolvePositionFastPoints<false, true, false>(*pos_hdr.mBody1, *pos_hdr.mBody2, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, 0.0f, 0.0f, ws_normal, hdr.mNumPoints, &pp[0].mLocalPos1, &pp[0].mLocalPos2, sizeof(SolverPosPoint), pen_slop, max_pen, baumgarte_static);
						break;
					}
				}
			}
			else
			{
				Body &body1 = *pos_hdr.mBody1;
				Body &body2 = *pos_hdr.mBody2;
				const RMat44 transform1 = body1.GetCenterOfMassTransform();
				const RMat44 transform2 = body2.GetCenterOfMassTransform();
				const Vec3 ws_normal = Vec3::sLoadFloat3Unsafe(hdr.mNormal);
				for (uint32 i = 0; i < hdr.mNumPoints; ++i)
				{
					const RVec3 p1 = transform1 * Vec3::sLoadFloat3Unsafe(pp[i].mLocalPos1);
					const RVec3 p2 = transform2 * Vec3::sLoadFloat3Unsafe(pp[i].mLocalPos2);
					const float separation = max(Vec3(p2 - p1).Dot(ws_normal) + pen_slop, -max_pen);
					if (separation < 0.0f)
					{
						WorldContactPoint tmp_wcp;
						tmp_wcp.CalculateNonPenetrationConstraintProperties(body1, hdr.mInvMass1, pos_hdr.mInvInertiaScale1, body2, hdr.mInvMass2, pos_hdr.mInvInertiaScale2, p1, p2, ws_normal);
						if (tmp_wcp.mNonPenetrationConstraint.SolvePositionConstraintWithMassOverride(body1, hdr.mInvMass1, body2, hdr.mInvMass2, ws_normal, separation, baumgarte))
							any_impulse_applied = true;
					}
				}
			}
		}
		return any_impulse_applied;
	}

	for (const uint32 *constraint_idx = inConstraintIdxBegin; constraint_idx < inConstraintIdxEnd; ++constraint_idx)
	{
		if (do_prefetch)
		{
			if (constraint_idx + 2 < inConstraintIdxEnd)
			{
				const char *pf_c = reinterpret_cast<const char *>(GetConstraintHeaderPtr(constraint_idx[2]));
				PlayForgePrefetch(pf_c);
				PlayForgePrefetch(pf_c + 64);
				PlayForgePrefetch(pf_c + 128);
			}
			if (constraint_idx + 1 < inConstraintIdxEnd)
			{
				const Body *nb1, *nb2;
				GetAffectedBodies(constraint_idx[1], nb1, nb2);
				PlayForgePrefetch(nb1);
				PlayForgePrefetch(nb2);
			}
		}

#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
		if (IsCompactConstraint(*constraint_idx))
			MaterializeCompactIsoToFull(*constraint_idx);
#endif
		ContactConstraint &constraint = GetFullConstraint(*constraint_idx);
		if ((constraint.mQuietStaticMask & 0x80u) != 0u)
			sMaterializeDeferredIsoInvI(constraint);

		// Fetch bodies
		Body &body1 = *constraint.mBody1;
		Body &body2 = *constraint.mBody2;

		Vec3 ws_normal = constraint.GetWorldSpaceNormal();

		if (fast_pos)
		{
			Float3 lp1[MaxContactPoints], lp2[MaxContactPoints];
			const uint32 np = uint32(constraint.mContactPoints.size());
			for (uint32 i = 0; i < np; ++i)
			{
				lp1[i] = constraint.mContactPoints[i].mContactPoint->mPosition1;
				lp2[i] = constraint.mContactPoints[i].mContactPoint->mPosition2;
			}
			const bool dyn1 = constraint.GetEffectiveMotionType1() == EMotionType::Dynamic;
			const bool dyn2 = constraint.GetEffectiveMotionType2() == EMotionType::Dynamic;
			if (stage8_pos)
			{
				if (dyn1)
				{
					const uint32 b1i = body1.GetIndexInActiveBodiesInternal();
					const float iso1 = (use_sb && b1i != Body::cInactiveIndex) ? (sb_all[b1i].mIsoInvI * constraint.mInvInertiaScale1) : 0.0f;
					if (dyn2)
					{
						const uint32 b2i = body2.GetIndexInActiveBodiesInternal();
						const float iso2 = (use_sb && b2i != Body::cInactiveIndex) ? (sb_all[b2i].mIsoInvI * constraint.mInvInertiaScale2) : 0.0f;
						any_impulse_applied |= sSolvePositionFastPoints<true, true, true>(body1, body2, constraint.mInvMass1, constraint.mInvInertiaScale1, constraint.mInvMass2, constraint.mInvInertiaScale2, iso1, iso2, ws_normal, np, lp1, lp2, sizeof(Float3), pen_slop, max_pen, baumgarte);
					}
					else
					{
						any_impulse_applied |= sSolvePositionFastPoints<true, false, true>(body1, body2, constraint.mInvMass1, constraint.mInvInertiaScale1, constraint.mInvMass2, constraint.mInvInertiaScale2, iso1, 0.0f, ws_normal, np, lp1, lp2, sizeof(Float3), pen_slop, max_pen, baumgarte_static);
					}
				}
				else if (dyn2)
				{
					const uint32 b2i = body2.GetIndexInActiveBodiesInternal();
					const float iso2 = (use_sb && b2i != Body::cInactiveIndex) ? (sb_all[b2i].mIsoInvI * constraint.mInvInertiaScale2) : 0.0f;
					any_impulse_applied |= sSolvePositionFastPoints<false, true, true>(body1, body2, constraint.mInvMass1, constraint.mInvInertiaScale1, constraint.mInvMass2, constraint.mInvInertiaScale2, 0.0f, iso2, ws_normal, np, lp1, lp2, sizeof(Float3), pen_slop, max_pen, baumgarte_static);
				}
			}
			else if (dyn1)
			{
				if (dyn2)
					any_impulse_applied |= sSolvePositionFastPoints<true, true, false>(body1, body2, constraint.mInvMass1, constraint.mInvInertiaScale1, constraint.mInvMass2, constraint.mInvInertiaScale2, 0.0f, 0.0f, ws_normal, np, lp1, lp2, sizeof(Float3), pen_slop, max_pen, baumgarte);
				else
					any_impulse_applied |= sSolvePositionFastPoints<true, false, false>(body1, body2, constraint.mInvMass1, constraint.mInvInertiaScale1, constraint.mInvMass2, constraint.mInvInertiaScale2, 0.0f, 0.0f, ws_normal, np, lp1, lp2, sizeof(Float3), pen_slop, max_pen, baumgarte_static);
			}
			else if (dyn2)
			{
				any_impulse_applied |= sSolvePositionFastPoints<false, true, false>(body1, body2, constraint.mInvMass1, constraint.mInvInertiaScale1, constraint.mInvMass2, constraint.mInvInertiaScale2, 0.0f, 0.0f, ws_normal, np, lp1, lp2, sizeof(Float3), pen_slop, max_pen, baumgarte_static);
			}
			continue;
		}

		// Get transforms
		RMat44 transform1 = body1.GetCenterOfMassTransform();
		RMat44 transform2 = body2.GetCenterOfMassTransform();

		for (WorldContactPoint &wcp : constraint.mContactPoints)
		{
			// Calculate new contact point positions in world space (the bodies may have moved)
			RVec3 p1 = transform1 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition1);
			RVec3 p2 = transform2 * Vec3::sLoadFloat3Unsafe(wcp.mContactPoint->mPosition2);

			// Calculate separation along the normal (negative if interpenetrating)
			// Allow a little penetration by default (PhysicsSettings::mPenetrationSlop) to avoid jittering between contact/no-contact which wipes out the contact cache and warm start impulses
			// Clamp penetration to a max PhysicsSettings::mMaxPenetrationDistance so that we don't apply a huge impulse if we're penetrating a lot
			float separation = max(Vec3(p2 - p1).Dot(ws_normal) + pen_slop, -max_pen);

			// Only enforce constraint when separation < 0 (otherwise we're apart)
			if (separation < 0.0f)
			{
				// Update constraint properties (bodies may have moved)
				wcp.CalculateNonPenetrationConstraintProperties(body1, constraint.mInvMass1, constraint.mInvInertiaScale1, body2, constraint.mInvMass2, constraint.mInvInertiaScale2, p1, p2, ws_normal);

				// Solve position errors
				if (wcp.mNonPenetrationConstraint.SolvePositionConstraintWithMassOverride(body1, constraint.mInvMass1, body2, constraint.mInvMass2, ws_normal, separation, baumgarte))
					any_impulse_applied = true;
			}
		}
	}

	return any_impulse_applied;
}

void ContactConstraintManager::RecycleConstraintBuffer()
{
	mPrevStepHasMeshContact = mHasMeshContact.exchange(false, memory_order_relaxed);
	mPrevStepConstraints = max(mPrevStepConstraints, min<uint32>(mNumConstraints.load(memory_order_relaxed), mStepMaxConstraints));
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	mPrevStepFullConstraints = max(mPrevStepFullConstraints, mNumFullConstraints.load(memory_order_relaxed));
	mNumFullConstraints.store(0u, memory_order_relaxed);
#endif
	// Capture solver buffer usage watermarks before resetting counts & capacities
	RecordPrevSolverBufferUsage();

	// Reset constraint array
	mNumConstraints = 0;
	mTotalContactPoints = 0;
	mSolverHeaderCount = 0;
	mSolverPointCount = 0;
	mSolverIsoPointCount = 0;
	mSolverPosPointCount = 0;
	mSolverHeaderCap = 0;
	mSolverPointCap = 0;
	mSolverIsoPointCap = 0;
	mSolverPosPointCap = 0;
	mSolverBodyCount = 0;
	mUseSolverBodies = false;
	mGravityPrepArmed = false;
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	mSimdDescCount = 0;
	mSimdIsoBatchCount = 0;
	mSimdIsoPointCount = 0;
	mSimdGenBatchCount = 0;
	mSimdGenPointCount = 0;
	mSimdRemCount = 0;
	mSimdDescCap = 0;
	mSimdIsoBatchCap = 0;
	mSimdIsoPointCap = 0;
	mSimdGenBatchCap = 0;
	mSimdGenPointCap = 0;
	mSimdRemCap = 0;
#endif
}

void ContactConstraintManager::FinishConstraintBuffer()
{
	mPrevStepHasMeshContact = mHasMeshContact.exchange(false, memory_order_relaxed);
	mPrevStepConstraints = min<uint32>(mNumConstraints.load(memory_order_relaxed), mStepMaxConstraints);
	mSupportNormalPrev.swap(mSupportNormalCurr);
	// Free constraints buffer (strict LIFO order matching PrepareConstraintBuffer)
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	mPrevStepFullConstraints = mNumFullConstraints.load(memory_order_relaxed);
	mNumFullConstraints.store(0u, memory_order_relaxed);
	FreeFullOverflowChunks();
	mPrevStepInlineIsoGeoms = mNumInlineIsoGeoms.load(memory_order_relaxed);
	mNumInlineIsoGeoms.store(0u, memory_order_relaxed);
	FreeInlineOverflowChunks();
	mUpdateContext->mTempAllocator->Free(mFullSlot, mStepMaxConstraints * sizeof(uint32));
	mFullSlot = nullptr;
	mUpdateContext->mTempAllocator->Free(mInlineIsoGeoms, mInlineIsoGeomsCap * sizeof(CompactIsoGeomPayload));
	mInlineIsoGeoms = nullptr;
	mInlineIsoGeomsCap = 0;
	mUpdateContext->mTempAllocator->Free(mCompactIso, mStepMaxConstraints * sizeof(CompactIsoContact));
	mCompactIso = nullptr;
	mUpdateContext->mTempAllocator->Free(mConstraints, mFullConstraintsCap * sizeof(ContactConstraint));
	mConstraints = nullptr;
	mFullConstraintsCap = 0;
#else
	mUpdateContext->mTempAllocator->Free(mConstraints, mStepMaxConstraints * sizeof(ContactConstraint));
	mConstraints = nullptr;
#endif
	// Capture solver buffer usage watermarks before resetting counts & capacities
	RecordPrevSolverBufferUsage();

	mStepMaxConstraints = 0;
	mNumConstraints = 0;
	mTotalContactPoints = 0;
	mSolverHeaderCount = 0;
	mSolverPointCount = 0;
	mSolverIsoPointCount = 0;
	mSolverPosPointCount = 0;
	mSolverHeaderCap = 0;
	mSolverPointCap = 0;
	mSolverIsoPointCap = 0;
	mSolverPosPointCap = 0;
	mSolverBodyCount = 0;
	mUseSolverBodies = false;
	mGravityPrepArmed = false;
#if defined(PLAYFORGE_SIMD_CONTACT_SOLVER)
	mSimdDescCount = 0;
	mSimdIsoBatchCount = 0;
	mSimdIsoPointCount = 0;
	mSimdGenBatchCount = 0;
	mSimdGenPointCount = 0;
	mSimdRemCount = 0;
	mSimdDescCap = 0;
	mSimdIsoBatchCap = 0;
	mSimdIsoPointCap = 0;
	mSimdGenBatchCap = 0;
	mSimdGenPointCap = 0;
	mSimdRemCap = 0;
#endif

	// Reset update context
	mUpdateContext = nullptr;
}

void ContactConstraintManager::SaveState(StateRecorder &inStream, const StateRecorderFilter *inFilter) const
{
	const int read_idx = mInPlaceCacheActive ? mCacheWriteIdx : (mCacheWriteIdx ^ 1);
	if (read_idx == 1 && !mCache1Initialized)
		return;
	mCache[read_idx].SaveState(inStream, inFilter);
}

bool ContactConstraintManager::RestoreState(StateRecorder &inStream, const StateRecorderFilter *inFilter)
{
	EnsureCache1Initialized();
	mInPlaceCacheActive = false;
#if defined(PLAYFORGE_COMPACT_ISO_SOLVER)
	InvalidateCachedIsoGeoms();
#endif
	InvalidatePersistentContacts();
	bool success = mCache[mCacheWriteIdx].RestoreState(mCache[mCacheWriteIdx ^ 1], inStream, inFilter);

	// If this is the last part, the cache is finalized
	if (inStream.IsLastPart())
	{
		mCacheWriteIdx ^= 1;
		mCache[mCacheWriteIdx].Clear();
	}

	return success;
}

JPH_NAMESPACE_END
