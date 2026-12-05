#ifndef _PB_HAVOK_DESTRUCTION_COMMON_H_
#define _PB_HAVOK_DESTRUCTION_COMMON_H_

#include "pbHavokDemoCommon.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <queue>
#include <vector>

namespace pbHavokDestruction
{

using namespace pbHavokDemo;

inline float* colorSteelBeam()  { static float c[4] = { 0.30f, 0.34f, 0.40f, 1.0f }; return c; }
inline float* colorSteelDark()  { static float c[4] = { 0.20f, 0.23f, 0.28f, 1.0f }; return c; }
inline float* colorAbutment()   { static float c[4] = { 0.42f, 0.44f, 0.48f, 1.0f }; return c; }
inline float* colorCannonball() { static float c[4] = { 0.92f, 0.32f, 0.14f, 1.0f }; return c; }
inline float* colorWreckBall()  { static float c[4] = { 0.95f, 0.56f, 0.12f, 1.0f }; return c; }

enum CellState
{
	CELL_INTACT_ANCHORED = 0,
	CELL_DETACHED_ISLAND = 1,
	CELL_DETACHED_SINGLE = 2
};

struct CellDef
{
	pbVector pos;
	pbVector halfExtents;
	pbMatrix rot;
	float mass;
	float strength;
	bool anchored;
	int floorIdx;
	int colGroup;
	CellState state;
	std::vector< int > neighbors;

	CellDef()
		: pos( 0.0f, 0.0f, 0.0f )
		, halfExtents( 0.25f, 0.25f, 0.25f )
		, rot( pbMatrix::kIdentity )
		, mass( 8.0f )
		, strength( 1.0f )
		, anchored( false )
		, floorIdx( 0 )
		, colGroup( 0 )
		, state( CELL_INTACT_ANCHORED )
	{
	}
};

struct DynamicIsland
{
	pbBody* body;
	std::vector< int > cellIds;
	std::vector< pbVector > localOffsets;
	std::vector< pbMatrix > localRots;
	pbVector prevVel;
	float breakDeltaV;
	int ageFrames;
	bool alive;

	DynamicIsland()
		: body( NULL )
		, prevVel( 0.0f, 0.0f, 0.0f )
		, breakDeltaV( 6.5f )
		, ageFrames( 0 )
		, alive( false )
	{
	}
};

inline void removeBodyFromWorld( pbWorld* pWorld, std::vector< pbBody* >& bodies, pbBody* pBody )
{
	if ( !pWorld || !pBody )
		return;
	pWorld->markForRead();
	const pbShape* pShape = pBody->getShape();
	pWorld->unmarkForRead();

	auto it = std::find( bodies.begin(), bodies.end(), pBody );
	if ( it != bodies.end() )
	{
		*it = bodies.back();
		bodies.pop_back();
	}
	pWorld->destroyBody( pBody );
	delete pShape;
}

inline pbBody* spawnDynamicBox(
	pbWorld* pWorld,
	std::vector< pbBody* >& bodies,
	const pbVector& pos,
	const pbMatrix& rot,
	const pbVector& halfExtents,
	float mass,
	const pbVector& linVel,
	const pbVector& angVel,
	float* color,
	float friction = 0.58f,
	float restitution = 0.08f )
{
	pbBoxShape* pShape = new pbBoxShape;
	pShape->setExtent( halfExtents );
	pShape->setFriction( friction );
	pShape->setRestitution( restitution );
	pShape->setUserData( color );

	pbBodyDesc desc;
	desc.mQuality = PB_NORMAL_QUALITY;
	desc.mMass = ( mass > 0.2f ) ? mass : 0.2f;
	desc.mPosition = pos;
	desc.mOrientation = rot;
	desc.mLinearVelocity = clampVecLength( linVel, 34.0f );
	desc.mAngularVelocity = clampVecLength( angVel, 12.0f );
	desc.mLinearDamping = 0.04f;
	desc.mAngularDamping = 0.08f;
	desc.mpShape = pShape;

	pbBody* pBody = pWorld->createBody( desc );
	assert( pBody != NULL );
	bodies.push_back( pBody );
	return pBody;
}

inline pbBody* spawnProjectileSphere(
	pbWorld* pWorld,
	std::vector< pbBody* >& bodies,
	const pbVector& pos,
	const pbVector& vel,
	float radius,
	float mass,
	float* color )
{
	pbSphereShape* pShape = new pbSphereShape;
	pShape->setRadius( radius );
	pShape->setFriction( 0.4f );
	pShape->setRestitution( 0.15f );
	pShape->setUserData( color );

	pbBodyDesc desc;
	desc.mQuality = PB_CRITICAL_QUALITY;
	desc.mMass = mass;
	desc.mPosition = pos;
	desc.mOrientation = pbMatrix::kIdentity;
	desc.mLinearVelocity = vel;
	desc.mLinearDamping = 0.005f;
	desc.mAngularDamping = 0.02f;
	desc.mpShape = pShape;

	pbBody* pBody = pWorld->createBody( desc );
	assert( pBody != NULL );
	bodies.push_back( pBody );
	return pBody;
}

// Reusable 3D Breakable Connectivity Graph Structure
// Faithful cross-engine implementation of Havok hknpBreakableCompoundShape +
// hknpShapeConnectivityGraph BFS anchored-island splitting and cascading secondary shatter.
class BreakableStructure
{
public:
	std::vector< CellDef > mCells;
	std::vector< DynamicIsland > mIslands;
	pbBody* mpAnchoredBody;
	int mMaxCompoundCells;
	float mSecondaryBreakDeltaV;
	bool mDirtyAnchored;

