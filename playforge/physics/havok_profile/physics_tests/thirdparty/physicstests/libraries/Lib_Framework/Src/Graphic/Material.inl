//-----------------------------------------------------------------------------
//  Material.inl
//
//  Copyright(C) 2007 by D. Gregorius. All rights reserved.
//-----------------------------------------------------------------------------


inline
Material::Material( void )
	{
	}


inline
Material::Material( const Color& diffuse, const Color& specular, float shininess )
	: mDiffuse( diffuse )
	, mSpecular( specular )
	, mShininess( shininess )
	{
	}


inline
void Material::SetDiffuseColor( const Color& diffuse )
	{
	mDiffuse = diffuse;
	}


inline
const Color& Material::GetDiffuseColor( void ) const
	{
	return mDiffuse;
	}


inline
void Material::SetSpecularColor( const Color& specular )
	{
	mSpecular = specular;
	}


inline
const Color& Material::GetSpecularColor( void ) const
	{
	return mSpecular;
	}


inline
void Material::SetShininess( float shininess )
	{
	mShininess = shininess;
	}


inline
float Material::GetShininess( void ) const
	{
	return mShininess;
	}






