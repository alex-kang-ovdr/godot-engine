//-----------------------------------------------------------------------------
/**
	@file		fw_internal.h

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Internal interface.

	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _FW_INTERNAL_H_
#define _FW_INTERNAL_H_



#ifndef STRICT
#  define STRICT
#endif 
#ifndef VC_EXTRALEAN
#  define VC_EXTRALEAN
#endif
#ifndef NOMINMAX
#  define NOMINMAX
#endif
#ifndef WINVER
#  define WINVER         0x0410
#endif
#ifndef _WIN32_WINDOWS
#  define _WIN32_WINDOWS 0x0410 
#endif
#ifndef _WIN32_WINNT
#  define _WIN32_WINNT   0x0500 
#endif

#include <windows.h>

#include <stdio.h>
#include <math.h>
#include <assert.h>




//--------------------------
// Internal visualization
//--------------------------
void fwInitRender( void );
void fwExitRender( void );

void fwBeginFrame( float dt, float t );
void fwEndFrame( float dt, float t );

void fwViewResize( int w, int h );
void fwViewHandleKeyboardEvent( int key, bool bKeyDown, bool bAltDown );
void fwViewHandleMouseEvent( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int x, int y );



//--------------------------
// Internal memory 
//--------------------------
void* fwAlloc( size_t bytes );
void fwFree( void* address );

void* fwStackAlloc( size_t bytes );
void fwStackFree( void* address );



//--------------------------
// Internal timer 
//--------------------------
typedef __int64 fwTicks;

class fwTimer
	{
	public:
		// Construction
		fwTimer( void );

		// Interface
		void Reset( void ); 
		void Start( void ); 
		void Stop( void );  

		void Advance( double dt );

		double GetAbsoluteTime( void ); 
		double GetTime( void ); 
		double GetElapsedTime( void ); 

		bool IsStopped( void ); 

	protected:
		bool   m_UsingQPF;
		bool   m_TimerStopped;

		fwTicks m_QPFTicksPerSec;
		fwTicks m_StopTime;
		fwTicks m_LastElapsedTime;
		fwTicks m_BaseTime;

	};


fwTimer& fwGetGlobalTimer( void );



#endif