#ifndef _PB_HAVOK_SHATTER_TOWER_AND_BRIDGE_H_
#define _PB_HAVOK_SHATTER_TOWER_AND_BRIDGE_H_

// Ported from Havok 2025 SDK:
//   Core/Shapes/BreakableCompound/NpBreakableCompoundShapeDemo.cpp
//   UseCases/Destruction/VariantShatterObjects/NpVariantShatterObjectsDemo.cpp
//
// Twin-Span Breakable Masonry Arch Bridge (~260 interconnected voussoir, spandrel,
// pier & deck blocks anchored at abutments + central pier) flanked by 4 Pre-Fractured
// Voronoi Convex-Shard Pillars (256 true 3D pbPolytopeShape ConvexHull shards)
// supporting heavy overhead concrete lintels.
// Heavy artillery shells demolish the central bridge pier, arch keystones, and
// Voronoi shatter pillars -> tests BOTH complex arch connectivity BFS AND
// ConvexHull-vs-ConvexHull / ConvexHull-vs-Box narrowphase!

#include "pbHavokDestructionCommon.h"

class pbHavokShatterTowerAndBridge : public pbBenchmark
{
public:
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		if ( bResetView )
		{
			fwSetViewLocation( 38.0f, 28.0f, 24.0f, 0.0f, 3.8f );
		}
		return new pbHavokShatterTowerAndBridge( pWorld );
	}

	virtual const char* getName( void ) const
	{
		return "Havok Breakable Arch Bridge & Voronoi Shatter Pillars (256 Convex Shards)";
	}

	virtual int getFrameCount( void ) const
	{
		return 600;
	}

	virtual void step( float dt )
	{
		mFrame++;
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );

		// Artillery barrage targeting central pier, twin arch keystones, and 4 Voronoi pillars
		struct Salvo
		{
			int frame;
			float sx, sy, sz;
			float vx, vy, vz;
			float radius, mass;
		};
		static const Salvo kSalvos[] = {
			// Strike 1: Front-Left Voronoi Pillar
			{  18, -7.5f, 3.0f, 16.0f,   0.0f, 0.8f, -34.0f, 0.55f, 220.0f },
			// Strike 2: Front-Right Voronoi Pillar
			{  34,  7.5f, 3.0f, 16.0f,   0.0f, 0.8f, -34.0f, 0.55f, 220.0f },
			// Strike 3: Central Bridge Pier base (triggers twin-arch connectivity failure!)
			{  60,  0.0f, 2.2f, 15.0f,   0.0f, 1.0f, -36.0f, 0.72f, 450.0f },
			// Strike 4: Left Arch Keystone
			{ 100, -5.8f, 5.2f, 15.0f,   0.0f, 1.0f, -36.0f, 0.68f, 380.0f },
			// Strike 5: Right Arch Keystone
			{ 130,  5.8f, 5.2f, 15.0f,   0.0f, 1.0f, -36.0f, 0.68f, 380.0f },
			// Strike 6: Back-Left Voronoi Pillar
			{ 175, -7.5f, 4.2f, -16.0f,  0.0f, 0.8f,  34.0f, 0.58f, 240.0f },
			// Strike 7: Back-Right Voronoi Pillar
			{ 195,  7.5f, 4.2f, -16.0f,  0.0f, 0.8f,  34.0f, 0.58f, 240.0f },
			// Strike 8: Heavy diagonal demolition shell sweeping cleanly into bridge deck (clear of abutments)
			{ 245, -10.5f, 6.5f, 14.5f, 18.0f, 1.5f, -32.0f, 0.78f, 520.0f },
		};

		const int nSalvos = static_cast< int >( sizeof( kSalvos ) / sizeof( kSalvos[ 0 ] ) );
		for ( int i = 0; i < nSalvos; ++i )
		{
			if ( mFrame == kSalvos[ i ].frame )
			{
				mProjectiles.push_back( pbHavokDestruction::spawnProjectileSphere(
					mpWorld, mBodies,
					pbVector( kSalvos[ i ].sx, kSalvos[ i ].sy, kSalvos[ i ].sz ),
					pbVector( kSalvos[ i ].vx, kSalvos[ i ].vy, kSalvos[ i ].vz ),
					kSalvos[ i ].radius, kSalvos[ i ].mass,
					pbHavokDestruction::colorCannonball() ) );
			}
		}

		mpWorld->step( dt );

		// 1. Step Breakable Arch Bridge connectivity BFS + secondary island shattering
		mBridge.stepFractureDynamics(
			mpWorld, mBodies, mProjectiles,
			0.75f, 2.35f, engineCol, mRng );

		// 2. Step Voronoi Convex-Shard Pillars: check projectile impact -> shatter pillar connectivity!
		stepVoronoiPillars( engineCol );
	}

	virtual unsigned int onUserExplosion( float cx, float cy, float cz, float radius, float strength, float upward )
	{
		using namespace pbHavokDestruction;
		float* engineCol = const_cast< float* >( mpWorld->getWorldColor() );
		const pbVector center( cx, cy, cz );
		unsigned int total = mBridge.applyUserBlast( center, radius, strength, upward, mpWorld, mBodies, engineCol, mRng );

		const float chargeFrac = clampf( strength / 28.0f, 0.10f, 1.0f );
		const float hitR = clampf( 1.9f + chargeFrac * 5.0f, 1.9f, ( radius * 0.70f > 1.9f ) ? ( radius * 0.70f ) : 1.9f );
		const float hitSpeed = clampf( 6.0f + strength * 0.65f, 6.5f, 24.0f );
		const pbVector upBias( 0.0f, clampf( upward / 14.0f, 0.2f, 0.75f ), 0.0f );

		for ( size_t i = 0; i < mPillars.size(); ++i )
		{
			VoronoiPillar& pil = mPillars[ i ];
			if ( pil.shattered ) continue;
			const float dx = center.x - pil.baseCenter.x;
			const float dz = center.z - pil.baseCenter.z;
			const float clampedY = clampf( center.y, 0.4f, 0.4f + pil.height );
			const float dy = center.y - clampedY;
			if ( dx * dx + dy * dy + dz * dz <= ( hitR + 1.2f ) * ( hitR + 1.2f ) )
			{
				shatterVoronoiPillar( pil, center, upBias, hitSpeed, engineCol );
				total += static_cast< unsigned int >( pil.shards.size() ) + 1u;
			}
		}
		return total;
	}

