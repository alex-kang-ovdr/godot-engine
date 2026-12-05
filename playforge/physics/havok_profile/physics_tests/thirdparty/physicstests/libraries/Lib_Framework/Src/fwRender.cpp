//-----------------------------------------------------------------------------
//  fwRender.cpp
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "fw.h"
#include "fwInternal.h"

#include "Graphic/Environment.hpp"
#include "Graphic/View.hpp"
#include "Graphic/Font.hpp"
#include "Graphic/Material.hpp"
#include "Graphic/Geometry.hpp"


#define FW_VIEW_ZOOM			(float)( 40.0f )
#define FW_VIEW_AZIMUTH		(float)( 45.0f )
#define FW_VIEW_ELEVATION		(float)( 30.0f )

#define FW_FONT_NAME			(const char*)( "Arial" )
#define FW_FONT_HEIGHT		(int)( 15 )

#define FW_FOV				(float)( 45.0f )
#define FW_NEAR_PLANE			(float)( 0.1f )
#define FW_FAR_PLANE			(float)( 1000.0f )

#define FW_GRID_SIZE			(int)( 10 )

#define FW_SPECULAR			(const Color&)( Color::kWhite )
#define FW_SHININESS			(float)( 32.0f )


static View* gpView	= NULL;
static Font* gpFont	= NULL;

static Geometry* gpGrid		= NULL;
static Geometry* gpPlane	= NULL;
static Geometry* gpSphere	= NULL;
static Geometry* gpBox		= NULL;
static Geometry* gpCylinder	= NULL;
static Geometry* gpCone		= NULL;
static Geometry* gpCircle   = NULL;
static Geometry* gpWedge   = NULL;

static bool gbDrawGrid	= true;



//--------------------------
// Visualization
//--------------------------
void fwInitRender( void )
	{
	//
	// Setup OpenGL default state
	//
	glClearColor( 0.4f, 0.4f, 0.4f, 1.0f );

	glDisable( GL_DITHER );
	glEnable( GL_NORMALIZE );

	glEnable( GL_CULL_FACE );
	glCullFace( GL_BACK );
	glFrontFace( GL_CCW );

	glEnable( GL_DEPTH_TEST );
	glPolygonOffset( 1.0f, 1.0f );

	glPointSize( 5.0f );

	glEnable( GL_LIGHTING );
	glEnable( GL_LIGHT0 );

	glEnable( GL_COLOR_MATERIAL );

	
	//
	// Create basic primitives
	//
	gpView = View::Create( FW_VIEW_ZOOM, FW_VIEW_AZIMUTH, FW_VIEW_ELEVATION );
	assert( gpView );

	gpFont = Font::Create( FW_FONT_NAME, FW_FONT_HEIGHT );
	assert( gpFont );

	gpGrid = Grid::Create( FW_GRID_SIZE );
	assert( gpGrid );

	gpPlane = Rect::Create( 1.0f, 1.0f, 10, 10 );
	assert( gpPlane );

	gpSphere = Sphere::Create( 1.0f );
	assert( gpSphere );

	gpBox = Box::Create( 1.0f, 1.0f, 1.0f );
	assert( gpBox );

	gpCylinder = Cylinder::Create( 1.0f, 1.0f );
	assert( gpCylinder );

	gpCone = Cone::Create( 1.0f, 1.0f );
	assert( gpCone );

	gpCircle = Circle::Create( 1.0f, 64);
	assert( gpCircle );

	gpWedge = Wedge::Create( 1.0f , 1.0f, 1.0f);
	assert( gpCircle );
	}


void fwExitRender( void )
	{
	//
	// Destroy geometries
	//
	delete gpCone;
	gpCone = NULL;

	delete gpCylinder;
	gpCylinder = NULL;

	delete gpBox;
	gpBox = NULL;

	delete gpSphere;
	gpSphere = NULL;

	delete gpGrid;
	gpGrid = NULL;

	delete gpPlane;
	gpPlane = NULL;

	delete gpFont;
	gpFont = NULL;

	delete gpView;
	gpView = NULL;

	delete gpCircle;
	gpCircle = NULL;

	delete gpWedge;
	gpWedge = NULL;
	}


