//-----------------------------------------------------------------------------
/**
	@file		fw.h

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Basic type definitions.

	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _FW_H_
#define _FW_H_


//--------------------------
// Simulation
//--------------------------
void fwInit( void );
void fwSimulationLoop( void );

void fwStartTimer( void );
void fwStopTimer( void );
void fwStepTimer( float dt );
bool fwIsTimerStopped( void );



//--------------------------
// Callback functions
//--------------------------
typedef void ( *fwUpdateCallback )( float, float );
typedef void ( *fwRenderCallback )( float, float );

typedef void ( *fwKeyboardCallback )( int, bool, bool );
typedef void ( *fwMouseCallback )( bool, bool, bool, int, int, int );

void fwUpdateFunc( fwUpdateCallback OnUpdate );
void fwRenderFunc( fwRenderCallback OnRender );
void fwKeyboardFunc( fwKeyboardCallback OnKeyboardEvent );
void fwMouseFunc( fwMouseCallback OnMouseEvent );



//--------------------------
// Visualization
//--------------------------
#define FW_PI    ( (float)  3.141592654f )

#define FW_TO_RAD( degree ) ( ( degree ) * ( FW_PI / 180.0f ) )
#define FW_TO_DEG( radian ) ( ( radian ) * ( 180.0f / FW_PI ) )


static const float FW_COLOR_WHITE[]	= { 1.0f, 1.0f, 1.0f, 1.0f };
static const float FW_COLOR_GRAY[]	= { 0.5f, 0.5f, 0.5f, 1.0f };
static const float FW_COLOR_BLACK[]	= { 0.0f, 0.0f, 0.0f, 1.0f };

static const float FW_COLOR_RED[]		= { 1.0f, 0.0f, 0.0f, 1.0f };
static const float FW_COLOR_DARK_RED[] = { 0.4f, 0.0f, 0.0f, 1.0f };
static const float FW_COLOR_GREEN[]	= { 0.0f, 1.0f, 0.0f, 1.0f };
static const float FW_COLOR_DARK_GREEN[] = { 0.0f, 0.4f, 0.0f, 1.0f };
static const float FW_COLOR_BLUE[]	= { 0.0f, 0.0f, 1.0f, 1.0f };
static const float FW_COLOR_DARK_BLUE[] = { 0.0f, 0.0f, 0.4f, 1.0f };

static const float FW_COLOR_YELLOW[]	= { 1.0f, 1.0f, 0.0f, 1.0f };
static const float FW_COLOR_CYAN[]	= { 0.0f, 1.0f, 1.0f, 1.0f };
static const float FW_COLOR_PURPLE[]	= { 1.0f, 0.0f, 1.0f, 1.0f };



void fwEnableGrid( bool bEnable );

void fwSetViewSpeed( float speed );
void fwSetViewLocation( float zoom, float azimuth, float elevation, float dx = 0.0f, float dy = 0.0f );

void fwDrawText( int x, int y, const float color[ 4 ], const char* pFormat, ... );

void fwDrawPoint( const float color[ 4 ], const float* position );
void fwDrawLine( const float color[ 4 ], const float* origin, const float* end );

void fwDrawPlane( const float matrix[ 16 ], const float color[ 4 ], float extent );
void fwDrawBox( const float matrix[ 16 ], const float color[ 4 ], float ex, float ey, float ez );
void fwDrawSphere( const float matrix[ 16 ], const float color[ 4 ], float radius );
void fwDrawCapsule( const float matrix[ 16 ], const float color[ 4 ], float radius, float height );
void fwDrawCylinder( const float matrix[ 16 ], const float color[ 4 ], float radius, float height );
void fwDrawCone( const float matrix[ 16 ], const float color[ 4 ], float radius, float height );
void fwDrawMesh( const float matrix[ 16 ], const float color[ 4 ], int vertex_count, const float* vertices, const float* normals, int index_count, const unsigned int* indices );
void fwDrawCircle( const float matrix[ 16 ], const float color[ 4 ], float radius);
void fwDrawWedge( const float matrix[ 16 ], const float color[ 4 ], float width, float breadth, float height);

void fwMatrixZero( float out[ 16 ] );
void fwMatrixIdentity( float out[ 16 ] );
void fwMatrixLoad( float out[ 16 ], const float m[ 16 ] );
void fwMatrixMult( float out[ 16 ], const float m1[ 16 ], const float m2[ 16 ] );

void fwMatrixScale( float out[ 16 ], const float m[ 16 ], float sx, float sy, float sz );
void fwMatrixTranslate( float out[ 16 ], const float m[ 16 ], float x, float y, float z );
void fwMatrixRotateX( float out[ 16 ], const float m[ 16 ], float deg );
void fwMatrixRotateY( float out[ 16 ], const float m[ 16 ], float deg );
void fwMatrixRotateZ( float out[ 16 ], const float m[ 16 ], float deg );
void fwMatrixRotate( float out[ 16 ], const float m[ 16 ], float deg, float x, float y, float z );



//--------------------------
// Timer
//--------------------------
void fwStartTimer( void );
void fwStopTimer( void );
void fwStepTimer( float dt );
bool fwIsTimerStopped( void );




#endif
