// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Core/Profiler.h>
#include <Jolt/Core/FPException.h>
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
#endif
#if defined(JPH_PLATFORM_LINUX) || defined(JPH_PLATFORM_ANDROID)
	#include <sys/prctl.h>
#endif
#ifdef JPH_PLATFORM_ANDROID
	#include <sched.h>
	#include <unistd.h>
	#include <sys/syscall.h>
	#include <cstdio>
	#include <cstdlib>
#endif

JPH_NAMESPACE_BEGIN

#ifdef JPH_PLATFORM_ANDROID
namespace
{
	struct AndroidBigCoreTopology
	{
		cpu_set_t	mBigMask;
		cpu_set_t	mLittleMask;
		int			mBigCount = 0;
		int			mTotalOnline = 0;
		bool		mHeterogeneous = false;
	};

	static const AndroidBigCoreTopology &GetAndroidBigCoreTopology()
	{
		static const AndroidBigCoreTopology sTopo = []() -> AndroidBigCoreTopology {
			AndroidBigCoreTopology t;
			CPU_ZERO(&t.mBigMask);
			CPU_ZERO(&t.mLittleMask);

			long ncpu_l = sysconf(_SC_NPROCESSORS_CONF);
			if (ncpu_l <= 0)
				return t;
			int ncpu = (ncpu_l > CPU_SETSIZE) ? CPU_SETSIZE : static_cast<int>(ncpu_l);

			long freqs[CPU_SETSIZE];
			long min_freq = LONG_MAX;
			long max_freq = 0;
			int readable = 0;
			for (int i = 0; i < ncpu; ++i)
			{
				freqs[i] = 0;
				char path[128];
				std::snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/cpufreq/cpuinfo_max_freq", i);
				FILE *fp = std::fopen(path, "r");
				if (!fp)
				{
					std::snprintf(path, sizeof(path), "/sys/devices/system/cpu/cpu%d/cpufreq/scaling_max_freq", i);
					fp = std::fopen(path, "r");
				}
				if (fp)
				{
					long f = 0;
					if (std::fscanf(fp, "%ld", &f) == 1 && f > 0)
					{
						freqs[i] = f;
						if (f < min_freq) min_freq = f;
						if (f > max_freq) max_freq = f;
						readable++;
					}
					std::fclose(fp);
				}
			}

			t.mTotalOnline = readable;
			if (readable >= 4 && max_freq > min_freq)
			{
				// Select all Big + Prime cores strictly faster than the LITTLE cluster
				for (int i = 0; i < ncpu; ++i)
				{
					if (freqs[i] > min_freq)
					{
						CPU_SET(i, &t.mBigMask);
						t.mBigCount++;
					}
					else if (freqs[i] > 0)
					{
						CPU_SET(i, &t.mLittleMask);
					}
				}
				t.mHeterogeneous = (t.mBigCount >= 2 && t.mBigCount < readable);
			}
			return t;
		}();
		return sTopo;
	}

