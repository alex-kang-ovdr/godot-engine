

//--------------------------
// Math
//--------------------------
inline
pbVector::pbVector( void )
{

}


inline
pbVector::pbVector( const float* v )
: x( v[ 0 ] )
, y( v[ 1 ] )
, z( v[ 2 ] )
{

}


inline
pbVector::pbVector( float x1, float x2, float x3 )
: x( x1 )
, y( x2 )
, z( x3 )
{

}


inline
pbVector::operator float*( void )
{
	return &x;
}


inline
pbVector::operator const float*( void ) const
{
	return &x;
}


inline
pbVector& pbVector::operator*=( const pbVector& v )
{
	x *= v.x;
	y *= v.y;
	z *= v.z;

	return *this;
}


inline
pbVector& pbVector::operator+=( const pbVector& v )
{
	x += v.x;
	y += v.y;
	z += v.z;

	return *this;
}


inline
pbVector& pbVector::operator-=( const pbVector& v )
{
	x -= v.x;
	y -= v.y;
	z -= v.z;

	return *this;
}


inline
pbVector pbVector::operator-( void ) const
{
	return pbVector( -x, -y, -z );
}


inline
pbVector operator*( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.x * v2.x, v1.y * v2.y, v1.z * v2.z );
}


inline
pbVector operator+( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.x + v2.x, v1.y + v2.y, v1.z + v2.z );
}


inline
pbVector operator-( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.x - v2.x, v1.y - v2.y, v1.z - v2.z );
}


inline
pbVector operator*( float s, const pbVector& v )
{
	return pbVector( s * v.x, s * v.y, s * v.z );
}


inline
pbVector operator*( const pbVector& v, float s )
{
	return pbVector( v.x * s, v.y * s, v.z * s );
}


inline
pbVector operator/( const pbVector& v, float s )
{
	return pbVector( v.x / s, v.y / s, v.z / s );
}


inline
bool operator==( const pbVector& v1, const pbVector& v2 )
{
	return v1.x == v2.x && v1.y == v2.y && v1.y == v2.z;
}


inline
bool operator!=( const pbVector& v1, const pbVector& v2 )
{
	return v1.x != v2.x || v1.y != v2.y || v1.y != v2.z;
}


inline
pbVector pbVecMul( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.x * v2.x, v1.y * v2.y, v1.z * v2.z );
}


inline
pbVector pbVecAdd( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.x + v2.x, v1.y + v2.y, v1.z + v2.z );
}


inline
pbVector pbVecSub( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.x - v2.x, v1.y - v2.y, v1.z - v2.z );
}


inline
pbVector pbVecCross( const pbVector& v1, const pbVector& v2 )
{
	return pbVector( v1.y * v2.z - v1.z * v2.y, v1.z * v2.x - v1.x * v2.z, v1.x * v2.y - v1.y * v2.x );
}



inline
pbVector pbVecNormalize( const pbVector& v )
{
	float length = sqrtf( v.x * v.x + v.y * v.y + v.z * v.z );
	if ( length > 0.0f )
	{
		return pbVector( v.x / length, v.y / length, v.z / length );
	}

	return pbVector::kZero;
}


inline
pbVector pbVecTransform( const pbMatrix& m, const pbVector& v )
{
	return pbVector( m.c1.x * v.x + m.c2.x * v.y + m.c3.x * v.z,
					 m.c1.y * v.x + m.c2.y * v.y + m.c3.y * v.z,
					 m.c1.z * v.x + m.c2.z * v.y + m.c3.z * v.z ); 
}


inline
pbVector pbVecTransformT( const pbMatrix& m, const pbVector& v )
{
	return pbVector( pbVecDot( m.c1, v ), pbVecDot( m.c2, v ), pbVecDot( m.c3, v ) );
}


inline
float pbVecDot( const pbVector& v1, const pbVector& v2 )
{
	return v1.x * v2.x + v1.y * v2.y + v1.z * v2.z;
}


inline
float pbVecDistance( const pbVector& v1, const pbVector& v2 )
{
	float dx = v2.x - v1.x;
	float dy = v2.y - v1.y;
	float dz = v2.z - v1.z;

	return sqrtf( dx * dx + dy * dy + dz * dz );
}


