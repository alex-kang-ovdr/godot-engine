//-----------------------------------------------------------------------------
/**
	@file		Color.hpp

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Basic color type and operations

	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _GFX_COLOR_HPP_
#define _GFX_COLOR_HPP_


class Color
	{
	public:
		// Attributes
		float r, g, b, a;

		// Construction
		Color( void );
		Color( const float* c );
		Color( float r, float g, float b, float a = 1.0f );
			
		// Conversion
		operator float*( void );
		operator const float*( void ) const;
			
		// Special colors
		static const Color kWhite;
		static const Color kGray;
		static const Color kBlack;

		static const Color kRed;
		static const Color kGreen;
		static const Color kBlue;

		static const Color kYellow;
	};




#include "Graphic/Color.inl"


#endif