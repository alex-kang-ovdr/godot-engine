//-----------------------------------------------------------------------------
//  fwMatrix.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "fw.h"
#include "fwInternal.h"


void fwMatrixZero( float out[ 16 ] )
	{
	out[ 0 ] = 0.0f; out[ 4 ] = 0.0f; out[  8 ] = 0.0f; out[ 12 ] = 0.0f; 
	out[ 1 ] = 0.0f; out[ 5 ] = 0.0f; out[  9 ] = 0.0f; out[ 13 ] = 0.0f; 
	out[ 2 ] = 0.0f; out[ 6 ] = 0.0f; out[ 10 ] = 0.0f; out[ 14 ] = 0.0f; 
	out[ 3 ] = 0.0f; out[ 7 ] = 0.0f; out[ 11 ] = 0.0f; out[ 15 ] = 0.0f;
	}


void fwMatrixIdentity( float out[ 16 ] )
	{
	out[ 0 ] = 1.0f; out[ 4 ] = 0.0f; out[  8 ] = 0.0f; out[ 12 ] = 0.0f; 
	out[ 1 ] = 0.0f; out[ 5 ] = 1.0f; out[  9 ] = 0.0f; out[ 13 ] = 0.0f; 
	out[ 2 ] = 0.0f; out[ 6 ] = 0.0f; out[ 10 ] = 1.0f; out[ 14 ] = 0.0f; 
	out[ 3 ] = 0.0f; out[ 7 ] = 0.0f; out[ 11 ] = 0.0f; out[ 15 ] = 1.0f;
	}


void fwMatrixLoad( float out[ 16 ], const float m[ 16 ] )
	{
	memcpy( out, m, 16 * sizeof( float ) );
	}


void fwMatrixScale( float out[ 16 ], const float m[ 16 ], float sx, float sy, float sz )
	{
	float T[ 16 ];
	T[ 0 ] =   sx; T[ 4 ] = 0.0f; T[  8 ] = 0.0f; T[ 12 ] = 0.0f; 
	T[ 1 ] = 0.0f; T[ 5 ] =   sy; T[  9 ] = 0.0f; T[ 13 ] = 0.0f; 
	T[ 2 ] = 0.0f; T[ 6 ] = 0.0f; T[ 10 ] =   sz; T[ 14 ] = 0.0f; 
	T[ 3 ] = 0.0f; T[ 7 ] = 0.0f; T[ 11 ] = 0.0f; T[ 15 ] = 1.0f;

	fwMatrixMult( out, m, T );
	}


void fwMatrixTranslate( float out[ 16 ], const float m[ 16 ], float x, float y, float z )
	{
	float T[ 16 ];
	T[ 0 ] = 1.0f; T[ 4 ] = 0.0f; T[  8 ] = 0.0f; T[ 12 ] =    x; 
	T[ 1 ] = 0.0f; T[ 5 ] = 1.0f; T[  9 ] = 0.0f; T[ 13 ] =    y; 
	T[ 2 ] = 0.0f; T[ 6 ] = 0.0f; T[ 10 ] = 1.0f; T[ 14 ] =    z; 
	T[ 3 ] = 0.0f; T[ 7 ] = 0.0f; T[ 11 ] = 0.0f; T[ 15 ] = 1.0f;

	fwMatrixMult( out, m, T );
	}


void fwMatrixRotateX( float out[ 16 ], const float m[ 16 ], float deg )
	{
	float rad = FW_TO_RAD( deg );

	float s = sinf( rad );
	float c = cosf( rad );


	float T[ 16 ];
	T[ 0 ] = 1.0f; T[ 4 ] = 0.0f; T[  8 ] = 0.0f; T[ 12 ] = 0.0f; 
	T[ 1 ] = 0.0f; T[ 5 ] =    c; T[  9 ] =   -s; T[ 13 ] = 0.0f; 
	T[ 2 ] = 0.0f; T[ 6 ] =    s; T[ 10 ] =    c; T[ 14 ] = 0.0f; 
	T[ 3 ] = 0.0f; T[ 7 ] = 0.0f; T[ 11 ] = 0.0f; T[ 15 ] = 1.0f;

	fwMatrixMult( out, m, T );
	}


void fwMatrixRotateY( float out[ 16 ], const float m[ 16 ], float deg )
	{
	float rad = FW_TO_RAD( deg );

	float s = sinf( rad );
	float c = cosf( rad );


	float T[ 16 ];
	T[ 0 ] =    c; T[ 4 ] = 0.0f; T[  8 ] =    s; T[ 12 ] = 0.0f; 
	T[ 1 ] = 0.0f; T[ 5 ] = 1.0f; T[  9 ] = 0.0f; T[ 13 ] = 0.0f; 
	T[ 2 ] =   -s; T[ 6 ] = 0.0f; T[ 10 ] =    c; T[ 14 ] = 0.0f; 
	T[ 3 ] = 0.0f; T[ 7 ] = 0.0f; T[ 11 ] = 0.0f; T[ 15 ] = 1.0f;

	fwMatrixMult( out, m, T );
	}


void fwMatrixRotateZ( float out[ 16 ], const float m[ 16 ], float deg )
	{
	float rad = FW_TO_RAD( deg );

	float s = sinf( rad );
	float c = cosf( rad );


	float T[ 16 ];
	T[ 0 ] =    c; T[ 4 ] =   -s; T[  8 ] = 0.0f; T[ 12 ] = 0.0f; 
	T[ 1 ] =    s; T[ 5 ] =    c; T[  9 ] = 0.0f; T[ 13 ] = 0.0f; 
	T[ 2 ] = 0.0f; T[ 6 ] = 0.0f; T[ 10 ] = 1.0f; T[ 14 ] = 0.0f; 
	T[ 3 ] = 0.0f; T[ 7 ] = 0.0f; T[ 11 ] = 0.0f; T[ 15 ] = 1.0f;

	fwMatrixMult( out, m, T );
	}