	BreakableStructure()
		: mpAnchoredBody( NULL )
		, mMaxCompoundCells( 24 )
		, mSecondaryBreakDeltaV( 6.0f )
		, mDirtyAnchored( false )
	{
	}

	int addCell(
		const pbVector& pos,
		const pbVector& halfExtents,
		const pbMatrix& rot,
		float mass,
		bool anchored,
		float strength = 1.0f,
		int floorIdx = 0,
		int colGroup = 0 )
	{
		CellDef c;
		c.pos = pos;
		c.halfExtents = halfExtents;
		c.rot = rot;
		c.mass = mass;
		c.strength = strength;
		c.anchored = anchored;
		c.floorIdx = floorIdx;
		c.colGroup = colGroup;
		c.state = CELL_INTACT_ANCHORED;
		int idx = static_cast< int >( mCells.size() );
		mCells.push_back( c );
		return idx;
	}

	void addEdge( int a, int b )
	{
		if ( a == b || a < 0 || b < 0 )
			return;
		auto& na = mCells[ a ].neighbors;
		if ( std::find( na.begin(), na.end(), b ) == na.end() )
			na.push_back( b );
		auto& nb = mCells[ b ].neighbors;
		if ( std::find( nb.begin(), nb.end(), a ) == nb.end() )
			nb.push_back( a );
	}

	// Build 3D adjacency graph from cell world AABBs with small padding
	void buildProximityGraph( float pad = 0.06f )
	{
		const int n = static_cast< int >( mCells.size() );
		std::vector< pbVector > extW( n );
		for ( int i = 0; i < n; ++i )
		{
			const pbMatrix& R = mCells[ i ].rot;
			const pbVector& e = mCells[ i ].halfExtents;
			extW[ i ] = pbVector(
				std::fabs( R.c1.x ) * e.x + std::fabs( R.c2.x ) * e.y + std::fabs( R.c3.x ) * e.z + pad,
				std::fabs( R.c1.y ) * e.x + std::fabs( R.c2.y ) * e.y + std::fabs( R.c3.y ) * e.z + pad,
				std::fabs( R.c1.z ) * e.x + std::fabs( R.c2.z ) * e.y + std::fabs( R.c3.z ) * e.z + pad );
		}

		for ( int i = 0; i < n; ++i )
		{
			for ( int j = i + 1; j < n; ++j )
			{
				const float dx = std::fabs( mCells[ i ].pos.x - mCells[ j ].pos.x );
				if ( dx > extW[ i ].x + extW[ j ].x ) continue;
				const float dy = std::fabs( mCells[ i ].pos.y - mCells[ j ].pos.y );
				if ( dy > extW[ i ].y + extW[ j ].y ) continue;
				const float dz = std::fabs( mCells[ i ].pos.z - mCells[ j ].pos.z );
				if ( dz > extW[ i ].z + extW[ j ].z ) continue;

				// Require genuine face/edge contact rather than barely grazing corner
				int touchAxes = 0;
				if ( dx < ( extW[ i ].x + extW[ j ].x - pad * 1.4f ) ) touchAxes++;
				if ( dy < ( extW[ i ].y + extW[ j ].y - pad * 1.4f ) ) touchAxes++;
				if ( dz < ( extW[ i ].z + extW[ j ].z - pad * 1.4f ) ) touchAxes++;
				if ( touchAxes >= 2 )
				{
					addEdge( i, j );
				}
			}
		}
	}