	static bool ApplyAndroidBigCoreAffinity(int inTotalThreads, uint64 *outPrevLo = nullptr, uint64 *outPrevHi = nullptr)
	{
		if (const char *no_aff = std::getenv("PLAYFORGE_JOLT_NO_AFFINITY"))
			if (std::atoi(no_aff) != 0)
				return false;

		// PlayForge v7-34: Standard profile does not hard-pin the caller/main thread to Big cores (avoids starving render/audio threads).
		// Opt-in via MegaScale profile (approx bit 6) or explicit PLAYFORGE_JOLT_BIG_AFFINITY=1.
		bool allow_pin = (g_playforge_approx_flags.load(std::memory_order_relaxed) & 64) != 0;
		if (!allow_pin)
		{
			if (const char *force_aff = std::getenv("PLAYFORGE_JOLT_BIG_AFFINITY"))
				allow_pin = (std::atoi(force_aff) != 0);
		}
		if (!allow_pin)
			return false;

		const AndroidBigCoreTopology &topo = GetAndroidBigCoreTopology();
		if (!topo.mHeterogeneous || inTotalThreads > topo.mBigCount)
			return false;

		cpu_set_t cur_mask;
		CPU_ZERO(&cur_mask);
		if (sched_getaffinity(0, sizeof(cur_mask), &cur_mask) != 0)
			return false;

		// If caller already restricted affinity to exclude LITTLE cores (e.g. explicit taskset f0 / 80), respect it.
		bool has_little = false;
		bool has_big = false;
		for (int i = 0; i < CPU_SETSIZE; ++i)
		{
			if (!CPU_ISSET(i, &cur_mask))
				continue;
			if (CPU_ISSET(i, &topo.mLittleMask)) has_little = true;
			if (CPU_ISSET(i, &topo.mBigMask)) has_big = true;
		}
		if (!has_little || !has_big)
			return false;

		if (outPrevLo && outPrevHi)
		{
			uint64 lo = 0, hi = 0;
			for (int i = 0; i < 64 && i < CPU_SETSIZE; ++i)
				if (CPU_ISSET(i, &cur_mask)) lo |= (1ULL << i);
			for (int i = 64; i < 128 && i < CPU_SETSIZE; ++i)
				if (CPU_ISSET(i, &cur_mask)) hi |= (1ULL << (i - 64));
			*outPrevLo = lo;
			*outPrevHi = hi;
		}

		// Request full Big+Prime cluster mask; kernel intersects with online/cpuset CPUs and expands as core_ctl brings Big cores online.
		return sched_setaffinity(0, sizeof(topo.mBigMask), &topo.mBigMask) == 0;
	}

	static void RestoreAndroidAffinity(uint64 inPrevLo, uint64 inPrevHi)
	{
		if (inPrevLo == 0 && inPrevHi == 0)
			return;
		cpu_set_t mask;
		CPU_ZERO(&mask);
		for (int i = 0; i < 64 && i < CPU_SETSIZE; ++i)
			if (inPrevLo & (1ULL << i)) CPU_SET(i, &mask);
		for (int i = 64; i < 128 && i < CPU_SETSIZE; ++i)
			if (inPrevHi & (1ULL << (i - 64))) CPU_SET(i, &mask);
		sched_setaffinity(0, sizeof(mask), &mask);
	}
}

uint JobSystemThreadPool::GetWorkerThreadIDs(int32_t *outTids, uint inMaxTids) const
{
	if (!mWorkerTids || !outTids || inMaxTids == 0)
		return 0;
	uint count = 0;
	const uint n = min((uint)mThreads.size(), inMaxTids);
	for (uint i = 0; i < n; ++i)
	{
		int32_t tid = mWorkerTids[i].load(std::memory_order_acquire);
		if (tid > 0)
			outTids[count++] = tid;
	}
	return count;
}

void JobSystemThreadPool::EnsureCurrentThreadBigCoreAffinity() const
{
	ApplyAndroidBigCoreAffinity(int(mThreads.size()) + 1);
}
#endif

void JobSystemThreadPool::Init(uint inMaxJobs, uint inMaxBarriers, int inNumThreads)
{
	JobSystemWithBarrier::Init(inMaxBarriers);

	// Init freelist of jobs
	mJobs.Init(inMaxJobs, inMaxJobs);

	// Init queue
	for (atomic<Job *> &j : mQueue)
		j = nullptr;

	// Start the worker threads
	StartThreads(inNumThreads);
}

JobSystemThreadPool::JobSystemThreadPool(uint inMaxJobs, uint inMaxBarriers, int inNumThreads)
{
	Init(inMaxJobs, inMaxBarriers, inNumThreads);
}