inline
float pbVecLength( const pbVector& v )
{
	return sqrtf( v.x * v.x + v.y * v.y + v.z * v.z );
}


inline
pbMatrix::pbMatrix( void )
{

}


inline
pbMatrix::pbMatrix( const pbVector& _c1, const pbVector& _c2, const pbVector& _c3 )
: c1( _c1 )
, c2( _c2 )
, c3( _c3 )
{

}


inline
bool operator==( const pbMatrix& m1, const pbMatrix& m2 )
{
	return m1.c1 == m2.c1 && m1.c2 == m2.c2 && m1.c3 == m2.c3;
}


inline
bool operator!=( const pbMatrix& m1, const pbMatrix& m2 )
{
	return m1.c1 != m2.c1 || m1.c2 != m2.c2 || m1.c3 != m2.c3;
}

inline
pbMatrix operator*( const pbMatrix& m1, const pbMatrix& m2 )
{
	return pbMatrix(
		pbVector(pbVecDot(pbVector(m1.c1.x,m1.c2.x,m1.c3.x),m2.c1)
		, pbVecDot(pbVector(m1.c1.y,m1.c2.y,m1.c3.y),m2.c1)
		, pbVecDot(pbVector(m1.c1.z,m1.c2.z,m1.c3.z),m2.c1))
		,
		pbVector(pbVecDot(pbVector(m1.c1.x,m1.c2.x,m1.c3.x),m2.c2)
		, pbVecDot(pbVector(m1.c1.y,m1.c2.y,m1.c3.y),m2.c2)
		, pbVecDot(pbVector(m1.c1.z,m1.c2.z,m1.c3.z),m2.c2))
		,
		pbVector(pbVecDot(pbVector(m1.c1.x,m1.c2.x,m1.c3.x),m2.c3)
		, pbVecDot(pbVector(m1.c1.y,m1.c2.y,m1.c3.y),m2.c3)
		, pbVecDot(pbVector(m1.c1.z,m1.c2.z,m1.c3.z),m2.c3)));
}


inline
pbMatrix pbMatIdentity( void )
{
	pbVector c1, c2, c3;
	c1.x = 1.0f; c2.x = 0.0f; c3.x = 0.0f; 
	c1.y = 0.0f; c2.y = 1.0f; c3.y = 0.0f; 
	c1.z = 0.0f; c2.z = 0.0f; c3.z = 1.0f; 

	return pbMatrix( c1, c2, c3 );
}


inline
pbMatrix pbMatScale( float sx, float sy, float sz )
{
	pbVector c1, c2, c3;
	c1.x =   sx; c2.x = 0.0f; c3.x = 0.0f; 
	c1.y = 0.0f; c2.y =   sy; c3.y = 0.0f; 
	c1.z = 0.0f; c2.z = 0.0f; c3.z =   sz; 

	return pbMatrix( c1, c2, c3 );
}


inline
pbMatrix pbMatRotationX( float rad )
{
	float s = sinf( rad );
	float c = cosf( rad );

	pbVector c1, c2, c3;
	c1.x = 1.0f; c2.x = 0.0f; c3.x = 0.0f; 
	c1.y = 0.0f; c2.y =    c; c3.y =   -s; 
	c1.z = 0.0f; c2.z =    s; c3.z =    c; 

	return pbMatrix( c1, c2, c3 );
}


inline
pbMatrix pbMatRotationY( float rad )
{
	float s = sinf( rad );
	float c = cosf( rad );

	pbVector c1, c2, c3;
	c1.x =    c; c2.x = 0.0f; c3.x =    s; 
	c1.y = 0.0f; c2.y = 1.0f; c3.y = 0.0f; 
	c1.z =   -s; c2.z = 0.0f; c3.z =    c; 

	return pbMatrix( c1, c2, c3 );
}


inline
pbMatrix pbMatRotationZ( float rad )
{
	float s = sinf( rad );
	float c = cosf( rad );

	pbVector c1, c2, c3;
	c1.x =    c; c2.x =   -s; c3.x = 0.0f; 
	c1.y =    s; c2.y =    c; c3.y = 0.0f; 
	c1.z = 0.0f; c2.z = 0.0f; c3.z = 1.0f; 

	return pbMatrix( c1, c2, c3 );
}



