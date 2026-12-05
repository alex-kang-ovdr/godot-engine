#ifndef _PB_ISM_PROFILE_VOXEL_H_
#define _PB_ISM_PROFILE_VOXEL_H_

// Ported 1:1 from Unreal/Godot InstancedMeshProfile (FProfileLayout::Generate, Seed=1337):
//   - Size 24  (629 dynamic 1x1x1m boxes):   #86 Drop, #87 Blast (t=1.5s)
//   - Size 64  (4,149 dynamic 1x1x1m boxes): #88 Drop, #89 Blast (t=1.5s)
//   - Size 144 (21,319 dynamic 1x1x1m boxes):#90 Drop, #91 Blast (t=1.5s)
//
// Exact deterministic biome/terrain/tree layout + baseplate at y=-2.5 (top y=-2.0) +
// z_offset=+5.0m drop + optional t=1.5s radial velocity blast (r=size*0.35, v=25m/s).

#include <Benchmarks/pbBenchmark.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <map>
#include <tuple>
#include <vector>

namespace pbISMProfile
{

static constexpr uint8_t BLOCK_GRASS  = 4;
static constexpr uint8_t BLOCK_DIRT   = 5;
static constexpr uint8_t BLOCK_SAND   = 6;
static constexpr uint8_t BLOCK_SNOW   = 7;
static constexpr uint8_t BLOCK_LOG    = 8;
static constexpr uint8_t BLOCK_LEAVES = 9;
static constexpr uint8_t BLOCK_WATER  = 10;
static constexpr uint8_t BLOCK_STONE  = 11;

enum Biome : int
{
	BIOME_PLAINS    = 0,
	BIOME_FOREST    = 1,
	BIOME_DESERT    = 2,
	BIOME_SNOW      = 3,
	BIOME_COAST     = 4,
	BIOME_HIGHLANDS = 5
};

struct BlockCell
{
	int x, y, z;
	uint8_t type;
};

struct Climate
{
	float t, h, c, e, w, d;
};

inline uint32_t mixHash( uint32_t v )
{
	v ^= v >> 16;
	v *= 0x7FEB352Du;
	v ^= v >> 15;
	v *= 0x846CA68Bu;
	v ^= v >> 16;
	return v;
}

inline uint32_t cellHash( int seed, int x, int y, uint32_t salt )
{
	uint32_t v = static_cast< uint32_t >( seed ) * 0x9E3779B9u;
	v ^= static_cast< uint32_t >( x ) * 0x85EBCA6Bu;
	v ^= static_cast< uint32_t >( y ) * 0xC2B2AE35u;
	v ^= salt;
	return mixHash( v );
}

inline float hashNoise( int seed, int x, int y )
{
	return static_cast< float >( cellHash( seed, x, y, 0x68BC21EBu ) & 0xFFFFu ) / 32767.5f - 1.0f;
}

inline float lerpf( float a, float b, float t )
{
	return a + t * ( b - a );
}

inline float valueNoise( int seed, int x, int y, int cell )
{
	const float fc = static_cast< float >( cell );
	const int gx = static_cast< int >( std::floor( static_cast< float >( x ) / fc ) );
	const int gy = static_cast< int >( std::floor( static_cast< float >( y ) / fc ) );
	const float lx = static_cast< float >( x - gx * cell ) / fc;
	const float ly = static_cast< float >( y - gy * cell ) / fc;
	const float sx = ( lx * lx ) * ( 3.0f - 2.0f * lx );
	const float sy = ( ly * ly ) * ( 3.0f - 2.0f * ly );
	const float south = lerpf( hashNoise( seed, gx, gy ), hashNoise( seed, gx + 1, gy ), sx );
	const float north = lerpf( hashNoise( seed, gx, gy + 1 ), hashNoise( seed, gx + 1, gy + 1 ), sx );
	return lerpf( south, north, sy );
}

inline float clampf( float v, float lo, float hi )
{
	return ( v < lo ) ? lo : ( ( v > hi ) ? hi : v );
}

inline Climate sampleClimate( int seed, int size, int x, int y )
{
	const float den = static_cast< float >( ( size > 1 ) ? ( size - 1 ) : 1 );
	const float nx = ( static_cast< float >( x ) / den ) * 2.0f - 1.0f;
	const float ny = ( static_cast< float >( y ) / den ) * 2.0f - 1.0f;
	const float edge = ( std::fabs( nx ) > std::fabs( ny ) ) ? std::fabs( nx ) : std::fabs( ny );
	Climate cl;
	cl.t = clampf( nx * 0.90f + valueNoise( seed ^ 0x29D1, x, y, 29 ) * 0.25f, -1.0f, 1.0f );
	cl.h = clampf( -ny * 0.86f + valueNoise( seed ^ 0x61C8, x, y, 31 ) * 0.24f, -1.0f, 1.0f );
	cl.c = clampf( ( 0.82f - edge ) * 1.75f + valueNoise( seed ^ 0x38AB, x, y, 37 ) * 0.22f, -1.0f, 1.0f );
	cl.e = valueNoise( seed ^ 0x713D, x, y, 19 );
	cl.w = valueNoise( seed ^ 0x4C91, x, y, 13 );
	cl.d = valueNoise( seed ^ 0x17A4B, x, y, 23 );
	return cl;
}

inline int chooseBiome( const Climate& cl, int size, int x, int y )
{
	const int center = size / 2;
	const int quarter = size / 4;
	const int farPos = size - quarter - 1;
	const int coreR = ( size / 30 > 3 ) ? ( size / 30 ) : 3;
	const int coreR2 = coreR * coreR;
	auto isCore = [&]( int cx, int cy ) -> bool {
		const int dx = x - cx;
		const int dy = y - cy;
		return dx * dx + dy * dy <= coreR2;
	};
	if ( isCore( center, farPos ) ) return BIOME_PLAINS;
	if ( isCore( center, quarter ) ) return BIOME_FOREST;
	if ( isCore( farPos, farPos ) ) return BIOME_DESERT;
	if ( isCore( quarter, center ) ) return BIOME_SNOW;
	const int hr = ( size / 12 > 5 ) ? ( size / 12 ) : 5;
	const int hdx = x - quarter;
	const int hdy = y - quarter;
	if ( hdx * hdx + hdy * hdy < hr * hr || ( cl.c > 0.45f && cl.w > 0.35f ) ) return BIOME_HIGHLANDS;
	const int coastLim = ( size / 14 > 5 ) ? ( size / 14 ) : 5;
	if ( x <= coastLim || cl.c < -0.05f ) return BIOME_COAST;
	if ( cl.t < -0.28f ) return BIOME_SNOW;
	if ( cl.t > 0.28f && cl.h < 0.18f ) return BIOME_DESERT;
	if ( cl.h > 0.22f ) return BIOME_FOREST;
	return BIOME_PLAINS;
}

inline int roundToInt( float v )
{
	return static_cast< int >( std::floor( v + 0.5f ) );
}

inline int terrainHeight( int seed, int x, int y, const Climate& cl, int biome )
{
	const float detail = valueNoise( seed ^ 0x5F356, x, y, 7 );
	const float peaks = ( biome == BIOME_HIGHLANDS ) ? ( 3.0f + std::fabs( cl.w ) * 4.0f ) : 0.0f;
	float base = 4.0f;
	base += cl.c * 1.8f;
	base -= cl.e * 1.3f;
	base += cl.d * 1.0f;
	base += detail * 1.4f;
	base += peaks;
	if ( biome == BIOME_COAST )
	{
		const int r = roundToInt( base - 1.0f );
		return ( r < 0 ) ? 0 : ( ( r > 3 ) ? 3 : r );
	}
	const int r = roundToInt( base );
	return ( r < 1 ) ? 1 : ( ( r > 11 ) ? 11 : r );
}

inline uint8_t surfaceMaterial( int seed, int x, int y, int height, const Climate& cl, int biome )
{
	const uint32_t var = cellHash( seed, x, y, 0xA511E9B3u );
	if ( biome == BIOME_DESERT ) return ( var % 19u == 0u ) ? BLOCK_STONE : BLOCK_SAND;
	if ( biome == BIOME_SNOW ) return ( height > 9 && var % 7u == 0u ) ? BLOCK_STONE : BLOCK_SNOW;
	if ( biome == BIOME_COAST ) return ( height <= 1 && cl.c < -0.25f ) ? BLOCK_WATER : BLOCK_SAND;
	if ( biome == BIOME_HIGHLANDS ) return ( cl.t < -0.48f && height >= 10 && var % 3u == 0u ) ? BLOCK_SNOW : BLOCK_STONE;
	return ( var % 29u == 0u ) ? BLOCK_DIRT : BLOCK_GRASS;
}

// UE 5.6 FRandomStream LCG (bit-exact mantissa extraction)
struct UERandomStream
{
	uint32_t s;
	explicit UERandomStream( uint32_t seed ) : s( seed ) {}