void JobSystemThreadPool::StartThreads([[maybe_unused]] int inNumThreads)
{
#if !defined(JPH_CPU_WASM) || defined(__EMSCRIPTEN_PTHREADS__) // If we're running without threads support we cannot create threads and we ignore the inNumThreads parameter
	// Auto detect number of threads
	if (inNumThreads < 0)
		inNumThreads = thread::hardware_concurrency() - 1;

	// If no threads are requested we're done
	if (inNumThreads == 0)
		return;

	// Don't quit the threads
	mQuit = false;

	// Allocate heads
	mHeads = reinterpret_cast<atomic<uint> *>(Allocate(sizeof(atomic<uint>) * inNumThreads));
	for (int i = 0; i < inNumThreads; ++i)
		mHeads[i] = 0;

#ifdef JPH_PLATFORM_ANDROID
	mWorkerTids = reinterpret_cast<atomic<int32_t> *>(Allocate(sizeof(atomic<int32_t>) * inNumThreads));
	for (int i = 0; i < inNumThreads; ++i)
		mWorkerTids[i] = 0;

	// Pin main thread (and inherited worker threads) to Big+Prime cluster on heterogeneous big.LITTLE Android SoCs
	mSavedMainAffinityLo = 0;
	mSavedMainAffinityHi = 0;
	mRestoredMainAffinity = ApplyAndroidBigCoreAffinity(inNumThreads + 1, &mSavedMainAffinityLo, &mSavedMainAffinityHi);
#endif

	// Start running threads
	JPH_ASSERT(mThreads.empty());
	mThreads.reserve(inNumThreads);
	for (int i = 0; i < inNumThreads; ++i)
		mThreads.emplace_back([this, i] { ThreadMain(i); });
#endif
}

JobSystemThreadPool::~JobSystemThreadPool()
{
	// Stop all worker threads
	StopThreads();
}

void JobSystemThreadPool::StopThreads()
{
	if (mThreads.empty())
		return;

	// Signal threads that we want to stop and wake them up
	mQuit = true;
	mSemaphore.Release((uint)mThreads.size());

	// Wait for all threads to finish
	for (thread &t : mThreads)
		if (t.joinable())
			t.join();

	// Delete all threads
	mThreads.clear();

	// Ensure that there are no lingering jobs in the queue
	for (uint head = 0; head != mTail; ++head)
	{
		// Fetch job
		Job *job_ptr = mQueue[head & (cQueueLength - 1)].exchange(nullptr);
		if (job_ptr != nullptr)
		{
			// And execute it
			job_ptr->Execute();
			job_ptr->Release();
		}
	}

	// Destroy heads and reset tail
	Free(mHeads);
	mHeads = nullptr;
	mTail = 0;

#ifdef JPH_PLATFORM_ANDROID
	if (mWorkerTids)
	{
		Free(mWorkerTids);
		mWorkerTids = nullptr;
	}
	if (mRestoredMainAffinity)
	{
		RestoreAndroidAffinity(mSavedMainAffinityLo, mSavedMainAffinityHi);
		mRestoredMainAffinity = false;
	}
#endif
}

JobHandle JobSystemThreadPool::CreateJob(const char *inJobName, ColorArg inColor, const JobFunction &inJobFunction, uint32 inNumDependencies)
{
	JPH_PROFILE_FUNCTION();

	// Loop until we can get a job from the free list
	uint32 index;
	for (;;)
	{
		index = mJobs.ConstructObject(inJobName, inColor, this, inJobFunction, inNumDependencies);
		if (index != AvailableJobs::cInvalidObjectIndex)
			break;
		JPH_ASSERT(false, "No jobs available!");
		std::this_thread::sleep_for(std::chrono::microseconds(100));
	}
	Job *job = &mJobs.Get(index);

	// Construct handle to keep a reference, the job is queued below and may immediately complete
	JobHandle handle(job);

	// If there are no dependencies, queue the job now
	if (inNumDependencies == 0)
		QueueJob(job);

	// Return the handle
	return handle;
}

void JobSystemThreadPool::FreeJob(Job *inJob)
{
	mJobs.DestructObject(inJob);
}

uint JobSystemThreadPool::GetHead() const
{
	// Find the minimal value across all threads
	uint head = mTail;
	for (size_t i = 0; i < mThreads.size(); ++i)
		head = min(head, mHeads[i].load());
	return head;
}