void fwBeginFrame( float dt, float t )
	{
	assert( gpView != NULL && "Render system not initialized" );

	// Clear buffers
	glClear( GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT );	
	glLoadIdentity();

	// Set directional head light
	float position[ 4 ] = { 0.0f, 0.0f, 1.0f, 0.0f };
	glLightfv( GL_LIGHT0, GL_POSITION, position );

	// Advance fly camera and apply view matrix
	gpView->Update();
	gpView->SetViewMatrix();
	}


void fwEndFrame( float dt, float t )
	{
	// Draw debug grid
	if ( gbDrawGrid )
		{
		gpGrid->Draw();
		}

	// Draw statistics
	gpFont->Draw( 5, 15, Color::kYellow, GetFrameStats( dt ) );
	gpFont->Draw( 5, 30, Color::kYellow, GetDeviceStats() );
    gpFont->Draw( 5, 45, Color::kYellow, gpView->getViewSettings() );

	// Swap buffers
	HDC hDC = wglGetCurrentDC();
	assert( hDC != NULL && "Invalid device context" );

	SwapBuffers( hDC );
	}


void fwViewResize( int w, int h )
	{
	gpView->SetProjectionMatrix( FW_FOV, w, h, FW_NEAR_PLANE, FW_FAR_PLANE );
	}


void fwViewHandleKeyboardEvent( int key, bool bKeyDown, bool bAltDown )
	{
	gpView->HandleKeyboardEvent( key, bKeyDown, bAltDown );
	}


void fwViewHandleMouseEvent( bool bLButtonDown, bool bMButtonDown, bool bRButtonDown, int nMouseWheelDelta, int x, int y )
	{
	gpView->HandleMouseEvent( bLButtonDown, bMButtonDown, bRButtonDown, nMouseWheelDelta, x, y );
	}


void fwEnableGrid( bool bEnable )
	{
	gbDrawGrid = bEnable;
	}


void fwSetViewSpeed( float speed )
	{
	assert( gpView != NULL && "Render system not initialized" );

	gpView->SetSpeed( speed );
	}


void fwSetViewLocation( float zoom, float azimuth, float elevation, float dx, float dy )
	{
	assert( gpView != NULL && "Render system not initialized" );

	gpView->SetLocation( zoom, azimuth, elevation, dx, dy );
	}


void fwDrawText( int x, int y, const float color[ 4 ], const char* msg, ... )
	{
	assert( gpFont != NULL && "Render system not initialized" );

	char text[ 512 ];

	va_list args;
	va_start( args, msg );
	vsprintf_s( text, msg, args );
	va_end( args );
	
	gpFont->Draw( x, y, color, text );
	}


void fwDrawPoint( const float color[ 4 ], const float* position )
{
	GLboolean bLighting = glIsEnabled( GL_LIGHTING );
	GLboolean bTexture2D = glIsEnabled( GL_TEXTURE_2D );

	if ( bLighting )
		glDisable( GL_LIGHTING );
	if ( bTexture2D )
		glDisable( GL_TEXTURE_2D );


	glBegin( GL_POINTS );
		glColor4fv( color );
		glVertex3fv( position );
	glEnd();


	if ( bLighting )
		glEnable( GL_LIGHTING );
	if ( bTexture2D )
		glEnable( GL_TEXTURE_2D );
}


void fwDrawLine( const float color[ 4 ], const float* origin, const float* end )
{
	GLboolean bLighting = glIsEnabled( GL_LIGHTING );
	GLboolean bTexture2D = glIsEnabled( GL_TEXTURE_2D );

	if ( bLighting )
		glDisable( GL_LIGHTING );
	if ( bTexture2D )
		glDisable( GL_TEXTURE_2D );


	glBegin( GL_LINES );
		glColor4fv( color );
		glVertex3fv( origin );
		glVertex3fv( end );
	glEnd();


	if ( bLighting )
		glEnable( GL_LIGHTING );
	if ( bTexture2D )
		glEnable( GL_TEXTURE_2D );
}


void fwDrawPlane( const float matrix[ 16 ], const float color[ 4 ], float extent )
	{
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( extent, extent, extent );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpPlane->Draw();

	glPopMatrix();
	}


void fwDrawBox( const float matrix[ 16 ], const float color[ 4 ], float ex, float ey, float ez )
	{
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( ex, ey, ez );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpBox->Draw();

	glPopMatrix();
	}


