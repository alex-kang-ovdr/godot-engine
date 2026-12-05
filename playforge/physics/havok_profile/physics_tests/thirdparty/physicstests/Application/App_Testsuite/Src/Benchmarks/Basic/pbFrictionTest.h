#ifndef _PB_FRTCTION_TEST_
#define _PB_FRICTION_TEST_


#include <Benchmarks/pbBenchmark.h>
#include <fw.h>


class pbFrictionTest: public pbBenchmark
{
public:
	pbFrictionTest( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 40.0f, 0.5f, 40.0f );
		pGroundShape->setFriction( 1.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		static const int count = 24;
		for ( int k = 0; k < count; ++k )
		{
			float friction = 0.4f * 0.4f;

			float angle = ( 2.0f * PB_PI / count ) * k;
			
			pbBoxShape* pBoxShape = new pbBoxShape;
			pBoxShape->setExtent( 0.5f, 0.5f, 0.5f );
			pBoxShape->setFriction( friction );
			pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

			pbBodyDesc bodyDesc;
			bodyDesc.mMass = 1.0f;
			bodyDesc.mPosition = pbVector( 5.0f * cosf( angle ), 1.0, 5.0f * sinf( angle ) );
			//bodyDesc.mOrientation = pbMatRotationY( -angle );
			bodyDesc.mLinearVelocity = pbVector( 10.0f * cosf( angle ), 0.0, 10.0f * sinf( angle ) ); 
			bodyDesc.mpShape = pBoxShape;

			pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
			assert( pBoxBody != NULL );

			mBodies.push_back( pBoxBody );
		} 		


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 55.0f, 0.0f, 60.0f );
	}


	const char* getName( void ) const
	{
		return "Friction test";
	}


	int getFrameCount( void ) const
	{
		return 250;
	}



	void draw (float dt) const
	{
		float m[16];
		fwMatrixIdentity(m);
		m[13] =1.2f;
		pbVector pos;
		mBodies[1]->getPosition(pos);
		float test = pos.x;
		fwDrawCircle(m,FW_COLOR_YELLOW,pos.x);
		pbBenchmark::draw(dt);
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbFrictionTest( pWorld, bResetView );
	}
	
};


#endif