inline
pbTransform::pbTransform( void )
{
	
}


inline
pbTransform::pbTransform( const pbMatrix& basis, const pbVector& origin )
: mBasis( basis )
, mOrigin( origin )
{

}


inline
bool operator==( const pbTransform& T1, const pbTransform& T2 )
{
	return T1.mBasis == T2.mBasis && T1.mOrigin == T2.mOrigin;
}


inline
bool operator!=( const pbTransform& T1, const pbTransform& T2 )
{
	return T1.mBasis != T2.mBasis || T1.mOrigin != T2.mOrigin;
}



//--------------------------
// Shape
//--------------------------
inline
pbShape::pbShape( pbShapeType type )
: mType( type )
, mFriction( 1.0f )
, mRestitution( 0.0f )
, mpUserData( NULL )
{

}


inline
pbShapeType pbShape::getType( void ) const
{
	return mType;
}


inline
void pbShape::setFriction( float friction )
{
	assert( friction >= 0.0f && friction <= 1.0f );
	mFriction = friction;
}


inline
float pbShape::getFriction( void ) const
{
	return mFriction;
}


inline
void pbShape::setRestitution( float restitution )
{
	assert( restitution >= 0.0f && restitution <= 1.0f );
	mRestitution = restitution;
}


inline
float pbShape::getRestitution( void ) const
{
	return mRestitution;
}


inline
void pbShape::setUserData( void* pUserData )
{
	mpUserData = pUserData;
}


inline
void* pbShape::getUserData( void ) const
{
	return mpUserData;
}


//--------------------------
// Sphere shape
//--------------------------
inline
pbSphereShape::pbSphereShape( void )
: pbShape( PB_SPHERE_SHAPE )
, mRadius( 1.0f )
{

}


inline
void pbSphereShape::setRadius( float radius )
{
	assert( radius > 0.0f );
	mRadius = radius;
}


inline
float pbSphereShape::getRadius( void ) const
{
	return mRadius;
}



//--------------------------
// Capsule shape
//--------------------------
inline
pbCapsuleShape::pbCapsuleShape( void )
: pbShape( PB_CAPSULE_SHAPE )
, mRadius( 1.0f )
, mHeight( 1.0f )
{

}


inline
void pbCapsuleShape::setRadius( float radius )
{
	assert( radius > 0.0f );
	mRadius = radius;
}


inline
float pbCapsuleShape::getRadius( void ) const
{
	return mRadius;
}


inline
void pbCapsuleShape::setHeight( float height )
{
	assert( height > 0.0f );
	mHeight = height;
}


inline
float pbCapsuleShape::getHeight( void ) const
{
	return mHeight;
}


//--------------------------
// Box shape
//--------------------------
inline
pbBoxShape::pbBoxShape( void )
: pbShape( PB_BOX_SHAPE )
, mExtent( 1.0f, 1.0f, 1.0f )
{

}


inline
void pbBoxShape::setExtent( const pbVector& e )
{
	assert( e.x > 0.0f );
	assert( e.y > 0.0f );
	assert( e.z > 0.0f );

	mExtent = e;
}


inline
void pbBoxShape::setExtent( float ex, float ey, float ez )
{
	assert( ex > 0.0f );
	assert( ey > 0.0f );
	assert( ez > 0.0f );

	mExtent.x = ex;
	mExtent.y = ey;
	mExtent.z = ez;
}


inline
const pbVector& pbBoxShape::getExtent( void ) const
{
	return mExtent;
}
	

//--------------------------
// Polytope shape
//--------------------------
inline
pbPolytopeShape::pbPolytopeShape( void )
: pbShape( PB_POLYTOPE_SHAPE )
, mPolytopeType( PB_UNDEFINED_POLYTOPE )
, mGeometry( 0.0f, 0.0f, 0.0f )
, mSlices( 0 )
, mVertexCount( 0 )
, mVertices( NULL )
, mNormals( NULL )
, mIndexCount( 0 )
, mIndices( NULL )
{

}


inline
pbPolytopeShape::~pbPolytopeShape( void )
{
	delete mIndices;
	delete mNormals;
	delete mVertices;
}


inline
pbPolytopeType pbPolytopeShape::getPolytopeType( void ) const
{
	return mPolytopeType;
}