void JobSystemThreadPool::QueueJobInternal(Job *inJob)
{
	// Add reference to job because we're adding the job to the queue
	inJob->AddRef();

	// Need to read head first because otherwise the tail can already have passed the head
	// We read the head outside of the loop since it involves iterating over all threads and we only need to update
	// it if there's not enough space in the queue.
	uint head = GetHead();

	for (;;)
	{
		// Check if there's space in the queue
		uint old_value = mTail;
		if (old_value - head >= cQueueLength)
		{
			// We calculated the head outside of the loop, update head (and we also need to update tail to prevent it from passing head)
			head = GetHead();
			old_value = mTail;

			// Second check if there's space in the queue
			if (old_value - head >= cQueueLength)
			{
				// Wake up all threads in order to ensure that they can clear any nullptrs they may not have processed yet
				mSemaphore.Release((uint)mThreads.size());

				// Sleep a little (we have to wait for other threads to update their head pointer in order for us to be able to continue)
				std::this_thread::sleep_for(std::chrono::microseconds(100));
				continue;
			}
		}

		// Write the job pointer if the slot is empty
		Job *expected_job = nullptr;
		bool success = mQueue[old_value & (cQueueLength - 1)].compare_exchange_strong(expected_job, inJob);

		// Regardless of who wrote the slot, we will update the tail (if the successful thread got scheduled out
		// after writing the pointer we still want to be able to continue)
		mTail.compare_exchange_strong(old_value, old_value + 1);

		// If we successfully added our job we're done
		if (success)
			break;
	}
}

void JobSystemThreadPool::QueueJob(Job *inJob)
{
	JPH_PROFILE_FUNCTION();

	// If we have no worker threads, we can't queue the job either. We assume in this case that the job will be added to a barrier and that the barrier will execute the job when it's Wait() function is called.
	if (mThreads.empty())
		return;

	// Queue the job
	QueueJobInternal(inJob);

	// Wake up thread
	mSemaphore.Release();
}

void JobSystemThreadPool::QueueJobs(Job **inJobs, uint inNumJobs)
{
	JPH_PROFILE_FUNCTION();

	JPH_ASSERT(inNumJobs > 0);

	// If we have no worker threads, we can't queue the job either. We assume in this case that the job will be added to a barrier and that the barrier will execute the job when it's Wait() function is called.
	if (mThreads.empty())
		return;

	// Queue all jobs
	for (Job **job = inJobs, **job_end = inJobs + inNumJobs; job < job_end; ++job)
		QueueJobInternal(*job);

	// Wake up threads
	mSemaphore.Release(min(inNumJobs, (uint)mThreads.size()));
}

#if defined(JPH_PLATFORM_WINDOWS)

#if !defined(JPH_COMPILER_MINGW) // MinGW doesn't support __try/__except)
	// Sets the current thread name in MSVC debugger
	static void RaiseThreadNameException(const char *inName)
	{
		#pragma pack(push, 8)

		struct THREADNAME_INFO
		{
			DWORD	dwType;			// Must be 0x1000.
			LPCSTR	szName;			// Pointer to name (in user addr space).
			DWORD	dwThreadID;		// Thread ID (-1=caller thread).
			DWORD	dwFlags;		// Reserved for future use, must be zero.
		};

		#pragma pack(pop)

		THREADNAME_INFO info;
		info.dwType = 0x1000;
		info.szName = inName;
		info.dwThreadID = (DWORD)-1;
		info.dwFlags = 0;

		__try
		{
			RaiseException(0x406D1388, 0, sizeof(info) / sizeof(ULONG_PTR), (ULONG_PTR *)&info);
		}
		__except(EXCEPTION_EXECUTE_HANDLER)
		{
		}
	}
