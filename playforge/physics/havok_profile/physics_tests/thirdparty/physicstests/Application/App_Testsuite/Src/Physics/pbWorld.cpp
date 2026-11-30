

#include <Physics/pbWorld.h>
#include <cmath>


const pbVector pbVector::kZero( 0.0f, 0.0f, 0.0f );
const pbVector pbVector::kAxisX( 1.0f, 0.0f, 0.0f );
const pbVector pbVector::kAxisY( 0.0f, 1.0f, 0.0f );
const pbVector pbVector::kAxisZ( 0.0f, 0.0f, 1.0f );

const pbMatrix pbMatrix::kZero( pbVector( 0.0f, 0.0f, 0.0f ), pbVector( 0.0f, 0.0f, 0.0f ), pbVector( 0.0f, 0.0f, 0.0f ) );
const pbMatrix pbMatrix::kIdentity( pbVector( 1.0f, 0.0f, 0.0f ), pbVector( 0.0f, 1.0f, 0.0f ), pbVector( 0.0f, 0.0f, 1.0f ) );

const pbTransform pbTransform::kZero( pbMatrix( pbVector( 0.0f, 0.0f, 0.0f ), pbVector( 0.0f, 0.0f, 0.0f ), pbVector( 0.0f, 0.0f, 0.0f ) ), pbVector( 0.0f, 0.0f, 0.0f ) );
const pbTransform pbTransform::kIdentity( pbMatrix( pbVector( 1.0f, 0.0f, 0.0f ), pbVector( 0.0f, 1.0f, 0.0f ), pbVector( 0.0f, 0.0f, 1.0f ) ), pbVector( 0.0f, 0.0f, 0.0f ) );




//--------------------------
// Polytope shape
//--------------------------
void pbPolytopeShape::buildVertices( std::vector< pbVector >& out ) const
{
	switch ( mPolytopeType )
	{
	case PB_PYRAMID_POLYTOPE:
		buildPyramidVertices( out, mGeometry[ 0 ], mGeometry[ 1 ] );
		break;

	case PB_BOX_POLYTOPE:
		buildBoxVertices( out, mGeometry[ 0 ], mGeometry[ 1 ], mGeometry[ 2 ] );
		break;

	case PB_CONE_POLYTOPE:
		buildConeVertices( out, mGeometry[ 0 ], mGeometry[ 1 ], mSlices );
		break;

	case PB_CYLINDER_POLYTOPE:
		buildCylinderVertices( out, mGeometry[ 0 ], mGeometry[ 1 ], mSlices );
		break;

	case PB_WEDGE_POLYTOPE:
		buildWedgeVertices( out, mGeometry[0], mGeometry[1], mGeometry[2] );
		break;

	case PB_MESH_POLYTOPE:
		buildMeshVertices( out );
		break;
	case PB_CONVEX_HULL_POLYTOPE:
		buildConvexHullVertices( out );
		break;


	default:
		assert( !"Should never get here" );
		break;

	}
}


void pbPolytopeShape::buildPyramidVertices( std::vector< pbVector >& out, float r, float h ) const
{
	assert( out.size() == 0 );

	out.reserve( 5 );
	out.push_back( pbVector(    r, -0.5f * h,    r ) );
	out.push_back( pbVector(    r, -0.5f * h,   -r ) );
	out.push_back( pbVector(   -r, -0.5f * h,   -r ) );
	out.push_back( pbVector(   -r, -0.5f * h,    r ) );
	out.push_back( pbVector( 0.0f,  0.5f * h, 0.0f ) );
}


void pbPolytopeShape::buildWedgeVertices( std::vector< pbVector >& out, float w, float b, float h ) const
{
	assert( out.size() == 0 );

	out.reserve( 6 );
	out.push_back( pbVector(    0.5f * w, -0.5f * h,     0.5f * b ) );
	out.push_back( pbVector(    0.5f * w, -0.5f * h,   - 0.5f * b ) );
	out.push_back( pbVector(  - 0.5f * w, -0.5f * h,   - 0.5f * b ) );
	out.push_back( pbVector(  - 0.5f * w, -0.5f * h,     0.5f * b ) );
	out.push_back( pbVector( 0.0f,  0.5f * h,    b ) );
	out.push_back( pbVector( 0.0f,  0.5f * h,   -b ) );
}


