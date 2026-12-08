// PlayForge P1-1: Direct Analytic Capsule-vs-Triangles Narrowphase Collider (zero GJK/EPA/SupportBuffer overhead)
// Clean-room MIT implementation for Forge-godot-engine.
#pragma once

#include <Jolt/Jolt.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/ScaleHelpers.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/TransformedShape.h>
#include <Jolt/Physics/Collision/ActiveEdges.h>
#include <Jolt/Physics/Collision/NarrowPhaseStats.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Geometry/ClosestPoint.h>
#include <Jolt/Geometry/AABox.h>

JPH_NAMESPACE_BEGIN

/// Collision detection helper that analytically collides a capsule vs one or more triangles without GJK/EPA
class CollideCapsuleVsTriangles
{
public:
	JPH_INLINE CollideCapsuleVsTriangles(
		const CapsuleShape *inShape1,
		Vec3Arg inScale1,
		Vec3Arg inScale2,
		Mat44Arg inCenterOfMassTransform1,
		Mat44Arg inCenterOfMassTransform2,
		const SubShapeID &inSubShapeID1,
		const CollideShapeSettings &inCollideShapeSettings,
		CollideShapeCollector &ioCollector) :
		mCollideShapeSettings(inCollideShapeSettings),
		mCollector(ioCollector),
		mScale2(inScale2),
		mTransform2(inCenterOfMassTransform2),
		mSubShapeID1(inSubShapeID1)
	{
		const Mat44 transform1_to_2 = inCenterOfMassTransform2.InversedRotationTranslation() * inCenterOfMassTransform1;
		mScaleSign2 = ScaleHelpers::IsInsideOut(inScale2) ? -1.0f : 1.0f;

		const float scale1 = abs(inScale1.GetX());
		mRadius = scale1 * inShape1->GetRadius();
		const float half_height = scale1 * inShape1->GetHalfHeightOfCylinder();
		mRadiusPlusMaxSeparation = mRadius + inCollideShapeSettings.mMaxSeparationDistance;
		mRadiusPlusMaxSeparationSq = Square(mRadiusPlusMaxSeparation);

		const Vec3 center = transform1_to_2.GetTranslation();
		const Vec3 half_axis = transform1_to_2.GetAxisY() * half_height;
		mSegA = center - half_axis;
		mSegB = center + half_axis;
		mAxis = mSegB - mSegA;
		mAxisLenSq = mAxis.LengthSq();

		const Vec3 r_ext = Vec3::sReplicate(mRadiusPlusMaxSeparation);
		mBoundsOf1InSpaceOf2 = AABox(Vec3::sMin(mSegA, mSegB) - r_ext, Vec3::sMax(mSegA, mSegB) + r_ext);
	}

