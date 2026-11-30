//-----------------------------------------------------------------------------
/**
	@file		Material.hpp

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Basic material type and operations
 
	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _GFX_MATERIAL_HPP_
#define _GFX_MATERIAL_HPP_


#include "Graphic/Color.hpp"



class Material
	{
	public:
		// Construction
		Material( void );
		Material( const Color& diffuse, const Color& specular, float shininess );
			
		// Accessors / Mutators
		void SetDiffuseColor( const Color& diffuse );	
		const Color& GetDiffuseColor( void ) const;

		void SetSpecularColor( const Color& specular );
		const Color& GetSpecularColor( void ) const;

		void SetShininess( float shininess );
		float GetShininess( void ) const;
		
		// Operations
		void Apply( void ) const;
		
		// Special materials
		static const Material kBlackRubber;
		static const Material kWhiteRubber;
		static const Material kRedRubber;
		static const Material kGreenRubber;
		static const Material kBlueRubber;
		static const Material kYellowRubber;

		static const Material kBlackPlastic;
		static const Material kWhitePlastic;
		static const Material kRedPlastic;
		static const Material kGreenPlastic;
		static const Material kBluePlastic;
		static const Material kYellowPlastic;

	private:
		Color mDiffuse;
		Color mSpecular;
		float mShininess;
	
	};



#include "Graphic/Material.inl"


#endif