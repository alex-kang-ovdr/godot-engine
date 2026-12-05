//-----------------------------------------------------------------------------
//  Geometry.cpp
//
//  Copyright(C) 2006 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "Graphic/Geometry.hpp"
#include "Graphic/Environment.hpp"

#include <math.h>
#include <assert.h>

#include <iostream>


// Local constant
#define GFX_PI 3.141592654f



//------------------------
// Grid
//------------------------
Grid* Grid::Create( int size, float scale )
	{
	Grid* pGrid = new Grid;

	pGrid->BuildData( size, scale );
	pGrid->StoreData();

	return pGrid;
	}


Grid::Grid( void ) 
	: mNumVertices( 0 )
	, mpVertices( NULL )
	, mpColors( NULL )
	, mNumIndices( 0 )
	, mpIndices( NULL )
	, mDisplayList( 0 )
	{
	}


Grid::~Grid( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpColors;

	delete[] mpIndices;
	}


void Grid::BuildData( int size, float scale )
	{
	assert( size > 0     && "Invalid argument" );
	assert( scale > 0.0f && "Invalid argument" );

	// Vertex buffer
	mNumVertices = 8 * ( size + 1 );
	assert( mNumVertices < USHRT_MAX && "Invalid vertex count" );

	mpVertices = new float[ 3 * mNumVertices ];
	mpColors   = new float[ 3 * mNumVertices ];

	float* pVertices = mpVertices;
	float* pColors   = mpColors;

	for ( int x = -size; x <= size; ++x )
		{
		// Set color
		float c = 0.35f;
	
		if ( ( x % 10 ) == 0 )
			c = 0.15f;
		if ( x == 0 )
			c = 0.85f;

		// Fill
		*pVertices++ = x * scale; *pVertices++ = 0.0f; *pVertices++ = -size * scale;
		*pVertices++ = x * scale; *pVertices++ = 0.0f; *pVertices++ =  size * scale;

		*pColors++ = c; *pColors++ = c; *pColors++ = c; 
		*pColors++ = c; *pColors++ = c; *pColors++ = c; 
		}

	// Draw horizontal lines
	for ( int z = -size; z <= size; ++z )
		{
		// Set color
		float c = 0.35f;

		if ( ( z % 10 ) == 0 )
			c = 0.15f;
		if ( z == 0 )
			c = 0.85f;

		// Fill
		*pVertices++ = -size * scale; *pVertices++ = 0.0f; *pVertices++ = z * scale;
		*pVertices++ =  size * scale; *pVertices++ = 0.0f; *pVertices++ = z * scale;

		*pColors++ = c; *pColors++ = c; *pColors++ = c; 
		*pColors++ = c; *pColors++ = c; *pColors++ = c; 
		}

	// Index buffer
	mNumIndices = mNumVertices;
	assert( mNumIndices < USHRT_MAX && "Invalid index count" );

	mpIndices = new unsigned short[ mNumIndices ];
	unsigned short* pIndices = mpIndices;

	for ( int i = 0; i < mNumIndices; ++i )
		{
		*pIndices++ = i;
		}
	}


void Grid::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_COLOR_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glColorPointer( 3, GL_FLOAT, 0, mpColors );
	
	glDrawRangeElements( GL_LINES, 0, mNumVertices-1, mNumIndices, GL_UNSIGNED_SHORT, mpIndices );

	glPopClientAttrib();

	glEndList();

	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Grid::Draw( void ) const
	{
	// Save current states
	GLboolean bLighting = glIsEnabled( GL_LIGHTING );
	GLboolean bTexture2D = glIsEnabled( GL_TEXTURE_2D );

	if ( bLighting )
		glDisable( GL_LIGHTING );
	if ( bTexture2D )
		glDisable( GL_TEXTURE_2D );

	glCallList( mDisplayList );

	// Restore states
	if ( bLighting )
		glEnable( GL_LIGHTING );
	if ( bTexture2D )
		glEnable( GL_TEXTURE_2D );
	
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}



//------------------------
// Plane
//------------------------
Rect* Rect::Create( float xLen, float zLen, int xUnits, int zUnits, float y )
	{
	Rect* pPlane = new Rect;

	pPlane->BuildData( xLen, zLen, xUnits, zUnits, y );
	pPlane->StoreData();

	return pPlane;
	}


Rect::Rect( void ) 
	: mNumVertices( 0 )
	, mpVertices( NULL )
	, mpNormals( NULL )
	, mpTexCoords( NULL )
	, mNumIndices( 0 )
	, mpIndices( NULL )
	, mDisplayList( 0 )
	{

	}


Rect::~Rect( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpNormals;
	delete[] mpTexCoords;
	
	delete[] mpIndices;
	}


