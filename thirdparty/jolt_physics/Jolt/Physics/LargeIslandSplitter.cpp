// SPDX-FileCopyrightText: 2023 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/LargeIslandSplitter.h>
#include <Jolt/Physics/IslandBuilder.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/Constraints/CalculateSolverSteps.h>
#include <Jolt/Physics/Constraints/Constraint.h>
#include <Jolt/Physics/Constraints/ConstraintManager.h>
#include <Jolt/Physics/Constraints/ContactConstraintManager.h>
#include <Jolt/Physics/Body/BodyManager.h>
#include <Jolt/Core/Profiler.h>
#include <Jolt/Core/QuickSort.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <cstring>
#include <thread>
#if defined(_MSC_VER) && defined(_M_X64)
#include <intrin.h>
#endif

//#define JPH_LARGE_ISLAND_SPLITTER_DEBUG

JPH_NAMESPACE_BEGIN

namespace
{
inline uint PlayForgeCountTrailingZeros32(uint32 inValue)
{
#if defined(_MSC_VER) && defined(_M_X64)
	unsigned long idx;
	_BitScanForward(&idx, inValue);
	return uint(idx);
#elif defined(__GNUC__) || defined(__clang__)
	return uint(__builtin_ctz(inValue));
#else
	return CountTrailingZeros(inValue);
#endif
}

inline uint PlayForgeCountTrailingZeros64(uint64 inValue)
{
#if defined(_MSC_VER) && defined(_M_X64)
	unsigned long idx;
	_BitScanForward64(&idx, inValue);
	return uint(idx);
#elif defined(__GNUC__) || defined(__clang__)
	return uint(__builtin_ctzll(inValue));
#else
	const uint32 lo = uint32(inValue);
	if (lo != 0)
		return CountTrailingZeros(lo);
	return 32 + CountTrailingZeros(uint32(inValue >> 32));
#endif
}
}

LargeIslandSplitter::EStatus LargeIslandSplitter::Splits::FetchNextBatch(uint32 &outConstraintsBegin, uint32 &outConstraintsEnd, uint32 &outContactsBegin, uint32 &outContactsEnd, bool &outFirstIteration, bool *outIsParallelSplit, uint32 *outSolveStamp)
{
	{
		// First check if we can get a new batch (doing a read to avoid hammering an atomic with an atomic subtract)
		// Note this also avoids overflowing the status counter if we're done but there's still one thread processing items
		uint64 status = mStatus.load(memory_order_acquire);

		// Check for special value that indicates that the splits are still being built
		// (note we do not check for this condition again below as we reset all splits before kicking off jobs that fetch batches of work)
		if (status == StatusItemMask)
			return EStatus::WaitingForBatch;

		// Next check if all items have been processed. Note that we do this after checking if the job can be started
		// as mNumIterations is not initialized until the split is started.
		if (sGetIteration(status) >= mNumIterations)
			return EStatus::AllBatchesDone;

		uint batch_idx = sGetItem(status);
		uint split_index = sGetSplit(status);
		if (split_index == cNonParallelSplitIdx)
		{
			// Non parallel split needs to be taken as a single batch, only the thread that takes batch 0 will do it
			if (batch_idx != 0)
				return EStatus::WaitingForBatch;
		}
		else
		{
			// Parallel split is split into adaptive batches indexed by batch_idx
			JPH_ASSERT(split_index < mNumSplits);
			const Split &split = mSplits[split_index];
			if (uint64(batch_idx) * uint64(split.mBatchSize) >= split.GetNumItems())
				return EStatus::WaitingForBatch;
		}
	}

	// Then try to actually get the batch (Stage 9A-2: atomic +1 batch_idx is race-free across varying per-split mBatchSize)
	uint64 status = mStatus.fetch_add(1u, memory_order_acquire);
	int iteration = sGetIteration(status);
	if (iteration >= mNumIterations)
		return EStatus::AllBatchesDone;

	uint split_index = sGetSplit(status);
	JPH_ASSERT(split_index < mNumSplits || split_index == cNonParallelSplitIdx);
	const Split &split = mSplits[split_index];
	uint batch_idx = sGetItem(status);
	if (split_index == cNonParallelSplitIdx)
	{
		if (batch_idx == 0)
		{
			// Non-parallel split always goes as a single batch
			outConstraintsBegin = split.mConstraintBufferBegin;
			outConstraintsEnd = split.mConstraintBufferEnd;
			outContactsBegin = split.mContactBufferBegin;
			outContactsEnd = split.mContactBufferEnd;
			outFirstIteration = iteration == 0;
			if (outIsParallelSplit != nullptr)
				*outIsParallelSplit = false;
			if (outSolveStamp != nullptr)
				*outSolveStamp = (iteration >= 1) ? ((uint32(iteration) << 6) | 63u) : 0u;
			return EStatus::BatchRetrieved;
		}
		else
		{
			// Otherwise we're done with this split
			return EStatus::WaitingForBatch;
		}
	}

	// Parallel split is split into batches
	uint num_constraints = split.GetNumConstraints();
	uint num_contacts = split.GetNumContacts();
	uint num_items = num_constraints + num_contacts;
	uint64 item_begin64 = uint64(batch_idx) * uint64(split.mBatchSize);
	if (item_begin64 >= num_items)
		return EStatus::WaitingForBatch;

	uint item_begin = uint(item_begin64);
	uint item_end = min(item_begin + split.mBatchSize, num_items);
	if (item_end >= num_constraints)
	{
		if (item_begin < num_constraints)
		{
			// Partially from constraints and partially from contacts
			outConstraintsBegin = split.mConstraintBufferBegin + item_begin;
			outConstraintsEnd = split.mConstraintBufferEnd;
		}
		else
		{
			// Only contacts
			outConstraintsBegin = 0;
			outConstraintsEnd = 0;
		}

		outContactsBegin = split.mContactBufferBegin + (max(item_begin, num_constraints) - num_constraints);
		outContactsEnd = split.mContactBufferBegin + (item_end - num_constraints);
	}
	else
	{
		// Only constraints
		outConstraintsBegin = split.mConstraintBufferBegin + item_begin;
		outConstraintsEnd = split.mConstraintBufferBegin + item_end;

		outContactsBegin = 0;
		outContactsEnd = 0;
	}

	outFirstIteration = iteration == 0;
	if (outIsParallelSplit != nullptr)
		*outIsParallelSplit = true;
	if (outSolveStamp != nullptr)
		*outSolveStamp = (iteration >= 1) ? ((uint32(iteration) << 6) | uint32(split_index)) : 0u;
	return EStatus::BatchRetrieved;
}

