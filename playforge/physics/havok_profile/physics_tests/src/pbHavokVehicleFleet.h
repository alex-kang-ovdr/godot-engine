#ifndef _PB_HAVOK_VEHICLE_FLEET_H_
#define _PB_HAVOK_VEHICLE_FLEET_H_

#include "pbHavokDemoCommon.h"

// Ported from Havok 2025 SDK NpVehicleDemo + NpVehicleSetup
// Large-scale raycast-suspension vehicle fleet benchmark:
// - 64 autonomous 4-wheel raycast-suspension compound vehicles (256 world castRays/step)
// - 3,200-triangle undulating off-road pbMeshShape terrain with banked perimeter rim
// - 4 central jump ramps + 64 dynamic obstacle crates scattered along the track
class pbHavokVehicleFleet : public pbBenchmark
{
public:
	pbHavokVehicleFleet( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld )
	, mTime( 0.0f )
	{
		assert( pWorld != NULL );
		using namespace pbHavokDemo;

		// Build 40x40 grid (3,200 triangles) undulating off-road terrain with banked bowl rim
		const int kGrid = 40;
		const float kSize = 128.0f;
		const float kHalf = 0.5f * kSize;
		const float kStep = kSize / static_cast< float >( kGrid );

		std::vector< pbVector > verts;
		verts.reserve( ( kGrid + 1 ) * ( kGrid + 1 ) );

		auto evalTerrainY = [&]( float x, float z ) -> float {
			const float r = sqrtf( x * x + z * z );
			const float undul =
				0.55f * sinf( x * 0.095f ) * cosf( z * 0.085f ) +
				0.30f * sinf( ( x + z ) * 0.14f );
			float rim = 0.0f;
			if ( r > 44.0f )
			{
				const float t = ( r - 44.0f ) / 20.0f;
				rim = 5.5f * t * t;
			}
			return undul + rim;
		};

		for ( int iz = 0; iz <= kGrid; ++iz )
		{
			const float z = kHalf - iz * kStep;
			for ( int ix = 0; ix <= kGrid; ++ix )
			{
				const float x = -kHalf + ix * kStep;
				verts.push_back( pbVector( x, evalTerrainY( x, z ), z ) );
			}
		}

		std::vector< unsigned int > indices;
		indices.reserve( 6 * kGrid * kGrid );
		for ( int iz = 0; iz < kGrid; ++iz )
		{
			for ( int ix = 0; ix < kGrid; ++ix )
			{
				const unsigned int v00 = static_cast< unsigned int >( iz * ( kGrid + 1 ) + ix );
				const unsigned int v10 = v00 + 1;
				const unsigned int v01 = v00 + ( kGrid + 1 );
				const unsigned int v11 = v01 + 1;
				// CCW from +Y -> +Y normal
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
		pTerrain->setFriction( 0.85f );
		pTerrain->setRestitution( 0.05f );
		pTerrain->setUserData( colorTerrain() );

		pbBodyDesc terrainDesc;
		terrainDesc.mMass = 0.0f;
		terrainDesc.mPosition = pbVector::kZero;
		terrainDesc.mpShape = pTerrain;
		pbBody* pTerrainBody = mpWorld->createBody( terrainDesc );
		assert( pTerrainBody != NULL );
		mBodies.push_back( pTerrainBody );

		// 4 perimeter safety retaining walls outside the banked rim
		const float wPos = 63.0f;
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 5.0f, -wPos ), pbVector( 64.0f, 6.0f, 1.0f ), pbMatrix::kIdentity, 0.3f, 0.2f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( 0.0f, 5.0f,  wPos ), pbVector( 64.0f, 6.0f, 1.0f ), pbMatrix::kIdentity, 0.3f, 0.2f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector( -wPos, 5.0f, 0.0f ), pbVector( 1.0f, 6.0f, 64.0f ), pbMatrix::kIdentity, 0.3f, 0.2f, colorWall() );
		addStaticBox( mpWorld, mBodies, pbVector(  wPos, 5.0f, 0.0f ), pbVector( 1.0f, 6.0f, 64.0f ), pbMatrix::kIdentity, 0.3f, 0.2f, colorWall() );

		// 4 jump ramps placed on the track rings
		addStaticBox( mpWorld, mBodies, pbVector(  22.0f, evalTerrainY(  22.0f,  0.0f ) + 0.55f,   0.0f ), pbVector( 4.0f, 0.35f, 3.8f ), pbMatRotationX(  0.22f ), 0.8f, 0.05f, colorRamp() );
		addStaticBox( mpWorld, mBodies, pbVector( -22.0f, evalTerrainY( -22.0f,  0.0f ) + 0.55f,   0.0f ), pbVector( 4.0f, 0.35f, 3.8f ), pbMatRotationX( -0.22f ), 0.8f, 0.05f, colorRamp() );
		addStaticBox( mpWorld, mBodies, pbVector(   0.0f, evalTerrainY(   0.0f, 22.0f ) + 0.55f,  22.0f ), pbVector( 3.8f, 0.35f, 4.0f ), pbMatRotationZ( -0.22f ), 0.8f, 0.05f, colorRamp() );
		addStaticBox( mpWorld, mBodies, pbVector(   0.0f, evalTerrainY(   0.0f,-22.0f ) + 0.55f, -22.0f ), pbVector( 3.8f, 0.35f, 4.0f ), pbMatRotationZ(  0.22f ), 0.8f, 0.05f, colorRamp() );

		// 64 dynamic obstacle crates scattered along the track
		Rng rng( 2025079u );
		for ( int i = 0; i < 64; ++i )
		{
			const float ang = ( static_cast< float >( i ) / 64.0f ) * 2.0f * PB_PI;
			const float rad = 14.0f + ( i % 4 ) * 7.5f + rng.range( -1.5f, 1.5f );
			const float cx = cosf( ang ) * rad;
			const float cz = sinf( ang ) * rad;
			const float cy = evalTerrainY( cx, cz ) + 0.65f;

			pbBoxShape* pCrate = new pbBoxShape;
			pCrate->setExtent( 0.45f, 0.45f, 0.45f );
			pCrate->setFriction( 0.55f );
			pCrate->setRestitution( 0.1f );
			pCrate->setUserData( colorCrate() );

			pbBodyDesc cd;
			cd.mMass = 18.0f;
			cd.mPosition = pbVector( cx, cy, cz );
			cd.mpShape = pCrate;
			pbBody* pCb = mpWorld->createBody( cd );
			assert( pCb != NULL );
			mBodies.push_back( pCb );
		}

		// Spawn 64 autonomous 4-wheel raycast-suspension vehicles in 3 concentric traffic rings
		const int kNumVehicles = 64;
		mVehicles.reserve( kNumVehicles );
		for ( int i = 0; i < kNumVehicles; ++i )
		{
			const int ring = i % 3;
			const float orbitR = 16.0f + ring * 10.5f;
			const float dirSign = ( ring == 1 ) ? -1.0f : 1.0f;
			const float theta = ( static_cast< float >( i ) / static_cast< float >( kNumVehicles ) ) * 2.0f * PB_PI;
			const float vx = cosf( theta ) * orbitR;
			const float vz = sinf( theta ) * orbitR;
			const float vy = evalTerrainY( vx, vz ) + 1.15f;

			// Tangent forward direction (+Z local axis of vehicle)
			const float tx = -sinf( theta ) * dirSign;
			const float tz =  cosf( theta ) * dirSign;
			const float yaw = atan2f( tx, tz );

			Vehicle v = {};
			v.chassis = createVehicleChassis( pbVector( vx, vy, vz ), pbMatRotationY( yaw ), const_cast< float* >( mpWorld->getWorldColor() ) );
			v.orbitRadius = orbitR;
			v.orbitDir = dirSign;
			v.targetSpeed = 13.0f + static_cast< float >( i % 5 ) * 1.6f;
			v.phase = rng.range( 0.0f, 2.0f * PB_PI );
			for ( int w = 0; w < 4; ++w ) v.prevComp[w] = 0.0f;
			mVehicles.push_back( v );
		}

		if ( bResetView )
			fwSetViewLocation( 82.0f, 35.0f, 34.0f, 0.0f, 2.0f );
	}

