//-----------------------------------------------------------------------------
//  View.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "Graphic/View.hpp"
#include "Graphic/Environment.hpp"
#include <cmath>
#include <iomanip>
#include <sstream>

static const float kViewDegToRad = 3.14159265358979323846f / 180.0f;

static float ClampFloat( float v, float lo, float hi )
	{
	return ( v < lo ) ? lo : ( ( v > hi ) ? hi : v );
	}


View* View::Create( float zoom, float azimuth, float elevation, float dx, float dy, float speed )
	{
	return new View( zoom, azimuth, elevation, dx, dy, speed );
	}


View::View( float zoom, float azimuth, float elevation, float dx, float dy, float speed )
	: mZoom( zoom )
	, mAzimuth( azimuth )
	, mElevation( elevation )
	, mDeltaX( dx )
	, mDeltaY( dy )
	, mSpeed( speed )
	, mPosX( 0.0f )
	, mPosY( 0.0f )
	, mPosZ( 0.0f )
	, mFlySpeed( 24.0f )
	, mLastUpdateTicks( 0 )
	, mQpcFreq( 1 )
	, mCursorX( 0 )
	, mCursorY( 0 )
	, mHasCursor( false )
	, mPrevLButton( false )
	, mPrevMButton( false )
	, mPrevRButton( false )
	, mKeyW( false )
	, mKeyA( false )
	, mKeyS( false )
	, mKeyD( false )
	, mKeyQ( false )
	, mKeyE( false )
	{
	LARGE_INTEGER freq, now;
	QueryPerformanceFrequency( &freq );
	QueryPerformanceCounter( &now );
	mQpcFreq = ( freq.QuadPart > 0 ) ? freq.QuadPart : 1;
	mLastUpdateTicks = now.QuadPart;

	SetLocation( zoom, azimuth, elevation, dx, dy );
	}


void View::ComputeBasis( float outRight[3], float outUp[3], float outForward[3] ) const
	{
	const float az = mAzimuth * kViewDegToRad;
	const float el = mElevation * kViewDegToRad;
	const float cAz = std::cos( az );
	const float sAz = std::sin( az );
	const float cEl = std::cos( el );
	const float sEl = std::sin( el );

	// Rows of R = Rx(el) * Ry(-az):
	// Row 0 = Right, Row 1 = Up, Row 2 = Back (-Forward)
	outRight[0]   =  cAz;
	outRight[1]   =  0.0f;
	outRight[2]   = -sAz;

	outUp[0]      = -sEl * sAz;
	outUp[1]      =  cEl;
	outUp[2]      = -sEl * cAz;

	outForward[0] = -cEl * sAz;
	outForward[1] = -sEl;
	outForward[2] = -cEl * cAz;
	}


void View::SetLocation( float zoom, float azimuth, float elevation, float dx, float dy )
	{
	mZoom      = zoom;
	mAzimuth   = azimuth;
	mElevation = elevation;
	mDeltaX    = dx;
	mDeltaY    = dy;

	float right[3], up[3], fwd[3];
	ComputeBasis( right, up, fwd );

	// Exact world-space eye position matching legacy T(-dx, -dy, -zoom) * Rx(el) * Ry(-az)
	mPosX = right[0] * dx + up[0] * dy - fwd[0] * zoom;
	mPosY = right[1] * dx + up[1] * dy - fwd[1] * zoom;
	mPosZ = right[2] * dx + up[2] * dy - fwd[2] * zoom;

	mFlySpeed = ClampFloat( std::fabs( zoom ) * 0.65f, 12.0f, 120.0f );
	mHasCursor = false;
	}


void View::SetSpeed( float speed )
	{
	mSpeed = speed;
	}


void View::SetProjectionMatrix( float fov, int w, int h, float np, float fp ) const
	{
	if ( h <= 0 ) h = 1;
	glViewport( 0, 0, w, h );

	glMatrixMode( GL_PROJECTION );
	glLoadIdentity();

	float ar = static_cast<float>( w ) / static_cast<float>( h );
	gluPerspective( fov, ar, np, fp );

	glMatrixMode( GL_MODELVIEW );
	}


void View::SetViewMatrix( void ) const
	{
	glLoadIdentity();

	glRotatef( mElevation, 1.0f, 0.0f, 0.0f );
	glRotatef( -mAzimuth, 0.0f, 1.0f, 0.0f );
	glTranslatef( -mPosX, -mPosY, -mPosZ );
	}


