// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/ScaleHelpers.h>
#include <Jolt/Physics/Collision/Shape/GetTrianglesContext.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollidePointResult.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollisionDispatch.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <Jolt/Physics/Collision/ManifoldBetweenTwoFaces.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Physics/Collision/TransformedShape.h>
#include <Jolt/Physics/Collision/CollideSoftBodyVertexIterator.h>
#include <Jolt/Geometry/RayAABox.h>
#include <Jolt/ObjectStream/TypeDeclarations.h>
#include <Jolt/Core/Profiler.h>
#include <Jolt/Core/StreamIn.h>
#include <Jolt/Core/StreamOut.h>
#ifdef JPH_DEBUG_RENDERER
	#include <Jolt/Renderer/DebugRenderer.h>
#endif // JPH_DEBUG_RENDERER

JPH_NAMESPACE_BEGIN

JPH_IMPLEMENT_SERIALIZABLE_VIRTUAL(BoxShapeSettings)
{
	JPH_ADD_BASE_CLASS(BoxShapeSettings, ConvexShapeSettings)

	JPH_ADD_ATTRIBUTE(BoxShapeSettings, mHalfExtent)
	JPH_ADD_ATTRIBUTE(BoxShapeSettings, mConvexRadius)
}

static const Vec3 sUnitBoxTriangles[] = {
	Vec3(-1, 1, -1),	Vec3(-1, 1, 1),		Vec3(1, 1, 1),
	Vec3(-1, 1, -1),	Vec3(1, 1, 1),		Vec3(1, 1, -1),
	Vec3(-1, -1, -1),	Vec3(1, -1, -1),	Vec3(1, -1, 1),
	Vec3(-1, -1, -1),	Vec3(1, -1, 1),		Vec3(-1, -1, 1),
	Vec3(-1, 1, -1),	Vec3(-1, -1, -1),	Vec3(-1, -1, 1),
	Vec3(-1, 1, -1),	Vec3(-1, -1, 1),	Vec3(-1, 1, 1),
	Vec3(1, 1, 1),		Vec3(1, -1, 1),		Vec3(1, -1, -1),
	Vec3(1, 1, 1),		Vec3(1, -1, -1),	Vec3(1, 1, -1),
	Vec3(-1, 1, 1),		Vec3(-1, -1, 1),	Vec3(1, -1, 1),
	Vec3(-1, 1, 1),		Vec3(1, -1, 1),		Vec3(1, 1, 1),
	Vec3(-1, 1, -1),	Vec3(1, 1, -1),		Vec3(1, -1, -1),
	Vec3(-1, 1, -1),	Vec3(1, -1, -1),	Vec3(-1, -1, -1)
};

ShapeSettings::ShapeResult BoxShapeSettings::Create() const
{
	if (mCachedResult.IsEmpty())
		Ref<Shape> shape = new BoxShape(*this, mCachedResult);
	return mCachedResult;
}

BoxShape::BoxShape(const BoxShapeSettings &inSettings, ShapeResult &outResult) :
	ConvexShape(EShapeSubType::Box, inSettings, outResult),
	mHalfExtent(inSettings.mHalfExtent),
	mConvexRadius(min(inSettings.mConvexRadius, inSettings.mHalfExtent.ReduceMin()))
{
	// Check half extents
	if (inSettings.mHalfExtent.ReduceMin() < 0.0f)
	{
		outResult.SetError("Invalid half extent");
		return;
	}

	// Check convex radius
	if (inSettings.mConvexRadius < 0.0f)
	{
		outResult.SetError("Invalid convex radius");
		return;
	}

	// Result is valid
	outResult.Set(this);
}

class BoxShape::Box final : public Support
{
public:
					Box(const AABox &inBox, float inConvexRadius) :
		mBox(inBox),
		mConvexRadius(inConvexRadius)
	{
		static_assert(sizeof(Box) <= sizeof(SupportBuffer), "Buffer size too small");
		JPH_ASSERT(IsAligned(this, alignof(Box)));
	}

	virtual Vec3	GetSupport(Vec3Arg inDirection) const override
	{
		return mBox.GetSupport(inDirection);
	}

	virtual float	GetConvexRadius() const override
	{
		return mConvexRadius;
	}

private:
	AABox			mBox;
	float			mConvexRadius;
};

const ConvexShape::Support *BoxShape::GetSupportFunction(ESupportMode inMode, SupportBuffer &inBuffer, Vec3Arg inScale) const
{
	// Scale our half extents
	Vec3 scaled_half_extent = inScale.Abs() * mHalfExtent;

	switch (inMode)
	{
	case ESupportMode::IncludeConvexRadius:
	case ESupportMode::Default:
		{
			// Make box out of our half extents
			AABox box = AABox(-scaled_half_extent, scaled_half_extent);
			JPH_ASSERT(box.IsValid());
			return new (&inBuffer) Box(box, 0.0f);
		}

	case ESupportMode::ExcludeConvexRadius:
		{
			// Reduce the box by our convex radius
			float convex_radius = ScaleHelpers::ScaleConvexRadius(mConvexRadius, inScale);
			Vec3 convex_radius3 = Vec3::sReplicate(convex_radius);
			Vec3 reduced_half_extent = scaled_half_extent - convex_radius3;
			AABox box = AABox(-reduced_half_extent, reduced_half_extent);
			JPH_ASSERT(box.IsValid());
			return new (&inBuffer) Box(box, convex_radius);
		}
	}

	JPH_ASSERT(false);
	return nullptr;
}

void BoxShape::GetSupportingFace(const SubShapeID &inSubShapeID, Vec3Arg inDirection, Vec3Arg inScale, Mat44Arg inCenterOfMassTransform, SupportingFace &outVertices) const
{
	JPH_ASSERT(inSubShapeID.IsEmpty(), "Invalid subshape ID");

	Vec3 scaled_half_extent = inScale.Abs() * mHalfExtent;
	AABox box(-scaled_half_extent, scaled_half_extent);
	box.GetSupportingFace(inDirection, outVertices);

	// Transform to world space
	for (Vec3 &v : outVertices)
		v = inCenterOfMassTransform * v;
}

MassProperties BoxShape::GetMassProperties() const
{
	MassProperties p;
	p.SetMassAndInertiaOfSolidBox(2.0f * mHalfExtent, GetDensity());
	return p;
}

Vec3 BoxShape::GetSurfaceNormal(const SubShapeID &inSubShapeID, Vec3Arg inLocalSurfacePosition) const
{
	JPH_ASSERT(inSubShapeID.IsEmpty(), "Invalid subshape ID");

	// Get component that is closest to the surface of the box
	int index = (inLocalSurfacePosition.Abs() - mHalfExtent).Abs().GetLowestComponentIndex();

	// Calculate normal
	Vec3 normal = Vec3::sZero();
	normal.SetComponent(index, inLocalSurfacePosition[index] > 0.0f? 1.0f : -1.0f);
	return normal;
}

#ifdef JPH_DEBUG_RENDERER
void BoxShape::Draw(DebugRenderer *inRenderer, RMat44Arg inCenterOfMassTransform, Vec3Arg inScale, ColorArg inColor, bool inUseMaterialColors, bool inDrawWireframe) const
{
	DebugRenderer::EDrawMode draw_mode = inDrawWireframe? DebugRenderer::EDrawMode::Wireframe : DebugRenderer::EDrawMode::Solid;
	inRenderer->DrawBox(inCenterOfMassTransform * Mat44::sScale(inScale.Abs()), GetLocalBounds(), inUseMaterialColors? GetMaterial()->GetDebugColor() : inColor, DebugRenderer::ECastShadow::On, draw_mode);
}
#endif // JPH_DEBUG_RENDERER

bool BoxShape::CastRay(const RayCast &inRay, const SubShapeIDCreator &inSubShapeIDCreator, RayCastResult &ioHit) const
{
	// Test hit against box
	float fraction = max(RayAABox(inRay.mOrigin, RayInvDirection(inRay.mDirection), -mHalfExtent, mHalfExtent), 0.0f);
	if (fraction < ioHit.mFraction)
	{
		ioHit.mFraction = fraction;
		ioHit.mSubShapeID2 = inSubShapeIDCreator.GetID();
		return true;
	}
	return false;
}

void BoxShape::CastRay(const RayCast &inRay, const RayCastSettings &inRayCastSettings, const SubShapeIDCreator &inSubShapeIDCreator, CastRayCollector &ioCollector, const ShapeFilter &inShapeFilter) const
{
	// Test shape filter
	if (!inShapeFilter.ShouldCollide(this, inSubShapeIDCreator.GetID()))
		return;

	float min_fraction, max_fraction;
	RayAABox(inRay.mOrigin, RayInvDirection(inRay.mDirection), -mHalfExtent, mHalfExtent, min_fraction, max_fraction);
	if (min_fraction <= max_fraction // Ray should intersect
		&& max_fraction >= 0.0f // End of ray should be inside box
		&& min_fraction < ioCollector.GetEarlyOutFraction()) // Start of ray should be before early out fraction
	{
		// Better hit than the current hit
		RayCastResult hit;
		hit.mBodyID = TransformedShape::sGetBodyID(ioCollector.GetContext());
		hit.mSubShapeID2 = inSubShapeIDCreator.GetID();

		// Check front side
		if (inRayCastSettings.mTreatConvexAsSolid || min_fraction > 0.0f)
		{
			hit.mFraction = max(0.0f, min_fraction);
			ioCollector.AddHit(hit);
		}

		// Check back side hit
		if (inRayCastSettings.mBackFaceModeConvex == EBackFaceMode::CollideWithBackFaces
			&& max_fraction < ioCollector.GetEarlyOutFraction())
		{
			hit.mFraction = max_fraction;
			ioCollector.AddHit(hit);
		}
	}
}

