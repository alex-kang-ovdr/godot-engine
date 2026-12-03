// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/CollideConvexVsTriangles.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/ScaleHelpers.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/TransformedShape.h>
#include <Jolt/Physics/Collision/ActiveEdges.h>
#include <Jolt/Physics/Collision/NarrowPhaseStats.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Geometry/EPAPenetrationDepth.h>
#include <Jolt/Geometry/Plane.h>

JPH_NAMESPACE_BEGIN

#if defined(_MSC_VER)
	#define PLAYFORGE_CT_NOINLINE __declspec(noinline)
#else
	#define PLAYFORGE_CT_NOINLINE __attribute__((noinline))
#endif

// Out-of-line EPA helper so Collide() does not allocate a 30KB EPA stack frame (__chkstk) on every triangle call
static PLAYFORGE_CT_NOINLINE bool sRunGenericConvexTriEPA(
	EPAPenetrationDepth &ioPenDepth,
	const ConvexShape *inShape1,
	Vec3Arg inScale1,
	ConvexShape::SupportBuffer &ioBufferInc,
	const ConvexShape::Support *&ioShape1Inc,
	const TriangleConvexSupport &inTriangle,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPoint1,
	Vec3 &outPoint2)
{
	if (ioShape1Inc == nullptr)
		ioShape1Inc = inShape1->GetSupportFunction(ConvexShape::ESupportMode::IncludeConvexRadius, ioBufferInc, inScale1);

	AddConvexRadius shape1_add_max_separation_distance(*ioShape1Inc, inMaxSep);
	return ioPenDepth.GetPenetrationDepthStepEPA(shape1_add_max_separation_distance, inTriangle, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
}

CollideConvexVsTriangles::CollideConvexVsTriangles(const ConvexShape *inShape1, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeID &inSubShapeID1, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector) :
	mCollideShapeSettings(inCollideShapeSettings),
	mCollector(ioCollector),
	mShape1(inShape1),
	mScale1(inScale1),
	mScale2(inScale2),
	mTransform1(inCenterOfMassTransform1),
	mSubShapeID1(inSubShapeID1)
{
	// Get transforms
	Mat44 inverse_transform2 = inCenterOfMassTransform2.InversedRotationTranslation();
	Mat44 transform1_to_2 = inverse_transform2 * inCenterOfMassTransform1;
	mTransform2To1 = transform1_to_2.InversedRotationTranslation();

	// Calculate bounds
	mBoundsOf1 = inShape1->GetLocalBounds().Scaled(inScale1);
	mBoundsOf1.ExpandBy(Vec3::sReplicate(inCollideShapeSettings.mMaxSeparationDistance));
	mBoundsOf1InSpaceOf2 = mBoundsOf1.Transformed(transform1_to_2);	// Convert bounding box of 1 into space of 2
	mBoundsCenter1 = mBoundsOf1.GetCenter();
	mBoundsExtent1 = mBoundsOf1.GetExtent();

	// Determine if shape 2 is inside out or not
	mScaleSign2 = ScaleHelpers::IsInsideOut(inScale2)? -1.0f : 1.0f;
	mIsUnscaled2 = ScaleHelpers::IsNotScaled(inScale2);
	mUseStage10d = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 16) != 0;
	if (inShape1->GetSubType() == EShapeSubType::ConvexHull
		&& ScaleHelpers::IsNotScaled(inScale1)
		&& (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 2) != 0)
	{
		mDirectHull1 = static_cast<const ConvexHullShape *>(inShape1);
	}
}