void Rect::BuildData( float xLen, float zLen, int xUnits, int zUnits, float y )
	{
	assert( xLen > 0.0f && "Invalid argument" );
	assert( zLen > 0.0f && "Invalid argument" );
	assert( xUnits > 0  && "Invalid argument" );
	assert( zUnits > 0  && "Invalid argument" );
	
	// Vertex buffer
	mNumVertices = ( xUnits + 1 ) * ( zUnits + 1 );
	assert( mNumVertices < USHRT_MAX && "Invalid vertex count" );

	mpVertices  = new float[3 * mNumVertices];
	mpNormals   = new float[3 * mNumVertices];
	mpTexCoords = new float[2 * mNumVertices];

	float* pVertices  = mpVertices;
	float* pNormals   = mpNormals;
	float* pTexCoords = mpTexCoords;

	float xStep = xLen / xUnits;
	float zStep = zLen / zUnits;

	float z = 0.5f * zLen;
	for ( int i = 0; i <= zUnits; ++i )
		{
		float x = -0.5f * xLen;
		for ( int k = 0; k <= xUnits; ++k )
			{
			// Position
			*pVertices++ = x;
			*pVertices++ = y;
			*pVertices++ = z;

			// Normal
			*pNormals++ = 0.0f;
			*pNormals++ = 1.0f;
			*pNormals++ = 0.0f;

			// Texture coordinate
			*pTexCoords++ = static_cast<float>( k ) / static_cast<float>( xUnits );
			*pTexCoords++ = static_cast<float>( i ) / static_cast<float>( zUnits );

			x += xStep;
			}

		z -= zStep;
		}

	// Index buffer
	mNumIndices = 6 * xUnits * zUnits;
	assert( mNumIndices < USHRT_MAX && "Invalid index count" );

	mpIndices = new unsigned short[ mNumIndices ];
	unsigned short* pIndices = mpIndices;
	
	for ( int i = 0; i < zUnits; ++i )
		{
		for( int k = 0; k < xUnits; ++k )
			{
			// Triangle #1  ACB
			*pIndices++ = unsigned short( (i + 0) * (xUnits + 1) + (k + 0) );
			*pIndices++ = unsigned short( (i + 0) * (xUnits + 1) + (k + 1) );
			*pIndices++ = unsigned short( (i + 1) * (xUnits + 1) + (k + 1) );

			// Triangle #2  BCD
			*pIndices++ = unsigned short( (i + 0) * (xUnits + 1) + (k + 0) );
			*pIndices++ = unsigned short( (i + 1) * (xUnits + 1) + (k + 1) );
			*pIndices++ = unsigned short( (i + 1) * (xUnits + 1) + (k + 0) );
			}
		}
	}


