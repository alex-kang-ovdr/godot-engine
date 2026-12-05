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

// PlayForge v7-21: Raise auto-grow cap 128 MB -> 256 MB so 21k+ voxel mega-scenes (#90/#91) stay zero-page-fault in TempAllocator
constexpr uint64_t MAX_AUTO_GROW_CAPACITY_B = 256ULL * 1024ULL * 1024ULL;

template <typename TValue, typename TAlignment>
constexpr TValue align_up(TValue p_value, TAlignment p_alignment) {
	return (p_value + p_alignment - 1) & ~(p_alignment - 1);
}

} //namespace

JoltTempAllocator::JoltTempAllocator() :
		base_capacity((uint64_t)JoltProjectSettings::temp_memory_b),
		capacity((uint64_t)JoltProjectSettings::temp_memory_b),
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

	if (step_peak > capacity && capacity < MAX_AUTO_GROW_CAPACITY_B) {
		low_usage_frames = 0;
		uint64_t target = capacity > 0 ? capacity : (1024ULL * 1024ULL);
		while (target < step_peak && target < MAX_AUTO_GROW_CAPACITY_B) {
			target *= 2ULL;
		}
		if (target > MAX_AUTO_GROW_CAPACITY_B) {
			target = MAX_AUTO_GROW_CAPACITY_B;
		}
		if (target > capacity) {
			uint8_t *new_base = static_cast<uint8_t *>(JPH::Allocate((size_t)target));
			if (new_base != nullptr) {
				JPH::Free(base);
				base = new_base;
				capacity = target;
			}
		}
		return;
	}

	// PlayForge: Shrink back toward base_capacity when sustained usage stays <= 25% for 60 steps (~1s).
	if (capacity > base_capacity && step_peak <= (capacity >> 2)) {
		if (++low_usage_frames >= 60u) {
			low_usage_frames = 0;
			uint64_t target = capacity >> 1;
			if (target < base_capacity) {
				target = base_capacity;
			}
			if (target < capacity) {
				uint8_t *new_base = static_cast<uint8_t *>(JPH::Allocate((size_t)target));
				if (new_base != nullptr) {
					JPH::Free(base);
					base = new_base;
					capacity = target;
				}
			}
		}
	} else {
		low_usage_frames = 0;
	}
}