void pbPolytopeShape::buildBoxVertices( std::vector< pbVector >& out, float ex, float ey, float ez ) const
{
	assert( out.size() == 0 );
	
	out.reserve( 8 );
	out.push_back( pbVector(  ex, -ey,  ez ) );
	out.push_back( pbVector(  ex, -ey, -ez ) );
	out.push_back( pbVector( -ex, -ey, -ez ) );
	out.push_back( pbVector( -ex, -ey,  ez ) );
	out.push_back( pbVector(  ex,  ey,  ez ) );
	out.push_back( pbVector(  ex,  ey, -ez ) );
	out.push_back( pbVector( -ex,  ey, -ez ) );
	out.push_back( pbVector( -ex,  ey,  ez ) );
}


void pbPolytopeShape::buildConeVertices( std::vector< pbVector >& out, float r, float h, int slices ) const
{
	assert( out.size() == 0 );

	out.reserve( slices + 1 );

	float theta = 0.0f;
	float delta = 2.0f * PB_PI / slices;

	for ( int i = 0; i < slices; ++i )
	{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );
		theta += delta;

		out.push_back( pbVector( cosTheta * r, -0.5f * h, sinTheta * r )  );
	}

	out.push_back( pbVector( 0.0f, 0.5f * h, 0.0f ) );
}


void pbPolytopeShape::buildCylinderVertices( std::vector< pbVector >& out, float r, float h, int slices ) const
{
	assert( out.size() == 0 );

	out.reserve( 2 * slices );

	float theta = 0.0f;
	float delta = 2.0f * PB_PI / slices;

	for ( int i = 0; i < slices; ++i )
	{
		float cosTheta = cosf( theta );
		float sinTheta = sinf( theta );
		theta += delta;

		out.push_back( pbVector( cosTheta * r, -0.5f * h, sinTheta * r )  );
		out.push_back( pbVector( cosTheta * r,  0.5f * h, sinTheta * r )  );
	}
}


void pbPolytopeShape::buildConvexHullVertices( std::vector< pbVector >& out ) const
{
	assert( out.size() == 0 );
	out.reserve(mVertexCount);
	for(int i = 0; i < mVertexCount; ++i)
	{
		out.push_back(mVertices[i]);		
	}
//	std::copy( mVertices, mVertices + mVertexCount, out.begin() );
}

void pbPolytopeShape::buildMeshVertices( std::vector< pbVector >& out ) const
{
	assert( out.size() == 0 );

	out.resize( mVertexCount );
	std::copy( mVertices, mVertices + mVertexCount, out.begin() );
}

// Utilities 
void pbVecSet( pbVector& out, float x, float y, float z )
{
	out.x = x;
	out.y = y;
	out.z = z;
}

pbBody* CreateCapsule( float m, pbVector p, pbMatrix R, float r, float h, pbWorld* pWorld )
{
	pbCapsuleShape* pCapsule = new pbCapsuleShape;
	pCapsule->setRadius( r );
	pCapsule->setHeight( h );
	//pCapsule->SetUserData( const_cast< plColor* >( &plColor::kWhite ) );

	pbBodyDesc capsule_desc;
	capsule_desc.mpShape = pCapsule;
	capsule_desc.mMass = m;
	capsule_desc.mPosition = p;
	capsule_desc.mOrientation = R;

	return pWorld->createBody( capsule_desc );
}

pbBody * CreateOpenCone(float m,float r, float h,pbVector p, pbMatrix R, float * c,  int slices,pbWorld * pWorld)
{
	int vertexCount = slices + 1;
	int indexCount = 3*slices;
	pbMeshShape * pOpenConeShape = new pbMeshShape;
	pOpenConeShape->setUserData( c );

	pbVector  *vertices =  new pbVector[vertexCount];
	vertices[0] = pbVector(0.0f,h,0.0f);
	unsigned int * indices = new unsigned int[indexCount];
	for(int i = 0; i<vertexCount-1;++i)
	{
		vertices[i+1] = r*pbVector(std::cos((2*PB_PI)/slices*(i)),0.0f,std::sin((2*PB_PI)/slices*(i)));
		if(i == 0)
		{
			indices[0] = 0;
			indices[1] = vertexCount -1;
			indices[2] = 1;
		}
		else
		{
			indices[i*3] = 0;
			indices[i*3+1] = i;
			indices[i*3+2] = i+1;
		}
	}

	pOpenConeShape->setTriangles(vertexCount,vertices,indexCount,indices);
	delete indices;
	delete vertices;
	pbBodyDesc openConeDesc;
	openConeDesc.mpShape = pOpenConeShape;
	openConeDesc.mMass = m;
	openConeDesc.mPosition = p;
	openConeDesc.mOrientation = R;


	return pWorld->createBody(openConeDesc);


}


