// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2023 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Core/Semaphore.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>

#ifdef JPH_PLATFORM_WINDOWS
	JPH_SUPPRESS_WARNING_PUSH
	JPH_MSVC_SUPPRESS_WARNING(5039) // winbase.h(13179): warning C5039: 'TpSetCallbackCleanupGroup': pointer or reference to potentially throwing function passed to 'extern "C"' function under -EHc. Undefined behavior may occur if this function throws an exception.
	JPH_MSVC2026_PLUS_SUPPRESS_WARNING(4865) // wingdi.h(2806,1): '<unnamed-enum-DISPLAYCONFIG_OUTPUT_TECHNOLOGY_OTHER>': the underlying type will change from 'int' to '__int64' when '/Zc:enumTypes' is specified on the command line
#ifndef WIN32_LEAN_AND_MEAN
		#define WIN32_LEAN_AND_MEAN
	#endif
#ifndef JPH_COMPILER_MINGW
	#include <Windows.h>
#else
	#include <windows.h>
#endif
	JPH_SUPPRESS_WARNING_POP
	#include <cstdlib>
#elif defined(JPH_USE_PTHREADS)
	#include <cerrno>
	#include <cstdlib>
#endif

JPH_NAMESPACE_BEGIN

#ifdef JPH_PLATFORM_WINDOWS
namespace
{
	JPH_INLINE uint64 ReadWindowsPerfCounter()
	{
		LARGE_INTEGER li;
		QueryPerformanceCounter(&li);
		return static_cast<uint64>(li.QuadPart);
	}

	static uint64 GetWindowsSemaphoreSpinTicks()
	{
		static const uint64 sPerfFreq = []() -> uint64 {
			LARGE_INTEGER freq;
			return (QueryPerformanceFrequency(&freq) && freq.QuadPart > 0) ? static_cast<uint64>(freq.QuadPart) : 0ULL;
		}();
		static const int sEnvSpinUs = []() -> int {
			char buf[32] = {};
			if (GetEnvironmentVariableA("PLAYFORGE_JOLT_SPIN_US", buf, static_cast<DWORD>(sizeof(buf))) > 0)
			{
				int v = std::atoi(buf);
				if (v < 0) v = 0;
				else if (v > 2000) v = 2000;
				return v;
			}
			return -1;
		}();
		if (sPerfFreq == 0ULL)
			return 0;
		// PlayForge v7-34: Standard profile defaults to 0 us (power-friendly); MegaScale profile enables 50 us short-spin unless overridden by env.
		const int spin_us = (sEnvSpinUs >= 0) ? sEnvSpinUs : (((g_playforge_approx_flags.load(std::memory_order_relaxed) & 32) != 0) ? 50 : 0);
		if (spin_us == 0)
			return 0;
		return (sPerfFreq * static_cast<uint64>(spin_us)) / 1000000ULL;
	}
}
#endif

#if defined(JPH_PLATFORM_ANDROID) && defined(__aarch64__) && defined(JPH_USE_PTHREADS)
namespace
{
	JPH_INLINE uint64 ReadArm64Counter()
	{
		uint64 val;
		__asm__ __volatile__("mrs %0, cntvct_el0" : "=r"(val));
		return val;
	}

	static uint64 GetAndroidSemaphoreSpinTicks()
	{
		static const uint64 sArmFreq = []() -> uint64 {
			uint64 freq = 0;
			__asm__ __volatile__("mrs %0, cntfrq_el0" : "=r"(freq));
			return freq;
		}();
		static const int sEnvSpinUs = []() -> int {
			if (const char *env = std::getenv("PLAYFORGE_JOLT_SPIN_US"))
			{
				int v = std::atoi(env);
				if (v < 0) v = 0;
				else if (v > 2000) v = 2000;
				return v;
			}
			return -1;
		}();
		if (sArmFreq == 0ULL)
			return 0;
		// PlayForge v7-34: Standard profile defaults to 0 us (battery/thermal-friendly); MegaScale profile enables 80 us short-spin unless overridden by env.
		const int spin_us = (sEnvSpinUs >= 0) ? sEnvSpinUs : (((g_playforge_approx_flags.load(std::memory_order_relaxed) & 32) != 0) ? 80 : 0);
		if (spin_us == 0)
			return 0;
		return (sArmFreq * static_cast<uint64>(spin_us)) / 1000000ULL;
	}
}
#endif