private:
	struct VoronoiPillar
	{
		pbVector baseCenter;
		float height;
		pbBody* intactBody;
		pbBody* capLintelBody;
		bool shattered;
		struct ShardSpec
		{
			pbVector pos;
			pbVector halfExtents;
			pbMatrix rot;
			float mass;
		};
		std::vector< ShardSpec > shards;
	};

	pbHavokShatterTowerAndBridge( pbWorld* pWorld )
		: pbBenchmark( pWorld )
		, mFrame( 0 )
		, mRng( 0x8503C91Du )
	{
		using namespace pbHavokDestruction;
		float* engineCol = const_cast< float* >( pWorld->getWorldColor() );

		// Pre-build 6 reusable Voronoi shard convex hull templates once at startup
		// so shattering 64 shards/pillar requires ZERO runtime QuickHull recomputation
		// and renders in just 6 instanced GPU draw calls across all 4 pillars.
		const float sliceH = 6.4f / 16.0f;
		const pbVector shardExt( 0.44f, sliceH * 0.48f, 0.44f );
		for ( int v = 0; v < kNumShardVariants; ++v )
		{
			mShardTemplates[ v ] = createVoronoiShardVariant( v, shardExt, engineCol );
		}

		// Wide canyon floor so artillery shells & Voronoi shards stay in-bounds
		addStaticBox( pWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 140.0f, 0.5f, 140.0f ), pbMatrix::kIdentity, 0.62f, 0.05f, colorFloorDark() );

		// Left & Right static stone bridge abutments (anchor bridge ends)
		addStaticBox( pWorld, mBodies, pbVector( -14.2f, 2.8f, 0.0f ), pbVector( 2.6f, 2.8f, 2.8f ), pbMatrix::kIdentity, 0.65f, 0.05f, colorAbutment() );
		addStaticBox( pWorld, mBodies, pbVector(  14.2f, 2.8f, 0.0f ), pbVector( 2.6f, 2.8f, 2.8f ), pbMatrix::kIdentity, 0.65f, 0.05f, colorAbutment() );

		// Build Twin-Span Breakable Masonry Arch Bridge (~256 interconnected blocks)
		buildArchBridge( pWorld, engineCol );

		// Build 4 Pre-Fractured Voronoi Convex-Shard Pillars (4 x 64 = 256 true ConvexHull shards)
		// flanking front & back of the bridge
		const pbVector pillarBases[ 4 ] = {
			pbVector( -7.5f, 0.0f,  6.2f ),
			pbVector(  7.5f, 0.0f,  6.2f ),
			pbVector( -7.5f, 0.0f, -6.2f ),
			pbVector(  7.5f, 0.0f, -6.2f ),
		};
		for ( int i = 0; i < 4; ++i )
		{
			buildVoronoiPillar( pWorld, pillarBases[ i ], engineCol );
		}
	}

	void buildArchBridge( pbWorld* pWorld, float* engineCol )
	{
		using namespace pbHavokDestruction;

		mBridge.mMaxCompoundCells = 22;
		mBridge.mSecondaryBreakDeltaV = 5.4f;

		const float deckY = 5.75f;
		const float deckHalfY = 0.28f;
		const int zRows = 3; // 3 blocks across bridge width (Z = -1.5, 0.0, +1.5)
		const float zSpacing = 1.48f;
		const float zHalf = 0.72f;

		// 1. Central breakable pier (X = 0, Y = 0..5.4, 2x6x3 = 36 blocks, bottom row anchored)
		for ( int iy = 0; iy < 6; ++iy )
		{
			const float y = ( static_cast< float >( iy ) + 0.5f ) * 0.88f;
			for ( int ix = 0; ix < 2; ++ix )
			{
				const float x = ( ix == 0 ) ? -0.52f : 0.52f;
				for ( int iz = 0; iz < zRows; ++iz )
				{
					const float z = ( static_cast< float >( iz ) - 1.0f ) * zSpacing;
					mBridge.addCell(
						pbVector( x, y, z ),
						pbVector( 0.50f, 0.43f, zHalf ),
						pbMatrix::kIdentity,
						26.0f,
						( iy == 0 ),
						( iy == 0 ) ? 1.1f : 0.95f,
						iy, 1 );
				}
			}
		}

		// 2. Twin curved masonry arch rings (Left arch centered at X=-5.8, Right arch at X=+5.8)
		const float archCentersX[ 2 ] = { -5.8f, 5.8f };
		const float archRadius = 5.2f;
		const int archSegs = 13;
		for ( int a = 0; a < 2; ++a )
		{
			const float cx = archCentersX[ a ];
			for ( int s = 0; s < archSegs; ++s )
			{
				const float frac = ( static_cast< float >( s ) + 0.5f ) / static_cast< float >( archSegs );
				const float theta = 0.14f * PB_PI + frac * ( 0.72f * PB_PI ); // 25..155 deg
				const float vx = cx - std::cos( theta ) * archRadius;
				const float vy = 0.45f + std::sin( theta ) * ( archRadius * 0.92f );
				const float tilt = theta - PB_PI * 0.5f;
				const pbMatrix R = pbMatRotationZ( tilt );

				const bool touchesAbutment = ( a == 0 && s == 0 ) || ( a == 1 && s == archSegs - 1 );
				for ( int iz = 0; iz < zRows; ++iz )
				{
					const float z = ( static_cast< float >( iz ) - 1.0f ) * zSpacing;
					mBridge.addCell(
						pbVector( vx, vy, z ),
						pbVector( 0.52f, 0.40f, zHalf ),
						R,
						22.0f,
						touchesAbutment,
						1.0f,
						s, 2 );
				}
			}
		}

		// 3. Spandrel fill blocks connecting arch curve up to flat road deck
		for ( int ix = -11; ix <= 11; ++ix )
		{
			if ( ix == 0 ) continue;
			const float x = static_cast< float >( ix ) * 1.02f;
			const float nearestCenter = ( x < 0.0f ) ? -5.8f : 5.8f;
			const float dx = x - nearestCenter;
			const float rSq = archRadius * archRadius - dx * dx;
			const float archTopY = ( rSq > 0.0f ) ? ( 0.45f + std::sqrt( rSq ) * 0.92f + 0.40f ) : 1.0f;
			const float gap = ( deckY - deckHalfY ) - archTopY;
			if ( gap > 0.32f )
			{
				const float h = gap * 0.49f;
				const float cy = archTopY + h;
				const bool abutmentSide = ( ix <= -11 || ix >= 11 );
				for ( int iz = 0; iz < zRows; ++iz )
				{
					const float z = ( static_cast< float >( iz ) - 1.0f ) * zSpacing;
					mBridge.addCell(
						pbVector( x, cy, z ),
						pbVector( 0.49f, h, zHalf ),
						pbMatrix::kIdentity,
						16.0f,
						abutmentSide,
						0.95f,
						0, 3 );
				}
			}
		}

		// 4. Segmented bridge road deck + side stone parapets (X = -11.5..+11.5)
		const int deckCols = 22;
		const float deckStep = 23.2f / static_cast< float >( deckCols );
		for ( int c = 0; c < deckCols; ++c )
		{
			const float x = -11.6f + ( static_cast< float >( c ) + 0.5f ) * deckStep;
			const bool anchoredEnd = ( c == 0 || c == deckCols - 1 );
			for ( int iz = 0; iz < zRows; ++iz )
			{
				const float z = ( static_cast< float >( iz ) - 1.0f ) * zSpacing;
				mBridge.addCell(
					pbVector( x, deckY, z ),
					pbVector( deckStep * 0.49f, deckHalfY, zHalf ),
					pbMatrix::kIdentity,
					20.0f,
					anchoredEnd,
					1.0f,
					1, 4 );
			}
			// Parapet guardrail blocks along +Z and -Z edges (every other segment for crisp battlements)
			if ( ( c & 1 ) == 0 )
			{
				mBridge.addCell( pbVector( x, deckY + 0.58f,  2.05f ), pbVector( deckStep * 0.46f, 0.30f, 0.18f ), pbMatrix::kIdentity, 8.0f, anchoredEnd, 0.85f, 2, 5 );
				mBridge.addCell( pbVector( x, deckY + 0.58f, -2.05f ), pbVector( deckStep * 0.46f, 0.30f, 0.18f ), pbMatrix::kIdentity, 8.0f, anchoredEnd, 0.85f, 2, 5 );
			}
		}

		mBridge.buildProximityGraph( 0.16f );
		mBridge.rebuildAnchoredBody( pWorld, mBodies, engineCol );
	}

	void buildVoronoiPillar( pbWorld* pWorld, const pbVector& baseCenter, float* engineCol )
	{
		using namespace pbHavokDestruction;

		VoronoiPillar pil;
		pil.baseCenter = baseCenter;
		pil.height = 6.4f;
		pil.shattered = false;

		// Pedestal base
		addStaticBox(
			pWorld, mBodies,
			pbVector( baseCenter.x, 0.2f, baseCenter.z ),
			pbVector( 1.25f, 0.2f, 1.25f ),
			pbMatrix::kIdentity, 0.65f, 0.05f, colorSteelDark() );

		// Pre-compute 64 irregular 3D Voronoi shard cells (2x2x16 stacked Voronoi slices)
		const int slicesY = 16;
		const float sliceH = pil.height / static_cast< float >( slicesY );
		for ( int sy = 0; sy < slicesY; ++sy )
		{
			const float y = 0.40f + ( static_cast< float >( sy ) + 0.5f ) * sliceH;
			const float twist = ( sy & 1 ) ? 0.35f : 0.0f;
			for ( int q = 0; q < 4; ++q )
			{
				const float ang = twist + ( static_cast< float >( q ) * PB_PI * 0.5f ) + 0.4f;
				const float r = 0.46f;
				VoronoiPillar::ShardSpec sp;
				sp.pos = pbVector(
					baseCenter.x + std::cos( ang ) * r,
					y,
					baseCenter.z + std::sin( ang ) * r );
				sp.halfExtents = pbVector( 0.44f, sliceH * 0.48f, 0.44f );
				sp.rot = pbMatRotationY( ang );
				sp.mass = 9.5f;
				pil.shards.push_back( sp );
			}
		}

		// Intact pillar proxy (static compound box column until hit, then shatters into 64 true ConvexHull shards!)
		pbBoxShape* pIntact = new pbBoxShape;
		pIntact->setExtent( pbVector( 0.94f, pil.height * 0.5f, 0.94f ) );
		pIntact->setFriction( 0.6f );
		pIntact->setRestitution( 0.05f );
		pIntact->setUserData( engineCol );

		pbBodyDesc desc;
		desc.mMass = 0.0f;
		desc.mPosition = pbVector( baseCenter.x, 0.40f + pil.height * 0.5f, baseCenter.z );
		desc.mOrientation = pbMatrix::kIdentity;
		desc.mpShape = pIntact;
		pil.intactBody = pWorld->createBody( desc );
		assert( pil.intactBody != NULL );
		mBodies.push_back( pil.intactBody );

		// Heavy concrete lintel cap sitting atop the pillar (static until pillar shatters, then drops!)
		pbBoxShape* pCap = new pbBoxShape;
		pCap->setExtent( pbVector( 1.55f, 0.42f, 1.55f ) );
		pCap->setFriction( 0.6f );
		pCap->setRestitution( 0.05f );
		pCap->setUserData( colorAbutment() );

		pbBodyDesc capDesc;
		capDesc.mMass = 0.0f;
		capDesc.mPosition = pbVector( baseCenter.x, 0.40f + pil.height + 0.42f, baseCenter.z );
		capDesc.mOrientation = pbMatrix::kIdentity;
		capDesc.mpShape = pCap;
		pil.capLintelBody = pWorld->createBody( capDesc );
		assert( pil.capLintelBody != NULL );
		mBodies.push_back( pil.capLintelBody );

		mPillars.push_back( pil );
	}

	void stepVoronoiPillars( float* engineCol )
	{
		using namespace pbHavokDestruction;

		for ( size_t i = 0; i < mPillars.size(); ++i )
		{
			VoronoiPillar& pil = mPillars[ i ];
			if ( pil.shattered ) continue;

			bool hit = false;
			pbVector hitPos( pil.baseCenter.x, 3.2f, pil.baseCenter.z );
			pbVector hitDir( 0.0f, 0.2f, -1.0f );
			float hitSpeed = 14.0f;

			for ( size_t pi = 0; pi < mProjectiles.size(); ++pi )
			{
				pbBody* proj = mProjectiles[ pi ];
				if ( !proj ) continue;
				pbVector pPos, pVel;
				mpWorld->markForRead();
				proj->getPosition( pPos );
				proj->getLinearVelocity( pVel );
				mpWorld->unmarkForRead();

				const float spd = pbVecLength( pVel );
				if ( spd < 6.0f ) continue;

				const float dx = pPos.x - pil.baseCenter.x;
				const float dz = pPos.z - pil.baseCenter.z;
				if ( dx * dx + dz * dz <= ( 1.85f * 1.85f ) && pPos.y >= 0.0f && pPos.y <= pil.height + 1.4f )
				{
					hit = true;
					hitPos = pPos;
					hitDir = pVel / spd;
					hitSpeed = clampf( spd * 0.42f, 8.0f, 18.0f );
					proj->setLinearVelocity( pVel * 0.78f );
					break;
				}
			}

			if ( !hit ) continue;
			shatterVoronoiPillar( pil, hitPos, hitDir, hitSpeed, engineCol );
		}
	}

	void shatterVoronoiPillar(
		VoronoiPillar& pil,
		const pbVector& hitPos,
		const pbVector& hitDir,
		float hitSpeed,
		float* engineCol )
	{
		using namespace pbHavokDestruction;
		if ( pil.shattered ) return;

		pil.shattered = true;
		removeBodyFromWorld( mpWorld, mBodies, pil.intactBody );
		pil.intactBody = NULL;

		// Convert heavy top lintel cap into a falling dynamic rigid body!
		pbVector capPos( pil.baseCenter.x, 0.40f + pil.height + 0.42f, pil.baseCenter.z );
		removeBodyFromWorld( mpWorld, mBodies, pil.capLintelBody );
		pil.capLintelBody = spawnDynamicBox(
			mpWorld, mBodies, capPos, pbMatrix::kIdentity,
			pbVector( 1.55f, 0.42f, 1.55f ), 320.0f,
			hitDir * 2.5f + pbVector( 0.0f, -1.0f, 0.0f ),
			pbVector( mRng.range( -1.8f, 1.8f ), mRng.range( -1.0f, 1.0f ), mRng.range( -1.8f, 1.8f ) ),
			colorAbutment() );

		// Spawn 64 true 3D Voronoi ConvexHull shards (pbPolytopeShape) cloned from 6 pre-built templates
		for ( size_t s = 0; s < pil.shards.size(); ++s )
		{
			const VoronoiPillar::ShardSpec& sp = pil.shards[ s ];
			const int vIdx = static_cast< int >( s % kNumShardVariants );
			pbPolytopeShape* pHull = new pbPolytopeShape;
			pHull->copyConvexHullFrom( *mShardTemplates[ vIdx ] );
			pHull->setFriction( 0.55f );
			pHull->setRestitution( 0.12f );
			pHull->setUserData( engineCol );

			pbVector d = sp.pos - hitPos;
			float dist = pbVecLength( d );
			pbVector radial = ( dist > 1e-4f ) ? ( d / dist ) : pbVector( 0.0f, 1.0f, 0.0f );
			float falloff = clampf( 1.0f - dist / 6.5f, 0.20f, 1.0f );
			pbVector v = radial * ( hitSpeed * falloff ) + hitDir * ( hitSpeed * 0.55f * falloff )
				+ pbVector( mRng.range( -2.2f, 2.2f ), mRng.range( 0.5f, 3.0f ), mRng.range( -2.2f, 2.2f ) );
			pbVector w( mRng.range( -8.0f, 8.0f ), mRng.range( -8.0f, 8.0f ), mRng.range( -8.0f, 8.0f ) );

			pbBodyDesc sd;
			sd.mQuality = PB_NORMAL_QUALITY;
			sd.mMass = sp.mass;
			sd.mPosition = sp.pos;
			sd.mOrientation = sp.rot * pbMatRotationX( mRng.range( -0.35f, 0.35f ) );
			sd.mLinearVelocity = clampVecLength( v, 32.0f );
			sd.mAngularVelocity = clampVecLength( w, 12.0f );
			sd.mLinearDamping = 0.04f;
			sd.mAngularDamping = 0.08f;
			sd.mpShape = pHull;

			pbBody* pShard = mpWorld->createBody( sd );
			assert( pShard != NULL );
			mBodies.push_back( pShard );
		}
	}

public:
	virtual ~pbHavokShatterTowerAndBridge( void )
	{
		for ( int v = 0; v < kNumShardVariants; ++v )
		{
			delete mShardTemplates[ v ];
			mShardTemplates[ v ] = NULL;
		}
	}

private:
	static const int kNumShardVariants = 6;
	pbPolytopeShape* mShardTemplates[ kNumShardVariants ];
	int mFrame;
	pbHavokDemo::Rng mRng;
	pbHavokDestruction::BreakableStructure mBridge;
	std::vector< VoronoiPillar > mPillars;
	std::vector< pbBody* > mProjectiles;
};

#endif