void LargeIslandSplitter::Splits::MarkBatchProcessed(uint inNumProcessed, bool &outLastIteration, bool &outFinalBatch)
{
	// We fetched this batch, nobody should change the split and or iteration until we mark the last batch as processed so we can safely get the current status
	uint64 status = mStatus.load(memory_order_relaxed);
	uint split_index = sGetSplit(status);
	JPH_ASSERT(split_index < mNumSplits || split_index == cNonParallelSplitIdx);
	const Split &split = mSplits[split_index];
	uint num_items_in_split = split.GetNumItems();

	// Determine if this is the last iteration before possibly incrementing it
	int iteration = sGetIteration(status);
	outLastIteration = iteration == mNumIterations - 1;

	// Add the number of items we processed to the total number of items processed
	// Note: This needs to happen after we read the status as other threads may update the status after we mark items as processed
	JPH_ASSERT(inNumProcessed > 0); // Logic will break if we mark a block of 0 items as processed
	uint total_items_processed = mItemsProcessed.fetch_add(inNumProcessed, memory_order_acq_rel) + inNumProcessed;

	// Check if we're at the end of the split
	if (total_items_processed >= num_items_in_split)
	{
		JPH_ASSERT(total_items_processed == num_items_in_split); // Should not overflow, that means we're retiring more items than we should process

		// Set items processed back to 0 for the next split/iteration
		mItemsProcessed.store(0, memory_order_release);

		// Determine next split
		const int prev_iteration = iteration;
		do
		{
			if (split_index == cNonParallelSplitIdx)
			{
				// At start of next iteration
				split_index = 0;
				++iteration;
			}
			else
			{
				// At start of next split
				++split_index;
			}

			// If we're beyond the end of splits, go to the non-parallel split
			if (split_index >= mNumSplits)
				split_index = cNonParallelSplitIdx;
		}
		while (iteration < mNumIterations
			&& mSplits[split_index].GetNumItems() == 0); // We don't support processing empty splits, skip to the next split in this case

		// Stage 8A-3 / 9C-1: Early-out on converged velocity or position iterations
		if (iteration != prev_iteration)
		{
			if (mIsVelocityPhase && prev_iteration == 0 && mIslandIndex == 0 && g_playforge_jolt_profile.load(std::memory_order_relaxed))
				g_playforge_last_step_profile.t_warm0_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();

			const bool had_impulse = mIterationAppliedImpulse.exchange(false, memory_order_relaxed);
			if (mIsVelocityPhase && prev_iteration >= 1 && !had_impulse && iteration < mNumIterations - 1
				&& (g_playforge_stage8_flags.load(std::memory_order_relaxed) & 4) != 0)
			{
				iteration = mNumIterations - 1;
				split_index = mNumSplits > 0 ? 0 : cNonParallelSplitIdx;
				while (split_index < mNumSplits && mSplits[split_index].GetNumItems() == 0)
					++split_index;
				if (split_index >= mNumSplits)
					split_index = cNonParallelSplitIdx;
			}
			else if (!mIsVelocityPhase && !had_impulse && iteration < mNumIterations
				&& (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 64) != 0)
			{
				iteration = mNumIterations;
			}
		}

		mStatus.store((uint64(iteration) << StatusIterationShift) | (uint64(split_index) << StatusSplitShift), memory_order_release);
	}

	// Track if this is the final batch
	outFinalBatch = iteration >= mNumIterations;
}

LargeIslandSplitter::~LargeIslandSplitter()
{
	JPH_ASSERT(mSplitMasks == nullptr);
	JPH_ASSERT(mContactAndConstraintsSplitIdx == nullptr);
	JPH_ASSERT(mContactAndConstraintIndices == nullptr);
	JPH_ASSERT(mSplitIslands == nullptr);
}

void LargeIslandSplitter::Prepare(const IslandBuilder &inIslandBuilder, uint32 inNumActiveBodies, TempAllocator *inTempAllocator, uint inMaxConcurrency)
{
	JPH_PROFILE_FUNCTION();

	mMaxConcurrency = max(1u, inMaxConcurrency);
	mCoopPrepArmed = false;

	// PlayForge v7-29: Multi-island L1-local AVX2 bypass.
	// When >= 4 independent large islands exist (e.g. #33 5x H=30, #34 10x H=30, #29, #38, #39, #77),
	// keep medium islands (size < cMultiIslandL1MaxSize) unsplit so each core solves whole islands
	// 100% L1-hot with local greedy-colored 8-wide AVX2 and zero cross-core barriers.
	const uint32 num_islands = inIslandBuilder.GetNumIslands();
	constexpr uint min_sibling_islands = 4u;
	uint num_ge_base = 0;
	if (mMaxConcurrency > 1u && num_islands >= min_sibling_islands)
	{
		for (uint32 island = 0; island < num_islands; ++island)
		{
			uint32 *contacts_start, *contacts_end;
			inIslandBuilder.GetContactsInIsland(island, contacts_start, contacts_end);
			uint32 *constraints_start, *constraints_end;
			inIslandBuilder.GetConstraintsInIsland(island, constraints_start, constraints_end);
			if (uint(contacts_end - contacts_start) + uint(constraints_end - constraints_start) >= cLargeIslandTreshold)
				++num_ge_base;
			else
				break;
		}
	}
	mEffectiveSplitThreshold = (mMaxConcurrency > 1u && num_ge_base >= min_sibling_islands)
		? cMultiIslandL1MaxSize
		: cLargeIslandTreshold;

	// Count the total number of constraints and contacts that we will be putting in splits
	mContactAndConstraintsSize = 0;
	for (uint32 island = 0; island < num_islands; ++island)
	{
		// Get the contacts in this island
		uint32 *contacts_start, *contacts_end;
		inIslandBuilder.GetContactsInIsland(island, contacts_start, contacts_end);
		uint num_contacts_in_island = uint(contacts_end - contacts_start);

		// Get the constraints in this island
		uint32 *constraints_start, *constraints_end;
		inIslandBuilder.GetConstraintsInIsland(island, constraints_start, constraints_end);
		uint num_constraints_in_island = uint(constraints_end - constraints_start);

		uint island_size = num_contacts_in_island + num_constraints_in_island;
		if (island_size >= mEffectiveSplitThreshold)
		{
			mNumSplitIslands++;
			mContactAndConstraintsSize += island_size;
		}
		else
			break; // If this island doesn't have enough constraints, the next islands won't either since they're sorted from big to small
	}

	if (mContactAndConstraintsSize > 0)
	{
		mNumActiveBodies = inNumActiveBodies;

		// Allocate split mask buffer
		mSplitMasks = (SplitMask *)inTempAllocator->Allocate(mNumActiveBodies * sizeof(SplitMask));

		// Allocate contact and constraint buffer
		uint contact_and_constraint_indices_size = mContactAndConstraintsSize * sizeof(uint32);
		mContactAndConstraintsSplitIdx = (uint32 *)inTempAllocator->Allocate(contact_and_constraint_indices_size);
		mContactAndConstraintIndices = (uint32 *)inTempAllocator->Allocate(contact_and_constraint_indices_size);

		// Allocate island split buffer
		mSplitIslands = (Splits *)inTempAllocator->Allocate(mNumSplitIslands * sizeof(Splits));

		// Prevent any of the splits from being picked up as work
		for (uint i = 0; i < mNumSplitIslands; ++i)
			mSplitIslands[i].ResetStatus();
	}
}

uint LargeIslandSplitter::AssignSplit(const Body *inBody1, const Body *inBody2)
{
	uint32 idx1 = inBody1 != nullptr ? inBody1->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
	uint32 idx2 = inBody2 != nullptr ? inBody2->GetIndexInActiveBodiesInternal() : Body::cInactiveIndex;
	const uint max_parallel_splits = (g_playforge_stage4_flags.load(std::memory_order_relaxed) & 2) != 0 ? cNonParallelSplitIdx : 31U;

	// Test if either index is negative
	if (inBody1 == nullptr || idx1 == Body::cInactiveIndex || !inBody1->IsDynamic())
	{
		// Body 1 is not active or a kinematic body, so we only need to set 1 body
		JPH_ASSERT(inBody2 != nullptr && idx2 < mNumActiveBodies);
		SplitMask &mask = mSplitMasks[idx2];
		uint split = PlayForgeCountTrailingZeros64(~uint64(mask));
		if (split >= max_parallel_splits)
			split = cNonParallelSplitIdx;
		mask |= SplitMask(1ULL << split);
		return split;
	}
	else if (inBody2 == nullptr || idx2 == Body::cInactiveIndex || !inBody2->IsDynamic())
	{
		// Body 2 is not active or a kinematic body, so we only need to set 1 body
		JPH_ASSERT(idx1 < mNumActiveBodies);
		SplitMask &mask = mSplitMasks[idx1];
		uint split = PlayForgeCountTrailingZeros64(~uint64(mask));
		if (split >= max_parallel_splits)
			split = cNonParallelSplitIdx;
		mask |= SplitMask(1ULL << split);
		return split;
	}
	else
	{
		// If both bodies are active, we need to set 2 bodies
		JPH_ASSERT(idx1 < mNumActiveBodies);
		JPH_ASSERT(idx2 < mNumActiveBodies);
		SplitMask &mask1 = mSplitMasks[idx1];
		SplitMask &mask2 = mSplitMasks[idx2];
		uint split = PlayForgeCountTrailingZeros64((~uint64(mask1)) & (~uint64(mask2)));
		if (split >= max_parallel_splits)
			split = cNonParallelSplitIdx;
		SplitMask mask = SplitMask(1ULL << split);
		mask1 |= mask;
		mask2 |= mask;
		return split;
	}
}

