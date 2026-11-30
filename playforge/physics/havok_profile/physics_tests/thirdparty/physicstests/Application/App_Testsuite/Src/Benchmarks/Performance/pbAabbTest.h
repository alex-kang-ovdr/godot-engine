#ifndef _PB_AABB_TEST_
#define _PB_AABB_TEST_


#include <Benchmarks/pbBenchmark.h>




class pbAabbTest : public pbBenchmark
{
public:
	pbAabbTest( pbWorld* pWorld, bool bResetView )
		: pbBenchmark( pWorld )
	{
		assert( pWorld != NULL );

		// Create ground
		pbBoxShape* pGroundShape = new pbBoxShape;
		pGroundShape->setExtent( 200.0f, 0.5f,200.0f );
		pGroundShape->setUserData( const_cast< float* >( FW_COLOR_BLACK ) );

		pbBodyDesc groundDesc;
		groundDesc.mMass = 0.0f;
		groundDesc.mPosition = pbVector( 0.0f, 0.0f, 0.0f );
		groundDesc.mpShape = pGroundShape;
		pbBody* pGroundBody;
		pGroundBody= mpWorld->createBody( groundDesc );
		assert( pGroundBody != NULL );

		mBodies.push_back( pGroundBody );

 

		 //Create torus
  //      pbMeshShape* pTorusShape = new pbMeshShape;
  //      pTorusShape->setTorus(100.0,5,16,16 );
		//pTorusShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );

  //      pbBodyDesc torusDesc;
  //      torusDesc.mMass = 1.0f;

		//torusDesc.mPosition = pbVector( 0.0f, 10.0f, 0.0f );
		//torusDesc.mpShape = pTorusShape;


		//pbBody* pTorusBody = mpWorld->createBody( torusDesc );
		//assert( pTorusBody != NULL );

		//mBodies.push_back( pTorusBody );
        

        //create rings of random triangles
		 int numberOfRings = 10;
		 float innerRingRadius = 65.f;
		 float radiusIncrease  = 10.f;
		 int numberOfTriangles = 2000;


		 for(int ring  = 0; ring <numberOfRings; ++ring){

			 pbVector * vertices    = new pbVector[numberOfTriangles*3];
			 unsigned int * indices = new unsigned int[numberOfTriangles*3];
			 unsigned int * pIndices = indices;

			 for(int triangle = 0; triangle < numberOfTriangles;++triangle){
				 float angle = randFloat(0,2*PB_PI);
				 pbVector triangleNeighborhood = pbVector((innerRingRadius + ring*radiusIncrease)* cos(angle), 0.0f, (innerRingRadius + ring*radiusIncrease)* sin(angle));

				 float angle2 = randFloat(0,.5f) + angle;
				 pbVector triangleNeighborhood2 = pbVector((innerRingRadius + ring*radiusIncrease)* cos(angle2), 0.0f, (innerRingRadius + ring*radiusIncrease)* sin(angle2));

				 float s = radiusIncrease *.3f;
				 pbVector v1 = pbVector(randFloat(-s, s), randFloat(-s, s), randFloat(-s, s)) +triangleNeighborhood;
				 pbVector v2 = pbVector(randFloat(-s, s), randFloat(-s, s), randFloat(-s, s)) +triangleNeighborhood;
				 pbVector v3 = pbVector(randFloat(-s, s), randFloat(-s, s), randFloat(-s, s)) +triangleNeighborhood2;
             
				 unsigned int firstIndex = triangle*3;
             
				 vertices[firstIndex]   = v1;
				 vertices[firstIndex+1] = v2;
				 vertices[firstIndex+2] = v3;
             
				 pIndices[firstIndex] = firstIndex;
				 pIndices[firstIndex+1] = firstIndex +1;
				 pIndices[firstIndex+2] = firstIndex +2;
			 }


			 pbMeshShape* pMeshShape = new pbMeshShape;
			 pMeshShape->setTriangles(numberOfTriangles*3,vertices,numberOfTriangles*3,indices);
			 pMeshShape->setUserData( const_cast< float* >( FW_COLOR_GRAY ) );
			 pMeshShape->setFriction(0.0f);

			 pbBodyDesc meshDesc;
			 meshDesc.mMass     = 0.0f;
			 meshDesc.mPosition = pbVector(0.0f,0.5f,0.0f);
			 meshDesc.mpShape = pMeshShape;

			 pbBody* pMeshBody = mpWorld->createBody(meshDesc);
			 assert(pMeshBody != NULL);

			 mBodies.push_back(pMeshBody);
		 }

		 // Create mesh
             



		 if (0)
		 {
			 pbCompoundShape* pCompound = new pbCompoundShape;
			 pCompound->setUserData(const_cast<float*>(mpWorld->getWorldColor()));

			 for(int i = 0; i<4;++i){
				 pbBoxShape* pSubShape = new pbBoxShape;
				 pSubShape->setExtent(50.0f,2.0f,2.0f);
				 pSubShape->setUserData(const_cast<float*>(mpWorld->getWorldColor()));
				 pbMatrix orientation = pbMatRotationY(i*(PB_PI/2));
				 pbVector origin = pbVecTransform(pbMatRotationY(i*(PB_PI/2)),pbVector(2.0f,0.0f,50.0f));
				 pCompound->addShape(pSubShape,pbTransform(orientation,origin));
			 }

			 pbBodyDesc compoundDesc;
			 compoundDesc.mpShape = pCompound;
			 compoundDesc.mMass = 1.0f;
			 compoundDesc.mPosition = pbVector(0.0f,16.0f,1.0f);

			 pbBody* pCompoundBody = mpWorld->createBody(compoundDesc);
			 assert(pCompoundBody != NULL);

			 mBodies.push_back(pCompoundBody);
		 }


        static const int kSize = 40;
		for ( int i = 0; i < kSize; ++i ){
			for ( int k = 0; k < kSize; ++k ){
				pbPolytopeShape* pCoinShape = new pbPolytopeShape;
				pCoinShape->setCylinder( 0.5f, 0.5f, 8 );
				pCoinShape->setUserData( const_cast< float* >( pWorld->getWorldColor() ) );
				
				pbBodyDesc bodyDesc;
				bodyDesc.mMass = 1.0f;
				float up = hkReal(rand())/RAND_MAX;
				bodyDesc.mPosition = pbVector( -kSize + 2.0f * i, 10.0f + up * 10.0f, -kSize + 2.0f * k );
				bodyDesc.mpShape = pCoinShape;

				pbBody* pCoinBody = mpWorld->createBody( bodyDesc );
				assert( pCoinBody != NULL );

				mBodies.push_back( pCoinBody );
			}
		}

		
		//
		// Set view
		//
		if ( bResetView )
			fwSetViewLocation( 190.0f, 45.0f, 20.0f );
	}


	const char* getName( void ) const
	{
		return "Convex objects falling in the aabb of other objects without collision";
	}

	int getFrameCount( void ) const
	{
		return 200;
	}


	static pbBenchmark* create( pbWorld* pWorld, bool bResetView )
	{
		return new pbAabbTest( pWorld, bResetView );
	}
	


};


#endif