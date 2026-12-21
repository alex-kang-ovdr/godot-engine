#pragma once

#include <Physics/pbWorld.h>
#include <Benchmarks/pbBenchmark.h>

#include <Benchmarks/Basic/pbFallingBox.h>
#include <Benchmarks/Basic/pbFallingConvexShapes.h>
#include <Benchmarks/Basic/pbVaryingFriction.h>
#include <Benchmarks/Basic/pbVaryingRestitution.h>
#include <Benchmarks/Basic/pbFrictionTest.h>
#include <Benchmarks/Basic/pbFrictionApplicationPoint.h>
#include <Benchmarks/Basic/pbFrictionOnVaryingSlopes.h>
#include <Benchmarks/Basic/pbSlidingBoxOnInclinedBox.h>
#include <Benchmarks/Basic/pbSlidingBoxOnInclinedPlane.h>
#include <Benchmarks/Basic/pbSlidingBoxOnWedgeWelding.h>
#include <Benchmarks/Basic/pbSmallPyramids.h>
#include <Benchmarks/Basic/pbPenetrationRecovery.h>
#include <Benchmarks/Basic/pbPlunger.h>

#include <Benchmarks/Joints/pb30LinkChain.h>
#include <Benchmarks/Joints/pb30LinkBridge.h>
#include <Benchmarks/Joints/pbSliderCrank.h>
#include <Benchmarks/Joints/pbHeavyBoxOnLightRope.h>
#include <Benchmarks/Joints/pbContinuousPhysicsTest.h>
#include <Benchmarks/Joints/pbHeavyBoxSwingingOnLightRope.h>

#include <Benchmarks/Performance/pbPyramidBenchmark.h>
#include <Benchmarks/Performance/pb3200FallingBoxes.h>
#include <Benchmarks/Performance/pb3200FallingBoxesInBasket.h>
#include <Benchmarks/Performance/pb1024ToothpicksInBasket.h>
#include <Benchmarks/Performance/pb1024FallingConvexShapesInBasket.h>
#include <Benchmarks/Performance/pb1024FallingCapsulesInBasket.h>
#include <Benchmarks/Performance/pb1024ConvexMeshesInBasket.h>
#include <Benchmarks/Performance/pbConvexShapesFallingRandomlyOnMesh.h>
#include <Benchmarks/Performance/pbHeavyBoxesDroppedOnConvexShapes.h>
#include <Benchmarks/Performance/pbConvexShapesFallingOnIrregularMesh.h>
#include <Benchmarks/Performance/pbConvexShapesFallingRegularlyOnMesh.h>
#include <Benchmarks/Performance/pbRevoluteJointChains.h>
#include <Benchmarks/Performance/pbSphericalJointChains.h>
#include <Benchmarks/Performance/pbCompoundAsteroid.h>
#include <Benchmarks/Performance/pb1024RandomConvexMeshesInBasket.h>
#include <Benchmarks/Performance/pbDebrisOnUnevenMesh.h>
#include <Benchmarks/Performance/pbAabbTest.h>
#include <Benchmarks/Performance/pbConvexShapesInTriangleSoup.h>

#include <Benchmarks/Compounds/pbSimpleCompoundShapeFalling.h>
#include <Benchmarks/Compounds/pb1024SimpleCompoundShapesFalling.h>
#include <Benchmarks/Compounds/pb1024ComplicatedCompoundShapesFalling.h>

#include <Benchmarks/Raycast/pb200RaysOnConvexShapes.h>
#include <Benchmarks/Raycast/pb1000RaysMovingOverMesh.h>
#include <Benchmarks/Raycast/pb1000RaysShootingAcrossMesh.h>
#include <Benchmarks/Raycast/pb1000RaysShootingAcrossMeshAndCylinders.h>
#include <Benchmarks/Raycast/pb1000RaysMovingOverMatrixOfBoxes.h>
#include <Benchmarks/Raycast/pb1000RaysShootingIntoMatrixOfBoxes.h>

#include <Benchmarks/Particle/pbParticlesOnInclinedPlanes.h>

#include "pbTeamProfileCollideTest.h"
#include "pbTeamProfileOverlapTest.h"
#include "pbHavokRagdollCrowd.h"
#include "pbHavokFastCarRagdollStairs.h"
#include "pbHavokVehicleFleet.h"
#include "pbHavokArticulatedTrucks.h"
#include "pbHavokCharacterCrowd.h"
#include "pbHavokCharacterStairsAndPushed.h"
#include "pbHavokBreakableWalls.h"
#include "pbHavokStructuralBuildingCollapse.h"
#include "pbHavokShatterTowerAndBridge.h"
#include "pbISMProfileVoxel.h"
#include "pbTheoJansenStrandbeest.h"

static char gRegCubes[] = "on cubes";
static char gRegSlabs[] = "on slabs";
static char gRegPoles[] = "on poles";

typedef pbBenchmark* (*pbCreateBenchmarkFn)(pbWorld* pWorld, bool bResetView);

struct pbBenchmarkEntry
{
	const char* mCategory;
	pbCreateBenchmarkFn mCreateFn;
};