uint LargeIslandSplitter::AssignToNonParallelSplit(const Body *inBody)
{
	uint32 idx = inBody->GetIndexInActiveBodiesInternal();
	if (idx != Body::cInactiveIndex)
	{
		JPH_ASSERT(idx < mNumActiveBodies);
		mSplitMasks[idx] |= SplitMask(1ULL << cNonParallelSplitIdx);
	}

	return cNonParallelSplitIdx;
}

bool LargeIslandSplitter::SplitIsland(uint32 inIslandIndex, const IslandBuilder &inIslandBuilder, const BodyManager &inBodyManager, const ContactConstraintManager &inContactManager, Constraint **inActiveConstraints, CalculateSolverSteps &ioStepsCalculator, uint *outSplitIslandIndex)
{
	JPH_PROFILE_FUNCTION();

	// Get the contacts in this island
	uint32 *contacts_start, *contacts_end;
	inIslandBuilder.GetContactsInIsland(inIslandIndex, contacts_start, contacts_end);
	uint num_contacts_in_island = uint(contacts_end - contacts_start);

	// Get the constraints in this island
	uint32 *constraints_start, *constraints_end;
	inIslandBuilder.GetConstraintsInIsland(inIslandIndex, constraints_start, constraints_end);
	uint num_constraints_in_island = uint(constraints_end - constraints_start);

	// Check if it exceeds the threshold
	uint island_size = num_contacts_in_island + num_constraints_in_island;
	if (island_size < mEffectiveSplitThreshold)
		return false;

	// Get bodies in this island
	BodyID *bodies_start, *bodies_end;
	inIslandBuilder.GetBodiesInIsland(inIslandIndex, bodies_start, bodies_end);

	// Reset the split mask for all bodies in this island
	Body const * const *bodies = inBodyManager.GetBodies().data();
	for (const BodyID *b = bodies_start; b < bodies_end; ++b)
		mSplitMasks[bodies[b->GetIndex()]->GetIndexInActiveBodiesInternal()] = 0;

	// Count the number of contacts and constraints per split
	uint num_contacts_in_split[cNumSplits] = { };
	uint num_constraints_in_split[cNumSplits] = { };

	// Get space to store split indices
	uint offset = mContactAndConstraintsNextFree.fetch_add(island_size, memory_order_relaxed);
	uint32 *contact_split_idx = mContactAndConstraintsSplitIdx + offset;
	uint32 *constraint_split_idx = contact_split_idx + num_contacts_in_island;

	// Assign the contacts to a split
	uint32 *cur_contact_split_idx = contact_split_idx;
	for (const uint32 *c = contacts_start; c < contacts_end; ++c)
	{
		const Body *body1, *body2;
		uint8 quiet_mask = 0;
		inContactManager.GetAffectedBodiesWithQuietMask(*c, body1, body2, quiet_mask);
		const Body *eff_b1 = (quiet_mask & 1u) != 0 ? nullptr : body1;
		const Body *eff_b2 = (quiet_mask & 2u) != 0 ? nullptr : body2;
		uint split = AssignSplit(eff_b1, eff_b2);
		num_contacts_in_split[split]++;
		*cur_contact_split_idx++ = split;

		if (eff_b1 != nullptr && eff_b1->IsDynamic())
			ioStepsCalculator(eff_b1->GetMotionPropertiesUnchecked());
		if (eff_b2 != nullptr && eff_b2->IsDynamic())
			ioStepsCalculator(eff_b2->GetMotionPropertiesUnchecked());
	}

	// Assign the constraints to a split
	uint32 *cur_constraint_split_idx = constraint_split_idx;
	for (const uint32 *c = constraints_start; c < constraints_end; ++c)
	{
		const Constraint *constraint = inActiveConstraints[*c];
		uint split = constraint->BuildIslandSplits(*this);
		num_constraints_in_split[split]++;
		*cur_constraint_split_idx++ = split;

		ioStepsCalculator(constraint);
	}

	const bool is_pure_contact = (num_constraints_in_island == 0);
	const bool allow_baumgarte_skip_pos = !inContactManager.HasMeshContact();
	ioStepsCalculator.Finalize(is_pure_contact, allow_baumgarte_skip_pos);

	// Start with 0 splits
	uint split_remap_table[cNumSplits];
	uint new_split_idx = mNextSplitIsland.fetch_add(1, memory_order_relaxed);
	JPH_ASSERT(new_split_idx < mNumSplitIslands);
	Splits &splits = mSplitIslands[new_split_idx];
	splits.mIslandIndex = inIslandIndex;
	splits.mNumSplits = 0;
	splits.mNumIterations = ioStepsCalculator.GetNumVelocitySteps() + 1; // Iteration 0 is used for warm starting
	splits.mNumVelocitySteps = ioStepsCalculator.GetNumVelocitySteps();
	const bool stage10_skip_pos = is_pure_contact && allow_baumgarte_skip_pos && ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0);
	splits.mNumPositionSteps = stage10_skip_pos ? 0u : ioStepsCalculator.GetNumPositionSteps();
	splits.mIsVelocityPhase = true;
	splits.mItemsProcessed.store(0, memory_order_release);
	splits.mIterationAppliedImpulse.store(false, memory_order_relaxed);

	// Allocate space to store the sorted constraint and contact indices per split
	const bool stage9_split = (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 2) != 0;
	const uint split_combine_treshold = stage9_split ? ((num_contacts_in_island >= 8192u) ? 256u : 16u) : cSplitCombineTreshold;
	uint32 *constraint_buffer_cur[cNumSplits], *contact_buffer_cur[cNumSplits];
	for (uint s = 0; s < cNumSplits; ++s)
	{
		// If this split doesn't contain enough constraints and contacts, we will combine it with the non parallel split
		if (num_constraints_in_split[s] + num_contacts_in_split[s] < split_combine_treshold
			&& s < cNonParallelSplitIdx) // The non-parallel split cannot merge into itself
		{
			// Remap it
			split_remap_table[s] = cNonParallelSplitIdx;

			// Add the counts to the non parallel split
			num_contacts_in_split[cNonParallelSplitIdx] += num_contacts_in_split[s];
			num_constraints_in_split[cNonParallelSplitIdx] += num_constraints_in_split[s];
		}
		else
		{
			// This split is valid, map it to the next empty slot
			uint target_split;
			if (s < cNonParallelSplitIdx)
				target_split = splits.mNumSplits++;
			else
				target_split = cNonParallelSplitIdx;
			Split &split = splits.mSplits[target_split];
			split_remap_table[s] = target_split;

			// Allocate space for contacts
			split.mContactBufferBegin = offset;
			split.mContactBufferEnd = split.mContactBufferBegin + num_contacts_in_split[s];

			// Allocate space for constraints
			split.mConstraintBufferBegin = split.mContactBufferEnd;
			split.mConstraintBufferEnd = split.mConstraintBufferBegin + num_constraints_in_split[s];

			// Stage 9A-2 / PlayForge v7-8 / v7-23: Wave-balanced per-split adaptive batch size (8-wide AVX2 aligned in [16..256])
			// Scales max_batch to 128/256 on mega-splits (>= 128*T / 256*T items) to cut atomic barrier & SIMD bucket leftover overhead 4x!
			const uint split_items = num_contacts_in_split[s] + num_constraints_in_split[s];
			if (!stage9_split || mMaxConcurrency <= 1u || target_split == cNonParallelSplitIdx)
			{
				split.mBatchSize = cBatchSize;
			}
			else
			{
				const uint max_batch = (split_items >= mMaxConcurrency * 256u) ? 256u
					: ((split_items >= mMaxConcurrency * 128u) ? 128u : cBatchSize);
				const uint waves = (split_items + max_batch * mMaxConcurrency - 1u) / (max_batch * mMaxConcurrency);
				const uint target_batches = waves * mMaxConcurrency;
				uint per_batch = (split_items + target_batches - 1u) / target_batches;
				uint aligned8 = (per_batch + 7u) & ~7u;
				if (aligned8 < 16u) aligned8 = 16u;
				if (aligned8 > max_batch) aligned8 = max_batch;
				split.mBatchSize = aligned8;
			}

			// Store start for each split
			contact_buffer_cur[target_split] = mContactAndConstraintIndices + split.mContactBufferBegin;
			constraint_buffer_cur[target_split] = mContactAndConstraintIndices + split.mConstraintBufferBegin;

			// Update offset
			offset = split.mConstraintBufferEnd;
		}
	}

	// Split the contacts
	for (uint c = 0; c < num_contacts_in_island; ++c)
	{
		uint split = split_remap_table[contact_split_idx[c]];
		*contact_buffer_cur[split]++ = contacts_start[c];
	}

	// Split the constraints
	for (uint c = 0; c < num_constraints_in_island; ++c)
	{
		uint split = split_remap_table[constraint_split_idx[c]];
		*constraint_buffer_cur[split]++ = constraints_start[c];
	}

