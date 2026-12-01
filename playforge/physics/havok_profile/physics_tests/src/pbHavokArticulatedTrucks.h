#ifndef _PB_HAVOK_ARTICULATED_TRUCKS_H_
#define _PB_HAVOK_ARTICULATED_TRUCKS_H_

#include "pbHavokDemoCommon.h"

// Ported from Havok 2025 SDK NpVehicleStyles (BigRig + Trailer) & NpVehicleBehaviorDemo
// Articulated multi-wheel joint & hitch stability benchmark:
// - 16 articulated 10-wheel tractor-trailers (6-wheel tractor + hitch SphericalJoint + 4-wheel trailer)
// - Total: 192 dynamic bodies + 176 joints (96 motorized drive axles, 64 free trailer axles, 16 hitches)
// - Proving-ground track with sequential speed bumps, asymmetric torsion moguls, and ramps
class pbHavokArticulatedTrucks : public pbBenchmark
{
public:
	pbHavokArticulatedTrucks( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	{
		assert( pWorld != NULL );
		using namespace pbHavokDemo;

		// Proving-ground road slab (140m wide x 180m long)
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, -0.5f, 0.0f ), pbVector( 75.0f, 0.5f, 95.0f ), pbMatrix::kIdentity, 1.0f, 0.05f, colorRoad() );