void View::Update( void )
	{
	LARGE_INTEGER now;
	QueryPerformanceCounter( &now );
	double dt = static_cast<double>( now.QuadPart - mLastUpdateTicks ) / static_cast<double>( mQpcFreq );
	mLastUpdateTicks = now.QuadPart;
	if ( dt <= 0.0 ) return;
	if ( dt > 0.05 ) dt = 0.05;

	if ( ( GetKeyState( VK_CONTROL ) & 0x8000 ) != 0 )
		return;

	float moveFwd   = ( mKeyW ? 1.0f : 0.0f ) - ( mKeyS ? 1.0f : 0.0f );
	float moveRight = ( mKeyD ? 1.0f : 0.0f ) - ( mKeyA ? 1.0f : 0.0f );
	float moveUp    = ( mKeyE ? 1.0f : 0.0f ) - ( mKeyQ ? 1.0f : 0.0f );

	if ( moveFwd == 0.0f && moveRight == 0.0f && moveUp == 0.0f )
		return;

	float right[3], up[3], fwd[3];
	ComputeBasis( right, up, fwd );

	float vx = fwd[0] * moveFwd + right[0] * moveRight;
	float vy = fwd[1] * moveFwd + right[1] * moveRight + moveUp;
	float vz = fwd[2] * moveFwd + right[2] * moveRight;

	const float len = std::sqrt( vx * vx + vy * vy + vz * vz );
	if ( len > 1e-6f )
		{
		const bool shiftDown = ( GetKeyState( VK_SHIFT ) & 0x8000 ) != 0;
		const float step = mFlySpeed * ( shiftDown ? 2.5f : 1.0f ) * static_cast<float>( dt );
		const float invLen = step / len;
		mPosX += vx * invLen;
		mPosY += vy * invLen;
		mPosZ += vz * invLen;
		}
	}


void View::HandleKeyboardEvent( int key, bool bKeyDown, bool bAltDown )
	{
	(void)bAltDown;
	if ( key == 'W' ) mKeyW = bKeyDown;
	else if ( key == 'A' ) mKeyA = bKeyDown;
	else if ( key == 'S' ) mKeyS = bKeyDown;
	else if ( key == 'D' ) mKeyD = bKeyDown;
	else if ( key == 'Q' ) mKeyQ = bKeyDown;
	else if ( key == 'E' ) mKeyE = bKeyDown;
	}


void View::HandleMouseEvent( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int x, int y )
	{
	const bool bAltDown = ( GetKeyState( VK_MENU ) & 0x8000 ) != 0;

	// Avoid first-frame jump when button press starts
	const bool lJustPressed = bLButtonDown && !mPrevLButton;
	const bool mJustPressed = bMButtonDown && !mPrevMButton;
	const bool rJustPressed = bRButtonDown && !mPrevRButton;
	if ( !mHasCursor || lJustPressed || mJustPressed || rJustPressed )
		{
		mCursorX = x;
		mCursorY = y;
		mHasCursor = true;
		}

	const float dx = static_cast<float>( x - mCursorX );
	const float dy = static_cast<float>( y - mCursorY );

	if ( bLButtonDown && !lJustPressed )
		{
		if ( bAltDown )
			{
			// Alt + LMB drag: orbit around look target
			float right[3], up[3], fwd[3];
			ComputeBasis( right, up, fwd );
			const float orbitDist = ClampFloat( mZoom, 5.0f, 300.0f );
			const float tx = mPosX + fwd[0] * orbitDist;
			const float ty = mPosY + fwd[1] * orbitDist;
			const float tz = mPosZ + fwd[2] * orbitDist;

			mAzimuth   -= 0.30f * dx;
			mElevation  = ClampFloat( mElevation + 0.30f * dy, -89.0f, 89.0f );

			ComputeBasis( right, up, fwd );
			mPosX = tx - fwd[0] * orbitDist;
			mPosY = ty - fwd[1] * orbitDist;
			mPosZ = tz - fwd[2] * orbitDist;
			}
		else
			{
			// Direct LMB drag: smooth fly-camera rotation (yaw/pitch)
			mAzimuth   -= 0.25f * dx;
			mElevation  = ClampFloat( mElevation + 0.25f * dy, -89.0f, 89.0f );
			}
		}

	if ( ( bMButtonDown && !mJustPressed ) || ( bAltDown && bRButtonDown && !rJustPressed ) )
		{
		// MMB drag or Alt+RMB drag: pan camera along view Right / Up
		float right[3], up[3], fwd[3];
		ComputeBasis( right, up, fwd );
		const float panScale = ClampFloat( mFlySpeed * 0.004f, 0.03f, 0.35f );
		mPosX += ( -right[0] * dx + up[0] * dy ) * panScale;
		mPosY += ( -right[1] * dx + up[1] * dy ) * panScale;
		mPosZ += ( -right[2] * dx + up[2] * dy ) * panScale;
		}

	if ( nMouseWheelDelta != 0 )
		{
		// Mouse wheel: dolly forward/backward along camera forward vector
		float right[3], up[3], fwd[3];
		ComputeBasis( right, up, fwd );
		const float dolly = mSpeed * ClampFloat( mFlySpeed * 0.14f, 1.5f, 14.0f ) * static_cast<float>( nMouseWheelDelta );
		mPosX += fwd[0] * dolly;
		mPosY += fwd[1] * dolly;
		mPosZ += fwd[2] * dolly;
		}

	mCursorX = x;
	mCursorY = y;
	mPrevLButton = bLButtonDown;
	mPrevMButton = bMButtonDown;
	mPrevRButton = bRButtonDown;
	}

const char * View::getViewSettings() const
{
    std::ostringstream oss;
    oss << std::fixed << std::setprecision( 1 )
        << "view: Pos(" << mPosX << ", " << mPosY << ", " << mPosZ << ")"
        << " AZ:" << mAzimuth
        << " EL:" << mElevation;

    static std::string res;
    res = oss.str();
    return res.c_str();
}