	void rebuildAnchoredBody( pbWorld* pWorld, std::vector< pbBody* >& bodies, float* engineColor )
	{
		if ( mpAnchoredBody )
		{
			removeBodyFromWorld( pWorld, bodies, mpAnchoredBody );
			mpAnchoredBody = NULL;
		}

		int intactCount = 0;
		for ( size_t i = 0; i < mCells.size(); ++i )
		{
			if ( mCells[ i ].state == CELL_INTACT_ANCHORED )
				intactCount++;
		}
		if ( intactCount == 0 )
		{
			mDirtyAnchored = false;
			return;
		}

		pbCompoundShape* pComp = new pbCompoundShape;
		pComp->setFriction( 0.6f );
		pComp->setRestitution( 0.05f );
		pComp->setUserData( engineColor );

		for ( size_t i = 0; i < mCells.size(); ++i )
		{
			const CellDef& c = mCells[ i ];
			if ( c.state != CELL_INTACT_ANCHORED )
				continue;

			pbBoxShape* pChild = new pbBoxShape;
			pChild->setExtent( c.halfExtents );
			pChild->setFriction( 0.6f );
			pChild->setRestitution( 0.05f );
			pChild->setUserData( engineColor );
			pComp->addShape( pChild, pbTransform( c.rot, c.pos ) );
		}

		pbBodyDesc desc;
		desc.mMass = 0.0f;
		desc.mPosition = pbVector::kZero;
		desc.mOrientation = pbMatrix::kIdentity;
		desc.mpShape = pComp;

		mpAnchoredBody = pWorld->createBody( desc );
		assert( mpAnchoredBody != NULL );
		bodies.push_back( mpAnchoredBody );
		mDirtyAnchored = false;
	}

