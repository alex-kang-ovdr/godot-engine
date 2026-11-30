//-----------------------------------------------------------------------------
//  View.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "Graphic/View.hpp"
#include "Graphic/Environment.hpp"
#include <sstream>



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
	{
	POINT p;
	GetCursorPos( &p );

	mCursorX = p.x;
	mCursorY = p.y;
	}


void View::SetLocation( float zoom, float azimuth, float elevation, float dx, float dy )
	{
	mZoom      = zoom;
	mAzimuth   = azimuth;
	mElevation = elevation;
	mDeltaX    = dx;
	mDeltaY    = dy;
	
	POINT p;
	GetCursorPos( &p );

	mCursorX = p.x;
	mCursorY = p.y;
	}


void View::SetSpeed( float speed )
	{
	mSpeed = speed;
	}


void View::SetProjectionMatrix( float fov, int w, int h, float np, float fp ) const
	{
	// Set viewport and projection matrix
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

	glTranslatef( -mDeltaX, -mDeltaY, -mZoom );
	glRotatef( mElevation, 1.0f, 0.0f, 0.0f );
	glRotatef( -mAzimuth, 0.0f, 1.0f, 0.0f );
	}


void View::HandleKeyboardEvent( int key, bool bKeyDown, bool bAltDown )
	{
	// Currently empty...
	}


void View::HandleMouseEvent( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int x, int y )
	{
	bool bAltDown  = GetKeyState( VK_MENU ) & 0x80 ? true : false;
	bool bCtrlDown = GetKeyState( VK_CONTROL ) & 0x80 ? true : false;

	if ( bAltDown )
		{
		float dx = 0.05f * ( x - mCursorX );
		float dy = 0.05f * ( y - mCursorY );

		if ( bLButtonDown )
			{
			mElevation += 1.5f * dy;
			mAzimuth   -= 1.5f * dx;
			}

		if ( bRButtonDown )
			{
			mDeltaX -= 0.5f * dx;
			mDeltaY += 0.5f * dy;
			}

		mZoom -= mSpeed * nMouseWheelDelta;
		}

	// Set new cursor position
	mCursorX = x;
	mCursorY = y;
	}

const char * View::getViewSettings() const
{

    std::ostringstream oss;
	oss << "view settings: (Z:" <<  mZoom
        << " AZ:"               <<  mAzimuth
        << " EL:"               << mElevation
        << " dX:"               << mDeltaX
        << " dY:"               << mDeltaY
		<< ")" ;    

	// TODO: Is this safe...?
	static std::string res;

	res = oss.str();
	return res.c_str();
}