void CreateUniversalJoint( pbBody* pBody1, pbBody* pBody2, pbVector pivot, pbVector axis, float cone_angle, pbWorld* pWorld )
{
	// DIRK_TODO: Use prober ragdoll constraint here (cone and twist limit)
	pbSphericalJointDesc desc;
	desc.mpBody1 = pBody1;
	desc.mpBody2 = pBody2;
	desc.mAnchor = pivot;

	// DIRK_TODO: Add cone limit - transform cone angle to radians (s. below)

	pWorld->addSphericalJoint( desc );
}

void CreateRevoluteJoint( pbBody* pBody1, pbBody* pBody2, pbVector pivot, pbVector axis, float min_angle, float max_angle, float max_torque, pbWorld* pWorld )
{
	pbRevoluteJointDesc desc;
	desc.mpBody1 = pBody1;
	desc.mpBody2 = pBody2;
	desc.mAnchor = pivot;
	desc.mAxis   = axis;

	desc.mEnableLimit = true;
	desc.mLowerLimit  = PB_TO_RAD( min_angle );
	desc.mUpperLimit  = PB_TO_RAD( max_angle );

	desc.mEnableMotor    = true;
	desc.mTargetVelocity = 0.0f;
	desc.mMaxForce       = max_torque;

	pWorld->addRevoluteJoint( desc );
}