	void spawnDetachedCluster(
		const std::vector< int >& cluster,
		const pbVector& blastCenter,
		float blastSpeed,
		const pbVector& biasDir,
		pbWorld* pWorld,
		std::vector< pbBody* >& bodies,
		float* engineColor,
		Rng& rng )
	{
		if ( cluster.empty() )
			return;

		// Single cell -> individual dynamic box
		if ( cluster.size() == 1 )
		{
			int idx = cluster[ 0 ];
			CellDef& c = mCells[ idx ];
			c.state = CELL_DETACHED_SINGLE;

			pbVector d = c.pos - blastCenter;
			float dist = pbVecLength( d );
			pbVector dir = ( dist > 1e-4f ) ? ( d / dist ) : pbVector( 0.0f, 1.0f, 0.0f );
			float falloff = clampf( 1.0f - dist / 14.0f, 0.12f, 1.0f );
			pbVector v = dir * ( blastSpeed * falloff ) + biasDir * ( blastSpeed * 0.45f * falloff )
				+ pbVector( rng.range( -1.2f, 1.2f ), rng.range( 0.2f, 2.0f ), rng.range( -1.2f, 1.2f ) );
			pbVector w( rng.range( -5.0f, 5.0f ), rng.range( -5.0f, 5.0f ), rng.range( -5.0f, 5.0f ) );

			spawnDynamicBox( pWorld, bodies, c.pos, c.rot, c.halfExtents, c.mass, v, w, engineColor );
			return;
		}

		// Split oversized clusters along their longest axis so multi-floor chunks tumble & shatter naturally
		if ( static_cast< int >( cluster.size() ) > mMaxCompoundCells )
		{
			pbVector bmin( 1e9f, 1e9f, 1e9f );
			pbVector bmax( -1e9f, -1e9f, -1e9f );
			for ( size_t k = 0; k < cluster.size(); ++k )
			{
				const pbVector& p = mCells[ cluster[ k ] ].pos;
				if ( p.x < bmin.x ) bmin.x = p.x;
				if ( p.y < bmin.y ) bmin.y = p.y;
				if ( p.z < bmin.z ) bmin.z = p.z;
				if ( p.x > bmax.x ) bmax.x = p.x;
				if ( p.y > bmax.y ) bmax.y = p.y;
				if ( p.z > bmax.z ) bmax.z = p.z;
			}
			const float sx = bmax.x - bmin.x;
			const float sy = bmax.y - bmin.y;
			const float sz = bmax.z - bmin.z;
			int axis = ( sx >= sy && sx >= sz ) ? 0 : ( ( sy >= sz ) ? 1 : 2 );
			float mid = ( axis == 0 ) ? ( 0.5f * ( bmin.x + bmax.x ) )
				: ( ( axis == 1 ) ? ( 0.5f * ( bmin.y + bmax.y ) ) : ( 0.5f * ( bmin.z + bmax.z ) ) );

			std::vector< int > leftC, rightC;
			leftC.reserve( cluster.size() );
			rightC.reserve( cluster.size() );
			for ( size_t k = 0; k < cluster.size(); ++k )
			{
				const pbVector& p = mCells[ cluster[ k ] ].pos;
				float coord = ( axis == 0 ) ? p.x : ( ( axis == 1 ) ? p.y : p.z );
				if ( coord <= mid ) leftC.push_back( cluster[ k ] );
				else rightC.push_back( cluster[ k ] );
			}
			if ( !leftC.empty() && !rightC.empty() )
			{
				spawnDetachedCluster( leftC, blastCenter, blastSpeed, biasDir, pWorld, bodies, engineColor, rng );
				spawnDetachedCluster( rightC, blastCenter, blastSpeed, biasDir, pWorld, bodies, engineColor, rng );
				return;
			}
		}

		// Compute mass-weighted center of mass for dynamic compound island
		pbVector com( 0.0f, 0.0f, 0.0f );
		float totalMass = 0.0f;
		for ( size_t k = 0; k < cluster.size(); ++k )
		{
			const CellDef& c = mCells[ cluster[ k ] ];
			com += c.pos * c.mass;
			totalMass += c.mass;
		}
		if ( totalMass < 1.0f ) totalMass = 1.0f;
		com = com / totalMass;

		pbCompoundShape* pComp = new pbCompoundShape;
		pComp->setFriction( 0.58f );
		pComp->setRestitution( 0.06f );
		pComp->setUserData( engineColor );

		DynamicIsland isl;
		isl.cellIds = cluster;
		isl.localOffsets.reserve( cluster.size() );
		isl.localRots.reserve( cluster.size() );
		isl.breakDeltaV = mSecondaryBreakDeltaV;
		isl.ageFrames = 0;
		isl.alive = true;

		for ( size_t k = 0; k < cluster.size(); ++k )
		{
			CellDef& c = mCells[ cluster[ k ] ];
			c.state = CELL_DETACHED_ISLAND;
			pbVector localPos = c.pos - com;

			pbBoxShape* pChild = new pbBoxShape;
			pChild->setExtent( c.halfExtents );
			pChild->setFriction( 0.58f );
			pChild->setRestitution( 0.06f );
			pChild->setUserData( engineColor );
			pComp->addShape( pChild, pbTransform( c.rot, localPos ) );

			isl.localOffsets.push_back( localPos );
			isl.localRots.push_back( c.rot );
		}

		pbVector d = com - blastCenter;
		float dist = pbVecLength( d );
		pbVector dir = ( dist > 1e-4f ) ? ( d / dist ) : pbVector( 0.0f, 1.0f, 0.0f );
		float falloff = clampf( 1.0f - dist / 20.0f, 0.08f, 0.75f );
		pbVector initV = dir * ( blastSpeed * 0.45f * falloff ) + biasDir * ( blastSpeed * 0.35f * falloff );
		// Add gentle torque around blast vector so detached walls/floors tilt dramatically
		pbVector initW = pbVecCross( dir, pbVector( 0.0f, 1.0f, 0.0f ) ) * ( 1.4f * falloff )
			+ pbVector( rng.range( -0.9f, 0.9f ), rng.range( -0.6f, 0.6f ), rng.range( -0.9f, 0.9f ) );

		pbBodyDesc desc;
		desc.mQuality = PB_NORMAL_QUALITY;
		desc.mMass = totalMass;
		desc.mPosition = com;
		desc.mOrientation = pbMatrix::kIdentity;
		desc.mLinearVelocity = clampVecLength( initV, 24.0f );
		desc.mAngularVelocity = clampVecLength( initW, 8.0f );
		desc.mLinearDamping = 0.03f;
		desc.mAngularDamping = 0.06f;
		desc.mpShape = pComp;

		isl.body = pWorld->createBody( desc );
		assert( isl.body != NULL );
		isl.prevVel = desc.mLinearVelocity;
		bodies.push_back( isl.body );
		mIslands.push_back( isl );
	}