#ifdef JPH_LARGE_ISLAND_SPLITTER_DEBUG
	// Trace the size of all splits
	uint sum = 0;
	String stats;
	for (uint s = 0; s < cNumSplits; ++s)
	{
		// If we've processed all splits, jump to the non-parallel split
		if (s >= splits.GetNumSplits())
			s = cNonParallelSplitIdx;

		const Split &split = splits.mSplits[s];
		stats += StringFormat("g:%d:%d:%d, ", s, split.GetNumContacts(), split.GetNumConstraints());
		sum += split.GetNumItems();
	}
	stats += StringFormat("sum: %d", sum);
	Trace(stats.c_str());
#endif // JPH_LARGE_ISLAND_SPLITTER_DEBUG

#ifdef JPH_ENABLE_ASSERTS
	for (uint s = 0; s < cNumSplits; ++s)
	{
		// If there are no more splits, process the non-parallel split
		if (s >= splits.mNumSplits)
			s = cNonParallelSplitIdx;

		// Check that we wrote all elements
		Split &split = splits.mSplits[s];
		JPH_ASSERT(contact_buffer_cur[s] == mContactAndConstraintIndices + split.mContactBufferEnd);
		JPH_ASSERT(constraint_buffer_cur[s] == mContactAndConstraintIndices + split.mConstraintBufferEnd);
	}

#ifdef JPH_DEBUG
	// Validate that the splits are indeed not touching the same body
	for (uint s = 0; s < splits.mNumSplits; ++s)
	{
		Array<bool> body_used(mNumActiveBodies, false);

		// Validate contacts
		uint32 split_contacts_begin, split_contacts_end;
		splits.GetContactsInSplit(s, split_contacts_begin, split_contacts_end);
		for (uint32 *c = mContactAndConstraintIndices + split_contacts_begin; c < mContactAndConstraintIndices + split_contacts_end; ++c)
		{
			const Body *body1, *body2;
			inContactManager.GetAffectedBodies(*c, body1, body2);

			uint32 idx1 = body1->GetIndexInActiveBodiesInternal();
			if (idx1 != Body::cInactiveIndex && body1->IsDynamic())
			{
				JPH_ASSERT(!body_used[idx1]);
				body_used[idx1] = true;
			}

			uint32 idx2 = body2->GetIndexInActiveBodiesInternal();
			if (idx2 != Body::cInactiveIndex && body2->IsDynamic())
			{
				JPH_ASSERT(!body_used[idx2]);
				body_used[idx2] = true;
			}
		}
	}
#endif // JPH_DEBUG
#endif // JPH_ENABLE_ASSERTS

	// Allow other threads to pick up this split island now
	if (inIslandIndex == 0 && g_playforge_jolt_profile.load(std::memory_order_relaxed))
	{
		g_playforge_last_step_profile.split0_num_splits = splits.mNumSplits;
		g_playforge_last_step_profile.split0_non_par = splits.mSplits[cNonParallelSplitIdx].GetNumItems();
		g_playforge_last_step_profile.t_split0_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
	}
	splits.StartFirstBatch();
	if (outSplitIslandIndex != nullptr)
		*outSplitIslandIndex = new_split_idx;
	return true;
}

LargeIslandSplitter::EStatus LargeIslandSplitter::FetchNextBatch(uint &outSplitIslandIndex, uint32 *&outConstraintsBegin, uint32 *&outConstraintsEnd, uint32 *&outContactsBegin, uint32 *&outContactsEnd, bool &outFirstIteration, bool *outIsParallelSplit, uint inPreferredStartSplit, uint32 *outSolveStamp)
{
	// We can't be done when all islands haven't been submitted yet
	uint num_splits_created = mNextSplitIsland.load(memory_order_acquire);
	bool all_done = num_splits_created == mNumSplitIslands;

	// Stage 8D-3: Start scanning from the thread's preferred split island (wrapping around) to preserve per-island cache locality and avoid contention on mSplitIslands[0]
	if (num_splits_created > 0)
	{
		const uint start_idx = inPreferredStartSplit < num_splits_created ? inPreferredStartSplit : (inPreferredStartSplit % num_splits_created);
		uint32 constraints_begin, constraints_end, contacts_begin, contacts_end;
		for (uint offset = 0; offset < num_splits_created; ++offset)
		{
			uint idx = start_idx + offset;
			if (idx >= num_splits_created)
				idx -= num_splits_created;
			Splits *s = mSplitIslands + idx;
			switch (s->FetchNextBatch(constraints_begin, constraints_end, contacts_begin, contacts_end, outFirstIteration, outIsParallelSplit, outSolveStamp))
			{
			case EStatus::AllBatchesDone:
				break;

			case EStatus::WaitingForBatch:
				all_done = false;
				break;

			case EStatus::BatchRetrieved:
				outSplitIslandIndex = idx;
				outConstraintsBegin = mContactAndConstraintIndices + constraints_begin;
				outConstraintsEnd = mContactAndConstraintIndices + constraints_end;
				outContactsBegin = mContactAndConstraintIndices + contacts_begin;
				outContactsEnd = mContactAndConstraintIndices + contacts_end;
				return EStatus::BatchRetrieved;
			}
		}
	}

	return all_done? EStatus::AllBatchesDone : EStatus::WaitingForBatch;
}

