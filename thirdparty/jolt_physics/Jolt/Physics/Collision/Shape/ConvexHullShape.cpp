// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/ScaleHelpers.h>
#include <Jolt/Physics/Collision/Shape/PolyhedronSubmergedVolumeCalculator.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollidePointResult.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <Jolt/Physics/Collision/ManifoldBetweenTwoFaces.h>
#include <Jolt/Physics/Collision/TransformedShape.h>
#include <Jolt/Physics/Collision/CollideSoftBodyVertexIterator.h>
#include <Jolt/Geometry/ConvexHullBuilder.h>
#include <Jolt/Geometry/ClosestPoint.h>
#include <Jolt/Geometry/EPAPenetrationDepth.h>
#include <Jolt/Geometry/OrientedBox.h>
#include <Jolt/ObjectStream/TypeDeclarations.h>
#include <Jolt/Core/StringTools.h>
#include <Jolt/Core/StreamIn.h>
#include <Jolt/Core/StreamOut.h>
#include <Jolt/Core/UnorderedMap.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>

JPH_NAMESPACE_BEGIN

JPH_IMPLEMENT_SERIALIZABLE_VIRTUAL(ConvexHullShapeSettings)
{
	JPH_ADD_BASE_CLASS(ConvexHullShapeSettings, ConvexShapeSettings)

	JPH_ADD_ATTRIBUTE(ConvexHullShapeSettings, mPoints)
	JPH_ADD_ATTRIBUTE(ConvexHullShapeSettings, mMaxConvexRadius)
	JPH_ADD_ATTRIBUTE(ConvexHullShapeSettings, mMaxErrorConvexRadius)
	JPH_ADD_ATTRIBUTE(ConvexHullShapeSettings, mHullTolerance)
}

ShapeSettings::ShapeResult ConvexHullShapeSettings::Create() const
{
	if (mCachedResult.IsEmpty())
		Ref<Shape> shape = new ConvexHullShape(*this, mCachedResult);
	return mCachedResult;
}

ConvexHullShape::ConvexHullShape(const ConvexHullShapeSettings &inSettings, ShapeResult &outResult) :
	ConvexShape(EShapeSubType::ConvexHull, inSettings, outResult),
	mConvexRadius(inSettings.mMaxConvexRadius)
{
	using BuilderFace = ConvexHullBuilder::Face;
	using Edge = ConvexHullBuilder::Edge;
	using Faces = Array<BuilderFace *>;

	// Check convex radius
	if (mConvexRadius < 0.0f)
	{
		outResult.SetError("Invalid convex radius");
		return;
	}

	// Build convex hull
	const char *error = nullptr;
	ConvexHullBuilder builder(inSettings.mPoints);
	ConvexHullBuilder::EResult result = builder.Initialize(cMaxPointsInHull, inSettings.mHullTolerance, error);
	if (result != ConvexHullBuilder::EResult::Success && result != ConvexHullBuilder::EResult::MaxVerticesReached)
	{
		outResult.SetError(error);
		return;
	}
	const Faces &builder_faces = builder.GetFaces();

	// Check the consistency of the resulting hull if we fully built it
	if (result == ConvexHullBuilder::EResult::Success)
	{
		ConvexHullBuilder::Face *max_error_face;
		float max_error_distance, coplanar_distance;
		int max_error_idx;
		builder.DetermineMaxError(max_error_face, max_error_distance, max_error_idx, coplanar_distance);
		if (max_error_distance > 4.0f * max(coplanar_distance, inSettings.mHullTolerance)) // Coplanar distance could be bigger than the allowed tolerance if the points are far apart
		{
			outResult.SetError(StringFormat("Hull building failed, point %d had an error of %g (relative to tolerance: %g)", max_error_idx, (double)max_error_distance, double(max_error_distance / inSettings.mHullTolerance)));
			return;
		}
	}

	// Calculate center of mass and volume
	builder.GetCenterOfMassAndVolume(mCenterOfMass, mVolume);

	// Calculate covariance matrix
	// See:
	// - Why the inertia tensor is the inertia tensor - Jonathan Blow (http://number-none.com/blow/inertia/deriving_i.html)
	// - How to find the inertia tensor (or other mass properties) of a 3D solid body represented by a triangle mesh (Draft) - Jonathan Blow, Atman J Binstock (http://number-none.com/blow/inertia/bb_inertia.doc)
	Mat44 covariance_canonical(Vec4(1.0f / 60.0f, 1.0f / 120.0f, 1.0f / 120.0f, 0), Vec4(1.0f / 120.0f, 1.0f / 60.0f, 1.0f / 120.0f, 0), Vec4(1.0f / 120.0f, 1.0f / 120.0f, 1.0f / 60.0f, 0), Vec4(0, 0, 0, 1));
	Mat44 covariance_matrix = Mat44::sZero();
	for (BuilderFace *f : builder_faces)
	{
		// Fourth point of the tetrahedron is at the center of mass, we subtract it from the other points so we get a tetrahedron with one vertex at zero
		// The first point on the face will be used to form a triangle fan
		Edge *e = f->mFirstEdge;
		Vec3 v1 = inSettings.mPoints[e->mStartIdx] - mCenterOfMass;

		// Get the 2nd point
		e = e->mNextEdge;
		Vec3 v2 = inSettings.mPoints[e->mStartIdx] - mCenterOfMass;

		// Loop over the triangle fan
		for (e = e->mNextEdge; e != f->mFirstEdge; e = e->mNextEdge)
		{
			Vec3 v3 = inSettings.mPoints[e->mStartIdx] - mCenterOfMass;

			// Affine transform that transforms a unit tetrahedron (with vertices (0, 0, 0), (1, 0, 0), (0, 1, 0) and (0, 0, 1) to this tetrahedron
			Mat44 a(Vec4(v1, 0), Vec4(v2, 0), Vec4(v3, 0), Vec4(0, 0, 0, 1));

			// Calculate covariance matrix for this tetrahedron
			float det_a = a.GetDeterminant3x3();
			Mat44 c = det_a * (a * covariance_canonical * a.Transposed());

			// Add it
			covariance_matrix += c;

			// Prepare for next triangle
			v2 = v3;
		}
	}

	// Calculate inertia matrix assuming density is 1, note that element (3, 3) is garbage
	mInertia = Mat44::sIdentity() * (covariance_matrix(0, 0) + covariance_matrix(1, 1) + covariance_matrix(2, 2)) - covariance_matrix;

	// Convert polygons from the builder to our internal representation
	using VtxMap = UnorderedMap<int, uint8>;
	VtxMap vertex_map;
	vertex_map.reserve(VtxMap::size_type(inSettings.mPoints.size()));
	for (BuilderFace *builder_face : builder_faces)
	{
		// Determine where the vertices go
		JPH_ASSERT(mVertexIdx.size() <= 0xFFFF);
		uint16 first_vertex = (uint16)mVertexIdx.size();
		uint16 num_vertices = 0;

		// Loop over vertices in face
		Edge *edge = builder_face->mFirstEdge;
		do
		{
			// Remap to new index, not all points in the original input set are required to form the hull
			uint8 new_idx;
			int original_idx = edge->mStartIdx;
			VtxMap::iterator m = vertex_map.find(original_idx);
			if (m != vertex_map.end())
			{
				// Found, reuse
				new_idx = m->second;
			}
			else
			{
				// This is a new point
				// Make relative to center of mass
				Vec3 p = inSettings.mPoints[original_idx] - mCenterOfMass;

				// Update local bounds
				mLocalBounds.Encapsulate(p);

				// Add to point list
				JPH_ASSERT(mPoints.size() <= 0xff);
				new_idx = (uint8)mPoints.size();
				mPoints.push_back({ p });
				vertex_map[original_idx] = new_idx;
			}

			// Append to vertex list
			JPH_ASSERT(mVertexIdx.size() < 0xffff);
			mVertexIdx.push_back(new_idx);
			num_vertices++;

			edge = edge->mNextEdge;
		} while (edge != builder_face->mFirstEdge);

		// Add face
		mFaces.push_back({ first_vertex, num_vertices });

		// Add plane
		Plane plane = Plane::sFromPointAndNormal(builder_face->mCentroid - mCenterOfMass, builder_face->mNormal.Normalized());
		mPlanes.push_back(plane);
	}

	// Test if GetSupportFunction can support this many points
	if (mPoints.size() > cMaxPointsInHull)
	{
		outResult.SetError(StringFormat("Internal error: Too many points in hull (%u), max allowed %d", (uint)mPoints.size(), cMaxPointsInHull));
		return;
	}

	for (int p = 0; p < (int)mPoints.size(); ++p)
	{
		// For each point, find faces that use the point
		Array<int> faces;
		for (int f = 0; f < (int)mFaces.size(); ++f)
		{
			const Face &face = mFaces[f];
			for (int v = 0; v < face.mNumVertices; ++v)
				if (mVertexIdx[face.mFirstVertex + v] == p)
				{
					faces.push_back(f);
					break;
				}
		}

		if (faces.size() < 2)
		{
			outResult.SetError("A point must be connected to 2 or more faces!");
			return;
		}

		// Find the 3 normals that form the largest tetrahedron
		// The largest tetrahedron we can get is ((1, 0, 0) x (0, 1, 0)) . (0, 0, 1) = 1, if the volume is only 5% of that,
		// the three vectors are too coplanar and we fall back to using only 2 plane normals
		float biggest_volume = 0.05f;
		int best3[3] = { -1, -1, -1 };

		// When using 2 normals, we get the two with the biggest angle between them with a minimal difference of 1 degree
		// otherwise we fall back to just using 1 plane normal
		float smallest_dot = Cos(DegreesToRadians(1.0f));
		int best2[2] = { -1, -1 };

		for (int face1 = 0; face1 < (int)faces.size(); ++face1)
		{
			Vec3 normal1 = mPlanes[faces[face1]].GetNormal();
			for (int face2 = face1 + 1; face2 < (int)faces.size(); ++face2)
			{
				Vec3 normal2 = mPlanes[faces[face2]].GetNormal();
				Vec3 cross = normal1.Cross(normal2);

				// Determine the 2 face normals that are most apart
				float dot = normal1.Dot(normal2);
				if (dot < smallest_dot)
				{
					smallest_dot = dot;
					best2[0] = faces[face1];
					best2[1] = faces[face2];
				}

				// Determine the 3 face normals that form the largest tetrahedron
				for (int face3 = face2 + 1; face3 < (int)faces.size(); ++face3)
				{
					Vec3 normal3 = mPlanes[faces[face3]].GetNormal();
					float volume = abs(cross.Dot(normal3));
					if (volume > biggest_volume)
					{
						biggest_volume = volume;
						best3[0] = faces[face1];
						best3[1] = faces[face2];
						best3[2] = faces[face3];
					}
				}
			}
		}

		// If we didn't find 3 planes, use 2, if we didn't find 2 use 1
		if (best3[0] != -1)
			faces = { best3[0], best3[1], best3[2] };
		else if (best2[0] != -1)
			faces = { best2[0], best2[1] };
		else
			faces = { faces[0] };

		// Copy the faces to the points buffer
		Point &point = mPoints[p];
		point.mNumFaces = (int)faces.size();
		for (int i = 0; i < (int)faces.size(); ++i)
			point.mFaces[i] = faces[i];
	}

	// If the convex radius is already zero, there's no point in further reducing it
	if (mConvexRadius > 0.0f)
	{
		// Find out how thin the hull is by walking over all planes and checking the thickness of the hull in that direction
		float min_size = FLT_MAX;
		for (const Plane &plane : mPlanes)
		{
			// Take the point that is furthest away from the plane as thickness of this hull
			float max_dist = 0.0f;
			for (const Point &point : mPoints)
			{
				float dist = -plane.SignedDistance(point.mPosition); // Point is always behind plane, so we need to negate
				if (dist > max_dist)
					max_dist = dist;
			}
			min_size = min(min_size, max_dist);
		}

		// We need to fit in 2x the convex radius in min_size, so reduce the convex radius if it's bigger than that
		mConvexRadius = min(mConvexRadius, 0.5f * min_size);
	}

	// Now walk over all points and see if we have to further reduce the convex radius because of sharp edges
	if (mConvexRadius > 0.0f)
	{
		for (const Point &point : mPoints)
			if (point.mNumFaces != 1) // If we have a single face, shifting back is easy and we don't need to reduce the convex radius
			{
				// Get first two planes
				Plane p1 = mPlanes[point.mFaces[0]];
				Plane p2 = mPlanes[point.mFaces[1]];
				Plane p3;
				Vec3 offset_mask;

				if (point.mNumFaces == 3)
				{
					// Get third plane
					p3 = mPlanes[point.mFaces[2]];

					// All 3 planes will be offset by the convex radius
					offset_mask = Vec3::sReplicate(1);
				}
				else
				{
					// Third plane has normal perpendicular to the other two planes and goes through the vertex position
					JPH_ASSERT(point.mNumFaces == 2);
					p3 = Plane::sFromPointAndNormal(point.mPosition, p1.GetNormal().Cross(p2.GetNormal()));

					// Only the first and 2nd plane will be offset, the 3rd plane is only there to guide the intersection point
					offset_mask = Vec3(1, 1, 0);
				}

				// Plane equation: point . normal + constant = 0
				// Offsetting the plane backwards with convex radius r: point . normal + constant + r = 0
				// To find the intersection 'point' of 3 planes we solve:
				// |n1x n1y n1z| |x|     | r + c1 |
				// |n2x n2y n2z| |y| = - | r + c2 | <=> n point = -r (1, 1, 1) - (c1, c2, c3)
				// |n3x n3y n3z| |z|     | r + c3 |
				// Where point = (x, y, z), n1x is the x component of the first plane, c1 = plane constant of plane 1, etc.
				// The relation between how much the intersection point shifts as a function of r is: -r * n^-1 (1, 1, 1) = r * offset
				// Where offset = -n^-1 (1, 1, 1) or -n^-1 (1, 1, 0) in case only the first 2 planes are offset
				// The error that is introduced by a convex radius r is: error = r * |offset| - r
				// So the max convex radius given error is: r = error / (|offset| - 1)
				Mat44 n = Mat44(Vec4(p1.GetNormal(), 0), Vec4(p2.GetNormal(), 0), Vec4(p3.GetNormal(), 0), Vec4(0, 0, 0, 1)).Transposed();
				float det_n = n.GetDeterminant3x3();
				if (det_n == 0.0f)
				{
					// If the determinant is zero, the matrix is not invertible so no solution exists to move the point backwards and we have to choose a convex radius of zero
					mConvexRadius = 0.0f;
					break;
				}
				Mat44 adj_n = n.Adjointed3x3();
				float offset = ((adj_n * offset_mask) / det_n).Length();
				JPH_ASSERT(offset > 1.0f);
				float max_convex_radius = inSettings.mMaxErrorConvexRadius / (offset - 1.0f);
				mConvexRadius = min(mConvexRadius, max_convex_radius);
			}
		}

	// Calculate the inner radius by getting the minimum distance from the origin to the planes of the hull
	mInnerRadius = FLT_MAX;
	for (const Plane &p : mPlanes)
		mInnerRadius = min(mInnerRadius, -p.GetConstant());
	mInnerRadius = max(0.0f, mInnerRadius); // Clamp against zero, this should do nothing as the shape is centered around the center of mass but for flat convex hulls there may be numerical round off issues

	// Stage 6B: Precompute SoA vertex arrays and unscaled shrunk vertices once at creation time
	CacheSupportPoints();

	outResult.Set(this);
}

void ConvexHullShape::CacheSupportPoints()
{
	mPointsSoaX.clear();
	mPointsSoaY.clear();
	mPointsSoaZ.clear();
	mShrunkSoaX.clear();
	mShrunkSoaY.clear();
	mShrunkSoaZ.clear();

	const uint count = uint(mPoints.size());
	if (count == 0)
		return;

	const uint padded = (count + 7u) & ~7u;
	mPointsSoaX.resize(padded);
	mPointsSoaY.resize(padded);
	mPointsSoaZ.resize(padded);
	float max_r_sq = 0.0f;
	for (uint i = 0; i < count; ++i)
	{
		const Vec3 p = mPoints[i].mPosition;
		max_r_sq = max(max_r_sq, p.LengthSq());
		mPointsSoaX[i] = p.GetX();
		mPointsSoaY[i] = p.GetY();
		mPointsSoaZ[i] = p.GetZ();
	}
	mBoundingRadius = sqrt(max_r_sq);

	// Stage 11B: Precompute exact conservative enclosing capsule along best local AABB axis for elongated hulls
	mHasTightCapsule = false;
	if (mBoundingRadius > 1.0e-4f)
	{
		int best_ax = 0;
		float best_r_sq = FLT_MAX;
		float best_c1 = 0.0f, best_c2 = 0.0f;
		for (int ax = 0; ax < 3; ++ax)
		{
			const int o1 = (ax + 1) % 3;
			const int o2 = (ax + 2) % 3;
			const float c1 = 0.5f * (mLocalBounds.mMin[o1] + mLocalBounds.mMax[o1]);
			const float c2 = 0.5f * (mLocalBounds.mMin[o2] + mLocalBounds.mMax[o2]);
			float r_sq = 0.0f;
			for (uint i = 0; i < count; ++i)
			{
				const Vec3 p = mPoints[i].mPosition;
				const float d1 = p[o1] - c1;
				const float d2 = p[o2] - c2;
				r_sq = max(r_sq, d1 * d1 + d2 * d2);
			}
			if (r_sq < best_r_sq)
			{
				best_r_sq = r_sq;
				best_ax = ax;
				best_c1 = c1;
				best_c2 = c2;
			}
		}
		const float r_cap = sqrt(best_r_sq);
		if (r_cap < 0.72f * mBoundingRadius)
		{
			const int o1 = (best_ax + 1) % 3;
			const int o2 = (best_ax + 2) % 3;
			float a_max = FLT_MAX;
			float b_min = -FLT_MAX;
			for (uint i = 0; i < count; ++i)
			{
				const Vec3 p = mPoints[i].mPosition;
				const float d1 = p[o1] - best_c1;
				const float d2 = p[o2] - best_c2;
				const float rem = sqrt(max(0.0f, best_r_sq - (d1 * d1 + d2 * d2)));
				const float z = p[best_ax];
				a_max = min(a_max, z + rem);
				b_min = max(b_min, z - rem);
			}
			if (a_max > b_min)
			{
				const float mid = 0.5f * (a_max + b_min);
				a_max = mid;
				b_min = mid;
			}
			Vec3 center = Vec3::sZero();
			center.SetComponent(o1, best_c1);
			center.SetComponent(o2, best_c2);
			center.SetComponent(best_ax, 0.5f * (a_max + b_min));
			Vec3 axis = Vec3::sZero();
			axis.SetComponent(best_ax, 1.0f);
			mCapsuleCenter = center;
			mCapsuleAxis = axis;
			mCapsuleHalfLen = 0.5f * (b_min - a_max);
			mCapsuleRadius = r_cap + 1.0e-4f;
			mHasTightCapsule = true;
		}
	}
	const Vec3 last_p = mPoints[count - 1].mPosition;
	for (uint i = count; i < padded; ++i)
	{
		mPointsSoaX[i] = last_p.GetX();
		mPointsSoaY[i] = last_p.GetY();
		mPointsSoaZ[i] = last_p.GetZ();
	}

	if (mConvexRadius > 0.0f)
	{
		mShrunkSoaX.resize(padded);
		mShrunkSoaY.resize(padded);
		mShrunkSoaZ.resize(padded);
		Vec3 last_shrunk = Vec3::sZero();
		for (uint i = 0; i < count; ++i)
		{
			const Point &point = mPoints[i];
			Vec3 new_point;
			if (point.mNumFaces == 1)
			{
				new_point = point.mPosition - mPlanes[point.mFaces[0]].GetNormal() * mConvexRadius;
			}
			else
			{
				Plane p1 = mPlanes[point.mFaces[0]].Offset(-mConvexRadius);
				Plane p2 = mPlanes[point.mFaces[1]].Offset(-mConvexRadius);
				Plane p3;
				if (point.mNumFaces == 3)
					p3 = mPlanes[point.mFaces[2]].Offset(-mConvexRadius);
				else
					p3 = Plane::sFromPointAndNormal(point.mPosition, p1.GetNormal().Cross(p2.GetNormal()));
				if (!Plane::sIntersectPlanes(p1, p2, p3, new_point))
					new_point = point.mPosition - p1.GetNormal() * mConvexRadius;
			}
			mShrunkSoaX[i] = new_point.GetX();
			mShrunkSoaY[i] = new_point.GetY();
			mShrunkSoaZ[i] = new_point.GetZ();
			last_shrunk = new_point;
		}
		for (uint i = count; i < padded; ++i)
		{
			mShrunkSoaX[i] = last_shrunk.GetX();
			mShrunkSoaY[i] = last_shrunk.GetY();
			mShrunkSoaZ[i] = last_shrunk.GetZ();
		}
	}

	// PlayForge v7-4: Precompute padded 8-wide SoA face planes for SIMD Hull-Face SAT early-out
	mPlanesSoaNX.clear();
	mPlanesSoaNY.clear();
	mPlanesSoaNZ.clear();
	mPlanesSoaC.clear();
	const uint pcount = uint(mPlanes.size());
	if (pcount > 0)
	{
		const uint ppadded = (pcount + 7u) & ~7u;
		mPlanesSoaNX.resize(ppadded);
		mPlanesSoaNY.resize(ppadded);
		mPlanesSoaNZ.resize(ppadded);
		mPlanesSoaC.resize(ppadded);
		for (uint i = 0; i < pcount; ++i)
		{
			const Vec3 n = mPlanes[i].GetNormal();
			mPlanesSoaNX[i] = n.GetX();
			mPlanesSoaNY[i] = n.GetY();
			mPlanesSoaNZ[i] = n.GetZ();
			mPlanesSoaC[i] = mPlanes[i].GetConstant();
		}
		const Vec3 last_n = mPlanes[pcount - 1].GetNormal();
		const float last_c = mPlanes[pcount - 1].GetConstant();
		for (uint i = pcount; i < ppadded; ++i)
		{
			mPlanesSoaNX[i] = last_n.GetX();
			mPlanesSoaNY[i] = last_n.GetY();
			mPlanesSoaNZ[i] = last_n.GetZ();
			mPlanesSoaC[i] = last_c;
		}
	}
}

