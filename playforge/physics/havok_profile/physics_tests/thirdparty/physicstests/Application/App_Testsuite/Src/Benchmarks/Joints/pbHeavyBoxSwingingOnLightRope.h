#ifndef _PB_HEAVY_BOX_SWINGING_ON_LIGHT_ROPE_
#define _PB_HEAVY_BOX_SWINGING_ON_LIGHT_ROPE_


#include <Benchmarks/pbBenchmark.h>


class pbHeavyBoxSwingingOnLightRope : public pbBenchmark
{
public:
	pbHeavyBoxSwingingOnLightRope( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 20.0f, 0.5f, 20.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );


		// Create chain
		pbBody* pParentBody = NULL;

		static const int kBodyCount = 4;
		for ( int i = 0; i < kBodyCount; ++i )
		{
			pbSphereShape* pSphereShape = new pbSphereShape;
			pSphereShape->setRadius( 0.5f );
			pSphereShape->setUserData( const_cast< float* >( i < ( kBodyCount - 1 ) ? pWorld->getWorldColor() : FW_COLOR_RED ) );

			pbBodyDesc bodyDesc;
			if ( i == 0 )
			{
				bodyDesc.mMass = 0.0f;
			}
			else if ( i == ( kBodyCount - 1 ) )
			{
				bodyDesc.mMass = 500.0f;
			}
			else
			{
				bodyDesc.mMass = 1.0f;
				bodyDesc.mInertiaScale = 200.0f;
			}

			bodyDesc.mPosition = pbVector( 2.0f*i, 15.0f,0.0f );
			bodyDesc.mpShape = pSphereShape;

			pbBody* pSphereBody = mpWorld->createBody( bodyDesc );
			assert( pSphereBody != NULL );

			mBodies.push_back( pSphereBody );

			if ( i > 0 )
			{
				pbSphericalJointDesc jointDesc;
				jointDesc.mpBody1 = pParentBody;
				jointDesc.mpBody2 = pSphereBody;
				jointDesc.mAnchor = pbVector(  -2.0f + 2.0f *i, 15.0f,0.0f );
		
				mpWorld->addSphericalJoint( jointDesc );
			}

			pParentBody = pSphereBody;
		}


		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 30.0f, 0.0f, 30.0f, 0.0f, 5.0f );
		
	}


	const char* getName( void ) const
	{
		return "A heavy box swinging by sperichal constraints";
	}


	int getFrameCount( void ) const
	{
		return 300;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbHeavyBoxSwingingOnLightRope( pWorld, bResetView );
	}



};


#endif