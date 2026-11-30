//-----------------------------------------------------------------------------
/**
	@file		Font.hpp

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Basic text rendering

	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _GFX_FONT_HPP_
#define _GFX_FONT_HPP_


#include "Graphic/Color.hpp"


class Font
	{
	public:
		//! Factory
		static Font* Create( const char* name, int height );

		//! Destruction
		virtual ~Font( void );

		//! Draw text
		void Draw( int x, int y, const Color& color, const char* text ) const;

	private:
		//! Private construction
		Font( void );

		int mBase;				
	};



#endif