#endif // !JPH_COMPILER_MINGW

	static void SetThreadName(const char* inName)
	{
		JPH_SUPPRESS_WARNING_PUSH

		// Suppress casting warning, it's fine here as GetProcAddress doesn't really return a FARPROC
		JPH_CLANG_SUPPRESS_WARNING("-Wcast-function-type") // error : cast from 'FARPROC' (aka 'long long (*)()') to 'SetThreadDescriptionFunc' (aka 'long (*)(void *, const wchar_t *)') converts to incompatible function type
		JPH_CLANG_SUPPRESS_WARNING("-Wcast-function-type-strict") // error : cast from 'FARPROC' (aka 'long long (*)()') to 'SetThreadDescriptionFunc' (aka 'long (*)(void *, const wchar_t *)') converts to incompatible function type
		JPH_MSVC_SUPPRESS_WARNING(4191) // reinterpret_cast' : unsafe conversion from 'FARPROC' to 'SetThreadDescriptionFunc'. Calling this function through the result pointer may cause your program to fail

		using SetThreadDescriptionFunc = HRESULT(WINAPI*)(HANDLE hThread, PCWSTR lpThreadDescription);
		static SetThreadDescriptionFunc SetThreadDescription = reinterpret_cast<SetThreadDescriptionFunc>(GetProcAddress(GetModuleHandleW(L"Kernel32.dll"), "SetThreadDescription"));

		JPH_SUPPRESS_WARNING_POP

		if (SetThreadDescription)
		{
			wchar_t name_buffer[64] = { 0 };
			if (MultiByteToWideChar(CP_UTF8, 0, inName, -1, name_buffer, sizeof(name_buffer) / sizeof(wchar_t) - 1) == 0)
				return;

			SetThreadDescription(GetCurrentThread(), name_buffer);
		}
#if !defined(JPH_COMPILER_MINGW)
		else if (IsDebuggerPresent())
			RaiseThreadNameException(inName);
#endif // !JPH_COMPILER_MINGW
	}
#elif defined(JPH_PLATFORM_LINUX) || defined(JPH_PLATFORM_ANDROID)
	static void SetThreadName(const char *inName)
	{
		JPH_ASSERT(strlen(inName) < 16); // String will be truncated if it is longer
		prctl(PR_SET_NAME, inName, 0, 0, 0);
	}
#endif // JPH_PLATFORM_LINUX || JPH_PLATFORM_ANDROID

void JobSystemThreadPool::ThreadMain(int inThreadIndex)
{
	// Name the thread
	char name[64];
	snprintf(name, sizeof(name), "Worker %d", int(inThreadIndex + 1));

#if defined(JPH_PLATFORM_WINDOWS) || defined(JPH_PLATFORM_LINUX) || defined(JPH_PLATFORM_ANDROID)
	SetThreadName(name);
#endif // JPH_PLATFORM_WINDOWS && !JPH_COMPILER_MINGW

#ifdef JPH_PLATFORM_ANDROID
	ApplyAndroidBigCoreAffinity(int(mThreads.size()) + 1);
	if (mWorkerTids)
		mWorkerTids[inThreadIndex].store(static_cast<int32_t>(syscall(SYS_gettid)), std::memory_order_release);
#endif

	// Enable floating point exceptions
	FPExceptionsEnable enable_exceptions;
	JPH_UNUSED(enable_exceptions);

	JPH_PROFILE_THREAD_START(name);

	// Call the thread init function
	mThreadInitFunction(inThreadIndex);

	atomic<uint> &head = mHeads[inThreadIndex];

	while (!mQuit)
	{
		// Wait for jobs
		mSemaphore.Acquire();

		{
			JPH_PROFILE("Executing Jobs");

			// Loop over the queue
			while (head != mTail)
			{
				// Exchange any job pointer we find with a nullptr
				atomic<Job *> &job = mQueue[head & (cQueueLength - 1)];
				if (job.load() != nullptr)
				{
					Job *job_ptr = job.exchange(nullptr);
					if (job_ptr != nullptr)
					{
						// And execute it
						job_ptr->Execute();
						job_ptr->Release();
					}
				}
				head++;
			}
		}
	}

	// Call the thread exit function
	mThreadExitFunction(inThreadIndex);

	JPH_PROFILE_THREAD_END();
}

JPH_NAMESPACE_END
