#ifndef _PB_REVOLUTE_JOINT_CHAINS
#define _PB_REVOLUTE_JOINT_CHAINS


#include <Benchmarks/pbBenchmark.h>

class pbRevoluteJointChains: public pbBenchmark
{
public:
	pbRevoluteJointChains( pbWorld* pWorld, int count, int size, bool bResetView )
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

		pbVector rowStart( -count * size * 1.0f, size * 2.0f + 5.0f, -1.0f * count);


		for ( int i = 0; i < count; ++i )
		{
			for ( int j = 0; j < count; ++j )
			{
				pbBody * pParentBody = pGroundBody;
				pbVector position = rowStart;
			
				for ( int k = 0; k < size; ++k )
				{
					pbBoxShape* pBoxShape = new pbBoxShape;
					pBoxShape->setExtent( 0.4f, 0.05f, 0.2f );
					pBoxShape->setUserData( const_cast< float* >(  pWorld->getWorldColor() ) );

					pbBodyDesc bodyDesc;
					bodyDesc.mMass = 1.0f;
					bodyDesc.mPosition = position - pbVector( -0.5f - k, 0.0f, 0.0f );
					bodyDesc.mpShape = pBoxShape;

					pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
					assert( pBoxBody != NULL );

					mBodies.push_back( pBoxBody );

					pbRevoluteJointDesc jointDesc;
					jointDesc.mpBody1 = pParentBody;
					jointDesc.mpBody2 = pBoxBody;
					jointDesc.mAnchor = position - pbVector( -1.0f * k, 0.0f, 0.0f );
					jointDesc.mAxis = pbVector::kAxisZ;

					mpWorld->addRevoluteJoint( jointDesc );
					pParentBody = pBoxBody;

				}

				rowStart.x += size+2.0f;
			}
			rowStart.x = -1.0f * count * size;
			rowStart.z += 2.0f;
		}

		// Save dimensions for debug string

		sprintf_s( mName, "%i revolute joint chains of length %i",(int) pow( float(count),2.0f), size);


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
		return new pbRevoluteJointChains( pWorld, count, size, bResetView );
	}

	char mName[ 256 ];

};


#endif