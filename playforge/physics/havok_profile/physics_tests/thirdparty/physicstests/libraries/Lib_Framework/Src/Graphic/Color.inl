//-----------------------------------------------------------------------------
//  Color.inl
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------


inline
Color::Color( void )
	{

	}


inline
Color::Color( const float* c )
	: r( c[0] )
	, g( c[1] )
	, b( c[2] )
	, a( c[3] )
	{
	}


inline
Color::Color( float x1, float x2, float x3, float x4 )
	: r( x1 )
	, g( x2 )
	, b( x3 )
	, a( x4 )
	{
	}


inline
Color::operator float*( void )
	{
	return &r;
	}


inline
Color::operator const float*( void ) const
	{
	return &r;
	}
