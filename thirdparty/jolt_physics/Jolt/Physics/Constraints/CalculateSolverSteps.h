// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2023 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#pragma once

#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>

JPH_NAMESPACE_BEGIN

/// @cond INTERNAL
/// Internal class used to calculate the total number of velocity and position steps
class CalculateSolverSteps
{
public:
	/// Constructor
	JPH_INLINE explicit			CalculateSolverSteps(const PhysicsSettings &inSettings) : mSettings(inSettings) { }

	/// Combine the number of velocity and position steps for this body/constraint with the current values
	template <class Type>
	JPH_INLINE void				operator () (const Type *inObject)
	{
		uint num_velocity_steps = inObject->GetNumVelocityStepsOverride();
		mNumVelocitySteps = max(mNumVelocitySteps, num_velocity_steps);
		mApplyDefaultVelocity |= num_velocity_steps == 0;

		uint num_position_steps = inObject->GetNumPositionStepsOverride();
		mNumPositionSteps = max(mNumPositionSteps, num_position_steps);
		mApplyDefaultPosition |= num_position_steps == 0;
	}

	/// PlayForge v7-19: Merge pre-reduced slice overrides from parallel island prep
	JPH_INLINE void				MergeRaw(uint inVelOvr, uint inPosOvr, bool inApplyDefVel, bool inApplyDefPos)
	{
		mNumVelocitySteps = max(mNumVelocitySteps, inVelOvr);
		mApplyDefaultVelocity |= inApplyDefVel;
		mNumPositionSteps = max(mNumPositionSteps, inPosOvr);
		mApplyDefaultPosition |= inApplyDefPos;
	}

	/// Must be called after all bodies/constraints have been processed
	JPH_INLINE void				Finalize(bool inPureContact = false, bool inAllowBaumgarteSkipPos = true)
	{
		const int stage10_flags = inPureContact ? g_playforge_stage10_flags.load(std::memory_order_relaxed) : 0;
		// If we have a default velocity/position step count, take the max of the default and the overrides
		if (mApplyDefaultVelocity)
		{
			uint default_vel = mSettings.mNumVelocitySteps;
			// Opt-in Stage 10B-4iter parity experiment (bit 6 = 64, default OFF; 10-iter + Stage 8A-3 early-out is faster & tighter on stacks)
			if ((stage10_flags & 64) != 0 && default_vel > 4u)
				default_vel = 4u;
			mNumVelocitySteps = max(mNumVelocitySteps, default_vel);
		}
		if (mApplyDefaultPosition)
		{
			// Stage 10B-1: Pure-contact non-mesh islands rely on velocity-level Baumgarte stabilization instead of separate NGS position passes
			uint default_pos = ((stage10_flags & 4) != 0 && inAllowBaumgarteSkipPos) ? 0u : mSettings.mNumPositionSteps;
			mNumPositionSteps = max(mNumPositionSteps, default_pos);
		}
	}

	/// Get the results of the calculation
	JPH_INLINE uint				GetNumPositionSteps() const					{ return mNumPositionSteps; }
	JPH_INLINE uint				GetNumVelocitySteps() const					{ return mNumVelocitySteps; }

private:
	const PhysicsSettings &		mSettings;

	uint						mNumVelocitySteps = 0;
	uint						mNumPositionSteps = 0;

	bool						mApplyDefaultVelocity = false;
	bool						mApplyDefaultPosition = false;
};
/// @endcond

/// @cond INTERNAL
/// Dummy class to replace the steps calculator when we don't need the result
class DummyCalculateSolverSteps
{
public:
	template <class Type>
	JPH_INLINE void				operator () (const Type *) const
	{
		/* Nothing to do */
	}
};
/// @endcond

JPH_NAMESPACE_END
