#ifndef _PB_HAVOK_BREAKABLE_WALLS_H_
#define _PB_HAVOK_BREAKABLE_WALLS_H_

// Ported from Havok 2025 SDK:
//   UseCases/Destruction/BreakableProps/ProceduralWall/NpBreakablePropsProceduralWallDemo.cpp
//   UseCases/Destruction/BreakableProps/Anchoring/NpBreakablePropsAnchoringDemo.cpp
//
// 3 stretcher-bond masonry walls (720 interconnected bricks total) demonstrating
// progressive connectivity-graph anchoring:
//   Wall 1 (Left):   Anchored to ground only
//   Wall 2 (Center): Anchored to ground + Left/Right static steel vertical beams
//   Wall 3 (Right):  Anchored to ground + Left/Right vertical beams + Top steel lintel beam
// 9 sequenced heavy cannonballs punch holes through the walls; O(V+E) connectivity BFS
// detaches ONLY unsupported islands into dynamic compound chunks that shatter on impact.

#include "pbHavokDestructionCommon.h"

class pbHavokBreakableWalls : public pbBenchmark
{
public:
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		if ( bResetView )
		{
			fwSetViewLocation( 34.0f, 18.0f, 22.0f, 0.0f, 3.0f );
		}
		return new pbHavokBreakableWalls( pWorld );
	}

	virtual const char* getName( void ) const
	{
		return "Havok Breakable Anchored Walls (3-Wall Connectivity BFS, 720 Bricks)";
	}

	virtual int getFrameCount( void ) const
	{
		return 600;
	}

	virtual void step( float dt )
	{
		mFrame++;
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );

		// Sequenced preset cannonball barrage matching Havok NpBreakablePropsProceduralWallDemo
		struct ShotSpec
		{
			int frame;
			float startX, startY, startZ;
			float velX, velY, velZ;
			float radius;
			float mass;
		};
		static const ShotSpec kShots[] = {
			// Wave 1: Mid-height center breaches across all 3 walls (shows anchoring contrast!)
			{  20,  -9.6f, 2.3f, 13.0f,   0.0f, 1.4f, -34.0f, 0.52f, 160.0f },
			{  35,   0.0f, 2.3f, 13.0f,   0.0f, 1.4f, -34.0f, 0.52f, 160.0f },
			{  50,   9.6f, 2.3f, 13.0f,   0.0f, 1.4f, -34.0f, 0.52f, 160.0f },
			// Wave 2: Lower-left & lower-right structural undercuts
			{ 115, -11.2f, 1.2f, 14.0f,   1.6f, 1.2f, -36.0f, 0.56f, 200.0f },
			{ 140,   1.6f, 1.3f, 14.0f,  -1.4f, 1.2f, -36.0f, 0.56f, 200.0f },
			{ 165,   8.0f, 1.4f, 14.0f,   1.8f, 1.2f, -36.0f, 0.56f, 200.0f },
			// Wave 3: Upper-level & sweeping demolition shots
			{ 240,  -8.2f, 3.6f, 14.5f,  -1.2f, 1.0f, -35.0f, 0.58f, 220.0f },
			{ 275,  -1.5f, 3.5f, 14.5f,   1.8f, 1.0f, -35.0f, 0.58f, 220.0f },
			{ 310,  11.0f, 3.3f, 14.5f,  -2.2f, 1.1f, -36.0f, 0.58f, 220.0f },
		};

		const int numShots = static_cast< int >( sizeof( kShots ) / sizeof( kShots[ 0 ] ) );
		for ( int i = 0; i < numShots; ++i )
		{
			if ( mFrame == kShots[ i ].frame )
			{
				pbBody* ball = pbHavokDestruction::spawnProjectileSphere(
					mpWorld, mBodies,
					pbVector( kShots[ i ].startX, kShots[ i ].startY, kShots[ i ].startZ ),
					pbVector( kShots[ i ].velX, kShots[ i ].velY, kShots[ i ].velZ ),
					kShots[ i ].radius, kShots[ i ].mass,
					pbHavokDestruction::colorCannonball() );
				mProjectiles.push_back( ball );
			}
		}

		mpWorld->step( dt );

		// Evaluate projectile fractures, connectivity BFS island detachment & secondary impact shattering
		for ( int w = 0; w < 3; ++w )
		{
			mWalls[ w ].stepFractureDynamics(
				mpWorld, mBodies, mProjectiles,
				0.58f, 1.65f, engineCol, mRng );
		}
	}

	virtual unsigned int onUserExplosion( float cx, float cy, float cz, float radius, float strength, float upward )
	{
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );
		const pbVector center( cx, cy, cz );
		unsigned int total = 0u;
		for ( int w = 0; w < 3; ++w )
		{
			total += mWalls[ w ].applyUserBlast( center, radius, strength, upward, mpWorld, mBodies, engineCol, mRng );
		}
		return total;
	}