MassProperties ConvexHullShape::GetMassProperties() const
{
	MassProperties p;

	float density = GetDensity();

	// Calculate mass
	p.mMass = density * mVolume;

	// Calculate inertia matrix
	p.mInertia = density * mInertia;
	p.mInertia(3, 3) = 1.0f;

	return p;
}

Vec3 ConvexHullShape::GetSurfaceNormal(const SubShapeID &inSubShapeID, Vec3Arg inLocalSurfacePosition) const
{
	JPH_ASSERT(inSubShapeID.IsEmpty(), "Invalid subshape ID");

	const Plane &first_plane = mPlanes[0];
	Vec3 best_normal = first_plane.GetNormal();
	float best_dist = abs(first_plane.SignedDistance(inLocalSurfacePosition));

	// Find the face that has the shortest distance to the surface point
	for (Array<Face>::size_type i = 1; i < mFaces.size(); ++i)
	{
		const Plane &plane = mPlanes[i];
		Vec3 plane_normal = plane.GetNormal();
		float dist = abs(plane.SignedDistance(inLocalSurfacePosition));
		if (dist < best_dist)
		{
			best_dist = dist;
			best_normal = plane_normal;
		}
	}

	return best_normal;
}

class ConvexHullShape::HullNoConvex final : public Support
{
public:
	explicit				HullNoConvex(float inConvexRadius) :
		mConvexRadius(inConvexRadius)
	{
		static_assert(sizeof(HullNoConvex) <= sizeof(SupportBuffer), "Buffer size too small");
		JPH_ASSERT(IsAligned(this, alignof(HullNoConvex)));
	}

	virtual Vec3			GetSupport(Vec3Arg inDirection) const override
	{
		// Find the point with the highest projection on inDirection
		float best_dot = -FLT_MAX;
		Vec3 best_point = Vec3::sZero();

		for (Vec3 point : mPoints)
		{
			// Check if its support is bigger than the current max
			float dot = point.Dot(inDirection);
			if (dot > best_dot)
			{
				best_dot = dot;
				best_point = point;
			}
		}

		return best_point;
	}

	virtual float			GetConvexRadius() const override
	{
		return mConvexRadius;
	}

	using PointsArray = StaticArray<Vec3, cMaxPointsInHull>;

	inline PointsArray &	GetPoints()
	{
		return mPoints;
	}

	const PointsArray &		GetPoints() const
	{
		return mPoints;
	}

private:
	float					mConvexRadius;
	PointsArray				mPoints;
};

static JPH_INLINE Vec3 sFindConvexHullSupportSoA(const float *inX, const float *inY, const float *inZ, uint inPaddedCount, Vec3Arg inDirection)
{
	if (inPaddedCount == 0)
		return Vec3::sZero();

#if defined(JPH_USE_AVX2)
	const __m256 dx = _mm256_set1_ps(inDirection.GetX());
	const __m256 dy = _mm256_set1_ps(inDirection.GetY());
	const __m256 dz = _mm256_set1_ps(inDirection.GetZ());

	auto eval_dot8 = [&](uint inOffset) -> __m256 {
		const __m256 px = _mm256_loadu_ps(inX + inOffset);
		const __m256 py = _mm256_loadu_ps(inY + inOffset);
		const __m256 pz = _mm256_loadu_ps(inZ + inOffset);
	#if defined(JPH_USE_FMADD)
		return _mm256_fmadd_ps(px, dx, _mm256_fmadd_ps(py, dy, _mm256_mul_ps(pz, dz)));
	#else
		return _mm256_add_ps(_mm256_mul_ps(px, dx), _mm256_add_ps(_mm256_mul_ps(py, dy), _mm256_mul_ps(pz, dz)));
	#endif
	};

	auto hmax8_bcast = [](__m256 inV) -> __m256 {
		const __m128 hi = _mm256_extractf128_ps(inV, 1);
		const __m128 m4 = _mm_max_ps(_mm256_castps256_ps128(inV), hi);
		const __m128 m2 = _mm_max_ps(m4, _mm_movehl_ps(m4, m4));
		const __m128 m1 = _mm_max_ss(m2, _mm_shuffle_ps(m2, m2, 1));
		return _mm256_broadcastss_ps(m1);
	};

	// PlayForge v7-15 / v7-28: Zero-stack-spill unrolled in-register argmax for <=8, <=16, <=24, <=32 vertex hulls (bit-exact smallest-index tiebreak)
	if (inPaddedCount == 8u)
	{
		const __m256 d0 = eval_dot8(0u);
		const __m256 vmax = hmax8_bcast(d0);
		const uint mask = uint(_mm256_movemask_ps(_mm256_cmp_ps(d0, vmax, _CMP_EQ_OQ)));
		const uint idx = mask != 0u ? CountTrailingZeros(mask) : 0u;
		return Vec3(inX[idx], inY[idx], inZ[idx]);
	}
	if (inPaddedCount == 16u)
	{
		const __m256 d0 = eval_dot8(0u);
		const __m256 d1 = eval_dot8(8u);
		const __m256 vmax = hmax8_bcast(_mm256_max_ps(d0, d1));
		const uint m0 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d0, vmax, _CMP_EQ_OQ)));
		if (m0 != 0u)
		{
			const uint idx = CountTrailingZeros(m0);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m1 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d1, vmax, _CMP_EQ_OQ)));
		const uint idx = m1 != 0u ? (8u + CountTrailingZeros(m1)) : 0u;
		return Vec3(inX[idx], inY[idx], inZ[idx]);
	}
	if (inPaddedCount == 24u)
	{
		const __m256 d0 = eval_dot8(0u);
		const __m256 d1 = eval_dot8(8u);
		const __m256 d2 = eval_dot8(16u);
		const __m256 vmax = hmax8_bcast(_mm256_max_ps(_mm256_max_ps(d0, d1), d2));
		const uint m0 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d0, vmax, _CMP_EQ_OQ)));
		if (m0 != 0u)
		{
			const uint idx = CountTrailingZeros(m0);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m1 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d1, vmax, _CMP_EQ_OQ)));
		if (m1 != 0u)
		{
			const uint idx = 8u + CountTrailingZeros(m1);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m2 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d2, vmax, _CMP_EQ_OQ)));
		const uint idx = m2 != 0u ? (16u + CountTrailingZeros(m2)) : 0u;
		return Vec3(inX[idx], inY[idx], inZ[idx]);
	}
	if (inPaddedCount == 32u)
	{
		const __m256 d0 = eval_dot8(0u);
		const __m256 d1 = eval_dot8(8u);
		const __m256 d2 = eval_dot8(16u);
		const __m256 d3 = eval_dot8(24u);
		const __m256 vmax = hmax8_bcast(_mm256_max_ps(_mm256_max_ps(d0, d1), _mm256_max_ps(d2, d3)));
		const uint m0 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d0, vmax, _CMP_EQ_OQ)));
		if (m0 != 0u)
		{
			const uint idx = CountTrailingZeros(m0);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m1 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d1, vmax, _CMP_EQ_OQ)));
		if (m1 != 0u)
		{
			const uint idx = 8u + CountTrailingZeros(m1);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m2 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d2, vmax, _CMP_EQ_OQ)));
		if (m2 != 0u)
		{
			const uint idx = 16u + CountTrailingZeros(m2);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m3 = uint(_mm256_movemask_ps(_mm256_cmp_ps(d3, vmax, _CMP_EQ_OQ)));
		const uint idx = m3 != 0u ? (24u + CountTrailingZeros(m3)) : 0u;
		return Vec3(inX[idx], inY[idx], inZ[idx]);
	}

	const __m256i step8 = _mm256_set1_epi32(8);
	__m256i cur_idx = _mm256_setr_epi32(0, 1, 2, 3, 4, 5, 6, 7);
	__m256 best_dot = eval_dot8(0u);
	__m256i best_idx = cur_idx;
	for (uint i = 8u; i < inPaddedCount; i += 8u)
	{
		cur_idx = _mm256_add_epi32(cur_idx, step8);
		const __m256 dot = eval_dot8(i);
		const __m256 gt = _mm256_cmp_ps(dot, best_dot, _CMP_GT_OQ);
		best_dot = _mm256_blendv_ps(best_dot, dot, gt);
		best_idx = _mm256_blendv_epi8(best_idx, cur_idx, _mm256_castps_si256(gt));
	}
	const __m256 vmax = hmax8_bcast(best_dot);
	uint mask = uint(_mm256_movemask_ps(_mm256_cmp_ps(best_dot, vmax, _CMP_EQ_OQ)));
	alignas(32) uint32 idxs[8];
	_mm256_store_si256(reinterpret_cast<__m256i *>(idxs), best_idx);
	if (mask == 0u)
		return Vec3(inX[0], inY[0], inZ[0]);
	uint max_i = idxs[CountTrailingZeros(mask)];
	mask &= mask - 1u;
	while (mask != 0u)
	{
		const uint cand = idxs[CountTrailingZeros(mask)];
		if (cand < max_i)
			max_i = cand;
		mask &= mask - 1u;
	}
	return Vec3(inX[max_i], inY[max_i], inZ[max_i]);
#elif defined(JPH_USE_NEON) && (defined(__aarch64__) || defined(_M_ARM64))
	const Vec4 dx = Vec4::sReplicate(inDirection.GetX());
	const Vec4 dy = Vec4::sReplicate(inDirection.GetY());
	const Vec4 dz = Vec4::sReplicate(inDirection.GetZ());
	static constexpr uint32 cLaneBits[4] = { 1u, 2u, 4u, 8u };
	const uint32x4_t bit_w = vld1q_u32(cLaneBits);

	auto eval_dot4 = [&](uint inOffset) -> Vec4 {
		const Vec4 px = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inX + inOffset));
		const Vec4 py = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inY + inOffset));
		const Vec4 pz = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inZ + inOffset));
		return Vec4::sFusedMultiplyAdd(px, dx, Vec4::sFusedMultiplyAdd(py, dy, pz * dz));
	};

	if (inPaddedCount == 8u)
	{
		const Vec4 d0 = eval_dot4(0u);
		const Vec4 d1 = eval_dot4(4u);
		const float max_d = vmaxvq_f32(vmaxq_f32(d0.mValue, d1.mValue));
		const float32x4_t vmax = vdupq_n_f32(max_d);
		const uint m0 = vaddvq_u32(vandq_u32(vceqq_f32(d0.mValue, vmax), bit_w));
		if (m0 != 0u)
		{
			const uint idx = CountTrailingZeros(m0);
			return Vec3(inX[idx], inY[idx], inZ[idx]);
		}
		const uint m1 = vaddvq_u32(vandq_u32(vceqq_f32(d1.mValue, vmax), bit_w));
		const uint idx = m1 != 0u ? (4u + CountTrailingZeros(m1)) : 0u;
		return Vec3(inX[idx], inY[idx], inZ[idx]);
	}

	const UVec4 step4 = UVec4::sReplicate(4u);
	UVec4 cur_idx(0u, 1u, 2u, 3u);
	Vec4 best_dot = eval_dot4(0u);
	UVec4 best_idx = cur_idx;
	for (uint i = 4u; i < inPaddedCount; i += 4u)
	{
		cur_idx = cur_idx + step4;
		const Vec4 dot = eval_dot4(i);
		const UVec4 gt = Vec4::sGreater(dot, best_dot);
		best_dot = Vec4::sSelect(best_dot, dot, gt);
		best_idx = UVec4::sSelect(best_idx, cur_idx, gt);
	}
	const float max_d = vmaxvq_f32(best_dot.mValue);
	uint mask = vaddvq_u32(vandq_u32(vceqq_f32(best_dot.mValue, vdupq_n_f32(max_d)), bit_w));
	uint32 idxs[4];
	best_idx.StoreInt4(idxs);
	if (mask == 0u)
		return Vec3(inX[0], inY[0], inZ[0]);
	uint max_i = idxs[CountTrailingZeros(mask)];
	mask &= mask - 1u;
	while (mask != 0u)
	{
		const uint cand = idxs[CountTrailingZeros(mask)];
		if (cand < max_i)
			max_i = cand;
		mask &= mask - 1u;
	}
	return Vec3(inX[max_i], inY[max_i], inZ[max_i]);
#else
	const Vec4 dx = Vec4::sReplicate(inDirection.GetX());
	const Vec4 dy = Vec4::sReplicate(inDirection.GetY());
	const Vec4 dz = Vec4::sReplicate(inDirection.GetZ());
	const UVec4 step4 = UVec4::sReplicate(4u);
	UVec4 cur_idx(0u, 1u, 2u, 3u);
	Vec4 best_dot = Vec4::sReplicate(-FLT_MAX);
	UVec4 best_idx = UVec4::sZero();
	for (uint i = 0; i < inPaddedCount; i += 4)
	{
		const Vec4 px = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inX + i));
		const Vec4 py = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inY + i));
		const Vec4 pz = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inZ + i));
		const Vec4 dot = Vec4::sFusedMultiplyAdd(px, dx, Vec4::sFusedMultiplyAdd(py, dy, pz * dz));
		const UVec4 gt = Vec4::sGreater(dot, best_dot);
		best_dot = Vec4::sSelect(best_dot, dot, gt);
		best_idx = UVec4::sSelect(best_idx, cur_idx, gt);
		cur_idx = cur_idx + step4;
	}
	float dots[4];
	uint32 idxs[4];
	best_dot.StoreFloat4(reinterpret_cast<Float4 *>(dots));
	best_idx.StoreInt4(idxs);
	float max_d = dots[0];
	uint32 max_i = idxs[0];
	for (int k = 1; k < 4; ++k)
	{
		if (dots[k] > max_d || (dots[k] == max_d && idxs[k] < max_i))
		{
			max_d = dots[k];
			max_i = idxs[k];
		}
	}
	return Vec3(inX[max_i], inY[max_i], inZ[max_i]);
#endif
}

class ConvexHullShape::HullNoConvexCached final : public Support
{
public:
	explicit				HullNoConvexCached(const ConvexHullShape *inShape) :
		mShape(inShape)
	{
		static_assert(sizeof(HullNoConvexCached) <= sizeof(SupportBuffer), "Buffer size too small");
		JPH_ASSERT(IsAligned(this, alignof(HullNoConvexCached)));
	}

	virtual Vec3			GetSupport(Vec3Arg inDirection) const override
	{
		return sFindConvexHullSupportSoA(
			mShape->mShrunkSoaX.data(),
			mShape->mShrunkSoaY.data(),
			mShape->mShrunkSoaZ.data(),
			uint(mShape->mShrunkSoaX.size()),
			inDirection);
	}

	virtual float			GetConvexRadius() const override
	{
		return mShape->mConvexRadius;
	}

private:
	const ConvexHullShape *	mShape;
};

class ConvexHullShape::HullWithConvex final : public Support
{
public:
	explicit				HullWithConvex(const ConvexHullShape *inShape) :
		mShape(inShape)
	{
		static_assert(sizeof(HullWithConvex) <= sizeof(SupportBuffer), "Buffer size too small");
		JPH_ASSERT(IsAligned(this, alignof(HullWithConvex)));
	}

	virtual Vec3			GetSupport(Vec3Arg inDirection) const override
	{
		if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 2) != 0 && !mShape->mPointsSoaX.empty())
		{
			return sFindConvexHullSupportSoA(
				mShape->mPointsSoaX.data(),
				mShape->mPointsSoaY.data(),
				mShape->mPointsSoaZ.data(),
				uint(mShape->mPointsSoaX.size()),
				inDirection);
		}

		// Find the point with the highest projection on inDirection
		float best_dot = -FLT_MAX;
		Vec3 best_point = Vec3::sZero();

		for (const Point &point : mShape->mPoints)
		{
			// Check if its support is bigger than the current max
			float dot = point.mPosition.Dot(inDirection);
			if (dot > best_dot)
			{
				best_dot = dot;
				best_point = point.mPosition;
			}
		}

		return best_point;
	}

	virtual float			GetConvexRadius() const override
	{
		return 0.0f;
	}

private:
	const ConvexHullShape *	mShape;
};

class ConvexHullShape::HullWithConvexScaled final : public Support
{
public:
							HullWithConvexScaled(const ConvexHullShape *inShape, Vec3Arg inScale) :
		mShape(inShape),
		mScale(inScale)
	{
		static_assert(sizeof(HullWithConvexScaled) <= sizeof(SupportBuffer), "Buffer size too small");
		JPH_ASSERT(IsAligned(this, alignof(HullWithConvexScaled)));
	}

	virtual Vec3			GetSupport(Vec3Arg inDirection) const override
	{
		if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 2) != 0 && !mShape->mPointsSoaX.empty())
		{
			return mScale * sFindConvexHullSupportSoA(
				mShape->mPointsSoaX.data(),
				mShape->mPointsSoaY.data(),
				mShape->mPointsSoaZ.data(),
				uint(mShape->mPointsSoaX.size()),
				mScale * inDirection);
		}

		// Find the point with the highest projection on inDirection
		float best_dot = -FLT_MAX;
		Vec3 best_point = Vec3::sZero();

		for (const Point &point : mShape->mPoints)
		{
			// Calculate scaled position
			Vec3 pos = mScale * point.mPosition;

			// Check if its support is bigger than the current max
			float dot = pos.Dot(inDirection);
			if (dot > best_dot)
			{
				best_dot = dot;
				best_point = pos;
			}
		}

		return best_point;
	}

	virtual float			GetConvexRadius() const override
	{
		return 0.0f;
	}

private:
	const ConvexHullShape *	mShape;
	Vec3					mScale;
};