void Rect::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );
	glEnableClientState( GL_TEXTURE_COORD_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glNormalPointer( GL_FLOAT, 0, mpNormals );
	glTexCoordPointer( 2, GL_FLOAT, 0, mpTexCoords );

	glDrawRangeElements( GL_TRIANGLES, 0, mNumVertices-1, mNumIndices, GL_UNSIGNED_SHORT, mpIndices );

	glPopClientAttrib();

	glEndList();

	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Rect::Draw( void ) const
	{
	glCallList( mDisplayList );

	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}



//------------------------
// Plane
//------------------------
Box* Box::Create( float ex, float ey, float ez )
	{
	Box* pBox = new Box;

	pBox->BuildData( ex, ey, ez );
	pBox->StoreData();

	return pBox;
	}


Box::Box( void ) 
	: mNumVertices( 0 )
	, mpVertices( NULL )
	, mpNormals( NULL )
	, mpTexCoords( NULL )
	, mNumIndices( 0 )
	, mpIndices( NULL )
	, mDisplayList( 0 )
	{

	}


Box::~Box( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpNormals;
	delete[] mpTexCoords;

	delete[] mpIndices;
	}


void Box::BuildData( float ex, float ey, float ez )
	{
	assert( ex > 0.0f && "invalid argument" );
	assert( ey > 0.0f && "invalid argument" );
	assert( ez > 0.0f && "invalid argument" );

	// Vertex buffer
	mNumVertices = 24;

	mpVertices  = new float[ 3 * mNumVertices ];
	mpNormals   = new float[ 3 * mNumVertices ];
	mpTexCoords = new float[ 2 * mNumVertices ];

	float* pVertices  = mpVertices;
	float* pNormals   = mpNormals;
	float* pTexCoords = mpTexCoords;

	float x = ex;
	float y = ey;
	float z = ez;

	// Front face
	*pVertices++ =  x; *pVertices++ =  y; *pVertices++ = z;
	*pVertices++ = -x; *pVertices++ =  y; *pVertices++ = z;
	*pVertices++ = -x; *pVertices++ = -y; *pVertices++ = z;
	*pVertices++ =  x; *pVertices++ = -y; *pVertices++ = z;

	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = 1.0f;
	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = 1.0f;
	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = 1.0f;
	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = 1.0f;

	*pTexCoords++ =  1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ =  1.0f; *pTexCoords++ = -1.0f; 

	// Back face
	*pVertices++ =  x; *pVertices++ =  y; *pVertices++ = -z;
	*pVertices++ =  x; *pVertices++ = -y; *pVertices++ = -z;
	*pVertices++ = -x; *pVertices++ = -y; *pVertices++ = -z;
	*pVertices++ = -x; *pVertices++ =  y; *pVertices++ = -z;

	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = -1.0f;
	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = -1.0f;
	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = -1.0f;
	*pNormals++ = 0.0f; *pNormals++ = 0.0f; *pNormals++ = -1.0f;

	*pTexCoords++ =  1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ =  1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ =  1.0f; 
	
	// Left face
	*pVertices++ = -x; *pVertices++ =  y; *pVertices++ =  z;
	*pVertices++ = -x; *pVertices++ =  y; *pVertices++ = -z;
	*pVertices++ = -x; *pVertices++ = -y; *pVertices++ = -z;
	*pVertices++ = -x; *pVertices++ = -y; *pVertices++ =  z;
	
	*pNormals++ = -1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;
	*pNormals++ = -1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;
	*pNormals++ = -1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;
	*pNormals++ = -1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;

	*pTexCoords++ =  1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ =  1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ =  1.0f; 
	
	// Right face
	*pVertices++ = x; *pVertices++ =  y; *pVertices++ =  z;
	*pVertices++ = x; *pVertices++ = -y; *pVertices++ =  z;
	*pVertices++ = x; *pVertices++ = -y; *pVertices++ = -z;
	*pVertices++ = x; *pVertices++ =  y; *pVertices++ = -z;

	*pNormals++ = 1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;
	*pNormals++ = 1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;
	*pNormals++ = 1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;
	*pNormals++ = 1.0f; *pNormals++ = 0.0f; *pNormals++ = 0.0f;

	*pTexCoords++ =  1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ =  1.0f; *pTexCoords++ = -1.0f; 

	// Top face
	*pVertices++ =  x; *pVertices++ = y; *pVertices++ =  z;
	*pVertices++ =  x; *pVertices++ = y; *pVertices++ = -z;
	*pVertices++ = -x; *pVertices++ = y; *pVertices++ = -z;
	*pVertices++ = -x; *pVertices++ = y; *pVertices++ =  z;
	
	*pNormals++ = 0.0f; *pNormals++ = 1.0f; *pNormals++ = 0.0f;
	*pNormals++ = 0.0f; *pNormals++ = 1.0f; *pNormals++ = 0.0f;
	*pNormals++ = 0.0f; *pNormals++ = 1.0f; *pNormals++ = 0.0f;
	*pNormals++ = 0.0f; *pNormals++ = 1.0f; *pNormals++ = 0.0f;

	*pTexCoords++ =  1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ =  1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ = -1.0f;
	*pTexCoords++ = -1.0f; *pTexCoords++ =  1.0f; 
	 
	// Bottom face
	*pVertices++ =  x; *pVertices++ = -y; *pVertices++ =  z;
	*pVertices++ = -x; *pVertices++ = -y; *pVertices++ =  z;
	*pVertices++ = -x; *pVertices++ = -y; *pVertices++ = -z;
	*pVertices++ =  x; *pVertices++ = -y; *pVertices++ = -z;

	*pNormals++ = 0.0f; *pNormals++ = -1.0f; *pNormals++ = 0.0f;
	*pNormals++ = 0.0f; *pNormals++ = -1.0f; *pNormals++ = 0.0f;
	*pNormals++ = 0.0f; *pNormals++ = -1.0f; *pNormals++ = 0.0f;
	*pNormals++ = 0.0f; *pNormals++ = -1.0f; *pNormals++ = 0.0f;

	*pTexCoords++ =  1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ =  1.0f; 
	*pTexCoords++ = -1.0f; *pTexCoords++ = -1.0f; 
	*pTexCoords++ =  1.0f; *pTexCoords++ = -1.0f; 

	// Index buffer
	mNumIndices = 24;

	mpIndices = new unsigned short[ mNumIndices ];
	unsigned short* pIndices = mpIndices;

	for ( int i = 0; i < mNumIndices; ++i )
		{
		*pIndices++ = i;
		}
	}


void Box::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );
	glEnableClientState( GL_TEXTURE_COORD_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glNormalPointer( GL_FLOAT, 0, mpNormals );
	glTexCoordPointer( 2, GL_FLOAT, 0, mpTexCoords );

	//glDrawElements( GL_QUADS, mNumIndices, GL_UNSIGNED_SHORT, mpIndices );
	glDrawRangeElements( GL_QUADS, 0, mNumVertices-1, mNumIndices, GL_UNSIGNED_SHORT, mpIndices );

	glPopClientAttrib();

	glEndList();

	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Box::Draw( void ) const
	{
	glCallList( mDisplayList );
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}



//------------------------
// Sphere
//------------------------
Sphere* Sphere::Create( float radius, int slices, int stacks )
	{
	Sphere* pSphere = new Sphere;
	
	pSphere->BuildData( radius, slices, stacks );
	pSphere->StoreData();

	return pSphere;
	}


Sphere::Sphere( void )
	: mNumBodyVertices( 0 )
	, mNumCapVertices( 0 )
	, mpVertices( NULL )
	, mpNormals( NULL )
	, mpTexCoords( NULL )
	, mNumBodyIndices( 0 )
	, mNumCapIndices( 0 )
	, mpIndices( NULL )
	, mpCapStart1( NULL )
	, mpCapStart2( NULL )
	, mDisplayList( 0 )
	{

	}


Sphere::~Sphere( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpNormals;
	delete[] mpTexCoords;

	delete[] mpIndices;
	}


void Sphere::BuildData( float radius, int slices, int stacks )
	{
	assert( radius > 0.0f && "Invalid argument" );
	assert( slices > 0 && "Invalid argument" );
	assert( stacks > 0 && "Invalid argument" );
	
	mNumBodyVertices = 2 * ( stacks - 2 ) * ( slices + 1 );
	mNumCapVertices  = 2 + slices;

	mNumBodyIndices = mNumBodyVertices;
	mNumCapIndices  = mNumCapVertices;

	int total_vertices = mNumBodyVertices + 2 * mNumCapVertices;

	mpVertices  = new float[ 3 * total_vertices ];
	mpNormals   = new float[ 3 * total_vertices ];
	mpTexCoords = new float[ 2 * total_vertices ];

	mpIndices   = new unsigned short[ total_vertices ];

	float* pVertices  = mpVertices;
	float* pNormals   = mpNormals;
	float* pTexCoords = mpTexCoords;

	unsigned short* pIndices = mpIndices;

	int idx = 0;

	float theta = GFX_PI / stacks;
	float delta_theta = GFX_PI / stacks;

	// Body
	for ( int i = 0; i < stacks - 2; ++i )
		{
		float cosTheta1 = cosf( theta );
		float sinTheta1 = sinf( theta );

		float cosTheta2 = cosf( theta + delta_theta );
		float sinTheta2 = sinf( theta + delta_theta );

		float phi = 0.0f;
		float delta_phi = 2.0f * GFX_PI / slices;

		for ( int k = 0; k < slices + 1; ++k )
			{
			float cosPhi = cosf( phi );
			float sinPhi = sinf( phi );

			pVertices[0] =  radius * sinTheta1 * cosPhi;     
			pVertices[1] =  radius * cosTheta1;
			pVertices[2] = -radius * sinTheta1 * sinPhi;
			pVertices += 3;

			pNormals[0] =  sinTheta1 * cosPhi;   
			pNormals[1] =  cosTheta1;
			pNormals[2] = -sinTheta1 * sinPhi;
			pNormals += 3;

			// TODO: Compute texture coordinates...
			pTexCoords[0] = 0.f;
			pTexCoords[1] = 0.f;
			pTexCoords += 2;

			*pIndices++ = idx++;

			pVertices[0] =  radius * sinTheta2 * cosPhi;   
			pVertices[1] =  radius * cosTheta2;
			pVertices[2] = -radius * sinTheta2 * sinPhi;
			pVertices += 3;

			pNormals[0] =  sinTheta2 * cosPhi;
			pNormals[1] =  cosTheta2;
			pNormals[2] = -sinTheta2 * sinPhi;
			pNormals += 3;

			// TODO: Compute texture coordinates...
			pTexCoords[0] = 0.f;
			pTexCoords[1] = 0.f;
			pTexCoords += 2;

			*pIndices++ = idx++;

			phi += delta_phi;
			}

		theta += delta_theta;
		}


	// Cap 1 (positive Y)
	mpCapStart1 = pIndices;

	pVertices[0] = 0.0f;
	pVertices[1] = radius;
	pVertices[2] = 0.0f;
	pVertices += 3;

	pNormals[0] = 0.0f;
	pNormals[1] = 1.0f;
	pNormals[2] = 0.0f;
	pNormals += 3;

	// TODO: Compute texture coordinates...
	pTexCoords[0] = 0.f;
	pTexCoords[1] = 0.f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	float theta1 = GFX_PI / stacks;

	float cosTheta1 = cosf( theta1 );
	float sinTheta1 = sinf( theta1 );

	float phi1 = 0.0f;
	float delta_phi1 = 2.0f * GFX_PI / slices;

	for ( int i = 0; i < slices + 1; ++i )
		{
		float cosPhi = cosf( phi1 );
		float sinPhi = sinf( phi1 );

		pVertices[0] =  radius * sinTheta1 * cosPhi;     
		pVertices[1] =  radius * cosTheta1;
		pVertices[2] = -radius * sinTheta1 * sinPhi;
		pVertices += 3;

		pNormals[0] =  sinTheta1 * cosPhi;   
		pNormals[1] =  cosTheta1;
		pNormals[2] = -sinTheta1 * sinPhi;
		pNormals += 3;

		// TODO: Compute texture coordinates...
		pTexCoords[0] = 0.f;
		pTexCoords[1] = 0.f;
		pTexCoords += 2;

		phi1 += delta_phi1;

		*pIndices++ = idx++;
		}

	// Cap 2 (negative Y)
	mpCapStart2 = pIndices;

	pVertices[0] = 0.0f;
	pVertices[1] = -radius;
	pVertices[2] = 0.0f;
	pVertices += 3;

	pNormals[0] = 0.0f;
	pNormals[1] = -1.0f;
	pNormals[2] = 0.0f;
	pNormals += 3;

	// TODO: Compute texture coordinates...
	pTexCoords[0] = 0.f;
	pTexCoords[1] = 0.f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	float theta2 = GFX_PI - GFX_PI / stacks;

	float cosTheta2 = cosf( theta2 );
	float sinTheta2 = sinf( theta2 );

	float phi2 = 2.0f * GFX_PI;
	float delta_phi2 = 2.0f * GFX_PI / slices;

	for ( int i = 0; i < slices + 1; ++i )
		{
		float cosPhi = cosf( phi2 );
		float sinPhi = sinf( phi2 );

		pVertices[0] =  radius * sinTheta2 * cosPhi;     
		pVertices[1] =  radius * cosTheta2;
		pVertices[2] = -radius * sinTheta2 * sinPhi;
		pVertices += 3;

		pNormals[0] =  sinTheta2 * cosPhi;   
		pNormals[1] =  cosTheta2;
		pNormals[2] = -sinTheta2 * sinPhi;
		pNormals += 3;

		// TODO: Compute texture coordinates...
		pTexCoords[0] = 0.f;
		pTexCoords[1] = 0.f;
		pTexCoords += 2;

		phi2 -= delta_phi2;

		*pIndices++ = idx++;
		}

	assert( idx == total_vertices );
	}


void Sphere::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );
	glEnableClientState( GL_TEXTURE_COORD_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glNormalPointer( GL_FLOAT, 0, mpNormals );
	glTexCoordPointer( 2, GL_FLOAT, 0, mpTexCoords );

	glDrawElements( GL_QUAD_STRIP, mNumBodyIndices, GL_UNSIGNED_SHORT, mpIndices );
	glDrawElements( GL_TRIANGLE_FAN, mNumCapVertices, GL_UNSIGNED_SHORT, mpCapStart1 );
	glDrawElements( GL_TRIANGLE_FAN, mNumCapVertices, GL_UNSIGNED_SHORT, mpCapStart2 );

	glPopClientAttrib();

	glEndList();

	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Sphere::Draw( void ) const
	{
	glCallList( mDisplayList );

	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}



//------------------------
// Cylinder
//------------------------
Cylinder* Cylinder::Create( float radius, float height, int slices )
	{
	Cylinder* pCylinder = new Cylinder;

	pCylinder->BuildData( radius, height, slices );
	pCylinder->StoreData();

	return pCylinder;
	}


Cylinder::Cylinder( void )
	: mNumBodyVertices( 0 )
	, mNumCapVertices( 0 )
	, mpVertices( NULL )
	, mpNormals( NULL )
	, mpTexCoords( NULL )
	, mNumBodyIndices( 0 )
	, mNumCapIndices( 0 )
	, mpIndices( NULL )
	, mpCapStart1( NULL )
	, mpCapStart2( NULL )
	, mDisplayList( 0 )
	{

	}


Cylinder::~Cylinder( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpNormals;
	delete[] mpTexCoords;

	delete[] mpIndices;
	}


void Cylinder::Draw( void ) const
	{
	glCallList( mDisplayList );

	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Cylinder::BuildData( float radius, float height, int slices )
	{
	mNumBodyVertices = 2 * ( slices + 1 );
	mNumCapVertices = 2 + slices;

	mNumBodyIndices = mNumBodyVertices;
	mNumCapIndices = mNumCapVertices;

	int total_vertices = mNumBodyVertices + 2 * mNumCapVertices;

	mpVertices  = new float[ 3 * total_vertices ];
	mpNormals   = new float[ 3 * total_vertices ];
	mpTexCoords = new float[ 2 * total_vertices ];

	mpIndices   = new unsigned short[ total_vertices ];

	float* pVertices  = mpVertices;
	float* pNormals   = mpNormals;
	float* pTexCoords = mpTexCoords;

	unsigned short* pIndices = mpIndices;

	float half_length = height / 2.0f;
	float delta = 2.0f * GFX_PI / slices;

	int idx = 0;
	float theta = 0.0f;

	for ( int i = 0; i < slices; ++i )
		{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );

		pVertices[0] = cosTheta * radius;
		pVertices[1] = sinTheta * radius;
		pVertices[2] = half_length;
		pVertices += 3;

		pNormals[0] = cosTheta;
		pNormals[1] = sinTheta;
		pNormals[2] = 0.0f;
		pNormals += 3;

		pTexCoords[0] = (float)i / (float)slices;
		pTexCoords[1] = 1.0f;
		pTexCoords += 2;

		*pIndices++ = idx++;

		pVertices[0] = cosTheta * radius;
		pVertices[1] = sinTheta * radius;
		pVertices[2] = -half_length;
		pVertices += 3;

		pNormals[0] = cosTheta;
		pNormals[1] = sinTheta;
		pNormals[2] = 0.0f;
		pNormals += 3;

		pTexCoords[0] = (float)i / (float)slices;
		pTexCoords[1] = 0.0f;
		pTexCoords += 2;

		*pIndices++ = idx++;

		theta += delta;
		}

	pVertices[0] = radius;
	pVertices[1] = 0.f;
	pVertices[2] = half_length;
	pVertices += 3;

	pNormals[0] = 1.f;
	pNormals[1] = 0.f;
	pNormals[2] = 0.f;
	pNormals += 3;

	pTexCoords[0] = 1.f;
	pTexCoords[1] = 1.f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	pVertices[0] = radius;
	pVertices[1] = 0.f;
	pVertices[2] = -half_length;
	pVertices += 3;

	pNormals[0] = 1.f;
	pNormals[1] = 0.f;
	pNormals[2] = 0.f;
	pNormals += 3;

	pTexCoords[0] = 1.f;
	pTexCoords[1] = 0.f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	// Cap 1 (positive Z)
	mpCapStart1 = pIndices;

	pVertices[0] = 0.f;
	pVertices[1] = 0.f;
	pVertices[2] = half_length;
	pVertices += 3;

	pNormals[0] = 0.f;
	pNormals[1] = 0.f;
	pNormals[2] = 1.f;
	pNormals += 3;

	pTexCoords[0] = .5f;
	pTexCoords[1] = .5f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	theta = 0.0f;
	for ( int i = 0; i < slices; ++i )
		{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );

		pVertices[0] = cosTheta * radius;
		pVertices[1] = sinTheta * radius;
		pVertices[2] = half_length;
		pVertices += 3;

		pNormals[0] = 0.f;
		pNormals[1] = 0.f;
		pNormals[2] = 1.f;
		pNormals += 3;

		pTexCoords[0] = cosTheta * .5f + .5f;
		pTexCoords[1] = sinTheta * .5f + .5f;
		pTexCoords += 2;

		*pIndices++ = idx++;

		theta += delta;
		}

	pVertices[0] = radius;
	pVertices[1] = 0.f;
	pVertices[2] = half_length;
	pVertices += 3;

	pNormals[0] = 0.f;
	pNormals[1] = 0.f;
	pNormals[2] = 1.f;
	pNormals += 3;

	pTexCoords[0] = 1.f;
	pTexCoords[1] = .5f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	// Cap 2 (negative Z)
	mpCapStart2 = pIndices;

	pVertices[0] = 0.f;
	pVertices[1] = 0.f;
	pVertices[2] = -half_length;
	pVertices += 3;

	pNormals[0] = 0.f;
	pNormals[1] = 0.f;
	pNormals[2] = -1.f;
	pNormals += 3;

	pTexCoords[0] = .5f;
	pTexCoords[1] = .5f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	theta = 2.0f * GFX_PI;
	for ( int i = 0; i < slices; ++i )
		{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );

		pVertices[0] = cosTheta * radius;
		pVertices[1] = sinTheta * radius;
		pVertices[2] = -half_length;
		pVertices += 3;

		pNormals[0] = 0.f;
		pNormals[1] = 0.f;
		pNormals[2] = -1.f;
		pNormals += 3;

		pTexCoords[0] = cosTheta * .5f + .5f;
		pTexCoords[1] = sinTheta * .5f + .5f;
		pTexCoords += 2;

		*pIndices++ = idx++;

		theta -= delta;
		}

	pVertices[0] = radius;
	pVertices[1] = 0.f;
	pVertices[2] = -half_length;
	pVertices += 3;

	pNormals[0] = 0.f;
	pNormals[1] = 0.f;
	pNormals[2] = -1.f;
	pNormals += 3;

	pTexCoords[0] = 1.f;
	pTexCoords[1] = .5f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	assert( idx == total_vertices );
	}


