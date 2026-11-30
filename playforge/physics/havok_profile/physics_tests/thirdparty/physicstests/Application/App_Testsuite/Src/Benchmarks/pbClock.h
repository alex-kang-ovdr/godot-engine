
#ifndef _PB_SYSTEM_CLOCK_
#define _PB_SYSTEM_CLOCK_



//--------------------------
// System clock
//--------------------------
typedef __int64	pbTicks;

class pbSystemClock
	{
	public:
		//! The current tick counter
		static pbTicks getTicks( void );

		//! Number of ticks that elapse per second
		static pbTicks getTicksPerSecond( void );

		//! Convert ticks to seconds
		static double ticksToSeconds( pbTicks ticks );

		//! Convert ticks to milliseconds
		static double ticksToMilliSeconds( pbTicks ticks );

	};

#endif