inline
const pbVector& pbPolytopeShape::getGeometry( void ) const
{
	return mGeometry;
}


inline
void pbPolytopeShape::setPyramid( float r, float h )
{
	assert( r > 0.0f );
	assert( h > 0.0f );


	mPolytopeType = PB_PYRAMID_POLYTOPE;

	mGeometry[ 0 ] = r;
	mGeometry[ 1 ] = h;

	mSlices = 0;
}


inline
void pbPolytopeShape::setWedge( float w, float b, float h )
{
	assert( w > 0.0f );
	assert( b > 0.0f );
	assert( h > 0.0f );


	mPolytopeType = PB_WEDGE_POLYTOPE;

	mGeometry[ 0 ] = w;
	mGeometry[ 1 ] = b;
	mGeometry[ 2 ] = h;

	mSlices = 0;
}


inline
void pbPolytopeShape::setBox( float ex, float ey, float ez )
{	
	assert( ex > 0.0f );
	assert( ey > 0.0f );
	assert( ez > 0.0f );


	mPolytopeType = PB_BOX_POLYTOPE;

	mGeometry[ 0 ] = ex;
	mGeometry[ 1 ] = ey;
	mGeometry[ 2 ] = ez;

	mSlices = 0;
}


inline
void pbPolytopeShape::setCone( float r, float h, int slices )
{
	assert( r > 0.0f );
	assert( h > 0.0f );


	mPolytopeType = PB_CONE_POLYTOPE;

	mGeometry[ 0 ] = r;
	mGeometry[ 1 ] = h;

	mSlices = slices;
}


inline
void pbPolytopeShape::setCylinder( float r, float h, int slices )
{
	assert( r > 0.0f );
	assert( h > 0.0f );


	mPolytopeType = PB_CYLINDER_POLYTOPE;

	mGeometry[ 0 ] = r;
	mGeometry[ 1 ] = h;

	mSlices = slices;
}

inline
void pbPolytopeShape::setConvexHull(int vertexCount, const pbVector * vertices )
{
	assert(vertexCount > 3);
	assert(vertices != NULL);
   
	mPolytopeType = PB_CONVEX_HULL_POLYTOPE;

	HullDesc convexHullDesc(QF_TRIANGLES,vertexCount, (float*)vertices, sizeof(pbVector));
	convexHullDesc.mNormalEpsilon = 0.005f;
	convexHullDesc.mSkinWidth = 0.05f;
	HullResult result;

	HullError err = pbGetHullLibrary().CreateConvexHull(convexHullDesc,result);
	if(err == QE_FAIL)
	{
		mPolytopeType = PB_BOX_POLYTOPE;
		
		mGeometry[ 0 ] = 0.5f;
		mGeometry[ 1 ] = 0.5f;
		mGeometry[ 2 ] = 0.5f;

		mSlices = 0;
		return;
	}

	mVertexCount = result.mNumOutputVertices;
	mVertices = new pbVector[mVertexCount];
	memcpy(mVertices,result.mOutputVertices,mVertexCount*sizeof(pbVector));

	mIndexCount = result.mNumIndices;
	mIndices = new unsigned int[mIndexCount];
	memcpy(mIndices,result.mIndices,mIndexCount*sizeof(unsigned int));

	mNormals = new pbVector[mVertexCount];
	memset(mNormals,0,mVertexCount*sizeof(pbVector));
	for(unsigned int i = 0; i<result.mNumFaces; ++i)
	{
		int idx1  = mIndices[i*3];
		int idx2  = mIndices[i*3 + 1];
		int idx3  = mIndices[i*3 + 2];
		pbVector& v1 = mVertices[idx1];
		pbVector& v2 = mVertices[idx2];
		pbVector& v3 = mVertices[idx3];
		mNormals[idx1] += pbVecCross(v2-v1, v3-v1);
		mNormals[idx2] += pbVecCross(v2-v1, v3-v1);
		mNormals[idx3] += pbVecCross(v2-v1, v3-v1);
	}

	for(int i = 0; i< mVertexCount; ++ i)
	{
		mNormals[i] = pbVecNormalize(mNormals[i]);
	}

	pbGetHullLibrary().ReleaseResult(result);



}