void Cylinder::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushMatrix();

	glRotatef( -90.0f, 1.0f, 0.0f, 0.0f );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );
	glEnableClientState( GL_TEXTURE_COORD_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glNormalPointer( GL_FLOAT, 0, mpNormals );
	glTexCoordPointer( 2, GL_FLOAT, 0, mpTexCoords );

	glDrawElements( GL_QUAD_STRIP, mNumBodyIndices, GL_UNSIGNED_SHORT, mpIndices );
	glDrawElements( GL_TRIANGLE_FAN, mNumCapVertices, GL_UNSIGNED_SHORT, mpCapStart1 );
	glDrawElements( GL_TRIANGLE_FAN, mNumCapVertices, GL_UNSIGNED_SHORT, mpCapStart2 );

	glPopClientAttrib();

	glPopMatrix();

	glEndList();

	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}



//------------------------
// Cone
//------------------------
Cone* Cone::Create( float radius, float height, int slices )
	{
	Cone* pCone = new Cone;

	pCone->BuildData( radius, height, slices );
	pCone->StoreData();

	return pCone;
	}


Cone::Cone( void )
	: mNumBodyVertices( 0 )
	, mNumCapVertices( 0 )
	, mpVertices( NULL )
	, mpNormals( NULL )
	, mpTexCoords( NULL )
	, mNumBodyIndices( 0 )
	, mNumCapIndices( 0 )
	, mpIndices( NULL )
	, mpCapStart( NULL )
	, mDisplayList( 0 )
	{

	}


