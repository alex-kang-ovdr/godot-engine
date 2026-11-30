//-----------------------------------------------------------------------------
/**
	@file		Geometry.hpp

	@author		Dirk Gregorius
	@version	0.1
	@date		07/07/2007

	Basic geometry rendering

	Copyright(C) 2007 by D. Gregorius. All rights reserved.
*/
//-----------------------------------------------------------------------------
#ifndef _GFX_GEOMETRY_HPP_
#define _GFX_GEOMETRY_HPP_


	
//------------------------
// Geometry interface
//------------------------
class Geometry
	{
	public:
		virtual ~Geometry( void ) {}

		virtual void Draw( void ) const = 0;
	};


//------------------------
// Grid
//------------------------
class Grid : public Geometry
	{
	public:
		static Grid* Create( int size, float scale = 1.0f );
		virtual ~Grid( void );

		virtual void Draw( void ) const;

	private:
		Grid( void );

		void BuildData( int size, float scale );
		void StoreData( void );

		int             mNumVertices;
		float*          mpVertices;
		float*          mpColors;

		int             mNumIndices;
		unsigned short* mpIndices;

		unsigned int    mDisplayList;
	};


//------------------------
// Plane
//------------------------
class Rect : public Geometry
	{
	public:
		static Rect* Create( float xLen, float zLen, int xUnits, int zUnits, float y = 0.0f );
		virtual ~Rect( void );

		virtual void Draw( void ) const;

	private:
		Rect( void );

		void BuildData( float xLen, float zLen, int xUnits, int zUnits, float y );
		void StoreData( void );

		int             mNumVertices;
		float*          mpVertices;
		float*          mpNormals;
		float*          mpTexCoords;

		int             mNumIndices;
		unsigned short* mpIndices;

		unsigned int    mDisplayList;
	};


//------------------------
// Box
//------------------------
class Box : public Geometry
	{
	public:
		static Box* Create( float ex, float ey, float ez );
		virtual ~Box( void );

		virtual void Draw( void ) const;

	private:
		Box( void );

		void BuildData( float ex, float ey, float ez );
		void StoreData( void );

		int             mNumVertices;
		float*          mpVertices;
		float*          mpNormals;
		float*          mpTexCoords;

		int             mNumIndices;
		unsigned short* mpIndices;

		unsigned int    mDisplayList;
	};


//------------------------
// Sphere
//------------------------
class Sphere : public Geometry
	{
	public:
		static Sphere* Create( float radius, int slices = 12, int stacks = 12 );
		virtual ~Sphere( void );

		virtual void Draw( void ) const;

	private:
		Sphere( void );

		void BuildData( float radius, int slices, int stacks );
		void StoreData( void );

		int             mNumBodyVertices, mNumCapVertices;
		float*          mpVertices;
		float*          mpNormals;
		float*          mpTexCoords;

		int             mNumBodyIndices, mNumCapIndices;
		unsigned short* mpIndices;
		unsigned short* mpCapStart1;
		unsigned short* mpCapStart2;

		unsigned int    mDisplayList;
	};


//------------------------
// Cylinder
//------------------------
class Cylinder : public Geometry
	{
	public:
		static Cylinder* Create( float radius, float height, int slices = 12 );
		virtual ~Cylinder( void );

		void Draw( void ) const;

	private:
		Cylinder( void );

		void BuildData( float radius, float height, int slices );
		void StoreData( void );

		int             mNumBodyVertices, mNumCapVertices;
		float*          mpVertices;
		float*          mpNormals;
		float*          mpTexCoords;

		int             mNumBodyIndices, mNumCapIndices;
		unsigned short* mpIndices;
		unsigned short* mpCapStart1;
		unsigned short* mpCapStart2;

		unsigned int    mDisplayList;
	};


//------------------------
// Cone
//------------------------
class Cone : public Geometry
	{
	public:
		static Cone* Create( float radius, float height, int slices = 12 );
		virtual ~Cone( void );

		void Draw( void ) const;

	private:
		Cone( void );

		void BuildData( float radius, float height, int slices );
		void StoreData( void );

		int             mNumBodyVertices, mNumCapVertices;
		float*          mpVertices;
		float*          mpNormals;
		float*          mpTexCoords;

		int             mNumBodyIndices, mNumCapIndices;
		unsigned short* mpIndices;
		unsigned short* mpCapStart;

		unsigned int    mDisplayList;
	};

//------------------------
// circle
//------------------------
class Circle : public Geometry
	{
	public:
		static Circle* Create( float radius, int slices );
		virtual ~Circle( void );

		void Draw( void ) const;

	private:
		Circle( void );

		void BuildData( float radius,  int slices );
		void StoreData( void );

		int             mNumVertices;
		float*          mpVertices;

		int             mNumIndices;
		unsigned short* mpIndices;



		unsigned int    mDisplayList;
	};



//------------------------
// Wedge
//------------------------
class Wedge : public Geometry
	{
	public:
		static Wedge* Create( float width, float breadh, float height);
		virtual ~Wedge( void );

		void Draw( void ) const;

	private:
		Wedge( void );

		void BuildData( float width, float breadth,float height);
		void StoreData( void );


		float*          mpVertices;
		float*          mpNormals;
		float*          mpTexCoords;


		unsigned short* mpIndices;

		unsigned int    mDisplayList;
	};

#endif