void fwMatrixRotate( float out[ 16 ], const float m[ 16 ], float deg, float x, float y, float z )
	{
	// Normalize axis
	float length = sqrtf( x*x + y*y + z*z );
	assert( length > 0.0f );

	float axis[ 3 ];
	axis[ 0 ] = x / length;
	axis[ 1 ] = y / length;
	axis[ 2 ] = z / length;


	// Get angle in radians
	float rad = FW_TO_RAD( deg );

	float s = sinf( rad );
	float c = cosf( rad );


	// Build rotation matrix
	float ab = axis[ 0 ] * axis[ 1 ] * ( 1.0f - c );
	float bc = axis[ 1 ] * axis[ 2 ] * ( 1.0f - c );
	float ca = axis[ 2 ] * axis[ 0 ] * ( 1.0f - c );
	
	float tx = axis[ 0 ] * axis[ 0 ];
	float ty = axis[ 1 ] * axis[ 1 ];
	float tz = axis[ 2 ] * axis[ 2 ];


	float T[ 16 ];                      
	T[ 0 ] = tx + c * ( 1.0f - tx );  T[ 4 ]  = ab - axis[ 2 ] * s;      T[  8 ] = ca + axis[ 1 ] * s;      T[ 12 ] = 0.0f;
	T[ 1 ] = ab + axis[ 2 ] * s;	  T[ 5 ]  = ty + c * ( 1.0f - ty );	 T[  9 ] = bc - axis[ 0 ] * s;		T[ 13 ] = 0.0f;
	T[ 2 ] = ca - axis[ 1 ] * s;	  T[ 6 ]  = bc + axis[ 0 ] * s;		 T[ 10 ] = tz + c * ( 1.0f - tz );	T[ 14 ] = 0.0f;
	T[ 3 ] = 0.0f;					  T[ 7 ]  = 0.0f;					 T[ 11 ] = 0.0f;					T[ 15 ] = 1.0f;

	fwMatrixMult( out, m, T );
	}


void fwMatrixMult( float out[ 16 ], const float m1[ 16 ], const float m2[ 16 ] )
	{
	// Read 
	float a11 = m1[ 0 ]; float a12 = m1[ 4 ]; float a13 = m1[  8 ]; float a14 = m1[ 12 ];
	float a21 = m1[ 1 ]; float a22 = m1[ 5 ]; float a23 = m1[  9 ]; float a24 = m1[ 13 ];
	float a31 = m1[ 2 ]; float a32 = m1[ 6 ]; float a33 = m1[ 10 ]; float a34 = m1[ 14 ];
	float a41 = m1[ 3 ]; float a42 = m1[ 7 ]; float a43 = m1[ 11 ]; float a44 = m1[ 15 ];

	float b11 = m2[ 0 ]; float b12 = m2[ 4 ]; float b13 = m2[  8 ]; float b14 = m2[ 12 ];  
	float b21 = m2[ 1 ]; float b22 = m2[ 5 ]; float b23 = m2[  9 ]; float b24 = m2[ 13 ];  
	float b31 = m2[ 2 ]; float b32 = m2[ 6 ]; float b33 = m2[ 10 ]; float b34 = m2[ 14 ];  
	float b41 = m2[ 3 ]; float b42 = m2[ 7 ]; float b43 = m2[ 11 ]; float b44 = m2[ 15 ];

	// Write
	out[ 0 ]  = a11 * b11 + a12 * b21 + a13 * b31 + a14 * b41;
	out[ 1 ]  = a21 * b11 + a22 * b21 + a23 * b31 + a24 * b41; 
	out[ 2 ]  = a31 * b11 + a32 * b21 + a33 * b31 + a34 * b41; 
	out[ 3 ]  = a41 * b11 + a42 * b21 + a43 * b31 + a44 * b41; 

	out[ 4 ]  = a11 * b12 + a12 * b22 + a13 * b32 + a14 * b42; 
	out[ 5 ]  = a21 * b12 + a22 * b22 + a23 * b32 + a24 * b42; 
	out[ 6 ]  = a31 * b12 + a32 * b22 + a33 * b32 + a34 * b42; 
	out[ 7 ]  = a41 * b12 + a42 * b22 + a43 * b32 + a44 * b42; 

	out[  8 ] = a11 * b13 + a12 * b23 + a13 * b33 + a14 * b43;
	out[  9 ] = a21 * b13 + a22 * b23 + a23 * b33 + a24 * b43;
	out[ 10 ] = a31 * b13 + a32 * b23 + a33 * b33 + a34 * b43;
	out[ 11 ] = a41 * b13 + a42 * b23 + a43 * b33 + a44 * b43;

	out[ 12 ] = a11 * b14 + a12 * b24 + a13 * b34 + a14 * b44;
	out[ 13 ] = a21 * b14 + a22 * b24 + a23 * b34 + a24 * b44;
	out[ 14 ] = a31 * b14 + a32 * b24 + a33 * b34 + a34 * b44;
	out[ 15 ] = a41 * b14 + a42 * b24 + a43 * b34 + a44 * b44;
	}