void BoxShape::CollidePoint(Vec3Arg inPoint, const SubShapeIDCreator &inSubShapeIDCreator, CollidePointCollector &ioCollector, const ShapeFilter &inShapeFilter) const
{
	// Test shape filter
	if (!inShapeFilter.ShouldCollide(this, inSubShapeIDCreator.GetID()))
		return;

	if (Vec3::sLessOrEqual(inPoint.Abs(), mHalfExtent).TestAllXYZTrue())
		ioCollector.AddHit({ TransformedShape::sGetBodyID(ioCollector.GetContext()), inSubShapeIDCreator.GetID() });
}

void BoxShape::CollideSoftBodyVertices(Mat44Arg inCenterOfMassTransform, Vec3Arg inScale, const CollideSoftBodyVertexIterator &inVertices, uint inNumVertices, int inCollidingShapeIndex) const
{
	Mat44 inverse_transform = inCenterOfMassTransform.InversedRotationTranslation();
	Vec3 half_extent = inScale.Abs() * mHalfExtent;

	for (CollideSoftBodyVertexIterator v = inVertices, sbv_end = inVertices + inNumVertices; v != sbv_end; ++v)
		if (v.GetInvMass() > 0.0f)
		{
			// Convert to local space
			Vec3 local_pos = inverse_transform * v.GetPosition();

			// Clamp point to inside box
			Vec3 clamped_point = Vec3::sMax(Vec3::sMin(local_pos, half_extent), -half_extent);

			// Test if point was inside
			if (clamped_point == local_pos)
			{
				// Calculate closest distance to surface
				Vec3 delta = half_extent - local_pos.Abs();
				int index = delta.GetLowestComponentIndex();
				float penetration = delta[index];
				if (v.UpdatePenetration(penetration))
				{
					// Calculate contact point and normal
					Vec3 possible_normals[] = { Vec3::sAxisX(), Vec3::sAxisY(), Vec3::sAxisZ() };
					Vec3 normal = local_pos.GetSign() * possible_normals[index];
					Vec3 point = normal * half_extent;

					// Store collision
					v.SetCollision(Plane::sFromPointAndNormal(point, normal).GetTransformed(inCenterOfMassTransform), inCollidingShapeIndex);
				}
			}
			else
			{
				// Calculate normal
				Vec3 normal = local_pos - clamped_point;
				float normal_length = normal.Length();

				// Penetration will be negative since we're not penetrating
				float penetration = -normal_length;
				if (v.UpdatePenetration(penetration))
				{
					normal /= normal_length;

					// Store collision
					v.SetCollision(Plane::sFromPointAndNormal(clamped_point, normal).GetTransformed(inCenterOfMassTransform), inCollidingShapeIndex);
				}
			}
		}
}

void BoxShape::GetTrianglesStart(GetTrianglesContext &ioContext, const AABox &inBox, Vec3Arg inPositionCOM, QuatArg inRotation, Vec3Arg inScale) const
{
	new (&ioContext) GetTrianglesContextVertexList(inPositionCOM, inRotation, inScale, Mat44::sScale(mHalfExtent), sUnitBoxTriangles, std::size(sUnitBoxTriangles), GetMaterial());
}

int BoxShape::GetTrianglesNext(GetTrianglesContext &ioContext, int inMaxTrianglesRequested, Float3 *outTriangleVertices, const PhysicsMaterial **outMaterials) const
{
	return ((GetTrianglesContextVertexList &)ioContext).GetTrianglesNext(inMaxTrianglesRequested, outTriangleVertices, outMaterials);
}

void BoxShape::SaveBinaryState(StreamOut &inStream) const
{
	ConvexShape::SaveBinaryState(inStream);

	inStream.Write(mHalfExtent);
	inStream.Write(mConvexRadius);
}

void BoxShape::RestoreBinaryState(StreamIn &inStream)
{
	ConvexShape::RestoreBinaryState(inStream);

	inStream.Read(mHalfExtent);
	inStream.Read(mConvexRadius);
}

