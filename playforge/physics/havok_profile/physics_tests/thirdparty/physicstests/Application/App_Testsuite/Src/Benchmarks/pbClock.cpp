

#include "pbClock.h"
#include <Windows.h>


//--------------------------
// System clock
//--------------------------
pbTicks pbSystemClock::getTicks( void )
	{
	pbTicks ticks;

	__asm 
		{
		push ebx
		pop  ebx
		rdtsc
		mov dword ptr[   ticks   ], eax
		mov dword ptr[ ticks + 4 ], edx
		}

	return ticks;
	}


pbTicks pbSystemClock::getTicksPerSecond( void )
	{
	static pbTicks freq = 0;

	if( freq == 0 )
		{
		pbTicks ticks;
		pbTicks qticks;
		pbTicks ticks2;
		pbTicks qticks2;

		double minFactor = 1.0e6;

		// We take the minimum value because Sleep() sleeps for at least the specified time
		for ( int iter = 0; iter < 10; ++iter )
			{
			ticks = getTicks();
			QueryPerformanceCounter( (LARGE_INTEGER*)&qticks );

			volatile int x = 1;
			for ( int j = 0; j < 5000; ++j )
				{
				x += x*x;
				}

			ticks2 = getTicks();
			QueryPerformanceCounter( (LARGE_INTEGER*)&qticks2 );

			// We assume that this is fixed & regular 
			QueryPerformanceFrequency( (LARGE_INTEGER*)&freq );

			// Work our calibration factor
			pbTicks diff = ticks2 - ticks;
			pbTicks qdiff = qticks2 - qticks;

			double factor = double( diff ) / double( qdiff );

			// Is this smaller?
			if ( factor < minFactor )
				{
				minFactor = factor;
				}
			}

		freq = pbTicks( minFactor * freq );
		}

	return freq;
	}


double pbSystemClock::ticksToSeconds( pbTicks ticks )
	{
	return double( ticks ) / double( getTicksPerSecond() );
	}


double pbSystemClock::ticksToMilliSeconds( pbTicks ticks )
	{
	return double( ticks ) / double( getTicksPerSecond() ) * 1000;
	}
