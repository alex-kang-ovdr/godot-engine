#ifndef _PB_30_LINK_BRIDGE_
#define _PB_30_LINK_BRIDGE_


#include <Benchmarks/pbBenchmark.h>


class pb30LinkBridge : public pbBenchmark
{
public:
	pb30LinkBridge( pbWorld* pWorld, bool bResetView )
	: pbBenchmark( pWorld ) 
	, mCurFrame(0)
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

		static const int kBodyCount = 30;
		for ( int i = 0; i < kBodyCount; ++i )
		{
			pbBoxShape* pBoxShape = new pbBoxShape;
			pBoxShape->setExtent( 0.4f, 0.05f, 0.4f );
			pBoxShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

			pbBodyDesc bodyDesc;
			bodyDesc.mMass = ( i == 0 || i == kBodyCount - 1 ) ? 0.0f : 10.0f;
			bodyDesc.mPosition = pbVector( -0.5f - i + 15.0f, 20.0f, 0.0f );
			bodyDesc.mpShape = pBoxShape;

			pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
			assert( pBoxBody != NULL );

			mBodies.push_back( pBoxBody );

			if ( i > 0 )
			{
				pbRevoluteJointDesc jointDesc;
				jointDesc.mpBody1 = pParentBody;
				jointDesc.mpBody2 = pBoxBody;
				jointDesc.mAnchor = pbVector( -1.0f * i + 15.0f, 20.0f, 0.0f );
				jointDesc.mAxis = pbVector::kAxisZ;

				mpWorld->addRevoluteJoint( jointDesc );
			}

			pParentBody = pBoxBody;
		}


		for ( int i = 0; i < 10; ++i )
		{
			// Create falling box
			pbBoxShape* pBoxShape = new pbBoxShape;
			pBoxShape->setExtent( 0.6f, 0.2f, 0.3f );
			pBoxShape->setUserData( const_cast< float* >( FW_COLOR_RED ) );

			pbBodyDesc bodyDesc;
			bodyDesc.mMass = 10.0f;
			bodyDesc.mPosition = pbVector( -9.0f + 2.0f * i, 25.0f, 0.0f );
			bodyDesc.mpShape = pBoxShape;

			pbBody* pBoxBody = mpWorld->createBody( bodyDesc );
			assert( pBoxBody != NULL );

			mBodies.push_back( pBoxBody );
		}


		//reference object 
		pbBoxShape * pReferenceShape = new pbBoxShape;
		pReferenceShape->setExtent(20.0f,0.2f,0.2f);
		pReferenceShape->setUserData(const_cast<float*>(FW_COLOR_GRAY));

		pbBodyDesc referenceDesc;
		referenceDesc.mMass = 0.0f;
		referenceDesc.mPosition = pbVector(0.0f,15.0f,-5.0f);
		referenceDesc.mpShape = pReferenceShape;

		pbBody * pReferenceBody = mpWorld->createBody(referenceDesc);
		assert(pReferenceBody!=NULL);

		mBodies.push_back(pReferenceBody);



		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 40.0f, 0.0f, 30.0f, 0.0f, 15.0f );
		
	}


	const char* getName( void ) const
	{
		return "A 30 links suspension bridge";
	}

	void step (float dt)
	{
		mCurFrame++;
		if(mCurFrame >100)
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
		return new pb30LinkBridge( pWorld, bResetView );
	}

private:
	int	mCurFrame;

};


#endif