	// Run O(V+E) Connectivity Graph BFS from all remaining intact anchored cells.
	// Any intact cell that lost its path to ground/steel anchors detaches as a
	// dynamic compound island (or single debris brick).
	int detachDisconnectedIslands(
		const pbVector& blastCenter,
		float blastSpeed,
		const pbVector& biasDir,
		pbWorld* pWorld,
		std::vector< pbBody* >& bodies,
		float* engineColor,
		Rng& rng )
	{
		const int n = static_cast< int >( mCells.size() );
		std::vector< uint8_t > reachable( n, 0 );
		std::queue< int > q;

		for ( int i = 0; i < n; ++i )
		{
			if ( mCells[ i ].state == CELL_INTACT_ANCHORED && mCells[ i ].anchored )
			{
				reachable[ i ] = 1;
				q.push( i );
			}
		}

		while ( !q.empty() )
		{
			int u = q.front();
			q.pop();
			const auto& nbrs = mCells[ u ].neighbors;
			for ( size_t k = 0; k < nbrs.size(); ++k )
			{
				int v = nbrs[ k ];
				if ( !reachable[ v ] && mCells[ v ].state == CELL_INTACT_ANCHORED )
				{
					reachable[ v ] = 1;
					q.push( v );
				}
			}
		}

		// Group unreachable intact cells into connected components
		std::vector< uint8_t > visited( n, 0 );
		int detachedCount = 0;
		for ( int i = 0; i < n; ++i )
		{
			if ( mCells[ i ].state != CELL_INTACT_ANCHORED || reachable[ i ] || visited[ i ] )
				continue;

			std::vector< int > comp;
			std::queue< int > cq;
			visited[ i ] = 1;
			cq.push( i );
			while ( !cq.empty() )
			{
				int u = cq.front();
				cq.pop();
				comp.push_back( u );
				const auto& nbrs = mCells[ u ].neighbors;
				for ( size_t k = 0; k < nbrs.size(); ++k )
				{
					int v = nbrs[ k ];
					if ( !visited[ v ] && !reachable[ v ] && mCells[ v ].state == CELL_INTACT_ANCHORED )
					{
						visited[ v ] = 1;
						cq.push( v );
					}
				}
			}

			spawnDetachedCluster( comp, blastCenter, blastSpeed, biasDir, pWorld, bodies, engineColor, rng );
			detachedCount += static_cast< int >( comp.size() );
			mDirtyAnchored = true;
		}

		if ( mDirtyAnchored )
		{
			rebuildAnchoredBody( pWorld, bodies, engineColor );
		}
		return detachedCount;
	}

	// Fracture intact cells within blast/impact sphere, then run Connectivity BFS
	int fractureSphere(
		const pbVector& center,
		float radius,
		float blastSpeed,
		const pbVector& biasDir,
		pbWorld* pWorld,
		std::vector< pbBody* >& bodies,
		float* engineColor,
		Rng& rng,
		bool allowBreakAnchored = true )
	{
		const float rSq = radius * radius;
		int brokenCore = 0;

		for ( size_t i = 0; i < mCells.size(); ++i )
		{
			CellDef& c = mCells[ i ];
			if ( c.state != CELL_INTACT_ANCHORED )
				continue;
			if ( c.anchored && !allowBreakAnchored )
				continue;

			pbVector d = c.pos - center;
			float distSq = pbVecDot( d, d );
			const float effR = radius / clampf( c.strength, 0.5f, 2.5f );
			if ( distSq <= effR * effR )
			{
				c.state = CELL_DETACHED_SINGLE;
				const float dist = std::sqrt( distSq );
				const pbVector dir = ( dist > 1e-4f ) ? ( d / dist ) : pbVector( 0.0f, 1.0f, 0.0f );
				const float falloff = clampf( 1.0f - dist / ( effR + 0.01f ), 0.25f, 1.0f );
				pbVector v = dir * ( blastSpeed * falloff ) + biasDir * ( blastSpeed * 0.65f )
					+ pbVector( rng.range( -2.0f, 2.0f ), rng.range( 0.5f, 3.0f ), rng.range( -2.0f, 2.0f ) );
				pbVector w( rng.range( -7.0f, 7.0f ), rng.range( -7.0f, 7.0f ), rng.range( -7.0f, 7.0f ) );

				spawnDynamicBox( pWorld, bodies, c.pos, c.rot, c.halfExtents, c.mass, v, w, engineColor );
				brokenCore++;
				mDirtyAnchored = true;
			}
		}

		(void)rSq;
		int detachedIslands = 0;
		if ( brokenCore > 0 )
		{
			detachedIslands = detachDisconnectedIslands( center, blastSpeed * 0.75f, biasDir, pWorld, bodies, engineColor, rng );
		}
		return brokenCore + detachedIslands;
	}

