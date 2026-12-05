#ifndef _PB_SPHERICAL_JOINT_CHAINS_
#define _PB_SPHERICAL_JOINT_CHAINS_


#include <Benchmarks/pbBenchmark.h>

class pbSphericalJointChains : public pbBenchmark
{
public:
	pbSphericalJointChains( pbWorld* pWorld, int count, int size, bool bResetView )
	: pbBenchmark( pWorld ) 
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 250.0f, 0.5f, 250.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;

		pbBody* pGroundBody = mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );


		mBodies.push_back( pGroundBody );


		// create chains

		pbVector rowStart( -count * (size + 2.0f ),
			size * 2.0f + 5.0f,
			-count*(size+2.0f));
		for ( int i = 0; i < count; ++i )
		{
			for ( int j = 0; j < count; ++j )
			{
				pbVector position = rowStart;
				pbBody * pParentBody=NULL;
				for ( int k = 0; k < size; ++k )
				{
					pbSphereShape* pSphereShape = new pbSphereShape;
					pSphereShape->setRadius( 0.5f );
					pSphereShape->setUserData( const_cast< float* > (pWorld->getWorldColor()));

					pbBodyDesc bodyDesc;
					if ( k == 0 )
					{
						bodyDesc.mMass = 0.0f;
					}
					else
					{
						bodyDesc.mMass = 1.0f;
						bodyDesc.mInertiaScale = 200.0f;
					}

					if (k == size -1)
						bodyDesc.mLinearVelocity = pbVector(0.0f,0.0f,10.0f);
					bodyDesc.mPosition = position - pbVector( 2.0f*k, 0.0f,0.0f );
					bodyDesc.mpShape = pSphereShape;

					pbBody* pSphereBody = mpWorld->createBody( bodyDesc );
					assert( pSphereBody != NULL );

					mBodies.push_back( pSphereBody );

					if ( k > 0 )
					{
						pbSphericalJointDesc jointDesc;
						jointDesc.mpBody1 = pParentBody;
						jointDesc.mpBody2 = pSphereBody;
						jointDesc.mAnchor = position - pbVector(  -2.0f + 2.0f *k, 0.0f,0.0f );

						mpWorld->addSphericalJoint( jointDesc );
					}

					pParentBody = pSphereBody;
				}

				rowStart.x += (size+2)*2.0f;
			}
			rowStart.x = -count * (size + 2.0f );
			rowStart.z += (size+2.0f)*2.0f;
		}

		// Save dimensions for debug string

		sprintf_s( mName, "%i spherical joint chains of length %i",(int) pow(float(count),2.0f), size);


		if ( bResetView )
			fwSetViewLocation( 90.0f, 90.0f, 20.0f );

	}


	const char* getName( void ) const
	{

		return mName;
	}


	int getFrameCount( void ) const
	{
		return 400;
	}


	template< int count, int size >
	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbSphericalJointChains( pWorld, count, size, bResetView );
	}

	char mName[ 256 ];

};


#endif