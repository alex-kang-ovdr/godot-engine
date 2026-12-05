// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#pragma once

JPH_NAMESPACE_BEGIN

/// This function will sort values from high to low and only keep the ones that are less than inMaxValue
/// @param inValues Values to be sorted
/// @param inMaxValue Values need to be less than this to keep them
/// @param ioIdentifiers 4 identifiers that will be sorted in the same way as the values
/// @param outValues The values are stored here from high to low
/// @return The number of values that were kept
JPH_INLINE int SortReverseAndStore(Vec4Arg inValues, float inMaxValue, UVec4 &ioIdentifiers, float *outValues)
{
	// PlayForge v7-17: Test hits BEFORE running the 5-stage bitonic sort network + dynamic shifts.
	// Across Mesh/BroadPhase/Compound BVH queries, ~80-95% of nodes yield 0, 1, or 2 hits.
	const UVec4 closer = Vec4::sLess(inValues, Vec4::sReplicate(inMaxValue));
	const uint32 mask = uint32(closer.GetTrues());
	if (mask == 0u)
		return 0;

	const uint32 mask_rem = mask & (mask - 1u);
	if (mask_rem == 0u)
	{
		const uint32 idx = CountTrailingZeros(mask);
		outValues[0] = inValues[idx];
		ioIdentifiers = UVec4::sReplicate(ioIdentifiers[idx]);
		return 1;
	}

	if ((mask_rem & (mask_rem - 1u)) == 0u)
	{
		const uint32 i0 = CountTrailingZeros(mask);
		const uint32 i1 = CountTrailingZeros(mask_rem);
		const float v0 = inValues[i0];
		const float v1 = inValues[i1];
		const uint32 id0 = ioIdentifiers[i0];
		const uint32 id1 = ioIdentifiers[i1];
		if (v0 >= v1)
		{
			outValues[0] = v0;
			outValues[1] = v1;
			ioIdentifiers = UVec4(id0, id1, 0, 0);
		}
		else
		{
			outValues[0] = v1;
			outValues[1] = v0;
			ioIdentifiers = UVec4(id1, id0, 0, 0);
		}
		return 2;
	}

	// 3 or 4 hits: full reverse sort so highest values are first (stack is popped top to bottom)
	Vec4 values = inValues;
	Vec4::sSort4Reverse(values, ioIdentifiers);

	// Count how many results are less than the max value
	const int num_results = (mask == 0b1111u) ? 4 : 3;

	// Shift the values so that only the ones that are less than max are kept
	if (num_results < 4)
	{
		values = values.ReinterpretAsInt().ShiftComponents4Minus(3).ReinterpretAsFloat();
		ioIdentifiers = ioIdentifiers.ShiftComponents4Minus(3);
	}

	// Store the values
	values.StoreFloat4(reinterpret_cast<Float4 *>(outValues));

	return num_results;
}

/// Shift the elements so that the identifiers that correspond with the trues in inValue come first
/// @param inValue Values to test for true or false
/// @param ioIdentifiers the identifiers that are shifted, on return they are shifted
/// @return The number of trues
JPH_INLINE int CountAndSortTrues(UVec4Arg inValue, UVec4 &ioIdentifiers)
{
	// Sort the hits
	ioIdentifiers = UVec4::sSort4True(inValue, ioIdentifiers);

	// Return the amount of hits
	return inValue.CountTrues();
}

JPH_NAMESPACE_END