void fwDrawSphere( const float matrix[ 16 ], const float color[ 4 ], float radius )
	{
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( radius, radius, radius );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpSphere->Draw();

	glPopMatrix();
	}


void fwDrawCapsule( const float matrix[ 16 ], const float color[ 4 ], float radius, float height )
	{
	// Draw cylinder
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( radius, height, radius );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpCylinder->Draw();

	glPopMatrix();

	// Draw caps 
	glEnable( GL_CLIP_PLANE0 );

	glPushMatrix();
	glMultMatrixf( matrix );
	glTranslatef( 0.0f, 0.5f * height, 0.0f );
	glScalef( radius, radius, radius );

	double cp1[] = { 0.0f, 1.0f, 0.0f, 0.0f };
	glClipPlane( GL_CLIP_PLANE0, cp1 );

	material.Apply();
	gpSphere->Draw();

	glPopMatrix();

	glPushMatrix();
	glMultMatrixf( matrix );
	glTranslatef( 0.0f, -0.5f * height, 0.0f );
	glScalef( radius, radius, radius );

	double cp2[] = { 0.0f, -1.0f, 0.0f, 0.0f };
	glClipPlane( GL_CLIP_PLANE0, cp2 );

	material.Apply();
	gpSphere->Draw();
	glPopMatrix();

	glDisable( GL_CLIP_PLANE0 );
	}


void fwDrawCylinder( const float matrix[ 16 ], const float color[ 4 ], float radius, float height )
	{
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( radius, height, radius );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpCylinder->Draw();

	glPopMatrix();
	}


void fwDrawCone( const float matrix[ 16 ], const float color[ 4 ], float radius, float height )
	{
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( radius, height, radius );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpCone->Draw();

	glPopMatrix();
	}

void fwDrawCircle( const float matrix[ 16 ], const float color[ 4 ], float radius)
	{

	GLboolean bLighting = glIsEnabled( GL_LIGHTING );
	GLboolean bTexture2D = glIsEnabled( GL_TEXTURE_2D );

	if ( bLighting )
		glDisable( GL_LIGHTING );
	if ( bTexture2D )
		glDisable( GL_TEXTURE_2D );


	glPushMatrix();
	glMultMatrixf( matrix );

	glScalef( radius,0.0f, radius );
	glColor4fv(color);
	gpCircle->Draw();

	glPopMatrix();
		


	if ( bLighting )
		glEnable( GL_LIGHTING );
	if ( bTexture2D )
		glEnable( GL_TEXTURE_2D );

}

void fwDrawWedge( const float matrix[ 16 ], const float color[ 4 ], float width, float breadth, float height )
	{
	glPushMatrix();
	glMultMatrixf( matrix );
	glScalef( width, height, breadth );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	gpWedge->Draw();

	glPopMatrix();
	}


void fwDrawMesh( const float matrix[ 16 ], const float color[ 4 ], int vertex_count, const float* vertices, const float* normals, int index_count, const unsigned int* indices )
{
	assert( vertices != NULL );
	assert( normals != NULL );
	assert( indices != NULL );


	glPushMatrix();
	glMultMatrixf( matrix );

	Material material;
	material.SetDiffuseColor( color );
	material.SetSpecularColor( FW_SPECULAR );
	material.SetShininess( FW_SHININESS );
	material.Apply();

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, vertices );
	glNormalPointer( GL_FLOAT, 0, normals );

	//glDrawElements( GL_TRIANGLES, index_count, GL_UNSIGNED_INT, indices );
	glDrawRangeElements( GL_TRIANGLES, 0, vertex_count-1, index_count, GL_UNSIGNED_INT, indices );



	glPushAttrib( GL_ALL_ATTRIB_BITS );

	//glDisable( GL_LIGHTING );
	//glDisable( GL_TEXTURE_2D );

	glPolygonMode( GL_FRONT_AND_BACK, GL_LINE );


	Material::kBlackRubber.Apply();

	glDrawRangeElements( GL_TRIANGLES, 0, vertex_count-1, index_count, GL_UNSIGNED_INT, indices );

	glPopAttrib();


	glPopClientAttrib();

	glPopMatrix();

	
}