Cone::~Cone( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpNormals;
	delete[] mpTexCoords;

	delete[] mpIndices;
	}


void Cone::Draw( void ) const
	{
	glCallList( mDisplayList );

	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Cone::BuildData( float radius, float height, int slices )
	{
	mNumBodyVertices = ( slices + 2 );
	mNumCapVertices  = ( slices + 2 );

	mNumBodyIndices = mNumBodyVertices;
	mNumCapIndices  = mNumCapVertices;

	int total_vertices = mNumBodyVertices + mNumCapVertices;

	mpVertices  = new float[ 3 * total_vertices ];
	mpNormals   = new float[ 3 * total_vertices ];
	mpTexCoords = new float[ 2 * total_vertices ];

	mpIndices   = new unsigned short[ total_vertices ];

	float* pVertices  = mpVertices;
	float* pNormals   = mpNormals;
	float* pTexCoords = mpTexCoords;

	unsigned short* pIndices = mpIndices;

	float half_length = height / 2.0f;
	float delta = 2.0f * GFX_PI / slices;

	int idx = 0;
	float theta = 0.0f;

	pVertices[0] = 0.0f;
	pVertices[1] = 0.0f;
	pVertices[2] = half_length;
	pVertices += 3;

	pNormals[0] = 0.0f;
	pNormals[1] = 0.0f;
	pNormals[2] = 1.0f;
	pNormals += 3;

	// TODO: Validate...
	pTexCoords[0] = 0.0f;  
	pTexCoords[1] = 0.0f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	for ( int i = 0; i < slices; ++i )
		{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );

		pVertices[0] = cosTheta * radius;
		pVertices[1] = sinTheta * radius;
		pVertices[2] = -half_length;
		pVertices += 3;

		pNormals[0] = cosTheta;
		pNormals[1] = sinTheta;
		pNormals[2] = 0.0f;
		pNormals += 3;

		// TODO: Validate...
		pTexCoords[0] = (float)i / (float)slices;
		pTexCoords[1] = 1.0f;
		pTexCoords += 2;

		*pIndices++ = idx++;

		theta += delta;
		}

	// Close disk
	pVertices[0] = radius;
	pVertices[1] = 0.f;
	pVertices[2] = -half_length;
	pVertices += 3;

	pNormals[0] = 1.f;
	pNormals[1] = 0.f;
	pNormals[2] = 0.f;
	pNormals += 3;

	// TODO: Validate...
	pTexCoords[0] = 1.f;
	pTexCoords[1] = 1.f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	// Cap
	mpCapStart = pIndices;

	pVertices[0] =  0.0f;
	pVertices[1] =  0.0f;
	pVertices[2] = -half_length;
	pVertices += 3;

	pNormals[0] =  0.0f;
	pNormals[1] =  0.0f;
	pNormals[2] = -1.0f;
	pNormals += 3;

	// TODO: Validate...
	pTexCoords[0] = 0.0f;  
	pTexCoords[1] = 0.0f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	theta = 2.0f * GFX_PI;
	for ( int i = 0; i < slices; ++i )
		{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );

		pVertices[0] =  cosTheta * radius;
		pVertices[1] =  sinTheta * radius;
		pVertices[2] = -half_length;
		pVertices += 3;

		pNormals[0] =  0.0f;
		pNormals[1] =  0.0f;
		pNormals[2] = -1.0f;
		pNormals += 3;

		// TODO: Validate...
		pTexCoords[0] = (float)i / (float)slices;
		pTexCoords[1] = 1.0f;
		pTexCoords += 2;

		*pIndices++ = idx++;

		theta -= delta;
		}

	// Close disk
	pVertices[0] = radius;
	pVertices[1] = 0.f;
	pVertices[2] = -half_length;
	pVertices += 3;

	pNormals[0] =  0.0f;
	pNormals[1] =  0.0f;
	pNormals[2] = -1.0f;
	pNormals += 3;

	// TODO: Validate...
	pTexCoords[0] = 1.f;
	pTexCoords[1] = 1.f;
	pTexCoords += 2;

	*pIndices++ = idx++;

	// Postcondition
	assert( idx == total_vertices );
	}