const ConvexShape::Support *ConvexHullShape::GetSupportFunction(ESupportMode inMode, SupportBuffer &inBuffer, Vec3Arg inScale) const
{
	// If there's no convex radius, we don't need to shrink the hull
	if (mConvexRadius == 0.0f)
	{
		if (ScaleHelpers::IsNotScaled(inScale))
			return new (&inBuffer) HullWithConvex(this);
		else
			return new (&inBuffer) HullWithConvexScaled(this, inScale);
	}

	switch (inMode)
	{
	case ESupportMode::IncludeConvexRadius:
	case ESupportMode::Default:
		if (ScaleHelpers::IsNotScaled(inScale))
			return new (&inBuffer) HullWithConvex(this);
		else
			return new (&inBuffer) HullWithConvexScaled(this, inScale);

	case ESupportMode::ExcludeConvexRadius:
		if (ScaleHelpers::IsNotScaled(inScale))
		{
			// Stage 6B: O(1) cached shrunk-vertex support (zero Plane::sIntersectPlanes, zero 4KB copy)
			if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 2) != 0 && !mShrunkSoaX.empty())
				return new (&inBuffer) HullNoConvexCached(this);

			// Create support function
			HullNoConvex *hull = new (&inBuffer) HullNoConvex(mConvexRadius);
			HullNoConvex::PointsArray &transformed_points = hull->GetPoints();
			JPH_ASSERT(mPoints.size() <= cMaxPointsInHull, "Not enough space, this should have been caught during shape creation!");

			for (const Point &point : mPoints)
			{
				Vec3 new_point;

				if (point.mNumFaces == 1)
				{
					// Simply shift back by the convex radius using our 1 plane
					new_point = point.mPosition - mPlanes[point.mFaces[0]].GetNormal() * mConvexRadius;
				}
				else
				{
					// Get first two planes and offset inwards by convex radius
					Plane p1 = mPlanes[point.mFaces[0]].Offset(-mConvexRadius);
					Plane p2 = mPlanes[point.mFaces[1]].Offset(-mConvexRadius);
					Plane p3;

					if (point.mNumFaces == 3)
					{
						// Get third plane and offset inwards by convex radius
						p3 = mPlanes[point.mFaces[2]].Offset(-mConvexRadius);
					}
					else
					{
						// Third plane has normal perpendicular to the other two planes and goes through the vertex position
						JPH_ASSERT(point.mNumFaces == 2);
						p3 = Plane::sFromPointAndNormal(point.mPosition, p1.GetNormal().Cross(p2.GetNormal()));
					}

					// Find intersection point between the three planes
					if (!Plane::sIntersectPlanes(p1, p2, p3, new_point))
					{
						// Fallback: Just push point back using the first plane
						new_point = point.mPosition - p1.GetNormal() * mConvexRadius;
					}
				}

				// Add point
				transformed_points.push_back(new_point);
			}

			return hull;
		}
		else
		{
			// Calculate scaled convex radius
			float convex_radius = ScaleHelpers::ScaleConvexRadius(mConvexRadius, inScale);

			// Create new support function
			HullNoConvex *hull = new (&inBuffer) HullNoConvex(convex_radius);
			HullNoConvex::PointsArray &transformed_points = hull->GetPoints();
			JPH_ASSERT(mPoints.size() <= cMaxPointsInHull, "Not enough space, this should have been caught during shape creation!");

			// Precalculate inverse scale
			Vec3 inv_scale = inScale.Reciprocal();

			for (const Point &point : mPoints)
			{
				// Calculate scaled position
				Vec3 pos = inScale * point.mPosition;

				// Transform normals for plane 1 with scale
				Vec3 n1 = (inv_scale * mPlanes[point.mFaces[0]].GetNormal()).Normalized();

				Vec3 new_point;

				if (point.mNumFaces == 1)
				{
					// Simply shift back by the convex radius using our 1 plane
					new_point = pos - n1 * convex_radius;
				}
				else
				{
					// Transform normals for plane 2 with scale
					Vec3 n2 = (inv_scale * mPlanes[point.mFaces[1]].GetNormal()).Normalized();

					// Get first two planes and offset inwards by convex radius
					Plane p1 = Plane::sFromPointAndNormal(pos, n1).Offset(-convex_radius);
					Plane p2 = Plane::sFromPointAndNormal(pos, n2).Offset(-convex_radius);
					Plane p3;

					if (point.mNumFaces == 3)
					{
						// Transform last normal with scale
						Vec3 n3 = (inv_scale * mPlanes[point.mFaces[2]].GetNormal()).Normalized();

						// Get third plane and offset inwards by convex radius
						p3 = Plane::sFromPointAndNormal(pos, n3).Offset(-convex_radius);
					}
					else
					{
						// Third plane has normal perpendicular to the other two planes and goes through the vertex position
						JPH_ASSERT(point.mNumFaces == 2);
						p3 = Plane::sFromPointAndNormal(pos, n1.Cross(n2));
					}

					// Find intersection point between the three planes
					if (!Plane::sIntersectPlanes(p1, p2, p3, new_point))
					{
						// Fallback: Just push point back using the first plane
						new_point = pos - n1 * convex_radius;
					}
				}

				// Add point
				transformed_points.push_back(new_point);
			}

			return hull;
		}
	}

	JPH_ASSERT(false);
	return nullptr;
}

static JPH_INLINE uint sFindMinPlaneDotSoA(const float *inNX, const float *inNY, const float *inNZ, uint inNumPlanes, uint inPaddedCount, Vec3Arg inDir);

void ConvexHullShape::GetSupportingFace(const SubShapeID &inSubShapeID, Vec3Arg inDirection, Vec3Arg inScale, Mat44Arg inCenterOfMassTransform, SupportingFace &outVertices) const
{
	JPH_ASSERT(inSubShapeID.IsEmpty(), "Invalid subshape ID");

	int best_face_idx = 0;

	// PlayForge v7-8: Uniform positive scale fast-path (99.9% of calls) — skip per-plane sqrt+div using precomputed unit SoA plane normals
	const float sx = inScale.GetX(), sy = inScale.GetY(), sz = inScale.GetZ();
	if (sx > 0.0f && abs(sx - sy) <= 1.0e-5f * sx && abs(sx - sz) <= 1.0e-5f * sx && !mPlanesSoaNX.empty())
	{
		best_face_idx = (int)sFindMinPlaneDotSoA(mPlanesSoaNX.data(), mPlanesSoaNY.data(), mPlanesSoaNZ.data(), uint(mPlanes.size()), uint(mPlanesSoaNX.size()), inDirection);
	}
	else
	{
		Vec3 inv_scale = inScale.Reciprocal();
		Vec3 plane0_normal = inv_scale * mPlanes[0].GetNormal();
		float best_dot = plane0_normal.Dot(inDirection) / plane0_normal.Length();

		for (Array<Plane>::size_type i = 1; i < mPlanes.size(); ++i)
		{
			Vec3 plane_normal = inv_scale * mPlanes[i].GetNormal();
			float dot = plane_normal.Dot(inDirection) / plane_normal.Length();
			if (dot < best_dot)
			{
				best_dot = dot;
				best_face_idx = (int)i;
			}
		}
	}

	// Get vertices
	const Face &best_face = mFaces[best_face_idx];
	const uint8 *first_vtx = mVertexIdx.data() + best_face.mFirstVertex;
	const uint8 *end_vtx = first_vtx + best_face.mNumVertices;

	// If we have more than 1/2 the capacity of outVertices worth of vertices, we start skipping vertices (note we can't fill the buffer completely since extra edges will be generated by clipping).
	// TODO: This really needs a better algorithm to determine which vertices are important!
	int max_vertices_to_return = outVertices.capacity() / 2;
	int delta_vtx = (int(best_face.mNumVertices) + max_vertices_to_return) / max_vertices_to_return;

	// Calculate transform with scale
	Mat44 transform = inCenterOfMassTransform.PreScaled(inScale);

	if (ScaleHelpers::IsInsideOut(inScale))
	{
		// Flip winding of supporting face
		for (const uint8 *v = end_vtx - 1; v >= first_vtx; v -= delta_vtx)
			outVertices.push_back(transform * mPoints[*v].mPosition);
	}
	else
	{
		// Normal winding of supporting face
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			outVertices.push_back(transform * mPoints[*v].mPosition);
	}
}

void ConvexHullShape::GetSubmergedVolume(Mat44Arg inCenterOfMassTransform, Vec3Arg inScale, const Plane &inSurface, float &outTotalVolume, float &outSubmergedVolume, Vec3 &outCenterOfBuoyancy JPH_IF_DEBUG_RENDERER(, RVec3Arg inBaseOffset)) const
{
	// Trivially calculate total volume
	Vec3 abs_scale = inScale.Abs();
	outTotalVolume = mVolume * abs_scale.GetX() * abs_scale.GetY() * abs_scale.GetZ();

	// Check if shape has been scaled inside out
	bool is_inside_out = ScaleHelpers::IsInsideOut(inScale);

	// Convert the points to world space and determine the distance to the surface
	int num_points = int(mPoints.size());
	PolyhedronSubmergedVolumeCalculator::Point *buffer = (PolyhedronSubmergedVolumeCalculator::Point *)JPH_STACK_ALLOC(num_points * sizeof(PolyhedronSubmergedVolumeCalculator::Point));
	PolyhedronSubmergedVolumeCalculator submerged_vol_calc(inCenterOfMassTransform * Mat44::sScale(inScale), &mPoints[0].mPosition, sizeof(Point), num_points, inSurface, buffer JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	if (submerged_vol_calc.AreAllAbove())
	{
		// We're above the water
		outSubmergedVolume = 0.0f;
		outCenterOfBuoyancy = Vec3::sZero();
	}
	else if (submerged_vol_calc.AreAllBelow())
	{
		// We're fully submerged
		outSubmergedVolume = outTotalVolume;
		outCenterOfBuoyancy = inCenterOfMassTransform.GetTranslation();
	}
	else
	{
		// Calculate submerged volume
		int reference_point_idx = submerged_vol_calc.GetReferencePointIdx();
		for (const Face &f : mFaces)
		{
			const uint8 *first_vtx = mVertexIdx.data() + f.mFirstVertex;
			const uint8 *end_vtx = first_vtx + f.mNumVertices;

			// If any of the vertices of this face are the reference point, the volume will be zero so we can skip this face
			bool degenerate = false;
			for (const uint8 *v = first_vtx; v < end_vtx; ++v)
				if (*v == reference_point_idx)
				{
					degenerate = true;
					break;
				}
			if (degenerate)
				continue;

			// Triangulate the face
			int i1 = *first_vtx;
			if (is_inside_out)
			{
				// Reverse winding
				for (const uint8 *v = first_vtx + 2; v < end_vtx; ++v)
				{
					int i2 = *(v - 1);
					int i3 = *v;
					submerged_vol_calc.AddFace(i1, i3, i2);
				}
			}
			else
			{
				// Normal winding
				for (const uint8 *v = first_vtx + 2; v < end_vtx; ++v)
				{
					int i2 = *(v - 1);
					int i3 = *v;
					submerged_vol_calc.AddFace(i1, i2, i3);
				}
			}
		}

		// Get the results
		submerged_vol_calc.GetResult(outSubmergedVolume, outCenterOfBuoyancy);
	}

#ifdef JPH_DEBUG_RENDERER
	// Draw center of buoyancy
	if (sDrawSubmergedVolumes)
		DebugRenderer::sInstance->DrawWireSphere(inBaseOffset + outCenterOfBuoyancy, 0.05f, Color::sRed, 1);
#endif // JPH_DEBUG_RENDERER
}

#ifdef JPH_DEBUG_RENDERER
void ConvexHullShape::Draw(DebugRenderer *inRenderer, RMat44Arg inCenterOfMassTransform, Vec3Arg inScale, ColorArg inColor, bool inUseMaterialColors, bool inDrawWireframe) const
{
	if (mGeometry == nullptr)
	{
		Array<DebugRenderer::Triangle> triangles;
		for (const Face &f : mFaces)
		{
			const uint8 *first_vtx = mVertexIdx.data() + f.mFirstVertex;
			const uint8 *end_vtx = first_vtx + f.mNumVertices;

			// Draw first triangle of polygon
			Vec3 v0 = mPoints[first_vtx[0]].mPosition;
			Vec3 v1 = mPoints[first_vtx[1]].mPosition;
			Vec3 v2 = mPoints[first_vtx[2]].mPosition;
			Vec3 uv_direction = (v1 - v0).Normalized();
			triangles.push_back({ v0, v1, v2, Color::sWhite, v0, uv_direction });

			// Draw any other triangles in this polygon
			for (const uint8 *v = first_vtx + 3; v < end_vtx; ++v)
				triangles.push_back({ v0, mPoints[*(v - 1)].mPosition, mPoints[*v].mPosition, Color::sWhite, v0, uv_direction });
		}
		mGeometry = new DebugRenderer::Geometry(inRenderer->CreateTriangleBatch(triangles), GetLocalBounds());
	}

	// Test if the shape is scaled inside out
	DebugRenderer::ECullMode cull_mode = ScaleHelpers::IsInsideOut(inScale)? DebugRenderer::ECullMode::CullFrontFace : DebugRenderer::ECullMode::CullBackFace;

	// Determine the draw mode
	DebugRenderer::EDrawMode draw_mode = inDrawWireframe? DebugRenderer::EDrawMode::Wireframe : DebugRenderer::EDrawMode::Solid;

	// Draw the geometry
	Color color = inUseMaterialColors? GetMaterial()->GetDebugColor() : inColor;
	RMat44 transform = inCenterOfMassTransform.PreScaled(inScale);
	inRenderer->DrawGeometry(transform, color, mGeometry, cull_mode, DebugRenderer::ECastShadow::On, draw_mode);

	// Draw the outline if requested
	if (sDrawFaceOutlines)
		for (const Face &f : mFaces)
		{
			const uint8 *first_vtx = mVertexIdx.data() + f.mFirstVertex;
			const uint8 *end_vtx = first_vtx + f.mNumVertices;

			// Draw edges of face
			inRenderer->DrawLine(transform * mPoints[*(end_vtx - 1)].mPosition, transform * mPoints[*first_vtx].mPosition, Color::sGrey);
			for (const uint8 *v = first_vtx + 1; v < end_vtx; ++v)
				inRenderer->DrawLine(transform * mPoints[*(v - 1)].mPosition, transform * mPoints[*v].mPosition, Color::sGrey);
		}
}

void ConvexHullShape::DrawShrunkShape(DebugRenderer *inRenderer, RMat44Arg inCenterOfMassTransform, Vec3Arg inScale) const
{
	// Get the shrunk points
	SupportBuffer buffer;
	const HullNoConvex *support = mConvexRadius > 0.0f? static_cast<const HullNoConvex *>(GetSupportFunction(ESupportMode::ExcludeConvexRadius, buffer, inScale)) : nullptr;

	RMat44 transform = inCenterOfMassTransform * Mat44::sScale(inScale);

	for (int p = 0; p < (int)mPoints.size(); ++p)
	{
		const Point &point = mPoints[p];
		RVec3 position = transform * point.mPosition;
		RVec3 shrunk_point = support != nullptr? transform * support->GetPoints()[p] : position;

		// Draw difference between shrunk position and position
		inRenderer->DrawLine(position, shrunk_point, Color::sGreen);

		// Draw face normals that are contributing
		for (int i = 0; i < point.mNumFaces; ++i)
			inRenderer->DrawLine(position, position + 0.1f * mPlanes[point.mFaces[i]].GetNormal(), Color::sYellow);

		// Draw point index
		inRenderer->DrawText3D(position, ConvertToString(p), Color::sWhite, 0.1f);
	}
}
#endif // JPH_DEBUG_RENDERER

bool ConvexHullShape::CastRayHelper(const RayCast &inRay, float &outMinFraction, float &outMaxFraction) const
{
	if (mFaces.size() == 2)
	{
		// If we have only 2 faces, we're a flat convex hull and we need to test edges instead of planes

		// Check if plane is parallel to ray
		const Plane &p = mPlanes.front();
		Vec3 plane_normal = p.GetNormal();
		float direction_projection = inRay.mDirection.Dot(plane_normal);
		if (abs(direction_projection) >= 1.0e-12f)
		{
			// Calculate intersection point
			float distance_to_plane = inRay.mOrigin.Dot(plane_normal) + p.GetConstant();
			float fraction = -distance_to_plane / direction_projection;
			if (fraction < 0.0f || fraction > 1.0f)
			{
				// Does not hit plane, no hit
				outMinFraction = 0.0f;
				outMaxFraction = 1.0f + FLT_EPSILON;
				return false;
			}
			Vec3 intersection_point = inRay.mOrigin + fraction * inRay.mDirection;

			// Test all edges to see if point is inside polygon
			const Face &f = mFaces.front();
			const uint8 *first_vtx = mVertexIdx.data() + f.mFirstVertex;
			const uint8 *end_vtx = first_vtx + f.mNumVertices;
			Vec3 p1 = mPoints[*end_vtx].mPosition;
			for (const uint8 *v = first_vtx; v < end_vtx; ++v)
			{
				Vec3 p2 = mPoints[*v].mPosition;
				if ((p2 - p1).Cross(intersection_point - p1).Dot(plane_normal) < 0.0f)
				{
					// Outside polygon, no hit
					outMinFraction = 0.0f;
					outMaxFraction = 1.0f + FLT_EPSILON;
					return false;
				}
				p1 = p2;
			}

			// Inside polygon, a hit
			outMinFraction = fraction;
			outMaxFraction = fraction;
			return true;
		}
		else
		{
			// Parallel ray doesn't hit
			outMinFraction = 0.0f;
			outMaxFraction = 1.0f + FLT_EPSILON;
			return false;
		}
	}
	else
	{
		// Clip ray against all planes
		int fractions_set = 0;
		bool all_inside = true;
		float min_fraction = 0.0f, max_fraction = 1.0f + FLT_EPSILON;
		for (const Plane &p : mPlanes)
		{
			// Check if the ray origin is behind this plane
			Vec3 plane_normal = p.GetNormal();
			float distance_to_plane = inRay.mOrigin.Dot(plane_normal) + p.GetConstant();
			bool is_outside = distance_to_plane > 0.0f;
			all_inside &= !is_outside;

			// Check if plane is parallel to ray
			float direction_projection = inRay.mDirection.Dot(plane_normal);
			if (abs(direction_projection) >= 1.0e-12f)
			{
				// Get intersection fraction between ray and plane
				float fraction = -distance_to_plane / direction_projection;

				// Update interval of ray that is inside the hull
				if (direction_projection < 0.0f)
				{
					min_fraction = max(fraction, min_fraction);
					fractions_set |= 1;
				}
				else
				{
					max_fraction = min(fraction, max_fraction);
					fractions_set |= 2;
				}
			}
			else if (is_outside)
				return false; // Outside the plane and parallel, no hit!
		}

		// Test if both min and max have been set
		if (fractions_set == 3)
		{
			// Output fractions
			outMinFraction = min_fraction;
			outMaxFraction = max_fraction;

			// Test if the infinite ray intersects with the hull (the length will be checked later)
			return min_fraction <= max_fraction && max_fraction >= 0.0f;
		}
		else
		{
			// Degenerate case, either the ray is parallel to all planes or the ray has zero length
			outMinFraction = 0.0f;
			outMaxFraction = 1.0f + FLT_EPSILON;

			// Return if the origin is inside the hull
			return all_inside;
		}
	}
}

bool ConvexHullShape::CastRay(const RayCast &inRay, const SubShapeIDCreator &inSubShapeIDCreator, RayCastResult &ioHit) const
{
	// Determine if ray hits the shape
	float min_fraction, max_fraction;
	if (CastRayHelper(inRay, min_fraction, max_fraction)
		&& min_fraction < ioHit.mFraction) // Check if this is a closer hit
	{
		// Better hit than the current hit
		ioHit.mFraction = min_fraction;
		ioHit.mSubShapeID2 = inSubShapeIDCreator.GetID();
		return true;
	}
	return false;
}

void ConvexHullShape::CastRay(const RayCast &inRay, const RayCastSettings &inRayCastSettings, const SubShapeIDCreator &inSubShapeIDCreator, CastRayCollector &ioCollector, const ShapeFilter &inShapeFilter) const
{
	// Test shape filter
	if (!inShapeFilter.ShouldCollide(this, inSubShapeIDCreator.GetID()))
		return;

	// Determine if ray hits the shape
	float min_fraction, max_fraction;
	if (CastRayHelper(inRay, min_fraction, max_fraction)
		&& min_fraction < ioCollector.GetEarlyOutFraction()) // Check if this is closer than the early out fraction
	{
		// Better hit than the current hit
		RayCastResult hit;
		hit.mBodyID = TransformedShape::sGetBodyID(ioCollector.GetContext());
		hit.mSubShapeID2 = inSubShapeIDCreator.GetID();

		// Check front side hit
		if (inRayCastSettings.mTreatConvexAsSolid || min_fraction > 0.0f)
		{
			hit.mFraction = min_fraction;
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

void ConvexHullShape::CollidePoint(Vec3Arg inPoint, const SubShapeIDCreator &inSubShapeIDCreator, CollidePointCollector &ioCollector, const ShapeFilter &inShapeFilter) const
{
	// Test shape filter
	if (!inShapeFilter.ShouldCollide(this, inSubShapeIDCreator.GetID()))
		return;

	// Check if point is behind all planes
	for (const Plane &p : mPlanes)
		if (p.SignedDistance(inPoint) > 0.0f)
			return;

	// Point is inside
	ioCollector.AddHit({ TransformedShape::sGetBodyID(ioCollector.GetContext()), inSubShapeIDCreator.GetID() });
}

void ConvexHullShape::CollideSoftBodyVertices(Mat44Arg inCenterOfMassTransform, Vec3Arg inScale, const CollideSoftBodyVertexIterator &inVertices, uint inNumVertices, int inCollidingShapeIndex) const
{
	Mat44 inverse_transform = inCenterOfMassTransform.InversedRotationTranslation();

	Vec3 inv_scale = inScale.Reciprocal();
	bool is_not_scaled = ScaleHelpers::IsNotScaled(inScale);
	float scale_flip = ScaleHelpers::IsInsideOut(inScale)? -1.0f : 1.0f;

	for (CollideSoftBodyVertexIterator v = inVertices, sbv_end = inVertices + inNumVertices; v != sbv_end; ++v)
		if (v.GetInvMass() > 0.0f)
		{
			Vec3 local_pos = inverse_transform * v.GetPosition();

			// Find most facing plane
			float max_distance = -FLT_MAX;
			Vec3 max_plane_normal = Vec3::sZero();
			uint max_plane_idx = 0;
			if (is_not_scaled)
			{
				// Without scale, it is trivial to calculate the distance to the hull
				for (const Plane &p : mPlanes)
				{
					float distance = p.SignedDistance(local_pos);
					if (distance > max_distance)
					{
						max_distance = distance;
						max_plane_normal = p.GetNormal();
						max_plane_idx = uint(&p - mPlanes.data());
					}
				}
			}
			else
			{
				// When there's scale we need to calculate the planes first
				for (uint i = 0; i < (uint)mPlanes.size(); ++i)
				{
					// Calculate plane normal and point by scaling the original plane
					Vec3 plane_normal = (inv_scale * mPlanes[i].GetNormal()).Normalized();
					Vec3 plane_point = inScale * mPoints[mVertexIdx[mFaces[i].mFirstVertex]].mPosition;

					float distance = plane_normal.Dot(local_pos - plane_point);
					if (distance > max_distance)
					{
						max_distance = distance;
						max_plane_normal = plane_normal;
						max_plane_idx = i;
					}
				}
			}

			// Project point onto that plane, in local space to the vertex
			Vec3 closest_point = -max_distance * max_plane_normal;

			// Check edges if we're outside the hull (when inside we know the closest face is also the closest point to the surface)
			bool is_outside = max_distance > 0.0f;
			if (is_outside)
			{
				// Loop over edges
				float closest_point_dist_sq = FLT_MAX;
				const Face &face = mFaces[max_plane_idx];
				for (const uint8 *v_start = &mVertexIdx[face.mFirstVertex], *v1 = v_start, *v_end = v_start + face.mNumVertices; v1 < v_end; ++v1)
				{
					// Find second point
					const uint8 *v2 = v1 + 1;
					if (v2 == v_end)
						v2 = v_start;

					// Get edge points
					Vec3 p1 = inScale * mPoints[*v1].mPosition;
					Vec3 p2 = inScale * mPoints[*v2].mPosition;

					// Check if the position is outside the edge (if not, the face will be closer)
					Vec3 edge_normal = (p2 - p1).Cross(max_plane_normal);
					if (scale_flip * edge_normal.Dot(local_pos - p1) > 0.0f)
					{
						// Get closest point on edge
						uint32 set;
						Vec3 closest = ClosestPoint::GetClosestPointOnLine(p1 - local_pos, p2 - local_pos, set);
						float distance_sq = closest.LengthSq();
						if (distance_sq < closest_point_dist_sq)
						{
							closest_point_dist_sq = distance_sq;
							closest_point = closest;
						}
					}
				}
			}

			// Check if this is the largest penetration
			Vec3 normal = -closest_point;
			float normal_length = normal.Length();
			float penetration = normal_length;
			if (is_outside)
				penetration = -penetration;
			else
				normal = -normal;
			if (v.UpdatePenetration(penetration))
			{
				// Calculate contact plane
				normal = normal_length > 1.0e-12f? normal / normal_length : max_plane_normal;
				Plane plane = Plane::sFromPointAndNormal(local_pos + closest_point, normal);

				// Store collision
				v.SetCollision(plane.GetTransformed(inCenterOfMassTransform), inCollidingShapeIndex);
			}
		}
}

class ConvexHullShape::CHSGetTrianglesContext
{
public:
				CHSGetTrianglesContext(Mat44Arg inTransform, bool inIsInsideOut) : mTransform(inTransform), mIsInsideOut(inIsInsideOut) { }

	Mat44		mTransform;
	bool		mIsInsideOut;
	size_t		mCurrentFace = 0;
};

void ConvexHullShape::GetTrianglesStart(GetTrianglesContext &ioContext, const AABox &inBox, Vec3Arg inPositionCOM, QuatArg inRotation, Vec3Arg inScale) const
{
	static_assert(sizeof(CHSGetTrianglesContext) <= sizeof(GetTrianglesContext), "GetTrianglesContext too small");
	JPH_ASSERT(IsAligned(&ioContext, alignof(CHSGetTrianglesContext)));

	new (&ioContext) CHSGetTrianglesContext(Mat44::sRotationTranslation(inRotation, inPositionCOM) * Mat44::sScale(inScale), ScaleHelpers::IsInsideOut(inScale));
}

int ConvexHullShape::GetTrianglesNext(GetTrianglesContext &ioContext, int inMaxTrianglesRequested, Float3 *outTriangleVertices, const PhysicsMaterial **outMaterials) const
{
	static_assert(cGetTrianglesMinTrianglesRequested >= 12, "cGetTrianglesMinTrianglesRequested is too small");
	JPH_ASSERT(inMaxTrianglesRequested >= cGetTrianglesMinTrianglesRequested);

	CHSGetTrianglesContext &context = (CHSGetTrianglesContext &)ioContext;

	int total_num_triangles = 0;
	for (; context.mCurrentFace < mFaces.size(); ++context.mCurrentFace)
	{
		const Face &f = mFaces[context.mCurrentFace];

		const uint8 *first_vtx = mVertexIdx.data() + f.mFirstVertex;
		const uint8 *end_vtx = first_vtx + f.mNumVertices;

		// Check if there is still room in the output buffer for this face
		int num_triangles = f.mNumVertices - 2;
		inMaxTrianglesRequested -= num_triangles;
		if (inMaxTrianglesRequested < 0)
			break;
		total_num_triangles += num_triangles;

		// Get first triangle of polygon
		Vec3 v0 = context.mTransform * mPoints[first_vtx[0]].mPosition;
		Vec3 v1 = context.mTransform * mPoints[first_vtx[1]].mPosition;
		Vec3 v2 = context.mTransform * mPoints[first_vtx[2]].mPosition;
		v0.StoreFloat3(outTriangleVertices++);
		if (context.mIsInsideOut)
		{
			// Store first triangle in this polygon flipped
			v2.StoreFloat3(outTriangleVertices++);
			v1.StoreFloat3(outTriangleVertices++);

			// Store other triangles in this polygon flipped
			for (const uint8 *v = first_vtx + 3; v < end_vtx; ++v)
			{
				v0.StoreFloat3(outTriangleVertices++);
				(context.mTransform * mPoints[*v].mPosition).StoreFloat3(outTriangleVertices++);
				(context.mTransform * mPoints[*(v - 1)].mPosition).StoreFloat3(outTriangleVertices++);
			}
		}
		else
		{
			// Store first triangle in this polygon
			v1.StoreFloat3(outTriangleVertices++);
			v2.StoreFloat3(outTriangleVertices++);

			// Store other triangles in this polygon
			for (const uint8 *v = first_vtx + 3; v < end_vtx; ++v)
			{
				v0.StoreFloat3(outTriangleVertices++);
				(context.mTransform * mPoints[*(v - 1)].mPosition).StoreFloat3(outTriangleVertices++);
				(context.mTransform * mPoints[*v].mPosition).StoreFloat3(outTriangleVertices++);
			}
		}
	}

	// Store materials
	if (outMaterials != nullptr)
	{
		const PhysicsMaterial *material = GetMaterial();
		for (const PhysicsMaterial **m = outMaterials, **m_end = outMaterials + total_num_triangles; m < m_end; ++m)
			*m = material;
	}

	return total_num_triangles;
}

void ConvexHullShape::SaveBinaryState(StreamOut &inStream) const
{
	ConvexShape::SaveBinaryState(inStream);

	inStream.Write(mCenterOfMass);
	inStream.Write(mInertia);
	inStream.Write(mLocalBounds.mMin);
	inStream.Write(mLocalBounds.mMax);
	inStream.Write(mPoints);
	inStream.Write(mFaces);
	inStream.Write(mPlanes);
	inStream.Write(mVertexIdx);
	inStream.Write(mConvexRadius);
	inStream.Write(mVolume);
	inStream.Write(mInnerRadius);
}

void ConvexHullShape::RestoreBinaryState(StreamIn &inStream)
{
	ConvexShape::RestoreBinaryState(inStream);

	inStream.Read(mCenterOfMass);
	inStream.Read(mInertia);
	inStream.Read(mLocalBounds.mMin);
	inStream.Read(mLocalBounds.mMax);
	inStream.Read(mPoints);
	inStream.Read(mFaces);
	inStream.Read(mPlanes);
	inStream.Read(mVertexIdx);
	inStream.Read(mConvexRadius);
	inStream.Read(mVolume);
	inStream.Read(mInnerRadius);
	CacheSupportPoints();
}

Shape::Stats ConvexHullShape::GetStats() const
{
	// Count number of triangles
	uint triangle_count = 0;
	for (const Face &f : mFaces)
		triangle_count += f.mNumVertices - 2;

	return Stats(
		sizeof(*this)
			+ mPoints.size() * sizeof(Point)
			+ mFaces.size() * sizeof(Face)
			+ mPlanes.size() * sizeof(Plane)
			+ mVertexIdx.size() * sizeof(uint8),
		triangle_count);
}

void ConvexHullShape::sRegister()
{
	ShapeFunctions &f = ShapeFunctions::sGet(EShapeSubType::ConvexHull);
	f.mConstruct = []() -> Shape * { return new ConvexHullShape; };
	f.mColor = Color::sGreen;
}

// Stage 7B: Fast max-dot-only SoA scan (no index tracking, in-register AVX2 reduction)
static JPH_INLINE float sMaxDotSoA(const float *inX, const float *inY, const float *inZ, uint inPaddedCount, Vec3Arg inDirection)
{
#if defined(JPH_USE_AVX2)
	const __m256 dx = _mm256_set1_ps(inDirection.GetX());
	const __m256 dy = _mm256_set1_ps(inDirection.GetY());
	const __m256 dz = _mm256_set1_ps(inDirection.GetZ());
	__m256 best = _mm256_set1_ps(-FLT_MAX);
	for (uint i = 0; i < inPaddedCount; i += 8)
	{
		const __m256 px = _mm256_loadu_ps(inX + i);
		const __m256 py = _mm256_loadu_ps(inY + i);
		const __m256 pz = _mm256_loadu_ps(inZ + i);
	#if defined(JPH_USE_FMADD)
		const __m256 dot = _mm256_fmadd_ps(px, dx, _mm256_fmadd_ps(py, dy, _mm256_mul_ps(pz, dz)));
	#else
		const __m256 dot = _mm256_add_ps(_mm256_mul_ps(px, dx), _mm256_add_ps(_mm256_mul_ps(py, dy), _mm256_mul_ps(pz, dz)));
	#endif
		best = _mm256_max_ps(best, dot);
	}
	const __m128 hi = _mm256_extractf128_ps(best, 1);
	const __m128 m4 = _mm_max_ps(_mm256_castps256_ps128(best), hi);
	const __m128 m2 = _mm_max_ps(m4, _mm_movehl_ps(m4, m4));
	const __m128 m1 = _mm_max_ss(m2, _mm_shuffle_ps(m2, m2, 1));
	return _mm_cvtss_f32(m1);
#else
	const Vec4 dx = Vec4::sReplicate(inDirection.GetX());
	const Vec4 dy = Vec4::sReplicate(inDirection.GetY());
	const Vec4 dz = Vec4::sReplicate(inDirection.GetZ());
	Vec4 best = Vec4::sReplicate(-FLT_MAX);
	for (uint i = 0; i < inPaddedCount; i += 4)
	{
		const Vec4 px = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inX + i));
		const Vec4 py = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inY + i));
		const Vec4 pz = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inZ + i));
		const Vec4 dot = Vec4::sFusedMultiplyAdd(px, dx, Vec4::sFusedMultiplyAdd(py, dy, pz * dz));
		best = Vec4::sMax(best, dot);
	}
