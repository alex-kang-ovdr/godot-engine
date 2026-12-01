#ifndef _PB_HAVOK_RAGDOLL_CROWD_H_
#define _PB_HAVOK_RAGDOLL_CROWD_H_

#include "pbHavokDemoCommon.h"

// Ported from Havok 2025 SDK NpCrowdDemo + NpGameUtils::createRagdoll
// Large-scale ragdoll solver throughput & multi-island stability benchmark:
// - 100 humanoid ragdolls (10x10 grid, staggered heights) = 1,100 dynamic bodies + 1,000 joints
// - Stepped arena with central pyramid obstacle and retaining curbs
// - Mid-simulation radial shockwave pulse at frame 240 to re-energize settled piles
class pbHavokRagdollCrowd : public pbBenchmark
{
public:
	pbHavokRagdollCrowd( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mStepCount( 0 )
	{
		assert( pWorld != NULL );
		using namespace pbHavokDemo;

		// Arena floor
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 30.0f, 0.5f, 30.0f ), pbMatrix::kIdentity, 0.6f, 0.05f, colorFloorDark() );

		// Perimeter retaining walls (26m x 26m bowl)
		const float arenaHalf = 13.5f;
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 1.2f, -arenaHalf ), pbVector( arenaHalf + 0.5f, 1.4f, 0.5f ), pbMatrix::kIdentity, 0.5f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 1.2f,  arenaHalf ), pbVector( arenaHalf + 0.5f, 1.4f, 0.5f ), pbMatrix::kIdentity, 0.5f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( -arenaHalf, 1.2f, 0.0f ), pbVector( 0.5f, 1.4f, arenaHalf + 0.5f ), pbMatrix::kIdentity, 0.5f, 0.1f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  arenaHalf, 1.2f, 0.0f ), pbVector( 0.5f, 1.4f, arenaHalf + 0.5f ), pbMatrix::kIdentity, 0.5f, 0.1f, colorWall() );

		// Central 3-tier stepped pyramid so falling ragdolls cascade into dense piles
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 0.45f, 0.0f ), pbVector( 5.0f, 0.45f, 5.0f ), pbMatrix::kIdentity, 0.6f, 0.05f, colorStair() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 1.25f, 0.0f ), pbVector( 3.2f, 0.35f, 3.2f ), pbMatrix::kIdentity, 0.6f, 0.05f, colorStair() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 1.90f, 0.0f ), pbVector( 1.6f, 0.30f, 1.6f ), pbMatrix::kIdentity, 0.6f, 0.05f, colorStair() );

		// 4 low angled deflector ramps around the perimeter
		addStaticBox( mpWorld, mBodies, pbVector( -8.5f, 0.35f,  0.0f ), pbVector( 1.2f, 0.35f, 6.0f ), pbMatRotationZ( -0.22f ), 0.5f, 0.05f, colorFloorMid() );
		addStaticBox( mpWorld, mBodies, pbVector(  8.5f, 0.35f,  0.0f ), pbVector( 1.2f, 0.35f, 6.0f ), pbMatRotationZ(  0.22f ), 0.5f, 0.05f, colorFloorMid() );

		// Spawn 10x10 = 100 humanoid ragdolls (1,100 bodies, 1,000 joints)
		Rng rng( 2025077u );
		const int kGridX = 10;
		const int kGridZ = 10;
		const float spacing = 2.05f;
		mRagdolls.reserve( kGridX * kGridZ );

		for ( int gx = 0; gx < kGridX; ++gx )
		{
			for ( int gz = 0; gz < kGridZ; ++gz )
			{
				const float rx = ( gx - 0.5f * ( kGridX - 1 ) ) * spacing + rng.range( -0.25f, 0.25f );
				const float rz = ( gz - 0.5f * ( kGridZ - 1 ) ) * spacing + rng.range( -0.25f, 0.25f );
				const float ry = 2.6f + 0.65f * static_cast< float >( ( gx + gz ) % 5 ) + rng.range( 0.0f, 0.8f );
				const float yaw = rng.range( 0.0f, 2.0f * PB_PI );

				// Slight inward horizontal velocity so crowd packs tightly around center pyramid
				const pbVector toCenter( -rx * 0.18f, -1.0f, -rz * 0.18f );
				mRagdolls.push_back( createHavokRagdoll( mpWorld, mBodies, pbVector( rx, ry, rz ), yaw, gx + gz, toCenter ) );
			}
		}

		if ( bResetView )
			fwSetViewLocation( 32.0f, 40.0f, 28.0f, 0.0f, 2.0f );
	}

	void step( float dt ) override
	{
		++mStepCount;

		// At frame 240 (4.0s), trigger an upward-outward shockwave pulse to stress joint-island recovery
		if ( mStepCount == 240 )
		{
			for ( size_t i = 0; i < mRagdolls.size(); ++i )
			{
				pbBody* pPelvis = mRagdolls[i].pelvis;
				pbVector pos, vel;
				pPelvis->getPosition( pos );
				pPelvis->getLinearVelocity( vel );
				const float dist = sqrtf( pos.x * pos.x + pos.z * pos.z );
				if ( dist < 11.0f )
				{
					const float falloff = 1.0f - ( dist / 11.0f );
					const float nx = ( dist > 0.05f ) ? ( pos.x / dist ) : 0.0f;
					const float nz = ( dist > 0.05f ) ? ( pos.z / dist ) : 0.0f;
					vel.x += nx * ( 4.0f + 8.0f * falloff );
					vel.y += 6.0f + 9.0f * falloff;
					vel.z += nz * ( 4.0f + 8.0f * falloff );
					pPelvis->setLinearVelocity( vel );
				}
			}
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "Havok Ragdoll Crowd (100 Ragdolls, 1100 Bodies)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHavokRagdollCrowd( pWorld, bResetView );
	}

private:
	std::vector< pbHavokDemo::RagdollInstance > mRagdolls;
	int mStepCount;
};

#endif
