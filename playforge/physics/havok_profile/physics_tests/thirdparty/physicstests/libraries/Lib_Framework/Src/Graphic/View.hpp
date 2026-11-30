//-----------------------------------------------------------------------------
/**
	@file		View.hpp

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Basic camera control for rendering

	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _GFX_VIEW_HPP_
#define _GFX_VIEW_HPP_


	
class View
	{
	public:
		//! Factory
		static View* Create( float zoom, float azimuth, float elevation, float dx = 0.0f, float dy = 0.0f, float speed = 1.0f );

		//! Reset to new position
		void SetLocation( float zoom, float azimuth, float elevation, float dx = 0.0f, float dy = 0.0f );

		//! Reset to new speed
		void SetSpeed( float speed );

		//! Set the projection transform
		void SetProjectionMatrix( float fov, int w, int h, float np, float fp ) const;

		//! Set the view transform
		void SetViewMatrix( void ) const;

		//! Handle keyboard events
		void HandleKeyboardEvent( int key, bool bKeyDown, bool bAltDown );

		//! Handle mouse events
		void HandleMouseEvent( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int x, int y );

        const char * getViewSettings() const;

    private:
		//! Private construction
		View( float zoom, float azimuth, float elevation, float dx, float dy, float speed );


		float mZoom;							//!< The distance from the center			
		float mAzimuth;							//!< The azimuth angle
		float mElevation;						//!< The elevation angle
		float mDeltaX;							//!< The offset in x-direction
		float mDeltaY;							//!< The offset in y-direction	
		float mSpeed;							//!< The zoom speed

		int mCursorX, mCursorY;					//!< Cursor reference position
	};



#endif