void Cone::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushMatrix();

	glRotatef( -90.0f, 1.0f, 0.0f, 0.0f );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );
	glEnableClientState( GL_TEXTURE_COORD_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glNormalPointer( GL_FLOAT, 0, mpNormals );
	glTexCoordPointer( 2, GL_FLOAT, 0, mpTexCoords );

	glDrawElements( GL_TRIANGLE_FAN, mNumBodyVertices, GL_UNSIGNED_SHORT, mpIndices );
	glDrawElements( GL_TRIANGLE_FAN, mNumCapVertices, GL_UNSIGNED_SHORT, mpCapStart );

	glPopClientAttrib();

	glPopMatrix();

	glEndList();


	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


//------------------------
// Circle
//------------------------


Circle* Circle::Create( float radius,int slices )
	{
	Circle* pCircle = new Circle;

	pCircle->BuildData( radius,slices );
	pCircle->StoreData();

	return pCircle;
	}


Circle::Circle( void ) :
	 mNumVertices( 0 )
	, mpVertices( NULL )
	, mNumIndices( 0 )
	, mpIndices( NULL )
	, mDisplayList( 0 )
	{

	}


Circle::~Circle( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;

	delete[] mpIndices;
	}


void Circle::Draw( void ) const
	{
	glCallList( mDisplayList );

	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Circle::BuildData( float radius, int slices )
	{
		mNumVertices = slices;

		mNumIndices = mNumVertices;

		mpVertices  = new float[ 3 * mNumVertices ];

		mpIndices   = new unsigned short[ mNumVertices ];

		float* pVertices  = mpVertices;

		unsigned short* pIndices = mpIndices;
	

		float delta = 2.0f * GFX_PI / slices;

		int idx = 0;
		float theta = 0.0f;




		theta = 0.0f;
		for ( int i = 0; i < slices; ++i )
		{
			float cosTheta = cosf( theta );
			float sinTheta = sinf( theta );

			pVertices[0] = cosTheta * radius;
			pVertices[1] = 0.0f;
			pVertices[2] = sinTheta * radius;
			pVertices += 3;

			*pIndices++ = idx++;

			theta += delta;
		}




		assert( idx == mNumVertices );
}


void Circle::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushMatrix();

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );

	glDrawElements( GL_LINE_LOOP, mNumVertices, GL_UNSIGNED_SHORT, mpIndices );

	glPopClientAttrib();

	glPopMatrix();

	glEndList();

	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}