inline
void pbPolytopeShape::copyConvexHullFrom( const pbPolytopeShape& src )
{
	delete [] mVertices; mVertices = NULL;
	delete [] mNormals;  mNormals = NULL;
	delete [] mIndices;  mIndices = NULL;

	mPolytopeType = src.mPolytopeType;
	mGeometry = src.mGeometry;
	mSlices = src.mSlices;
	mVertexCount = src.mVertexCount;
	mIndexCount = src.mIndexCount;

	if ( mVertexCount > 0 && src.mVertices != NULL )
	{
		mVertices = new pbVector[ mVertexCount ];
		memcpy( mVertices, src.mVertices, mVertexCount * sizeof( pbVector ) );
	}
	if ( mVertexCount > 0 && src.mNormals != NULL )
	{
		mNormals = new pbVector[ mVertexCount ];
		memcpy( mNormals, src.mNormals, mVertexCount * sizeof( pbVector ) );
	}
	if ( mIndexCount > 0 && src.mIndices != NULL )
	{
		mIndices = new unsigned int[ mIndexCount ];
		memcpy( mIndices, src.mIndices, mIndexCount * sizeof( unsigned int ) );
	}
}


inline
void pbPolytopeShape::setMesh( int vertexCount, const pbVector* vertices, int indexCount, const unsigned int* indices )
{
	assert( vertexCount > 0 );
	assert( vertices != NULL );
	assert( indexCount > 0 );
	assert( indices != NULL );


	mPolytopeType = PB_MESH_POLYTOPE;

	mVertexCount = vertexCount;
	mVertices = new pbVector[ vertexCount ];
	memcpy( mVertices, vertices, vertexCount * sizeof( pbVector ) );

	mNormals = new pbVector[ vertexCount ];
	memset( mNormals, 0, vertexCount * sizeof( pbVector ) );
	
	for ( int i = 0; i < indexCount / 3; ++i )
	{
		int i1 = indices[   3*i   ]; 
		int i2 = indices[ 3*i + 1 ]; 
		int i3 = indices[ 3*i + 2 ]; 

		const pbVector& v1 = mVertices[ i1 ];
		const pbVector& v2 = mVertices[ i2 ];
		const pbVector& v3 = mVertices[ i3 ];

		pbVector e1 = v2 - v1;
		pbVector e2 = v3 - v1;

		pbVector n = pbVecCross( e1, e2 );

		mNormals[ i1 ] += n;
		mNormals[ i2 ] += n;
		mNormals[ i3 ] += n;
	}

	for ( int i = 0; i < vertexCount; ++i )
	{
		mNormals[ i ] = pbVecNormalize( mNormals[ i ] );
	}
	

	mIndexCount = indexCount;
	mIndices = new unsigned int[ indexCount ];
}


inline
int pbPolytopeShape::getVertexCount( void ) const
{
	return mVertexCount;
}


inline
const float* pbPolytopeShape::getVertices( void ) const
{
	return reinterpret_cast< const float* >( mVertices );
}


inline
const float* pbPolytopeShape::getNormals( void ) const
{
	return reinterpret_cast< const float* >( mNormals );
}


inline
int pbPolytopeShape::getIndexCount( void ) const
{
	return mIndexCount;
}


inline
const unsigned int* pbPolytopeShape::getIndices( void ) const
{
	return mIndices;
}



//--------------------------
// Mesh shape
//--------------------------
inline
pbMeshShape::pbMeshShape( void )
: pbShape( PB_MESH_SHAPE )
, mVertexCount( 0 )
, mVertices( NULL )
, mNormals( NULL )
, mIndexCount( 0 )
, mIndices( NULL )
{

}


inline
pbMeshShape::~pbMeshShape( void )
{
	delete mIndices;
	delete mNormals;
	delete mVertices;
}


