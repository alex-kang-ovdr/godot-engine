

#ifndef _PB_WORLD_H_
#define _PB_WORLD_H_


#include <stddef.h>
#include <assert.h>
#include <math.h>
#include <float.h>

#include <vector>
#include <algorithm>

#include "pbHull.h"



//--------------------------
// Math
//--------------------------
struct pbVector;
struct pbMatrix;


#define PB_PI    ( (float)  3.141592654f )

#define PB_TO_RAD( degree ) ( ( degree ) * ( PB_PI / 180.0f ) )
#define PB_TO_DEG( radian ) ( ( radian ) * ( 180.0f / PB_PI ) )


//
// Vector
//
struct pbVector
{
	// Attributes
	float x, y, z;

	// Construction
	pbVector( void );
	pbVector( const float* v );
	pbVector( float x, float y, float z );

	// Conversion
	operator float*( void );
	operator const float*( void ) const;

	// Assignment
	pbVector& operator*=( const pbVector& v );
	pbVector& operator+=( const pbVector& v );
	pbVector& operator-=( const pbVector& v );

	// Unary operators
	pbVector operator-( void ) const;


	// Special vectors
	static const pbVector kZero;
	static const pbVector kAxisX;
	static const pbVector kAxisY;
	static const pbVector kAxisZ;

};


// Binary operators
pbVector operator*( const pbVector& v1, const pbVector& v2 );
pbVector operator+( const pbVector& v1, const pbVector& v2 );
pbVector operator-( const pbVector& v1, const pbVector& v2 );
pbVector operator*( float s, const pbVector& v );
pbVector operator*( const pbVector& v, float s );
pbVector operator/( const pbVector& v, float s );

bool operator==( const pbVector& v1, const pbVector& v2 );
bool operator!=( const pbVector& v1, const pbVector& v2 );


// Standard operations
pbVector pbVecMul( const pbVector& v1, const pbVector& v2 );
pbVector pbVecAdd( const pbVector& v1, const pbVector& v2 );
pbVector pbVecSub( const pbVector& v1, const pbVector& v2 );
pbVector pbVecCross( const pbVector& v1, const pbVector& v2 );
pbVector pbVecNormalize( const pbVector& v );

pbVector pbVecTransform( const pbVector& v, const pbMatrix& m );
pbVector pbVecTransformT( const pbVector& v, const pbMatrix& m );

float pbVecDot( const pbVector& v1, const pbVector& v2 );
float pbVecDistance( const pbVector& v1, const pbVector& v2 );
float pbVecLength( const pbVector& v );






//
// Matrix
//
struct pbMatrix
{
	// Attributes
	pbVector c1, c2, c3;

	// Construction
	pbMatrix( void );
	pbMatrix( const pbVector& c1, const pbVector& c2, const pbVector& c3 );


	// Special matrices
	static const pbMatrix kZero;
	static const pbMatrix kIdentity;

};


bool operator==( const pbMatrix& m1, const pbMatrix& m2 );
bool operator!=( const pbMatrix& m1, const pbMatrix& m2 );

pbMatrix operator*( const pbMatrix& m1, const pbMatrix& m2 );

pbMatrix pbMatIdentity( void );
pbMatrix pbMatScale( float sx, float sy, float sz );
pbMatrix pbMatRotationX( float rad );
pbMatrix pbMatRotationY( float rad );
pbMatrix pbMatRotationZ( float rad );



//
// Transform
//
struct pbTransform
{
	// Attributes
	pbMatrix mBasis;
	pbVector mOrigin;

	// Construction
	pbTransform( void );
	pbTransform( const pbMatrix& basis, const pbVector& origin );


	// Special matrices
	static const pbTransform kZero;
	static const pbTransform kIdentity;

};

bool operator==( const pbTransform& T1, const pbTransform& T2 );
bool operator!=( const pbTransform& T1, const pbTransform& T2 );







//--------------------------
// Shape types
//--------------------------
enum pbShapeType
{
	PB_SPHERE_SHAPE,
	PB_CAPSULE_SHAPE,
	PB_BOX_SHAPE,
	PB_POLYTOPE_SHAPE,
	PB_COMPOUND_SHAPE,
	PB_MESH_SHAPE

};