#if defined(JPH_USE_NEON) && (defined(__aarch64__) || defined(_M_ARM64))
	return vmaxvq_f32(best.mValue);
#else
	float dots[4];
	best.StoreFloat4(reinterpret_cast<Float4 *>(dots));
	return max(max(dots[0], dots[1]), max(dots[2], dots[3]));
#endif
#endif
}

// PlayForge v7-4: 8-wide AVX2 / 4-wide NEON SoA Hull-Face-Plane SAT early-out against a triangle (in hull local space).
// Returns true iff there exists a hull face plane strictly separating all 3 triangle vertices beyond inMaxSep.
static JPH_INLINE bool sTriangleOutsideHullPlanesSoA(
	const float *inNX,
	const float *inNY,
	const float *inNZ,
	const float *inC,
	uint inPaddedCount,
	Vec3Arg inV0,
	Vec3Arg inV1,
	Vec3Arg inV2,
	float inMaxSep)
{
#if defined(JPH_USE_AVX2)
	const __m256 v0x = _mm256_set1_ps(inV0.GetX()), v0y = _mm256_set1_ps(inV0.GetY()), v0z = _mm256_set1_ps(inV0.GetZ());
	const __m256 v1x = _mm256_set1_ps(inV1.GetX()), v1y = _mm256_set1_ps(inV1.GetY()), v1z = _mm256_set1_ps(inV1.GetZ());
	const __m256 v2x = _mm256_set1_ps(inV2.GetX()), v2y = _mm256_set1_ps(inV2.GetY()), v2z = _mm256_set1_ps(inV2.GetZ());
	const __m256 vsep = _mm256_set1_ps(inMaxSep);
	for (uint i = 0; i < inPaddedCount; i += 8)
	{
		const __m256 nx = _mm256_loadu_ps(inNX + i);
		const __m256 ny = _mm256_loadu_ps(inNY + i);
		const __m256 nz = _mm256_loadu_ps(inNZ + i);
		const __m256 c  = _mm256_loadu_ps(inC + i);
	#if defined(JPH_USE_FMADD)
		const __m256 d0 = _mm256_fmadd_ps(nx, v0x, _mm256_fmadd_ps(ny, v0y, _mm256_fmadd_ps(nz, v0z, c)));
		const __m256 d1 = _mm256_fmadd_ps(nx, v1x, _mm256_fmadd_ps(ny, v1y, _mm256_fmadd_ps(nz, v1z, c)));
		const __m256 d2 = _mm256_fmadd_ps(nx, v2x, _mm256_fmadd_ps(ny, v2y, _mm256_fmadd_ps(nz, v2z, c)));
	#else
		const __m256 d0 = _mm256_add_ps(_mm256_mul_ps(nx, v0x), _mm256_add_ps(_mm256_mul_ps(ny, v0y), _mm256_add_ps(_mm256_mul_ps(nz, v0z), c)));
		const __m256 d1 = _mm256_add_ps(_mm256_mul_ps(nx, v1x), _mm256_add_ps(_mm256_mul_ps(ny, v1y), _mm256_add_ps(_mm256_mul_ps(nz, v1z), c)));
		const __m256 d2 = _mm256_add_ps(_mm256_mul_ps(nx, v2x), _mm256_add_ps(_mm256_mul_ps(ny, v2y), _mm256_add_ps(_mm256_mul_ps(nz, v2z), c)));
	#endif
		const __m256 dmin = _mm256_min_ps(d0, _mm256_min_ps(d1, d2));
		if (_mm256_movemask_ps(_mm256_cmp_ps(dmin, vsep, _CMP_GT_OQ)) != 0)
			return true;
	}
	return false;
#else
	const Vec4 v0x = inV0.SplatX(), v0y = inV0.SplatY(), v0z = inV0.SplatZ();
	const Vec4 v1x = inV1.SplatX(), v1y = inV1.SplatY(), v1z = inV1.SplatZ();
	const Vec4 v2x = inV2.SplatX(), v2y = inV2.SplatY(), v2z = inV2.SplatZ();
	const Vec4 vsep = Vec4::sReplicate(inMaxSep);
	for (uint i = 0; i < inPaddedCount; i += 4)
	{
		const Vec4 nx = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inNX + i));
		const Vec4 ny = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inNY + i));
		const Vec4 nz = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inNZ + i));
		const Vec4 c  = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inC + i));
		const Vec4 d0 = Vec4::sFusedMultiplyAdd(nx, v0x, Vec4::sFusedMultiplyAdd(ny, v0y, Vec4::sFusedMultiplyAdd(nz, v0z, c)));
		const Vec4 d1 = Vec4::sFusedMultiplyAdd(nx, v1x, Vec4::sFusedMultiplyAdd(ny, v1y, Vec4::sFusedMultiplyAdd(nz, v1z, c)));
		const Vec4 d2 = Vec4::sFusedMultiplyAdd(nx, v2x, Vec4::sFusedMultiplyAdd(ny, v2y, Vec4::sFusedMultiplyAdd(nz, v2z, c)));
		const Vec4 dmin = Vec4::sMin(d0, Vec4::sMin(d1, d2));
		if (Vec4::sGreater(dmin, vsep).TestAnyTrue())
			return true;
	}
	return false;
#endif
}

// Stage 7B-3: Non-virtual 32-byte SoA support wrapper for inlined templated GJK/EPA (zero SupportBuffer)
struct DirectHullSoASupport
{
	const float *mX;
	const float *mY;
	const float *mZ;
	uint mPaddedCount;

	JPH_INLINE Vec3 GetSupport(Vec3Arg inDirection) const
	{
		return sFindConvexHullSupportSoA(mX, mY, mZ, mPaddedCount, inDirection);
	}
};

// PlayForge v7-8: 8-wide AVX2 / 4-wide NEON SoA minimum plane-normal dot lookup for supporting face selection
static JPH_INLINE uint sFindMinPlaneDotSoA(
	const float *inNX,
	const float *inNY,
	const float *inNZ,
	uint inNumPlanes,
	uint inPaddedCount,
	Vec3Arg inDir)
{
	const float dx = inDir.GetX(), dy = inDir.GetY(), dz = inDir.GetZ();
	float best_dot = FLT_MAX;
	uint best_idx = 0;
#if defined(JPH_USE_AVX2)
	const __m256 vdx = _mm256_set1_ps(dx), vdy = _mm256_set1_ps(dy), vdz = _mm256_set1_ps(dz);
	__m256 vmin = _mm256_set1_ps(FLT_MAX);
	alignas(32) float dots[8];
	for (uint i = 0; i < inPaddedCount; i += 8)
	{
		const __m256 nx = _mm256_loadu_ps(inNX + i);
		const __m256 ny = _mm256_loadu_ps(inNY + i);
		const __m256 nz = _mm256_loadu_ps(inNZ + i);
	#if defined(JPH_USE_FMADD)
		const __m256 d = _mm256_fmadd_ps(nx, vdx, _mm256_fmadd_ps(ny, vdy, _mm256_mul_ps(nz, vdz)));
	#else
		const __m256 d = _mm256_add_ps(_mm256_mul_ps(nx, vdx), _mm256_add_ps(_mm256_mul_ps(ny, vdy), _mm256_mul_ps(nz, vdz)));
	#endif
		if (_mm256_movemask_ps(_mm256_cmp_ps(d, vmin, _CMP_LT_OQ)) != 0)
		{
			_mm256_store_ps(dots, d);
			const uint end = min(i + 8u, inNumPlanes);
			for (uint k = i; k < end; ++k)
			{
				const float v = dots[k - i];
				if (v < best_dot)
				{
					best_dot = v;
					best_idx = k;
				}
			}
			vmin = _mm256_set1_ps(best_dot);
		}
	}
#else
	const Vec4 vdx = Vec4::sReplicate(dx), vdy = Vec4::sReplicate(dy), vdz = Vec4::sReplicate(dz);
	Vec4 vmin = Vec4::sReplicate(FLT_MAX);
	alignas(16) float dots[4];
	for (uint i = 0; i < inPaddedCount; i += 4)
	{
		const Vec4 nx = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inNX + i));
		const Vec4 ny = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inNY + i));
		const Vec4 nz = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(inNZ + i));
		const Vec4 d = Vec4::sFusedMultiplyAdd(nx, vdx, Vec4::sFusedMultiplyAdd(ny, vdy, nz * vdz));
		if (Vec4::sLess(d, vmin).TestAnyTrue())
		{
			d.StoreFloat4(reinterpret_cast<Float4 *>(dots));
			const uint end = min(i + 4u, inNumPlanes);
			for (uint k = i; k < end; ++k)
			{
				const float v = dots[k - i];
				if (v < best_dot)
				{
					best_dot = v;
					best_idx = k;
				}
			}
			vmin = Vec4::sReplicate(best_dot);
		}
	}
#endif
	return best_idx;
}