//------------------------
// Wedge
//------------------------
Wedge* Wedge::Create( float width, float breadth, float height)
	{
	Wedge * pWedge = new Wedge;

	pWedge->BuildData( width, breadth, height );
	pWedge->StoreData();

	return pWedge;
	}


Wedge::Wedge( void ):
	  mpVertices( NULL )
	, mpNormals( NULL )
	, mpTexCoords( NULL )
	, mpIndices( NULL )

	, mDisplayList( 0 )
	{

	}


Wedge::~Wedge( void )
	{
	glDeleteLists( mDisplayList, 1 );

	delete[] mpVertices;
	delete[] mpNormals;
	delete[] mpTexCoords;

	delete[] mpIndices;
	}


void Wedge::Draw( void ) const
	{
	glCallList( mDisplayList );

	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}


void Wedge::BuildData( float width, float breadth, float height)
	{
	int numVertices = 18;
	
	mpVertices  = new float[ 3 * numVertices ];
	mpNormals   = new float[ 3 * numVertices ];
	mpTexCoords = new float[ 2 * numVertices ];

	mpIndices   = new unsigned short[ 24 ];

	float* pVertices  = mpVertices;
	float* pNormals   = mpNormals;
	float* pTexCoords = mpTexCoords;

	unsigned short* pIndices = mpIndices;

	float half_height = height/2.0f;
	float half_width = width/2.0f;
	float half_breadth = breadth/2.0f;

	int idx = 0;


	for(int i = -1; i<2; i+=2)

	{
		pVertices[0] = 0.0f;
		pVertices[1] = half_height;	
		pVertices[2] = -i * half_breadth;
		pVertices +=3;

		pTexCoords[0] = 0.0f;
		pTexCoords[1] = 0.0f;
		pTexCoords+=2;

		*pIndices++ = idx++;
		
		pVertices[0] = 0.0f;
		pVertices[1] = half_height;
		pVertices[2] = i* half_breadth;
		pVertices +=3;

		pTexCoords[0] = 1.0f;
		pTexCoords[1] = 0.0f;
		pTexCoords+=2;

		*pIndices++ = idx++;

		pVertices[0] =  i* half_width;
		pVertices[1] = - half_height;
		pVertices[2] =  - i * half_breadth;
		pVertices +=3;

		pTexCoords[0] = 1.0f;
		pTexCoords[1] = 1.0f;
		pTexCoords+=2;


		*pIndices++ = idx;

		pVertices[0] =  i* half_width;
		pVertices[1] = - half_height;
		pVertices[2] =  i * half_breadth;
		pVertices +=3;

		pTexCoords[0] = 0.0f;
		pTexCoords[1] = 1.0f;
		pTexCoords+=2;


		*pIndices++ = idx++;
		*pIndices++ = idx-2;
		*pIndices++ = idx++;


		float norm0 = sinf(GFX_PI/4.0f);
		float norm1 = cosf(GFX_PI/4.0f);
		for(int j = 0; j<4;j++)
		{
			pNormals[0] = i* norm0;
			pNormals[1] = i * norm1; 
			pNormals[2] = 0.0f;
			pNormals += 3;
		}
		
	}

	pVertices[0] = half_width;
	pVertices[1] = - half_height;
	pVertices[2] = half_breadth;
	pVertices +=3;

	pTexCoords[0] = 0.0f;
	pTexCoords[1] = 0.0f;
	pTexCoords+=2;

	*pIndices++ = idx++;

	pVertices[0] = - half_width;
	pVertices[1] = - half_height;
	pVertices[2] =  half_breadth;
	pVertices +=3;



	pTexCoords[0] = 1.0f;
	pTexCoords[1] = 0.0f;
	pTexCoords+=2;

	*pIndices++ = idx++;

	pVertices[0] =   half_width;
	pVertices[1] = - half_height;
	pVertices[2] = - half_breadth;
	pVertices +=3;

	pTexCoords[0] = 1.0f;
	pTexCoords[1] = 1.0f;
	pTexCoords+=2;


	*pIndices++ = idx;

	pVertices[0] = -  half_width;
	pVertices[1] = - half_height;
	pVertices[2] = -  half_breadth;
	pVertices +=3;

	pTexCoords[0] = 0.0f;
	pTexCoords[1] = 1.0f;
	pTexCoords+=2;


	*pIndices++ = idx++;


	*pIndices++ = idx-2;
	*pIndices++ = idx++;

	for(int j = 0; j<4;j++)
	{
		pNormals[0] = 0.0f;
		pNormals[1] = -1.0f; 
		pNormals[2] = 0.0f;
		pNormals += 3;
	}

	for(int i=-1; i<2; i+=2)
	{
		pVertices[0] = 0.0f;
		pVertices[1] = half_height;
		pVertices[2] = -i * half_breadth;
		pVertices +=3;

		pTexCoords[0] = 0.0f;
		pTexCoords[1] = 0.0f;
		pTexCoords+=2;

		*pIndices++ = idx++;
		
		pVertices[0] = i * half_width;
		pVertices[1] = - half_height;
		pVertices[2] = - i * half_breadth;
		pVertices +=3;

		pTexCoords[0] = 1.0f;
		pTexCoords[1] = 0.0f;
		pTexCoords+=2;

		*pIndices++ = idx++;

		pVertices[0] = - i * half_width;
		pVertices[1] = - half_height;
		pVertices[2] = -i * half_breadth;
		pVertices +=3;

		pTexCoords[0] = 1.0f;
		pTexCoords[1] = 1.0f;
		pTexCoords+=2;
		*pIndices++ = idx++;

		for(int j = 0; j<3;++j)
		{
			pNormals[0] = 0.0f;
			pNormals[1] = 0.0f;
			pNormals[2] = (float)i;
			pNormals += 3;
		}
	}

	assert(idx == 18);



	}


void Wedge::StoreData( void )
	{
	mDisplayList = glGenLists( 1 );
	assert( mDisplayList > 0 && "Invalid display list" );

	glNewList( mDisplayList, GL_COMPILE );

	glPushMatrix();

//	glRotatef( -90.0f, 1.0f, 0.0f, 0.0f );

	glPushClientAttrib( GL_CLIENT_VERTEX_ARRAY_BIT );

	glEnableClientState( GL_VERTEX_ARRAY );
	glEnableClientState( GL_NORMAL_ARRAY );
	glEnableClientState( GL_TEXTURE_COORD_ARRAY );

	glVertexPointer( 3, GL_FLOAT, 0, mpVertices );
	glNormalPointer( GL_FLOAT, 0, mpNormals );
	glTexCoordPointer( 2, GL_FLOAT, 0, mpTexCoords );

	glDrawElements( GL_TRIANGLES, 24, GL_UNSIGNED_SHORT, mpIndices  );


	glPopClientAttrib();

	glPopMatrix();

	glEndList();


	// Postcondition
	assert( glGetError() == GL_NO_ERROR && "OpenGL error" );
	}