Semaphore::Semaphore()
{
#ifdef JPH_PLATFORM_WINDOWS
	mSemaphore = CreateSemaphore(nullptr, 0, INT_MAX, nullptr);
	if (mSemaphore == nullptr)
	{
		Trace("Failed to create semaphore");
		std::abort();
	}
#elif defined(JPH_USE_PTHREADS)
	int ret = sem_init(&mSemaphore, 0, 0);
	if (ret == -1)
	{
		Trace("Failed to create semaphore");
		std::abort();
	}
#elif defined(JPH_USE_GRAND_CENTRAL_DISPATCH)
	mSemaphore = dispatch_semaphore_create(0);
	if (mSemaphore == nullptr)
	{
		Trace("Failed to create semaphore");
		std::abort();
	}
#elif defined(JPH_PLATFORM_BLUE)
	if (!JPH_PLATFORM_BLUE_SEMAPHORE_INIT(mSemaphore))
	{
		Trace("Failed to create semaphore");
		std::abort();
	}
#endif
}

Semaphore::~Semaphore()
{
#ifdef JPH_PLATFORM_WINDOWS
	CloseHandle(mSemaphore);
#elif defined(JPH_USE_PTHREADS)
	sem_destroy(&mSemaphore);
#elif defined(JPH_USE_GRAND_CENTRAL_DISPATCH)
	dispatch_release(mSemaphore);
#elif defined(JPH_PLATFORM_BLUE)
	JPH_PLATFORM_BLUE_SEMAPHORE_DESTROY(mSemaphore);
#endif
}

void Semaphore::Release(uint inNumber)
{
	JPH_ASSERT(inNumber > 0);

#if defined(JPH_PLATFORM_WINDOWS) || defined(JPH_USE_PTHREADS) || defined(JPH_USE_GRAND_CENTRAL_DISPATCH) || defined(JPH_PLATFORM_BLUE)
	int old_value = mCount.fetch_add(inNumber, std::memory_order_release);
	if (old_value < 0)
	{
		int new_value = old_value + (int)inNumber;
		int num_to_release = min(new_value, 0) - old_value;
	#ifdef JPH_PLATFORM_WINDOWS
		::ReleaseSemaphore(mSemaphore, num_to_release, nullptr);
	#elif defined(JPH_USE_PTHREADS)
		for (int i = 0; i < num_to_release; ++i)
			sem_post(&mSemaphore);
	#elif defined(JPH_USE_GRAND_CENTRAL_DISPATCH)
		for (int i = 0; i < num_to_release; ++i)
			dispatch_semaphore_signal(mSemaphore);
	#elif defined(JPH_PLATFORM_BLUE)
		JPH_PLATFORM_BLUE_SEMAPHORE_SIGNAL(mSemaphore, num_to_release);
	#endif
	}
#else
	std::lock_guard lock(mLock);
	mCount.fetch_add(inNumber, std::memory_order_relaxed);
	if (inNumber > 1)
		mWaitVariable.notify_all();
	else
		mWaitVariable.notify_one();
#endif
}