PLAYFORGE_CT_NOINLINE void CollideConvexVsTriangles::EmitHit(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, Vec3Arg inTriNormal, bool inBackFacing, uint8 inActiveEdges, const SubShapeID &inSubShapeID2, Vec3Arg inPoint1, Vec3Arg inPoint2, Vec3Arg inPenetrationAxis, float inPenetrationDepth, float inMaxSep)
{
	Vec3 point1 = inPoint1;
	Vec3 point2 = inPoint2;
	Vec3 penetration_axis = inPenetrationAxis;

	// Correct point1 for the added separation distance
	float penetration_axis_len = penetration_axis.Length();
	if (penetration_axis_len > 0.0f)
		point1 -= penetration_axis * (inMaxSep / penetration_axis_len);

	// Check if we have enabled active edge detection
	if (mCollideShapeSettings.mActiveEdgeMode == EActiveEdgeMode::CollideOnlyWithActive && inActiveEdges != 0b111)
	{
		// Convert the active edge velocity hint to local space
		Vec3 active_edge_movement_direction = mTransform1.Multiply3x3Transposed(mCollideShapeSettings.mActiveEdgeMovementDirection);

		// Update the penetration axis to account for active edges
		// Note that we flip the triangle normal as the penetration axis is pointing towards the triangle instead of away
		penetration_axis = ActiveEdges::FixNormal(inV0, inV1, inV2, inBackFacing? inTriNormal : -inTriNormal, inActiveEdges, point2, penetration_axis, active_edge_movement_direction);
	}

	// Convert to world space
	point1 = mTransform1 * point1;
	point2 = mTransform1 * point2;
	Vec3 penetration_axis_world = mTransform1.Multiply3x3(penetration_axis);

	// Create collision result
	CollideShapeResult result(point1, point2, penetration_axis_world, inPenetrationDepth, mSubShapeID1, inSubShapeID2, TransformedShape::sGetBodyID(mCollector.GetContext()));

	// Gather faces (with coplanar supporting-face cache for multi-triangle mesh contacts)
	if (mCollideShapeSettings.mCollectFacesMode == ECollectFacesMode::CollectFaces)
	{
		const Vec3 face_dir = -penetration_axis;
		const float face_dir_len_sq = face_dir.LengthSq();
		if (mHasCachedFace && face_dir_len_sq > 1.0e-12f)
		{
			const float d = face_dir.Dot(mCachedFaceAxis);
			if (d > 0.0f && d * d >= 0.9998f * face_dir_len_sq)
			{
				result.mShape1Face = mCachedFace;
			}
			else
			{
				mShape1->GetSupportingFace(SubShapeID(), face_dir, mScale1, mTransform1, result.mShape1Face);
				mCachedFaceAxis = face_dir * (1.0f / sqrt(face_dir_len_sq));
				mCachedFace = result.mShape1Face;
			}
		}
		else
		{
			mShape1->GetSupportingFace(SubShapeID(), face_dir, mScale1, mTransform1, result.mShape1Face);
			if (face_dir_len_sq > 1.0e-12f)
			{
				mCachedFaceAxis = face_dir * (1.0f / sqrt(face_dir_len_sq));
				mCachedFace = result.mShape1Face;
				mHasCachedFace = true;
			}
		}

		// Get face of the triangle
		result.mShape2Face.resize(3);
		result.mShape2Face[0] = mTransform1 * inV0;
		result.mShape2Face[1] = mTransform1 * inV1;
		result.mShape2Face[2] = mTransform1 * inV2;

		// When inside out, we need to swap the triangle winding
		if (mScaleSign2 < 0.0f)
			std::swap(result.mShape2Face[1], result.mShape2Face[2]);
	}

	// Notify the collector
	JPH_IF_TRACK_NARROWPHASE_STATS(TrackNarrowPhaseCollector track;)
	mCollector.AddHit(result);
}

