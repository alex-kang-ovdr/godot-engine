#include <Benchmarks/pbClock.h>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <Windows.h>

// x64-safe high-resolution timer replacing 32-bit inline __asm rdtsc
pbTicks pbSystemClock::getTicks(void)
{
	LARGE_INTEGER counter;
	QueryPerformanceCounter(&counter);
	return static_cast<pbTicks>(counter.QuadPart);
}

pbTicks pbSystemClock::getTicksPerSecond(void)
{
	static pbTicks freq = 0;
	if (freq == 0)
	{
		LARGE_INTEGER f;
		QueryPerformanceFrequency(&f);
		freq = static_cast<pbTicks>(f.QuadPart);
	}
	return freq;
}

double pbSystemClock::ticksToSeconds(pbTicks ticks)
{
	return static_cast<double>(ticks) / static_cast<double>(getTicksPerSecond());
}

double pbSystemClock::ticksToMilliSeconds(pbTicks ticks)
{
	return (static_cast<double>(ticks) / static_cast<double>(getTicksPerSecond())) * 1000.0;
}