void LargeIslandSplitter::MarkBatchProcessed(uint inSplitIslandIndex, const uint32 *inConstraintsBegin, const uint32 *inConstraintsEnd, const uint32 *inContactsBegin, const uint32 *inContactsEnd, bool &outLastIteration, bool &outFinalBatch)
{
	uint num_items_processed = uint(inConstraintsEnd - inConstraintsBegin) + uint(inContactsEnd - inContactsBegin);

	JPH_ASSERT(inSplitIslandIndex < mNextSplitIsland.load(memory_order_relaxed));
	Splits &splits = mSplitIslands[inSplitIslandIndex];
	splits.MarkBatchProcessed(num_items_processed, outLastIteration, outFinalBatch);
}

void LargeIslandSplitter::PrepareForSolvePositions()
{
	for (Splits *s = mSplitIslands, *s_end = mSplitIslands + mNumSplitIslands; s < s_end; ++s)
	{
		// Set the number of iterations to the number of position steps
		s->mIsVelocityPhase = false;
		s->mNumIterations = s->mNumPositionSteps;
		s->mIterationAppliedImpulse.store(false, memory_order_relaxed);

		// We can start again from the first batch
		s->StartFirstBatch();
	}
}

void LargeIslandSplitter::Reset(TempAllocator *inTempAllocator)
{
	JPH_PROFILE_FUNCTION();

	// Everything should have been used
	JPH_ASSERT(mContactAndConstraintsNextFree.load(memory_order_relaxed) == mContactAndConstraintsSize);
	JPH_ASSERT(mNextSplitIsland.load(memory_order_relaxed) == mNumSplitIslands);

	// Free split islands
	if (mNumSplitIslands > 0)
	{
		inTempAllocator->Free(mSplitIslands, mNumSplitIslands * sizeof(Splits));
		mSplitIslands = nullptr;

		mNumSplitIslands = 0;
		mNextSplitIsland.store(0, memory_order_relaxed);
	}

	// Free contact and constraint buffers
	if (mContactAndConstraintsSize > 0)
	{
		inTempAllocator->Free(mContactAndConstraintIndices, mContactAndConstraintsSize * sizeof(uint32));
		mContactAndConstraintIndices = nullptr;

		inTempAllocator->Free(mContactAndConstraintsSplitIdx, mContactAndConstraintsSize * sizeof(uint32));
		mContactAndConstraintsSplitIdx = nullptr;

		mContactAndConstraintsSize = 0;
		mContactAndConstraintsNextFree.store(0, memory_order_relaxed);
	}

	// Free split masks
	if (mSplitMasks != nullptr)
	{
		inTempAllocator->Free(mSplitMasks, mNumActiveBodies * sizeof(SplitMask));
		mSplitMasks = nullptr;

		mNumActiveBodies = 0;
	}

	mCoopPrepArmed = false;
}

bool LargeIslandSplitter::ArmCoopPrep(uint32 inIslandIndex, const IslandBuilder &inIslandBuilder, const PhysicsSettings &inSettings, bool inHasMeshContact)
{
	mCoopPrepArmed = false;
	if (mNumSplitIslands == 0 || inIslandIndex >= inIslandBuilder.GetNumIslands())
		return false;

	uint32 *contacts_start, *contacts_end;
	inIslandBuilder.GetContactsInIsland(inIslandIndex, contacts_start, contacts_end);
	const uint32 num_contacts = uint32(contacts_end - contacts_start);
	if (num_contacts < cCoopPrepMinContacts)
		return false;

	uint32 *constraints_start, *constraints_end;
	inIslandBuilder.GetConstraintsInIsland(inIslandIndex, constraints_start, constraints_end);
	const uint32 num_constraints = uint32(constraints_end - constraints_start);
	if (num_contacts + num_constraints < mEffectiveSplitThreshold)
		return false;

	const uint32 prep_cap = num_contacts + (num_contacts >> 2) + 1024u;
	if (mPrepEntries.size() < num_contacts)
		mPrepEntries.resize(prep_cap);
	if (inSettings.mDeterministicSimulation && mPrepDst.size() < num_contacts)
		mPrepDst.resize(prep_cap);
	if (mPrepEdges8.size() < num_contacts)
		mPrepEdges8.resize(prep_cap);
	if (mPrepSplitIdx8.size() < num_contacts)
		mPrepSplitIdx8.resize(prep_cap);
	if (mPrepSplitMasks16.size() <= mNumActiveBodies)
		mPrepSplitMasks16.resize(mNumActiveBodies + 256u);

	mCoopIslandIndex = inIslandIndex;
	mCoopNumContacts = num_contacts;
	mCoopNumConstraints = num_constraints;
	mCoopContactsStart = contacts_start;
	mCoopConstraintsStart = constraints_start;
	mCoopDeterministic = inSettings.mDeterministicSimulation;
	mCoopHasMeshContact = inHasMeshContact;
	mCoopNumSlices = (mMaxConcurrency <= 1u) ? 1u : Clamp(num_contacts / 512u, 1u, cPrepMaxSlices);

	mCoopNextGather.store(0u, memory_order_relaxed);
	mCoopDoneGather.store(0u, memory_order_relaxed);
	mCoopNextScatter.store(0u, memory_order_relaxed);
	mCoopDoneScatter.store(0u, memory_order_relaxed);
	mCoopNextBucket.store(0u, memory_order_relaxed);
	mCoopDoneBucket.store(0u, memory_order_relaxed);
	mCoopPhase.store(1u, memory_order_release);
	mCoopPrepArmed = true;
	return true;
}

