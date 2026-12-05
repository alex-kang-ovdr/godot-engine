/**************************************************************************/
/*  jolt_temp_allocator.cpp                                               */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

/*
Adapted to Godot from the Jolt Physics library.
*/

/*
Copyright 2021 Jorrit Rouwe

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR
A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN
ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*/

#include "jolt_temp_allocator.h"

#include "../jolt_project_settings.h"

#include "core/variant/variant.h"

#include <Jolt/Core/Memory.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>

namespace {

// PlayForge v7-21 / v7-24: Demand-started smooth 1.25x auto-grow (4 MiB start, 4 MiB granularity, Free-before-Allocate)
// Eliminates 64 MiB eager commit on small/medium scenes, 64->128 MiB 2x overshoot, and 64+128=192 MiB overlap peak on #90/#91!
constexpr uint64_t INITIAL_AUTO_GROW_CAPACITY_B = 4ULL * 1024ULL * 1024ULL;
constexpr uint64_t GROW_GRANULARITY_B = 4ULL * 1024ULL * 1024ULL;
constexpr uint64_t MAX_AUTO_GROW_CAPACITY_B = 256ULL * 1024ULL * 1024ULL;

template <typename TValue, typename TAlignment>
constexpr TValue align_up(TValue p_value, TAlignment p_alignment) {
	return (p_value + p_alignment - 1) & ~(p_alignment - 1);
}

inline uint64_t compute_initial_capacity(uint64_t p_base_capacity) {
	const bool auto_grow = (JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed) & 1) != 0;
	if (auto_grow && p_base_capacity > INITIAL_AUTO_GROW_CAPACITY_B) {
		return INITIAL_AUTO_GROW_CAPACITY_B;
	}
	return p_base_capacity;
}

} //namespace

JoltTempAllocator::JoltTempAllocator() :
		base_capacity((uint64_t)JoltProjectSettings::temp_memory_b),
		capacity(compute_initial_capacity(base_capacity)),
		base(static_cast<uint8_t *>(JPH::Allocate((size_t)capacity))) {
}

JoltTempAllocator::~JoltTempAllocator() {
	JPH::Free(base);
}

void *JoltTempAllocator::Allocate(uint32_t p_size) {
	if (p_size == 0) {
		return nullptr;
	}

	p_size = align_up(p_size, 16U);

	const uint64_t new_top = top + p_size;
	if (new_top > peak_top) {
		peak_top = new_top;
	}

	void *ptr = nullptr;

	if (new_top <= capacity) {
		ptr = base + top;
	} else {
		const bool auto_grow = (JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed) & 1) != 0;
		if (!auto_grow || capacity >= MAX_AUTO_GROW_CAPACITY_B) {
			WARN_PRINT_ONCE(vformat("Jolt Physics temporary memory allocator exceeded capacity of %d MiB. "
									"Falling back to slower general-purpose allocator. "
									"Consider increasing maximum temporary memory in project settings.",
					(int)(capacity / (1024ULL * 1024ULL))));
		}

		ptr = JPH::Allocate(p_size);
	}

	top = new_top;

	return ptr;
}

void JoltTempAllocator::Free(void *p_ptr, uint32_t p_size) {
	if (p_ptr == nullptr) {
		return;
	}

	p_size = align_up(p_size, 16U);

	const uint64_t new_top = top - p_size;

	if (top <= capacity) {
		if (base + new_top != p_ptr) {
			CRASH_NOW_MSG("Jolt Physics temporary memory was freed in the wrong order.");
		}
	} else {
		JPH::Free(p_ptr);
	}

	top = new_top;
}

void JoltTempAllocator::maybe_grow_for_next_step() {
	if ((JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed) & 1) == 0) {
		return;
	}
	if (top != 0) {
		return;
	}

	const uint64_t step_peak = peak_top;
	peak_top = 0;

	const uint64_t max_cap = base_capacity > MAX_AUTO_GROW_CAPACITY_B ? base_capacity : MAX_AUTO_GROW_CAPACITY_B;
	const uint64_t min_cap = base_capacity < INITIAL_AUTO_GROW_CAPACITY_B ? base_capacity : INITIAL_AUTO_GROW_CAPACITY_B;

	if (step_peak > capacity && capacity < max_cap) {
		low_usage_frames = 0;
		uint64_t target = align_up(step_peak + (step_peak >> 2), GROW_GRANULARITY_B);
		if (target < capacity + GROW_GRANULARITY_B) {
			target = align_up(capacity + GROW_GRANULARITY_B, GROW_GRANULARITY_B);
		}
		if (target > max_cap) {
			target = max_cap;
		}
		if (target > capacity) {
			// PlayForge v7-24: Free-before-Allocate (safe because top == 0) to eliminate old+new 2x peak RAM spike
			JPH::Free(base);
			base = static_cast<uint8_t *>(JPH::Allocate((size_t)target));
			if (base != nullptr) {
				capacity = target;
			} else {
				capacity = min_cap;
				base = static_cast<uint8_t *>(JPH::Allocate((size_t)capacity));
			}
		}
		return;
	}

	// PlayForge: Shrink back toward min_cap when sustained usage stays <= 25% for 60 steps (~1s).
	if (capacity > min_cap && step_peak <= (capacity >> 2)) {
		if (++low_usage_frames >= 60u) {
			low_usage_frames = 0;
			uint64_t target = align_up(capacity >> 1, GROW_GRANULARITY_B);
			if (target < min_cap) {
				target = min_cap;
			}
			if (target < capacity) {
				JPH::Free(base);
				base = static_cast<uint8_t *>(JPH::Allocate((size_t)target));
				if (base != nullptr) {
					capacity = target;
				} else {
					capacity = min_cap;
					base = static_cast<uint8_t *>(JPH::Allocate((size_t)capacity));
				}
			}
		}
	} else {
		low_usage_frames = 0;
	}
}
