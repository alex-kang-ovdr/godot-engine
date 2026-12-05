

#include "pbBenchmark.h"
#include <fw.h>


static inline
void pbBuildOpenGLMatrix( float out[ 16 ], const pbMatrix& R, const pbVector& t )
{
	out[ 0 ] = R.c1.x; out[ 4 ] = R.c2.x; out[  8 ] = R.c3.x; out[ 12 ] =  t.x; 
	out[ 1 ] = R.c1.y; out[ 5 ] = R.c2.y; out[  9 ] = R.c3.y; out[ 13 ] =  t.y; 
	out[ 2 ] = R.c1.z; out[ 6 ] = R.c2.z; out[ 10 ] = R.c3.z; out[ 14 ] =  t.z; 
	out[ 3 ] =   0.0f; out[ 7 ] =   0.0f; out[ 11 ] =   0.0f; out[ 15 ] = 1.0f;
}


pbBenchmark::pbBenchmark( pbWorld* pWorld )
: mpWorld( pWorld )
{

}


pbBenchmark::~pbBenchmark( void )
{

	for ( size_t i = 0; i < mBodies.size(); ++i )
	{
		pbBody* pBody = mBodies[ i ];
		mpWorld->markForRead();
		const pbShape* pShape = pBody->getShape();
		mpWorld->unmarkForRead();
		delete pShape;

		mpWorld->destroyBody( pBody );
	}

}


void pbBenchmark::step( float dt )
{
	mpWorld->step( dt );
}


