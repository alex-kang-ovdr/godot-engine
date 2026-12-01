#ifndef _PB_HAVOK_CHARACTER_CROWD_H_
#define _PB_HAVOK_CHARACTER_CROWD_H_

#include "pbHavokDemoCommon.h"

// Ported from Havok 2025 SDK NpMultipleCharacterRbsDemo + NpMultipleCharactersDemo
// Large-scale RigidBody character controller crowd benchmark:
// - Exact Havok createFlatLand 4,802-triangle undulating terrain mesh (50x50 vertices, 3m border rim)
// - 1,024 autonomous RigidBody capsule character controllers (32x32 grid, upright-locked)
// - Per-frame ground & slope castRay (1,024 world raycasts/step), waypoint steering, crowd collisions & jumping
class pbHavokCharacterCrowd : public pbBenchmark
{
public:
	pbHavokCharacterCrowd( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mTime( 0.0f )
	{
		assert( pWorld != NULL );
		using namespace pbHavokDemo;

		// Build exact Havok createFlatLand heightfield (side = 50 -> 49*49*2 = 4,802 triangles)
		const int kSide = 50;
		const float kCell = 1.9f;
		const float kHalf = 0.5f * static_cast< float >( kSide - 1 ) * kCell;

		auto evalFlatLand = [&]( int ix, int iz ) -> float {
			if ( ix == 0 || iz == 0 || ix == kSide - 1 || iz == kSide - 1 )
				return 3.4f; // 3m perimeter wall border (matches Havok createFlatLand)
			const float fi = static_cast< float >( ix );
			const float fj = static_cast< float >( iz );
			const float wave = cosf( 0.2f * ( fj + fi ) ) + 0.5f * sinf( 0.4f * fi );
			const float w2 = wave * wave;
			const float w6 = w2 * w2 * w2;
			// Scale to playable gentle hills (~0..2.2m) so characters walk smoothly across crests
			return 0.28f * w6;
		};

		std::vector< pbVector > verts;
		verts.reserve( kSide * kSide );
		for ( int iz = 0; iz < kSide; ++iz )
		{
			const float z = kHalf - static_cast< float >( iz ) * kCell;
			for ( int ix = 0; ix < kSide; ++ix )
			{
				const float x = -kHalf + static_cast< float >( ix ) * kCell;
				verts.push_back( pbVector( x, evalFlatLand( ix, iz ), z ) );
			}
		}

		std::vector< unsigned int > indices;
		indices.reserve( 6 * ( kSide - 1 ) * ( kSide - 1 ) );
		for ( int iz = 0; iz < kSide - 1; ++iz )
		{
			for ( int ix = 0; ix < kSide - 1; ++ix )
			{
				const unsigned int v00 = static_cast< unsigned int >( iz * kSide + ix );
				const unsigned int v10 = v00 + 1;
				const unsigned int v01 = v00 + kSide;
				const unsigned int v11 = v01 + 1;
				indices.push_back( v00 );
				indices.push_back( v10 );
				indices.push_back( v11 );
				indices.push_back( v00 );
				indices.push_back( v11 );
				indices.push_back( v01 );
			}
		}

		pbMeshShape* pTerrain = new pbMeshShape;
		pTerrain->setTriangles(
			static_cast< int >( verts.size() ), verts.data(),
			static_cast< int >( indices.size() ), indices.data() );
		pTerrain->setFriction( 0.65f );
		pTerrain->setRestitution( 0.02f );
		pTerrain->setUserData( colorTerrainSand() );

		pbBodyDesc tdesc;
		tdesc.mMass = 0.0f;
		tdesc.mPosition = pbVector::kZero;
		tdesc.mpShape = pTerrain;
		pbBody* pTerrainBody = mpWorld->createBody( tdesc );
		assert( pTerrainBody != NULL );
		mBodies.push_back( pTerrainBody );

		// Perimeter retaining walls along the flatLand rim so jumping characters cannot hop off the mesh edge
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 3.5f, -kHalf - 0.5f ), pbVector( kHalf + 1.5f, 4.5f, 1.0f ), pbMatrix::kIdentity, 0.3f, 0.05f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 3.5f,  kHalf + 0.5f ), pbVector( kHalf + 1.5f, 4.5f, 1.0f ), pbMatrix::kIdentity, 0.3f, 0.05f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( -kHalf - 0.5f, 3.5f, 0.0f ), pbVector( 1.0f, 4.5f, kHalf + 1.5f ), pbMatrix::kIdentity, 0.3f, 0.05f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  kHalf + 0.5f, 3.5f, 0.0f ), pbVector( 1.0f, 4.5f, kHalf + 1.5f ), pbMatrix::kIdentity, 0.3f, 0.05f, colorWall() );

		// 4 low scatter pillars in the arena for crowd flow splitting
		addStaticBox( mpWorld, mBodies, pbVector( -14.0f, 1.8f, -14.0f ), pbVector( 2.2f, 2.2f, 2.2f ), pbMatrix::kIdentity, 0.5f, 0.05f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  14.0f, 1.8f, -14.0f ), pbVector( 2.2f, 2.2f, 2.2f ), pbMatrix::kIdentity, 0.5f, 0.05f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( -14.0f, 1.8f,  14.0f ), pbVector( 2.2f, 2.2f, 2.2f ), pbMatrix::kIdentity, 0.5f, 0.05f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  14.0f, 1.8f,  14.0f ), pbVector( 2.2f, 2.2f, 2.2f ), pbMatrix::kIdentity, 0.5f, 0.05f, colorWall() );

		// Spawn 32x32 = 1,024 RigidBody capsule character controllers
		Rng rng( 2025081u );
		const int kGrid = 32;
		const float spacing = 2.25f;
		mCharacters.reserve( kGrid * kGrid );

		static const float kPillarX[4] = { -14.0f,  14.0f, -14.0f,  14.0f };
		static const float kPillarZ[4] = { -14.0f, -14.0f,  14.0f,  14.0f };

		for ( int gx = 0; gx < kGrid; ++gx )
		{
			for ( int gz = 0; gz < kGrid; ++gz )
			{
				float cx = ( gx - 0.5f * ( kGrid - 1 ) ) * spacing + rng.range( -0.20f, 0.20f );
				float cz = ( gz - 0.5f * ( kGrid - 1 ) ) * spacing + rng.range( -0.20f, 0.20f );

				// Keep spawn clear of the 4 static scatter pillars (half-extent 2.2m + capsule radius 0.35m)
				for ( int p = 0; p < 4; ++p )
				{
					const float dx = cx - kPillarX[p];
					const float dz = cz - kPillarZ[p];
					if ( fabsf( dx ) < 2.9f && fabsf( dz ) < 2.9f )
					{
						if ( fabsf( dx ) >= fabsf( dz ) )
							cx = kPillarX[p] + ( dx >= 0.0f ? 3.1f : -3.1f );
						else
							cz = kPillarZ[p] + ( dz >= 0.0f ? 3.1f : -3.1f );
					}
				}

				const int ix = static_cast< int >( clampf( ( cx + kHalf ) / kCell, 1.0f, static_cast< float >( kSide - 3 ) ) );
				const int iz = static_cast< int >( clampf( ( kHalf - cz ) / kCell, 1.0f, static_cast< float >( kSide - 3 ) ) );
				const float hQuadMax = std::max(
					std::max( evalFlatLand( ix, iz ), evalFlatLand( ix + 1, iz ) ),
					std::max( evalFlatLand( ix, iz + 1 ), evalFlatLand( ix + 1, iz + 1 ) ) );
				const float cy = hQuadMax + 1.25f;

				pbCapsuleShape* pCap = new pbCapsuleShape;
				pCap->setRadius( 0.35f );
				pCap->setHeight( 1.10f ); // Total height = 1.80m
				pCap->setFriction( 0.05f ); // Low-friction capsule shell; horizontal velocity controlled explicitly
				pCap->setRestitution( 0.0f );
				pCap->setUserData( const_cast< float* >( mpWorld->getWorldColor() ) );

				pbBodyDesc cd;
				cd.mQuality = PB_WELDING_QUALITY;
				cd.mMass = 80.0f;
				cd.mInertiaScale = 200.0f; // High inertia resists tipping between frames
				cd.mPosition = pbVector( cx, cy, cz );
				cd.mLinearDamping = 0.05f;
				cd.mAngularDamping = 1.0f;
				cd.mpShape = pCap;

				pbBody* pChar = mpWorld->createBody( cd );
				assert( pChar != NULL );
				mBodies.push_back( pChar );

				CharacterAgent agent = {};
				agent.body = pChar;
				agent.group = ( gx + gz ) % 4;
				agent.walkSpeed = 5.2f + rng.range( 0.0f, 2.4f );
				agent.jumpPhase = rng.range( 0.0f, 4.0f );
				agent.homeAngle = atan2f( cz, cx );
				mCharacters.push_back( agent );
			}
		}

		if ( bResetView )
			fwSetViewLocation( 74.0f, 38.0f, 34.0f, 0.0f, 2.0f );
	}

	void step( float dt ) override
	{
		using namespace pbHavokDemo;
		mTime += dt;

		// Cycle crowd behavior between converging to center (dense collisions) and patrolling outer rings
		const float gatherCycle = sinf( mTime * 0.75f );
		const float kHalfHeight = 0.90f; // radius(0.35) + height/2(0.55)

		for ( size_t i = 0; i < mCharacters.size(); ++i )
		{
			CharacterAgent& ch = mCharacters[i];
			pbBody* pBody = ch.body;

			pbVector pos, vel;
			pBody->getPosition( pos );
			pBody->getLinearVelocity( vel );

			// Lock character upright (matches Havok hknpCharacterRigidBody upright constraint)
			pBody->setOrientation( pbMatrix::kIdentity );
			pBody->setAngularVelocity( pbVector::kZero );

			// Ground & slope probe castRay starting just below capsule bottom (avoids self-hit)
			const pbVector rayStart( pos.x, pos.y - kHalfHeight - 0.03f, pos.z );
			const pbVector rayEnd(   pos.x, pos.y - kHalfHeight - 0.48f, pos.z );
			pbWorldRayCastResult hit;
			mpWorld->castRay( hit, rayStart, rayEnd );

			const bool onGround = ( hit.mpBody != NULL && hit.mpBody != pBody && hit.mHitTime < 1.0f && hit.mHitNormal.y > 0.55f );

			// Compute autonomous waypoint target
			float targetX = 0.0f;
			float targetZ = 0.0f;
			if ( gatherCycle > 0.0f )
			{
				// Converge toward rotating central focal points for dense crowd contact
				const float ang = mTime * 0.5f + static_cast< float >( ch.group ) * ( PB_PI * 0.5f );
				targetX = cosf( ang ) * 6.5f;
				targetZ = sinf( ang ) * 6.5f;
			}
			else
			{
				// Disperse toward outer ring quadrants
				const float ang = ch.homeAngle + mTime * 0.35f;
				targetX = cosf( ang ) * 28.0f;
				targetZ = sinf( ang ) * 28.0f;
			}

			pbVector toTarget( targetX - pos.x, 0.0f, targetZ - pos.z );
			const float dist = pbVecLength( toTarget );
			pbVector desiredHoriz( 0.0f, 0.0f, 0.0f );
			if ( dist > 0.5f )
				desiredHoriz = toTarget * ( ch.walkSpeed / dist );

			// Blend horizontal velocity smoothly (strong ground traction, gentle air control)
			const float accel = onGround ? 14.0f : 3.0f;
			const float blend = clampf( accel * dt, 0.0f, 1.0f );
			vel.x += ( desiredHoriz.x - vel.x ) * blend;
			vel.z += ( desiredHoriz.z - vel.z ) * blend;

			// Project velocity onto walkable terrain slope when grounded so uphill walking stays snappy
			if ( onGround )
			{
				const pbVector n = hit.mHitNormal;
				if ( n.y > 0.65f && n.y < 0.995f )
				{
					const float slopeY = -( n.x * vel.x + n.z * vel.z ) / n.y;
					if ( slopeY > vel.y && slopeY < 4.0f )
						vel.y = slopeY;
				}

				// Periodic staggered jump test
				const float jumpTick = fmodf( mTime + ch.jumpPhase, 3.2f );
				if ( jumpTick < dt * 1.5f )
					vel.y = 5.4f;
			}

			vel = clampVecLength( vel, 16.0f );
			pBody->setLinearVelocity( vel );
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "Havok Character Crowd (1024 Capsule RBs on 4802-Tri Terrain)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHavokCharacterCrowd( pWorld, bResetView );
	}

private:
	struct CharacterAgent
	{
		pbBody* body;
		int group;
		float walkSpeed;
		float jumpPhase;
		float homeAngle;
	};

	std::vector< CharacterAgent > mCharacters;
	float mTime;
};

#endif
