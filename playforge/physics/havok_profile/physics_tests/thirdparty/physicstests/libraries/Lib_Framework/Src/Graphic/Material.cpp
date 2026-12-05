//-----------------------------------------------------------------------------
//  Material.cpp
//
//  Copyright(C) 2006 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------
#include "Graphic/Material.hpp"
#include "Graphic/Environment.hpp"



void Material::Apply( void ) const
	{
	glColor3fv( mDiffuse );
	glMaterialfv( GL_FRONT, GL_SPECULAR, mSpecular );
	glMaterialf( GL_FRONT, GL_SHININESS, mShininess );
	}



// Rubber
const Material Material::kBlackRubber( Color( 0.1f, 0.1f, 0.1f ), Color( 0.4f, 0.4f, 0.4f ), 5.0f );
const Material Material::kWhiteRubber( Color( 0.6f, 0.6f, 0.6f ), Color( 0.7f, 0.7f, 0.7f ), 5.0f );
const Material Material::kRedRubber( Color( 0.5f, 0.4f, 0.4f ), Color( 0.7f, 0.05f, 0.05f ), 5.0f );
const Material Material::kGreenRubber( Color( 0.4f, 0.5f, 0.4f ), Color( 0.05f, 0.7f, 0.05f ), 5.0f );
const Material Material::kBlueRubber( Color( 0.4f, 0.4f, 0.5f ), Color( 0.05f, 0.05f, 0.7f ), 5.0f );
const Material Material::kYellowRubber( Color( 0.5f, 0.5f, 0.4f ), Color( 0.7f, 0.7f, 0.05f ), 5.0f );


// Plastic
const Material Material::kBlackPlastic( Color( 0.01f, 0.01f, 0.01f ), Color( 0.5f, 0.5f, 0.5f ), 32.0f );
const Material Material::kWhitePlastic( Color( 0.9f, 0.9f, 0.9f ), Color( 0.75f, 0.75f, 0.75f ), 32.0f );
const Material Material::kRedPlastic( Color( 0.6f, 0.1f, 0.1f ), Color( 0.7f, 0.6f, 0.6f ), 32.0f );
const Material Material::kGreenPlastic( Color( 0.1f, 0.6f, 0.1f ), Color( 0.45f, 0.55f, 0.45f ), 32.0f );
const Material Material::kBluePlastic( Color( 0.1f, 0.1f, 0.75f ), Color( 0.45f, 0.45f, 0.55f ), 32.0f );
const Material Material::kYellowPlastic( Color( 0.75f, 0.75f, 0.0f ), Color( 0.6f, 0.6f, 0.5f ), 32.0f );