void pbCreateRagdoll( pbWorld* pWorld )
{
	//
	// Bodies
	//
	pbMatrix R, Rx, Ry, Rz;
	R = pbMatIdentity();
	Rx = pbMatRotationX( PB_PI / 2.0f );
	Ry = pbMatRotationY( PB_PI / 2.0f );
	Rz = pbMatRotationZ( PB_PI / 2.0f );


	// Pelvis
	float pelvis_radius = 0.125f;
	float pelvis_height = 0.0172f;
	pbBody* pPelvis = CreateCapsule( 1.0f, pbVector::kZero, Rz, pelvis_radius, pelvis_height, pWorld );

	// Torso
	float torso_radius = 0.162f;
	float torso_height = 0.11875f;

	pbVector torso_position;
	pbVecSet( torso_position, 0.0f, pelvis_radius + torso_radius + torso_height / 2.0f, 0.0f );

	pbBody* pTorso = CreateCapsule( 1.0f, torso_position, R, torso_radius, torso_height, pWorld );

	// Head
	float head_radius = 0.125f;
	float head_height = 0.00125f;

	pbVector head_position;
	pbVecSet( head_position, 0.0f, pelvis_radius + 2.0f * torso_radius + torso_height + head_radius + head_height * 0.5f, 0.0f );

	pbBody* pHead = CreateCapsule( 1.0f, head_position, R, head_radius, head_height, pWorld );

	// Upper arms
	float arm_radius = 0.0625f;
	float arm_height = 0.09375f;

	pbVector arm_positionL, arm_positionR;
	pbVecSet( arm_positionL, -torso_radius - arm_radius - arm_height / 2.0f, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );
	pbVecSet( arm_positionR,  torso_radius + arm_radius + arm_height / 2.0f, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );

	pbBody* pLeftArm  = CreateCapsule( 1.0f, arm_positionL, Rz, arm_radius, arm_height, pWorld );
	pbBody* pRightArm = CreateCapsule( 1.0f, arm_positionR, Rz, arm_radius, arm_height, pWorld );

	// Forearms
	float forearm_radius = 0.05f;
	float forearm_height = 0.10625f;

	pbVector forearm_positionL = arm_positionL;
	pbVector forearm_positionR = arm_positionR;
	forearm_positionL.x -= arm_radius + forearm_radius + ( arm_height + forearm_height ) / 2.0f;
	forearm_positionR.x += arm_radius + forearm_radius + ( arm_height + forearm_height ) / 2.0f;

	pbBody* pLeftForearm  = CreateCapsule( 1.0f, forearm_positionL, Rz, forearm_radius, forearm_height, pWorld );
	pbBody* pRightForearm = CreateCapsule( 1.0f, forearm_positionR, Rz, forearm_radius, forearm_height, pWorld );

	// Hands
	float hand_radius = 0.05f;
	float hand_height = 0.0333333f;

	pbVector hand_positionL = forearm_positionL;
	pbVector hand_positionR = forearm_positionR;
	hand_positionL.x -= forearm_radius + hand_radius + ( forearm_height + hand_height ) / 2.0f;
	hand_positionR.x += forearm_radius + hand_radius + ( forearm_height + hand_height ) / 2.0f;

	pbBody* pLeftHand  = CreateCapsule( 1.0f, hand_positionL, Rz, hand_radius, hand_height, pWorld );
	pbBody* pRightHand = CreateCapsule( 1.0f, hand_positionR, Rz, hand_radius, hand_height, pWorld );

	// Thighs
	float thigh_radius = 0.07875f;
	float thigh_height = 0.17625f;

	pbVector thigh_positionL, thigh_positionR;
	pbVecSet( thigh_positionL, -0.6f * pelvis_radius - pelvis_height / 2.0f, -thigh_radius - thigh_height / 2.0f, 0.0f );
	pbVecSet( thigh_positionR,  0.6f * pelvis_radius + pelvis_height / 2.0f, -thigh_radius - thigh_height / 2.0f, 0.0f );

	pbBody* pLeftThigh  = CreateCapsule( 1.0f, thigh_positionL, R, thigh_radius, thigh_height, pWorld );
	pbBody* pRightThigh = CreateCapsule( 1.0f, thigh_positionR, R, thigh_radius, thigh_height, pWorld );


	// Calves
	float calf_radius = 0.065f;
	float calf_height = 0.16375f;

	pbVector calf_positionL = thigh_positionL;
	pbVector calf_positionR = thigh_positionR;
	calf_positionL.y -= thigh_radius + calf_radius + ( thigh_height + calf_height ) / 2.0f;
	calf_positionR.y -= thigh_radius + calf_radius + ( thigh_height + calf_height ) / 2.0f;

	pbBody* pLeftCalf  = CreateCapsule( 1.0f, calf_positionL, R, calf_radius, calf_height, pWorld );
	pbBody* pRightCalf = CreateCapsule( 1.0f, calf_positionR, R, calf_radius, calf_height, pWorld );


	// Feet
	float foot_radius = 0.0575f;
	float foot_height = 0.0825f;

	pbVector foot_positionL = calf_positionL;
	pbVector foot_positionR = calf_positionR;
	foot_positionL.y -= calf_radius + foot_radius + ( calf_height ) / 2.0f;
	foot_positionL.z += ( foot_height ) / 2.0f;
	foot_positionR.y -= calf_radius + foot_radius + ( calf_height ) / 2.0f;
	foot_positionR.z += ( foot_height ) / 2.0f;

	pbBody* pLeftFoot  = CreateCapsule( 1.0f, foot_positionL, Rx, foot_radius, foot_height, pWorld );
	pbBody* pRightFoot = CreateCapsule( 1.0f, foot_positionR, Rx, foot_radius, foot_height, pWorld );


	//
	// Joints
	//
	pbVector ex, ey, ez;
	pbVecSet( ex, 1.0f, 0.0f, 0.0f );
	pbVecSet( ey, 0.0f, 1.0f, 0.0f );
	pbVecSet( ez, 0.0f, 0.0f, 1.0f );


	// Vertebra
	pbVector vertebra_pivot;
	pbVecSet( vertebra_pivot, 0.0f, pelvis_radius, 0.0f );

	CreateUniversalJoint( pPelvis, pTorso, vertebra_pivot, ey, 60.0f, pWorld );

	// Neck
	pbVector neck_pivot;
	pbVecSet( neck_pivot, 0.0f, pelvis_radius + 2.0f * torso_radius + torso_height, 0.0f );

	CreateUniversalJoint( pTorso, pHead, neck_pivot, ey, 90.0f, pWorld );

	// Shoulder
	pbVector shoulder_pivotL, shoulder_pivotR;
	pbVecSet( shoulder_pivotL, -0.9f * torso_radius, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );
	pbVecSet( shoulder_pivotR,  0.9f * torso_radius, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );

	CreateUniversalJoint( pTorso, pLeftArm,  shoulder_pivotL, -ex, 140.0f, pWorld );
	CreateUniversalJoint( pTorso, pRightArm, shoulder_pivotR,  ex, 140.0f, pWorld );

	// Elbow
	pbVector elbow_pivotL, elbow_pivotR;
	pbVecSet( elbow_pivotL, -torso_radius - 2.0f * arm_radius - arm_height, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );
	pbVecSet( elbow_pivotR,  torso_radius + 2.0f * arm_radius + arm_height, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );

	CreateRevoluteJoint( pLeftArm,  pLeftForearm,  elbow_pivotL, ey,    0.0f, 125.0f, 0.0f, pWorld );
	CreateRevoluteJoint( pRightArm, pRightForearm, elbow_pivotR, ey, -125.0f,   0.0f, 0.0f, pWorld );

	// Wrist
	pbVector wrist_pivotL, wrist_pivotR;
	pbVecSet( wrist_pivotL, -torso_radius - 2.0f * arm_radius - arm_height - 2.0f * forearm_radius - forearm_height, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );
	pbVecSet( wrist_pivotR,  torso_radius + 2.0f * arm_radius + arm_height + 2.0f * forearm_radius + forearm_height, pelvis_radius + 2.0f * torso_radius + torso_height - arm_radius, 0.0f );

	CreateRevoluteJoint( pLeftForearm,  pLeftHand,  wrist_pivotL, ez, -60.0f, 60.0f, 0.0f, pWorld );
	CreateRevoluteJoint( pRightForearm, pRightHand, wrist_pivotR, ez, -60.0f, 60.0f, 0.0f, pWorld );

	// Hip
	pbVector hip_pivotL, hip_pivotR;
	pbVecSet( hip_pivotL, -0.6f * pelvis_radius - pelvis_height / 2.0f, 0.0f, 0.0f );
	pbVecSet( hip_pivotR,  0.6f * pelvis_radius + pelvis_height / 2.0f, 0.0f, 0.0f );

	CreateUniversalJoint( pPelvis, pLeftThigh,  hip_pivotL, -ey, 70.0f, pWorld );
	CreateUniversalJoint( pPelvis, pRightThigh, hip_pivotR, -ey, 70.0f, pWorld );

	// Knee
	pbVector knee_pivotL, knee_pivotR;
	pbVecSet( knee_pivotL, -0.6f * pelvis_radius - pelvis_height / 2.0f, -2.0f * thigh_radius - thigh_height, 0.0f );
	pbVecSet( knee_pivotR,  0.6f * pelvis_radius + pelvis_height / 2.0f, -2.0f * thigh_radius - thigh_height, 0.0f );

	CreateRevoluteJoint( pLeftThigh,  pLeftCalf,  knee_pivotL, ex, -5.0f, 110.0f, 0.0f, pWorld );
	CreateRevoluteJoint( pRightThigh, pRightCalf, knee_pivotR, ex, -5.0f, 110.0f, 0.0f, pWorld );

	// Ankle
	pbVector ankle_pivotL, ankle_pivotR;
	pbVecSet( ankle_pivotL, -0.6f * pelvis_radius - pelvis_height / 2.0f, -2.0f * thigh_radius - thigh_height - 2.0f * calf_radius - calf_height, 0.0f );
	pbVecSet( ankle_pivotR,  0.6f * pelvis_radius + pelvis_height / 2.0f, -2.0f * thigh_radius - thigh_height - 2.0f * calf_radius - calf_height, 0.0f );

	CreateRevoluteJoint( pLeftCalf,  pLeftFoot,  ankle_pivotL, ex, -10.0f, 10.0f, 0.0f, pWorld );
	CreateRevoluteJoint( pRightCalf, pRightFoot, ankle_pivotR, ex, -10.0f, 10.0f, 0.0f, pWorld );
}