void BoxShape::sCollideBoxVsBox(const Shape *inShape1, const Shape *inShape2, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector, const ShapeFilter &inShapeFilter)
{
	JPH_PROFILE_FUNCTION();

	if ((g_playforge_stage4_flags.load(std::memory_order_relaxed) & 8) == 0)
	{
		ConvexShape::sCollideConvexVsConvex(inShape1, inShape2, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, inCollideShapeSettings, ioCollector, inShapeFilter);
		return;
	}

	JPH_ASSERT(inShape1->GetSubType() == EShapeSubType::Box);
	JPH_ASSERT(inShape2->GetSubType() == EShapeSubType::Box);
	const BoxShape *shape1 = static_cast<const BoxShape *>(inShape1);
	const BoxShape *shape2 = static_cast<const BoxShape *>(inShape2);

	const Vec3 he1 = inScale1.Abs() * shape1->mHalfExtent;
	const Vec3 he2 = inScale2.Abs() * shape2->mHalfExtent;
	const float a0 = he1.GetX(), a1 = he1.GetY(), a2 = he1.GetZ();
	const float b0 = he2.GetX(), b1 = he2.GetY(), b2 = he2.GetZ();

	// Transform Box 2 into Box 1's local frame
	const Mat44 inv1 = inCenterOfMassTransform1.InversedRotationTranslation();
	const Mat44 xf2_to_1 = inv1 * inCenterOfMassTransform2;
	const Vec3 t = xf2_to_1.GetTranslation();
	const float tx = t.GetX(), ty = t.GetY(), tz = t.GetZ();

	const Vec3 r0 = xf2_to_1.GetColumn3(0);
	const Vec3 r1 = xf2_to_1.GetColumn3(1);
	const Vec3 r2 = xf2_to_1.GetColumn3(2);

	const float R00 = r0.GetX(), R10 = r0.GetY(), R20 = r0.GetZ();
	const float R01 = r1.GetX(), R11 = r1.GetY(), R21 = r1.GetZ();
	const float R02 = r2.GetX(), R12 = r2.GetY(), R22 = r2.GetZ();

	const float A00 = std::fabs(R00), A10 = std::fabs(R10), A20 = std::fabs(R20);
	const float A01 = std::fabs(R01), A11 = std::fabs(R11), A21 = std::fabs(R21);
	const float A02 = std::fabs(R02), A12 = std::fabs(R12), A22 = std::fabs(R22);

	const float max_sep = inCollideShapeSettings.mMaxSeparationDistance;
	const float cr1 = ScaleHelpers::ScaleConvexRadius(shape1->mConvexRadius, inScale1);
	const float cr2 = ScaleHelpers::ScaleConvexRadius(shape2->mConvexRadius, inScale2);
	const float cr_sum = cr1 + cr2;
	const float ia0 = max(0.0f, a0 - cr1), ia1 = max(0.0f, a1 - cr1), ia2 = max(0.0f, a2 - cr1);
	const float ib0 = max(0.0f, b0 - cr2), ib1 = max(0.0f, b1 - cr2), ib2 = max(0.0f, b2 - cr2);

	float best_sep = -FLT_MAX;
	int best_axis = -1;
	Vec3 best_n = Vec3::sAxisX();

	// 1. Box 1 face axes (0, 1, 2)
	const float sep0 = std::fabs(tx) - (a0 + b0 * A00 + b1 * A01 + b2 * A02);
	if (sep0 > max_sep)
		return;
	best_sep = sep0;
	best_axis = 0;
	best_n = Vec3(tx >= 0.0f ? 1.0f : -1.0f, 0.0f, 0.0f);

	const float sep1 = std::fabs(ty) - (a1 + b0 * A10 + b1 * A11 + b2 * A12);
	if (sep1 > max_sep)
		return;
	if (sep1 > best_sep)
	{
		best_sep = sep1;
		best_axis = 1;
		best_n = Vec3(0.0f, ty >= 0.0f ? 1.0f : -1.0f, 0.0f);
	}

	const float sep2 = std::fabs(tz) - (a2 + b0 * A20 + b1 * A21 + b2 * A22);
	if (sep2 > max_sep)
		return;
	if (sep2 > best_sep)
	{
		best_sep = sep2;
		best_axis = 2;
		best_n = Vec3(0.0f, 0.0f, tz >= 0.0f ? 1.0f : -1.0f);
	}

	// 2. Box 2 face axes (3, 4, 5)
	const float tp3 = tx * R00 + ty * R10 + tz * R20;
	const float sep3 = std::fabs(tp3) - (a0 * A00 + a1 * A10 + a2 * A20 + b0);
	if (sep3 > max_sep)
		return;
	if (sep3 > best_sep)
	{
		best_sep = sep3;
		best_axis = 3;
		best_n = tp3 >= 0.0f ? r0 : -r0;
	}

	const float tp4 = tx * R01 + ty * R11 + tz * R21;
	const float sep4 = std::fabs(tp4) - (a0 * A01 + a1 * A11 + a2 * A21 + b1);
	if (sep4 > max_sep)
		return;
	if (sep4 > best_sep)
	{
		best_sep = sep4;
		best_axis = 4;
		best_n = tp4 >= 0.0f ? r1 : -r1;
	}

	const float tp5 = tx * R02 + ty * R12 + tz * R22;
	const float sep5 = std::fabs(tp5) - (a0 * A02 + a1 * A12 + a2 * A22 + b2);
	if (sep5 > max_sep)
		return;
	if (sep5 > best_sep)
	{
		best_sep = sep5;
		best_axis = 5;
		best_n = tp5 >= 0.0f ? r2 : -r2;
	}

	// Exact Minkowski rounded-box early reject: prevents phantom diagonal edge/corner contacts
	// on aligned/adjacent grids when BoxShape has a non-zero convex radius (matching GJK/EPA behavior).
	if (cr_sum > 0.0f)
	{
		const float thresh = max_sep + cr_sum;
		const float thresh_sq = thresh * thresh;
		const float d1x = max(0.0f, sep0 + cr_sum);
		const float d1y = max(0.0f, sep1 + cr_sum);
		const float d1z = max(0.0f, sep2 + cr_sum);
		if (d1x * d1x + d1y * d1y + d1z * d1z > thresh_sq)
			return;
		const float d2x = max(0.0f, sep3 + cr_sum);
		const float d2y = max(0.0f, sep4 + cr_sum);
		const float d2z = max(0.0f, sep5 + cr_sum);
		if (d2x * d2x + d2y * d2y + d2z * d2z > thresh_sq)
			return;
	}

	// 3. Edge-edge cross axes (6..14), with Dirk Gregorius face preference bias
	const float edge_threshold = best_sep + 0.001f + 0.05f * std::fabs(best_sep);
	float best_edge_sep = edge_threshold;

	auto test_edge = [&](int axis_id, float nx, float ny, float nz, float tp, float ra_inner, float rb_inner) -> bool {
		const float len_sq = nx * nx + ny * ny + nz * nz;
		if (len_sq < 1.0e-4f)
			return true; // nearly parallel edges covered by face axes
		const float inv_len = 1.0f / std::sqrt(len_sq);
		const float sep = (std::fabs(tp) - (ra_inner + rb_inner)) * inv_len - cr_sum;
		if (sep > max_sep)
			return false;
		if (sep > best_edge_sep)
		{
			best_edge_sep = sep;
			best_sep = sep;
			best_axis = axis_id;
			const float s = tp >= 0.0f ? inv_len : -inv_len;
			best_n = Vec3(nx * s, ny * s, nz * s);
		}
		return true;
	};

	// e0 x r0, e0 x r1, e0 x r2 (exact Minkowski rounded-box edge-edge separation)
	if (!test_edge(6,  0.0f, -R20, R10, -ty * R20 + tz * R10, ia1 * A20 + ia2 * A10, ib1 * A02 + ib2 * A01)) return;
	if (!test_edge(7,  0.0f, -R21, R11, -ty * R21 + tz * R11, ia1 * A21 + ia2 * A11, ib0 * A02 + ib2 * A00)) return;
	if (!test_edge(8,  0.0f, -R22, R12, -ty * R22 + tz * R12, ia1 * A22 + ia2 * A12, ib0 * A01 + ib1 * A00)) return;

	// e1 x r0, e1 x r1, e1 x r2
	if (!test_edge(9,  R20, 0.0f, -R00,  tx * R20 - tz * R00, ia0 * A20 + ia2 * A00, ib1 * A12 + ib2 * A11)) return;
	if (!test_edge(10, R21, 0.0f, -R01,  tx * R21 - tz * R01, ia0 * A21 + ia2 * A01, ib0 * A12 + ib2 * A10)) return;
	if (!test_edge(11, R22, 0.0f, -R02,  tx * R22 - tz * R02, ia0 * A22 + ia2 * A02, ib0 * A11 + ib1 * A10)) return;

	// e2 x r0, e2 x r1, e2 x r2
	if (!test_edge(12, -R10, R00, 0.0f, -tx * R10 + ty * R00, ia0 * A10 + ia1 * A00, ib1 * A22 + ib2 * A21)) return;
	if (!test_edge(13, -R11, R01, 0.0f, -tx * R11 + ty * R01, ia0 * A11 + ia1 * A01, ib0 * A22 + ib2 * A20)) return;
	if (!test_edge(14, -R12, R02, 0.0f, -tx * R12 + ty * R02, ia0 * A12 + ia1 * A02, ib0 * A21 + ib1 * A20)) return;

	const float penetration_depth = -best_sep;
	if (-penetration_depth >= ioCollector.GetEarlyOutFraction())
		return;

	const Vec3 n_in_2 = xf2_to_1.Multiply3x3Transposed(best_n);

	Vec3 point1, point2;
	if (best_axis < 3)
	{
		// Box 1 face normal: pick deepest vertex of Box 2 along -best_n
		const Vec3 p2_local(
			n_in_2.GetX() >= 0.0f ? -b0 : b0,
			n_in_2.GetY() >= 0.0f ? -b1 : b1,
			n_in_2.GetZ() >= 0.0f ? -b2 : b2);
		point2 = xf2_to_1 * p2_local;
		point1 = point2 + best_n * penetration_depth;
	}
	else if (best_axis < 6)
	{
		// Box 2 face normal: pick deepest vertex of Box 1 along +best_n
		point1 = Vec3(
			best_n.GetX() >= 0.0f ? a0 : -a0,
			best_n.GetY() >= 0.0f ? a1 : -a1,
			best_n.GetZ() >= 0.0f ? a2 : -a2);
		point2 = point1 - best_n * penetration_depth;
	}
	else
	{
		// Edge-edge contact: closest points on the two supporting edges
		const int ea = (best_axis - 6) / 3;
		const int eb = (best_axis - 6) % 3;

		Vec3 c1(
			best_n.GetX() >= 0.0f ? a0 : -a0,
			best_n.GetY() >= 0.0f ? a1 : -a1,
			best_n.GetZ() >= 0.0f ? a2 : -a2);
		c1.SetComponent(ea, 0.0f);
		Vec3 u1 = Vec3::sZero();
		u1.SetComponent(ea, 1.0f);
		const float h1 = he1[ea];

		Vec3 c2_local(
			n_in_2.GetX() >= 0.0f ? -b0 : b0,
			n_in_2.GetY() >= 0.0f ? -b1 : b1,
			n_in_2.GetZ() >= 0.0f ? -b2 : b2);
		c2_local.SetComponent(eb, 0.0f);
		const Vec3 c2 = xf2_to_1 * c2_local;
		const Vec3 u2 = xf2_to_1.GetColumn3(eb);
		const float h2 = he2[eb];

		const Vec3 d = c1 - c2;
		const float dot12 = u1.Dot(u2);
		const float denom = 1.0f - dot12 * dot12;
		const float b1_dot = u1.Dot(d);
		const float b2_dot = u2.Dot(d);
		float s = 0.0f, w = 0.0f;
		if (denom > 1.0e-6f)
		{
			const float inv_denom = 1.0f / denom;
			s = Clamp((dot12 * b2_dot - b1_dot) * inv_denom, -h1, h1);
			w = Clamp((b2_dot - dot12 * b1_dot) * inv_denom, -h2, h2);
		}
		point1 = c1 + u1 * s;
		point2 = c2 + u2 * w;
	}

	// Transform to world space
	const Vec3 point1_world = inCenterOfMassTransform1 * point1;
	const Vec3 point2_world = inCenterOfMassTransform1 * point2;
	const Vec3 pen_axis_world = inCenterOfMassTransform1.Multiply3x3(best_n);

	CollideShapeResult result(point1_world, point2_world, pen_axis_world, penetration_depth, inSubShapeIDCreator1.GetID(), inSubShapeIDCreator2.GetID(), TransformedShape::sGetBodyID(ioCollector.GetContext()));

	if (inCollideShapeSettings.mCollectFacesMode == ECollectFacesMode::CollectFaces)
	{
		AABox(-he1, he1).GetSupportingFace(-best_n, result.mShape1Face);
		for (Vec3 &v : result.mShape1Face)
			v = inCenterOfMassTransform1 * v;

		AABox(-he2, he2).GetSupportingFace(n_in_2, result.mShape2Face);
		for (Vec3 &v : result.mShape2Face)
			v = inCenterOfMassTransform2 * v;
	}

	ioCollector.AddHit(result);
}