	void step( float dt ) override
	{
		using namespace pbHavokDemo;
		mTime += dt;

		// Havok NpVehicleSetup suspension parameters
		static const pbVector kWheelHardpoints[4] = {
			pbVector( -0.92f, -0.34f,  1.32f ), // FL
			pbVector(  0.92f, -0.34f,  1.32f ), // FR
			pbVector( -0.92f, -0.34f, -1.32f ), // RL
			pbVector(  0.92f, -0.34f, -1.32f )  // RR
		};

		const float kMass = 1100.0f;
		const float kInvMass = 1.0f / kMass;
		// Approximate diagonal inverse inertia of chassis box (2.0 x 0.7 x 4.0)
		const pbVector kInvInertiaLocal( 1.0f / 1600.0f, 1.0f / 1850.0f, 1.0f / 550.0f );
		const float kSuspLen = 0.42f;
		const float kWheelRad = 0.38f;
		const float kRayLen = kSuspLen + kWheelRad;
		const float kSpringK = 36000.0f;
		const float kDamperC = 4200.0f;

		for ( size_t i = 0; i < mVehicles.size(); ++i )
		{
			Vehicle& veh = mVehicles[i];
			pbBody* pBody = veh.chassis;

			pbVector pos, vel, angVel;
			pbMatrix R;
			pBody->getPosition( pos );
			pBody->getOrientation( R );
			pBody->getLinearVelocity( vel );
			pBody->getAngularVelocity( angVel );

			// Local axes in world space: X=right, Y=up, Z=forward
			const pbVector rightDir = R.c1;
			const pbVector upDir    = R.c2;
			const pbVector fwdDir   = R.c3;

			// Autonomous waypoint steering along concentric undulating ring
			const float curAngle = atan2f( pos.z, pos.x );
			const float lookAhead = 0.34f * veh.orbitDir;
			const float dynRadius = veh.orbitRadius + 3.2f * sinf( 0.45f * mTime + veh.phase );
			const pbVector targetPos( cosf( curAngle + lookAhead ) * dynRadius, pos.y, sinf( curAngle + lookAhead ) * dynRadius );
			pbVector toTarget = targetPos - pos;
			toTarget.y = 0.0f;
			const float distT = pbVecLength( toTarget );
			float steerAngle = 0.0f;
			if ( distT > 0.1f )
			{
				const pbVector dirT = toTarget * ( 1.0f / distT );
				const float sideDot = pbVecDot( dirT, rightDir );
				const float fwdDot = pbVecDot( dirT, fwdDir );
				steerAngle = clampf( atan2f( sideDot, ( fwdDot > -0.2f ? ( fwdDot + 0.3f ) : 0.1f ) ) * 0.9f, -0.55f, 0.55f );
			}

			pbVector totalForce( 0.0f, 0.0f, 0.0f );
			pbVector totalTorque( 0.0f, 0.0f, 0.0f );
			int groundedWheels = 0;

			for ( int w = 0; w < 4; ++w )
			{
				const pbVector relAttach = rotateVec( R, kWheelHardpoints[w] );
				const pbVector rayStart = pos + relAttach;
				const pbVector rayEnd = rayStart - upDir * kRayLen;

				pbWorldRayCastResult hit;
				mpWorld->castRay( hit, rayStart, rayEnd );

				if ( hit.mpBody != NULL && hit.mpBody != pBody && hit.mHitTime < 1.0f )
				{
					++groundedWheels;
					const float hitDist = hit.mHitTime * kRayLen;
					const float comp = clampf( kRayLen - hitDist, 0.0f, kSuspLen + 0.15f );
					const float compVel = ( comp - veh.prevComp[w] ) / dt;
					veh.prevComp[w] = comp;

					const float suspForceMag = clampf( kSpringK * comp + kDamperC * compVel, 0.0f, 22000.0f );
					const pbVector normal = ( pbVecDot( hit.mHitNormal, upDir ) > 0.25f ) ? hit.mHitNormal : upDir;
					const pbVector fSusp = normal * suspForceMag;

					// Velocity at wheel contact patch
					const pbVector rArm = hit.mHitPosition - pos;
					const pbVector ptVel = vel + pbVecCross( angVel, rArm );

					// Steered wheel forward & lateral axes (front wheels steer)
					pbVector wFwd = fwdDir;
					pbVector wRight = rightDir;
					if ( w < 2 )
					{
						const float cs = cosf( steerAngle );
						const float sn = sinf( steerAngle );
						wFwd = pbVecNormalize( fwdDir * cs + rightDir * sn );
						wRight = pbVecNormalize( rightDir * cs - fwdDir * sn );
					}

					// Tire lateral grip force (prevents ice-skating)
					const float latSpeed = pbVecDot( ptVel, wRight );
					const float maxLatForce = suspForceMag * 1.45f;
					const float fLatMag = clampf( -latSpeed * 2600.0f, -maxLatForce, maxLatForce );
					const pbVector fLat = wRight * fLatMag;

					// Engine drive / cruise speed controller on all 4 wheels (AWD)
					const float fwdSpeed = pbVecDot( ptVel, wFwd );
					const float speedErr = veh.targetSpeed - fwdSpeed;
					const float fDriveMag = clampf( speedErr * 1600.0f, -4500.0f, 6500.0f );
					const pbVector fDrive = wFwd * fDriveMag;

					const pbVector fWheel = fSusp + fLat + fDrive;
					totalForce += fWheel;
					totalTorque += pbVecCross( rArm, fWheel );
				}
				else
				{
					veh.prevComp[w] *= 0.85f;
				}
			}

			// Extra Havok-style downforce + anti-flip righting torque if tilted severely
			if ( groundedWheels > 0 )
			{
				totalForce.y -= kMass * 1.8f;
			}
			else if ( upDir.y < 0.25f )
			{
				// Self-righting recovery torque so flipped cars resume racing
				const pbVector rightAxis = pbVecCross( upDir, pbVector::kAxisY );
				totalTorque += rightAxis * 4500.0f;
			}

			// Integrate velocity impulse safely
			vel += totalForce * ( kInvMass * dt );
			const pbVector torqueLocal = rotateVecT( R, totalTorque );
			const pbVector dAngLocal(
				torqueLocal.x * kInvInertiaLocal.x * dt,
				torqueLocal.y * kInvInertiaLocal.y * dt,
				torqueLocal.z * kInvInertiaLocal.z * dt );
			angVel += rotateVec( R, dAngLocal );

			vel = clampVecLength( vel, 34.0f );
			angVel = clampVecLength( angVel, 5.5f );

			pBody->setLinearVelocity( vel );
			pBody->setAngularVelocity( angVel );
		}

		mpWorld->step( dt );
	}