static pbBenchmarkEntry gBenchmarkEntries[] =
{
	// Basic (0..14)
	{ "Basic", pbFallingBox::create },
	{ "Basic", pbFallingConvexShapes::create },
	{ "Basic", pbVaryingRestitution::create },
	{ "Basic", pbVaryingFriction::create< 50, 50, 50,   0, gRegCubes > },
	{ "Basic", pbVaryingFriction::create< 50,  5, 50,   0, gRegSlabs > },
	{ "Basic", pbVaryingFriction::create< 20, 80, 20, 200, gRegPoles > },
	{ "Basic", pbFrictionTest::create },
	{ "Basic", pbFrictionApplicationPoint::create },
	{ "Basic", pbFrictionOnVaryingSlopes::create },
	{ "Basic", pbSlidingBoxOnInclinedBox::create },
	{ "Basic", pbSlidingBoxOnInclinedPlane::create },
	{ "Basic", pbSlidingBoxOnWedgeWelding::create },
	{ "Basic", pbPenetrationRecovery::create },
	{ "Basic", pbPlunger::create<false> },
	{ "Basic", pbPlunger::create<true> },

	// Joints (15..19)
	{ "Joints", pb30LinkChain::create },
	{ "Joints", pb30LinkBridge::create },
	{ "Joints", pbSliderCrank::create },
	{ "Joints", pbHeavyBoxOnLightRope::create<500> },
	{ "Joints", pbHeavyBoxSwingingOnLightRope::create },

	// Performance (20..64)
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  1, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  2, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  3, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10, 10 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  1, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  2, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  3, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10, 20 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  1, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  2, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  3, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10, 30 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create<  5,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 10,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 20,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 30,  5 > },
	{ "Performance-Pyramid", pbPyramidBenchmark::create< 50,  5 > },
	{ "Performance-Boxes",   pb3200FallingBoxes::create },
	{ "Performance-Boxes",   pb3200FallingBoxesInBasket::create },
	{ "Performance-Convex",  pb1024ToothpicksInBasket::create<false> },
	{ "Performance-Convex",  pb1024ToothpicksInBasket::create<true> },
	{ "Performance-Convex",  pb1024FallingConvexShapesInBasket::create },
	{ "Performance-Convex",  pb1024FallingCapsulesInBasket::create },
	{ "Performance-Convex",  pb1024ConvexMeshesInBasket::create },
	{ "Performance-Convex",  pb1024RandomConvexMeshesInBasket::create },
	{ "Performance-Mesh",    pbConvexShapesFallingRandomlyOnMesh::create },
	{ "Performance-Mesh",    pbHeavyBoxesDroppedOnConvexShapes::create<false> },
	{ "Performance-Mesh",    pbHeavyBoxesDroppedOnConvexShapes::create<true> },
	{ "Performance-Mesh",    pbConvexShapesFallingOnIrregularMesh::create },
	{ "Performance-Mesh",    pbConvexShapesFallingRegularlyOnMesh::create },
	{ "Performance-Joints",  pbRevoluteJointChains::create<10, 5> },
	{ "Performance-Joints",  pbRevoluteJointChains::create<20, 5> },
	{ "Performance-Joints",  pbRevoluteJointChains::create<20, 10> },
	{ "Performance-Joints",  pbSphericalJointChains::create<10, 5> },
	{ "Performance-Joints",  pbSphericalJointChains::create<20, 5> },
	{ "Performance-Joints",  pbSphericalJointChains::create<20, 10> },
	{ "Performance-Compound", pbCompoundAsteroids::create },
	{ "Performance-Mesh",    pbDebrisOnUnevenMesh::create<PB_WELDING_QUALITY> },
	{ "Performance-Mesh",    pbDebrisOnUnevenMesh::create<PB_DEBRIS_QUALITY> },
	{ "Performance-Mesh",    pbAabbTest::create },
	{ "Performance-Mesh",    pbConvexShapesInTriangleSoup::create<false> },
	{ "Performance-Mesh",    pbConvexShapesInTriangleSoup::create<true> },

	// Particle (65)
	{ "Particle", pbParticlesOnInclinedPlanes::create<500, 1, 4> },

	// Compounds (66..68)
	{ "Compounds", pbSimpleCompoundShapeFalling::create },
	{ "Compounds", pb1024SimpleCompoundShapesFalling::create },
	{ "Compounds", pb1024ComplicatedCompoundShapesFalling::create },

	// Raycast (69..74)
	{ "Raycast", pb200RaysOnConvexShapes::create },
	{ "Raycast", pb1000RaysMovingOverMesh::create },
	{ "Raycast", pb1000RaysShootingAcrossMesh::create },
	{ "Raycast", pb1000RaysShootingAcrossMeshAndCylinders::create },
	{ "Raycast", pb1000RaysMovingOverMatrixOfBoxes::create },
	{ "Raycast", pb1000RaysShootingIntoMatrixOfBoxes::create },

	// CollisionProfile (75..76)
	{ "CollisionProfile", pbTeamProfileCollideTest::create },
	{ "CollisionProfile", pbTeamProfileOverlapTest::create },

	// Havok SDK Ported Stress & Performance Demos (77..85)
	{ "Havok-Ragdoll",     pbHavokRagdollCrowd::create },
	{ "Havok-Ragdoll",     pbHavokFastCarRagdollStairs::create },
	{ "Havok-Vehicle",     pbHavokVehicleFleet::create },
	{ "Havok-Vehicle",     pbHavokArticulatedTrucks::create },
	{ "Havok-Character",   pbHavokCharacterCrowd::create },
	{ "Havok-Character",   pbHavokCharacterStairsAndPushed::create },
	{ "Havok-Destruction", pbHavokBreakableWalls::create },
	{ "Havok-Destruction", pbHavokStructuralBuildingCollapse::create },
	{ "Havok-Destruction", pbHavokShatterTowerAndBridge::create },

	// ISMProfile Voxel Terrain Drop & Blast Stress Demos (86..91)
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<24,  false>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<24,  true>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<64,  false>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<64,  true>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<144, false>::create },
	{ "ISMProfile-Voxel",  pbISMProfileVoxel<144, true>::create },

	// Theo Jansen Strandbeest Closed-Loop Linkage (92)
	{ "Joints",            pbTheoJansenStrandbeest::create },
};

static const int kMaxEntries = static_cast<int>(sizeof(gBenchmarkEntries) / sizeof(pbBenchmarkEntry));
