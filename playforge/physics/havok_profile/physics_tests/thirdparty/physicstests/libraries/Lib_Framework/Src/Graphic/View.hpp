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

		//! Advance free-fly WASD/EC camera movement using wall-clock dt
		void Update( void );

		//! Handle keyboard events
		void HandleKeyboardEvent( int key, bool bKeyDown, bool bAltDown );

		//! Handle mouse events
		void HandleMouseEvent( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int x, int y );

        const char * getViewSettings() const;

    private:
		//! Private construction
		View( float zoom, float azimuth, float elevation, float dx, float dy, float speed );

		void ComputeBasis( float outRight[3], float outUp[3], float outForward[3] ) const;

		float mZoom;							//!< Reference orbit distance
		float mAzimuth;							//!< The azimuth angle (deg)
		float mElevation;						//!< The elevation angle (deg)
		float mDeltaX;							//!< Legacy offset in x-direction
		float mDeltaY;							//!< Legacy offset in y-direction
		float mSpeed;							//!< The zoom speed

		float mPosX, mPosY, mPosZ;				//!< World-space camera eye position
		float mFlySpeed;						//!< Free-fly movement speed (units/sec)
		long long mLastUpdateTicks;				//!< QPC timestamp for smooth fly update
		long long mQpcFreq;						//!< QPC frequency

		int mCursorX, mCursorY;					//!< Cursor reference position
		bool mHasCursor;
		bool mPrevLButton;
		bool mPrevMButton;
		bool mPrevRButton;

		bool mKeyW, mKeyA, mKeyS, mKeyD, mKeyQ, mKeyE;
	};



#endif