#include <iostream>
//--------------------------
// Shape base class
//--------------------------
class pbShape 
{
public:
	virtual ~pbShape( void )	{}

	pbShapeType getType( void ) const;

	void setFriction( float friction );
	float getFriction( void ) const;

	void setRestitution( float restitution );
	float getRestitution( void ) const;

	void setUserData( void* pUserData );
	void* getUserData( void ) const;



protected:
	pbShape( pbShapeType type );
	

	pbShapeType mType;
	float mFriction;
	float mRestitution;
	void* mpUserData;

};



//--------------------------
// Sphere shape
//--------------------------
class pbSphereShape : public pbShape
{
public:
	pbSphereShape( void );

	void setRadius( float radius );
	float getRadius( void ) const;
	

protected:
	float mRadius;

};



//--------------------------
// Capsule shape
//--------------------------
class pbCapsuleShape : public pbShape
{
public:
	pbCapsuleShape( void );

	void setRadius( float radius );
	float getRadius( void ) const;

	void setHeight( float height );
	float getHeight( void ) const;


protected:
	float mRadius;
	float mHeight;

};



//--------------------------
// Box shape
//--------------------------
class pbBoxShape : public pbShape
{
public:
	pbBoxShape( void );

	void setExtent( const pbVector& e );
	void setExtent( float ex, float ey, float ez );
	const pbVector& getExtent( void ) const;


protected:
	pbVector mExtent;

};



//--------------------------
// Polytope shape
//--------------------------
enum pbPolytopeType
{
	PB_PYRAMID_POLYTOPE,
	PB_BOX_POLYTOPE,
	PB_CONE_POLYTOPE,
	PB_CYLINDER_POLYTOPE,
	PB_WEDGE_POLYTOPE,
	PB_MESH_POLYTOPE,
	PB_CONVEX_HULL_POLYTOPE,
	PB_UNDEFINED_POLYTOPE
};


class pbPolytopeShape : public pbShape
{
public:
	pbPolytopeShape( void );
	~pbPolytopeShape( void );

	pbPolytopeType getPolytopeType( void ) const;
	
	void setPyramid( float r, float h );
	void setWedge( float w, float b, float h );
	void setBox( float ex, float ey, float ez );
	void setCone( float r, float h, int slices );
	void setCylinder( float r, float h, int slices );
	void setConvexHull(int vertexCount, const pbVector * vertices );
	void copyConvexHullFrom( const pbPolytopeShape& src );
	void setMesh( int vertexCount, const pbVector* vertices, int indexCount, const unsigned int* indices );

	void buildVertices( std::vector< pbVector >& out ) const;


	// Pyramid, Box, Cone and Cylinder only
	const pbVector& getGeometry( void ) const;

	// Mesh polytopes only
	int getVertexCount( void ) const;
	const float* getVertices( void ) const;
	const float* getNormals( void ) const;

	int getIndexCount( void ) const;
	const unsigned int* getIndices( void ) const;


protected:
	void buildPyramidVertices( std::vector< pbVector >& out, float r, float h ) const;
	void buildWedgeVertices( std::vector< pbVector >& out, float w, float b, float h ) const;
	void buildBoxVertices( std::vector< pbVector >& out, float ex, float ey, float ez ) const;
	void buildConeVertices( std::vector< pbVector >& out, float r, float h, int slices ) const;
	void buildCylinderVertices( std::vector< pbVector >& out, float r, float h, int slices ) const;
	void buildConvexHullVertices( std::vector< pbVector >& out ) const;
	void buildMeshVertices( std::vector< pbVector >& out ) const;


	pbPolytopeType mPolytopeType;
	pbVector mGeometry;
	int mSlices;

	int mVertexCount;
	pbVector* mVertices;
	pbVector* mNormals;

	int mIndexCount;
	unsigned int* mIndices;
		
};


//--------------------------
// Mesh shape
//--------------------------
class pbMeshShape : public pbShape
{
public:
	pbMeshShape( void );
	~pbMeshShape( void );