bool BoxShape::sCollideBoxVsBoxDirect(const BoxShape *inBox1, const BoxShape *inBox2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, float inMaxSeparationDistance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold)
{
	const Vec3 he1 = inBox1->mHalfExtent;
	const Vec3 he2 = inBox2->mHalfExtent;
	const float a0 = he1.GetX(), a1 = he1.GetY(), a2 = he1.GetZ();
	const float b0 = he2.GetX(), b1 = he2.GetY(), b2 = he2.GetZ();

	// Transform Box 2 into Box 1's local frame (inCenterOfMassTransform1 is pure rotation; inCenterOfMassTransform2 is relative to body1 COM)
	const Mat44 inv1 = inCenterOfMassTransform1.InversedRotationTranslation();
	const Mat44 xf2_to_1 = inv1 * inCenterOfMassTransform2;
	const Vec3 t = xf2_to_1.GetTranslation();
	const float tx = t.GetX(), ty = t.GetY(), tz = t.GetZ();

	const Vec3 r0 = xf2_to_1.GetColumn3(0);
	const Vec3 r1 = xf2_to_1.GetColumn3(1);
	const Vec3 r2 = xf2_to_1.GetColumn3(2);

	const float R00 = r0.GetX(), R10 = r0.GetY(), R20 = r0.GetZ();
	const float R01 = r1.GetX(), R11 = r1.GetY(), R21 = r1.GetZ();
	const float R02 = r2.GetX(), R12 = r2.GetY(), R22 = r2.GetZ();

	const float A00 = std::fabs(R00), A10 = std::fabs(R10), A20 = std::fabs(R20);
	const float A01 = std::fabs(R01), A11 = std::fabs(R11), A21 = std::fabs(R21);
	const float A02 = std::fabs(R02), A12 = std::fabs(R12), A22 = std::fabs(R22);

	const float max_sep = inMaxSeparationDistance;
	const float cr1 = inBox1->mConvexRadius;
	const float cr2 = inBox2->mConvexRadius;
	const float cr_sum = cr1 + cr2;
	const float ia0 = max(0.0f, a0 - cr1), ia1 = max(0.0f, a1 - cr1), ia2 = max(0.0f, a2 - cr1);
	const float ib0 = max(0.0f, b0 - cr2), ib1 = max(0.0f, b1 - cr2), ib2 = max(0.0f, b2 - cr2);

	float best_sep = -FLT_MAX;
	int best_axis = -1;
	Vec3 best_n = Vec3::sAxisX();

	// 1. Box 1 face axes (0, 1, 2) - use !(sep <= max_sep) so NaN transforms reject cleanly instead of emitting fake hits
	const float sep0 = std::fabs(tx) - (a0 + b0 * A00 + b1 * A01 + b2 * A02);
	if (!(sep0 <= max_sep))
		return false;
	best_sep = sep0;
	best_axis = 0;
	best_n = Vec3(tx >= 0.0f ? 1.0f : -1.0f, 0.0f, 0.0f);

	const float sep1 = std::fabs(ty) - (a1 + b0 * A10 + b1 * A11 + b2 * A12);
	if (!(sep1 <= max_sep))
		return false;
	if (sep1 > best_sep)
	{
		best_sep = sep1;
		best_axis = 1;
		best_n = Vec3(0.0f, ty >= 0.0f ? 1.0f : -1.0f, 0.0f);
	}

	const float sep2 = std::fabs(tz) - (a2 + b0 * A20 + b1 * A21 + b2 * A22);
	if (!(sep2 <= max_sep))
		return false;
	if (sep2 > best_sep)
	{
		best_sep = sep2;
		best_axis = 2;
		best_n = Vec3(0.0f, 0.0f, tz >= 0.0f ? 1.0f : -1.0f);
	}

	// 2. Box 2 face axes (3, 4, 5)
	const float tp3 = tx * R00 + ty * R10 + tz * R20;
	const float sep3 = std::fabs(tp3) - (a0 * A00 + a1 * A10 + a2 * A20 + b0);
	if (!(sep3 <= max_sep))
		return false;
	if (sep3 > best_sep)
	{
		best_sep = sep3;
		best_axis = 3;
		best_n = tp3 >= 0.0f ? r0 : -r0;
	}

	const float tp4 = tx * R01 + ty * R11 + tz * R21;
	const float sep4 = std::fabs(tp4) - (a0 * A01 + a1 * A11 + a2 * A21 + b1);
	if (!(sep4 <= max_sep))
		return false;
	if (sep4 > best_sep)
	{
		best_sep = sep4;
		best_axis = 4;
		best_n = tp4 >= 0.0f ? r1 : -r1;
	}

	const float tp5 = tx * R02 + ty * R12 + tz * R22;
	const float sep5 = std::fabs(tp5) - (a0 * A02 + a1 * A12 + a2 * A22 + b2);
	if (!(sep5 <= max_sep))
		return false;
	if (sep5 > best_sep)
	{
		best_sep = sep5;
		best_axis = 5;
		best_n = tp5 >= 0.0f ? r2 : -r2;
	}

	// Exact Minkowski rounded-box early reject
	const int pf_s7 = g_playforge_stage7_flags.load(std::memory_order_relaxed);
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	const bool use_7b2 = ((pf_s7 & 8) != 0) && (gsk_mode >= 1);
	if (cr_sum > 0.0f)
	{
		const float thresh = max_sep + cr_sum;
		const float thresh_sq = thresh * thresh;
		const float d1x = max(0.0f, sep0 + cr_sum);
		const float d1y = max(0.0f, sep1 + cr_sum);
		const float d1z = max(0.0f, sep2 + cr_sum);
		if (d1x * d1x + d1y * d1y + d1z * d1z > thresh_sq)
		{
			if (use_7b2)
			{
				g_playforge_gsk_tls.out_axis = Vec3(tx >= 0.0f ? d1x : -d1x, ty >= 0.0f ? d1y : -d1y, tz >= 0.0f ? d1z : -d1z);
				g_playforge_gsk_tls.has_out_axis = true;
			}
			return false;
		}
		const float d2x = max(0.0f, sep3 + cr_sum);
		const float d2y = max(0.0f, sep4 + cr_sum);
		const float d2z = max(0.0f, sep5 + cr_sum);
		if (d2x * d2x + d2y * d2y + d2z * d2z > thresh_sq)
		{
			if (use_7b2)
			{
				const float sx = tp3 >= 0.0f ? d2x : -d2x;
				const float sy = tp4 >= 0.0f ? d2y : -d2y;
				const float sz = tp5 >= 0.0f ? d2z : -d2z;
				g_playforge_gsk_tls.out_axis = r0 * sx + r1 * sy + r2 * sz;
				g_playforge_gsk_tls.has_out_axis = true;
			}
			return false;
		}
	}

	// Stage 7B-2: Sqrt-free cached separating axis O(1) early-out before 9 edge-cross SAT tests
	const float m_thresh_sq = (max_sep + cr_sum) * (max_sep + cr_sum);
	if (use_7b2 && g_playforge_gsk_tls.has_warm_axis)
	{
		const Vec3 wa = g_playforge_gsk_tls.warm_axis;
		const float wa_len_sq = wa.LengthSq();
		if (wa_len_sq > 1.0e-8f)
		{
			const Vec3 u2 = xf2_to_1.Multiply3x3Transposed(wa);
			const float sup1 = ia0 * std::fabs(wa.GetX()) + ia1 * std::fabs(wa.GetY()) + ia2 * std::fabs(wa.GetZ());
			const float sup2 = ib0 * std::fabs(u2.GetX()) + ib1 * std::fabs(u2.GetY()) + ib2 * std::fabs(u2.GetZ());
			const float dp = wa.Dot(t);
			const float num = std::fabs(dp) - (sup1 + sup2);
			if (num > 0.0f && num * num > m_thresh_sq * wa_len_sq)
			{
				g_playforge_gsk_tls.out_axis = dp >= 0.0f ? wa : -wa;
				g_playforge_gsk_tls.has_out_axis = true;
				if (g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed))
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return false;
			}
		}
	}

	// 3. Edge-edge cross axes (6..14)
	const float edge_threshold = best_sep + 0.001f + 0.05f * std::fabs(best_sep);
	float best_edge_sep = edge_threshold;

	auto test_edge = [&](int axis_id, float nx, float ny, float nz, float tp, float ra_inner, float rb_inner) -> bool {
		const float len_sq = nx * nx + ny * ny + nz * nz;
		if (len_sq < 1.0e-4f)
			return true;
		const float num = std::fabs(tp) - (ra_inner + rb_inner);
		// Exact sqrt-free early reject (num > 0 and sep > max_sep)
		if (num > 0.0f && num * num > m_thresh_sq * len_sq)
		{
			if (use_7b2)
			{
				const float s = tp >= 0.0f ? 1.0f : -1.0f;
				g_playforge_gsk_tls.out_axis = Vec3(nx * s, ny * s, nz * s);
				g_playforge_gsk_tls.has_out_axis = true;
			}
			return false;
		}
		// Exact sqrt-free skip when this edge axis cannot beat best_edge_sep
		const float e_thresh = best_edge_sep + cr_sum;
		if (e_thresh >= 0.0f)
		{
			if (num <= 0.0f || num * num <= e_thresh * e_thresh * len_sq)
				return true;
		}
		else if (num < 0.0f && num * num >= e_thresh * e_thresh * len_sq)
		{
			return true;
		}
		const float inv_len = 1.0f / std::sqrt(len_sq);
		const float sep = num * inv_len - cr_sum;
		if (sep > max_sep)
		{
			if (use_7b2)
			{
				const float s = tp >= 0.0f ? inv_len : -inv_len;
				g_playforge_gsk_tls.out_axis = Vec3(nx * s, ny * s, nz * s);
				g_playforge_gsk_tls.has_out_axis = true;
			}
			return false;
		}
		if (sep > best_edge_sep)
		{
			best_edge_sep = sep;
			best_sep = sep;
			best_axis = axis_id;
			const float s = tp >= 0.0f ? inv_len : -inv_len;
			best_n = Vec3(nx * s, ny * s, nz * s);
		}
		return true;
	};

	if (!test_edge(6,  0.0f, -R20, R10, -ty * R20 + tz * R10, ia1 * A20 + ia2 * A10, ib1 * A02 + ib2 * A01)) return false;
	if (!test_edge(7,  0.0f, -R21, R11, -ty * R21 + tz * R11, ia1 * A21 + ia2 * A11, ib0 * A02 + ib2 * A00)) return false;
	if (!test_edge(8,  0.0f, -R22, R12, -ty * R22 + tz * R12, ia1 * A22 + ia2 * A12, ib0 * A01 + ib1 * A00)) return false;

	if (!test_edge(9,  R20, 0.0f, -R00,  tx * R20 - tz * R00, ia0 * A20 + ia2 * A00, ib1 * A12 + ib2 * A11)) return false;
	if (!test_edge(10, R21, 0.0f, -R01,  tx * R21 - tz * R01, ia0 * A21 + ia2 * A01, ib0 * A12 + ib2 * A10)) return false;
	if (!test_edge(11, R22, 0.0f, -R02,  tx * R22 - tz * R02, ia0 * A22 + ia2 * A02, ib0 * A11 + ib1 * A10)) return false;

	if (!test_edge(12, -R10, R00, 0.0f, -tx * R10 + ty * R00, ia0 * A10 + ia1 * A00, ib1 * A22 + ib2 * A21)) return false;
	if (!test_edge(13, -R11, R01, 0.0f, -tx * R11 + ty * R01, ia0 * A11 + ia1 * A01, ib0 * A22 + ib2 * A20)) return false;
	if (!test_edge(14, -R12, R02, 0.0f, -tx * R12 + ty * R02, ia0 * A12 + ia1 * A02, ib0 * A21 + ib1 * A20)) return false;

	if (!(best_sep <= max_sep))
		return false;

	const float penetration_depth = -best_sep;
	const Vec3 n_in_2 = xf2_to_1.Multiply3x3Transposed(best_n);

	Vec3 point1, point2;
	if (best_axis < 3)
	{
		const Vec3 p2_local(
			n_in_2.GetX() >= 0.0f ? -b0 : b0,
			n_in_2.GetY() >= 0.0f ? -b1 : b1,
			n_in_2.GetZ() >= 0.0f ? -b2 : b2);
		point2 = xf2_to_1 * p2_local;
		point1 = point2 + best_n * penetration_depth;
	}
	else if (best_axis < 6)
	{
		point1 = Vec3(
			best_n.GetX() >= 0.0f ? a0 : -a0,
			best_n.GetY() >= 0.0f ? a1 : -a1,
			best_n.GetZ() >= 0.0f ? a2 : -a2);
		point2 = point1 - best_n * penetration_depth;
	}
	else
	{
		const int ea = (best_axis - 6) / 3;
		const int eb = (best_axis - 6) % 3;

		Vec3 c1(
			best_n.GetX() >= 0.0f ? a0 : -a0,
			best_n.GetY() >= 0.0f ? a1 : -a1,
			best_n.GetZ() >= 0.0f ? a2 : -a2);
		c1.SetComponent(ea, 0.0f);
		Vec3 u1 = Vec3::sZero();
		u1.SetComponent(ea, 1.0f);
		const float h1 = he1[ea];

		Vec3 c2_local(
			n_in_2.GetX() >= 0.0f ? -b0 : b0,
			n_in_2.GetY() >= 0.0f ? -b1 : b1,
			n_in_2.GetZ() >= 0.0f ? -b2 : b2);
		c2_local.SetComponent(eb, 0.0f);
		const Vec3 c2 = xf2_to_1 * c2_local;
		const Vec3 u2 = xf2_to_1.GetColumn3(eb);
		const float h2 = he2[eb];

		const Vec3 d = c1 - c2;
		const float dot12 = u1.Dot(u2);
		const float denom = 1.0f - dot12 * dot12;
		const float b1_dot = u1.Dot(d);
		const float b2_dot = u2.Dot(d);
		float s = 0.0f, w = 0.0f;
		if (denom > 1.0e-6f)
		{
			const float inv_denom = 1.0f / denom;
			s = Clamp((dot12 * b2_dot - b1_dot) * inv_denom, -h1, h1);
			w = Clamp((b2_dot - dot12 * b1_dot) * inv_denom, -h2, h2);
		}
		point1 = c1 + u1 * s;
		point2 = c2 + u2 * w;
	}

	const Vec3 point1_world = inCenterOfMassTransform1 * point1;
	const Vec3 point2_world = inCenterOfMassTransform1 * point2;
	const Vec3 pen_axis_world = inCenterOfMassTransform1.Multiply3x3(best_n);

	Shape::SupportingFace face1, face2;
	AABox(-he1, he1).GetSupportingFace(-best_n, face1);
	for (Vec3 &v : face1)
		v = inCenterOfMassTransform1 * v;

	AABox(-he2, he2).GetSupportingFace(n_in_2, face2);
	for (Vec3 &v : face2)
		v = inCenterOfMassTransform2 * v;

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mWorldSpaceNormal = pen_axis_world.Normalized();
	outManifold.mPenetrationDepth = penetration_depth;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	ManifoldBetweenTwoFaces(point1_world, point2_world, pen_axis_world, inManifoldTolerance, face1, face2, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	if (outManifold.mRelativeContactPointsOn1.size() > 4)
		PruneContactPoints(outManifold.mWorldSpaceNormal, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	return true;
}

bool BoxShape::sCollideBoxVsBoxDirectQuat(const BoxShape *inBox1, const BoxShape *inBox2, QuatArg inRot1, QuatArg inRot2, Vec3Arg inDeltaPos, float inMaxSeparationDistance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin, Vec3 *ioRelPos, Quat *ioRelRot, bool *ioHasRel)
{
	const Vec3 he1 = inBox1->mHalfExtent;
	const Vec3 he2 = inBox2->mHalfExtent;
	const float max_sep = inMaxSeparationDistance;

	// 0. Fast zero-sqrt upper-bound sphere reject (also rejects NaN positions via !(d_len_sq <= ...))
	const float d_len_sq = inDeltaPos.LengthSq();
	const float r1_sq = he1.LengthSq();
	const float r2_sq = he2.LengthSq();
	const float r_upper_sq = 2.0f * (r1_sq + r2_sq);
	if (!(d_len_sq <= r_upper_sq + max_sep * max_sep + 4.0f * max_sep * max(1.0f, r1_sq + r2_sq)))
	{
		const float r_exact = std::sqrt(r1_sq) + std::sqrt(r2_sq) + max_sep;
		if (!(d_len_sq <= r_exact * r_exact))
		{
			if (outSepMargin != nullptr && d_len_sq >= 0.0f)
			{
				const float m = std::sqrt(d_len_sq) - r_exact;
				if (m > 0.0f)
					*outSepMargin = m;
			}
			return false;
		}
	}

	// PlayForge v7-9: Reuse relative transform from GetContactsFromCache or export it for AddBodyPair
	Vec3 t;
	Quat q_2_to_1;
	if (ioHasRel != nullptr && *ioHasRel)
	{
		t = *ioRelPos;
		q_2_to_1 = *ioRelRot;
	}
	else
	{
		const Quat q1_inv = inRot1.Conjugated();
		t = q1_inv * inDeltaPos;
		q_2_to_1 = q1_inv * inRot2;
		if (ioHasRel != nullptr)
		{
			*ioRelPos = t;
			*ioRelRot = q_2_to_1;
			*ioHasRel = true;
		}
	}
	const Mat44 R = Mat44::sRotation(q_2_to_1);
	const Mat44 RT = R.Transposed3x3();

	const Vec3 r0 = R.GetColumn3(0);
	const Vec3 r1 = R.GetColumn3(1);
	const Vec3 r2 = R.GetColumn3(2);
	const Vec3 row0 = RT.GetColumn3(0);
	const Vec3 row1 = RT.GetColumn3(1);
	const Vec3 row2 = RT.GetColumn3(2);
	const Vec3 arow0 = row0.Abs();
	const Vec3 arow1 = row1.Abs();
	const Vec3 arow2 = row2.Abs();

	const float a0 = he1.GetX(), a1 = he1.GetY(), a2 = he1.GetZ();
	const float b0 = he2.GetX(), b1 = he2.GetY(), b2 = he2.GetZ();
	const Vec3 v_max_sep = Vec3::sReplicate(max_sep);

	// 1. SIMD 3-axis Box 1 face reject (pure SIMD Swizzle splats, zero scalar lane extracts; also rejects NaN rotations via !sLessOrEqual)
	const Vec3 sep_a = t.Abs() - (he1 + he2.Swizzle<SWIZZLE_X, SWIZZLE_X, SWIZZLE_X>() * r0.Abs() + he2.Swizzle<SWIZZLE_Y, SWIZZLE_Y, SWIZZLE_Y>() * r1.Abs() + he2.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Z>() * r2.Abs());
	if (!Vec3::sLessOrEqual(sep_a, v_max_sep).TestAllXYZTrue())
	{
		if (outSepMargin != nullptr)
		{
			const float m = sep_a.ReduceMax() - max_sep;
			if (m > 0.0f)
				*outSepMargin = m;
		}
		return false;
	}

	// 2. SIMD 3-axis Box 2 face reject (zero horizontal dot products, pure SIMD splats, NaN-safe)
	const Vec3 tp_b = t.Swizzle<SWIZZLE_X, SWIZZLE_X, SWIZZLE_X>() * row0 + t.Swizzle<SWIZZLE_Y, SWIZZLE_Y, SWIZZLE_Y>() * row1 + t.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Z>() * row2;
	const Vec3 ext_b = he1.Swizzle<SWIZZLE_X, SWIZZLE_X, SWIZZLE_X>() * arow0 + he1.Swizzle<SWIZZLE_Y, SWIZZLE_Y, SWIZZLE_Y>() * arow1 + he1.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Z>() * arow2;
	const Vec3 sep_b = tp_b.Abs() - (ext_b + he2);
	if (!Vec3::sLessOrEqual(sep_b, v_max_sep).TestAllXYZTrue())
	{
		if (outSepMargin != nullptr)
		{
			const float m = sep_b.ReduceMax() - max_sep;
			if (m > 0.0f)
				*outSepMargin = m;
		}
		return false;
	}
	const float tx = t.GetX(), ty = t.GetY(), tz = t.GetZ();

	const float cr1 = inBox1->mConvexRadius;
	const float cr2 = inBox2->mConvexRadius;
	const float cr_sum = cr1 + cr2;
	if (cr_sum > 0.0f)
	{
		const float thresh = max_sep + cr_sum;
		const float thresh_sq = thresh * thresh;
		const Vec3 v_cr = Vec3::sReplicate(cr_sum);
		const Vec3 d1 = Vec3::sMax(Vec3::sZero(), sep_a + v_cr);
		const float d1_sq = d1.LengthSq();
		if (d1_sq > thresh_sq)
		{
			if (outSepMargin != nullptr)
				*outSepMargin = std::sqrt(d1_sq) - thresh;
			return false;
		}
		const Vec3 d2 = Vec3::sMax(Vec3::sZero(), sep_b + v_cr);
		const float d2_sq = d2.LengthSq();
		if (d2_sq > thresh_sq)
		{
			if (outSepMargin != nullptr)
				*outSepMargin = std::sqrt(d2_sq) - thresh;
			return false;
		}
	}

	// 3. Stage 10A-2: 4-wide SIMD 9-edge cross-axis rejection (3 SIMD groups, 3 branches total)
	const float ia0 = max(0.0f, a0 - cr1), ia1 = max(0.0f, a1 - cr1), ia2 = max(0.0f, a2 - cr1);
	const float ib0 = max(0.0f, b0 - cr2), ib1 = max(0.0f, b1 - cr2), ib2 = max(0.0f, b2 - cr2);
	const float m_thresh = max_sep + cr_sum;
	const Vec4 v_m_thresh_sq = Vec4::sReplicate(m_thresh * m_thresh);
	const Vec4 v_zero = Vec4::sZero();
	const Vec4 v_eps = Vec4::sReplicate(1.0e-4f);

	const Vec4 vrow0(row0, 0.0f), vrow1(row1, 0.0f), vrow2(row2, 0.0f);
	const Vec4 varow0(arow0, 0.0f), varow1(arow1, 0.0f), varow2(arow2, 0.0f);
	const Vec4 v_ib_a(ib1, ib0, ib0, 0.0f);
	const Vec4 v_ib_b(ib2, ib2, ib1, 0.0f);

	// Group 0 (ea = 0, axes 6..8)
	const Vec4 len_sq0 = vrow2 * vrow2 + vrow1 * vrow1;
	const Vec4 tp0 = Vec4::sReplicate(tz) * vrow1 - Vec4::sReplicate(ty) * vrow2;
	const Vec4 ra0 = Vec4::sReplicate(ia1) * varow2 + Vec4::sReplicate(ia2) * varow1;
	const Vec4 rb0 = v_ib_a * varow0.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Y, SWIZZLE_W>() + v_ib_b * varow0.Swizzle<SWIZZLE_Y, SWIZZLE_X, SWIZZLE_X, SWIZZLE_W>();
	const Vec4 num0 = tp0.Abs() - (ra0 + rb0);
	const UVec4 valid0 = Vec4::sGreater(len_sq0, v_eps);
	const UVec4 rej0 = UVec4::sAnd(valid0, UVec4::sAnd(Vec4::sGreater(num0, v_zero), Vec4::sGreater(num0 * num0, v_m_thresh_sq * len_sq0)));
	if (rej0.TestAnyTrue())
	{
		if (outSepMargin != nullptr)
		{
			float best_m = 0.0f;
			for (int j = 0; j < 3; ++j)
				if (len_sq0[j] > 1.0e-4f && num0[j] > 0.0f)
					best_m = max(best_m, num0[j] * PlayForgeFastRsqrt(len_sq0[j]) - m_thresh);
			*outSepMargin = best_m;
		}
		return false;
	}

	// Group 1 (ea = 1, axes 9..11)
	const Vec4 len_sq1 = vrow2 * vrow2 + vrow0 * vrow0;
	const Vec4 tp1 = Vec4::sReplicate(tx) * vrow2 - Vec4::sReplicate(tz) * vrow0;
	const Vec4 ra1 = Vec4::sReplicate(ia0) * varow2 + Vec4::sReplicate(ia2) * varow0;
	const Vec4 rb1 = v_ib_a * varow1.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Y, SWIZZLE_W>() + v_ib_b * varow1.Swizzle<SWIZZLE_Y, SWIZZLE_X, SWIZZLE_X, SWIZZLE_W>();
	const Vec4 num1 = tp1.Abs() - (ra1 + rb1);
	const UVec4 valid1 = Vec4::sGreater(len_sq1, v_eps);
	const UVec4 rej1 = UVec4::sAnd(valid1, UVec4::sAnd(Vec4::sGreater(num1, v_zero), Vec4::sGreater(num1 * num1, v_m_thresh_sq * len_sq1)));
	if (rej1.TestAnyTrue())
	{
		if (outSepMargin != nullptr)
		{
			float best_m = 0.0f;
			for (int j = 0; j < 3; ++j)
				if (len_sq1[j] > 1.0e-4f && num1[j] > 0.0f)
					best_m = max(best_m, num1[j] * PlayForgeFastRsqrt(len_sq1[j]) - m_thresh);
			*outSepMargin = best_m;
		}
		return false;
	}

	// Group 2 (ea = 2, axes 12..14)
	const Vec4 len_sq2 = vrow1 * vrow1 + vrow0 * vrow0;
	const Vec4 tp2 = Vec4::sReplicate(ty) * vrow0 - Vec4::sReplicate(tx) * vrow1;
	const Vec4 ra2 = Vec4::sReplicate(ia0) * varow1 + Vec4::sReplicate(ia1) * varow0;
	const Vec4 rb2 = v_ib_a * varow2.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Y, SWIZZLE_W>() + v_ib_b * varow2.Swizzle<SWIZZLE_Y, SWIZZLE_X, SWIZZLE_X, SWIZZLE_W>();
	const Vec4 num2 = tp2.Abs() - (ra2 + rb2);
	const UVec4 valid2 = Vec4::sGreater(len_sq2, v_eps);
	const UVec4 rej2 = UVec4::sAnd(valid2, UVec4::sAnd(Vec4::sGreater(num2, v_zero), Vec4::sGreater(num2 * num2, v_m_thresh_sq * len_sq2)));
	if (rej2.TestAnyTrue())
	{
		if (outSepMargin != nullptr)
		{
			float best_m = 0.0f;
			for (int j = 0; j < 3; ++j)
				if (len_sq2[j] > 1.0e-4f && num2[j] > 0.0f)
					best_m = max(best_m, num2[j] * PlayForgeFastRsqrt(len_sq2[j]) - m_thresh);
			*outSepMargin = best_m;
		}
		return false;
	}

	// HIT! Find best separating axis among 6 faces + 9 edges (exact stock hit manifold preserved)
	const float sep0 = sep_a.GetX(), sep1 = sep_a.GetY(), sep2 = sep_a.GetZ();
	const float sep3 = sep_b.GetX(), sep4 = sep_b.GetY(), sep5 = sep_b.GetZ();
	const float tp3 = tp_b.GetX(), tp4 = tp_b.GetY(), tp5 = tp_b.GetZ();

	float best_sep = sep0;
	int best_axis = 0;
	Vec3 best_n(tx >= 0.0f ? 1.0f : -1.0f, 0.0f, 0.0f);
	if (sep1 > best_sep) { best_sep = sep1; best_axis = 1; best_n = Vec3(0.0f, ty >= 0.0f ? 1.0f : -1.0f, 0.0f); }
	if (sep2 > best_sep) { best_sep = sep2; best_axis = 2; best_n = Vec3(0.0f, 0.0f, tz >= 0.0f ? 1.0f : -1.0f); }
	if (sep3 > best_sep) { best_sep = sep3; best_axis = 3; best_n = tp3 >= 0.0f ? r0 : -r0; }
	if (sep4 > best_sep) { best_sep = sep4; best_axis = 4; best_n = tp4 >= 0.0f ? r1 : -r1; }
	if (sep5 > best_sep) { best_sep = sep5; best_axis = 5; best_n = tp5 >= 0.0f ? r2 : -r2; }

	float best_edge_sep = best_sep + 0.001f + 0.05f * std::fabs(best_sep);
	// PlayForge v7-8: Vectorized 3-lane SIMD candidate filter per edge group (skips all 9 scalar edge iterations on 90%+ of face-face hits)
	auto refine_edge_group = [&](int base_id, const Vec4 &inLenSq, const Vec4 &inNum, const Vec4 &inTp, const UVec4 &inValid, int ea) {
		const float e_thresh = best_edge_sep + cr_sum;
		const Vec4 v_eth2 = Vec4::sReplicate(e_thresh * e_thresh) * inLenSq;
		const Vec4 v_num2 = inNum * inNum;
		const UVec4 cand = (e_thresh >= 0.0f)
			? UVec4::sAnd(inValid, UVec4::sAnd(Vec4::sGreater(inNum, v_zero), Vec4::sGreater(v_num2, v_eth2)))
			: UVec4::sAnd(inValid, UVec4::sOr(Vec4::sGreaterOrEqual(inNum, v_zero), Vec4::sLess(v_num2, v_eth2)));
		if (!cand.TestAnyTrue())
			return;
		for (int j = 0; j < 3; ++j)
		{
			const float lsq = inLenSq[j];
			if (lsq <= 1.0e-4f)
				continue;
			const float nval = inNum[j];
			const float cur_eth = best_edge_sep + cr_sum;
			if (cur_eth >= 0.0f)
			{
				if (nval <= 0.0f || nval * nval <= cur_eth * cur_eth * lsq)
					continue;
			}
			else if (nval < 0.0f && nval * nval >= cur_eth * cur_eth * lsq)
			{
				continue;
			}
			const float inv_len = PlayForgeFastRsqrt(lsq);
			const float sep = nval * inv_len - cr_sum;
			if (sep > best_edge_sep)
			{
				best_edge_sep = sep;
				best_sep = sep;
				best_axis = base_id + j;
				const float s = inTp[j] >= 0.0f ? inv_len : -inv_len;
				if (ea == 0)
					best_n = Vec3(0.0f, -vrow2[j] * s, vrow1[j] * s);
				else if (ea == 1)
					best_n = Vec3(vrow2[j] * s, 0.0f, -vrow0[j] * s);
				else
					best_n = Vec3(-vrow1[j] * s, vrow0[j] * s, 0.0f);
			}
		}
	};
	refine_edge_group(6, len_sq0, num0, tp0, valid0, 0);
	refine_edge_group(9, len_sq1, num1, tp1, valid1, 1);
	refine_edge_group(12, len_sq2, num2, tp2, valid2, 2);

	if (!(best_sep <= max_sep))
	{
		if (outSepMargin != nullptr)
		{
			const float m = best_sep - max_sep;
			if (m > 0.0f)
				*outSepMargin = m;
		}
		return false;
	}

	// HIT! Only now build world transforms & generate manifold
	const float penetration_depth = -best_sep;
	const Vec3 n_in_2 = RT.Multiply3x3(best_n);

	// Stage 11C / PlayForge v7-15: Register-resident 2D (u, v, w) axis-aligned rectangle clipping for face hits (best_axis < 6).
	// Zero dynamic Vec3[runtime_idx] stack spills, zero 2KB SupportingFace stack, shared UV world-space point emission!
	if (best_axis < 6 && (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 4) != 0)
	{
		struct BoxClipPt { float u, v, w; };
		auto clip_u = [](const BoxClipPt *inPts, int inN, BoxClipPt *outPts, float limit, bool keep_le) -> int {
			if (inN <= 0)
				return 0;
			int outN = 0;
			BoxClipPt prev = inPts[inN - 1];
			float d_prev = keep_le ? (limit - prev.u) : (prev.u - limit);
			for (int i = 0; i < inN; ++i)
			{
				const BoxClipPt curr = inPts[i];
				const float d_curr = keep_le ? (limit - curr.u) : (curr.u - limit);
				if (d_prev >= 0.0f)
				{
					if (d_curr >= 0.0f)
					{
						if (outN < 8) outPts[outN++] = curr;
					}
					else
					{
						const float f = d_prev / (d_prev - d_curr);
						if (outN < 8) outPts[outN++] = { limit, prev.v + (curr.v - prev.v) * f, prev.w + (curr.w - prev.w) * f };
					}
				}
				else if (d_curr >= 0.0f)
				{
					const float f = d_prev / (d_prev - d_curr);
					if (outN < 8) outPts[outN++] = { limit, prev.v + (curr.v - prev.v) * f, prev.w + (curr.w - prev.w) * f };
					if (outN < 8) outPts[outN++] = curr;
				}
				prev = curr;
				d_prev = d_curr;
			}
			return outN;
		};
		auto clip_v = [](const BoxClipPt *inPts, int inN, BoxClipPt *outPts, float limit, bool keep_le) -> int {
			if (inN <= 0)
				return 0;
			int outN = 0;
			BoxClipPt prev = inPts[inN - 1];
			float d_prev = keep_le ? (limit - prev.v) : (prev.v - limit);
			for (int i = 0; i < inN; ++i)
			{
				const BoxClipPt curr = inPts[i];
				const float d_curr = keep_le ? (limit - curr.v) : (curr.v - limit);
				if (d_prev >= 0.0f)
				{
					if (d_curr >= 0.0f)
					{
						if (outN < 8) outPts[outN++] = curr;
					}
					else
					{
						const float f = d_prev / (d_prev - d_curr);
						if (outN < 8) outPts[outN++] = { prev.u + (curr.u - prev.u) * f, limit, prev.w + (curr.w - prev.w) * f };
					}
				}
				else if (d_curr >= 0.0f)
				{
					const float f = d_prev / (d_prev - d_curr);
					if (outN < 8) outPts[outN++] = { prev.u + (curr.u - prev.u) * f, limit, prev.w + (curr.w - prev.w) * f };
					if (outN < 8) outPts[outN++] = curr;
				}
				prev = curr;
				d_prev = d_curr;
			}
			return outN;
		};

		const bool ref_is_1 = (best_axis < 3);
		const int ax = ref_is_1 ? best_axis : (best_axis - 3);
		const Vec3 ref_he = ref_is_1 ? he1 : he2;
		const Vec3 ref_dir = ref_is_1 ? best_n : n_in_2;
		float ref_he_ax, ru, rv, ref_dir_ax;
		if (ax == 0)      { ref_he_ax = ref_he.GetX(); ru = ref_he.GetY(); rv = ref_he.GetZ(); ref_dir_ax = ref_dir.GetX(); }
		else if (ax == 1) { ref_he_ax = ref_he.GetY(); ru = ref_he.GetZ(); rv = ref_he.GetX(); ref_dir_ax = ref_dir.GetY(); }
		else              { ref_he_ax = ref_he.GetZ(); ru = ref_he.GetX(); rv = ref_he.GetY(); ref_dir_ax = ref_dir.GetZ(); }
		const float ref_sign = ref_is_1 ? (ref_dir_ax >= 0.0f ? 1.0f : -1.0f) : (ref_dir_ax >= 0.0f ? -1.0f : 1.0f);

		Vec3 c_inc, e1, e2;
		if (ref_is_1)
		{
			const float nx = n_in_2.GetX(), ny = n_in_2.GetY(), nz = n_in_2.GetZ();
			const float ax0 = std::fabs(nx), ax1 = std::fabs(ny), ax2 = std::fabs(nz);
			if (ax0 >= ax1 && ax0 >= ax2)
			{
				c_inc = t + r0 * (nx >= 0.0f ? -b0 : b0);
				e1 = r1 * b1;
				e2 = r2 * b2;
			}
			else if (ax1 >= ax2)
			{
				c_inc = t + r1 * (ny >= 0.0f ? -b1 : b1);
				e1 = r2 * b2;
				e2 = r0 * b0;
			}
			else
			{
				c_inc = t + r2 * (nz >= 0.0f ? -b2 : b2);
				e1 = r0 * b0;
				e2 = r1 * b1;
			}
		}
		else
		{
			const float nx = best_n.GetX(), ny = best_n.GetY(), nz = best_n.GetZ();
			const float ax0 = std::fabs(nx), ax1 = std::fabs(ny), ax2 = std::fabs(nz);
			const Vec3 t_1_in_2 = -tp_b;
			if (ax0 >= ax1 && ax0 >= ax2)
			{
				c_inc = t_1_in_2 + row0 * (nx >= 0.0f ? a0 : -a0);
				e1 = row1 * a1;
				e2 = row2 * a2;
			}
			else if (ax1 >= ax2)
			{
				c_inc = t_1_in_2 + row1 * (ny >= 0.0f ? a1 : -a1);
				e1 = row2 * a2;
				e2 = row0 * a0;
			}
			else
			{
				c_inc = t_1_in_2 + row2 * (nz >= 0.0f ? a2 : -a2);
				e1 = row0 * a0;
				e2 = row1 * a1;
			}
		}

		// Extract 2D (u, v) + normal-axis (w) components directly into FP registers (zero Vec3[] stack spill!)
		float cu, cv, cw, e1u, e1v, e1w, e2u, e2v, e2w;
		if (ax == 0)
		{
			cu = c_inc.GetY(); cv = c_inc.GetZ(); cw = c_inc.GetX();
			e1u = e1.GetY();   e1v = e1.GetZ();   e1w = e1.GetX();
			e2u = e2.GetY();   e2v = e2.GetZ();   e2w = e2.GetX();
		}
		else if (ax == 1)
		{
			cu = c_inc.GetZ(); cv = c_inc.GetX(); cw = c_inc.GetY();
			e1u = e1.GetZ();   e1v = e1.GetX();   e1w = e1.GetY();
			e2u = e2.GetZ();   e2v = e2.GetX();   e2w = e2.GetY();
		}
		else
		{
			cu = c_inc.GetX(); cv = c_inc.GetY(); cw = c_inc.GetZ();
			e1u = e1.GetX();   e1v = e1.GetY();   e1w = e1.GetZ();
			e2u = e2.GetX();   e2v = e2.GetY();   e2w = e2.GetZ();
		}

		BoxClipPt polyA[8], polyB[8];
		polyA[0] = { cu - e1u - e2u, cv - e1v - e2v, cw - e1w - e2w };
		polyA[1] = { cu + e1u - e2u, cv + e1v - e2v, cw + e1w - e2w };
		polyA[2] = { cu + e1u + e2u, cv + e1v + e2v, cw + e1w + e2w };
		polyA[3] = { cu - e1u + e2u, cv - e1v + e2v, cw - e1w + e2w };

		// Trivial-accept min/max check per plane skips Sutherland-Hodgman loops & divisions on aligned stacked boxes
		int n = 4;
		BoxClipPt *src = polyA;
		BoxClipPt *dst = polyB;
		const float ext_u = std::fabs(e1u) + std::fabs(e2u);
		const float ext_v = std::fabs(e1v) + std::fabs(e2v);
		if (cu + ext_u > ru)  { n = clip_u(src, n, dst, ru, true);   std::swap(src, dst); }
		if (cu - ext_u < -ru) { n = clip_u(src, n, dst, -ru, false); std::swap(src, dst); }
		if (cv + ext_v > rv)  { n = clip_v(src, n, dst, rv, true);   std::swap(src, dst); }
		if (cv - ext_v < -rv) { n = clip_v(src, n, dst, -rv, false); std::swap(src, dst); }

		BoxClipPt kept_pts[8];
		float kept_depth[8];
		int kept = 0;
		const float ref_plane_coord = ref_sign * ref_he_ax;
		for (int i = 0; i < n; ++i)
		{
			const float depth = ref_he_ax - ref_sign * src[i].w;
			if (depth >= -inManifoldTolerance)
			{
				kept_pts[kept] = src[i];
				kept_depth[kept] = depth;
				++kept;
			}
		}

		int out_idx[4];
		int out_cnt = 0;
		if (kept <= 4)
		{
			for (int i = 0; i < kept; ++i)
				out_idx[out_cnt++] = i;
		}
		else
		{
			// 2D 4-point quad area + depth reduction (pure FP registers)
			int i0 = 0;
			float best_d = kept_depth[0];
			for (int i = 1; i < kept; ++i)
				if (kept_depth[i] > best_d) { best_d = kept_depth[i]; i0 = i; }

			const float u0 = kept_pts[i0].u, v0 = kept_pts[i0].v;
			int i1 = (i0 == 0) ? 1 : 0;
			float best_dist2 = -1.0f;
			for (int i = 0; i < kept; ++i)
			{
				if (i == i0) continue;
				const float du = kept_pts[i].u - u0, dv = kept_pts[i].v - v0;
				const float d2 = du * du + dv * dv;
				if (d2 > best_dist2) { best_dist2 = d2; i1 = i; }
			}

			const float eu = kept_pts[i1].u - u0, ev = kept_pts[i1].v - v0;
			int i_pos = -1, i_neg = -1;
			float max_pos = 0.0f, max_neg = 0.0f;
			for (int i = 0; i < kept; ++i)
			{
				if (i == i0 || i == i1) continue;
				const float area = eu * (kept_pts[i].v - v0) - ev * (kept_pts[i].u - u0);
				if (area > max_pos) { max_pos = area; i_pos = i; }
				if (-area > max_neg) { max_neg = -area; i_neg = i; }
			}
			out_idx[out_cnt++] = i0;
			out_idx[out_cnt++] = i1;
			if (i_pos >= 0) out_idx[out_cnt++] = i_pos;
			if (i_neg >= 0) out_idx[out_cnt++] = i_neg;
		}

		outManifold.mBaseOffset = inBaseOffset;
		outManifold.mPenetrationDepth = penetration_depth;
		outManifold.mSubShapeID1 = SubShapeID();
		outManifold.mSubShapeID2 = SubShapeID();
		outManifold.mRelativeContactPointsOn1.clear();
		outManifold.mRelativeContactPointsOn2.clear();

		if (out_cnt > 0)
		{
			const Mat44 xf_ref = Mat44::sRotation(ref_is_1 ? inRot1 : inRot2);
			Vec3 col_n, col_u, col_v;
			if (ax == 0)      { col_n = xf_ref.GetColumn3(0); col_u = xf_ref.GetColumn3(1); col_v = xf_ref.GetColumn3(2); }
			else if (ax == 1) { col_n = xf_ref.GetColumn3(1); col_u = xf_ref.GetColumn3(2); col_v = xf_ref.GetColumn3(0); }
			else              { col_n = xf_ref.GetColumn3(2); col_u = xf_ref.GetColumn3(0); col_v = xf_ref.GetColumn3(1); }

			if (ref_is_1)
			{
				outManifold.mWorldSpaceNormal = col_n * ref_sign;
				const Vec3 plane_off = col_n * ref_plane_coord;
				for (int k = 0; k < out_cnt; ++k)
				{
					const BoxClipPt &pt = kept_pts[out_idx[k]];
					const Vec3 uv_w = col_u * pt.u + col_v * pt.v;
					outManifold.mRelativeContactPointsOn1.push_back(uv_w + plane_off);
					outManifold.mRelativeContactPointsOn2.push_back(uv_w + col_n * pt.w);
				}
			}
			else
			{
				outManifold.mWorldSpaceNormal = col_n * (-ref_sign);
				const Vec3 plane_off = inDeltaPos + col_n * ref_plane_coord;
				for (int k = 0; k < out_cnt; ++k)
				{
					const BoxClipPt &pt = kept_pts[out_idx[k]];
					const Vec3 uv_w = col_u * pt.u + col_v * pt.v;
					outManifold.mRelativeContactPointsOn1.push_back(inDeltaPos + uv_w + col_n * pt.w);
					outManifold.mRelativeContactPointsOn2.push_back(uv_w + plane_off);
				}
			}
			return true;
		}
	}

	Mat44 xf2_to_1 = R;
	xf2_to_1.SetTranslation(t);

	Vec3 point1, point2;
	if (best_axis < 3)
	{
		const Vec3 p2_local(
			n_in_2.GetX() >= 0.0f ? -b0 : b0,
			n_in_2.GetY() >= 0.0f ? -b1 : b1,
			n_in_2.GetZ() >= 0.0f ? -b2 : b2);
		point2 = xf2_to_1 * p2_local;
		point1 = point2 + best_n * penetration_depth;
	}
	else if (best_axis < 6)
	{
		point1 = Vec3(
			best_n.GetX() >= 0.0f ? a0 : -a0,
			best_n.GetY() >= 0.0f ? a1 : -a1,
			best_n.GetZ() >= 0.0f ? a2 : -a2);
		point2 = point1 - best_n * penetration_depth;
	}
	else
	{
		const int ea = (best_axis - 6) / 3;
		const int eb = (best_axis - 6) % 3;

		Vec3 c1(
			best_n.GetX() >= 0.0f ? a0 : -a0,
			best_n.GetY() >= 0.0f ? a1 : -a1,
			best_n.GetZ() >= 0.0f ? a2 : -a2);
		c1.SetComponent(ea, 0.0f);
		Vec3 u1 = Vec3::sZero();
		u1.SetComponent(ea, 1.0f);
		const float h1 = he1[ea];

		Vec3 c2_local(
			n_in_2.GetX() >= 0.0f ? -b0 : b0,
			n_in_2.GetY() >= 0.0f ? -b1 : b1,
			n_in_2.GetZ() >= 0.0f ? -b2 : b2);
		c2_local.SetComponent(eb, 0.0f);
		const Vec3 c2 = xf2_to_1 * c2_local;
		const Vec3 u2 = xf2_to_1.GetColumn3(eb);
		const float h2 = he2[eb];

		const Vec3 d = c1 - c2;
		const float dot12 = u1.Dot(u2);
		const float denom = 1.0f - dot12 * dot12;
		const float b1_dot = u1.Dot(d);
		const float b2_dot = u2.Dot(d);
		float s = 0.0f, w = 0.0f;
		if (denom > 1.0e-6f)
		{
			const float inv_denom = 1.0f / denom;
			s = Clamp((dot12 * b2_dot - b1_dot) * inv_denom, -h1, h1);
			w = Clamp((b2_dot - dot12 * b1_dot) * inv_denom, -h2, h2);
		}
		point1 = c1 + u1 * s;
		point2 = c2 + u2 * w;
	}

	const Mat44 transform1 = Mat44::sRotation(inRot1);
	const Mat44 transform2 = Mat44::sRotationTranslation(inRot2, inDeltaPos);
	const Vec3 point1_world = transform1.Multiply3x3(point1);
	const Vec3 point2_world = transform1.Multiply3x3(point2);
	const Vec3 pen_axis_world = transform1.Multiply3x3(best_n);

	Shape::SupportingFace face1, face2;
	AABox(-he1, he1).GetSupportingFace(-best_n, face1);
	for (Vec3 &v : face1)
		v = transform1.Multiply3x3(v);

	AABox(-he2, he2).GetSupportingFace(n_in_2, face2);
	for (Vec3 &v : face2)
		v = transform2 * v;

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mWorldSpaceNormal = pen_axis_world.Normalized();
	outManifold.mPenetrationDepth = penetration_depth;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	ManifoldBetweenTwoFaces(point1_world, point2_world, pen_axis_world, inManifoldTolerance, face1, face2, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	if (outManifold.mRelativeContactPointsOn1.size() > 4)
		PruneContactPoints(outManifold.mWorldSpaceNormal, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	return true;
}

void BoxShape::sRegister()
{
	ShapeFunctions &f = ShapeFunctions::sGet(EShapeSubType::Box);
	f.mConstruct = []() -> Shape * { return new BoxShape; };
	f.mColor = Color::sGreen;

	// Register dedicated analytical 15-axis SAT Box vs Box narrowphase collider
	CollisionDispatch::sRegisterCollideShape(EShapeSubType::Box, EShapeSubType::Box, sCollideBoxVsBox);
}

JPH_NAMESPACE_END