void pbBenchmark::draw( float ) const
{
	mpWorld->markForRead();
	for(size_t i = 0;i< mParticleSystems.size(); ++i)
	{
		if(mParticleSystems[i] != NULL)
		{
			const std::vector<pbVector> * positions = mParticleSystems[i]->getPositions();

			for(size_t p = 0; p<positions->size(); ++p)
			{
				float m[16];
				pbBuildOpenGLMatrix(m,pbMatrix::kIdentity,(*positions)[p]);
				fwDrawSphere(m,mpWorld->getWorldColor(),0.01f);


			}
		}
	}

	const std::vector<pbVector>* hitPoints;
	
	if(hitPoints = mpWorld->getContacts())
		for(size_t i = 0; i< hitPoints->size(); ++i)
		{
			float m[16];
			pbBuildOpenGLMatrix(m,pbMatrix::kIdentity,(*hitPoints)[i]);
			fwDrawSphere(m,FW_COLOR_YELLOW,0.05f);
		}

	

	for ( size_t i = 0; i < mBodies.size(); ++i )
	{
		const pbBody* pBody = mBodies[ i ];

		pbMatrix R;
		pBody->getOrientation( R );

		pbVector t;
		pBody->getPosition( t );

		float m[ 16 ];
		pbBuildOpenGLMatrix( m, R, t );


		const pbShape* pShape = pBody->getShape();
		const float* color = reinterpret_cast< const float* >( pShape->getUserData() );

		switch ( pShape->getType() )
		{
		case PB_SPHERE_SHAPE:
			{
				const pbSphereShape* pSphereShape = static_cast< const pbSphereShape* >( pShape );
				float r = pSphereShape->getRadius();

				fwDrawSphere( m, color, r );
			}
			break;

		case PB_CAPSULE_SHAPE:
			{
				const pbCapsuleShape* pCapsuleShape = static_cast< const pbCapsuleShape* >( pShape );
				float r = pCapsuleShape->getRadius();
				float h = pCapsuleShape->getHeight();

				fwDrawCapsule( m, color, r, h );
			}
			break;

		case PB_BOX_SHAPE:
			{
				const pbBoxShape* pBoxShape = static_cast< const pbBoxShape* >( pShape );
				const pbVector& e = pBoxShape->getExtent();

				fwDrawBox( m, color, e.x, e.y, e.z );
			}
			break;

		case PB_POLYTOPE_SHAPE:
			{
				const pbPolytopeShape* pPolytopeShape = static_cast< const pbPolytopeShape* >( pShape );
				

				switch ( pPolytopeShape->getPolytopeType() )
				{
				case PB_PYRAMID_POLYTOPE:
					assert( !"Not yet implemented" );
					break;

				case PB_BOX_POLYTOPE:
					{
					const pbVector& geometry = pPolytopeShape->getGeometry();
					fwDrawBox( m, color, geometry[ 0 ], geometry[ 1 ], geometry[ 2 ] );
					}
					
					break;

				case PB_CYLINDER_POLYTOPE:
					{
					const pbVector& geometry = pPolytopeShape->getGeometry();
					fwDrawCylinder( m, color, geometry[ 0 ], geometry[ 1 ] );
					}
					
					break;

				case PB_CONE_POLYTOPE:
					{
					const pbVector& geometry = pPolytopeShape->getGeometry();
					fwDrawCone( m, color, geometry[ 0 ], geometry[ 1 ] );
					}
					
					break;
				case PB_WEDGE_POLYTOPE:
					{
						const pbVector& geometry = pPolytopeShape->getGeometry();
						fwDrawWedge( m, color, geometry[ 0 ], geometry[ 1 ], geometry[2] );
					}
					
					break;
				case PB_MESH_POLYTOPE:
					{
					assert( !"Not yet implemented" );
					}
					break;
				case PB_CONVEX_HULL_POLYTOPE:
					{
						const pbPolytopeShape* pPolytopeShape = static_cast<const pbPolytopeShape*>(pShape);
						int vertexCount = pPolytopeShape->getVertexCount();
						const float* vertices = pPolytopeShape->getVertices();
						const float* normals = pPolytopeShape->getNormals();

						int indexCount = pPolytopeShape->getIndexCount();
						const unsigned int* indices = pPolytopeShape->getIndices();
				
						fwDrawMesh( m, color, vertexCount, vertices, normals, indexCount, indices );
					}
					break;

				default:
					assert( !"Should never get here" );
					break;

				}
			}
			break;


		case PB_MESH_SHAPE:
			{
				const pbMeshShape* pMeshShape = static_cast< const pbMeshShape* >( pShape );

				int vertexCount = pMeshShape->getVertexCount();
				const float* vertices = pMeshShape->getVertices();
				const float* normals = pMeshShape->getNormals();

				int indexCount = pMeshShape->getIndexCount();
				const unsigned int* indices = pMeshShape->getIndices();

				fwDrawMesh( m, color, vertexCount, vertices, normals, indexCount, indices );
			}
			break;


		case PB_COMPOUND_SHAPE:
			{
				const pbCompoundShape* pCompoundShape = static_cast< const pbCompoundShape* >( pShape );

				
				for ( int i = 0; i < pCompoundShape->getShapeCount(); ++i )
				{
					const pbShape* pShape = pCompoundShape->getShape( i );
					assert( pShape != NULL );

					const pbTransform& T = pCompoundShape->getTransform( i );

					// Get relative transform
					float m_local[ 16 ];
					pbBuildOpenGLMatrix( m_local, T.mBasis, T.mOrigin );

					float m_global[ 16 ];
					fwMatrixMult( m_global, m, m_local );

					// Get color from primitive shape
					color = reinterpret_cast< const float* >( pShape->getUserData() );


					switch ( pShape->getType() )
					{
					case PB_SPHERE_SHAPE:
						{
							const pbSphereShape* pSphereShape = static_cast< const pbSphereShape* >( pShape );
							float r = pSphereShape->getRadius();

							fwDrawSphere( m_global, color, r );
						}
						break;

					case PB_CAPSULE_SHAPE:
						{
							const pbCapsuleShape* pCapsuleShape = static_cast< const pbCapsuleShape* >( pShape );
							float r = pCapsuleShape->getRadius();
							float h = pCapsuleShape->getHeight();

							fwDrawCapsule( m_global, color, r, h );
						}
						break;

					case PB_BOX_SHAPE:
						{
							const pbBoxShape* pBoxShape = static_cast< const pbBoxShape* >( pShape );
							const pbVector& e = pBoxShape->getExtent();

							fwDrawBox( m_global, color, e.x, e.y, e.z );
						}
						break;

					case PB_POLYTOPE_SHAPE:
						{
							const pbPolytopeShape* pPolytopeShape = static_cast< const pbPolytopeShape* >( pShape );
							

							switch ( pPolytopeShape->getPolytopeType() )
							{
							case PB_PYRAMID_POLYTOPE:
								assert( !"Not yet implemented" );
								break;

							case PB_BOX_POLYTOPE:
								{
									const pbVector& geometry = pPolytopeShape->getGeometry();
									fwDrawBox( m_global, color, geometry[ 0 ], geometry[ 1 ], geometry[ 2 ] );
								}

								break;

							case PB_CYLINDER_POLYTOPE:
								{
									const pbVector& geometry = pPolytopeShape->getGeometry();
									fwDrawCylinder( m_global, color, geometry[ 0 ], geometry[ 1 ] );
								}

								break;

							case PB_CONE_POLYTOPE:
								{
									const pbVector& geometry = pPolytopeShape->getGeometry();
									fwDrawCone( m_global, color, geometry[ 0 ], geometry[ 1 ] );
								}

								break;

							case PB_MESH_POLYTOPE:
								{
									assert( !"Not yet implemented" );
								}
								break;

							default:
								assert( !"Should never get here" );
								break;

							}
						}
						break;

					default:
						assert( !"Should never get here" );
						break;
					}
				}
			}
			break;

	
		default:
			assert( !"Should never get here" );
			break;

		}
	}


	mpWorld->unmarkForRead();
}