	float fraction()
	{
		s = s * 196314165u + 907633515u;
		uint32_t bits = 0x3F800000u | ( s >> 9 );
		float f = 1.0f;
		std::memcpy( &f, &bits, sizeof( f ) );
		return f - 1.0f;
	}

	int randRange( int lo, int hi )
	{
		const int rng = ( hi - lo ) + 1;
		return lo + static_cast< int >( std::trunc( fraction() * static_cast< float >( rng ) ) );
	}
};

inline void addTree( int x, int y, int ground, std::map< std::tuple< int, int, int >, uint8_t >& mats )
{
	for ( int z = ground + 1; z < ground + 5; ++z )
	{
		mats[std::make_tuple( z, y, x )] = BLOCK_LOG;
	}
	for ( int z = ground + 3; z < ground + 6; ++z )
	{
		const int radius = ( z == ground + 5 ) ? 1 : 2;
		for ( int dy = -radius; dy <= radius; ++dy )
		{
			for ( int dx = -radius; dx <= radius; ++dx )
			{
				if ( std::abs( dx ) + std::abs( dy ) > radius + 1 ) continue;
				const auto key = std::make_tuple( z, y + dy, x + dx );
				if ( mats.find( key ) == mats.end() )
				{
					mats[key] = BLOCK_LEAVES;
				}
			}
		}
	}
}

inline std::vector< BlockCell > generateLayout( int seed, int size )
{
	const int n = size * size;
	std::vector< Climate > clim( n );
	std::vector< int > biomes( n, 0 );
	std::vector< int > heights( n, 0 );
	for ( int y = 0; y < size; ++y )
	{
		for ( int x = 0; x < size; ++x )
		{
			const int i = y * size + x;
			clim[i] = sampleClimate( seed, size, x, y );
			biomes[i] = chooseBiome( clim[i], size, x, y );
			heights[i] = terrainHeight( seed, x, y, clim[i], biomes[i] );
		}
	}

	// Key ordered by (z, y, x) so output matches FProfileLayout::Generate sort order
	std::map< std::tuple< int, int, int >, uint8_t > mats;
	for ( int y = 0; y < size; ++y )
	{
		for ( int x = 0; x < size; ++x )
		{
			const int i = y * size + x;
			uint8_t m = surfaceMaterial( seed, x, y, heights[i], clim[i], biomes[i] );
			const int h0 = ( x > 0 ) ? heights[i - 1] : heights[i];
			const int h1 = ( x + 1 < size ) ? heights[i + 1] : heights[i];
			const int h2 = ( y > 0 ) ? heights[i - size] : heights[i];
			const int h3 = ( y + 1 < size ) ? heights[i + size] : heights[i];
			const int dxMax = std::max( std::abs( heights[i] - h0 ), std::abs( heights[i] - h1 ) );
			const int dyMax = std::max( std::abs( heights[i] - h2 ), std::abs( heights[i] - h3 ) );
			const bool exposedX = ( biomes[i] != BIOME_DESERT && biomes[i] != BIOME_COAST ) && ( dxMax >= 3 );
			const bool exposedY = ( dyMax >= 3 );
			if ( exposedX || exposedY ) m = BLOCK_STONE;
			mats[std::make_tuple( heights[i], y, x )] = m;
		}
	}

	const int center = size / 2;
	const int forestY = size / 4;
	const int fi = forestY * size + center;
	std::vector< std::pair< int, int > > sites;
	if ( size >= 17 && biomes[fi] == BIOME_FOREST )
	{
		sites.emplace_back( center, forestY );
		addTree( center, forestY, heights[fi], mats );
	}
	UERandomStream rs( static_cast< uint32_t >( seed ) ^ 0x51F15Eu );
	int attempts = n / 80;
	if ( attempts < 24 ) attempts = 24;
	if ( attempts > 420 ) attempts = 420;
	for ( int a = 0; a < attempts; ++a )
	{
		const int x = rs.randRange( 4, size - 5 );
		const int y = rs.randRange( 4, size - 5 );
		const int i = y * size + x;
		if ( biomes[i] != BIOME_FOREST || ( cellHash( seed, x, y, 0x3C6EF372u ) % 5u ) != 0u ) continue;
		bool tooClose = false;
		for ( const auto& s : sites )
		{
			if ( std::abs( x - s.first ) < 6 && std::abs( y - s.second ) < 6 )
			{
				tooClose = true;
				break;
			}
		}
		if ( tooClose ) continue;
		sites.emplace_back( x, y );
		addTree( x, y, heights[i], mats );
	}

	std::vector< BlockCell > blocks;
	blocks.reserve( mats.size() );
	for ( const auto& kv : mats )
	{
		BlockCell bc;
		bc.z = std::get< 0 >( kv.first );
		bc.y = std::get< 1 >( kv.first );
		bc.x = std::get< 2 >( kv.first );
		bc.type = kv.second;
		blocks.push_back( bc );
	}
	return blocks;
}

inline float* blockColor( uint8_t blockType )
{
	static float kPalette[12][4] = {
		{ 0.55f, 0.58f, 0.62f, 1.0f }, // 0
		{ 0.55f, 0.58f, 0.62f, 1.0f }, // 1
		{ 0.55f, 0.58f, 0.62f, 1.0f }, // 2
		{ 0.55f, 0.58f, 0.62f, 1.0f }, // 3
		{ 0.32f, 0.72f, 0.28f, 1.0f }, // 4: GRASS
		{ 0.52f, 0.36f, 0.22f, 1.0f }, // 5: DIRT
		{ 0.86f, 0.78f, 0.52f, 1.0f }, // 6: SAND
		{ 0.92f, 0.95f, 0.98f, 1.0f }, // 7: SNOW
		{ 0.44f, 0.28f, 0.16f, 1.0f }, // 8: LOG
		{ 0.18f, 0.54f, 0.22f, 1.0f }, // 9: LEAVES
		{ 0.20f, 0.52f, 0.86f, 1.0f }, // 10: WATER
		{ 0.56f, 0.58f, 0.62f, 1.0f }, // 11: STONE
	};
	return kPalette[( blockType < 12 ) ? blockType : 11];
}

inline float* baseplateColor()
{
	static float c[4] = { 0.30f, 0.30f, 0.32f, 1.0f };
	return c;
}

} // namespace pbISMProfile

