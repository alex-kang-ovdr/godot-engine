// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/CollideConvexVsTriangles.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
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

// PlayForge v7-4 / v7-8: Out-of-line direct Box vs Triangle EPA helper (zero virtual Support dispatch, zero SupportBuffer, zero-rounding flat EPA when inMaxSep <= 0)
static PLAYFORGE_CT_NOINLINE bool sRunDirectBoxTriEPA(
	EPAPenetrationDepth &ioPenDepth,
	Vec3Arg inBoxHalfExtentIncl,
	const TriangleConvexSupport &inTriangle,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPoint1,
	Vec3 &outPoint2)
{
	const AABox box_incl(-inBoxHalfExtentIncl, inBoxHalfExtentIncl);
	if (inMaxSep <= 0.0f)
		return ioPenDepth.GetPenetrationDepthStepEPA(box_incl, inTriangle, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
	const AddConvexRadius<AABox> box_add(box_incl, inMaxSep);
	return ioPenDepth.GetPenetrationDepthStepEPA(box_add, inTriangle, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
}

// PlayForge v7-4: Akenine-Moller 9 edge-cross SAT early-out for origin-centered box [-he, +he] vs triangle (v0, v1, v2)
static JPH_INLINE bool sBoxTriangleSeparatedByEdgeCross(Vec3Arg inHe, Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2)
{
	const float hx = inHe.GetX(), hy = inHe.GetY(), hz = inHe.GetZ();
	const float v0x = inV0.GetX(), v0y = inV0.GetY(), v0z = inV0.GetZ();
	const float v1x = inV1.GetX(), v1y = inV1.GetY(), v1z = inV1.GetZ();
	const float v2x = inV2.GetX(), v2y = inV2.GetY(), v2z = inV2.GetZ();

	auto test_edge = [&](float ex, float ey, float ez, float ax, float ay, float az, float bx, float by, float bz) -> bool
	{
		const float fex = abs(ex), fey = abs(ey), fez = abs(ez);
		// Axis X x e = (0, -ez, ey)
		{
			const float p0 = -ez * ay + ey * az;
			const float p1 = -ez * by + ey * bz;
			const float r = fez * hy + fey * hz + 1.0e-5f;
			if (min(p0, p1) > r || max(p0, p1) < -r)
				return true;
		}
		// Axis Y x e = (ez, 0, -ex)
		{
			const float p0 = ez * ax - ex * az;
			const float p1 = ez * bx - ex * bz;
			const float r = fez * hx + fex * hz + 1.0e-5f;
			if (min(p0, p1) > r || max(p0, p1) < -r)
				return true;
		}
		// Axis Z x e = (-ey, ex, 0)
		{
			const float p0 = -ey * ax + ex * ay;
			const float p1 = -ey * bx + ex * by;
			const float r = fey * hx + fex * hy + 1.0e-5f;
			if (min(p0, p1) > r || max(p0, p1) < -r)
				return true;
		}
		return false;
	};

	if (test_edge(v1x - v0x, v1y - v0y, v1z - v0z, v0x, v0y, v0z, v2x, v2y, v2z))
		return true;
	if (test_edge(v2x - v1x, v2y - v1y, v2z - v1z, v1x, v1y, v1z, v0x, v0y, v0z))
		return true;
	if (test_edge(v0x - v2x, v0y - v2y, v0z - v2z, v2x, v2y, v2z, v1x, v1y, v1z))
		return true;
	return false;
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
	const float vel_len_sq = inCollideShapeSettings.mActiveEdgeMovementDirection.LengthSq();
	if (vel_len_sq > 0.0625f)
	{
		mVelLocal = mTransform1.Multiply3x3Transposed(inCollideShapeSettings.mActiveEdgeMovementDirection);
		mVelConeSq = 0.0625f * vel_len_sq;
		mHasFastVel = true;
	}
	if (inShape1->GetSubType() == EShapeSubType::ConvexHull
		&& ScaleHelpers::IsNotScaled(inScale1)
		&& (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 2) != 0)
	{
		mDirectHull1 = static_cast<const ConvexHullShape *>(inShape1);
	}
	else if (inShape1->GetSubType() == EShapeSubType::Box
		&& (g_playforge_stage6_flags.load(std::memory_order_relaxed) & 2) != 0)
	{
		const BoxShape *box = static_cast<const BoxShape *>(inShape1);
		const Vec3 abs_scale = inScale1.Abs();
		mBoxHalfExtentIncl = abs_scale * box->GetHalfExtent();
		// PlayForge v7-34: Match stock BoxShape::GetSupportFunction (ScaleHelpers::ScaleConvexRadius clamps to cDefaultConvexRadius)
		mBoxConvexRadius = min(ScaleHelpers::ScaleConvexRadius(box->GetConvexRadius(), inScale1), min(min(mBoxHalfExtentIncl.GetX(), mBoxHalfExtentIncl.GetY()), mBoxHalfExtentIncl.GetZ()));
		mBoxHalfExtent = mBoxHalfExtentIncl - Vec3::sReplicate(mBoxConvexRadius);
		mDirectBox1 = true;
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
	{
		// PlayForge v7-43/v7-44: Directional front-face thickness recovery for zero-thickness single-sided meshes.
		// Only triggers when a fast body approaches FROM the front face with inward normal speed > 2.0 m/s
		// (-vel · n_unit > 2.0 m/s), avoiding GJK overhead on tangentially sliding bodies (#60/#61) while
		// preserving one-way platforms (vel · n > 0) and static/slow bodies behind the mesh.
		if (!mHasFastVel)
			return;
		const float vel_dot = mVelLocal.Dot(triangle_normal);
		if (vel_dot >= 0.0f)
			return;
		const float n_len_sq = triangle_normal.LengthSq();
		if (n_len_sq <= 1.0e-12f || vel_dot * vel_dot <= mVelConeSq * n_len_sq)
			return;
		AABox tri_bb = AABox::sFromTwoPoints(v0, v1);
		tri_bb.Encapsulate(v2);
		if (!tri_bb.Overlaps(mBoundsOf1))
			return;
		const Vec3 n_unit = triangle_normal * (1.0f / sqrt(n_len_sq));
		const float d_behind = n_unit.Dot(v0);
		if (d_behind > mBoundsExtent1.Dot(n_unit.Abs()) + 1.0e-4f)
			return;
		if (mShape1ExCvxRadius == nullptr)
			mShape1ExCvxRadius = mShape1->GetSupportFunction(ConvexShape::ESupportMode::ExcludeConvexRadius, mBufferExCvxRadius, mScale1);
		TriangleConvexSupport tri_sup(v0, v1, v2);
		Vec3 pa = -n_unit, p1_tmp, p2_tmp;
		EPAPenetrationDepth pen_depth_rec;
		if (pen_depth_rec.GetPenetrationDepthStepGJK(*mShape1ExCvxRadius, mShape1ExCvxRadius->GetConvexRadius(), tri_sup, 0.0f, mCollideShapeSettings.mCollisionTolerance, pa, p1_tmp, p2_tmp) == EPAPenetrationDepth::EStatus::NotColliding)
			return;
		if (mShape1IncCvxRadius == nullptr)
			mShape1IncCvxRadius = mShape1->GetSupportFunction(ConvexShape::ESupportMode::IncludeConvexRadius, mBufferIncCvxRadius, mScale1);
		const Vec3 front_p1 = mShape1IncCvxRadius->GetSupport(-n_unit);
		const float front_depth = (v0 - front_p1).Dot(n_unit);
		if (front_depth <= 0.0f || -front_depth >= mCollector.GetEarlyOutFraction())
			return;
		const Vec3 front_p2 = front_p1 + n_unit * front_depth;
		EmitHit(v0, v1, v2, triangle_normal, false, inActiveEdges, inSubShapeID2, front_p1, front_p2, -n_unit, front_depth, 0.0f);
		return;
	}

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

	// PlayForge v7-4: Direct BoxShape vs Triangle fast path (Akenine-Moller 9 edge-cross SAT + zero-vtable AABox GJK + out-of-line EPA)
	if (mDirectBox1)
	{
		if (sBoxTriangleSeparatedByEdgeCross(mBoundsExtent1, v0, v1, v2))
			return;

		TriangleConvexSupport triangle(v0, v1, v2);
		penetration_axis = -triangle_normal;
		EPAPenetrationDepth pen_depth;
		const AABox box_excl(-mBoxHalfExtent, mBoxHalfExtent);
		const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
			box_excl, mBoxConvexRadius + max_separation_distance, triangle, 0.0f, mCollideShapeSettings.mCollisionTolerance, penetration_axis, point1, point2);
		if (status == EPAPenetrationDepth::EStatus::NotColliding)
			return;
		if (status == EPAPenetrationDepth::EStatus::Indeterminate)
		{
			// Keep AddConvexRadius on zero-thickness triangles so deep coplanar box-vs-triangle EPA never drops contacts (#50 0-tunneling).
			max_separation_distance = min(max_separation_distance, 1.0f);
			if (!sRunDirectBoxTriEPA(pen_depth, mBoxHalfExtentIncl, triangle, max_separation_distance, mCollideShapeSettings.mPenetrationTolerance, penetration_axis, point1, point2))
				return;
		}
		float penetration_depth = (point2 - point1).Length() - max_separation_distance;
		if (-penetration_depth >= mCollector.GetEarlyOutFraction())
			return;
		EmitHit(v0, v1, v2, triangle_normal, back_facing, inActiveEdges, inSubShapeID2, point1, point2, penetration_axis, penetration_depth, max_separation_distance);
		return;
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