// Out-of-line EPA helpers so direct GJK/early-out path never pays 30KB EPA stack probe (__chkstk)
// PlayForge v7-8: When inMaxSep <= 0 (deep penetration already guaranteed by shrunk GJK with cr1+cr2>0),
// run EPA directly on the flat polytopes without spherical AddConvexRadius rounding (3-6 iters vs 25-45 iters!).
static PLAYFORGE_NOINLINE bool sRunDirectHullHullEPA(
	EPAPenetrationDepth &ioPenDepth,
	const DirectHullSoASupport &inH1Incl,
	const DirectHullSoASupport &inH2Incl,
	Mat44Arg inTransform2To1,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPoint1,
	Vec3 &outPoint2)
{
	const TransformedConvexObject<DirectHullSoASupport> transformed2_incl(inTransform2To1, inH2Incl);
	if (inMaxSep <= 0.0f)
		return ioPenDepth.GetPenetrationDepthStepEPA(inH1Incl, transformed2_incl, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
	const AddConvexRadius<DirectHullSoASupport> h1_add(inH1Incl, inMaxSep);
	return ioPenDepth.GetPenetrationDepthStepEPA(h1_add, transformed2_incl, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
}

static PLAYFORGE_NOINLINE bool sRunDirectHullBoxEPA(
	EPAPenetrationDepth &ioPenDepth,
	const DirectHullSoASupport &inHullIncl,
	Vec3Arg inBoxHalfExtent,
	Mat44Arg inBoxToHull,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPointHull,
	Vec3 &outPointBox)
{
	const AABox box_incl(-inBoxHalfExtent, inBoxHalfExtent);
	const TransformedConvexObject<AABox> transformed_box_incl(inBoxToHull, box_incl);
	if (inMaxSep <= 0.0f)
		return ioPenDepth.GetPenetrationDepthStepEPA(inHullIncl, transformed_box_incl, inPenetrationTolerance, ioPenetrationAxis, outPointHull, outPointBox);
	const AddConvexRadius<DirectHullSoASupport> h_add(inHullIncl, inMaxSep);
	return ioPenDepth.GetPenetrationDepthStepEPA(h_add, transformed_box_incl, inPenetrationTolerance, ioPenetrationAxis, outPointHull, outPointBox);
}

// Stage 11A: Zero-overhead point and capsule-segment support wrappers for direct ConvexHull vs Sphere/Capsule GJK/EPA
struct DirectPointSupport
{
	Vec3 mPoint;
	JPH_INLINE Vec3 GetSupport(Vec3Arg) const { return mPoint; }
};

struct DirectSegmentSupport
{
	Vec3 mA;
	Vec3 mB;
	Vec3 mBA;
	JPH_INLINE Vec3 GetSupport(Vec3Arg inDirection) const
	{
		return (mBA.Dot(inDirection) > 0.0f) ? mB : mA;
	}
};

static PLAYFORGE_NOINLINE bool sRunDirectHullSphereEPA(
	EPAPenetrationDepth &ioPenDepth,
	const DirectHullSoASupport &inHullIncl,
	Vec3Arg inSphereCenter,
	float inSphereRadius,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPointHull,
	Vec3 &outPointSphere)
{
	const AddConvexRadius<DirectHullSoASupport> h_add(inHullIncl, inMaxSep);
	const DirectPointSupport pt { inSphereCenter };
	const AddConvexRadius<DirectPointSupport> s_add(pt, inSphereRadius);
	return ioPenDepth.GetPenetrationDepthStepEPA(h_add, s_add, inPenetrationTolerance, ioPenetrationAxis, outPointHull, outPointSphere);
}

static PLAYFORGE_NOINLINE bool sRunDirectHullSegmentEPA(
	EPAPenetrationDepth &ioPenDepth,
	const DirectHullSoASupport &inHullIncl,
	const DirectSegmentSupport &inSeg,
	float inCapRadius,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPointHull,
	Vec3 &outPointCap)
{
	const AddConvexRadius<DirectHullSoASupport> h_add(inHullIncl, inMaxSep);
	const AddConvexRadius<DirectSegmentSupport> c_add(inSeg, inCapRadius);
	return ioPenDepth.GetPenetrationDepthStepEPA(h_add, c_add, inPenetrationTolerance, ioPenetrationAxis, outPointHull, outPointCap);
}

bool ConvexHullShape::sEarlyOutConvexHullVsConvexHull(const ConvexHullShape *inHull1, const ConvexHullShape *inHull2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, float inMaxSeparationDistance)
{
	if (inHull1->mPointsSoaX.empty() || inHull2->mPointsSoaX.empty())
		return false;

	const Mat44 xf2_to_1 = inCenterOfMassTransform1.InversedRotationTranslation() * inCenterOfMassTransform2;

	// Step 1: OBB overlap reject first (zero SoA loads, zero mGskOct encode/store, bypasses ProcessBodyPairGeneric)
	AABox shape1_bbox = inHull1->mLocalBounds;
	shape1_bbox.ExpandBy(Vec3::sReplicate(inMaxSeparationDistance));
	if (!OrientedBox(xf2_to_1, inHull2->mLocalBounds).Overlaps(shape1_bbox))
		return true;

	// Step 2: Sqrt-free O(1) 1-axis separating axis early-out for OBB-overlapping pairs
	const Vec3 t = xf2_to_1.GetTranslation();
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	Vec3 axis = (gsk_mode >= 1 && g_playforge_gsk_tls.has_warm_axis && !g_playforge_gsk_tls.warm_axis.IsNearZero())
		? g_playforge_gsk_tls.warm_axis
		: t;
	const float len_sq = axis.LengthSq();
	if (len_sq <= 1.0e-8f)
		return false;

	float dt = axis.Dot(t);
	if (dt < 0.0f)
	{
		axis = -axis;
		dt = -dt;
	}

	const bool h1_cr = inHull1->mConvexRadius > 0.0f && !inHull1->mShrunkSoaX.empty();
	const bool h2_cr = inHull2->mConvexRadius > 0.0f && !inHull2->mShrunkSoaX.empty();
	const float md1 = sMaxDotSoA(
		h1_cr ? inHull1->mShrunkSoaX.data() : inHull1->mPointsSoaX.data(),
		h1_cr ? inHull1->mShrunkSoaY.data() : inHull1->mPointsSoaY.data(),
		h1_cr ? inHull1->mShrunkSoaZ.data() : inHull1->mPointsSoaZ.data(),
		h1_cr ? uint(inHull1->mShrunkSoaX.size()) : uint(inHull1->mPointsSoaX.size()),
		axis);
	const Vec3 neg_a2 = -xf2_to_1.Multiply3x3Transposed(axis);
	const float md2 = sMaxDotSoA(
		h2_cr ? inHull2->mShrunkSoaX.data() : inHull2->mPointsSoaX.data(),
		h2_cr ? inHull2->mShrunkSoaY.data() : inHull2->mPointsSoaY.data(),
		h2_cr ? inHull2->mShrunkSoaZ.data() : inHull2->mPointsSoaZ.data(),
		h2_cr ? uint(inHull2->mShrunkSoaX.size()) : uint(inHull2->mPointsSoaX.size()),
		neg_a2);

	const float gap = dt - (md1 + md2);
	const float thresh = inMaxSeparationDistance + (h1_cr ? inHull1->mConvexRadius : 0.0f) + (h2_cr ? inHull2->mConvexRadius : 0.0f);
	if (gap > 0.0f && gap * gap > thresh * thresh * len_sq)
	{
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
		if (g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed))
			g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
		return true;
	}
	return false;
}

bool ConvexHullShape::sEarlyOutConvexHullVsBox(const ConvexHullShape *inHull, const BoxShape *inBox, Mat44Arg inHullTransform, Mat44Arg inBoxTransform, bool inSwap, float inMaxSeparationDistance)
{
	if (inHull->mPointsSoaX.empty())
		return false;

	const Mat44 box_to_hull = inHullTransform.InversedRotationTranslation() * inBoxTransform;
	if (!(box_to_hull.GetTranslation().LengthSq() >= 0.0f) || !(box_to_hull.GetColumn3(0).LengthSq() >= 0.0f))
		return true;
	const Vec3 he = inBox->GetHalfExtent();

	// Step 1: OBB overlap reject first
	AABox hull_bbox = inHull->mLocalBounds;
	hull_bbox.ExpandBy(Vec3::sReplicate(inMaxSeparationDistance));
	if (!OrientedBox(box_to_hull, AABox(-he, he)).Overlaps(hull_bbox))
		return true;

	// Step 2: Sqrt-free O(1) 1-axis separating axis early-out
	const Vec3 t = box_to_hull.GetTranslation();
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	Vec3 axis;
	if (gsk_mode >= 1 && g_playforge_gsk_tls.has_warm_axis && !g_playforge_gsk_tls.warm_axis.IsNearZero())
		axis = inSwap ? -box_to_hull.Multiply3x3(g_playforge_gsk_tls.warm_axis) : g_playforge_gsk_tls.warm_axis;
	else
		axis = t;

	const float len_sq = axis.LengthSq();
	if (len_sq <= 1.0e-8f)
		return false;

	float dt = axis.Dot(t);
	if (dt < 0.0f)
	{
		axis = -axis;
		dt = -dt;
	}

	const bool h_cr = inHull->mConvexRadius > 0.0f && !inHull->mShrunkSoaX.empty();
	const float md_hull = sMaxDotSoA(
		h_cr ? inHull->mShrunkSoaX.data() : inHull->mPointsSoaX.data(),
		h_cr ? inHull->mShrunkSoaY.data() : inHull->mPointsSoaY.data(),
		h_cr ? inHull->mShrunkSoaZ.data() : inHull->mPointsSoaZ.data(),
		h_cr ? uint(inHull->mShrunkSoaX.size()) : uint(inHull->mPointsSoaX.size()),
		axis);

	const Vec3 a_box = box_to_hull.Multiply3x3Transposed(axis);
	const float cr_box = inBox->GetConvexRadius();
	const Vec3 inner_he = Vec3::sMax(he - Vec3::sReplicate(cr_box), Vec3::sZero());
	const float md_box = inner_he.Dot(a_box.Abs());

	const float gap = dt - (md_hull + md_box);
	const float thresh = inMaxSeparationDistance + (h_cr ? inHull->mConvexRadius : 0.0f) + cr_box;
	if (gap > 0.0f && gap * gap > thresh * thresh * len_sq)
	{
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = inSwap ? -a_box : axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
		if (g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed))
			g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
		return true;
	}
	return false;
}

int ConvexHullShape::sCollideConvexHullVsConvexHullDirect(const ConvexHullShape *inHull1, const ConvexHullShape *inHull2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, float inMaxSeparationDistance, float inCollisionTolerance, float inPenetrationTolerance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold)
{
	if (inHull1->mPointsSoaX.empty() || inHull2->mPointsSoaX.empty() || inHull1->mPlanes.empty() || inHull2->mPlanes.empty())
		return -1;

	const Mat44 transform_2_to_1 = inCenterOfMassTransform1.InversedRotationTranslation() * inCenterOfMassTransform2;

	// Step 1: OBB overlap reject first (zero SoA loads, zero mGskOct write, zero GJK/EPA stack)
	AABox shape1_bbox = inHull1->mLocalBounds;
	shape1_bbox.ExpandBy(Vec3::sReplicate(inMaxSeparationDistance));
	if (!OrientedBox(transform_2_to_1, inHull2->mLocalBounds).Overlaps(shape1_bbox))
		return 0;

	const Vec3 t = transform_2_to_1.GetTranslation();
	const bool h1_cr = inHull1->mConvexRadius > 0.0f && !inHull1->mShrunkSoaX.empty();
	const bool h2_cr = inHull2->mConvexRadius > 0.0f && !inHull2->mShrunkSoaX.empty();
	const DirectHullSoASupport h1_excl {
		h1_cr ? inHull1->mShrunkSoaX.data() : inHull1->mPointsSoaX.data(),
		h1_cr ? inHull1->mShrunkSoaY.data() : inHull1->mPointsSoaY.data(),
		h1_cr ? inHull1->mShrunkSoaZ.data() : inHull1->mPointsSoaZ.data(),
		h1_cr ? uint(inHull1->mShrunkSoaX.size()) : uint(inHull1->mPointsSoaX.size())
	};
	const DirectHullSoASupport h2_excl {
		h2_cr ? inHull2->mShrunkSoaX.data() : inHull2->mPointsSoaX.data(),
		h2_cr ? inHull2->mShrunkSoaY.data() : inHull2->mPointsSoaY.data(),
		h2_cr ? inHull2->mShrunkSoaZ.data() : inHull2->mPointsSoaZ.data(),
		h2_cr ? uint(inHull2->mShrunkSoaX.size()) : uint(inHull2->mPointsSoaX.size())
	};
	const float cr1 = h1_cr ? inHull1->mConvexRadius : 0.0f;
	const float cr2 = h2_cr ? inHull2->mConvexRadius : 0.0f;

	const int pf_s7 = g_playforge_stage7_flags.load(std::memory_order_relaxed);
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	const bool track_stats = g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed);
	const bool has_warm = (gsk_mode >= 1 && g_playforge_gsk_tls.has_warm_axis && !g_playforge_gsk_tls.warm_axis.IsNearZero());

	// Step 2 (Stage 7B-1): Sqrt-free O(1) 1-axis separating axis early-out (warm axis if available, else COM axis)
	float gap_1axis = -FLT_MAX;
	if ((pf_s7 & 4) != 0)
	{
		Vec3 cand = has_warm ? g_playforge_gsk_tls.warm_axis : t;
		const float cand_len_sq = cand.LengthSq();
		if (cand_len_sq > 1.0e-8f)
		{
			float dt = cand.Dot(t);
			if (dt < 0.0f)
			{
				cand = -cand;
				dt = -dt;
			}
			const float md1 = sMaxDotSoA(h1_excl.mX, h1_excl.mY, h1_excl.mZ, h1_excl.mPaddedCount, cand);
			const Vec3 neg_a2 = -transform_2_to_1.Multiply3x3Transposed(cand);
			const float md2 = sMaxDotSoA(h2_excl.mX, h2_excl.mY, h2_excl.mZ, h2_excl.mPaddedCount, neg_a2);
			gap_1axis = dt - (md1 + md2);
			const float thresh = inMaxSeparationDistance + cr1 + cr2;
			if (gap_1axis > 0.0f && gap_1axis * gap_1axis > thresh * thresh * cand_len_sq)
			{
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = cand;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				if (track_stats)
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return 0;
			}
		}
	}

	// Step 3 (Stage 7B-3): Small-hull face-normal SAT rejection (only when grazing/not firmly colliding)
	if (gap_1axis >= 0.0f
		&& inHull1->mPlanes.size() <= 16 && inHull2->mPlanes.size() <= 16
		&& inHull1->mPoints.size() <= 24 && inHull2->mPoints.size() <= 24)
	{
		const float thresh = inMaxSeparationDistance + cr1 + cr2;
		for (const Plane &p1 : inHull1->mPlanes)
		{
			const Vec3 n1 = p1.GetNormal();
			const float d1 = n1.Dot(t);
			if (d1 <= thresh)
				continue;
			const float md1 = sMaxDotSoA(h1_excl.mX, h1_excl.mY, h1_excl.mZ, h1_excl.mPaddedCount, n1);
			const Vec3 neg_n2 = -transform_2_to_1.Multiply3x3Transposed(n1);
			const float md2 = sMaxDotSoA(h2_excl.mX, h2_excl.mY, h2_excl.mZ, h2_excl.mPaddedCount, neg_n2);
			if (d1 - (md1 + md2) > thresh)
			{
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = n1;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				if (track_stats)
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return 0;
			}
		}

		const Vec3 t_in_2 = transform_2_to_1.Multiply3x3Transposed(t);
		for (const Plane &p2 : inHull2->mPlanes)
		{
			const Vec3 n2 = p2.GetNormal();
			const float d2 = -n2.Dot(t_in_2);
			if (d2 <= thresh)
				continue;
			const Vec3 n1 = transform_2_to_1.Multiply3x3(n2);
			const float md1 = sMaxDotSoA(h1_excl.mX, h1_excl.mY, h1_excl.mZ, h1_excl.mPaddedCount, -n1);
			const float md2 = sMaxDotSoA(h2_excl.mX, h2_excl.mY, h2_excl.mZ, h2_excl.mPaddedCount, n2);
			if (d2 - (md1 + md2) > thresh)
			{
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = -n1;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				if (track_stats)
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return 0;
			}
		}
	}

	// Step 4 (Stage 7B-3): Direct zero-SupportBuffer, non-virtual inlined AVX2 GJK + out-of-line EPA
	Vec3 penetration_axis;
	if (has_warm)
	{
		penetration_axis = g_playforge_gsk_tls.warm_axis;
		if (track_stats)
			g_playforge_gsk_stats.gsk_warm_hits.fetch_add(1, std::memory_order_relaxed);
	}
	else
	{
		penetration_axis = t;
		if (penetration_axis.IsNearZero())
			penetration_axis = Vec3::sAxisX();
	}

	if (track_stats)
		g_playforge_gsk_stats.gjk_calls.fetch_add(1, std::memory_order_relaxed);

	float max_sep = inMaxSeparationDistance;
	Vec3 point1, point2;
	EPAPenetrationDepth pen_depth;
	const TransformedConvexObject<DirectHullSoASupport> transformed2_excl(transform_2_to_1, h2_excl);
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		h1_excl, cr1 + max_sep, transformed2_excl, cr2, inCollisionTolerance, penetration_axis, point1, point2);

	switch (status)
	{
	case EPAPenetrationDepth::EStatus::Colliding:
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = penetration_axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
		break;

	case EPAPenetrationDepth::EStatus::NotColliding:
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = penetration_axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
		return 0;

	case EPAPenetrationDepth::EStatus::Indeterminate:
		{
			if (track_stats)
				g_playforge_gsk_stats.epa_calls.fetch_add(1, std::memory_order_relaxed);

			// PlayForge v7-8: Shrunk hulls (cr1+cr2 > 0) already intersect -> unshrunk flat hulls penetrate deeply; skip spherical AddConvexRadius!
			max_sep = (cr1 + cr2 > 0.0f) ? 0.0f : min(max_sep, 1.0f);
			const DirectHullSoASupport h1_incl { inHull1->mPointsSoaX.data(), inHull1->mPointsSoaY.data(), inHull1->mPointsSoaZ.data(), uint(inHull1->mPointsSoaX.size()) };
			const DirectHullSoASupport h2_incl { inHull2->mPointsSoaX.data(), inHull2->mPointsSoaY.data(), inHull2->mPointsSoaZ.data(), uint(inHull2->mPointsSoaX.size()) };
			if (!sRunDirectHullHullEPA(pen_depth, h1_incl, h2_incl, transform_2_to_1, max_sep, inPenetrationTolerance, penetration_axis, point1, point2))
			{
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = penetration_axis;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				return 0;
			}
			if (gsk_mode >= 1)
			{
				g_playforge_gsk_tls.out_axis = penetration_axis;
				g_playforge_gsk_tls.has_out_axis = true;
			}
			break;
		}
	}

	const float penetration_axis_len = penetration_axis.Length();
	if (penetration_axis_len <= 0.0f)
		return -1;

	const float penetration_depth = (point2 - point1).Length() - max_sep;
	point1 -= penetration_axis * (max_sep / penetration_axis_len);

	const Vec3 point1_world = inCenterOfMassTransform1 * point1;
	const Vec3 point2_world = inCenterOfMassTransform1 * point2;
	const Vec3 pen_axis_world = inCenterOfMassTransform1.Multiply3x3(penetration_axis);

	// Unscaled sqrt-free supporting face gathering (plane normals are already unit length)
	auto get_supporting_face_unscaled = [](const ConvexHullShape *inHull, Vec3Arg inDir, Mat44Arg inTransform, SupportingFace &outVertices) {
		uint best_face_idx = 0;
		if (!inHull->mPlanesSoaNX.empty())
		{
			best_face_idx = sFindMinPlaneDotSoA(inHull->mPlanesSoaNX.data(), inHull->mPlanesSoaNY.data(), inHull->mPlanesSoaNZ.data(), uint(inHull->mPlanes.size()), uint(inHull->mPlanesSoaNX.size()), inDir);
		}
		else
		{
			const Plane *planes = inHull->mPlanes.data();
			const uint num_planes = uint(inHull->mPlanes.size());
			float best_dot = planes[0].GetNormal().Dot(inDir);
			for (uint i = 1; i < num_planes; ++i)
			{
				const float dot = planes[i].GetNormal().Dot(inDir);
				if (dot < best_dot)
				{
					best_dot = dot;
					best_face_idx = i;
				}
			}
		}
		const Face &best_face = inHull->mFaces[best_face_idx];
		const uint8 *first_vtx = inHull->mVertexIdx.data() + best_face.mFirstVertex;
		const uint8 *end_vtx = first_vtx + best_face.mNumVertices;
		const int max_vertices = int(outVertices.capacity()) / 2;
		const int delta_vtx = (int(best_face.mNumVertices) + max_vertices) / max_vertices;
		const Point *pts = inHull->mPoints.data();
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			outVertices.push_back(inTransform * pts[*v].mPosition);
	};

	SupportingFace face1, face2;
	get_supporting_face_unscaled(inHull1, -penetration_axis, inCenterOfMassTransform1, face1);
	get_supporting_face_unscaled(inHull2, transform_2_to_1.Multiply3x3Transposed(penetration_axis), inCenterOfMassTransform2, face2);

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

	return 1;
}