	const char* getName( void ) const override
	{
		return "Havok Raycast Vehicle Fleet (64 Cars on 3200-Tri Mesh)";
	}

	int getFrameCount( void ) const override
	{
		return 600;
	}

	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHavokVehicleFleet( pWorld, bResetView );
	}

private:
	struct Vehicle
	{
		pbBody* chassis;
		float orbitRadius;
		float orbitDir;
		float targetSpeed;
		float phase;
		float prevComp[4];
	};

	pbBody* createVehicleChassis( const pbVector& pos, const pbMatrix& rot, float* color )
	{
		using namespace pbHavokDemo;
		pbCompoundShape* pComp = new pbCompoundShape;
		pComp->setFriction( 0.4f );
		pComp->setRestitution( 0.1f );
		pComp->setUserData( color );

		// Lower chassis tub (extends down to y = -0.32; suspension rays start at y = -0.34)
		pbBoxShape* pBase = new pbBoxShape;
		pBase->setExtent( 0.98f, 0.30f, 1.95f );
		pBase->setFriction( 0.4f );
		pBase->setRestitution( 0.1f );
		pBase->setUserData( color );
		pComp->addShape( pBase, pbTransform( pbMatrix::kIdentity, pbVector( 0.0f, -0.02f, 0.0f ) ) );

		// Upper cabin
		pbBoxShape* pCab = new pbBoxShape;
		pCab->setExtent( 0.80f, 0.28f, 0.92f );
		pCab->setFriction( 0.4f );
		pCab->setRestitution( 0.1f );
		pCab->setUserData( color );
		pComp->addShape( pCab, pbTransform( pbMatrix::kIdentity, pbVector( 0.0f, 0.52f, -0.18f ) ) );

		pbBodyDesc desc;
		desc.mMass = 1100.0f;
		desc.mPosition = pos;
		desc.mOrientation = rot;
		desc.mLinearDamping = 0.04f;
		desc.mAngularDamping = 0.35f;
		desc.mpShape = pComp;

		pbBody* pBody = mpWorld->createBody( desc );
		assert( pBody != NULL );
		mBodies.push_back( pBody );
		return pBody;
	}

	std::vector< Vehicle > mVehicles;
	float mTime;
};

#endif
