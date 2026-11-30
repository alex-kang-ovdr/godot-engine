#include <Benchmarks/pbClock.h>
#include <time.h>

pbTicks pbSystemClock::getTicks(void)
{
	struct timespec ts{};
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return static_cast<pbTicks>(ts.tv_sec) * 1000000000LL + static_cast<pbTicks>(ts.tv_nsec);
}

pbTicks pbSystemClock::getTicksPerSecond(void)
{
	return 1000000000LL;
}

double pbSystemClock::ticksToSeconds(pbTicks ticks)
{
	return static_cast<double>(ticks) * 1e-9;
}

double pbSystemClock::ticksToMilliSeconds(pbTicks ticks)
{
	return static_cast<double>(ticks) * 1e-6;
}
