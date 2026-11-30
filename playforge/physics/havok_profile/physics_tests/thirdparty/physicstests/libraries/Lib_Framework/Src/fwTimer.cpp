//-----------------------------------------------------------------------------
//  fwTimer.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "fw.h"
#include "fwInternal.h"



fwTimer::fwTimer( void )
    {
    m_UsingQPF         = false;
    m_TimerStopped     = true;
    m_QPFTicksPerSec  = 0;

    m_StopTime        = 0;
    m_LastElapsedTime = 0;
    m_BaseTime        = 0;

    // Use QueryPerformanceFrequency() to get frequency of timer.  
    LARGE_INTEGER qwTicksPerSec;
    m_UsingQPF = (bool)( QueryPerformanceFrequency( &qwTicksPerSec ) != 0 );
    m_QPFTicksPerSec = qwTicksPerSec.QuadPart;
    }


void fwTimer::Reset( void )
    {
    if ( !m_UsingQPF )
        return;

    // Get either the current time or the stop time
    LARGE_INTEGER qwTime;
    if ( m_StopTime != 0 )
        qwTime.QuadPart = m_StopTime;
    else
        QueryPerformanceCounter( &qwTime );

    m_BaseTime        = qwTime.QuadPart;
    m_LastElapsedTime = qwTime.QuadPart;
    m_StopTime        = 0;
    m_TimerStopped    = false;
    }


void fwTimer::Start( void )
    {
    if ( !m_UsingQPF )
        return;

    // Get the current time
    LARGE_INTEGER qwTime;
    QueryPerformanceCounter( &qwTime );

    if ( m_TimerStopped )
        m_BaseTime += qwTime.QuadPart - m_StopTime;

    m_LastElapsedTime = qwTime.QuadPart;
	m_StopTime = 0;
    m_TimerStopped = false;
    }


void fwTimer::Stop( void )
    {
    if ( !m_UsingQPF )
        return;

    if ( !m_TimerStopped )
        {
        // Get either the current time or the stop time
        LARGE_INTEGER qwTime;
        if ( m_StopTime != 0 )
            qwTime.QuadPart = m_StopTime;
        else
            QueryPerformanceCounter( &qwTime );

        m_StopTime = qwTime.QuadPart;
        m_LastElapsedTime = qwTime.QuadPart;
        m_TimerStopped = true;
        }
    }


void fwTimer::Advance( double dt )
	{
	if ( !m_UsingQPF )
        return;

	m_StopTime += (LONG64)(dt * (double)m_QPFTicksPerSec);
	}


double fwTimer::GetAbsoluteTime( void )
    {
    if ( !m_UsingQPF )
        return -1.0;

    // Get either the current time or the stop time
    LARGE_INTEGER qwTime;
    if ( m_StopTime != 0 )
        qwTime.QuadPart = m_StopTime;
    else
        QueryPerformanceCounter( &qwTime );

    return qwTime.QuadPart / (double)m_QPFTicksPerSec;
    }


double fwTimer::GetTime( void )
    {
    if ( !m_UsingQPF )
        return -1.0;

    // Get either the current time or the stop time
    LARGE_INTEGER qwTime;
    if ( m_StopTime != 0 )
        qwTime.QuadPart = m_StopTime;
    else
        QueryPerformanceCounter( &qwTime );

    return (double)( qwTime.QuadPart - m_BaseTime ) / (double)m_QPFTicksPerSec;;
    }


double fwTimer::GetElapsedTime( void ) 
    {
    if ( !m_UsingQPF )
        return -1.0;

    // Get either the current time or the stop time
    LARGE_INTEGER qwTime;
    if ( m_StopTime != 0 )
        qwTime.QuadPart = m_StopTime;
    else
        QueryPerformanceCounter( &qwTime );

    double fElapsedTime = (double)( qwTime.QuadPart - m_LastElapsedTime ) / (double)m_QPFTicksPerSec;
    m_LastElapsedTime = qwTime.QuadPart;

    return fElapsedTime;
    }


bool fwTimer::IsStopped( void ) 
    {
    return m_TimerStopped;
    }


fwTimer& fwGetGlobalTimer( void )
	{
	static fwTimer timer;

	return timer;
	}




void fwStartTimer( void )
	{
	assert( fwGetGlobalTimer().IsStopped() );
	fwGetGlobalTimer().Start();
	}


void fwStopTimer( void )
	{
	assert( !fwGetGlobalTimer().IsStopped() );
	fwGetGlobalTimer().Stop();
	}


void fwStepTimer( float dt )
	{
	assert( fwGetGlobalTimer().IsStopped() );
	fwGetGlobalTimer().Advance( dt );
	}


bool fwIsTimerStopped( void )
	{
	return fwGetGlobalTimer().IsStopped();
	}

	
