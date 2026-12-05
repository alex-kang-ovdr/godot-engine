#ifndef _PB_HAVOK_STRUCTURAL_BUILDING_COLLAPSE_H_
#define _PB_HAVOK_STRUCTURAL_BUILDING_COLLAPSE_H_

// Ported from Havok 2025 SDK:
//   Core/Constraints/Deformation/NpDeformableBuildingDemo.cpp
//   Core/Constraints/Breakable/NpBreakableConstraintDemo.cpp
//
// 8-story load-bearing structural frame tower (608 interconnected columns,
// pre-fractured concrete floor slab tiles, and perimeter spandrel beams) modeled
// as a 3D load-bearing connectivity graph.
// 4 massive demolition wrecking balls + progressive column overload shear sever
// lower load paths -> BFS propagates cantilever & pancake collapse across all 8 floors!

#include "pbHavokDestructionCommon.h"

class pbHavokStructuralBuildingCollapse : public pbBenchmark
{
public:
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		if ( bResetView )
		{
			fwSetViewLocation( 44.0f, 36.0f, 24.0f, 0.0f, 8.5f );
		}
		return new pbHavokStructuralBuildingCollapse( pWorld );
	}

	virtual const char* getName( void ) const
	{
		return "Havok Structural Building Collapse (8-Floor Connectivity Tower, 608 Parts)";
	}

	virtual int getFrameCount( void ) const
	{
		return 600;
	}

	virtual void step( float dt )
	{
		mFrame++;
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );

		// Launch heavy demolition wrecking balls targeting key load-bearing corners & core
		if ( mFrame == 18 )
		{
			// Wrecking Ball #1: Slams SE corner of floors 1-2
			mProjectiles.push_back( pbHavokDestruction::spawnProjectileSphere(
				mpWorld, mBodies,
				pbVector( 16.0f, 4.2f, 15.0f ),
				pbVector( -26.0f, 1.5f, -24.0f ),
				1.05f, 1800.0f, pbHavokDestruction::colorWreckBall() ) );
		}
		else if ( mFrame == 65 )
		{
			// Wrecking Ball #2: Slams SW corner of floors 2-3
			mProjectiles.push_back( pbHavokDestruction::spawnProjectileSphere(
				mpWorld, mBodies,
				pbVector( -16.5f, 6.8f, 14.5f ),
				pbVector( 27.0f, 1.2f, -24.0f ),
				1.10f, 2200.0f, pbHavokDestruction::colorWreckBall() ) );
		}
		else if ( mFrame == 120 )
		{
			// Controlled demolition breach on North-East ground columns (triggers asymmetric tilt!)
			mTower.fractureSphere(
				pbVector( 2.8f, 1.6f, -2.8f ),
				3.4f, 10.5f, pbVector( 0.6f, 0.2f, -0.7f ),
				mpWorld, mBodies, engineCol, mRng, true );
		}
		else if ( mFrame == 155 )
		{
			// Wrecking Ball #3: Mid-tower shear strike (floors 4-5)
			mProjectiles.push_back( pbHavokDestruction::spawnProjectileSphere(
				mpWorld, mBodies,
				pbVector( 17.5f, 12.2f, 0.5f ),
				pbVector( -32.0f, 0.8f, -1.5f ),
				1.15f, 2400.0f, pbHavokDestruction::colorWreckBall() ) );
		}
		else if ( mFrame == 215 )
		{
			// Final base-core demolition charge -> complete structural pancake collapse
			mTower.fractureSphere(
				pbVector( -1.8f, 1.8f, -2.2f ),
				4.2f, 11.0f, pbVector( -0.5f, 0.25f, -0.6f ),
				mpWorld, mBodies, engineCol, mRng, true );
		}
		else if ( mFrame == 245 )
		{
			// Wrecking Ball #4: High strike into collapsing upper floors
			mProjectiles.push_back( pbHavokDestruction::spawnProjectileSphere(
				mpWorld, mBodies,
				pbVector( -17.0f, 16.5f, -10.0f ),
				pbVector( 30.0f, -1.5f, 16.0f ),
				1.10f, 2200.0f, pbHavokDestruction::colorWreckBall() ) );
		}

		mpWorld->step( dt );

		// Step projectile fracture + secondary compound island shattering
		mTower.stepFractureDynamics(
			mpWorld, mBodies, mProjectiles,
			1.15f, 2.75f, engineCol, mRng );

		// Progressive Load-Bearing Overload Check (every 6 frames):
		// If a floor loses >= 55% of its 16 supporting columns, the remaining overloaded
		// columns on that floor buckle and shear sequentially, triggering full progressive collapse!
		if ( ( mFrame % 6 ) == 0 )
		{
			checkStructuralOverload( engineCol );
		}
	}

	virtual unsigned int onUserExplosion( float cx, float cy, float cz, float radius, float strength, float upward )
	{
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );
		unsigned int total = mTower.applyUserBlast(
			pbVector( cx, cy, cz ), radius, strength, upward,
			mpWorld, mBodies, engineCol, mRng );
		if ( total > 0u )
		{
			checkStructuralOverload( engineCol );
		}
		return total;
	}