	// Shatter a dynamic compound island into individual bricks at its exact live world transform
	void shatterIsland(
		DynamicIsland& isl,
		const pbVector& extraCenter,
		float extraSpeed,
		pbWorld* pWorld,
		std::vector< pbBody* >& bodies,
		float* engineColor,
		Rng& rng )
	{
		if ( !isl.alive || !isl.body )
			return;

		pbVector pos, vel, angVel;
		pbMatrix rot;
		pWorld->markForRead();
		isl.body->getPosition( pos );
		isl.body->getOrientation( rot );
		isl.body->getLinearVelocity( vel );
		isl.body->getAngularVelocity( angVel );
		pWorld->unmarkForRead();

		removeBodyFromWorld( pWorld, bodies, isl.body );
		isl.body = NULL;
		isl.alive = false;

		for ( size_t k = 0; k < isl.cellIds.size(); ++k )
		{
			int cid = isl.cellIds[ k ];
			CellDef& c = mCells[ cid ];
			c.state = CELL_DETACHED_SINGLE;

			pbVector worldOffset = rotateVec( rot, isl.localOffsets[ k ] );
			pbVector worldPos = pos + worldOffset;
			pbMatrix worldRot = rot * isl.localRots[ k ];
			pbVector childV = vel + pbVecCross( angVel, worldOffset );

			if ( extraSpeed > 0.01f )
			{
				pbVector d = worldPos - extraCenter;
				float len = pbVecLength( d );
				pbVector dir = ( len > 1e-4f ) ? ( d / len ) : pbVector( 0.0f, 1.0f, 0.0f );
				childV += dir * extraSpeed;
			}
			childV += pbVector( rng.range( -1.4f, 1.4f ), rng.range( 0.2f, 1.8f ), rng.range( -1.4f, 1.4f ) );
			pbVector childW = angVel + pbVector( rng.range( -4.0f, 4.0f ), rng.range( -4.0f, 4.0f ), rng.range( -4.0f, 4.0f ) );

			spawnDynamicBox( pWorld, bodies, worldPos, worldRot, c.halfExtents, c.mass, childV, childW, engineColor );
		}
	}

