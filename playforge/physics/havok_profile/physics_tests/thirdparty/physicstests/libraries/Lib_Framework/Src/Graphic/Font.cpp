//-----------------------------------------------------------------------------
//  Font.cpp
//
//  Copyright(C) 2006 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "Graphic/Font.hpp"
#include "Graphic/Environment.hpp"

#include <stdio.h>
#include <stdlib.h>

#include <assert.h>

Font::Font( void )
	: mBase( 0 )
	{
	}


Font* Font::Create( const char* name, int height )
	{
	HFONT hFont = CreateFont( height,                         // height of font
							  0,                              // average character width
							  0,                              // angle of escapement
							  0,                              // base-line orientation angle
							  FW_BOLD,                        // font weight
							  FALSE,                          // italic attribute option
							  FALSE,                          // underline attribute option
							  FALSE,                          // strikeout attribute option
							  DEFAULT_CHARSET,                // character set identifier
							  OUT_DEFAULT_PRECIS,             // output precision
							  CLIP_DEFAULT_PRECIS,            // clipping precision
							  ANTIALIASED_QUALITY,            // output quality
							  VARIABLE_PITCH | FF_DONTCARE,   // pitch and Mfamily
							  name );                         // type-face name

	if ( hFont == NULL )
		return NULL;

	Font* pFont = new Font;

	HDC hDC = wglGetCurrentDC();
	pFont->mBase = glGenLists( 96 );
	SelectObject( hDC, (HGDIOBJ)hFont );
	wglUseFontBitmaps( hDC, 32, 96, pFont->mBase );

	DeleteObject( hFont );
	hFont = NULL;

	return pFont;
	}


Font::~Font( void )
	{
	glDeleteLists( mBase, 96 );
	}


void Font::Draw( int x, int y, const Color& color, const char* text ) const
	{
	// Get the current viewport
	GLint vp[4];
	
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glGetIntegerv( GL_VIEWPORT, (GLint*)&vp );
	y = vp[3] - y;
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	// Switch to orthogonal view
	glMatrixMode( GL_PROJECTION );
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glPushMatrix();
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glLoadIdentity();
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glOrtho( -0.5f, vp[2] - 0.5f, -0.5f, vp[3] - 0.5f, -1.0f, 1.0f );
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glMatrixMode( GL_MODELVIEW );
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glPushMatrix();
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	glLoadIdentity();
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );

	// Disable depth, lighting, and texturing
	GLboolean bDepthTest = glIsEnabled( GL_DEPTH_TEST );
	GLboolean bLighting = glIsEnabled( GL_LIGHTING );
	GLboolean bTexture2D = glIsEnabled( GL_TEXTURE_2D );
	
	if ( bDepthTest )
		glDisable( GL_DEPTH_TEST );
	if ( bLighting )
		glDisable( GL_LIGHTING );
	if ( bTexture2D )
		glDisable( GL_TEXTURE_2D );

	// Get the current color
	GLfloat c[4];
	glGetFloatv( GL_CURRENT_COLOR, c );

	// Set color and position
	glColor3fv( color );
	glRasterPos2i( x, y );

	// Draw the text string
	glPushAttrib( GL_LIST_BIT );
	glListBase( mBase - 32 );

	glCallLists( (GLsizei)strlen( text ), GL_UNSIGNED_BYTE, text );
	glPopAttrib();

	// Restore color
	glColor4fv( c );

	// Restore states
	if ( bDepthTest )
		glEnable( GL_DEPTH_TEST );
	if ( bLighting )
		glEnable( GL_LIGHTING );
	if ( bTexture2D )
		glEnable( GL_TEXTURE_2D );

	// Restore matrices
	glPopMatrix();
	glMatrixMode( GL_PROJECTION );
	glPopMatrix();
	glMatrixMode( GL_MODELVIEW );
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


