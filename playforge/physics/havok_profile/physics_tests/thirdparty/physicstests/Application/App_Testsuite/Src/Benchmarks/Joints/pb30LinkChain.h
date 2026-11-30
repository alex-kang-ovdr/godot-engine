#ifndef _PB_30_LINK_CHAIN_
#define _PB_30_LINK_CHAIN_


#include <Benchmarks/pbBenchmark.h>


class pb30LinkChain: public pbBenchmark
{
public:
	pb30LinkChain( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	, mFrameCount(0)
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
		pbBody* pParentBody = pGroundBody;

		static const int kBodyCount = 30;
		for ( int i = 0; i < kBodyCount; ++i )
		{
			pbBoxShape* pBoxShape = new pbBoxShape;
			pBoxShape->setExtent( 0.4f, 0.05f, 0.2f );
			pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

			pbBodyDesc bodyDesc;
			bodyDesc.mMass = 1.0f;
			bodyDesc.mPosition = pbVector( -0.5f - i, 40.0f, 0.0f );
			bodyDesc.mpShape = pBoxShape;

			pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
			assert( pBoxBody != NULL );

			mBodies.push_back( pBoxBody );

			pbRevoluteJointDesc jointDesc;
			jointDesc.mpBody1 = pParentBody;
			jointDesc.mpBody2 = pBoxBody;
			jointDesc.mAnchor = pbVector( -1.0f * i, 40.0f, 0.0f );
			jointDesc.mAxis = pbVector::kAxisZ;

			mpWorld->addRevoluteJoint( jointDesc );
			pParentBody = pBoxBody;
		}
		

		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 50.0f, 0.0f, 30.0f, 0.0f, 25.0f );
		
	}


	const char* getName( void ) const
	{
		return "A 30 links chain" ;
	}
	
	void step (float dt) 
	{
		mFrameCount++;
		if(mFrameCount > 600)
		{
			pbVector gravity;
			mpWorld->getGravity(gravity);
			mpWorld->setGravity(gravity - pbVector(0.0f,0.05f,0.0f));
		}
		pbBenchmark::step(dt);
	}

	int getFrameCount( void ) const
	{
		return 600;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pb30LinkChain( pWorld, bResetView );
	}
private:
	int mFrameCount;


};


#endif