template < int kSize, bool kBlast >
class pbISMProfileVoxel : public pbBenchmark
{
public:
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		if ( bResetView )
		{
			const float dist = static_cast< float >( kSize ) * 1.45f;
			const float h = static_cast< float >( kSize ) * 0.95f;
			fwSetViewLocation( dist, h, 35.0f, 0.0f, 4.0f );
		}
		return new pbISMProfileVoxel< kSize, kBlast >( pWorld );
	}

	virtual const char* getName( void ) const
	{
		if ( kSize == 24 && !kBlast )  return "ISMProfile Size 24 Voxel Drop (629 Boxes)";
		if ( kSize == 24 && kBlast )   return "ISMProfile Size 24 Voxel Blast (629 Boxes, t=1.5s)";
		if ( kSize == 64 && !kBlast )  return "ISMProfile Size 64 Voxel Drop (4,149 Boxes)";
		if ( kSize == 64 && kBlast )   return "ISMProfile Size 64 Voxel Blast (4,149 Boxes, t=1.5s)";
		if ( kSize == 144 && !kBlast ) return "ISMProfile Size 144 Voxel Drop (21,319 Boxes)";
		if ( kSize == 144 && kBlast )  return "ISMProfile Size 144 Voxel Blast (21,319 Boxes, t=1.5s)";
		return "ISMProfile Voxel Stress";
	}

	virtual int getFrameCount( void ) const
	{
		return 480;
	}

	virtual void step( float dt )
	{
		mElapsed += dt;
		if ( kBlast && !mExploded && mElapsed >= 1.5f )
		{
			mExploded = true;
			const float sz = static_cast< float >( kSize );
			const pbVector center( 0.0f, -1.5f - sz * 0.10f, 0.0f );
			const float radius = sz * 0.35f;
			const float radiusSq = radius * radius;
			const float velChange = 25.0f;

			for ( pbBody* body : mDynamicBodies )
			{
				pbVector pos;
				body->getPosition( pos );
				const pbVector off = pos - center;
				const float distSq = pbVecDot( off, off );
				if ( distSq >= radiusSq ) continue;
				const float dist = std::sqrt( distSq );
				const pbVector dir = ( dist > 0.0001f ) ? ( off * ( 1.0f / dist ) ) : pbVector( 0.0f, 1.0f, 0.0f );
				const pbVector dv = dir * ( velChange * ( 1.0f - dist / radius ) );
				pbVector curV;
				body->getLinearVelocity( curV );
				body->setLinearVelocity( curV + dv );
			}
		}
		pbBenchmark::step( dt );
	}

	virtual unsigned int onUserExplosion( float cx, float cy, float cz, float radius, float strength, float upward )
	{
		const pbVector center( cx, cy, cz );
		const float rSq = radius * radius;
		unsigned int affected = 0u;
		for ( pbBody* body : mDynamicBodies )
		{
			pbVector pos;
			body->getPosition( pos );
			const pbVector off = pos - center;
			const float dSq = pbVecDot( off, off );
			if ( dSq >= rSq ) continue;
			const float dist = std::sqrt( dSq );
			const float falloff = 1.0f - dist / radius;
			const pbVector dir = ( dist > 0.001f ) ? ( off * ( 1.0f / dist ) ) : pbVector( 0.0f, 1.0f, 0.0f );
			pbVector curV;
			body->getLinearVelocity( curV );
			body->setLinearVelocity( curV + dir * ( strength * falloff ) + pbVector( 0.0f, upward * falloff, 0.0f ) );
			++affected;
		}
		return affected;
	}

	virtual ~pbISMProfileVoxel( void )
	{
		// Clear base mBodies before ~pbBenchmark() runs so shared mBlockShapes are not double-deleted.
		mBodies.clear();
		for ( pbBody* b : mDynamicBodies )
		{
			mpWorld->destroyBody( b );
		}
		mDynamicBodies.clear();
		if ( mpBaseplateBody )
		{
			mpWorld->destroyBody( mpBaseplateBody );
			mpBaseplateBody = nullptr;
		}
		for ( int i = 0; i < 12; ++i )
		{
			delete mBlockShapes[i];
			mBlockShapes[i] = nullptr;
		}
		delete mpBaseplateShape;
		mpBaseplateShape = nullptr;
	}