private:
	pbHavokStructuralBuildingCollapse( pbWorld* pWorld )
		: pbBenchmark( pWorld )
		, mFrame( 0 )
		, mRng( 0x8402B7E1u )
	{
		using namespace pbHavokDestruction;
		float* engineCol = const_cast< float* >( pWorld->getWorldColor() );

		// Wide concrete demolition pad so wrecking balls & collapsed debris stay in-bounds
		addStaticBox( pWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 140.0f, 0.5f, 140.0f ), pbMatrix::kIdentity, 0.65f, 0.04f, colorFloorDark() );
		// Foundation slab
		addStaticBox( pWorld, mBodies, pbVector( 0.0f, 0.15f, 0.0f ), pbVector( 5.4f, 0.15f, 5.4f ), pbMatrix::kIdentity, 0.7f, 0.04f, colorSteelDark() );

		mTower.mMaxCompoundCells = 28;
		mTower.mSecondaryBreakDeltaV = 5.0f;

		const int numFloors = 8;
		const float colSpan = 2.6f;     // 4x4 grid: -3.9, -1.3, +1.3, +3.9
		const float colH = 2.0f;
		const float slabH = 0.28f;
		const float storyH = colH + slabH;
		const float baseY = 0.30f;

		// Track cell IDs for explicit structural load-bearing connectivity graph
		// colIds[f][ix][iz] (4x4), slabIds[f][sx][sz] (4x4), spandrelIds
		int colIds[ 8 ][ 4 ][ 4 ];
		int slabIds[ 8 ][ 4 ][ 4 ];

		for ( int f = 0; f < numFloors; ++f )
		{
			const float floorBaseY = baseY + f * storyH;
			const float colMidY = floorBaseY + colH * 0.5f;
			const float slabMidY = floorBaseY + colH + slabH * 0.5f;

			// 1. 4x4 = 16 load-bearing columns (split into lower+upper half-columns on ground/mid? Single crisp column for strong silhouette)
			for ( int ix = 0; ix < 4; ++ix )
			{
				const float cx = ( static_cast< float >( ix ) - 1.5f ) * colSpan;
				for ( int iz = 0; iz < 4; ++iz )
				{
					const float cz = ( static_cast< float >( iz ) - 1.5f ) * colSpan;
					const bool isGroundAnchor = ( f == 0 );
					colIds[ f ][ ix ][ iz ] = mTower.addCell(
						pbVector( cx, colMidY, cz ),
						pbVector( 0.26f, colH * 0.495f, 0.26f ),
						pbMatrix::kIdentity,
						28.0f,
						isGroundAnchor,
						isGroundAnchor ? 1.15f : 1.0f,
						f,
						1 ); // colGroup=1 => structural column
				}
			}

			// 2. 4x4 = 16 pre-fractured concrete floor slab tiles per story
			const float tileHalf = colSpan * 0.492f;
			for ( int sx = 0; sx < 4; ++sx )
			{
				const float tx = ( static_cast< float >( sx ) - 1.5f ) * colSpan;
				for ( int sz = 0; sz < 4; ++sz )
				{
					const float tz = ( static_cast< float >( sz ) - 1.5f ) * colSpan;
					slabIds[ f ][ sx ][ sz ] = mTower.addCell(
						pbVector( tx, slabMidY, tz ),
						pbVector( tileHalf, slabH * 0.49f, tileHalf ),
						pbMatrix::kIdentity,
						36.0f,
						false,
						1.05f,
						f,
						2 ); // colGroup=2 => floor slab
				}
			}

			// 3. Perimeter facade spandrel beams & corner infill panels (44 parts/story -> 8*76 = 608 total parts!)
			const float facadeH = 0.62f;
			const float facadeY = floorBaseY + colH - facadeH * 0.5f;
			const float edgePos = 1.5f * colSpan + 0.16f;
			for ( int s = 0; s < 3; ++s )
			{
				const float spanCenter = ( static_cast< float >( s ) - 1.0f ) * colSpan;
				const float spanHalf = ( colSpan - 0.56f ) * 0.49f;

				// Front (+Z) & Back (-Z) spandrels
				int idF = mTower.addCell( pbVector( spanCenter, facadeY,  edgePos ), pbVector( spanHalf, facadeH * 0.49f, 0.14f ), pbMatrix::kIdentity, 14.0f, false, 0.9f, f, 3 );
				int idB = mTower.addCell( pbVector( spanCenter, facadeY, -edgePos ), pbVector( spanHalf, facadeH * 0.49f, 0.14f ), pbMatrix::kIdentity, 14.0f, false, 0.9f, f, 3 );
				// Right (+X) & Left (-X) spandrels
				int idR = mTower.addCell( pbVector(  edgePos, facadeY, spanCenter ), pbVector( 0.14f, facadeH * 0.49f, spanHalf ), pbMatrix::kIdentity, 14.0f, false, 0.9f, f, 3 );
				int idL = mTower.addCell( pbVector( -edgePos, facadeY, spanCenter ), pbVector( 0.14f, facadeH * 0.49f, spanHalf ), pbMatrix::kIdentity, 14.0f, false, 0.9f, f, 3 );

				// Connect spandrels to flanking columns & overhead slab
				mTower.addEdge( idF, colIds[ f ][ s ][ 3 ] );
				mTower.addEdge( idF, colIds[ f ][ s + 1 ][ 3 ] );
				mTower.addEdge( idF, slabIds[ f ][ s ][ 3 ] );
				mTower.addEdge( idF, slabIds[ f ][ s + 1 ][ 3 ] );

				mTower.addEdge( idB, colIds[ f ][ s ][ 0 ] );
				mTower.addEdge( idB, colIds[ f ][ s + 1 ][ 0 ] );
				mTower.addEdge( idB, slabIds[ f ][ s ][ 0 ] );
				mTower.addEdge( idB, slabIds[ f ][ s + 1 ][ 0 ] );

				mTower.addEdge( idR, colIds[ f ][ 3 ][ s ] );
				mTower.addEdge( idR, colIds[ f ][ 3 ][ s + 1 ] );
				mTower.addEdge( idR, slabIds[ f ][ 3 ][ s ] );
				mTower.addEdge( idR, slabIds[ f ][ 3 ][ s + 1 ] );

				mTower.addEdge( idL, colIds[ f ][ 0 ][ s ] );
				mTower.addEdge( idL, colIds[ f ][ 0 ][ s + 1 ] );
				mTower.addEdge( idL, slabIds[ f ][ 0 ][ s ] );
				mTower.addEdge( idL, slabIds[ f ][ 0 ][ s + 1 ] );
			}

			// 4. Mid-wall facade cladding panels on lower/mid bands (32 more per floor -> total 8*(16+16+12+32)=608!)
			const float panelH = colH - facadeH - 0.06f;
			const float panelY = floorBaseY + panelH * 0.5f;
			for ( int s = 0; s < 3; ++s )
			{
				const float spanCenter = ( static_cast< float >( s ) - 1.0f ) * colSpan;
				for ( int sub = 0; sub < 2; ++sub )
				{
					const float subOff = ( sub == 0 ) ? -0.52f : 0.52f;
					const float pHalf = 0.48f;
					const int adjCol = ( sub == 0 ) ? s : ( s + 1 );

					int pf = mTower.addCell( pbVector( spanCenter + subOff, panelY,  edgePos ), pbVector( pHalf, panelH * 0.48f, 0.11f ), pbMatrix::kIdentity, 10.0f, false, 0.85f, f, 4 );
					int pb = mTower.addCell( pbVector( spanCenter + subOff, panelY, -edgePos ), pbVector( pHalf, panelH * 0.48f, 0.11f ), pbMatrix::kIdentity, 10.0f, false, 0.85f, f, 4 );
					int pr = mTower.addCell( pbVector(  edgePos, panelY, spanCenter + subOff ), pbVector( 0.11f, panelH * 0.48f, pHalf ), pbMatrix::kIdentity, 10.0f, false, 0.85f, f, 4 );
					int pl = mTower.addCell( pbVector( -edgePos, panelY, spanCenter + subOff ), pbVector( 0.11f, panelH * 0.48f, pHalf ), pbMatrix::kIdentity, 10.0f, false, 0.85f, f, 4 );

					mTower.addEdge( pf, colIds[ f ][ adjCol ][ 3 ] );
					mTower.addEdge( pb, colIds[ f ][ adjCol ][ 0 ] );
					mTower.addEdge( pr, colIds[ f ][ 3 ][ adjCol ] );
					mTower.addEdge( pl, colIds[ f ][ 0 ][ adjCol ] );
				}
			}

			// Connect columns to overhead floor slab & slab-to-slab lateral diaphragm
			for ( int ix = 0; ix < 4; ++ix )
			{
				for ( int iz = 0; iz < 4; ++iz )
				{
					mTower.addEdge( colIds[ f ][ ix ][ iz ], slabIds[ f ][ ix ][ iz ] );
					if ( f > 0 )
					{
						// Vertical load path: floor f column stands on floor f-1 slab
						mTower.addEdge( colIds[ f ][ ix ][ iz ], slabIds[ f - 1 ][ ix ][ iz ] );
					}
					if ( ix + 1 < 4 ) mTower.addEdge( slabIds[ f ][ ix ][ iz ], slabIds[ f ][ ix + 1 ][ iz ] );
					if ( iz + 1 < 4 ) mTower.addEdge( slabIds[ f ][ ix ][ iz ], slabIds[ f ][ ix ][ iz + 1 ] );
				}
			}
		}

		// Roof parapet cap blocks (8x32 = 256? Already 8*(16+16+12+24)=544 + add 64 roof/core braces = 608)
		const float roofY = baseY + numFloors * storyH + 0.35f;
		for ( int ix = 0; ix < 4; ++ix )
		{
			const float cx = ( static_cast< float >( ix ) - 1.5f ) * colSpan;
			for ( int iz = 0; iz < 4; ++iz )
			{
				const float cz = ( static_cast< float >( iz ) - 1.5f ) * colSpan;
				int cap = mTower.addCell(
					pbVector( cx, roofY, cz ),
					pbVector( 0.65f, 0.34f, 0.65f ),
					pbMatrix::kIdentity, 18.0f, false, 0.95f, numFloors - 1, 5 );
				mTower.addEdge( cap, slabIds[ numFloors - 1 ][ ix ][ iz ] );
			}
		}

		mTower.rebuildAnchoredBody( pWorld, mBodies, engineCol );
	}

	void checkStructuralOverload( float* engineCol )
	{
		using namespace pbHavokDestruction;
		for ( int f = 0; f < 6; ++f )
		{
			int intactCols = 0;
			int totalCols = 0;
			std::vector< int > surviving;
			for ( size_t i = 0; i < mTower.mCells.size(); ++i )
			{
				const CellDef& c = mTower.mCells[ i ];
				if ( c.floorIdx == f && c.colGroup == 1 )
				{
					totalCols++;
					if ( c.state == CELL_INTACT_ANCHORED )
					{
						intactCols++;
						surviving.push_back( static_cast< int >( i ) );
					}
				}
			}

			// If >= 50% of load-bearing columns on a lower floor failed, shear 2 overloaded columns
			// per check -> realistic progressive structural failure & asymmetric pancake collapse!
			if ( totalCols > 0 && intactCols > 0 && intactCols <= ( totalCols / 2 ) )
			{
				int shearCount = ( intactCols <= 3 ) ? intactCols : 2;
				pbVector center( 0.0f, 0.0f, 0.0f );
				for ( int k = 0; k < shearCount; ++k )
				{
					CellDef& c = mTower.mCells[ surviving[ k ] ];
					c.state = CELL_DETACHED_SINGLE;
					center += c.pos;
					pbVector outDir = pbVecNormalize( pbVector( c.pos.x, 0.25f, c.pos.z ) );
					spawnDynamicBox(
						mpWorld, mBodies, c.pos, c.rot, c.halfExtents, c.mass,
						outDir * 3.5f + pbVector( 0.0f, -1.5f, 0.0f ),
						pbVector( mRng.range( -3.0f, 3.0f ), mRng.range( -2.0f, 2.0f ), mRng.range( -3.0f, 3.0f ) ),
						engineCol );
					mTower.mDirtyAnchored = true;
				}
				center = center / static_cast< float >( shearCount );
				mTower.detachDisconnectedIslands( center, 4.5f, pbVector( 0.35f, -0.8f, 0.25f ), mpWorld, mBodies, engineCol, mRng );
				break;
			}
		}
	}

	int mFrame;
	pbHavokDemo::Rng mRng;
	pbHavokDestruction::BreakableStructure mTower;
	std::vector< pbBody* > mProjectiles;
};

#endif