void LargeIslandSplitter::RunCoopPrep(const IslandBuilder &inIslandBuilder, const BodyManager &inBodyManager, const ContactConstraintManager &inContactManager, Constraint **inActiveConstraints, const PhysicsSettings &inSettings)
{
	if (!mCoopPrepArmed)
		return;

	const uint32 N = mCoopNumContacts;
	const uint num_slices = mCoopNumSlices;
	const uint32 *contacts_start = mCoopContactsStart;
	PrepEdgeEntry *entries = mPrepEntries.data();
	const bool det = mCoopDeterministic;
	const bool pf_prof = g_playforge_jolt_profile.load(std::memory_order_relaxed);

	// Phase 1: Parallel fused gather of mSortKey + active body indices + solver step overrides + 64-bucket L1-DTLB histogram
	for (;;)
	{
		const uint s = mCoopNextGather.fetch_add(1u, memory_order_relaxed);
		if (s >= num_slices)
			break;

		const uint32 begin = uint32((uint64(s) * uint64(N)) / uint64(num_slices));
		const uint32 end = uint32((uint64(s + 1u) * uint64(N)) / uint64(num_slices));
		uint32 *hist = mPrepSliceHist[s];
		if (det)
			memset(hist, 0, cPrepNumBuckets * sizeof(uint32));

		uint32 loc_vel_ovr = 0u;
		uint32 loc_pos_ovr = 0u;
		uint8 loc_def_vel = 0u;
		uint8 loc_def_pos = 0u;

		const bool no_step_ovr = !inContactManager.HasStepOverride();
		if (no_step_ovr)
		{
			loc_def_vel = 1u;
			loc_def_pos = 1u;
		}
		for (uint32 i = begin; i < end; ++i)
		{
			if (i + 6u < end)
				PlayForgePrefetch(inContactManager.GetConstraintHeaderPtr(contacts_start[i + 6u]));

			const uint32 cidx = contacts_start[i];
			uint64 sort_key;
			uint32 act1 = Body::cInactiveIndex;
			uint32 act2 = Body::cInactiveIndex;
			// PlayForge v7-25: Zero-Body*-dereference Cache-Line-0 fast path on CompactIsoContact when no body overrides solver steps
			if (no_step_ovr && inContactManager.TryGetCompactSortKeyAndActiveIndices(cidx, sort_key, act1, act2))
			{
				entries[i] = { sort_key, cidx, act1, act2 };
				if (det)
					hist[uint32(sort_key >> 58)]++;
				continue;
			}

			const Body *body1, *body2;
			uint8 quiet_mask;
			inContactManager.GetSortKeyAndAffectedBodies(cidx, sort_key, body1, body2, quiet_mask);

			const Body *eff_b1 = (quiet_mask & 1u) != 0 ? nullptr : body1;
			const Body *eff_b2 = (quiet_mask & 2u) != 0 ? nullptr : body2;

			if (eff_b1 != nullptr && eff_b1->IsDynamic())
			{
				act1 = eff_b1->GetIndexInActiveBodiesInternal();
				if (!no_step_ovr)
				{
					const MotionProperties *mp1 = eff_b1->GetMotionPropertiesUnchecked();
					const uint v1 = mp1->GetNumVelocityStepsOverride();
					if (v1 > loc_vel_ovr) loc_vel_ovr = v1;
					loc_def_vel |= uint8(v1 == 0u);
					const uint p1 = mp1->GetNumPositionStepsOverride();
					if (p1 > loc_pos_ovr) loc_pos_ovr = p1;
					loc_def_pos |= uint8(p1 == 0u);
				}
			}

			if (eff_b2 != nullptr && eff_b2->IsDynamic())
			{
				act2 = eff_b2->GetIndexInActiveBodiesInternal();
				if (!no_step_ovr)
				{
					const MotionProperties *mp2 = eff_b2->GetMotionPropertiesUnchecked();
					const uint v2 = mp2->GetNumVelocityStepsOverride();
					if (v2 > loc_vel_ovr) loc_vel_ovr = v2;
					loc_def_vel |= uint8(v2 == 0u);
					const uint p2 = mp2->GetNumPositionStepsOverride();
					if (p2 > loc_pos_ovr) loc_pos_ovr = p2;
					loc_def_pos |= uint8(p2 == 0u);
				}
			}

			entries[i] = { sort_key, cidx, act1, act2 };
			if (det)
				hist[uint32(sort_key >> 58)]++;
		}

		mPrepSliceVelOvr[s] = loc_vel_ovr;
		mPrepSlicePosOvr[s] = loc_pos_ovr;
		mPrepSliceApplyDefVel[s] = loc_def_vel;
		mPrepSliceApplyDefPos[s] = loc_def_pos;

		if (mCoopDoneGather.fetch_add(1u, memory_order_acq_rel) + 1u == num_slices)
		{
			if (det)
			{
				uint32 running = 0u;
				for (uint32 b = 0u; b < cPrepNumBuckets; ++b)
				{
					mPrepBucketOffsets[b] = running;
					uint32 bsum = 0u;
					for (uint sl = 0u; sl < num_slices; ++sl)
					{
						mPrepSliceOffsets[sl][b] = running + bsum;
						bsum += mPrepSliceHist[sl][b];
					}
					mPrepBucketCounts[b] = bsum;
					running += bsum;
				}
				mCoopPhase.store(2u, memory_order_release);
			}
			else
			{
				mCoopPhase.store(4u, memory_order_release);
			}
		}
	}

	// Wait for Phase 1 completion (or exit immediately if Phase 4+ already reached)
	uint phase = mCoopPhase.load(memory_order_acquire);
	for (uint32 spin = 0; phase < 2u; ++spin)
	{
		if (spin < cPlayForgeCoopSpinThreshold || (spin & 63u) != 0u)
			PlayForgeCpuPause();
		else
			std::this_thread::yield();
		phase = mCoopPhase.load(memory_order_acquire);
	}

	const uint32 sentinel = mNumActiveBodies;
	bool run_phase4 = false;
	if (det)
	{
		// Phase 2: Parallel stable 64-bucket Radix scatter into mPrepDst (fits 100% in 64-entry L1 DTLB!)
		PrepEdgeEntry *dst = mPrepDst.data();
		for (;;)
		{
			const uint s = mCoopNextScatter.fetch_add(1u, memory_order_relaxed);
			if (s >= num_slices)
				break;

			const uint32 begin = uint32((uint64(s) * uint64(N)) / uint64(num_slices));
			const uint32 end = uint32((uint64(s + 1u) * uint64(N)) / uint64(num_slices));
			uint32 *wpos = mPrepSliceOffsets[s];
			for (uint32 i = begin; i < end; ++i)
			{
				const PrepEdgeEntry &e = entries[i];
				dst[wpos[uint32(e.mSortKey >> 58)]++] = e;
			}

			if (mCoopDoneScatter.fetch_add(1u, memory_order_acq_rel) + 1u == num_slices)
				mCoopPhase.store(3u, memory_order_release);
		}

		phase = mCoopPhase.load(memory_order_acquire);
		for (uint32 spin = 0; phase < 3u; ++spin)
		{
			if (spin < cPlayForgeCoopSpinThreshold || (spin & 63u) != 0u)
				PlayForgeCpuPause();
			else
				std::this_thread::yield();
			phase = mCoopPhase.load(memory_order_acquire);
		}

		// Phase 3: Parallel 64-bucket QuickSort + writeback to contacts_start + sentinel-mapped edges8
		auto cmp_entry = [&inContactManager](const PrepEdgeEntry &inLHS, const PrepEdgeEntry &inRHS) {
			if (inLHS.mSortKey != inRHS.mSortKey)
				return inLHS.mSortKey < inRHS.mSortKey;
			return inContactManager.CompareContactTieBreak(inLHS.mIdx, inRHS.mIdx);
		};
		uint32 *contacts_mut = mCoopContactsStart;
		PrepEdgePair *edges8_mut = mPrepEdges8.data();
		for (;;)
		{
			const uint32 b = mCoopNextBucket.fetch_add(1u, memory_order_relaxed);
			if (b >= cPrepNumBuckets)
				break;

			const uint32 cnt = mPrepBucketCounts[b];
			if (cnt > 0u)
			{
				const uint32 off = mPrepBucketOffsets[b];
				PrepEdgeEntry *b_begin = dst + off;
				if (cnt > 1u)
					QuickSort(b_begin, b_begin + cnt, cmp_entry);
				for (uint32 i = 0u; i < cnt; ++i)
				{
					contacts_mut[off + i] = b_begin[i].mIdx;
					const uint32 a1 = b_begin[i].mActIdx1;
					const uint32 a2 = b_begin[i].mActIdx2;
					edges8_mut[off + i] = { (a1 < sentinel) ? a1 : sentinel, (a2 < sentinel) ? a2 : sentinel };
				}
			}

			if (mCoopDoneBucket.fetch_add(1u, memory_order_acq_rel) + 1u == cPrepNumBuckets)
			{
				mCoopPhase.store(4u, memory_order_release);
				run_phase4 = true;
			}
		}
	}
	else
	{
		// Non-deterministic path: exactly one thread runs Phase 4 (using mCoopNextBucket as winner claim)
		if (mCoopNextBucket.fetch_add(1u, memory_order_acq_rel) == 0u)
			run_phase4 = true;
	}

	// Helper threads return immediately once Phase 3 finishes so they can solve small islands 1..N while Phase 4 (~0.4ms L2 coloring) runs!
	if (!run_phase4)
		return;

	// Phase 4: Single-threaded pure-L2 greedy 64-bit coloring + split bucket scatter (zero ContactConstraint/Body* chases!)
	const auto t_split_start = pf_prof ? std::chrono::steady_clock::now() : std::chrono::steady_clock::time_point {};
	if (pf_prof)
	{
		const int64_t t_now = std::chrono::duration_cast<std::chrono::nanoseconds>(t_split_start.time_since_epoch()).count();
		if (t_now > g_playforge_last_step_profile.t_fin_end_ns && g_playforge_last_step_profile.t_fin_end_ns > 0)
			g_playforge_last_step_profile.sort0_ns = t_now - g_playforge_last_step_profile.t_fin_end_ns;
	}

	const uint32 island_idx = mCoopIslandIndex;
	const uint32 num_constraints_in_island = mCoopNumConstraints;
	const uint32 island_size = N + num_constraints_in_island;

	if (det && num_constraints_in_island > 0u)
		ConstraintManager::sSortConstraints(inActiveConstraints, mCoopConstraintsStart, mCoopConstraintsStart + num_constraints_in_island);

	uint num_contacts_in_split[cNumSplits] = { };
	uint num_constraints_in_split[cNumSplits] = { };

	uint offset = mContactAndConstraintsNextFree.fetch_add(island_size, memory_order_relaxed);
	uint32 *constraint_split_idx = mContactAndConstraintsSplitIdx + offset + N;
	uint8 *contact_split_idx8 = mPrepSplitIdx8.data();

	const PrepEdgeEntry *sorted_edges = det ? mPrepDst.data() : mPrepEntries.data();
	const PrepEdgePair *edges8 = mPrepEdges8.data();
	const uint max_parallel_splits = (g_playforge_stage4_flags.load(std::memory_order_relaxed) & 2) != 0 ? cNonParallelSplitIdx : 31U;

	// PlayForge v7-30: 42KB L1D-resident branchless sentinel uint16 split-mask fast path for pure-contact mega-islands
	// (4x smaller than 170KB uint64 mSplitMasks -> fits 100% in 48KB L1D! Zero branches & zero redundant L1D prefetches!)
	const bool use_mask16 = (num_constraints_in_island == 0u) && (max_parallel_splits >= 15u) && (mPrepSplitMasks16.size() > sentinel);
	if (use_mask16)
	{
		uint16 *masks16 = mPrepSplitMasks16.data();
		memset(masks16, 0, (sentinel + 1u) * sizeof(uint16));
		uint num_contacts_16[16] = {};
		if (det)
		{
			for (uint32 c = 0u; c < N; ++c)
			{
				const uint32 idx1 = edges8[c].mActIdx1;
				const uint32 idx2 = edges8[c].mActIdx2;
				uint16 &m1 = masks16[idx1];
				uint16 &m2 = masks16[idx2];
				const uint32 both_inact = (idx1 == sentinel && idx2 == sentinel) ? 0x7FFFu : 0u;
				const uint split16 = PlayForgeCountTrailingZeros32((~(uint32(m1) | uint32(m2) | both_inact)) | 0x8000u);
				const uint16 bit = uint16(1u << split16);
				m1 |= bit;
				m2 |= bit;
				masks16[sentinel] = 0u;
				num_contacts_16[split16]++;
				contact_split_idx8[c] = uint8(split16);
			}
		}
		else
		{
			for (uint32 c = 0u; c < N; ++c)
			{
				const uint32 a1 = sorted_edges[c].mActIdx1;
				const uint32 a2 = sorted_edges[c].mActIdx2;
				const uint32 idx1 = (a1 < sentinel) ? a1 : sentinel;
				const uint32 idx2 = (a2 < sentinel) ? a2 : sentinel;
				uint16 &m1 = masks16[idx1];
				uint16 &m2 = masks16[idx2];
				const uint32 both_inact = (idx1 == sentinel && idx2 == sentinel) ? 0x7FFFu : 0u;
				const uint split16 = PlayForgeCountTrailingZeros32((~(uint32(m1) | uint32(m2) | both_inact)) | 0x8000u);
				const uint16 bit = uint16(1u << split16);
				m1 |= bit;
				m2 |= bit;
				masks16[sentinel] = 0u;
				num_contacts_16[split16]++;
				contact_split_idx8[c] = uint8(split16);
			}
		}
		for (uint s = 0u; s < 15u; ++s)
			num_contacts_in_split[s] = num_contacts_16[s];
		num_contacts_in_split[cNonParallelSplitIdx] = num_contacts_16[15u];
	}
	else
	{
		// PlayForge v7-21: Linear memset replaces 21k random Body* pointer chases on mega-island 0 (no other island has touched mSplitMasks yet)
		if (mNumActiveBodies > 0u)
			memset(mSplitMasks, 0, mNumActiveBodies * sizeof(SplitMask));

		auto assign_edge_split = [&](uint32 idx1, uint32 idx2) -> uint {
			uint split;
			if (idx1 < sentinel && idx2 < sentinel)
			{
				SplitMask &mask1 = mSplitMasks[idx1];
				SplitMask &mask2 = mSplitMasks[idx2];
				split = PlayForgeCountTrailingZeros64((~uint64(mask1)) & (~uint64(mask2)));
				if (split >= max_parallel_splits)
					split = cNonParallelSplitIdx;
				const SplitMask bit = SplitMask(1ULL << split);
				mask1 |= bit;
				mask2 |= bit;
			}
			else if (idx1 < sentinel)
			{
				SplitMask &mask = mSplitMasks[idx1];
				split = PlayForgeCountTrailingZeros64(~uint64(mask));
				if (split >= max_parallel_splits)
					split = cNonParallelSplitIdx;
				mask |= SplitMask(1ULL << split);
			}
			else if (idx2 < sentinel)
			{
				SplitMask &mask = mSplitMasks[idx2];
				split = PlayForgeCountTrailingZeros64(~uint64(mask));
				if (split >= max_parallel_splits)
					split = cNonParallelSplitIdx;
				mask |= SplitMask(1ULL << split);
			}
			else
			{
				split = cNonParallelSplitIdx;
			}
			return split;
		};

		const uint32 n_pf = (N > 8u) ? (N - 8u) : 0u;
		if (det)
		{
			for (uint32 c = 0u; c < n_pf; ++c)
			{
				const uint32 pf1 = edges8[c + 8u].mActIdx1;
				const uint32 pf2 = edges8[c + 8u].mActIdx2;
				if (pf1 < sentinel) PlayForgePrefetch(&mSplitMasks[pf1]);
				if (pf2 < sentinel) PlayForgePrefetch(&mSplitMasks[pf2]);
				const uint split = assign_edge_split(edges8[c].mActIdx1, edges8[c].mActIdx2);
				num_contacts_in_split[split]++;
				contact_split_idx8[c] = uint8(split);
			}
			for (uint32 c = n_pf; c < N; ++c)
			{
				const uint split = assign_edge_split(edges8[c].mActIdx1, edges8[c].mActIdx2);
				num_contacts_in_split[split]++;
				contact_split_idx8[c] = uint8(split);
			}
		}
		else
		{
			for (uint32 c = 0u; c < n_pf; ++c)
			{
				const uint32 pf1 = sorted_edges[c + 8u].mActIdx1;
				const uint32 pf2 = sorted_edges[c + 8u].mActIdx2;
				if (pf1 < sentinel) PlayForgePrefetch(&mSplitMasks[pf1]);
				if (pf2 < sentinel) PlayForgePrefetch(&mSplitMasks[pf2]);
				const uint split = assign_edge_split(sorted_edges[c].mActIdx1, sorted_edges[c].mActIdx2);
				num_contacts_in_split[split]++;
				contact_split_idx8[c] = uint8(split);
			}
			for (uint32 c = n_pf; c < N; ++c)
			{
				const uint split = assign_edge_split(sorted_edges[c].mActIdx1, sorted_edges[c].mActIdx2);
				num_contacts_in_split[split]++;
				contact_split_idx8[c] = uint8(split);
			}
		}
	}

	CalculateSolverSteps steps_calculator(inSettings);
	for (uint s = 0u; s < num_slices; ++s)
		steps_calculator.MergeRaw(mPrepSliceVelOvr[s], mPrepSlicePosOvr[s], mPrepSliceApplyDefVel[s] != 0u, mPrepSliceApplyDefPos[s] != 0u);

	uint32 *cur_constraint_split_idx = constraint_split_idx;
	for (uint32 c = 0u; c < num_constraints_in_island; ++c)
	{
		const Constraint *constraint = inActiveConstraints[mCoopConstraintsStart[c]];
		uint split = constraint->BuildIslandSplits(*this);
		num_constraints_in_split[split]++;
		*cur_constraint_split_idx++ = split;
		steps_calculator(constraint);
	}

	const bool is_pure_contact = (num_constraints_in_island == 0u);
	const bool allow_baumgarte_skip_pos = !mCoopHasMeshContact;
	steps_calculator.Finalize(is_pure_contact, allow_baumgarte_skip_pos);

	uint split_remap_table[cNumSplits];
	uint new_split_idx = mNextSplitIsland.fetch_add(1u, memory_order_relaxed);
	JPH_ASSERT(new_split_idx < mNumSplitIslands);
	Splits &splits = mSplitIslands[new_split_idx];
	splits.mIslandIndex = island_idx;
	splits.mNumSplits = 0u;
	splits.mNumIterations = steps_calculator.GetNumVelocitySteps() + 1;
	splits.mNumVelocitySteps = steps_calculator.GetNumVelocitySteps();
	const bool stage10_skip_pos = is_pure_contact && allow_baumgarte_skip_pos && ((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 4) != 0);
	splits.mNumPositionSteps = stage10_skip_pos ? 0u : steps_calculator.GetNumPositionSteps();
	splits.mIsVelocityPhase = true;
	splits.mItemsProcessed.store(0u, memory_order_release);
	splits.mIterationAppliedImpulse.store(false, memory_order_relaxed);

	const bool stage9_split = (g_playforge_stage9_flags.load(std::memory_order_relaxed) & 2) != 0;
	const uint split_combine_treshold = stage9_split ? ((N >= 8192u) ? 256u : 16u) : cSplitCombineTreshold;
	uint32 *constraint_buffer_cur[cNumSplits], *contact_buffer_cur[cNumSplits];
	for (uint s = 0u; s < cNumSplits; ++s)
	{
		if (num_constraints_in_split[s] + num_contacts_in_split[s] < split_combine_treshold && s < cNonParallelSplitIdx)
		{
			split_remap_table[s] = cNonParallelSplitIdx;
			num_contacts_in_split[cNonParallelSplitIdx] += num_contacts_in_split[s];
			num_constraints_in_split[cNonParallelSplitIdx] += num_constraints_in_split[s];
		}
		else
		{
			uint target_split = (s < cNonParallelSplitIdx) ? (splits.mNumSplits++) : cNonParallelSplitIdx;
			Split &split = splits.mSplits[target_split];
			split_remap_table[s] = target_split;

			split.mContactBufferBegin = offset;
			split.mContactBufferEnd = split.mContactBufferBegin + num_contacts_in_split[s];

			split.mConstraintBufferBegin = split.mContactBufferEnd;
			split.mConstraintBufferEnd = split.mConstraintBufferBegin + num_constraints_in_split[s];

			const uint split_items = num_contacts_in_split[s] + num_constraints_in_split[s];
			if (!stage9_split || mMaxConcurrency <= 1u || target_split == cNonParallelSplitIdx)
			{
				split.mBatchSize = cBatchSize;
			}
			else
			{
				const uint max_batch = (split_items >= mMaxConcurrency * 256u) ? 256u
					: ((split_items >= mMaxConcurrency * 128u) ? 128u : cBatchSize);
				const uint waves = (split_items + max_batch * mMaxConcurrency - 1u) / (max_batch * mMaxConcurrency);
				const uint target_batches = waves * mMaxConcurrency;
				uint per_batch = (split_items + target_batches - 1u) / target_batches;
				uint aligned8 = (per_batch + 7u) & ~7u;
				if (aligned8 < 16u) aligned8 = 16u;
				if (aligned8 > max_batch) aligned8 = max_batch;
				split.mBatchSize = aligned8;
			}

			contact_buffer_cur[target_split] = mContactAndConstraintIndices + split.mContactBufferBegin;
			constraint_buffer_cur[target_split] = mContactAndConstraintIndices + split.mConstraintBufferBegin;
			offset = split.mConstraintBufferEnd;
		}
	}

	// PlayForge v7-23/v7-27/v7-30: Dense 4B mIdx + 1B contact_split_idx8 + 4x unrolled scatter (L1-hot!)
	uint8 split_remap8[cNumSplits];
	for (uint s = 0u; s < cNumSplits; ++s)
		split_remap8[s] = uint8(split_remap_table[s]);
	if (use_mask16)
		split_remap8[15u] = uint8(split_remap_table[cNonParallelSplitIdx]);
	if (det)
	{
		const uint32 *sorted_idx = mCoopContactsStart;
		uint32 c = 0u;
		for (; c + 4u <= N; c += 4u)
		{
			const uint s0 = split_remap8[contact_split_idx8[c]];
			const uint s1 = split_remap8[contact_split_idx8[c + 1u]];
			const uint s2 = split_remap8[contact_split_idx8[c + 2u]];
			const uint s3 = split_remap8[contact_split_idx8[c + 3u]];
			*contact_buffer_cur[s0]++ = sorted_idx[c];
			*contact_buffer_cur[s1]++ = sorted_idx[c + 1u];
			*contact_buffer_cur[s2]++ = sorted_idx[c + 2u];
			*contact_buffer_cur[s3]++ = sorted_idx[c + 3u];
		}
		for (; c < N; ++c)
		{
			const uint split = split_remap8[contact_split_idx8[c]];
			*contact_buffer_cur[split]++ = sorted_idx[c];
		}
	}
	else
	{
		for (uint32 c = 0u; c < N; ++c)
		{
			const uint split = split_remap8[contact_split_idx8[c]];
			*contact_buffer_cur[split]++ = sorted_edges[c].mIdx;
		}
	}
	for (uint32 c = 0u; c < num_constraints_in_island; ++c)
	{
		const uint split = split_remap_table[constraint_split_idx[c]];
		*constraint_buffer_cur[split]++ = mCoopConstraintsStart[c];
	}

	if (pf_prof)
	{
		const auto t_split_end = std::chrono::steady_clock::now();
		g_playforge_last_step_profile.split0_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(t_split_end - t_split_start).count();
		g_playforge_last_step_profile.split0_num_splits = splits.mNumSplits;
		g_playforge_last_step_profile.split0_non_par = splits.mSplits[cNonParallelSplitIdx].GetNumItems();
		g_playforge_last_step_profile.t_split0_end_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(t_split_end.time_since_epoch()).count();
	}

	splits.StartFirstBatch();
	mCoopPhase.store(5u, memory_order_release);
}

JPH_NAMESPACE_END