void CollideConvexVsTriangles::Collide(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, const SubShapeID &inSubShapeID2)
{
	// Scale triangle and transform it to the space of 1
	const Vec3 v0 = mIsUnscaled2 ? (mTransform2To1 * inV0) : (mTransform2To1 * (mScale2 * inV0));
	const Vec3 v1 = mIsUnscaled2 ? (mTransform2To1 * inV1) : (mTransform2To1 * (mScale2 * inV1));
	const Vec3 v2 = mIsUnscaled2 ? (mTransform2To1 * inV2) : (mTransform2To1 * (mScale2 * inV2));

	// Calculate triangle normal
	Vec3 triangle_normal = mScaleSign2 * (v1 - v0).Cross(v2 - v0);

	// Backface check
	bool back_facing = triangle_normal.Dot(v0) > 0.0f;
	if (mCollideShapeSettings.mBackFaceMode == EBackFaceMode::IgnoreBackFaces && back_facing)
		return;

	// Get bounding box for triangle
	AABox triangle_bbox = AABox::sFromTwoPoints(v0, v1);
	triangle_bbox.Encapsulate(v2);

	// Get intersection between triangle and shape box, if there is none, we're done
	if (!triangle_bbox.Overlaps(mBoundsOf1))
		return;

	// Stage 10D: Conservative shape-AABB vs triangle-plane early-out before GJK
	if (mUseStage10d)
	{
		const float r_plane = mBoundsExtent1.Dot(triangle_normal.Abs()) * 1.0001f + 1.0e-5f;
		if (abs(triangle_normal.Dot(mBoundsCenter1 - v0)) > r_plane)
			return;
	}

	Vec3 penetration_axis, point1, point2;
	float max_separation_distance = mCollideShapeSettings.mMaxSeparationDistance;

	// PlayForge: Direct non-virtual AVX2/NEON SoA ConvexHull vs Triangle path (exact plane SAT + stackless GJK + out-of-line EPA)
	if (mDirectHull1 != nullptr)
	{
		int res = ConvexHullShape::sCollideConvexHullVsTriangleDirect(
			mDirectHull1, v0, v1, v2, triangle_normal, back_facing,
			max_separation_distance, mCollideShapeSettings.mCollisionTolerance, mCollideShapeSettings.mPenetrationTolerance,
			penetration_axis, point1, point2, max_separation_distance);
		if (res == 0)
			return;
		if (res == 1)
		{
			float penetration_depth = (point2 - point1).Length() - max_separation_distance;
			if (-penetration_depth >= mCollector.GetEarlyOutFraction())
				return;
			EmitHit(v0, v1, v2, triangle_normal, back_facing, inActiveEdges, inSubShapeID2, point1, point2, penetration_axis, penetration_depth, max_separation_distance);
			return;
		}
	}

	// Generic ConvexShape vs Triangle path
	TriangleConvexSupport triangle(v0, v1, v2);
	penetration_axis = -triangle_normal;
	EPAPenetrationDepth pen_depth;

	if (mShape1ExCvxRadius == nullptr)
		mShape1ExCvxRadius = mShape1->GetSupportFunction(ConvexShape::ESupportMode::ExcludeConvexRadius, mBufferExCvxRadius, mScale1);

	EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(*mShape1ExCvxRadius, mShape1ExCvxRadius->GetConvexRadius() + max_separation_distance, triangle, 0.0f, mCollideShapeSettings.mCollisionTolerance, penetration_axis, point1, point2);

	if (status == EPAPenetrationDepth::EStatus::NotColliding)
		return;
	else if (status == EPAPenetrationDepth::EStatus::Indeterminate)
	{
		max_separation_distance = min(max_separation_distance, 1.0f);
		if (!sRunGenericConvexTriEPA(pen_depth, mShape1, mScale1, mBufferIncCvxRadius, mShape1IncCvxRadius, triangle, max_separation_distance, mCollideShapeSettings.mPenetrationTolerance, penetration_axis, point1, point2))
			return;
	}

	// Check if the penetration is bigger than the early out fraction
	float penetration_depth = (point2 - point1).Length() - max_separation_distance;
	if (-penetration_depth >= mCollector.GetEarlyOutFraction())
		return;

	EmitHit(v0, v1, v2, triangle_normal, back_facing, inActiveEdges, inSubShapeID2, point1, point2, penetration_axis, penetration_depth, max_separation_distance);
}

JPH_NAMESPACE_END