	void setPlane( float xLen, float zLen, int xUnits, int zUnits, float y = 0.0f, const pbVector& dp = pbVector::kZero );
	void setHeightfield( float xLen, float zLen, int xUnits, int zUnits, float waveHeight );
	void setTriangles( int vertexCount, const pbVector* vertices, int indexCount, const unsigned int* indices );
    void setTorus( float radius, float thickness, int majorSlices, int minorSlices);

	int getVertexCount( void ) const;
	const float* getVertices( void ) const;
	const float* getNormals( void ) const;

	int getIndexCount( void ) const;
	const unsigned int* getIndices( void ) const;


private:
	int mVertexCount;
	pbVector* mVertices;
	pbVector* mNormals;

	int mIndexCount;
	unsigned int* mIndices;

};


//--------------------------
// Compound shape
//--------------------------
class pbCompoundShape : public pbShape
{
public:
	pbCompoundShape( void );
	~pbCompoundShape( void );

	int getShapeCount( void ) const;
	const pbShape* getShape( int i ) const;
	const pbTransform& getTransform( int i ) const;

	void addShape( pbShape* pShape, const pbTransform& T = pbTransform::kIdentity );


private:
	std::vector< pbShape* > mShapes;
	std::vector< pbTransform > mTransforms;
};

//--------------------------

//--------------------------
// Body
//--------------------------
enum pbBodyQuality
{
	PB_DEBRIS_QUALITY,
	PB_NORMAL_QUALITY,
	PB_WELDING_QUALITY,
	PB_CRITICAL_QUALITY
};


struct pbBodyDesc
{	
	pbBodyDesc( void );

	pbBodyQuality mQuality;

	float mMass;
	float mInertiaScale;

	pbVector mPosition;
	pbMatrix mOrientation;
	pbVector mLinearVelocity;
	pbVector mAngularVelocity;

	float mLinearDamping;
	float mAngularDamping;

	bool mKeyframed;


	pbVector mCenterOfMassLocal;


	const pbShape* mpShape;
};


struct pbBodyRayCastResult
{
	pbVector mHitPosition;
	pbVector mHitNormal;
	float mHitTime;
};


class pbBody
{
public:
	virtual ~pbBody( void )	{}

	virtual void setPosition( const pbVector& p ) = 0;
	virtual void getPosition( pbVector& out ) const = 0;

	virtual void setOrientation( const pbMatrix& R ) = 0;
	virtual void getOrientation( pbMatrix& out ) const = 0;

	virtual void setLinearVelocity( const pbVector& v ) = 0;
	virtual void getLinearVelocity( pbVector& out ) const = 0;

	virtual void setAngularVelocity( const pbVector& w ) = 0;
	virtual void getAngularVelocity( pbVector& out ) const = 0;

	virtual void setMovement(const pbVector & d, float v) =0 ;

	virtual const pbShape* getShape( void ) const = 0;

	virtual void castRay( pbBodyRayCastResult& out, const pbVector& p, const pbVector& q ) const = 0;

};



//--------------------------
// Joints
//--------------------------
struct pbSphericalJointDesc
{
	// Construction
	pbSphericalJointDesc( void );

	// Mandatory parameters
	pbBody* mpBody1;
	pbBody* mpBody2;

	pbVector mAnchor;

};


struct pbPrismaticJointDesc
{
	// Construction
	pbPrismaticJointDesc( void );

	// Mandatory parameters
	pbBody* mpBody1;
	pbBody* mpBody2;

	pbVector mAnchor;
	pbVector mAxis;

	// Optional limit parameter
	bool mEnableLimit;
	float mLowerLimit;
	float mUpperLimit;

};


struct pbRevoluteJointDesc
{
	// Construction
	pbRevoluteJointDesc( void );

	// Mandatory parameters
	pbBody* mpBody1;
	pbBody* mpBody2;

	pbVector mAnchor;
	pbVector mAxis;

	// Optional limit parameter
	bool mEnableLimit;
	float mLowerLimit;
	float mUpperLimit;

	// Optional motor parameter
	bool mEnableMotor;
	float mTargetVelocity;
	float mMaxForce;

};


//------------------
//    Particles
//------------------

class pbParticleSystem{

public:
	virtual ~pbParticleSystem() {}