private:
	pbHavokBreakableWalls( pbWorld* pWorld )
		: pbBenchmark( pWorld )
		, mFrame( 0 )
		, mRng( 0x8301A5C7u )
	{
		using namespace pbHavokDestruction;
		float* engineCol = const_cast< float* >( pWorld->getWorldColor() );

		// Wide arena floor + backstop curb so fast cannonballs & debris stay in-bounds
		addStaticBox( pWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 140.0f, 0.5f, 140.0f ), pbMatrix::kIdentity, 0.65f, 0.05f, colorFloorDark() );
		addStaticBox( pWorld, mBodies, pbVector( 0.0f, 0.35f, -18.0f ), pbVector( 36.0f, 0.35f, 0.6f ), pbMatrix::kIdentity, 0.6f, 0.05f, colorSteelDark() );

		// Build 3 stretcher-bond masonry walls side-by-side with progressive steel anchoring
		const float wallCentersX[ 3 ] = { -9.6f, 0.0f, 9.6f };
		for ( int w = 0; w < 3; ++w )
		{
			const bool anchorSides = ( w >= 1 );
			const bool anchorTop   = ( w >= 2 );
			buildStretcherWall( pWorld, w, wallCentersX[ w ], anchorSides, anchorTop, engineCol );
		}
	}

	void buildStretcherWall(
		pbWorld* pWorld,
		int wallIdx,
		float centerX,
		bool anchorSides,
		bool anchorTop,
		float* engineCol )
	{
		using namespace pbHavokDestruction;

		const int cols = 12;
		const int rows = 10;
		const int layers = 2;

		const float brickW = 0.62f;
		const float brickH = 0.44f;
		const float brickD = 0.38f;
		const float halfW = brickW * 0.495f;
		const float halfH = brickH * 0.495f;
		const float halfD = brickD * 0.495f;

		const float wallWidth = cols * brickW;
		const float wallHeight = rows * brickH;
		const float xLeft = centerX - wallWidth * 0.5f;

		// Ground plinth under wall
		addStaticBox(
			pWorld, mBodies,
			pbVector( centerX, 0.08f, 0.0f ),
			pbVector( wallWidth * 0.5f + 0.55f, 0.08f, brickD * layers * 0.5f + 0.25f ),
			pbMatrix::kIdentity, 0.65f, 0.05f, colorSteelDark() );

		// Static steel anchor beams (matching Havok NpBreakablePropsProceduralWallDemo Wall 2 & Wall 3)
		const float beamHalfX = 0.24f;
		const float beamHalfZ = brickD * layers * 0.55f;
		if ( anchorSides )
		{
			addStaticBox(
				pWorld, mBodies,
				pbVector( xLeft - beamHalfX, 0.16f + wallHeight * 0.5f, 0.0f ),
				pbVector( beamHalfX, wallHeight * 0.5f + 0.12f, beamHalfZ ),
				pbMatrix::kIdentity, 0.6f, 0.05f, colorSteelBeam() );
			addStaticBox(
				pWorld, mBodies,
				pbVector( xLeft + wallWidth + beamHalfX, 0.16f + wallHeight * 0.5f, 0.0f ),
				pbVector( beamHalfX, wallHeight * 0.5f + 0.12f, beamHalfZ ),
				pbMatrix::kIdentity, 0.6f, 0.05f, colorSteelBeam() );
		}
		if ( anchorTop )
		{
			addStaticBox(
				pWorld, mBodies,
				pbVector( centerX, 0.16f + wallHeight + 0.22f, 0.0f ),
				pbVector( wallWidth * 0.5f + beamHalfX * 2.0f, 0.22f, beamHalfZ + 0.04f ),
				pbMatrix::kIdentity, 0.6f, 0.05f, colorSteelBeam() );
		}

		BreakableStructure& wall = mWalls[ wallIdx ];
		wall.mMaxCompoundCells = 20;
		wall.mSecondaryBreakDeltaV = 5.2f;

		for ( int r = 0; r < rows; ++r )
		{
			const bool oddRow = ( r & 1 ) != 0;
			const float y = 0.16f + ( static_cast< float >( r ) + 0.5f ) * brickH;

			for ( int l = 0; l < layers; ++l )
			{
				const float z = ( static_cast< float >( l ) - 0.5f ) * brickD;
				const float stagger = ( ( r + l ) & 1 ) ? ( brickW * 0.25f ) : ( -brickW * 0.25f );

				for ( int c = 0; c < cols; ++c )
				{
					float x = xLeft + ( static_cast< float >( c ) + 0.5f ) * brickW + stagger * 0.5f;
					float hx = halfW;
					// Clamp edge bricks flush to steel frame columns
					if ( c == 0 )
					{
						float leftEdge = xLeft;
						float rightEdge = x + halfW;
						x = 0.5f * ( leftEdge + rightEdge );
						hx = 0.5f * ( rightEdge - leftEdge ) - 0.004f;
					}
					else if ( c == cols - 1 )
					{
						float leftEdge = x - halfW;
						float rightEdge = xLeft + wallWidth;
						x = 0.5f * ( leftEdge + rightEdge );
						hx = 0.5f * ( rightEdge - leftEdge ) - 0.004f;
					}
					(void)oddRow;

					bool anchored = ( r == 0 );
					if ( anchorSides && ( c == 0 || c == cols - 1 ) )
						anchored = true;
					if ( anchorTop && r == rows - 1 )
						anchored = true;

					wall.addCell(
						pbVector( x, y, z ),
						pbVector( hx, halfH, halfD ),
						pbMatrix::kIdentity,
						7.5f,
						anchored,
						anchored ? 1.35f : 1.0f,
						r,
						c );
				}
			}
		}

		wall.buildProximityGraph( 0.08f );
		wall.rebuildAnchoredBody( pWorld, mBodies, engineCol );
	}

	int mFrame;
	pbHavokDemo::Rng mRng;
	pbHavokDestruction::BreakableStructure mWalls[ 3 ];
	std::vector< pbBody* > mProjectiles;
};

#endif