		// End retaining walls so trucks cannot leave the proving ground
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 3.0f,  92.0f ), pbVector( 75.0f, 3.5f, 1.0f ), pbMatrix::kIdentity, 0.4f, 0.2f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 3.0f, -92.0f ), pbVector( 75.0f, 3.5f, 1.0f ), pbMatrix::kIdentity, 0.4f, 0.2f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( -74.0f, 3.0f, 0.0f ), pbVector( 1.0f, 3.5f, 92.0f ), pbMatrix::kIdentity, 0.4f, 0.2f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  74.0f, 3.0f, 0.0f ), pbVector( 1.0f, 3.5f, 92.0f ), pbMatrix::kIdentity, 0.4f, 0.2f, colorWall() );

		// Sequential proving-ground speed bumps & asymmetric torsion moguls on BOTH +Z and -Z courses
		for ( int side = -1; side <= 1; side += 2 )
		{
			const float zSign = static_cast< float >( side );
			// 5 full-width rounded-profile speed bumps
			for ( int b = 0; b < 5; ++b )
			{
				const float zb = zSign * ( 18.0f + b * 9.0f );
				const float h = 0.14f + 0.03f * static_cast< float >( b % 3 );
				addStaticBox( mpWorld, mBodies, pbVector( 0.0f, h * 0.4f, zb ), pbVector( 68.0f, h * 0.5f, 0.65f ), pbMatrix::kIdentity, 0.9f, 0.05f, colorStair() );
			}

			// Asymmetric left/right torsion moguls every lane to twist tractor & trailer roll
			for ( int lane = 0; lane < 8; ++lane )
			{
				const float lx = ( lane - 3.5f ) * 14.0f;
				for ( int m = 0; m < 4; ++m )
				{
					const float zm = zSign * ( 22.5f + m * 9.0f );
					const float sideOff = ( ( m & 1 ) == 0 ) ? -1.45f : 1.45f;
					addStaticBox( mpWorld, mBodies, pbVector( lx + sideOff, 0.13f, zm ), pbVector( 1.4f, 0.14f, 1.05f ), pbMatrix::kIdentity, 0.9f, 0.05f, colorRamp() );
				}
			}

			// Gentle bridge ramp near outer section
			const float zr = zSign * 68.0f;
			addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 0.55f, zr - zSign * 4.5f ), pbVector( 68.0f, 0.22f, 4.8f ), pbMatRotationX( -zSign * 0.18f ), 0.95f, 0.05f, colorFloorMid() );
			addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 0.95f, zr ),                pbVector( 68.0f, 0.22f, 2.2f ), pbMatrix::kIdentity, 0.95f, 0.05f, colorFloorMid() );
			addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 0.55f, zr + zSign * 4.5f ), pbVector( 68.0f, 0.22f, 4.8f ), pbMatRotationX(  zSign * 0.18f ), 0.95f, 0.05f, colorFloorMid() );
		}

		// Spawn 16 articulated 10-wheel trucks (2 rows x 8 lanes, driving outward across bumps & moguls)
		for ( int row = 0; row < 2; ++row )
		{
			for ( int lane = 0; lane < 8; ++lane )
			{
				const int idx = row * 8 + lane;
				const float tx = ( lane - 3.5f ) * 14.0f;
				const float dir = ( row == 0 ) ? -1.0f : 1.0f;
				const float tz = dir * 10.5f;
				createArticulatedTruck( pbVector( tx, 0.0f, tz ), dir, idx );
			}
		}

		if ( bResetView )
			fwSetViewLocation( 72.0f, 32.0f, 32.0f, 0.0f, 2.0f );
	}

	void step( float dt ) override
	{
		using namespace pbHavokDemo;
		// Drive 6 tractor wheels at brisk 2x speed (40 rad/s -> ~19 m/s) identically across all 4 engines
		for ( size_t i = 0; i < mDriveWheels.size(); ++i )
		{
			pbBody* pW = mDriveWheels[i].body;
			pbMatrix R;
			pbVector w;
			pW->getOrientation( R );
			pW->getAngularVelocity( w );
			// Wheel cylinder rotated +90 deg around Z maps local +Y to world -X
			const pbVector axle = R.c2;
			const float curSpin = pbVecDot( w, axle );
			const float targetSpin = mDriveWheels[i].targetOmega;
			const float deltaSpin = clampf( ( targetSpin - curSpin ) * clampf( 18.0f * dt, 0.0f, 1.0f ), -10.0f, 10.0f );
			w += axle * deltaSpin;
			pW->setAngularVelocity( w );
		}

		// Tractor engine torque traction assist so 4,000kg tractor+trailer charges briskly over bumps & ramps
		const float kTargetCruiseSpeed = 16.5f;
		for ( size_t i = 0; i < mTractors.size(); ++i )
		{
			pbBody* pTr = mTractors[i].body;
			pbVector pos, vel;
			pbMatrix R;
			pTr->getPosition( pos );
			pTr->getOrientation( R );
			pTr->getLinearVelocity( vel );
			if ( pos.y < 3.0f && R.c2.y > 0.5f )
			{
				pbVector fwd = R.c3 * mTractors[i].dirZ;
				fwd.y = 0.0f;
				const float flen = pbVecLength( fwd );
				if ( flen > 0.1f )
				{
					fwd = fwd * ( 1.0f / flen );
					const float curSpeed = pbVecDot( vel, fwd );
					if ( curSpeed < kTargetCruiseSpeed )
					{
						const float boost = clampf( ( kTargetCruiseSpeed - curSpeed ) * 2.4f, 0.0f, 14.0f ) * dt;
						vel += fwd * boost;
						pTr->setLinearVelocity( vel );
					}
				}
			}
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "Havok Articulated 10-Wheel Trucks (16 Tractor-Trailers)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHavokArticulatedTrucks( pWorld, bResetView );
	}

private:
	pbBody* createWheel( const pbVector& pos, float mass, float radius, float width )
	{
		using namespace pbHavokDemo;
		pbPolytopeShape* pWheelShape = new pbPolytopeShape;
		pWheelShape->setCylinder( radius, width, 12 );
		pWheelShape->setFriction( 1.15f );
		pWheelShape->setRestitution( 0.05f );
		pWheelShape->setUserData( colorWheel() );

		pbBodyDesc wd;
		wd.mMass = mass;
		wd.mPosition = pos;
		// Rotate Y-aligned cylinder 90 deg around Z so axle aligns with world X
		wd.mOrientation = pbMatRotationZ( PB_PI * 0.5f );
		wd.mLinearDamping = 0.02f;
		wd.mAngularDamping = 0.04f;
		wd.mpShape = pWheelShape;

		pbBody* pWheel = mpWorld->createBody( wd );
		assert( pWheel != NULL );
		mBodies.push_back( pWheel );
		return pWheel;
	}

	void attachWheelJoint( pbBody* pChassis, pbBody* pWheel, const pbVector& anchor, float dampTorque )
	{
		pbRevoluteJointDesc jd;
		jd.mpBody1 = pChassis;
		jd.mpBody2 = pWheel;
		jd.mAnchor = anchor;
		jd.mAxis = pbVector::kAxisX;
		jd.mEnableLimit = false;
		jd.mEnableMotor = ( dampTorque > 0.0f );
		jd.mTargetVelocity = 0.0f;
		jd.mMaxForce = dampTorque;
		mpWorld->addRevoluteJoint( jd );
	}

	void createArticulatedTruck( const pbVector& origin, float dirZ, int idx )
	{
		using namespace pbHavokDemo;
		(void)idx;
		float* engineColor = const_cast< float* >( mpWorld->getWorldColor() );

		const float wheelR = 0.48f;
		const float wheelW = 0.34f;
		const float wheelMass = 55.0f;
		const float trackHalfX = 1.32f;

		// Tractor chassis compound (flatbed + forward cab)
		pbCompoundShape* pTractorShape = new pbCompoundShape;
		pTractorShape->setFriction( 0.45f );
		pTractorShape->setRestitution( 0.05f );
		pTractorShape->setUserData( engineColor );

		pbBoxShape* pBed = new pbBoxShape;
		pBed->setExtent( 0.96f, 0.28f, 2.55f );
		pBed->setFriction( 0.45f );
		pBed->setRestitution( 0.05f );
		pBed->setUserData( engineColor );
		pTractorShape->addShape( pBed, pbTransform( pbMatrix::kIdentity, pbVector( 0.0f, 0.0f, 0.0f ) ) );

		pbBoxShape* pCab = new pbBoxShape;
		pCab->setExtent( 0.98f, 0.72f, 1.05f );
		pCab->setFriction( 0.45f );
		pCab->setRestitution( 0.05f );
		pCab->setUserData( engineColor );
		pTractorShape->addShape( pCab, pbTransform( pbMatrix::kIdentity, pbVector( 0.0f, 0.90f, dirZ * 1.15f ) ) );

		const pbVector tractorPos = origin + pbVector( 0.0f, 0.92f, 0.0f );
		pbBodyDesc td;
		td.mMass = 2200.0f;
		td.mPosition = tractorPos;
		td.mLinearDamping = 0.03f;
		td.mAngularDamping = 0.25f;
		td.mpShape = pTractorShape;
		pbBody* pTractor = mpWorld->createBody( td );
		assert( pTractor != NULL );
		mBodies.push_back( pTractor );
		mTractors.push_back( { pTractor, dirZ } );

		// 6 tractor wheels (front axle + dual rear drive axles)
		// Note: wheel cylinder rotated +90 deg around Z maps local +Y to world -X;
		// right-hand roll forward along +Z requires omega along +X, i.e., -dirZ along axle (-X)
		const float tractorAxleZ[3] = { dirZ * 1.75f, -dirZ * 0.75f, -dirZ * 1.85f };
		const float driveOmega = -dirZ * 40.0f;
		for ( int a = 0; a < 3; ++a )
		{
			for ( int s = -1; s <= 1; s += 2 )
			{
				const pbVector wPos = origin + pbVector( s * trackHalfX, wheelR + 0.04f, tractorAxleZ[a] );
				pbBody* pW = createWheel( wPos, wheelMass, wheelR, wheelW );
				attachWheelJoint( pTractor, pW, wPos, 0.0f );
				mDriveWheels.push_back( { pW, driveOmega } );
			}
		}

		// Articulated trailer behind tractor
		const pbVector hitchPos = origin + pbVector( 0.0f, 1.05f, -dirZ * 2.75f );
		const pbVector trailerPos = origin + pbVector( 0.0f, 1.48f, -dirZ * 6.45f );

		pbBoxShape* pTrailerShape = new pbBoxShape;
		pTrailerShape->setExtent( 1.02f, 0.82f, 3.35f );
		pTrailerShape->setFriction( 0.45f );
		pTrailerShape->setRestitution( 0.05f );
		pTrailerShape->setUserData( engineColor );

		pbBodyDesc trd;
		trd.mMass = 1800.0f;
		trd.mPosition = trailerPos;
		trd.mLinearDamping = 0.03f;
		trd.mAngularDamping = 0.22f;
		trd.mpShape = pTrailerShape;
		pbBody* pTrailer = mpWorld->createBody( trd );
		assert( pTrailer != NULL );
		mBodies.push_back( pTrailer );

		// Fifth-wheel spherical hitch joint connecting tractor & trailer
		pbSphericalJointDesc hitch;
		hitch.mpBody1 = pTractor;
		hitch.mpBody2 = pTrailer;
		hitch.mAnchor = hitchPos;
		mpWorld->addSphericalJoint( hitch );

		// 4 rear trailer wheels (free-rolling revolute joints with mild bearing damping)
		const float trailerAxleZ[2] = { -dirZ * 7.65f, -dirZ * 8.80f };
		for ( int a = 0; a < 2; ++a )
		{
			for ( int s = -1; s <= 1; s += 2 )
			{
				const pbVector wPos = origin + pbVector( s * trackHalfX, wheelR + 0.04f, trailerAxleZ[a] );
				pbBody* pW = createWheel( wPos, wheelMass, wheelR, wheelW );
				attachWheelJoint( pTrailer, pW, wPos, 15.0f );
			}
		}
	}

	struct DriveWheel
	{
		pbBody* body;
		float targetOmega;
	};
	struct TractorDrive
	{
		pbBody* body;
		float dirZ;
	};
	std::vector< DriveWheel > mDriveWheels;
	std::vector< TractorDrive > mTractors;
};

#endif