	template <bool Unscaled>
	JPH_INLINE void Collide(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, const SubShapeID &inSubShapeID2)
	{
		static constexpr uint8 cClosestFeatureToActiveEdgesMask[] = {
			0b000, // 0b000: Invalid
			0b101, // 0b001: Vertex 0 -> edge 0 or 2
			0b011, // 0b010: Vertex 1 -> edge 0 or 1
			0b001, // 0b011: Edge 0 (v0-v1)
			0b110, // 0b100: Vertex 2 -> edge 1 or 2
			0b100, // 0b101: Edge 2 (v2-v0)
			0b010, // 0b110: Edge 1 (v1-v2)
		};

		const Vec3 v0 = Unscaled ? inV0 : (mScale2 * inV0);
		const Vec3 v1 = Unscaled ? inV1 : (mScale2 * inV1);
		const Vec3 v2 = Unscaled ? inV2 : (mScale2 * inV2);

		// Fast triangle AABB reject
		const Vec3 tri_min = Vec3::sMin(Vec3::sMin(v0, v1), v2);
		const Vec3 tri_max = Vec3::sMax(Vec3::sMax(v0, v1), v2);
		if (UVec4::sOr(Vec3::sGreater(tri_min, mBoundsOf1InSpaceOf2.mMax), Vec3::sLess(tri_max, mBoundsOf1InSpaceOf2.mMin)).TestAnyXYZTrue())
			return;

		// Triangle normal & signed plane projections
		const Vec3 e0 = v1 - v0;
		const Vec3 e1 = v2 - v0;
		const Vec3 tri_normal = mScaleSign2 * e0.Cross(e1);
		const float n_len_sq = tri_normal.LengthSq();
		if (n_len_sq < 1.0e-20f)
			return;

		const float da = tri_normal.Dot(mSegA - v0);
		const float db = tri_normal.Dot(mSegB - v0);

		// PlayForge v7-34 (P0-2): Match stock CollideConvexVsTriangles COM backface test ((da + db) < 0)
		const bool ignore_back = (mCollideShapeSettings.mBackFaceMode == EBackFaceMode::IgnoreBackFaces);
		const bool back_facing = (da + db) < 0.0f;
		if (ignore_back && back_facing)
			return;

		// Fast plane-distance reject when both capsule endpoints lie on the same side of the triangle plane
		const bool same_side = (da * db > 0.0f);
		const float abs_da = abs(da);
		const float abs_db = abs(db);
		if (same_side)
		{
			const float min_d = min(abs_da, abs_db);
			if (min_d * min_d > mRadiusPlusMaxSeparationSq * n_len_sq)
				return;
		}

		// Test closer endpoint first (fast path for upright character capsules on terrain!)
		const bool a_closer = (abs_da <= abs_db);
		const Vec3 p_near = a_closer ? mSegA : mSegB;
		uint32 best_feature = 0;
		const Vec3 rel_near = ClosestPoint::GetClosestPointOnTriangle(v0 - p_near, v1 - p_near, v2 - p_near, best_feature);
		Vec3 best_p = p_near;
		Vec3 best_q = p_near + rel_near;
		float best_dist_sq = rel_near.LengthSq();

		// If the closer endpoint projects strictly into the triangle interior and both endpoints lie on the same side,
		// any move along the segment strictly increases distance to the triangle plane -> proven global optimum!
		if (!(best_feature == 0b111u && same_side))
		{
			// Test farther endpoint
			const Vec3 p_far = a_closer ? mSegB : mSegA;
			uint32 cf_far = 0;
			const Vec3 rel_far = ClosestPoint::GetClosestPointOnTriangle(v0 - p_far, v1 - p_far, v2 - p_far, cf_far);
			const float d2_far = rel_far.LengthSq();
			if (d2_far < best_dist_sq)
			{
				best_dist_sq = d2_far;
				best_p = p_far;
				best_q = p_far + rel_far;
				best_feature = cf_far;
			}

			// If segment crosses the triangle plane, test plane intersection point vs triangle
			if (!same_side)
			{
				const float denom = da - db;
				if (abs(denom) > 1.0e-10f)
				{
					const float t_pl = Clamp(da / denom, 0.0f, 1.0f);
					const Vec3 p_pl = mSegA + t_pl * mAxis;
					uint32 cf_pl = 0;
					const Vec3 rel_pl = ClosestPoint::GetClosestPointOnTriangle(v0 - p_pl, v1 - p_pl, v2 - p_pl, cf_pl);
					const float d2_pl = rel_pl.LengthSq();
					if (d2_pl < best_dist_sq)
					{
						best_dist_sq = d2_pl;
						best_p = p_pl;
						best_q = p_pl + rel_pl;
						best_feature = cf_pl;
					}
				}
			}

			// Test capsule axis segment vs the 3 triangle edges (exact analytic segment-segment closest points)
			if (best_dist_sq > 1.0e-10f && mAxisLenSq > 1.0e-12f)
			{
				auto test_edge = [&](Vec3Arg q0, Vec3Arg q1, uint32 feat_v0, uint32 feat_v1, uint32 feat_edge)
				{
					const Vec3 d2 = q1 - q0;
					const float e = d2.LengthSq();
					if (e <= 1.0e-12f)
						return;
					const Vec3 r = mSegA - q0;
					const float a = mAxisLenSq;
					const float b = mAxis.Dot(d2);
					const float c = mAxis.Dot(r);
					const float f = d2.Dot(r);
					const float denom = a * e - b * b;
					float s = (denom > 1.0e-12f) ? Clamp((b * f - c * e) / denom, 0.0f, 1.0f) : 0.0f;
					float t = (b * s + f) / e;
					if (t < 0.0f)
					{
						t = 0.0f;
						s = Clamp(-c / a, 0.0f, 1.0f);
					}
					else if (t > 1.0f)
					{
						t = 1.0f;
						s = Clamp((b - c) / a, 0.0f, 1.0f);
					}
					const Vec3 cp = mSegA + s * mAxis;
					const Vec3 cq = q0 + t * d2;
					const float d2_sq = (cq - cp).LengthSq();
					if (d2_sq < best_dist_sq)
					{
						best_dist_sq = d2_sq;
						best_p = cp;
						best_q = cq;
						best_feature = (t <= 0.0f) ? feat_v0 : ((t >= 1.0f) ? feat_v1 : feat_edge);
					}
				};

				test_edge(v0, v1, 0b001u, 0b010u, 0b011u);
				test_edge(v1, v2, 0b010u, 0b100u, 0b110u);
				test_edge(v2, v0, 0b100u, 0b001u, 0b101u);
			}
		}

		if (best_dist_sq > mRadiusPlusMaxSeparationSq)
			return;

		Vec3 penetration_axis;
		float penetration_depth;
		Vec3 point1;
		Vec3 point2 = best_q;

		const bool pierced = (best_dist_sq < 1.0e-10f);
		const bool behind_face = ignore_back && (best_feature == 0b111u) && (tri_normal.Dot(best_p - v0) < 0.0f);
		if (pierced || behind_face)
		{
			// Capsule axis pierced or dipped behind single-sided face: push cleanly out along triangle normal
			const float inv_n_len = PlayForgeFastRsqrt(n_len_sq);
			const Vec3 n_unit = tri_normal * inv_n_len;
			if (ignore_back)
			{
				const bool a_deeper = (da <= db);
				const float min_signed = (a_deeper ? da : db) * inv_n_len;
				const Vec3 deep_p = a_deeper ? mSegA : mSegB;
				penetration_axis = -n_unit;
				penetration_depth = mRadius - min_signed;
				if (-penetration_depth >= mCollector.GetEarlyOutFraction())
					return;
				point1 = deep_p + mRadius * penetration_axis;
				const Vec3 proj2 = deep_p - min_signed * n_unit;
				uint32 tmp_feat = 0;
				point2 = proj2 + ClosestPoint::GetClosestPointOnTriangle(v0 - proj2, v1 - proj2, v2 - proj2, tmp_feat);
			}
			else
			{
				// PlayForge v7-34 (P0-2): Double-sided fallback pushes capsule out toward its bulk side
				// (signed_d <= 0 means shallow tip crossed to -n_unit side while bulk is on +n_unit -> push +n_unit => penetration_axis = -n_unit)
				const bool a_shallower = (abs_da <= abs_db);
				const float signed_d = (a_shallower ? da : db) * inv_n_len;
				const Vec3 p_ref = a_shallower ? mSegA : mSegB;
				penetration_axis = (signed_d <= 0.0f) ? -n_unit : n_unit;
				penetration_depth = mRadius + abs(signed_d);
				if (-penetration_depth >= mCollector.GetEarlyOutFraction())
					return;
				point1 = p_ref + mRadius * penetration_axis;
				const Vec3 proj2 = p_ref - signed_d * n_unit;
				uint32 tmp_feat = 0;
				point2 = proj2 + ClosestPoint::GetClosestPointOnTriangle(v0 - proj2, v1 - proj2, v2 - proj2, tmp_feat);
			}
			best_feature = 0b111u;
		}
		else
		{
			const float dist = sqrt(best_dist_sq);
			penetration_depth = mRadius - dist;
			if (-penetration_depth >= mCollector.GetEarlyOutFraction())
				return;

			penetration_axis = (best_q - best_p) / dist;
			point1 = best_p + mRadius * penetration_axis;

			// Active edge detection (prevents ghost collisions on internal mesh edges, identical to CollideSphereVsTriangles)
			JPH_ASSERT(best_feature != 0);
			if (mCollideShapeSettings.mActiveEdgeMode == EActiveEdgeMode::CollideOnlyWithActive
				&& best_feature != 0b111u
				&& (inActiveEdges & cClosestFeatureToActiveEdgesMask[best_feature]) == 0)
			{
				const Vec3 active_edge_movement_direction = mTransform2.Multiply3x3Transposed(mCollideShapeSettings.mActiveEdgeMovementDirection);
				const Vec3 new_penetration_axis = back_facing ? tri_normal : -tri_normal;
				if (active_edge_movement_direction.Dot(penetration_axis) * new_penetration_axis.Length() >= active_edge_movement_direction.Dot(new_penetration_axis))
					penetration_axis = new_penetration_axis;
			}
		}

		// Transform contact to world space
		const Vec3 world_point1 = mTransform2 * point1;
		const Vec3 world_point2 = mTransform2 * point2;
		const Vec3 world_penetration_axis = mTransform2.Multiply3x3(penetration_axis);

		CollideShapeResult result(world_point1, world_point2, world_penetration_axis, penetration_depth, mSubShapeID1, inSubShapeID2, TransformedShape::sGetBodyID(mCollector.GetContext()));

		// Gather supporting faces when requested (enables 2-point manifold for capsules resting parallel to a triangle)
		if (mCollideShapeSettings.mCollectFacesMode == ECollectFacesMode::CollectFaces)
		{
			const float pen_len_sq = penetration_axis.LengthSq();
			if (mAxisLenSq > 1.0e-8f && pen_len_sq > 1.0e-12f)
			{
				const Vec3 pen_unit = penetration_axis * PlayForgeFastRsqrt(pen_len_sq);
				const float axis_dot_n = mAxis.Dot(pen_unit);
				if (abs(axis_dot_n) < 0.02f) // Match stock CapsuleShape::GetSupportingFace cCapsuleProjectionSlop (0.02m)
				{
					result.mShape1Face.resize(2);
					result.mShape1Face[0] = mTransform2 * (mSegA + mRadius * pen_unit);
					result.mShape1Face[1] = mTransform2 * (mSegB + mRadius * pen_unit);
				}
			}

			result.mShape2Face.resize(3);
			result.mShape2Face[0] = mTransform2 * v0;
			result.mShape2Face[1] = mTransform2 * v1;
			result.mShape2Face[2] = mTransform2 * v2;
			if (mScaleSign2 < 0.0f)
				std::swap(result.mShape2Face[1], result.mShape2Face[2]);
		}

		JPH_IF_TRACK_NARROWPHASE_STATS(TrackNarrowPhaseCollector track;)
		mCollector.AddHit(result);
	}

	const CollideShapeSettings &mCollideShapeSettings;
	CollideShapeCollector &		mCollector;
	Vec3						mScale2;
	Mat44						mTransform2;
	SubShapeID					mSubShapeID1;
	Vec3						mSegA;
	Vec3						mSegB;
	Vec3						mAxis;
	AABox						mBoundsOf1InSpaceOf2;
	float						mAxisLenSq;
	float						mScaleSign2;
	float						mRadius;
	float						mRadiusPlusMaxSeparation;
	float						mRadiusPlusMaxSeparationSq;
};

JPH_NAMESPACE_END