	virtual void createParticles(std::vector<pbVector> & positions,std::vector<pbVector> & velocities, std::vector<int> lifeTimes) = 0;
//	virtual void destroyParticles() =0;
	virtual const std::vector<pbVector> * getPositions() = 0;
	virtual void setTimeToLive(float timeToLive) = 0;

	virtual void createEmitter(const pbVector & pos, const pbVector & velocity, float rate = 10.0f, float cone_angle = PB_PI/4 ) = 0;


};

struct pbParticleSystemDesc{
	pbParticleSystemDesc(void);
	unsigned int maxParticles;
	//bool perParticleRestOffset;
	float timeToLive;
	float friction;
	float restitution;
};


//--------------------------
// World
//--------------------------
struct pbWorldRayCastResult
{
	pbBody* mpBody;

	pbVector mHitPosition;
	pbVector mHitNormal;
	float mHitTime;
};


enum pbWorldType 
{ 
	PB_HAVOK_WORLD, 
	PB_NPHAVOK_WORLD,
	PB_OLD_PHYSX_WORLD,
	PB_PHYSX_WORLD,
	PB_BULLET_WORLD,
	PB_SONY_WORLD,
	PB_WORLD_COUNT,
	


};




class pbWorld
{
public:
	virtual ~pbWorld( void )	{}
	virtual pbWorldType getType( void ) const = 0;
	virtual const char* getName( void ) const = 0;
	virtual int getMemory( void ) const = 0;

	virtual void setGravity( const pbVector& g ) = 0;
	virtual void getGravity( pbVector& out ) const = 0;

	virtual pbBody* createBody( const pbBodyDesc& desc ) = 0;

	virtual void destroyBody( pbBody* pBody ) = 0;

	virtual void addSphericalJoint( pbSphericalJointDesc& desc ) = 0;
	virtual void addPrismaticJoint( pbPrismaticJointDesc& desc ) = 0;
	virtual void addRevoluteJoint( pbRevoluteJointDesc& desc ) = 0;

	virtual void castRay( pbWorldRayCastResult& out, const pbVector& p, const pbVector& q ) const = 0;

	virtual void step( float dt ) = 0;


	virtual void markForRead( void ) { };
	virtual void unmarkForRead( void ) { };


	virtual pbParticleSystem * createParticleSystem(const pbParticleSystemDesc &desc) = 0;

	virtual const std::vector<pbVector> * getContacts(){return NULL;}

	//This needs to be called before any bodies are added to the scene
	//Using this will result in a performance hit and should thus not be used 
	//when running performance tests
	virtual void showContacts(){}



	virtual const float * getWorldColor() const =0;

	// Team / Channel Collision Profile & Overlap Query extensions (default no-op for legacy backends)
	enum pbCollisionProfile
	{
		PB_PROFILE_DEFAULT = 0,
		PB_PROFILE_RED = 1,
		PB_PROFILE_GREEN = 2,
		PB_PROFILE_BLUE = 3,
		PB_PROFILE_NO_COLLISION = 4
	};

	virtual void setBodyCollisionProfile( pbBody* pBody, unsigned int profile ) { (void)pBody; (void)profile; }
	virtual void setBodyStaticNoCollision( pbBody* pBody ) { (void)pBody; }
	virtual void queryBoxOverlap( const pbVector& center, const pbVector& halfExtents, unsigned int channelProfile, std::vector<pbBody*>& outBodies ) const { (void)center; (void)halfExtents; (void)channelProfile; outBodies.clear(); }

	// PlayForge v7-45: Symmetric batch raycast interface (default serial fallback; overridden with native MT worker pools in Jolt & Havok2025)
	virtual void castRaysBatch( int count, const pbVector* starts, const pbVector* ends, pbWorldRayCastResult* results ) const
	{
		for ( int i = 0; i < count; ++i )
			castRay( results[ i ], starts[ i ], ends[ i ] );
	}

	
};




// Utilities
void pbCreateRagdoll( pbWorld* pWorld );

pbBody * CreateOpenCone(float m,float r, float h,pbVector p, pbMatrix R,float * c, int slices,pbWorld * pWorld);



#include "pbWorld.inl"



#endif