	// Step projectile-vs-structure collisions and secondary impact shattering of falling compound islands
	void stepFractureDynamics(
		pbWorld* pWorld,
		std::vector< pbBody* >& bodies,
		const std::vector< pbBody* >& projectiles,
		float projectileRadius,
		float fractureRadius,
		float* engineColor,
		Rng& rng )
	{
		// 1. Check high-speed projectiles hitting intact anchored structure (FPS-independent swept segment + pre-impact velocity)
		if ( mPrevProjPos.size() < projectiles.size() )
		{
			mPrevProjPos.resize( projectiles.size(), pbVector( 0.0f, 0.0f, 0.0f ) );
			mPrevProjVel.resize( projectiles.size(), pbVector( 0.0f, 0.0f, 0.0f ) );
			mPrevProjValid.resize( projectiles.size(), 0 );
		}
		for ( size_t pi = 0; pi < projectiles.size(); ++pi )
		{
			pbBody* proj = projectiles[ pi ];
			if ( !proj ) continue;
			pbVector pPos, pVel;
			pWorld->markForRead();
			proj->getPosition( pPos );
			proj->getLinearVelocity( pVel );
			pWorld->unmarkForRead();

			const bool hasPrev = ( mPrevProjValid[ pi ] != 0 );
			const pbVector prevPos = hasPrev ? mPrevProjPos[ pi ] : pPos;
			const pbVector prevVel = hasPrev ? mPrevProjVel[ pi ] : pVel;
			mPrevProjPos[ pi ] = pPos;
			mPrevProjVel[ pi ] = pVel;
			mPrevProjValid[ pi ] = 1;

			const float curSpeed = pbVecLength( pVel );
			const float prevSpeed = pbVecLength( prevVel );
			const float effSpeed = ( curSpeed >= prevSpeed ) ? curSpeed : prevSpeed;
			if ( effSpeed < 5.5f )
				continue;

			// Find closest intact cell within swept segment [prevPos, pPos]
			bool hit = false;
			pbVector hitPt = pPos;
			const float hitTol = projectileRadius + 0.55f;
			const float hitTolSq = hitTol * hitTol;
			const pbVector seg = pPos - prevPos;
			const float segLenSq = pbVecDot( seg, seg );
			for ( size_t ci = 0; ci < mCells.size(); ++ci )
			{
				if ( mCells[ ci ].state != CELL_INTACT_ANCHORED )
					continue;
				pbVector closest = pPos;
				if ( segLenSq > 1e-6f )
				{
					float t = pbVecDot( mCells[ ci ].pos - prevPos, seg ) / segLenSq;
					t = clampf( t, 0.0f, 1.0f );
					closest = prevPos + seg * t;
				}
				pbVector d = mCells[ ci ].pos - closest;
				if ( pbVecDot( d, d ) <= hitTolSq )
				{
					hit = true;
					hitPt = closest;
					break;
				}
			}

			if ( hit )
			{
				const pbVector& refVel = ( curSpeed >= prevSpeed ) ? pVel : prevVel;
				pbVector dir = refVel / effSpeed;
				int broken = fractureSphere( hitPt, fractureRadius, clampf( effSpeed * 0.45f, 6.0f, 18.0f ), dir, pWorld, bodies, engineColor, rng, true );
				if ( broken > 0 )
				{
					// Momentum transfer: keep forward punch-through velocity even if CCD bounced during dt=1/30s
					pbVector postVel = dir * ( effSpeed * 0.84f );
					proj->setLinearVelocity( postVel );
					mPrevProjVel[ pi ] = postVel;
				}
			}
		}

		// 2. Check dynamic compound islands for high-delta-V secondary impact shattering
		for ( size_t ii = 0; ii < mIslands.size(); ++ii )
		{
			DynamicIsland& isl = mIslands[ ii ];
			if ( !isl.alive || !isl.body )
				continue;
			isl.ageFrames++;

			pbVector curPos, curVel;
			pWorld->markForRead();
			isl.body->getPosition( curPos );
			isl.body->getLinearVelocity( curVel );
			pWorld->unmarkForRead();

			const float dv = pbVecLength( curVel - isl.prevVel );
			isl.prevVel = curVel;

			bool shouldShatter = false;
			pbVector blastPos = curPos;
			float extraV = 1.5f;

			if ( isl.ageFrames >= 6 && dv >= isl.breakDeltaV )
			{
				shouldShatter = true;
				extraV = clampf( dv * 0.25f, 1.2f, 4.5f );
			}
			else if ( isl.ageFrames >= 4 )
			{
				// Check if a fast projectile slams into a falling island
				for ( size_t pi = 0; pi < projectiles.size(); ++pi )
				{
					pbBody* proj = projectiles[ pi ];
					if ( !proj ) continue;
					pbVector pPos, pVel;
					pWorld->markForRead();
					proj->getPosition( pPos );
					proj->getLinearVelocity( pVel );
					pWorld->unmarkForRead();
					if ( pbVecLength( pVel ) < 7.0f ) continue;
					if ( pbVecDistance( pPos, curPos ) <= projectileRadius + 2.0f )
					{
						shouldShatter = true;
						blastPos = pPos;
						extraV = 5.5f;
						break;
					}
				}
			}

			if ( shouldShatter )
			{
				shatterIsland( isl, blastPos, extraV, pWorld, bodies, engineColor, rng );
			}
		}
	}