private:
	explicit pbISMProfileVoxel( pbWorld* pWorld )
		: pbBenchmark( pWorld )
		, mpBaseplateShape( nullptr )
		, mpBaseplateBody( nullptr )
		, mElapsed( 0.0f )
		, mExploded( false )
	{
		for ( int i = 0; i < 12; ++i ) mBlockShapes[i] = nullptr;

		// Match ISMProfile gravity & baseplate geometry (centered around origin)
		const float halfPlate = ( static_cast< float >( kSize ) + 180.0f ) * 0.5f;
		mpBaseplateShape = new pbBoxShape;
		mpBaseplateShape->setExtent( pbVector( halfPlate, 0.5f, halfPlate ) );
		mpBaseplateShape->setFriction( 0.7f );
		mpBaseplateShape->setRestitution( 0.0f );
		mpBaseplateShape->setUserData( pbISMProfile::baseplateColor() );

		pbBodyDesc plateDesc;
		plateDesc.mpShape = mpBaseplateShape;
		plateDesc.mMass = 0.0f;
		plateDesc.mPosition = pbVector( 0.0f, -2.5f, 0.0f );
		plateDesc.mOrientation = pbMatrix::kIdentity;
		mpBaseplateBody = mpWorld->createBody( plateDesc );
		mBodies.push_back( mpBaseplateBody );

		for ( int i = 0; i < 12; ++i )
		{
			pbBoxShape* s = new pbBoxShape;
			s->setExtent( pbVector( 0.5f, 0.5f, 0.5f ) );
			s->setFriction( 0.7f );
			s->setRestitution( 0.0f );
			s->setUserData( pbISMProfile::blockColor( static_cast< uint8_t >( i ) ) );
			mBlockShapes[i] = s;
		}

		const std::vector< pbISMProfile::BlockCell > blocks = pbISMProfile::generateLayout( 1337, kSize );
		const float c = static_cast< float >( kSize - 1 ) * 0.5f;
		const float zOffset = 5.0f;

		mDynamicBodies.reserve( blocks.size() );
		mBodies.reserve( blocks.size() + 1 );
		pbBodyDesc desc;
		desc.mMass = 1.0f;
		desc.mOrientation = pbMatrix::kIdentity;
		desc.mQuality = PB_NORMAL_QUALITY;
		for ( const auto& bc : blocks )
		{
			const uint8_t t = ( bc.type < 12 ) ? bc.type : 11;
			desc.mpShape = mBlockShapes[t];
			// Exact _ue_to_godot(x, y, z + 5.0) centered by (-c, 0, +c)
			desc.mPosition = pbVector(
				static_cast< float >( bc.y ) - c,
				static_cast< float >( bc.z ) + zOffset,
				-( static_cast< float >( bc.x ) - c ) );
			pbBody* body = mpWorld->createBody( desc );
			mDynamicBodies.push_back( body );
			mBodies.push_back( body );
		}
	}

	pbBoxShape* mBlockShapes[12];
	pbBoxShape* mpBaseplateShape;
	pbBody* mpBaseplateBody;
	std::vector< pbBody* > mDynamicBodies;
	float mElapsed;
	bool mExploded;
};

#endif // _PB_ISM_PROFILE_VOXEL_H_