int ConvexHullShape::sCollideConvexHullVsConvexHullDirectQuat(const ConvexHullShape *inHull1, const ConvexHullShape *inHull2, QuatArg inRot1, QuatArg inRot2, Vec3Arg inDeltaPos, float inMaxSeparationDistance, float inCollisionTolerance, float inPenetrationTolerance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin, Vec3 *ioRelPos, Quat *ioRelRot, bool *ioHasRel)
{
	if (inHull1->mPointsSoaX.empty() || inHull2->mPointsSoaX.empty() || inHull1->mPlanes.empty() || inHull2->mPlanes.empty())
		return -1;

	const bool use_stage10c = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 8) != 0;

	// Step 0: Conservative bounding-sphere early reject before quaternions or matrices
	// Stage 10C: Use precomputed tight COM-centered mBoundingRadius (zero sqrt on non-miss & up to 1.73x tighter than AABB corners!)
	float r_sum;
	if (use_stage10c)
	{
		r_sum = inHull1->mBoundingRadius + inHull2->mBoundingRadius + inMaxSeparationDistance;
	}
	else
	{
		const Vec3 abs_ext1 = Vec3::sMax(inHull1->mLocalBounds.mMin.Abs(), inHull1->mLocalBounds.mMax.Abs());
		const Vec3 abs_ext2 = Vec3::sMax(inHull2->mLocalBounds.mMin.Abs(), inHull2->mLocalBounds.mMax.Abs());
		r_sum = abs_ext1.Length() + abs_ext2.Length() + inMaxSeparationDistance;
	}
	const float dist_sq = inDeltaPos.LengthSq();
	if (!(dist_sq <= r_sum * r_sum))
	{
		if (use_stage10c && outSepMargin != nullptr && dist_sq >= 0.0f)
		{
			const float m = sqrt(dist_sq) - r_sum;
			if (m > 0.0f)
				*outSepMargin = m;
		}
		return 0;
	}

	// Stage 11B: Pre-cache tight bounding-capsule early-out now runs before GetContactsFromCache in PhysicsSystem::ProcessBodyPair.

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
	const Mat44 transform_2_to_1 = Mat44::sRotationTranslation(q_2_to_1, t);
	if (!(transform_2_to_1.GetColumn3(0).LengthSq() >= 0.0f))
		return 0;

	// Step 1: OBB overlap reject
	AABox shape1_bbox = inHull1->mLocalBounds;
	shape1_bbox.ExpandBy(Vec3::sReplicate(inMaxSeparationDistance));
	if (!OrientedBox(transform_2_to_1, inHull2->mLocalBounds).Overlaps(shape1_bbox))
		return 0;

	const bool h1_cr = inHull1->mConvexRadius > 0.0f && !inHull1->mShrunkSoaX.empty();
	const bool h2_cr = inHull2->mConvexRadius > 0.0f && !inHull2->mShrunkSoaX.empty();
	const DirectHullSoASupport h1_excl {
		h1_cr ? inHull1->mShrunkSoaX.data() : inHull1->mPointsSoaX.data(),
		h1_cr ? inHull1->mShrunkSoaY.data() : inHull1->mPointsSoaY.data(),
		h1_cr ? inHull1->mShrunkSoaZ.data() : inHull1->mPointsSoaZ.data(),
		h1_cr ? uint(inHull1->mShrunkSoaX.size()) : uint(inHull1->mPointsSoaX.size())
	};
	const DirectHullSoASupport h2_excl {
		h2_cr ? inHull2->mShrunkSoaX.data() : inHull2->mPointsSoaX.data(),
		h2_cr ? inHull2->mShrunkSoaY.data() : inHull2->mPointsSoaY.data(),
		h2_cr ? inHull2->mShrunkSoaZ.data() : inHull2->mPointsSoaZ.data(),
		h2_cr ? uint(inHull2->mShrunkSoaX.size()) : uint(inHull2->mPointsSoaX.size())
	};
	const float cr1 = h1_cr ? inHull1->mConvexRadius : 0.0f;
	const float cr2 = h2_cr ? inHull2->mConvexRadius : 0.0f;

	const int pf_s7 = g_playforge_stage7_flags.load(std::memory_order_relaxed);
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	const bool track_stats = g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed);
	const bool has_warm = (gsk_mode >= 1 && g_playforge_gsk_tls.has_warm_axis && !g_playforge_gsk_tls.warm_axis.IsNearZero());

	// Step 2: Sqrt-free O(1) 1-axis separating axis early-out (skip AddBodyPair write when free COM axis already separates!)
	float gap_1axis = -FLT_MAX;
	if ((pf_s7 & 4) != 0)
	{
		Vec3 cand = has_warm ? g_playforge_gsk_tls.warm_axis : t;
		const float cand_len_sq = cand.LengthSq();
		if (cand_len_sq > 1.0e-8f)
		{
			float dt = cand.Dot(t);
			if (dt < 0.0f)
			{
				cand = -cand;
				dt = -dt;
			}
			const float md1 = sMaxDotSoA(h1_excl.mX, h1_excl.mY, h1_excl.mZ, h1_excl.mPaddedCount, cand);
			const Vec3 neg_a2 = -transform_2_to_1.Multiply3x3Transposed(cand);
			const float md2 = sMaxDotSoA(h2_excl.mX, h2_excl.mY, h2_excl.mZ, h2_excl.mPaddedCount, neg_a2);
			gap_1axis = dt - (md1 + md2);
			const float thresh = inMaxSeparationDistance + cr1 + cr2;
			if (gap_1axis > 0.0f && gap_1axis * gap_1axis > thresh * thresh * cand_len_sq)
			{
				if (use_stage10c && outSepMargin != nullptr)
					*outSepMargin = gap_1axis / sqrt(cand_len_sq) - thresh;
				if (has_warm && gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = cand;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				if (track_stats)
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return 0;
			}
		}
	}

	// Step 3: Hull face-normal SAT rejection (PlayForge v7-28: expand 8-wide SIMD plane prefilter gate to <=48 planes / <=64 pts for random hulls)
	const bool use_stage11a_sat = (g_playforge_stage11_flags.load(std::memory_order_relaxed) & 1) != 0;
	const size_t sat_max_planes = use_stage11a_sat ? 48 : 16;
	const size_t sat_max_points = use_stage11a_sat ? 64 : 24;
	if (gap_1axis >= 0.0f
		&& inHull1->mPlanes.size() <= sat_max_planes && inHull2->mPlanes.size() <= sat_max_planes
		&& inHull1->mPoints.size() <= sat_max_points && inHull2->mPoints.size() <= sat_max_points)
	{
		if (use_stage10c)
		{
			// Stage 10C / PlayForge v7-15: SIMD 8-wide/4-wide SoA plane backface pre-filter + zero self-sMaxDotSoA
			auto test_hull_planes_sat = [&](const ConvexHullShape *inRefHull, const DirectHullSoASupport &inOtherExcl, Vec3Arg inRelT, float inThresh, auto &&inTransformAxis, auto &&inStoreWarm) -> bool {
				const uint num_p = uint(inRefHull->mPlanes.size());
				if (!inRefHull->mPlanesSoaNX.empty())
				{
					const float *nx_p = inRefHull->mPlanesSoaNX.data();
					const float *ny_p = inRefHull->mPlanesSoaNY.data();
					const float *nz_p = inRefHull->mPlanesSoaNZ.data();
					const float *c_p  = inRefHull->mPlanesSoaC.data();
					const uint padded = uint(inRefHull->mPlanesSoaNX.size());
				#if defined(JPH_USE_AVX2)
					const __m256 vtx = _mm256_set1_ps(inRelT.GetX());
					const __m256 vty = _mm256_set1_ps(inRelT.GetY());
					const __m256 vtz = _mm256_set1_ps(inRelT.GetZ());
					const __m256 vth = _mm256_set1_ps(inThresh);
					alignas(32) float sd_arr[8];
					for (uint i = 0; i < padded; i += 8u)
					{
						const __m256 nx = _mm256_loadu_ps(nx_p + i);
						const __m256 ny = _mm256_loadu_ps(ny_p + i);
						const __m256 nz = _mm256_loadu_ps(nz_p + i);
						const __m256 c  = _mm256_loadu_ps(c_p + i);
					#if defined(JPH_USE_FMADD)
						const __m256 sd = _mm256_fmadd_ps(nx, vtx, _mm256_fmadd_ps(ny, vty, _mm256_fmadd_ps(nz, vtz, c)));
					#else
						const __m256 sd = _mm256_add_ps(_mm256_mul_ps(nx, vtx), _mm256_add_ps(_mm256_mul_ps(ny, vty), _mm256_add_ps(_mm256_mul_ps(nz, vtz), c)));
					#endif
						uint mask = uint(_mm256_movemask_ps(_mm256_cmp_ps(sd, vth, _CMP_GT_OQ)));
						if (mask == 0u)
							continue;
						_mm256_store_ps(sd_arr, sd);
						while (mask != 0u)
						{
							const uint lane = CountTrailingZeros(mask);
							mask &= mask - 1u;
							const uint pidx = i + lane;
							if (pidx >= num_p)
								break;
							const Vec3 n(nx_p[pidx], ny_p[pidx], nz_p[pidx]);
							const Vec3 neg_other = inTransformAxis(n);
							const float md_other = sMaxDotSoA(inOtherExcl.mX, inOtherExcl.mY, inOtherExcl.mZ, inOtherExcl.mPaddedCount, neg_other);
							const float margin = sd_arr[lane] - md_other - inThresh;
							if (margin > 0.0f)
							{
								if (outSepMargin != nullptr)
									*outSepMargin = margin;
								inStoreWarm(n);
								if (track_stats)
									g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
								return true;
							}
						}
					}
					return false;
				#else
					const Vec4 vtx = inRelT.SplatX(), vty = inRelT.SplatY(), vtz = inRelT.SplatZ();
					const Vec4 vth = Vec4::sReplicate(inThresh);
					alignas(16) float sd_arr[4];
					for (uint i = 0; i < padded; i += 4u)
					{
						const Vec4 nx = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(nx_p + i));
						const Vec4 ny = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(ny_p + i));
						const Vec4 nz = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(nz_p + i));
						const Vec4 c  = Vec4::sLoadFloat4(reinterpret_cast<const Float4 *>(c_p + i));
						const Vec4 sd = Vec4::sFusedMultiplyAdd(nx, vtx, Vec4::sFusedMultiplyAdd(ny, vty, Vec4::sFusedMultiplyAdd(nz, vtz, c)));
						uint mask = uint(Vec4::sGreater(sd, vth).GetTrues());
						if (mask == 0u)
							continue;
						sd.StoreFloat4(reinterpret_cast<Float4 *>(sd_arr));
						while (mask != 0u)
						{
							const uint lane = CountTrailingZeros(mask);
							mask &= mask - 1u;
							const uint pidx = i + lane;
							if (pidx >= num_p)
								break;
							const Vec3 n(nx_p[pidx], ny_p[pidx], nz_p[pidx]);
							const Vec3 neg_other = inTransformAxis(n);
							const float md_other = sMaxDotSoA(inOtherExcl.mX, inOtherExcl.mY, inOtherExcl.mZ, inOtherExcl.mPaddedCount, neg_other);
							const float margin = sd_arr[lane] - md_other - inThresh;
							if (margin > 0.0f)
							{
								if (outSepMargin != nullptr)
									*outSepMargin = margin;
								inStoreWarm(n);
								if (track_stats)
									g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
								return true;
							}
						}
					}
					return false;
				#endif
				}
				for (const Plane &p : inRefHull->mPlanes)
				{
					const Vec3 n = p.GetNormal();
					const float signed_d = n.Dot(inRelT) + p.GetConstant();
					if (signed_d <= inThresh)
						continue;
					const Vec3 neg_other = inTransformAxis(n);
					const float md_other = sMaxDotSoA(inOtherExcl.mX, inOtherExcl.mY, inOtherExcl.mZ, inOtherExcl.mPaddedCount, neg_other);
					const float margin = signed_d - md_other - inThresh;
					if (margin > 0.0f)
					{
						if (outSepMargin != nullptr)
							*outSepMargin = margin;
						inStoreWarm(n);
						if (track_stats)
							g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
						return true;
					}
				}
				return false;
			};

			const float thresh2 = inMaxSeparationDistance + cr2;
			if (test_hull_planes_sat(
					inHull1, h2_excl, t, thresh2,
					[&](Vec3Arg n1) { return -transform_2_to_1.Multiply3x3Transposed(n1); },
					[&](Vec3Arg n1) {
						if (gsk_mode >= 1)
						{
							g_playforge_gsk_tls.out_axis = n1;
							g_playforge_gsk_tls.has_out_axis = true;
						}
					}))
				return 0;

			const float thresh1 = inMaxSeparationDistance + cr1;
			const Vec3 neg_t_in_2 = -transform_2_to_1.Multiply3x3Transposed(t);
			if (test_hull_planes_sat(
					inHull2, h1_excl, neg_t_in_2, thresh1,
					[&](Vec3Arg n2) { return -transform_2_to_1.Multiply3x3(n2); },
					[&](Vec3Arg n2) {
						if (gsk_mode >= 1)
						{
							g_playforge_gsk_tls.out_axis = -transform_2_to_1.Multiply3x3(n2);
							g_playforge_gsk_tls.has_out_axis = true;
						}
					}))
				return 0;
		}
		else
		{
			const float thresh = inMaxSeparationDistance + cr1 + cr2;
			for (const Plane &p1 : inHull1->mPlanes)
			{
				const Vec3 n1 = p1.GetNormal();
				const float d1 = n1.Dot(t);
				if (d1 <= thresh)
					continue;
				const float md1 = sMaxDotSoA(h1_excl.mX, h1_excl.mY, h1_excl.mZ, h1_excl.mPaddedCount, n1);
				const Vec3 neg_n2 = -transform_2_to_1.Multiply3x3Transposed(n1);
				const float md2 = sMaxDotSoA(h2_excl.mX, h2_excl.mY, h2_excl.mZ, h2_excl.mPaddedCount, neg_n2);
				if (d1 - (md1 + md2) > thresh)
				{
					if (gsk_mode >= 1)
					{
						g_playforge_gsk_tls.out_axis = n1;
						g_playforge_gsk_tls.has_out_axis = true;
					}
					if (track_stats)
						g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
					return 0;
				}
			}

			const Vec3 t_in_2 = transform_2_to_1.Multiply3x3Transposed(t);
			for (const Plane &p2 : inHull2->mPlanes)
			{
				const Vec3 n2 = p2.GetNormal();
				const float d2 = -n2.Dot(t_in_2);
				if (d2 <= thresh)
					continue;
				const Vec3 n1 = transform_2_to_1.Multiply3x3(n2);
				const float md1 = sMaxDotSoA(h1_excl.mX, h1_excl.mY, h1_excl.mZ, h1_excl.mPaddedCount, -n1);
				const float md2 = sMaxDotSoA(h2_excl.mX, h2_excl.mY, h2_excl.mZ, h2_excl.mPaddedCount, n2);
				if (d2 - (md1 + md2) > thresh)
				{
					if (gsk_mode >= 1)
					{
						g_playforge_gsk_tls.out_axis = -n1;
						g_playforge_gsk_tls.has_out_axis = true;
					}
					if (track_stats)
						g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
					return 0;
				}
			}
		}
	}

	// Step 4: Direct zero-SupportBuffer, non-virtual inlined AVX2 GJK + out-of-line EPA
	Vec3 penetration_axis;
	if (has_warm)
	{
		penetration_axis = g_playforge_gsk_tls.warm_axis;
		if (track_stats)
			g_playforge_gsk_stats.gsk_warm_hits.fetch_add(1, std::memory_order_relaxed);
	}
	else
	{
		penetration_axis = t;
		if (penetration_axis.IsNearZero())
			penetration_axis = Vec3::sAxisX();
	}

	if (track_stats)
		g_playforge_gsk_stats.gjk_calls.fetch_add(1, std::memory_order_relaxed);

	float max_sep = inMaxSeparationDistance;
	Vec3 point1, point2;
	EPAPenetrationDepth pen_depth;
	const TransformedConvexObject<DirectHullSoASupport> transformed2_excl(transform_2_to_1, h2_excl);
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		h1_excl, cr1 + max_sep, transformed2_excl, cr2, inCollisionTolerance, penetration_axis, point1, point2);

	switch (status)
	{
	case EPAPenetrationDepth::EStatus::Colliding:
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = penetration_axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
		break;

	case EPAPenetrationDepth::EStatus::NotColliding:
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = penetration_axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
		return 0;

	case EPAPenetrationDepth::EStatus::Indeterminate:
		{
			if (track_stats)
				g_playforge_gsk_stats.epa_calls.fetch_add(1, std::memory_order_relaxed);

			// PlayForge v7-8: Shrunk hulls (cr1+cr2 > 0) already intersect -> unshrunk flat hulls penetrate deeply; skip spherical AddConvexRadius!
			max_sep = (cr1 + cr2 > 0.0f) ? 0.0f : min(max_sep, 1.0f);
			const DirectHullSoASupport h1_incl { inHull1->mPointsSoaX.data(), inHull1->mPointsSoaY.data(), inHull1->mPointsSoaZ.data(), uint(inHull1->mPointsSoaX.size()) };
			const DirectHullSoASupport h2_incl { inHull2->mPointsSoaX.data(), inHull2->mPointsSoaY.data(), inHull2->mPointsSoaZ.data(), uint(inHull2->mPointsSoaX.size()) };
			if (!sRunDirectHullHullEPA(pen_depth, h1_incl, h2_incl, transform_2_to_1, max_sep, inPenetrationTolerance, penetration_axis, point1, point2))
			{
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = penetration_axis;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				return 0;
			}
			if (gsk_mode >= 1)
			{
				g_playforge_gsk_tls.out_axis = penetration_axis;
				g_playforge_gsk_tls.has_out_axis = true;
			}
			break;
		}
	}

	const float penetration_axis_len = penetration_axis.Length();
	if (penetration_axis_len <= 0.0f)
		return -1;

	const float penetration_depth = (point2 - point1).Length() - max_sep;
	const Vec3 pen_unit_local = penetration_axis * (1.0f / penetration_axis_len);
	point1 -= pen_unit_local * max_sep;

	// PlayForge v7-15: Local-space supporting face & manifold clipping in Hull 1's frame (zero Mat44 transform2,
	// zero transform on all face1 vertices, and only rotates final <= 4 pruned contact points to world space!)
	auto get_supporting_face_local = [](const ConvexHullShape *inHull, Vec3Arg inDir, SupportingFace &outVertices) {
		uint best_face_idx = 0;
		if (!inHull->mPlanesSoaNX.empty())
		{
			best_face_idx = sFindMinPlaneDotSoA(inHull->mPlanesSoaNX.data(), inHull->mPlanesSoaNY.data(), inHull->mPlanesSoaNZ.data(), uint(inHull->mPlanes.size()), uint(inHull->mPlanesSoaNX.size()), inDir);
		}
		else
		{
			const Plane *planes = inHull->mPlanes.data();
			const uint num_planes = uint(inHull->mPlanes.size());
			float best_dot = planes[0].GetNormal().Dot(inDir);
			for (uint i = 1; i < num_planes; ++i)
			{
				const float dot = planes[i].GetNormal().Dot(inDir);
				if (dot < best_dot)
				{
					best_dot = dot;
					best_face_idx = i;
				}
			}
		}
		const Face &best_face = inHull->mFaces[best_face_idx];
		const uint8 *first_vtx = inHull->mVertexIdx.data() + best_face.mFirstVertex;
		const uint8 *end_vtx = first_vtx + best_face.mNumVertices;
		const int max_vertices = int(outVertices.capacity()) / 2;
		const int delta_vtx = (int(best_face.mNumVertices) + max_vertices) / max_vertices;
		const Point *pts = inHull->mPoints.data();
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			outVertices.push_back(pts[*v].mPosition);
	};

	SupportingFace face1, face2;
	get_supporting_face_local(inHull1, -penetration_axis, face1);
	{
		const Vec3 dir2 = transform_2_to_1.Multiply3x3Transposed(penetration_axis);
		uint best_face_idx = 0;
		if (!inHull2->mPlanesSoaNX.empty())
		{
			best_face_idx = sFindMinPlaneDotSoA(inHull2->mPlanesSoaNX.data(), inHull2->mPlanesSoaNY.data(), inHull2->mPlanesSoaNZ.data(), uint(inHull2->mPlanes.size()), uint(inHull2->mPlanesSoaNX.size()), dir2);
		}
		else
		{
			const Plane *planes = inHull2->mPlanes.data();
			const uint num_planes = uint(inHull2->mPlanes.size());
			float best_dot = planes[0].GetNormal().Dot(dir2);
			for (uint i = 1; i < num_planes; ++i)
			{
				const float dot = planes[i].GetNormal().Dot(dir2);
				if (dot < best_dot)
				{
					best_dot = dot;
					best_face_idx = i;
				}
			}
		}
		const Face &best_face = inHull2->mFaces[best_face_idx];
		const uint8 *first_vtx = inHull2->mVertexIdx.data() + best_face.mFirstVertex;
		const uint8 *end_vtx = first_vtx + best_face.mNumVertices;
		const int max_vertices = int(face2.capacity()) / 2;
		const int delta_vtx = (int(best_face.mNumVertices) + max_vertices) / max_vertices;
		const Point *pts = inHull2->mPoints.data();
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			face2.push_back(transform_2_to_1 * pts[*v].mPosition);
	}

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mPenetrationDepth = penetration_depth;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	ManifoldBetweenTwoFaces(point1, point2, penetration_axis, inManifoldTolerance, face1, face2, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	if (outManifold.mRelativeContactPointsOn1.size() > 4)
		PruneContactPoints(pen_unit_local, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	const Mat44 transform1 = Mat44::sRotation(inRot1);
	outManifold.mWorldSpaceNormal = transform1.Multiply3x3(pen_unit_local);
	for (Vec3 &p : outManifold.mRelativeContactPointsOn1)
		p = transform1.Multiply3x3(p);
	for (Vec3 &p : outManifold.mRelativeContactPointsOn2)
		p = transform1.Multiply3x3(p);

	return 1;
}

int ConvexHullShape::sCollideConvexHullVsBoxDirect(const ConvexHullShape *inHull, const BoxShape *inBox, Mat44Arg inHullTransform, Mat44Arg inBoxTransform, bool inSwap, float inMaxSeparationDistance, float inCollisionTolerance, float inPenetrationTolerance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin)
{
	if (inHull->mPointsSoaX.empty() || inHull->mPlanes.empty())
		return -1;

	const bool use_stage10c = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 8) != 0;

	const Mat44 box_to_hull = inHullTransform.InversedRotationTranslation() * inBoxTransform;
	if (!(box_to_hull.GetTranslation().LengthSq() >= 0.0f) || !(box_to_hull.GetColumn3(0).LengthSq() >= 0.0f))
		return 0;
	const Vec3 he = inBox->GetHalfExtent();

	// Step 1: OBB overlap reject first
	AABox hull_bbox = inHull->mLocalBounds;
	hull_bbox.ExpandBy(Vec3::sReplicate(inMaxSeparationDistance));
	if (!OrientedBox(box_to_hull, AABox(-he, he)).Overlaps(hull_bbox))
		return 0;

	const Vec3 t = box_to_hull.GetTranslation();
	const bool h_cr = inHull->mConvexRadius > 0.0f && !inHull->mShrunkSoaX.empty();
	const DirectHullSoASupport h_excl {
		h_cr ? inHull->mShrunkSoaX.data() : inHull->mPointsSoaX.data(),
		h_cr ? inHull->mShrunkSoaY.data() : inHull->mPointsSoaY.data(),
		h_cr ? inHull->mShrunkSoaZ.data() : inHull->mPointsSoaZ.data(),
		h_cr ? uint(inHull->mShrunkSoaX.size()) : uint(inHull->mPointsSoaX.size())
	};
	const float cr_hull = h_cr ? inHull->mConvexRadius : 0.0f;
	const float cr_box = inBox->GetConvexRadius();
	const Vec3 inner_he = Vec3::sMax(he - Vec3::sReplicate(cr_box), Vec3::sZero());

	const int pf_s7 = g_playforge_stage7_flags.load(std::memory_order_relaxed);
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	const bool track_stats = g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed);
	const bool has_warm = (gsk_mode >= 1 && g_playforge_gsk_tls.has_warm_axis && !g_playforge_gsk_tls.warm_axis.IsNearZero());
	const Vec3 warm_in_hull = has_warm
		? (inSwap ? -box_to_hull.Multiply3x3(g_playforge_gsk_tls.warm_axis) : g_playforge_gsk_tls.warm_axis)
		: Vec3::sZero();

	// Step 2 (Stage 7B-1): Sqrt-free O(1) 1-axis separating axis early-out
	if ((pf_s7 & 4) != 0)
	{
		Vec3 cand = (has_warm && !warm_in_hull.IsNearZero()) ? warm_in_hull : t;
		const float cand_len_sq = cand.LengthSq();
		if (cand_len_sq > 1.0e-8f)
		{
			float dt = cand.Dot(t);
			if (dt < 0.0f)
			{
				cand = -cand;
				dt = -dt;
			}
			const float md_hull = sMaxDotSoA(h_excl.mX, h_excl.mY, h_excl.mZ, h_excl.mPaddedCount, cand);
			const Vec3 a_box = box_to_hull.Multiply3x3Transposed(cand);
			const float md_box = inner_he.Dot(a_box.Abs());
			const float gap = dt - (md_hull + md_box);
			const float thresh = inMaxSeparationDistance + cr_hull + cr_box;
			if (gap > 0.0f && gap * gap > thresh * thresh * cand_len_sq)
			{
				if (use_stage10c && outSepMargin != nullptr)
					*outSepMargin = gap / sqrt(cand_len_sq) - thresh;
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = inSwap ? -a_box : cand;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				if (track_stats)
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return 0;
			}
		}
	}

	// Step 3 (Stage 7B-3): Direct zero-SupportBuffer, non-virtual inlined AVX2/AABox GJK + out-of-line EPA
	Vec3 penetration_axis;
	if (has_warm && !warm_in_hull.IsNearZero())
	{
		penetration_axis = warm_in_hull;
		if (track_stats)
			g_playforge_gsk_stats.gsk_warm_hits.fetch_add(1, std::memory_order_relaxed);
	}
	else
	{
		penetration_axis = t;
		if (penetration_axis.IsNearZero())
			penetration_axis = Vec3::sAxisX();
	}

	if (track_stats)
		g_playforge_gsk_stats.gjk_calls.fetch_add(1, std::memory_order_relaxed);

	float max_sep = inMaxSeparationDistance;
	Vec3 point_hull, point_box;
	EPAPenetrationDepth pen_depth;
	const AABox box_excl(-inner_he, inner_he);
	const TransformedConvexObject<AABox> transformed_box_excl(box_to_hull, box_excl);
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		h_excl, cr_hull + max_sep, transformed_box_excl, cr_box, inCollisionTolerance, penetration_axis, point_hull, point_box);

	auto save_out_axis = [&]() {
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = inSwap ? -box_to_hull.Multiply3x3Transposed(penetration_axis) : penetration_axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
	};

	switch (status)
	{
	case EPAPenetrationDepth::EStatus::Colliding:
		save_out_axis();
		break;

	case EPAPenetrationDepth::EStatus::NotColliding:
		save_out_axis();
		return 0;

	case EPAPenetrationDepth::EStatus::Indeterminate:
		{
			if (track_stats)
				g_playforge_gsk_stats.epa_calls.fetch_add(1, std::memory_order_relaxed);

			// PlayForge v7-8: Shrunk hull+box (cr_hull+cr_box > 0) already intersect -> unshrunk flat polytopes penetrate deeply; skip spherical AddConvexRadius!
			max_sep = (cr_hull + cr_box > 0.0f) ? 0.0f : min(max_sep, 1.0f);
			const DirectHullSoASupport h_incl { inHull->mPointsSoaX.data(), inHull->mPointsSoaY.data(), inHull->mPointsSoaZ.data(), uint(inHull->mPointsSoaX.size()) };
			if (!sRunDirectHullBoxEPA(pen_depth, h_incl, he, box_to_hull, max_sep, inPenetrationTolerance, penetration_axis, point_hull, point_box))
			{
				save_out_axis();
				return 0;
			}
			save_out_axis();
			break;
		}
	}

	const float penetration_axis_len = penetration_axis.Length();
	if (penetration_axis_len <= 0.0f)
		return -1;

	const float penetration_depth = (point_box - point_hull).Length() - max_sep;
	point_hull -= penetration_axis * (max_sep / penetration_axis_len);

	const Vec3 p_hull_w = inHullTransform * point_hull;
	const Vec3 p_box_w = inHullTransform * point_box;
	const Vec3 pen_hull_w = inHullTransform.Multiply3x3(penetration_axis);

	// Supporting face of Hull (unscaled, sqrt-free, AVX2/NEON SoA)
	SupportingFace hull_face, box_face;
	{
		const Vec3 dir = -penetration_axis;
		uint best_face_idx = 0;
		if (!inHull->mPlanesSoaNX.empty())
		{
			best_face_idx = sFindMinPlaneDotSoA(inHull->mPlanesSoaNX.data(), inHull->mPlanesSoaNY.data(), inHull->mPlanesSoaNZ.data(), uint(inHull->mPlanes.size()), uint(inHull->mPlanesSoaNX.size()), dir);
		}
		else
		{
			const Plane *planes = inHull->mPlanes.data();
			const uint num_planes = uint(inHull->mPlanes.size());
			float best_dot = planes[0].GetNormal().Dot(dir);
			for (uint i = 1; i < num_planes; ++i)
			{
				const float dot = planes[i].GetNormal().Dot(dir);
				if (dot < best_dot)
				{
					best_dot = dot;
					best_face_idx = i;
				}
			}
		}
		const Face &best_face = inHull->mFaces[best_face_idx];
		const uint8 *first_vtx = inHull->mVertexIdx.data() + best_face.mFirstVertex;
		const uint8 *end_vtx = first_vtx + best_face.mNumVertices;
		const int max_vertices = int(hull_face.capacity()) / 2;
		const int delta_vtx = (int(best_face.mNumVertices) + max_vertices) / max_vertices;
		const Point *pts = inHull->mPoints.data();
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			hull_face.push_back(inHullTransform * pts[*v].mPosition);
	}

	// Supporting face of Box
	AABox(-he, he).GetSupportingFace(box_to_hull.Multiply3x3Transposed(penetration_axis), box_face);
	for (Vec3 &v : box_face)
		v = inBoxTransform * v;

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mPenetrationDepth = penetration_depth;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	if (!inSwap)
	{
		outManifold.mWorldSpaceNormal = pen_hull_w.Normalized();
		ManifoldBetweenTwoFaces(p_hull_w, p_box_w, pen_hull_w, inManifoldTolerance, hull_face, box_face, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
	}
	else
	{
		const Vec3 pen_w = -pen_hull_w;
		outManifold.mWorldSpaceNormal = pen_w.Normalized();
		ManifoldBetweenTwoFaces(p_box_w, p_hull_w, pen_w, inManifoldTolerance, box_face, hull_face, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
	}

	if (outManifold.mRelativeContactPointsOn1.size() > 4)
		PruneContactPoints(outManifold.mWorldSpaceNormal, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	return 1;
}

int ConvexHullShape::sCollideConvexHullVsBoxDirectQuat(const ConvexHullShape *inHull, const BoxShape *inBox, QuatArg inHullRot, QuatArg inBoxRot, Vec3Arg inHullToBoxDelta, bool inSwap, float inMaxSeparationDistance, float inCollisionTolerance, float inPenetrationTolerance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin, Vec3 *ioRelPos, Quat *ioRelRot, bool *ioHasRel)
{
	if (inHull->mPointsSoaX.empty() || inHull->mPlanes.empty())
		return -1;

	const Vec3 he = inBox->GetHalfExtent();
	const bool use_stage10c = (g_playforge_stage10_flags.load(std::memory_order_relaxed) & 8) != 0;

	// Step 0: Tight bounding-sphere early reject before quaternions or matrices
	const float r_box_sq = he.LengthSq();
	const float r_sum = inHull->mBoundingRadius + sqrt(r_box_sq) + inMaxSeparationDistance;
	const float dist_sq = inHullToBoxDelta.LengthSq();
	if (!(dist_sq <= r_sum * r_sum))
	{
		if (use_stage10c && outSepMargin != nullptr && dist_sq >= 0.0f)
		{
			const float m = sqrt(dist_sq) - r_sum;
			if (m > 0.0f)
				*outSepMargin = m;
		}
		return 0;
	}

	Vec3 t;
	Quat q_box_to_hull;
	if (ioHasRel != nullptr && *ioHasRel)
	{
		t = *ioRelPos;
		q_box_to_hull = *ioRelRot;
	}
	else
	{
		const Quat qh_inv = inHullRot.Conjugated();
		t = qh_inv * inHullToBoxDelta;
		q_box_to_hull = qh_inv * inBoxRot;
		if (ioHasRel != nullptr)
		{
			*ioRelPos = t;
			*ioRelRot = q_box_to_hull;
			*ioHasRel = true;
		}
	}
	const Mat44 box_to_hull = Mat44::sRotationTranslation(q_box_to_hull, t);
	if (!(box_to_hull.GetColumn3(0).LengthSq() >= 0.0f))
		return 0;

	// Step 1: OBB overlap reject
	AABox hull_bbox = inHull->mLocalBounds;
	hull_bbox.ExpandBy(Vec3::sReplicate(inMaxSeparationDistance));
	if (!OrientedBox(box_to_hull, AABox(-he, he)).Overlaps(hull_bbox))
		return 0;

	const bool h_cr = inHull->mConvexRadius > 0.0f && !inHull->mShrunkSoaX.empty();
	const DirectHullSoASupport h_excl {
		h_cr ? inHull->mShrunkSoaX.data() : inHull->mPointsSoaX.data(),
		h_cr ? inHull->mShrunkSoaY.data() : inHull->mPointsSoaY.data(),
		h_cr ? inHull->mShrunkSoaZ.data() : inHull->mPointsSoaZ.data(),
		h_cr ? uint(inHull->mShrunkSoaX.size()) : uint(inHull->mPointsSoaX.size())
	};
	const float cr_hull = h_cr ? inHull->mConvexRadius : 0.0f;
	const float cr_box = inBox->GetConvexRadius();
	const Vec3 inner_he = Vec3::sMax(he - Vec3::sReplicate(cr_box), Vec3::sZero());

	const int pf_s7 = g_playforge_stage7_flags.load(std::memory_order_relaxed);
	const int gsk_mode = g_playforge_gsk_mode.load(std::memory_order_relaxed);
	const bool track_stats = g_playforge_narrow_stats_enabled.load(std::memory_order_relaxed);
	const bool has_warm = (gsk_mode >= 1 && g_playforge_gsk_tls.has_warm_axis && !g_playforge_gsk_tls.warm_axis.IsNearZero());
	const Vec3 warm_in_hull = has_warm
		? (inSwap ? -box_to_hull.Multiply3x3(g_playforge_gsk_tls.warm_axis) : g_playforge_gsk_tls.warm_axis)
		: Vec3::sZero();

	// Step 2: Sqrt-free O(1) 1-axis separating axis early-out
	if ((pf_s7 & 4) != 0)
	{
		Vec3 cand = (has_warm && !warm_in_hull.IsNearZero()) ? warm_in_hull : t;
		const float cand_len_sq = cand.LengthSq();
		if (cand_len_sq > 1.0e-8f)
		{
			float dt = cand.Dot(t);
			if (dt < 0.0f)
			{
				cand = -cand;
				dt = -dt;
			}
			const float md_hull = sMaxDotSoA(h_excl.mX, h_excl.mY, h_excl.mZ, h_excl.mPaddedCount, cand);
			const Vec3 a_box = box_to_hull.Multiply3x3Transposed(cand);
			const float md_box = inner_he.Dot(a_box.Abs());
			const float gap = dt - (md_hull + md_box);
			const float thresh = inMaxSeparationDistance + cr_hull + cr_box;
			if (gap > 0.0f && gap * gap > thresh * thresh * cand_len_sq)
			{
				if (use_stage10c && outSepMargin != nullptr)
					*outSepMargin = gap / sqrt(cand_len_sq) - thresh;
				if (gsk_mode >= 1)
				{
					g_playforge_gsk_tls.out_axis = inSwap ? -a_box : cand;
					g_playforge_gsk_tls.has_out_axis = true;
				}
				if (track_stats)
					g_playforge_gsk_stats.gsk_early_sep.fetch_add(1, std::memory_order_relaxed);
				return 0;
			}
		}
	}

	// Step 3: Direct non-virtual inlined GJK + out-of-line EPA
	Vec3 penetration_axis;
	if (has_warm && !warm_in_hull.IsNearZero())
	{
		penetration_axis = warm_in_hull;
		if (track_stats)
			g_playforge_gsk_stats.gsk_warm_hits.fetch_add(1, std::memory_order_relaxed);
	}
	else
	{
		penetration_axis = t;
		if (penetration_axis.IsNearZero())
			penetration_axis = Vec3::sAxisX();
	}

	if (track_stats)
		g_playforge_gsk_stats.gjk_calls.fetch_add(1, std::memory_order_relaxed);

	float max_sep = inMaxSeparationDistance;
	Vec3 point_hull, point_box;
	EPAPenetrationDepth pen_depth;
	const AABox box_excl(-inner_he, inner_he);
	const TransformedConvexObject<AABox> transformed_box_excl(box_to_hull, box_excl);
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		h_excl, cr_hull + max_sep, transformed_box_excl, cr_box, inCollisionTolerance, penetration_axis, point_hull, point_box);

	auto save_out_axis = [&]() {
		if (gsk_mode >= 1)
		{
			g_playforge_gsk_tls.out_axis = inSwap ? -box_to_hull.Multiply3x3Transposed(penetration_axis) : penetration_axis;
			g_playforge_gsk_tls.has_out_axis = true;
		}
	};

	switch (status)
	{
	case EPAPenetrationDepth::EStatus::Colliding:
		save_out_axis();
		break;

	case EPAPenetrationDepth::EStatus::NotColliding:
		save_out_axis();
		return 0;

	case EPAPenetrationDepth::EStatus::Indeterminate:
		{
			if (track_stats)
				g_playforge_gsk_stats.epa_calls.fetch_add(1, std::memory_order_relaxed);

			max_sep = (cr_hull + cr_box > 0.0f) ? 0.0f : min(max_sep, 1.0f);
			const DirectHullSoASupport h_incl { inHull->mPointsSoaX.data(), inHull->mPointsSoaY.data(), inHull->mPointsSoaZ.data(), uint(inHull->mPointsSoaX.size()) };
			if (!sRunDirectHullBoxEPA(pen_depth, h_incl, he, box_to_hull, max_sep, inPenetrationTolerance, penetration_axis, point_hull, point_box))
			{
				save_out_axis();
				return 0;
			}
			save_out_axis();
			break;
		}
	}

	const float penetration_axis_len = penetration_axis.Length();
	if (penetration_axis_len <= 0.0f)
		return -1;

	const float penetration_depth = (point_box - point_hull).Length() - max_sep;
	const Vec3 pen_unit_hull = penetration_axis * (1.0f / penetration_axis_len);
	point_hull -= pen_unit_hull * max_sep;

	// Local-space supporting faces in Hull frame (zero transform on Hull face vertices!)
	SupportingFace hull_face, box_face;
	{
		const Vec3 dir = -penetration_axis;
		uint best_face_idx = 0;
		if (!inHull->mPlanesSoaNX.empty())
		{
			best_face_idx = sFindMinPlaneDotSoA(inHull->mPlanesSoaNX.data(), inHull->mPlanesSoaNY.data(), inHull->mPlanesSoaNZ.data(), uint(inHull->mPlanes.size()), uint(inHull->mPlanesSoaNX.size()), dir);
		}
		else
		{
			const Plane *planes = inHull->mPlanes.data();
			const uint num_planes = uint(inHull->mPlanes.size());
			float best_dot = planes[0].GetNormal().Dot(dir);
			for (uint i = 1; i < num_planes; ++i)
			{
				const float dot = planes[i].GetNormal().Dot(dir);
				if (dot < best_dot)
				{
					best_dot = dot;
					best_face_idx = i;
				}
			}
		}
		const Face &best_face = inHull->mFaces[best_face_idx];
		const uint8 *first_vtx = inHull->mVertexIdx.data() + best_face.mFirstVertex;
		const uint8 *end_vtx = first_vtx + best_face.mNumVertices;
		const int max_vertices = int(hull_face.capacity()) / 2;
		const int delta_vtx = (int(best_face.mNumVertices) + max_vertices) / max_vertices;
		const Point *pts = inHull->mPoints.data();
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			hull_face.push_back(pts[*v].mPosition);
	}

	AABox(-he, he).GetSupportingFace(box_to_hull.Multiply3x3Transposed(penetration_axis), box_face);
	for (Vec3 &v : box_face)
		v = box_to_hull * v;

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mPenetrationDepth = penetration_depth;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	const Mat44 R_hull = Mat44::sRotation(inHullRot);
	if (!inSwap)
	{
		ManifoldBetweenTwoFaces(point_hull, point_box, penetration_axis, inManifoldTolerance, hull_face, box_face, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
		if (outManifold.mRelativeContactPointsOn1.size() > 4)
			PruneContactPoints(pen_unit_hull, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
		outManifold.mWorldSpaceNormal = R_hull.Multiply3x3(pen_unit_hull);
		for (Vec3 &p : outManifold.mRelativeContactPointsOn1)
			p = R_hull.Multiply3x3(p);
		for (Vec3 &p : outManifold.mRelativeContactPointsOn2)
			p = R_hull.Multiply3x3(p);
	}
	else
	{
		ManifoldBetweenTwoFaces(point_box, point_hull, -penetration_axis, inManifoldTolerance, box_face, hull_face, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
		outManifold.mWorldSpaceNormal = R_hull.Multiply3x3(-pen_unit_hull);
		const Vec3 hull_rel_to_box = -inHullToBoxDelta;
		for (Vec3 &p : outManifold.mRelativeContactPointsOn1)
			p = hull_rel_to_box + R_hull.Multiply3x3(p);
		for (Vec3 &p : outManifold.mRelativeContactPointsOn2)
			p = hull_rel_to_box + R_hull.Multiply3x3(p);
		if (outManifold.mRelativeContactPointsOn1.size() > 4)
			PruneContactPoints(outManifold.mWorldSpaceNormal, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
	}

	return 1;
}

int ConvexHullShape::sCollideConvexHullVsSphereDirect(const ConvexHullShape *inHull, const SphereShape *inSphere, QuatArg inHullRot, Vec3Arg inDeltaPos, bool inSwap, float inMaxSeparationDistance, float inCollisionTolerance, float inPenetrationTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin)
{
	if (inHull->mPointsSoaX.empty() || inHull->mPlanes.empty())
		return -1;

	const float rS = inSphere->GetRadius();
	const float max_dist = rS + inMaxSeparationDistance;

	// Step 0: Tight bounding sphere early-out (zero Mat44, NaN-safe)
	const float d2 = inDeltaPos.LengthSq();
	const float r_sum = inHull->mBoundingRadius + max_dist;
	if (!(d2 <= r_sum * r_sum))
	{
		if (outSepMargin != nullptr && d2 >= 0.0f)
			*outSepMargin = sqrt(d2) - r_sum;
		return 0;
	}

	const Vec3 c_local = inHullRot.Conjugated() * inDeltaPos;
	if (!(c_local.LengthSq() >= 0.0f))
		return 0;

	// Step 1: Local AABB distance early-out
	const Vec3 closest_aabb = Vec3::sClamp(c_local, inHull->mLocalBounds.mMin, inHull->mLocalBounds.mMax);
	const float aabb_d2 = (c_local - closest_aabb).LengthSq();
	if (!(aabb_d2 <= max_dist * max_dist))
	{
		if (outSepMargin != nullptr && aabb_d2 >= 0.0f)
			*outSepMargin = sqrt(aabb_d2) - max_dist;
		return 0;
	}

	// Step 2: Exact hull face-plane signed distance check (O(F) dot products, zero sMaxDotSoA)
	const Plane *planes = inHull->mPlanes.data();
	const uint num_planes = uint(inHull->mPlanes.size());
	float max_sd = -FLT_MAX;
	uint best_plane_idx = 0;
	for (uint i = 0; i < num_planes; ++i)
	{
		const float sd = planes[i].SignedDistance(c_local);
		if (!(sd <= max_dist))
		{
			if (outSepMargin != nullptr && sd >= 0.0f)
				*outSepMargin = sd - max_dist;
			return 0;
		}
		if (sd > max_sd)
		{
			max_sd = sd;
			best_plane_idx = i;
		}
	}

	const Vec3 hull_rel_offset = inSwap ? -inDeltaPos : Vec3::sZero();
	auto emit_sphere_contact = [&](Vec3Arg inNormalLocal, Vec3Arg inPointHullLocal, Vec3Arg inPointSphereLocal, float inPenDepth) -> int {
		const Vec3 n_world = inHullRot * inNormalLocal;
		const Vec3 p_hull_w = (inHullRot * inPointHullLocal) + hull_rel_offset;
		const Vec3 p_sphere_w = (inHullRot * inPointSphereLocal) + hull_rel_offset;
		outManifold.mBaseOffset = inBaseOffset;
		outManifold.mPenetrationDepth = inPenDepth;
		outManifold.mSubShapeID1 = SubShapeID();
		outManifold.mSubShapeID2 = SubShapeID();
		outManifold.mRelativeContactPointsOn1.clear();
		outManifold.mRelativeContactPointsOn2.clear();
		if (!inSwap)
		{
			outManifold.mWorldSpaceNormal = n_world;
			outManifold.mRelativeContactPointsOn1.push_back(p_hull_w);
			outManifold.mRelativeContactPointsOn2.push_back(p_sphere_w);
		}
		else
		{
			outManifold.mWorldSpaceNormal = -n_world;
			outManifold.mRelativeContactPointsOn1.push_back(p_sphere_w);
			outManifold.mRelativeContactPointsOn2.push_back(p_hull_w);
		}
		return 1;
	};

	const bool h_cr = inHull->mConvexRadius > 0.0f && !inHull->mShrunkSoaX.empty();
	const float cr_hull = h_cr ? inHull->mConvexRadius : 0.0f;

	// Analytical hit shortcut 1: sphere center strictly inside hull
	if (max_sd <= 0.0f)
	{
		const Vec3 n_local = planes[best_plane_idx].GetNormal();
		const Vec3 p_hull = c_local - n_local * max_sd;
		const Vec3 p_sphere = c_local - n_local * rS;
		return emit_sphere_contact(n_local, p_hull, p_sphere, rS - max_sd);
	}

	// Analytical hit shortcut 2: sphere center projects strictly onto flat interior of best_plane (outside rounded edge margin)
	{
		const Vec3 n_best = planes[best_plane_idx].GetNormal();
		const Vec3 p_proj = c_local - n_best * max_sd;
		const float edge_tol = -cr_hull - 1.0e-5f;
		bool inside_flat_face = true;
		for (uint i = 0; i < num_planes; ++i)
		{
			if (i != best_plane_idx && planes[i].SignedDistance(p_proj) > edge_tol)
			{
				inside_flat_face = false;
				break;
			}
		}
		if (inside_flat_face)
		{
			const Vec3 p_sphere = c_local - n_best * rS;
			return emit_sphere_contact(n_best, p_proj, p_sphere, rS - max_sd);
		}
	}

	// Step 3: Edge/vertex Voronoi region -> direct stackless AVX2 GJK (+ out-of-line EPA if needed)
	const DirectHullSoASupport h_excl {
		h_cr ? inHull->mShrunkSoaX.data() : inHull->mPointsSoaX.data(),
		h_cr ? inHull->mShrunkSoaY.data() : inHull->mPointsSoaY.data(),
		h_cr ? inHull->mShrunkSoaZ.data() : inHull->mPointsSoaZ.data(),
		h_cr ? uint(inHull->mShrunkSoaX.size()) : uint(inHull->mPointsSoaX.size())
	};

	Vec3 penetration_axis = c_local.IsNearZero() ? planes[best_plane_idx].GetNormal() : c_local;
	float max_sep = inMaxSeparationDistance;
	Vec3 point_hull, point_sphere;
	EPAPenetrationDepth pen_depth;
	const DirectPointSupport pt_support { c_local };
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		h_excl, cr_hull + max_sep, pt_support, rS, inCollisionTolerance, penetration_axis, point_hull, point_sphere);

	switch (status)
	{
	case EPAPenetrationDepth::EStatus::Colliding:
		break;

	case EPAPenetrationDepth::EStatus::NotColliding:
		return 0;

	case EPAPenetrationDepth::EStatus::Indeterminate:
		{
			max_sep = min(max_sep, 1.0f);
			const DirectHullSoASupport h_incl { inHull->mPointsSoaX.data(), inHull->mPointsSoaY.data(), inHull->mPointsSoaZ.data(), uint(inHull->mPointsSoaX.size()) };
			if (!sRunDirectHullSphereEPA(pen_depth, h_incl, c_local, rS, max_sep, inPenetrationTolerance, penetration_axis, point_hull, point_sphere))
				return 0;
			break;
		}
	}

	const float pen_len = penetration_axis.Length();
	if (!(pen_len > 1.0e-6f))
		return -1;

	const Vec3 n_local = penetration_axis / pen_len;
	const float pen_depth_val = (point_sphere - point_hull).Length() - max_sep;
	if (!(pen_depth_val >= -10.0f && pen_depth_val <= 10.0f) || point_hull.IsNaN() || point_sphere.IsNaN() || n_local.IsNaN())
		return -1;
	point_hull -= n_local * max_sep;
	return emit_sphere_contact(n_local, point_hull, point_sphere, pen_depth_val);
}

int ConvexHullShape::sCollideConvexHullVsCapsuleDirect(const ConvexHullShape *inHull, const CapsuleShape *inCapsule, QuatArg inHullRot, QuatArg inCapRot, Vec3Arg inDeltaPos, bool inSwap, float inMaxSeparationDistance, float inCollisionTolerance, float inPenetrationTolerance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin)
{
	if (inHull->mPointsSoaX.empty() || inHull->mPlanes.empty())
		return -1;

	const float rC = inCapsule->GetRadius();
	const float hC = inCapsule->GetHalfHeightOfCylinder();
	const float max_dist = rC + inMaxSeparationDistance;

	// Step 0: Tight bounding sphere early-out (zero Mat44, NaN-safe)
	const float d2 = inDeltaPos.LengthSq();
	const float r_sum = inHull->mBoundingRadius + hC + max_dist;
	if (!(d2 <= r_sum * r_sum))
	{
		if (outSepMargin != nullptr && d2 >= 0.0f)
			*outSepMargin = sqrt(d2) - r_sum;
		return 0;
	}

	const Quat inv_hull_rot = inHullRot.Conjugated();
	const Vec3 C = inv_hull_rot * inDeltaPos;
	const Vec3 d = (inv_hull_rot * inCapRot).RotateAxisY();
	if (!(C.LengthSq() >= 0.0f) || !(d.LengthSq() >= 0.0f))
		return 0;

	// Step 1: Local AABB vs capsule-segment AABB early-out (NaN-safe)
	const Vec3 seg_ext = d.Abs() * hC + Vec3::sReplicate(max_dist);
	if (!Vec3::sLessOrEqual(C - seg_ext, inHull->mLocalBounds.mMax).TestAllXYZTrue()
		|| !Vec3::sLessOrEqual(inHull->mLocalBounds.mMin, C + seg_ext).TestAllXYZTrue())
		return 0;

	// Step 2: Exact hull face-plane SAT check against capsule segment (O(F), zero sMaxDotSoA)
	const Plane *planes = inHull->mPlanes.data();
	const uint num_planes = uint(inHull->mPlanes.size());
	for (uint i = 0; i < num_planes; ++i)
	{
		const Vec3 n = planes[i].GetNormal();
		const float sd_min = n.Dot(C) + planes[i].GetConstant() - hC * abs(n.Dot(d));
		if (!(sd_min <= max_dist))
		{
			if (outSepMargin != nullptr && sd_min >= 0.0f)
				*outSepMargin = sd_min - max_dist;
			return 0;
		}
	}

	// Step 3: Direct stackless AVX2 GJK (+ out-of-line EPA if needed) with 2-point segment support
	const bool h_cr = inHull->mConvexRadius > 0.0f && !inHull->mShrunkSoaX.empty();
	const float cr_hull = h_cr ? inHull->mConvexRadius : 0.0f;
	const DirectHullSoASupport h_excl {
		h_cr ? inHull->mShrunkSoaX.data() : inHull->mPointsSoaX.data(),
		h_cr ? inHull->mShrunkSoaY.data() : inHull->mPointsSoaY.data(),
		h_cr ? inHull->mShrunkSoaZ.data() : inHull->mPointsSoaZ.data(),
		h_cr ? uint(inHull->mShrunkSoaX.size()) : uint(inHull->mPointsSoaX.size())
	};

	const Vec3 pA = C - d * hC;
	const Vec3 pB = C + d * hC;
	const DirectSegmentSupport seg_support { pA, pB, pB - pA };

	Vec3 penetration_axis = C.IsNearZero() ? Vec3::sAxisX() : C;
	float max_sep = inMaxSeparationDistance;
	Vec3 point_hull, point_cap;
	EPAPenetrationDepth pen_depth;
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		h_excl, cr_hull + max_sep, seg_support, rC, inCollisionTolerance, penetration_axis, point_hull, point_cap);

	switch (status)
	{
	case EPAPenetrationDepth::EStatus::Colliding:
		break;

	case EPAPenetrationDepth::EStatus::NotColliding:
		return 0;

	case EPAPenetrationDepth::EStatus::Indeterminate:
		{
			max_sep = min(max_sep, 1.0f);
			const DirectHullSoASupport h_incl { inHull->mPointsSoaX.data(), inHull->mPointsSoaY.data(), inHull->mPointsSoaZ.data(), uint(inHull->mPointsSoaX.size()) };
			if (!sRunDirectHullSegmentEPA(pen_depth, h_incl, seg_support, rC, max_sep, inPenetrationTolerance, penetration_axis, point_hull, point_cap))
				return 0;
			break;
		}
	}

	const float pen_len = penetration_axis.Length();
	if (!(pen_len > 1.0e-6f))
		return -1;

	const Vec3 n_local = penetration_axis / pen_len;
	const float pen_depth_val = (point_cap - point_hull).Length() - max_sep;
	if (!(pen_depth_val >= -10.0f && pen_depth_val <= 10.0f) || point_hull.IsNaN() || point_cap.IsNaN() || n_local.IsNaN())
		return -1;
	point_hull -= n_local * max_sep;

	const Vec3 hull_rel_offset = inSwap ? -inDeltaPos : Vec3::sZero();
	const Vec3 n_world = inHullRot * n_local;
	const Vec3 p_hull_w = (inHullRot * point_hull) + hull_rel_offset;
	const Vec3 p_cap_w = (inHullRot * point_cap) + hull_rel_offset;

	outManifold.mBaseOffset = inBaseOffset;
	outManifold.mPenetrationDepth = pen_depth_val;
	outManifold.mSubShapeID1 = SubShapeID();
	outManifold.mSubShapeID2 = SubShapeID();
	outManifold.mRelativeContactPointsOn1.clear();
	outManifold.mRelativeContactPointsOn2.clear();

	// Fast 1-point path when capsule axis is not nearly parallel to the contact plane (matches CapsuleShape::GetSupportingFace cCapsuleProjectionSlop=0.02)
	const float dn = d.Dot(n_local);
	if (2.0f * hC * abs(dn) >= 0.02f)
	{
		if (!inSwap)
		{
			outManifold.mWorldSpaceNormal = n_world;
			outManifold.mRelativeContactPointsOn1.push_back(p_hull_w);
			outManifold.mRelativeContactPointsOn2.push_back(p_cap_w);
		}
		else
		{
			outManifold.mWorldSpaceNormal = -n_world;
			outManifold.mRelativeContactPointsOn1.push_back(p_cap_w);
			outManifold.mRelativeContactPointsOn2.push_back(p_hull_w);
		}
		return 1;
	}

	// Parallel capsule-on-face case: build 2-point clipped manifold via SupportingFace
	SupportingFace hull_face, cap_face;
	{
		const Vec3 dir = -n_local;
		float best_dot = planes[0].GetNormal().Dot(dir);
		uint best_face_idx = 0;
		for (uint i = 1; i < num_planes; ++i)
		{
			const float dot = planes[i].GetNormal().Dot(dir);
			if (dot < best_dot)
			{
				best_dot = dot;
				best_face_idx = i;
			}
		}
		const Face &best_face = inHull->mFaces[best_face_idx];
		const uint8 *first_vtx = inHull->mVertexIdx.data() + best_face.mFirstVertex;
		const uint8 *end_vtx = first_vtx + best_face.mNumVertices;
		const int max_vertices = int(hull_face.capacity()) / 2;
		const int delta_vtx = (int(best_face.mNumVertices) + max_vertices) / max_vertices;
		const Point *pts = inHull->mPoints.data();
		for (const uint8 *v = first_vtx; v < end_vtx; v += delta_vtx)
			hull_face.push_back((inHullRot * pts[*v].mPosition) + hull_rel_offset);
	}

	const Vec3 n_perp = n_local - d * dn;
	const float n_perp_len = n_perp.Length();
	const Vec3 cap_shift = (n_perp_len > 1.0e-6f) ? (n_perp * (-rC / n_perp_len)) : (-n_local * rC);
	cap_face.push_back((inHullRot * (pA + cap_shift)) + hull_rel_offset);
	cap_face.push_back((inHullRot * (pB + cap_shift)) + hull_rel_offset);

	if (!inSwap)
	{
		outManifold.mWorldSpaceNormal = n_world;
		ManifoldBetweenTwoFaces(p_hull_w, p_cap_w, n_world, inManifoldTolerance, hull_face, cap_face, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
	}
	else
	{
		const Vec3 pen_w = -n_world;
		outManifold.mWorldSpaceNormal = pen_w;
		ManifoldBetweenTwoFaces(p_cap_w, p_hull_w, pen_w, inManifoldTolerance, cap_face, hull_face, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));
	}

	if (outManifold.mRelativeContactPointsOn1.size() > 4)
		PruneContactPoints(outManifold.mWorldSpaceNormal, outManifold.mRelativeContactPointsOn1, outManifold.mRelativeContactPointsOn2 JPH_IF_DEBUG_RENDERER(, inBaseOffset));

	return 1;
}

static PLAYFORGE_NOINLINE bool sRunDirectHullTriangleEPA(
	EPAPenetrationDepth &ioPenDepth,
	const DirectHullSoASupport &inHullIncl,
	const TriangleConvexSupport &inTriangle,
	float inMaxSep,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPoint1,
	Vec3 &outPoint2)
{
	if (inMaxSep <= 0.0f)
		return ioPenDepth.GetPenetrationDepthStepEPA(inHullIncl, inTriangle, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
	const AddConvexRadius<DirectHullSoASupport> h_add(inHullIncl, inMaxSep);
	return ioPenDepth.GetPenetrationDepthStepEPA(h_add, inTriangle, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2);
}

int ConvexHullShape::sCollideConvexHullVsTriangleDirect(
	const ConvexHullShape *inHull,
	Vec3Arg inV0,
	Vec3Arg inV1,
	Vec3Arg inV2,
	Vec3Arg inTriNormal,
	bool inBackFacing,
	float inMaxSeparationDistance,
	float inCollisionTolerance,
	float inPenetrationTolerance,
	Vec3 &ioPenetrationAxis,
	Vec3 &outPoint1,
	Vec3 &outPoint2,
	float &outUsedMaxSep)
{
	if (inHull->mPointsSoaX.empty())
		return -1;

	const bool has_cr = inHull->mConvexRadius > 0.0f && !inHull->mShrunkSoaX.empty();
	const float *ex_x = has_cr ? inHull->mShrunkSoaX.data() : inHull->mPointsSoaX.data();
	const float *ex_y = has_cr ? inHull->mShrunkSoaY.data() : inHull->mPointsSoaY.data();
	const float *ex_z = has_cr ? inHull->mShrunkSoaZ.data() : inHull->mPointsSoaZ.data();
	const uint ex_cnt = has_cr ? uint(inHull->mShrunkSoaX.size()) : uint(inHull->mPointsSoaX.size());
	const float cvx_r = has_cr ? inHull->mConvexRadius : 0.0f;

	// Exact ConvexHull vs Triangle-plane SAT early-out via AVX2/NEON SoA max-dot (skips GJK/EPA completely when separated by triangle plane)
	const float n_len_sq = inTriNormal.LengthSq();
	if (n_len_sq > 1.0e-12f)
	{
		const float d_tri = inTriNormal.Dot(inV0);
		const float thresh = cvx_r + inMaxSeparationDistance;
		if (!inBackFacing)
		{
			const float max_neg = sMaxDotSoA(ex_x, ex_y, ex_z, ex_cnt, -inTriNormal);
			const float gap = (-max_neg) - d_tri;
			if (gap > 0.0f && gap * gap > thresh * thresh * n_len_sq)
				return 0;
		}
		else
		{
			const float max_pos = sMaxDotSoA(ex_x, ex_y, ex_z, ex_cnt, inTriNormal);
			const float gap = d_tri - max_pos;
			if (gap > 0.0f && gap * gap > thresh * thresh * n_len_sq)
				return 0;
		}
	}

	// PlayForge v7-4: Exact Hull-Face-Plane SAT early-out via 8-wide AVX2 / 4-wide NEON SoA (rejects non-colliding neighbor mesh triangles before GJK/EPA)
	if (!inHull->mPlanesSoaNX.empty()
		&& sTriangleOutsideHullPlanesSoA(
			inHull->mPlanesSoaNX.data(), inHull->mPlanesSoaNY.data(), inHull->mPlanesSoaNZ.data(), inHull->mPlanesSoaC.data(),
			uint(inHull->mPlanesSoaNX.size()), inV0, inV1, inV2, inMaxSeparationDistance))
		return 0;

	const DirectHullSoASupport hull_ex { ex_x, ex_y, ex_z, ex_cnt };
	const TriangleConvexSupport triangle(inV0, inV1, inV2);

	ioPenetrationAxis = -inTriNormal;
	EPAPenetrationDepth pen_depth;
	const EPAPenetrationDepth::EStatus status = pen_depth.GetPenetrationDepthStepGJK(
		hull_ex,
		cvx_r + inMaxSeparationDistance,
		triangle,
		0.0f,
		inCollisionTolerance,
		ioPenetrationAxis,
		outPoint1,
		outPoint2);

	if (status == EPAPenetrationDepth::EStatus::NotColliding)
		return 0;

	outUsedMaxSep = inMaxSeparationDistance;
	if (status == EPAPenetrationDepth::EStatus::Indeterminate)
	{
		// Keep AddConvexRadius on zero-thickness triangles so deep coplanar hull-vs-triangle EPA never drops contacts (#50 0-tunneling).
		outUsedMaxSep = min(inMaxSeparationDistance, 1.0f);
		const DirectHullSoASupport hull_inc {
			inHull->mPointsSoaX.data(),
			inHull->mPointsSoaY.data(),
			inHull->mPointsSoaZ.data(),
			uint(inHull->mPointsSoaX.size())
		};
		if (!sRunDirectHullTriangleEPA(pen_depth, hull_inc, triangle, outUsedMaxSep, inPenetrationTolerance, ioPenetrationAxis, outPoint1, outPoint2))
			return 0;
	}

	return 1;
}

JPH_NAMESPACE_END