inline
void pbMeshShape::setPlane( float xLen, float zLen, int xUnits, int zUnits, float y, const pbVector& dp )
{
	mVertexCount = ( xUnits + 1 ) * ( zUnits + 1 );
	
	mVertices  = new pbVector[ mVertexCount ];
	mNormals   = new pbVector[ mVertexCount ];

	pbVector* pVertices  = mVertices;
	pbVector* pNormals   = mNormals;

	float xStep = xLen / xUnits;
	float zStep = zLen / zUnits;

	float z = 0.5f * zLen;
	for ( int i = 0; i <= zUnits; ++i )
	{
		float x = -0.5f * xLen;
		for ( int k = 0; k <= xUnits; ++k )
		{
			float s = ( k & 1 ) == 0 ? 0.0f : 1.0f;

			*pVertices++ = pbVector( x, y, z ) + s * dp;
			*pNormals++ = pbVector( 0.0f, 1.0f, 0.0f );
			
			x += xStep;
		}

		z -= zStep;
	}

	// Index buffer
	mIndexCount = 6 * xUnits * zUnits;
	
	mIndices = new unsigned int[ mIndexCount ];
	unsigned int* pIndices = mIndices;

	for ( int i = 0; i < zUnits; ++i )
	{
		for( int k = 0; k < xUnits; ++k )
		{
			// Triangle #1  ACB
			pIndices[ 0 ] = static_cast<unsigned short>( (i + 0) * (xUnits + 1) + (k + 0) );
			pIndices[ 1 ] = static_cast<unsigned short>( (i + 0) * (xUnits + 1) + (k + 1) );
			pIndices[ 2 ] = static_cast<unsigned short>( (i + 1) * (xUnits + 1) + (k + 1) );
			pIndices += 3;

			// Triangle #2  BCD
			pIndices[ 0 ] = static_cast<unsigned short>( (i + 0) * (xUnits + 1) + (k + 0) );
			pIndices[ 1 ] = static_cast<unsigned short>( (i + 1) * (xUnits + 1) + (k + 1) );
			pIndices[ 2 ] = static_cast<unsigned short>( (i + 1) * (xUnits + 1) + (k + 0) );
			pIndices += 3;
		}
	}
}


inline
void pbMeshShape::setHeightfield(  float xLen, float zLen, int xUnits, int zUnits, float waveHeight )
{
	mVertexCount = ( xUnits + 1 ) * ( zUnits + 1 );

	mVertices  = new pbVector[ mVertexCount ];
	mNormals   = new pbVector[ mVertexCount ];

	pbVector* pVertices  = mVertices;
	pbVector* pNormals   = mNormals;

	float xStep = xLen / xUnits;
	float zStep = zLen / zUnits;

	float z = 0.5f * zLen;
	for ( int i = 0; i <= zUnits; ++i )
	{
		float x = -0.5f * xLen;
		for ( int k = 0; k <= xUnits; ++k )
		{
			float y = 1.0f + waveHeight * sinf( x ) * cosf( z );

			*pVertices++ = pbVector( x, y, z );
			*pNormals++ = pbVector( 0.0f, 1.0f, 0.0f );

			x += xStep;
		}

		z -= zStep;
	}

	// Index buffer
	mIndexCount = 6 * xUnits * zUnits;

	mIndices = new unsigned int[ mIndexCount ];
	unsigned int* pIndices = mIndices;

	for ( int i = 0; i < zUnits; ++i )
	{
		for( int k = 0; k < xUnits; ++k )
		{
			// Triangle #1  ACB
			*pIndices++ = static_cast<unsigned short>( (i + 0) * (xUnits + 1) + (k + 0) );
			*pIndices++ = static_cast<unsigned short>( (i + 0) * (xUnits + 1) + (k + 1) );
			*pIndices++ = static_cast<unsigned short>( (i + 1) * (xUnits + 1) + (k + 1) );

			// Triangle #2  BCD
			*pIndices++ = static_cast<unsigned short>( (i + 0) * (xUnits + 1) + (k + 0) );
			*pIndices++ = static_cast<unsigned short>( (i + 1) * (xUnits + 1) + (k + 1) );
			*pIndices++ = static_cast<unsigned short>( (i + 1) * (xUnits + 1) + (k + 0) );
		}
	}
}