void Semaphore::Acquire(uint inNumber)
{
	JPH_ASSERT(inNumber > 0);

#ifdef JPH_PLATFORM_WINDOWS
	// PlayForge: Windows user-space hybrid short-spin before falling into WaitForSingleObject().
	// Only consumes positive tokens (mCount >= inNumber) that never triggered ReleaseSemaphore(), preserving exact Benaphore invariant.
	{
		int cur = mCount.load(std::memory_order_relaxed);
		if (cur >= (int)inNumber && mCount.compare_exchange_weak(cur, cur - (int)inNumber, std::memory_order_acquire, std::memory_order_relaxed))
			return;

		const uint64 spin_ticks = GetWindowsSemaphoreSpinTicks();
		if (spin_ticks > 0)
		{
			const uint64 start = ReadWindowsPerfCounter();
			do
			{
				for (int k = 0; k < 16; ++k)
				{
					cur = mCount.load(std::memory_order_relaxed);
					if (cur >= (int)inNumber)
					{
						if (mCount.compare_exchange_weak(cur, cur - (int)inNumber, std::memory_order_acquire, std::memory_order_relaxed))
							return;
					}
					else
					{
						YieldProcessor();
					}
				}
			} while ((ReadWindowsPerfCounter() - start) < spin_ticks);
		}
	}
#endif

#if defined(JPH_PLATFORM_ANDROID) && defined(__aarch64__) && defined(JPH_USE_PTHREADS)
	// PlayForge P0-1: ARM64 user-space hybrid short-spin before falling into kernel sem_wait().
	// Only consumes positive tokens (mCount >= inNumber) that never triggered sem_post(), preserving exact Benaphore invariant.
	{
		int cur = mCount.load(std::memory_order_relaxed);
		if (cur >= (int)inNumber && mCount.compare_exchange_weak(cur, cur - (int)inNumber, std::memory_order_acquire, std::memory_order_relaxed))
			return;

		const uint64 spin_ticks = GetAndroidSemaphoreSpinTicks();
		if (spin_ticks > 0)
		{
			const uint64 start = ReadArm64Counter();
			do
			{
				for (int k = 0; k < 16; ++k)
				{
					cur = mCount.load(std::memory_order_relaxed);
					if (cur >= (int)inNumber)
					{
						if (mCount.compare_exchange_weak(cur, cur - (int)inNumber, std::memory_order_acquire, std::memory_order_relaxed))
							return;
					}
					else
					{
						__asm__ __volatile__("yield" ::: "memory");
					}
				}
			} while ((ReadArm64Counter() - start) < spin_ticks);
		}
	}
#endif

#if defined(JPH_PLATFORM_WINDOWS) || defined(JPH_USE_PTHREADS) || defined(JPH_USE_GRAND_CENTRAL_DISPATCH) || defined(JPH_PLATFORM_BLUE)
	int old_value = mCount.fetch_sub(inNumber, std::memory_order_acquire);
	int new_value = old_value - (int)inNumber;
	if (new_value < 0)
	{
		int num_to_acquire = min(old_value, 0) - new_value;
	#ifdef JPH_PLATFORM_WINDOWS
		for (int i = 0; i < num_to_acquire; ++i)
			WaitForSingleObject(mSemaphore, INFINITE);
	#elif defined(JPH_USE_PTHREADS)
		for (int i = 0; i < num_to_acquire; ++i)
		{
			while (sem_wait(&mSemaphore) == -1 && errno == EINTR)
			{
			}
		}
	#elif defined(JPH_USE_GRAND_CENTRAL_DISPATCH)
		for (int i = 0; i < num_to_acquire; ++i)
			dispatch_semaphore_wait(mSemaphore, DISPATCH_TIME_FOREVER);
	#elif defined(JPH_PLATFORM_BLUE)
		JPH_PLATFORM_BLUE_SEMAPHORE_WAIT(mSemaphore, num_to_acquire);
	#endif
	}
#else
	std::unique_lock lock(mLock);
	mWaitVariable.wait(lock, [this, inNumber]() {
		return mCount.load(std::memory_order_relaxed) >= int(inNumber);
	});
	mCount.fetch_sub(inNumber, std::memory_order_relaxed);
#endif
}

JPH_NAMESPACE_END