	// Interactive user charge blast (RMB / touch explosion):
	// Fractures intact anchored structure within charge-scaled radius, runs Connectivity BFS
	// to detach unsupported islands, and shatters nearby falling compound chunks into bricks.
	unsigned int applyUserBlast(
		const pbVector& center,
		float radius,
		float strength,
		float upward,
		pbWorld* pWorld,
		std::vector< pbBody* >& bodies,
		float* engineColor,
		Rng& rng )
	{
		const float chargeFrac = clampf( strength / 28.0f, 0.10f, 1.0f );
		const float fractureR = clampf( 1.55f + chargeFrac * 4.85f, 1.55f, ( radius * 0.65f > 1.55f ) ? ( radius * 0.65f ) : 1.55f );
		const float blastSpeed = clampf( 5.5f + strength * 0.65f, 6.0f, 24.0f );
		const pbVector biasDir( 0.0f, clampf( upward / 14.0f, 0.15f, 0.75f ), 0.0f );

		unsigned int affected = static_cast< unsigned int >(
			fractureSphere( center, fractureR, blastSpeed, biasDir, pWorld, bodies, engineColor, rng, true ) );

		const float islandR = fractureR * 1.45f + 2.0f;
		for ( size_t ii = 0; ii < mIslands.size(); ++ii )
		{
			DynamicIsland& isl = mIslands[ ii ];
			if ( !isl.alive || !isl.body )
				continue;
			pbVector curPos;
			pWorld->markForRead();
			isl.body->getPosition( curPos );
			pWorld->unmarkForRead();
			if ( pbVecDistance( curPos, center ) <= islandR )
			{
				affected += static_cast< unsigned int >( isl.cellIds.size() );
				shatterIsland( isl, center, blastSpeed * 0.55f, pWorld, bodies, engineColor, rng );
			}
		}
		return affected;
	}

	std::vector< pbVector > mPrevProjPos;
	std::vector< pbVector > mPrevProjVel;
	std::vector< uint8_t > mPrevProjValid;
};

// Build a deterministic irregular 3D Voronoi convex shard template (variant 0..5)
// Reusing a small bank of distinct faceted convex templates eliminates per-shard
// QuickHull / GPU VBO / draw-call explosions while 3D rotations preserve visual variety.
inline pbPolytopeShape* createVoronoiShardVariant(
	int variantIdx,
	const pbVector& halfExtents,
	float* color,
	float friction = 0.55f,
	float restitution = 0.12f )
{
	Rng vrng( 0x51A2D001u + static_cast< uint32_t >( ( variantIdx % 6 ) * 7919 ) );
	pbVector verts[ 10 ];
	const float ex = halfExtents.x;
	const float ey = halfExtents.y;
	const float ez = halfExtents.z;

	// Bottom pentagon ring with organic irregularity
	for ( int i = 0; i < 5; ++i )
	{
		float ang = ( 2.0f * PB_PI * static_cast< float >( i ) ) / 5.0f + vrng.range( -0.22f, 0.22f );
		float rx = ex * vrng.range( 0.70f, 1.06f );
		float rz = ez * vrng.range( 0.70f, 1.06f );
		float yOff = -ey * vrng.range( 0.78f, 1.05f );
		verts[ i ] = pbVector( std::cos( ang ) * rx, yOff, std::sin( ang ) * rz );
	}
	// Top pentagon ring with twist + bevel
	for ( int i = 0; i < 5; ++i )
	{
		float ang = ( 2.0f * PB_PI * static_cast< float >( i ) ) / 5.0f + 0.34f + vrng.range( -0.22f, 0.22f );
		float rx = ex * vrng.range( 0.62f, 1.02f );
		float rz = ez * vrng.range( 0.62f, 1.02f );
		float yOff = ey * vrng.range( 0.78f, 1.05f );
		verts[ 5 + i ] = pbVector( std::cos( ang ) * rx, yOff, std::sin( ang ) * rz );
	}

	pbPolytopeShape* pShape = new pbPolytopeShape;
	pShape->setConvexHull( 10, verts );
	pShape->setFriction( friction );
	pShape->setRestitution( restitution );
	pShape->setUserData( color );
	return pShape;
}

inline pbPolytopeShape* createVoronoiShardShape(
	const pbVector& halfExtents,
	Rng& rng,
	float* color,
	float friction = 0.55f,
	float restitution = 0.12f )
{
	return createVoronoiShardVariant( static_cast< int >( rng.nextU32() % 6u ), halfExtents, color, friction, restitution );
}

} // namespace pbHavokDestruction

#endif