inline
void pbMeshShape::setTriangles( int vertexCount, const pbVector* vertices, int indexCount, const unsigned int* indices )
{
	assert( vertexCount > 0 );
	assert( vertices != NULL );
	assert( indexCount > 0 );
	assert( indices != NULL );

	mVertexCount = vertexCount;
	mVertices = new pbVector[ vertexCount ];
	memcpy( mVertices, vertices, vertexCount * sizeof( pbVector ) );

	mNormals = new pbVector[ vertexCount ];
	memset( mNormals, 0, vertexCount * sizeof( pbVector ) );

	for ( int i = 0; i < indexCount / 3; ++i )
	{
		int i1 = indices[   3*i   ]; 
		int i2 = indices[ 3*i + 1 ]; 
		int i3 = indices[ 3*i + 2 ]; 

		const pbVector& v1 = mVertices[ i1 ];
		const pbVector& v2 = mVertices[ i2 ];
		const pbVector& v3 = mVertices[ i3 ];

		pbVector e1 = v2 - v1;
		pbVector e2 = v3 - v1;

		pbVector n = pbVecCross( e1, e2 );

		mNormals[ i1 ] += n;
		mNormals[ i2 ] += n;
		mNormals[ i3 ] += n;
	}

	for ( int i = 0; i < vertexCount; ++i )
	{
		mNormals[ i ] = pbVecNormalize( mNormals[ i ] );
	}


	mIndexCount = indexCount;
	mIndices = new unsigned int[ indexCount ];
	memcpy( mIndices, indices, indexCount * sizeof( int ) );
}


inline
int pbMeshShape::getVertexCount( void ) const
{
	return mVertexCount;
}


inline
const float* pbMeshShape::getVertices( void ) const
{
	return reinterpret_cast< const float* >( mVertices );
}


inline
const float* pbMeshShape::getNormals( void ) const
{
	return reinterpret_cast< const float* >( mNormals );
}


inline
int pbMeshShape::getIndexCount( void ) const
{
	return mIndexCount;
}


inline
const unsigned int* pbMeshShape::getIndices( void ) const
{
	return mIndices;
}



//--------------------------
// Compound shape
//--------------------------
inline 
pbCompoundShape::pbCompoundShape( void )
: pbShape( PB_COMPOUND_SHAPE )
{

}


inline 
pbCompoundShape::~pbCompoundShape( void )
{
	for ( std::size_t i = 0; i < mShapes.size(); ++i )
	{
		delete mShapes[ i ];
	}
}


inline
int pbCompoundShape::getShapeCount( void ) const
{
	return int( mShapes.size() );
}


inline
const pbShape* pbCompoundShape::getShape( int i ) const
{
	return mShapes[ i ];
}


inline
const pbTransform& pbCompoundShape::getTransform( int i ) const
{
	return mTransforms[ i ];
}


inline
void pbCompoundShape::addShape( pbShape* pShape, const pbTransform& T )
{
	mShapes.push_back( pShape );
	mTransforms.push_back( T );
}



//--------------------------
// Body
//--------------------------
inline
pbBodyDesc::pbBodyDesc( void )
: mQuality( PB_NORMAL_QUALITY )
, mMass( 0.0f )
, mInertiaScale( 1.0f )
, mPosition( pbVector::kZero )
, mOrientation( pbMatrix::kIdentity )
, mLinearVelocity( pbVector::kZero )
, mAngularVelocity( pbVector::kZero )
, mLinearDamping( 0.0f )
, mAngularDamping( 0.0f )
, mKeyframed(false)
, mCenterOfMassLocal(pbVector::kZero)
, mpShape( NULL )
{
}


//--------------------------
// Joints
//--------------------------
inline
pbSphericalJointDesc::pbSphericalJointDesc( void )
: mpBody1( NULL ) 
, mpBody2( NULL )
{

}


inline
pbPrismaticJointDesc::pbPrismaticJointDesc( void )
: mpBody1( NULL ) 
, mpBody2( NULL )
, mEnableLimit( false )
, mLowerLimit( -FLT_MAX )
, mUpperLimit(  FLT_MAX )
{

}


inline
pbRevoluteJointDesc::pbRevoluteJointDesc( void )
: mpBody1( NULL ) 
, mpBody2( NULL )
, mEnableLimit( false )
, mLowerLimit( -FLT_MAX )
, mUpperLimit(  FLT_MAX )
, mEnableMotor( false )
, mTargetVelocity( 0.0f )
, mMaxForce( 0.0f )
{

}



inline 
pbParticleSystemDesc::pbParticleSystemDesc(void)
: maxParticles(100)
, timeToLive(100)
, friction(0.5f)
, restitution(0.2f)
{

}




