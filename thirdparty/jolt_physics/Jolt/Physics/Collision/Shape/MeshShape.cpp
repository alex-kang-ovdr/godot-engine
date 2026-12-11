// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#include <Jolt/Jolt.h>

#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexShape.h>
#include <Jolt/Physics/Collision/Shape/CylinderShape.h>
#include <Jolt/Physics/Collision/Shape/ScaleHelpers.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/ShapeCast.h>
#include <Jolt/Physics/Collision/ShapeFilter.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollideConvexVsTriangles.h>
#include <Jolt/Physics/Collision/CollideSphereVsTriangles.h>
#include <Jolt/Physics/Collision/CollideCapsuleVsTriangles.h>
#include <Jolt/Physics/Collision/CastConvexVsTriangles.h>
#include <Jolt/Physics/Collision/CastSphereVsTriangles.h>
#include <Jolt/Physics/Collision/TransformedShape.h>
#include <Jolt/Physics/Collision/ActiveEdges.h>
#include <Jolt/Physics/Collision/CollisionDispatch.h>
#include <Jolt/Physics/Collision/SortReverseAndStore.h>
#include <Jolt/Physics/Collision/CollideSoftBodyVerticesVsTriangles.h>
#include <Jolt/Core/StringTools.h>
#include <Jolt/Core/StreamIn.h>
#include <Jolt/Core/StreamOut.h>
#include <Jolt/Core/Profiler.h>
#include <Jolt/Core/UnorderedMap.h>
#include <Jolt/Geometry/AABox4.h>
#include <Jolt/Geometry/RayAABox.h>
#include <Jolt/Geometry/Indexify.h>
#include <Jolt/Geometry/Plane.h>
#include <Jolt/Geometry/OrientedBox.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/TriangleSplitter/TriangleSplitterBinning.h>
#include <Jolt/TriangleSplitter/TriangleSplitterMean.h>
#include <Jolt/AABBTree/AABBTreeBuilder.h>
#include <Jolt/AABBTree/AABBTreeToBuffer.h>
#include <Jolt/AABBTree/TriangleCodec/TriangleCodecIndexed8BitPackSOA4Flags.h>
#include <Jolt/AABBTree/NodeCodec/NodeCodecQuadTreeHalfFloat.h>
#include <Jolt/ObjectStream/TypeDeclarations.h>

JPH_NAMESPACE_BEGIN

#ifdef JPH_DEBUG_RENDERER
bool MeshShape::sDrawTriangleGroups = false;
bool MeshShape::sDrawTriangleOutlines = false;
#endif // JPH_DEBUG_RENDERER

JPH_IMPLEMENT_SERIALIZABLE_VIRTUAL(MeshShapeSettings)
{
	JPH_ADD_BASE_CLASS(MeshShapeSettings, ShapeSettings)

	JPH_ADD_ATTRIBUTE(MeshShapeSettings, mTriangleVertices)
	JPH_ADD_ATTRIBUTE(MeshShapeSettings, mIndexedTriangles)
	JPH_ADD_ATTRIBUTE(MeshShapeSettings, mMaterials)
	JPH_ADD_ATTRIBUTE(MeshShapeSettings, mMaxTrianglesPerLeaf)
	JPH_ADD_ATTRIBUTE(MeshShapeSettings, mActiveEdgeCosThresholdAngle)
	JPH_ADD_ATTRIBUTE(MeshShapeSettings, mPerTriangleUserData)
	JPH_ADD_ENUM_ATTRIBUTE(MeshShapeSettings, mBuildQuality)
}

// Codecs this mesh shape is using
using TriangleCodec = TriangleCodecIndexed8BitPackSOA4Flags;
using NodeCodec = NodeCodecQuadTreeHalfFloat;

// Get header for tree
static JPH_INLINE const NodeCodec::Header *sGetNodeHeader(const ByteBuffer &inTree)
{
	return inTree.Get<NodeCodec::Header>(0);
}

// Get header for triangles
static JPH_INLINE const TriangleCodec::TriangleHeader *sGetTriangleHeader(const ByteBuffer &inTree)
{
	return inTree.Get<TriangleCodec::TriangleHeader>(NodeCodec::HeaderSize);
}

MeshShapeSettings::MeshShapeSettings(const TriangleList &inTriangles, PhysicsMaterialList inMaterials) :
	mMaterials(std::move(inMaterials))
{
	Indexify(inTriangles, mTriangleVertices, mIndexedTriangles);

	Sanitize();
}

MeshShapeSettings::MeshShapeSettings(VertexList inVertices, IndexedTriangleList inTriangles, PhysicsMaterialList inMaterials) :
	mTriangleVertices(std::move(inVertices)),
	mIndexedTriangles(std::move(inTriangles)),
	mMaterials(std::move(inMaterials))
{
	Sanitize();
}

void MeshShapeSettings::Sanitize()
{
	// Remove degenerate and duplicate triangles
	UnorderedSet<IndexedTriangle> triangles;
	triangles.reserve(UnorderedSet<IndexedTriangle>::size_type(mIndexedTriangles.size()));
	TriangleCodec::ValidationContext validation_ctx(mIndexedTriangles, mTriangleVertices);
	for (int t = (int)mIndexedTriangles.size() - 1; t >= 0; --t)
	{
		const IndexedTriangle &tri = mIndexedTriangles[t];

		if (tri.IsDegenerate(mTriangleVertices)						// Degenerate triangle
			|| validation_ctx.IsDegenerate(tri)						// Triangle is degenerate in the quantized space
			|| !triangles.insert(tri.GetLowestIndexFirst()).second) // Duplicate triangle
		{
			// The order of triangles doesn't matter (gets reordered while building the tree), so we can just swap the last triangle into this slot
			mIndexedTriangles[t] = mIndexedTriangles.back();
			mIndexedTriangles.pop_back();
		}
	}
}

ShapeSettings::ShapeResult MeshShapeSettings::Create() const
{
	if (mCachedResult.IsEmpty())
		Ref<Shape> shape = new MeshShape(*this, mCachedResult);
	return mCachedResult;
}

MeshShape::MeshShape(const MeshShapeSettings &inSettings, ShapeResult &outResult) :
	Shape(EShapeType::Mesh, EShapeSubType::Mesh, inSettings, outResult)
{
	// Check if there are any triangles
	if (inSettings.mIndexedTriangles.empty())
	{
		outResult.SetError("Need triangles to create a mesh shape!");
		return;
	}

	// Check triangles
	TriangleCodec::ValidationContext validation_ctx(inSettings.mIndexedTriangles, inSettings.mTriangleVertices);
	for (int t = (int)inSettings.mIndexedTriangles.size() - 1; t >= 0; --t)
	{
		const IndexedTriangle &triangle = inSettings.mIndexedTriangles[t];
		if (triangle.IsDegenerate(inSettings.mTriangleVertices)
			|| validation_ctx.IsDegenerate(triangle))
		{
			outResult.SetError(StringFormat("Triangle %d is degenerate!", t));
			return;
		}
		else
		{
			// Check vertex indices
			for (uint32 idx : triangle.mIdx)
				if (idx >= inSettings.mTriangleVertices.size())
				{
					outResult.SetError(StringFormat("Vertex index %u is beyond vertex list (size: %u)", idx, (uint)inSettings.mTriangleVertices.size()));
					return;
				}
		}
	}

	// Copy materials
	mMaterials = inSettings.mMaterials;
	if (!mMaterials.empty())
	{
		// Validate materials
		if (mMaterials.size() > (1 << FLAGS_MATERIAL_BITS))
		{
			outResult.SetError(StringFormat("Supporting max %d materials per mesh", 1 << FLAGS_MATERIAL_BITS));
			return;
		}
		for (const IndexedTriangle &t : inSettings.mIndexedTriangles)
			if (t.mMaterialIndex >= mMaterials.size())
			{
				outResult.SetError(StringFormat("Triangle material %u is beyond material list (size: %u)", t.mMaterialIndex, (uint)mMaterials.size()));
				return;
			}
	}
	else
	{
		// No materials assigned, validate that all triangles use material index 0
		for (const IndexedTriangle &t : inSettings.mIndexedTriangles)
			if (t.mMaterialIndex != 0)
			{
				outResult.SetError("No materials present, all triangles should have material index 0");
				return;
			}
	}

	// Check max triangles
	if (inSettings.mMaxTrianglesPerLeaf < 1 || inSettings.mMaxTrianglesPerLeaf > MaxTrianglesPerLeaf)
	{
		outResult.SetError("Invalid max triangles per leaf");
		return;
	}

	// Fill in active edge bits
	IndexedTriangleList indexed_triangles = inSettings.mIndexedTriangles; // Copy indices since we're adding the 'active edge' flag
	sFindActiveEdges(inSettings, indexed_triangles);

	// Create triangle splitter
	union Storage
	{
									Storage() { }
									~Storage() { }

		TriangleSplitterBinning		mBinning;
		TriangleSplitterMean		mMean;
	};
	Storage storage;
	TriangleSplitter *splitter = nullptr;
	switch (inSettings.mBuildQuality)
	{
	case MeshShapeSettings::EBuildQuality::FavorRuntimePerformance:
		splitter = new (&storage.mBinning) TriangleSplitterBinning(inSettings.mTriangleVertices, indexed_triangles);
		break;

	case MeshShapeSettings::EBuildQuality::FavorBuildSpeed:
		splitter = new (&storage.mMean) TriangleSplitterMean(inSettings.mTriangleVertices, indexed_triangles);
		break;

	default:
		JPH_ASSERT(false);
		break;
	}

	// Build tree
	AABBTreeBuilder builder(*splitter, inSettings.mMaxTrianglesPerLeaf);
	AABBTreeBuilderStats builder_stats;
	const AABBTreeBuilder::Node *root = builder.Build(builder_stats);
	splitter->~TriangleSplitter();

	// Convert to buffer
	AABBTreeToBuffer<TriangleCodec, NodeCodec> buffer;
	const char *error = nullptr;
	if (!buffer.Convert(builder.GetTriangles(), builder.GetNodes(), inSettings.mTriangleVertices, root, inSettings.mPerTriangleUserData, error))
	{
		outResult.SetError(error);
		return;
	}

	// Move data to this class
	mTree.swap(buffer.GetBuffer());

	// Check if we're not exceeding the amount of sub shape id bits
	if (GetSubShapeIDBitsRecursive() > SubShapeID::MaxBits)
	{
		outResult.SetError("Mesh is too big and exceeds the amount of available sub shape ID bits");
		return;
	}

	outResult.Set(this);
}

void MeshShape::sFindActiveEdges(const MeshShapeSettings &inSettings, IndexedTriangleList &ioIndices)
{
	// Check if we're requested to make all edges active
	if (inSettings.mActiveEdgeCosThresholdAngle < 0.0f)
	{
		for (IndexedTriangle &triangle : ioIndices)
			triangle.mMaterialIndex |= 0b111 << FLAGS_ACTIVE_EGDE_SHIFT;
		return;
	}

	// A struct to hold the two vertex indices of an edge
	struct Edge
	{
				Edge(int inIdx1, int inIdx2) : mIdx1(min(inIdx1, inIdx2)), mIdx2(max(inIdx1, inIdx2)) { }

		uint	GetIndexInTriangle(const IndexedTriangle &inTriangle) const
		{
			for (uint edge_idx = 0; edge_idx < 3; ++edge_idx)
			{
				Edge edge(inTriangle.mIdx[edge_idx], inTriangle.mIdx[(edge_idx + 1) % 3]);
				if (*this == edge)
					return edge_idx;
			}

			JPH_ASSERT(false);
			return ~uint(0);
		}

		bool	operator == (const Edge &inRHS) const
		{
			return mIdx1 == inRHS.mIdx1 && mIdx2 == inRHS.mIdx2;
		}

		uint64	GetHash() const
		{
			static_assert(sizeof(*this) == 2 * sizeof(int), "No padding expected");
			return HashBytes(this, sizeof(*this));
		}

		int		mIdx1;
		int		mIdx2;
	};

	// A struct to hold the triangles that are connected to an edge
	struct TriangleIndices
	{
		uint	mNumTriangles = 0;
		uint	mTriangleIndices[2];
	};

	// Build a list of edge to triangles
	using EdgeToTriangle = UnorderedMap<Edge, TriangleIndices>;
	EdgeToTriangle edge_to_triangle;
	edge_to_triangle.reserve(EdgeToTriangle::size_type(ioIndices.size() * 3));
	for (uint triangle_idx = 0; triangle_idx < ioIndices.size(); ++triangle_idx)
	{
		IndexedTriangle &triangle = ioIndices[triangle_idx];
		for (uint edge_idx = 0; edge_idx < 3; ++edge_idx)
		{
			Edge edge(triangle.mIdx[edge_idx], triangle.mIdx[(edge_idx + 1) % 3]);
			EdgeToTriangle::iterator edge_to_triangle_it = edge_to_triangle.try_emplace(edge, TriangleIndices()).first;
			TriangleIndices &indices = edge_to_triangle_it->second;
			if (indices.mNumTriangles < 2)
			{
				// Store index of triangle that connects to this edge
				indices.mTriangleIndices[indices.mNumTriangles] = triangle_idx;
				indices.mNumTriangles++;
			}
			else
			{
				// 3 or more triangles share an edge, mark this edge as active
				uint32 mask = 1 << (edge_idx + FLAGS_ACTIVE_EGDE_SHIFT);
				JPH_ASSERT((triangle.mMaterialIndex & mask) == 0);
				triangle.mMaterialIndex |= mask;
				indices.mNumTriangles = 3; // Indicate that we have 3 or more triangles
			}
		}
	}

	// Walk over all edges and determine which ones are active
	for (const EdgeToTriangle::value_type &edge : edge_to_triangle)
	{
		uint num_active = 0;
		if (edge.second.mNumTriangles == 1)
		{
			// Edge is not shared, it is an active edge
			num_active = 1;
		}
		else if (edge.second.mNumTriangles == 2)
		{
			// Simple shared edge, determine if edge is active based on the two adjacent triangles
			const IndexedTriangle &triangle1 = ioIndices[edge.second.mTriangleIndices[0]];
			const IndexedTriangle &triangle2 = ioIndices[edge.second.mTriangleIndices[1]];

			// Find which edge this is for both triangles
			uint edge_idx1 = edge.first.GetIndexInTriangle(triangle1);
			uint edge_idx2 = edge.first.GetIndexInTriangle(triangle2);

			// Construct a plane for triangle 1 (e1 = edge vertex 1, e2 = edge vertex 2, op = opposing vertex)
			Vec3 triangle1_e1 = Vec3(inSettings.mTriangleVertices[triangle1.mIdx[edge_idx1]]);
			Vec3 triangle1_e2 = Vec3(inSettings.mTriangleVertices[triangle1.mIdx[(edge_idx1 + 1) % 3]]);
			Vec3 triangle1_op = Vec3(inSettings.mTriangleVertices[triangle1.mIdx[(edge_idx1 + 2) % 3]]);
			Plane triangle1_plane = Plane::sFromPointsCCW(triangle1_e1, triangle1_e2, triangle1_op);

			// Construct a plane for triangle 2
			Vec3 triangle2_e1 = Vec3(inSettings.mTriangleVertices[triangle2.mIdx[edge_idx2]]);
			Vec3 triangle2_e2 = Vec3(inSettings.mTriangleVertices[triangle2.mIdx[(edge_idx2 + 1) % 3]]);
			Vec3 triangle2_op = Vec3(inSettings.mTriangleVertices[triangle2.mIdx[(edge_idx2 + 2) % 3]]);
			Plane triangle2_plane = Plane::sFromPointsCCW(triangle2_e1, triangle2_e2, triangle2_op);

			// Determine if the edge is active
			num_active = ActiveEdges::IsEdgeActive(triangle1_plane.GetNormal(), triangle2_plane.GetNormal(), triangle1_e2 - triangle1_e1, inSettings.mActiveEdgeCosThresholdAngle)? 2 : 0;
		}
		else
		{
			// More edges incoming, we've already marked all edges beyond the 2nd as active
			num_active = 2;
		}

		// Mark edges of all original triangles active
		for (uint i = 0; i < num_active; ++i)
		{
			uint triangle_idx = edge.second.mTriangleIndices[i];
			IndexedTriangle &triangle = ioIndices[triangle_idx];
			uint edge_idx = edge.first.GetIndexInTriangle(triangle);
			uint32 mask = 1 << (edge_idx + FLAGS_ACTIVE_EGDE_SHIFT);
			JPH_ASSERT((triangle.mMaterialIndex & mask) == 0);
			triangle.mMaterialIndex |= mask;
		}
	}
}

MassProperties MeshShape::GetMassProperties() const
{
	// We cannot calculate the volume for an arbitrary mesh, so we return invalid mass properties.
	// If you want your mesh to be dynamic, then you should provide the mass properties yourself when
	// creating a Body:
	//
	// BodyCreationSettings::mOverrideMassProperties = EOverrideMassProperties::MassAndInertiaProvided;
	// BodyCreationSettings::mMassPropertiesOverride.SetMassAndInertiaOfSolidBox(Vec3::sOne(), 1000.0f);
	//
	// Note that for a mesh shape to simulate properly, it is best if the mesh is manifold
	// (i.e. closed, all edges shared by only two triangles, consistent winding order).
	return MassProperties();
}

void MeshShape::DecodeSubShapeID(const SubShapeID &inSubShapeID, const void *&outTriangleBlock, uint32 &outTriangleIndex) const
{
	// Get block
	SubShapeID triangle_idx_subshape_id;
	uint32 block_id = inSubShapeID.PopID(NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(mTree)), triangle_idx_subshape_id);
	outTriangleBlock = NodeCodec::DecodingContext::sGetTriangleBlockStart(&mTree[0], block_id);

	// Fetch the triangle index
	SubShapeID remainder;
	outTriangleIndex = triangle_idx_subshape_id.PopID(NumTriangleBits, remainder);
	JPH_ASSERT(remainder.IsEmpty(), "Invalid subshape ID");
}

uint MeshShape::GetMaterialIndex(const SubShapeID &inSubShapeID) const
{
	// Decode ID
	const void *block_start;
	uint32 triangle_idx;
	DecodeSubShapeID(inSubShapeID, block_start, triangle_idx);

	// Fetch the flags
	uint8 flags = TriangleCodec::DecodingContext::sGetFlags(block_start, triangle_idx);
	return flags & FLAGS_MATERIAL_MASK;
}

const PhysicsMaterial *MeshShape::GetMaterial(const SubShapeID &inSubShapeID) const
{
	// Return the default material if there are no materials on this shape
	if (mMaterials.empty())
		return PhysicsMaterial::sDefault;

	return mMaterials[GetMaterialIndex(inSubShapeID)];
}

Vec3 MeshShape::GetSurfaceNormal(const SubShapeID &inSubShapeID, Vec3Arg inLocalSurfacePosition) const
{
	// Decode ID
	const void *block_start;
	uint32 triangle_idx;
	DecodeSubShapeID(inSubShapeID, block_start, triangle_idx);

	// Decode triangle
	Vec3 v1, v2, v3;
	const TriangleCodec::DecodingContext triangle_ctx(sGetTriangleHeader(mTree));
	triangle_ctx.GetTriangle(block_start, triangle_idx, v1, v2, v3);

	// Calculate normal
	return (v3 - v2).Cross(v1 - v2).Normalized();
}

void MeshShape::GetSupportingFace(const SubShapeID &inSubShapeID, Vec3Arg inDirection, Vec3Arg inScale, Mat44Arg inCenterOfMassTransform, SupportingFace &outVertices) const
{
	// Decode ID
	const void *block_start;
	uint32 triangle_idx;
	DecodeSubShapeID(inSubShapeID, block_start, triangle_idx);

	// Decode triangle
	const TriangleCodec::DecodingContext triangle_ctx(sGetTriangleHeader(mTree));
	outVertices.resize(3);
	triangle_ctx.GetTriangle(block_start, triangle_idx, outVertices[0], outVertices[1], outVertices[2]);

	// Flip triangle if scaled inside out
	if (ScaleHelpers::IsInsideOut(inScale))
		std::swap(outVertices[1], outVertices[2]);

	// Calculate transform with scale
	Mat44 transform = inCenterOfMassTransform.PreScaled(inScale);

	// Transform to world space
	for (Vec3 &v : outVertices)
		v = transform * v;
}

AABox MeshShape::GetLocalBounds() const
{
	const NodeCodec::Header *header = sGetNodeHeader(mTree);
	return AABox(Vec3::sLoadFloat3Unsafe(header->mRootBoundsMin), Vec3::sLoadFloat3Unsafe(header->mRootBoundsMax));
}

uint MeshShape::GetSubShapeIDBitsRecursive() const
{
	return NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(mTree)) + NumTriangleBits;
}

template <class Visitor>
JPH_INLINE void MeshShape::WalkTree(Visitor &ioVisitor) const
{
	const NodeCodec::Header *header = sGetNodeHeader(mTree);
	NodeCodec::DecodingContext node_ctx(header);

	const TriangleCodec::DecodingContext triangle_ctx(sGetTriangleHeader(mTree));
	const uint8 *buffer_start = &mTree[0];
	node_ctx.WalkTree(buffer_start, triangle_ctx, ioVisitor);
}

template <class Visitor>
JPH_INLINE void MeshShape::WalkTreePerTriangle(const SubShapeIDCreator &inSubShapeIDCreator2, Visitor &ioVisitor) const
{
	struct ChainedVisitor
	{
		JPH_INLINE			ChainedVisitor(Visitor &ioVisitor, const SubShapeIDCreator &inSubShapeIDCreator2, uint inTriangleBlockIDBits) :
			mVisitor(ioVisitor),
			mSubShapeIDCreator2(inSubShapeIDCreator2),
			mTriangleBlockIDBits(inTriangleBlockIDBits)
		{
		}

		JPH_INLINE bool		ShouldAbort() const
		{
			return mVisitor.ShouldAbort();
		}

		JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
		{
			return mVisitor.ShouldVisitNode(inStackTop);
		}

		JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
		{
			return mVisitor.VisitNodes(inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, ioProperties, inStackTop);
		}

		JPH_INLINE void		VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
		{
			// Create ID for triangle block
			SubShapeIDCreator block_sub_shape_id = mSubShapeIDCreator2.PushID(inTriangleBlockID, mTriangleBlockIDBits);

			// Decode vertices and flags
			JPH_ASSERT(inNumTriangles <= MaxTrianglesPerLeaf);
			Vec3 vertices[MaxTrianglesPerLeaf * 3];
			uint8 flags[MaxTrianglesPerLeaf];
			ioContext.Unpack(inTriangles, inNumTriangles, vertices, flags);

			int triangle_idx = 0;
			for (const Vec3 *v = vertices, *v_end = vertices + inNumTriangles * 3; v < v_end; v += 3, triangle_idx++)
			{
				// Determine active edges
				uint8 active_edges = (flags[triangle_idx] >> FLAGS_ACTIVE_EGDE_SHIFT) & FLAGS_ACTIVE_EDGE_MASK;

				// Create ID for triangle
				SubShapeIDCreator triangle_sub_shape_id = block_sub_shape_id.PushID(triangle_idx, NumTriangleBits);

				mVisitor.VisitTriangle(v[0], v[1], v[2], active_edges, triangle_sub_shape_id.GetID());

				// Check if we should early out now
				if (mVisitor.ShouldAbort())
					break;
			}
		}

		Visitor &			mVisitor;
		SubShapeIDCreator	mSubShapeIDCreator2;
		uint				mTriangleBlockIDBits;
	};

	ChainedVisitor visitor(ioVisitor, inSubShapeIDCreator2, NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(mTree)));
	WalkTree(visitor);
}

#ifdef JPH_DEBUG_RENDERER
void MeshShape::Draw(DebugRenderer *inRenderer, RMat44Arg inCenterOfMassTransform, Vec3Arg inScale, ColorArg inColor, bool inUseMaterialColors, bool inDrawWireframe) const
{
	// Reset the batch if we switch coloring mode
	if (mCachedTrianglesColoredPerGroup != sDrawTriangleGroups || mCachedUseMaterialColors != inUseMaterialColors)
	{
		mGeometry = nullptr;
		mCachedTrianglesColoredPerGroup = sDrawTriangleGroups;
		mCachedUseMaterialColors = inUseMaterialColors;
	}

	if (mGeometry == nullptr)
	{
		struct Visitor
		{
			JPH_INLINE bool		ShouldAbort() const
			{
				return false;
			}

			JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
			{
				return true;
			}

			JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
			{
				UVec4 valid = UVec4::sOr(UVec4::sOr(Vec4::sLess(inBoundsMinX, inBoundsMaxX), Vec4::sLess(inBoundsMinY, inBoundsMaxY)), Vec4::sLess(inBoundsMinZ, inBoundsMaxZ));
				return CountAndSortTrues(valid, ioProperties);
			}

			JPH_INLINE void		VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, [[maybe_unused]] uint32 inTriangleBlockID)
			{
				JPH_ASSERT(inNumTriangles <= MaxTrianglesPerLeaf);
				Vec3 vertices[MaxTrianglesPerLeaf * 3];
				ioContext.Unpack(inTriangles, inNumTriangles, vertices);

				if (mDrawTriangleGroups || !mUseMaterialColors || mMaterials.empty())
				{
					// Single color for mesh
					Color color = mDrawTriangleGroups? Color::sGetDistinctColor(mColorIdx++) : (mUseMaterialColors? PhysicsMaterial::sDefault->GetDebugColor() : Color::sWhite);
					for (const Vec3 *v = vertices, *v_end = vertices + inNumTriangles * 3; v < v_end; v += 3)
						mTriangles.push_back({ v[0], v[1], v[2], color });
				}
				else
				{
					// Per triangle color
					uint8 flags[MaxTrianglesPerLeaf];
					TriangleCodec::DecodingContext::sGetFlags(inTriangles, inNumTriangles, flags);

					const uint8 *f = flags;
					for (const Vec3 *v = vertices, *v_end = vertices + inNumTriangles * 3; v < v_end; v += 3, f++)
						mTriangles.push_back({ v[0], v[1], v[2], mMaterials[*f & FLAGS_MATERIAL_MASK]->GetDebugColor() });
				}
			}

			Array<DebugRenderer::Triangle> &		mTriangles;
			const PhysicsMaterialList &				mMaterials;
			bool									mUseMaterialColors;
			bool									mDrawTriangleGroups;
			int										mColorIdx = 0;
		};

		Array<DebugRenderer::Triangle> triangles;
		Visitor visitor { triangles, mMaterials, mCachedUseMaterialColors, mCachedTrianglesColoredPerGroup };
		WalkTree(visitor);
		mGeometry = new DebugRenderer::Geometry(inRenderer->CreateTriangleBatch(triangles), GetLocalBounds());
	}

	// Test if the shape is scaled inside out
	DebugRenderer::ECullMode cull_mode = ScaleHelpers::IsInsideOut(inScale)? DebugRenderer::ECullMode::CullFrontFace : DebugRenderer::ECullMode::CullBackFace;

	// Determine the draw mode
	DebugRenderer::EDrawMode draw_mode = inDrawWireframe? DebugRenderer::EDrawMode::Wireframe : DebugRenderer::EDrawMode::Solid;

	// Draw the geometry
	inRenderer->DrawGeometry(inCenterOfMassTransform * Mat44::sScale(inScale), inColor, mGeometry, cull_mode, DebugRenderer::ECastShadow::On, draw_mode);

	if (sDrawTriangleOutlines)
	{
		struct Visitor
		{
			JPH_INLINE			Visitor(DebugRenderer *inRenderer, RMat44Arg inTransform) :
				mRenderer(inRenderer),
				mTransform(inTransform)
			{
			}

			JPH_INLINE bool		ShouldAbort() const
			{
				return false;
			}

			JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
			{
				return true;
			}

			JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
			{
				UVec4 valid = UVec4::sOr(UVec4::sOr(Vec4::sLess(inBoundsMinX, inBoundsMaxX), Vec4::sLess(inBoundsMinY, inBoundsMaxY)), Vec4::sLess(inBoundsMinZ, inBoundsMaxZ));
				return CountAndSortTrues(valid, ioProperties);
			}

			JPH_INLINE void		VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
			{
				// Decode vertices and flags
				JPH_ASSERT(inNumTriangles <= MaxTrianglesPerLeaf);
				Vec3 vertices[MaxTrianglesPerLeaf * 3];
				uint8 flags[MaxTrianglesPerLeaf];
				ioContext.Unpack(inTriangles, inNumTriangles, vertices, flags);

				// Loop through triangles
				const uint8 *f = flags;
				for (Vec3 *v = vertices, *v_end = vertices + inNumTriangles * 3; v < v_end; v += 3, ++f)
				{
					// Loop through edges
					for (uint edge_idx = 0; edge_idx < 3; ++edge_idx)
					{
						RVec3 v1 = mTransform * v[edge_idx];
						RVec3 v2 = mTransform * v[(edge_idx + 1) % 3];

						// Draw active edge as a green arrow, other edges as grey
						if (*f & (1 << (edge_idx + FLAGS_ACTIVE_EGDE_SHIFT)))
							mRenderer->DrawArrow(v1, v2, Color::sGreen, 0.01f);
						else
							mRenderer->DrawLine(v1, v2, Color::sGrey);
					}
				}
			}

			DebugRenderer *	mRenderer;
			RMat44			mTransform;
		};

		Visitor visitor { inRenderer, inCenterOfMassTransform.PreScaled(inScale) };
		WalkTree(visitor);
	}
}
#endif // JPH_DEBUG_RENDERER

bool MeshShape::CastRay(const RayCast &inRay, const SubShapeIDCreator &inSubShapeIDCreator, RayCastResult &ioHit) const
{
	JPH_PROFILE_FUNCTION();

	const RayInvDirection inv_dir(inRay.mDirection);
	const uint32 par_mask = uint32(inv_dir.mIsParallel.GetTrues()) & 7u;
	const uint block_bits = NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(mTree));

	auto run_cast = [&](auto mode_tag) -> bool
	{
		constexpr uint8 cMode = decltype(mode_tag)::value;
		struct Visitor
		{
			JPH_INLINE explicit	Visitor(RayCastResult &ioHit, const RayCast &inRay, const RayInvDirection &inInvDir, uint inBlockBits, const SubShapeIDCreator &inSubID) :
				mHit(ioHit),
				mRayOrigin(inRay.mOrigin),
				mRayDirection(inRay.mDirection),
				mOrgX(inRay.mOrigin.SplatX()),
				mOrgY(inRay.mOrigin.SplatY()),
				mOrgZ(inRay.mOrigin.SplatZ()),
				mInvDirX(inInvDir.mInvDirection.SplatX()),
				mInvDirY(inInvDir.mInvDirection.SplatY()),
				mInvDirZ(inInvDir.mInvDirection.SplatZ()),
				mTriangleBlockIDBits(inBlockBits),
				mSubShapeIDCreator(inSubID)
			{
				const Vec3 neg_org_inv = -(inRay.mOrigin * inInvDir.mInvDirection);
				mNegOrgInvX = neg_org_inv.SplatX();
				mNegOrgInvY = neg_org_inv.SplatY();
				mNegOrgInvZ = neg_org_inv.SplatZ();
				if constexpr (cMode == 3)
				{
					mParX = inInvDir.mIsParallel.SplatX();
					mParY = inInvDir.mIsParallel.SplatY();
					mParZ = inInvDir.mIsParallel.SplatZ();
				}
			}

			JPH_INLINE bool		ShouldAbort() const
			{
				return mHit.mFraction <= 0.0f;
			}

			JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
			{
				return mDistanceStack[inStackTop] < mHit.mFraction;
			}

			JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
			{
				Vec4 distance;
				if constexpr (cMode == 0)
					distance = RayAABox4PrecomputedNoInvalid(mInvDirX, mInvDirY, mInvDirZ, mNegOrgInvX, mNegOrgInvY, mNegOrgInvZ, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				else if constexpr (cMode == 1)
					distance = RayAABox4PrecomputedParallelX<false>(mOrgX, mInvDirY, mInvDirZ, mNegOrgInvY, mNegOrgInvZ, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				else if constexpr (cMode == 2)
					distance = RayAABox4PrecomputedParallelXZ<false>(mOrgX, mOrgZ, mInvDirY, mNegOrgInvY, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				else
					distance = RayAABox4PrecomputedGeneralParallel<false>(mOrgX, mOrgY, mOrgZ, mInvDirX, mInvDirY, mInvDirZ, mNegOrgInvX, mNegOrgInvY, mNegOrgInvZ, mParX, mParY, mParZ, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);

				return SortReverseAndStore(distance, mHit.mFraction, ioProperties, &mDistanceStack[inStackTop]);
			}

			JPH_INLINE void		VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
			{
				uint32 triangle_idx;
				float fraction = ioContext.TestRay(mRayOrigin, mRayDirection, inTriangles, inNumTriangles, mHit.mFraction, triangle_idx);
				if (fraction < mHit.mFraction)
				{
					mHit.mFraction = fraction;
					mHit.mSubShapeID2 = mSubShapeIDCreator.PushID(inTriangleBlockID, mTriangleBlockIDBits).PushID(triangle_idx, NumTriangleBits).GetID();
					mReturnValue = true;
				}
			}

			RayCastResult &		mHit;
			Vec3				mRayOrigin;
			Vec3				mRayDirection;
			Vec4				mOrgX, mOrgY, mOrgZ;
			Vec4				mInvDirX, mInvDirY, mInvDirZ;
			Vec4				mNegOrgInvX, mNegOrgInvY, mNegOrgInvZ;
			UVec4				mParX, mParY, mParZ;
			uint				mTriangleBlockIDBits;
			SubShapeIDCreator	mSubShapeIDCreator;
			bool				mReturnValue = false;
			float				mDistanceStack[NodeCodec::StackSize];
		};

		Visitor visitor(ioHit, inRay, inv_dir, block_bits, inSubShapeIDCreator);
		WalkTree(visitor);
		return visitor.mReturnValue;
	};

	if (par_mask == 0u)
		return run_cast(std::integral_constant<uint8, 0>{});
	if (par_mask == 1u)
		return run_cast(std::integral_constant<uint8, 1>{});
	if (par_mask == 5u)
		return run_cast(std::integral_constant<uint8, 2>{});
	return run_cast(std::integral_constant<uint8, 3>{});
}

void MeshShape::CastRay(const RayCast &inRay, const RayCastSettings &inRayCastSettings, const SubShapeIDCreator &inSubShapeIDCreator, CastRayCollector &ioCollector, const ShapeFilter &inShapeFilter) const
{
	JPH_PROFILE_FUNCTION();

	// Test shape filter
	if (!inShapeFilter.ShouldCollide(this, inSubShapeIDCreator.GetID()))
		return;

	// PlayForge v7-17: 4-wide SOA SIMD triangle test (UnpackSOA + RayTriangle4ClosestPrecomputedCull) + axis-aligned parallel BVH fast paths
	const RayInvDirection inv_dir(inRay.mDirection);
	const uint32 par_mask = uint32(inv_dir.mIsParallel.GetTrues()) & 7u;
	const uint block_bits = NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(mTree));
	const bool ignore_bf = (inRayCastSettings.mBackFaceModeTriangles == EBackFaceMode::IgnoreBackFaces);

	auto run_cast_col = [&](auto mode_tag, auto bf_tag)
	{
		using ModeTag = decltype(mode_tag);
		using BfTag = decltype(bf_tag);
		struct Visitor
		{
			JPH_INLINE explicit	Visitor(CastRayCollector &ioCollector, const RayCast &inRay, const RayInvDirection &inInvDir, uint inBlockBits, const SubShapeIDCreator &inSubID) :
				mCollector(ioCollector),
				mOrgX(inRay.mOrigin.SplatX()),
				mOrgY(inRay.mOrigin.SplatY()),
				mOrgZ(inRay.mOrigin.SplatZ()),
				mDirX(inRay.mDirection.SplatX()),
				mDirY(inRay.mDirection.SplatY()),
				mDirZ(inRay.mDirection.SplatZ()),
				mInvDirX(inInvDir.mInvDirection.SplatX()),
				mInvDirY(inInvDir.mInvDirection.SplatY()),
				mInvDirZ(inInvDir.mInvDirection.SplatZ()),
				mTriangleBlockIDBits(inBlockBits),
				mSubShapeIDCreator(inSubID)
			{
				const Vec3 neg_org_inv = -(inRay.mOrigin * inInvDir.mInvDirection);
				mNegOrgInvX = neg_org_inv.SplatX();
				mNegOrgInvY = neg_org_inv.SplatY();
				mNegOrgInvZ = neg_org_inv.SplatZ();
				if constexpr (ModeTag::value == 3)
				{
					mParX = inInvDir.mIsParallel.SplatX();
					mParY = inInvDir.mIsParallel.SplatY();
					mParZ = inInvDir.mIsParallel.SplatZ();
				}
			}

			JPH_INLINE bool		ShouldAbort() const
			{
				return mCollector.ShouldEarlyOut();
			}

			JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
			{
				return mDistanceStack[inStackTop] < mCollector.GetEarlyOutFraction();
			}

			JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
			{
				Vec4 distance;
				if constexpr (ModeTag::value == 0)
					distance = RayAABox4PrecomputedNoInvalid(mInvDirX, mInvDirY, mInvDirZ, mNegOrgInvX, mNegOrgInvY, mNegOrgInvZ, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				else if constexpr (ModeTag::value == 1)
					distance = RayAABox4PrecomputedParallelX<false>(mOrgX, mInvDirY, mInvDirZ, mNegOrgInvY, mNegOrgInvZ, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				else if constexpr (ModeTag::value == 2)
					distance = RayAABox4PrecomputedParallelXZ<false>(mOrgX, mOrgZ, mInvDirY, mNegOrgInvY, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				else
					distance = RayAABox4PrecomputedGeneralParallel<false>(mOrgX, mOrgY, mOrgZ, mInvDirX, mInvDirY, mInvDirZ, mNegOrgInvX, mNegOrgInvY, mNegOrgInvZ, mParX, mParY, mParZ, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);

				return SortReverseAndStore(distance, mCollector.GetEarlyOutFraction(), ioProperties, &mDistanceStack[inStackTop]);
			}

			JPH_INLINE void		VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
			{
				const SubShapeIDCreator block_sub_id = mSubShapeIDCreator.PushID(inTriangleBlockID, mTriangleBlockIDBits);
				const BodyID body_id = TransformedShape::sGetBodyID(mCollector.GetContext());
				ioContext.UnpackSOA(inTriangles, uint32(inNumTriangles), [&](Vec4Arg inV1x, Vec4Arg inV1y, Vec4Arg inV1z, Vec4Arg inV2x, Vec4Arg inV2y, Vec4Arg inV2z, Vec4Arg inV3x, Vec4Arg inV3y, Vec4Arg inV3z, [[maybe_unused]] const uint8 inFlags[4], uint32 inStartIdx, int inBlockCount)
				{
					const Vec4 early_out = Vec4::sReplicate(mCollector.GetEarlyOutFraction());
					const Vec4 distance = RayTriangle4ClosestPrecomputedCull<BfTag::value>(mOrgX, mOrgY, mOrgZ, mDirX, mDirY, mDirZ, inV1x, inV1y, inV1z, inV2x, inV2y, inV2z, inV3x, inV3y, inV3z, early_out);
					uint32 hit_mask = uint32(Vec4::sLess(distance, early_out).GetTrues()) & ((1u << inBlockCount) - 1u);
					while (hit_mask != 0u)
					{
						const uint32 lane = CountTrailingZeros(hit_mask);
						hit_mask &= hit_mask - 1u;
						const float fraction = distance[lane];
						if (fraction < mCollector.GetEarlyOutFraction())
						{
							RayCastResult hit;
							hit.mBodyID = body_id;
							hit.mFraction = fraction;
							hit.mSubShapeID2 = block_sub_id.PushID(inStartIdx + lane, NumTriangleBits).GetID();
							mCollector.AddHit(hit);
							if (mCollector.ShouldEarlyOut())
								return;
						}
					}
				});
			}

			CastRayCollector &	mCollector;
			Vec4				mOrgX, mOrgY, mOrgZ;
			Vec4				mDirX, mDirY, mDirZ;
			Vec4				mInvDirX, mInvDirY, mInvDirZ;
			Vec4				mNegOrgInvX, mNegOrgInvY, mNegOrgInvZ;
			UVec4				mParX, mParY, mParZ;
			uint				mTriangleBlockIDBits;
			SubShapeIDCreator	mSubShapeIDCreator;
			float				mDistanceStack[NodeCodec::StackSize];
		};

		Visitor visitor(ioCollector, inRay, inv_dir, block_bits, inSubShapeIDCreator);
		WalkTree(visitor);
	};

	auto dispatch_mode = [&](auto bf_tag)
	{
		if (par_mask == 0u)
			run_cast_col(std::integral_constant<uint8, 0>{}, bf_tag);
		else if (par_mask == 1u)
			run_cast_col(std::integral_constant<uint8, 1>{}, bf_tag);
		else if (par_mask == 5u)
			run_cast_col(std::integral_constant<uint8, 2>{}, bf_tag);
		else
			run_cast_col(std::integral_constant<uint8, 3>{}, bf_tag);
	};

	if (ignore_bf)
		dispatch_mode(std::true_type{});
	else
		dispatch_mode(std::false_type{});
}

void MeshShape::CollidePoint(Vec3Arg inPoint, const SubShapeIDCreator &inSubShapeIDCreator, CollidePointCollector &ioCollector, const ShapeFilter &inShapeFilter) const
{
	sCollidePointUsingRayCast(*this, inPoint, inSubShapeIDCreator, ioCollector, inShapeFilter);
}

void MeshShape::CollideSoftBodyVertices(Mat44Arg inCenterOfMassTransform, Vec3Arg inScale, const CollideSoftBodyVertexIterator &inVertices, uint inNumVertices, int inCollidingShapeIndex) const
{
	JPH_PROFILE_FUNCTION();

	struct Visitor : public CollideSoftBodyVerticesVsTriangles
	{
		using CollideSoftBodyVerticesVsTriangles::CollideSoftBodyVerticesVsTriangles;

		JPH_INLINE bool	ShouldAbort() const
		{
			return false;
		}

		JPH_INLINE bool	ShouldVisitNode([[maybe_unused]] int inStackTop) const
		{
			return mDistanceStack[inStackTop] < mClosestDistanceSq;
		}

		JPH_INLINE int	VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
		{
			// Scale the bounding boxes of this node
			Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
			AABox4Scale(mScale, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Get distance to vertex
			Vec4 dist_sq = AABox4DistanceSqToPoint(mLocalPosition, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Sort so that highest values are first (we want to first process closer hits and we process stack top to bottom)
			return SortReverseAndStore(dist_sq, mClosestDistanceSq, ioProperties, &mDistanceStack[inStackTop]);
		}

		JPH_INLINE void	VisitTriangle(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, [[maybe_unused]] uint8 inActiveEdges, [[maybe_unused]] SubShapeID inSubShapeID2)
		{
			ProcessTriangle(inV0, inV1, inV2);
		}

		float			mDistanceStack[NodeCodec::StackSize];
	};

	Visitor visitor(inCenterOfMassTransform, inScale);

	for (CollideSoftBodyVertexIterator v = inVertices, sbv_end = inVertices + inNumVertices; v != sbv_end; ++v)
		if (v.GetInvMass() > 0.0f)
		{
			visitor.StartVertex(v);
			WalkTreePerTriangle(SubShapeIDCreator(), visitor);
			visitor.FinishVertex(v, inCollidingShapeIndex);
		}
}

namespace
{
struct PlayForgeLazyCastConvexSlot
{
	alignas(CastConvexVsTriangles) uint8 mStorage[sizeof(CastConvexVsTriangles)];
	bool mInUse = false;
};

struct PlayForgeLazyCollideConvexSlot
{
	alignas(CollideConvexVsTriangles) uint8 mStorage[sizeof(CollideConvexVsTriangles)];
	bool mInUse = false;
};

#if defined(JPH_CPU_WASM) && !defined(__EMSCRIPTEN_PTHREADS__)
static PlayForgeLazyCastConvexSlot s_pf_cast_convex_slot;
static PlayForgeLazyCollideConvexSlot s_pf_collide_convex_slot;
#else
static thread_local PlayForgeLazyCastConvexSlot s_pf_cast_convex_slot;
static thread_local PlayForgeLazyCollideConvexSlot s_pf_collide_convex_slot;
#endif
}

template <bool Unscaled>
void MeshShape::sWalkCastConvexVsMeshFast(const MeshShape *inShape, const ShapeCast &inShapeCast, const ShapeCastSettings &inShapeCastSettings, Vec3Arg inScale, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, CastShapeCollector &ioCollector)
{
	struct LightCastVisitor
	{
		LightCastVisitor(const ShapeCast &inSC, const ShapeCastSettings &inSettings, Vec3Arg inS, Mat44Arg inT2, const SubShapeIDCreator &inSub1, const SubShapeIDCreator &inSub2, uint inBlockBits, CastShapeCollector &ioCol) :
			mShapeCast(inSC),
			mSettings(inSettings),
			mTransform2(inT2),
			mScale(inS),
			mScaleX(inS.SplatX()),
			mScaleY(inS.SplatY()),
			mScaleZ(inS.SplatZ()),
			mSubShapeIDCreator1(inSub1),
			mSubShapeIDCreator2(inSub2),
			mTriangleBlockIDBits(inBlockBits),
			mCollector(ioCol),
			mBoxCenter(inSC.mShapeWorldBounds.GetCenter()),
			mBoxExtent(inSC.mShapeWorldBounds.GetExtent()),
			mSweptMin(Vec3::sMin(inSC.mShapeWorldBounds.mMin, inSC.mShapeWorldBounds.mMin + inSC.mDirection)),
			mSweptMax(Vec3::sMax(inSC.mShapeWorldBounds.mMax, inSC.mShapeWorldBounds.mMax + inSC.mDirection)),
			mBMinX(mSweptMin.SplatX()),
			mBMinY(mSweptMin.SplatY()),
			mBMinZ(mSweptMin.SplatZ()),
			mBMaxX(mSweptMax.SplatX()),
			mBMaxY(mSweptMax.SplatY()),
			mBMaxZ(mSweptMax.SplatZ()),
			mUseStage10d((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 16) != 0)
		{
			mInvDirection.Set(inSC.mDirection);
		}

		~LightCastVisitor()
		{
			if (mCaster != nullptr)
			{
				if (mOwnsHeap)
					delete mCaster;
				else
				{
					mCaster->~CastConvexVsTriangles();
					s_pf_cast_convex_slot.mInUse = false;
				}
			}
		}

		JPH_INLINE bool ShouldAbort() const
		{
			return mCollector.ShouldEarlyOut();
		}

		JPH_INLINE bool ShouldVisitNode(int inStackTop) const
		{
			return mDistanceStack[inStackTop] < mCollector.GetPositiveEarlyOutFraction();
		}

		JPH_INLINE int VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
		{
			Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
			if constexpr (Unscaled)
			{
				bounds_min_x = inBoundsMinX;
				bounds_min_y = inBoundsMinY;
				bounds_min_z = inBoundsMinZ;
				bounds_max_x = inBoundsMaxX;
				bounds_max_y = inBoundsMaxY;
				bounds_max_z = inBoundsMaxZ;
			}
			else
			{
				AABox4Scale(mScale, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
			}
			AABox4EnlargeWithExtent(mBoxExtent, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
			Vec4 distance = RayAABox4(mBoxCenter, mInvDirection, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
			return SortReverseAndStore(distance, mCollector.GetPositiveEarlyOutFraction(), ioProperties, &mDistanceStack[inStackTop]);
		}

		// PlayForge v7-4: Native 4-wide SIMD SOA triangle batch AABB culling (zero transpose for rejected triangles!)
		JPH_INLINE void VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
		{
			const SubShapeIDCreator block_sub_id = mSubShapeIDCreator2.PushID(inTriangleBlockID, mTriangleBlockIDBits);
			ioContext.UnpackSOA(inTriangles, uint32(inNumTriangles), [&](Vec4Arg inV1x, Vec4Arg inV1y, Vec4Arg inV1z, Vec4Arg inV2x, Vec4Arg inV2y, Vec4Arg inV2z, Vec4Arg inV3x, Vec4Arg inV3y, Vec4Arg inV3z, const uint8 inFlags[4], uint32 inStartIdx, int inBlockCount)
			{
				uint32 mask = (1u << inBlockCount) - 1u;
				if (mUseStage10d)
				{
					Vec4 x1 = inV1x, y1 = inV1y, z1 = inV1z;
					Vec4 x2 = inV2x, y2 = inV2y, z2 = inV2z;
					Vec4 x3 = inV3x, y3 = inV3y, z3 = inV3z;
					if constexpr (!Unscaled)
					{
						x1 *= mScaleX; y1 *= mScaleY; z1 *= mScaleZ;
						x2 *= mScaleX; y2 *= mScaleY; z2 *= mScaleZ;
						x3 *= mScaleX; y3 *= mScaleY; z3 *= mScaleZ;
					}
					const Vec4 tmin_x = Vec4::sMin(Vec4::sMin(x1, x2), x3);
					const Vec4 tmax_x = Vec4::sMax(Vec4::sMax(x1, x2), x3);
					const Vec4 tmin_y = Vec4::sMin(Vec4::sMin(y1, y2), y3);
					const Vec4 tmax_y = Vec4::sMax(Vec4::sMax(y1, y2), y3);
					const Vec4 tmin_z = Vec4::sMin(Vec4::sMin(z1, z2), z3);
					const Vec4 tmax_z = Vec4::sMax(Vec4::sMax(z1, z2), z3);
					const UVec4 ov_x = UVec4::sAnd(Vec4::sLessOrEqual(tmin_x, mBMaxX), Vec4::sGreaterOrEqual(tmax_x, mBMinX));
					const UVec4 ov_y = UVec4::sAnd(Vec4::sLessOrEqual(tmin_y, mBMaxY), Vec4::sGreaterOrEqual(tmax_y, mBMinY));
					const UVec4 ov_z = UVec4::sAnd(Vec4::sLessOrEqual(tmin_z, mBMaxZ), Vec4::sGreaterOrEqual(tmax_z, mBMinZ));
					mask &= uint32(UVec4::sAnd(UVec4::sAnd(ov_x, ov_y), ov_z).GetTrues());
					if (mask == 0u)
						return;
				}
				if (mCaster == nullptr)
				{
					if (!s_pf_cast_convex_slot.mInUse)
					{
						s_pf_cast_convex_slot.mInUse = true;
						mCaster = new (s_pf_cast_convex_slot.mStorage) CastConvexVsTriangles(mShapeCast, mSettings, mScale, mTransform2, mSubShapeIDCreator1, mCollector);
					}
					else
					{
						mCaster = new CastConvexVsTriangles(mShapeCast, mSettings, mScale, mTransform2, mSubShapeIDCreator1, mCollector);
						mOwnsHeap = true;
					}
				}
				while (mask != 0u)
				{
					const uint32 lane = CountTrailingZeros(mask);
					mask &= mask - 1u;
					const Vec3 v0(inV1x[lane], inV1y[lane], inV1z[lane]);
					const Vec3 v1(inV2x[lane], inV2y[lane], inV2z[lane]);
					const Vec3 v2(inV3x[lane], inV3y[lane], inV3z[lane]);
					const uint8 active_edges = uint8(inFlags[lane] >> FLAGS_ACTIVE_EGDE_SHIFT);
					const SubShapeID sub_id = block_sub_id.PushID(inStartIdx + lane, NumTriangleBits).GetID();
					mCaster->Cast(v0, v1, v2, active_edges, sub_id);
					if (mCollector.ShouldEarlyOut())
						return;
				}
			});
		}

		const ShapeCast &		mShapeCast;
		const ShapeCastSettings &mSettings;
		const Mat44 &			mTransform2;
		Vec3					mScale;
		Vec4					mScaleX, mScaleY, mScaleZ;
		SubShapeIDCreator		mSubShapeIDCreator1;
		SubShapeIDCreator		mSubShapeIDCreator2;
		uint					mTriangleBlockIDBits;
		CastShapeCollector &	mCollector;
		RayInvDirection			mInvDirection;
		Vec3					mBoxCenter;
		Vec3					mBoxExtent;
		Vec3					mSweptMin;
		Vec3					mSweptMax;
		Vec4					mBMinX, mBMinY, mBMinZ;
		Vec4					mBMaxX, mBMaxY, mBMaxZ;
		CastConvexVsTriangles *	mCaster = nullptr;
		bool					mOwnsHeap = false;
		bool					mUseStage10d = false;
		float					mDistanceStack[128];
	};

	const uint block_bits = NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(inShape->mTree));
	LightCastVisitor visitor(inShapeCast, inShapeCastSettings, inScale, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, block_bits, ioCollector);
	inShape->WalkTree(visitor);
}

PLAYFORGE_NOINLINE void MeshShape::sCastConvexVsMeshStock(const MeshShape *shape, const ShapeCast &inShapeCast, const ShapeCastSettings &inShapeCastSettings, Vec3Arg inScale, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, CastShapeCollector &ioCollector)
{
	struct Visitor : public CastConvexVsTriangles
	{
		using CastConvexVsTriangles::CastConvexVsTriangles;

		JPH_INLINE bool		ShouldAbort() const
		{
			return mCollector.ShouldEarlyOut();
		}

		JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
		{
			return mDistanceStack[inStackTop] < mCollector.GetPositiveEarlyOutFraction();
		}

		JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
		{
			// Scale the bounding boxes of this node
			Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
			AABox4Scale(mScale, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Enlarge them by the casted shape's box extents
			AABox4EnlargeWithExtent(mBoxExtent, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Test bounds of 4 children
			Vec4 distance = RayAABox4(mBoxCenter, mInvDirection, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Sort so that highest values are first (we want to first process closer hits and we process stack top to bottom)
			return SortReverseAndStore(distance, mCollector.GetPositiveEarlyOutFraction(), ioProperties, &mDistanceStack[inStackTop]);
		}

		JPH_INLINE void		VisitTriangle(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, SubShapeID inSubShapeID2)
		{
			Cast(inV0, inV1, inV2, inActiveEdges, inSubShapeID2);
		}

		RayInvDirection		mInvDirection;
		Vec3				mBoxCenter;
		Vec3				mBoxExtent;
		float				mDistanceStack[128];
	};

	Visitor visitor(inShapeCast, inShapeCastSettings, inScale, inCenterOfMassTransform2, inSubShapeIDCreator1, ioCollector);
	visitor.mInvDirection.Set(inShapeCast.mDirection);
	visitor.mBoxCenter = inShapeCast.mShapeWorldBounds.GetCenter();
	visitor.mBoxExtent = inShapeCast.mShapeWorldBounds.GetExtent();
	shape->WalkTreePerTriangle(inSubShapeIDCreator2, visitor);
}

void MeshShape::sCastConvexVsMesh(const ShapeCast &inShapeCast, const ShapeCastSettings &inShapeCastSettings, const Shape *inShape, Vec3Arg inScale, [[maybe_unused]] const ShapeFilter &inShapeFilter, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, CastShapeCollector &ioCollector)
{
	JPH_PROFILE_FUNCTION();

	JPH_ASSERT(inShape->GetSubType() == EShapeSubType::Mesh);
	const MeshShape *shape = static_cast<const MeshShape *>(inShape);

	if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 8) != 0)
	{
		if (ScaleHelpers::IsNotScaled(inScale))
			sWalkCastConvexVsMeshFast<true>(shape, inShapeCast, inShapeCastSettings, inScale, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, ioCollector);
		else
			sWalkCastConvexVsMeshFast<false>(shape, inShapeCast, inShapeCastSettings, inScale, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, ioCollector);
		return;
	}

	sCastConvexVsMeshStock(shape, inShapeCast, inShapeCastSettings, inScale, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, ioCollector);
}

void MeshShape::sCastSphereVsMesh(const ShapeCast &inShapeCast, const ShapeCastSettings &inShapeCastSettings, const Shape *inShape, Vec3Arg inScale, [[maybe_unused]] const ShapeFilter &inShapeFilter, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, CastShapeCollector &ioCollector)
{
	JPH_PROFILE_FUNCTION();

	struct Visitor : public CastSphereVsTriangles
	{
		using CastSphereVsTriangles::CastSphereVsTriangles;

		JPH_INLINE bool		ShouldAbort() const
		{
			return mCollector.ShouldEarlyOut();
		}

		JPH_INLINE bool		ShouldVisitNode(int inStackTop) const
		{
			return mDistanceStack[inStackTop] < mCollector.GetPositiveEarlyOutFraction();
		}

		JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, int inStackTop)
		{
			// Scale the bounding boxes of this node
			Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
			AABox4Scale(mScale, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Enlarge them by the radius of the sphere
			AABox4EnlargeWithExtent(Vec3::sReplicate(mRadius), bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Test bounds of 4 children
			Vec4 distance = RayAABox4(mStart, mInvDirection, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Sort so that highest values are first (we want to first process closer hits and we process stack top to bottom)
			return SortReverseAndStore(distance, mCollector.GetPositiveEarlyOutFraction(), ioProperties, &mDistanceStack[inStackTop]);
		}

		JPH_INLINE void		VisitTriangle(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, SubShapeID inSubShapeID2)
		{
			Cast(inV0, inV1, inV2, inActiveEdges, inSubShapeID2);
		}

		RayInvDirection		mInvDirection;
		float				mDistanceStack[NodeCodec::StackSize];
	};

	JPH_ASSERT(inShape->GetSubType() == EShapeSubType::Mesh);
	const MeshShape *shape = static_cast<const MeshShape *>(inShape);

	Visitor visitor(inShapeCast, inShapeCastSettings, inScale, inCenterOfMassTransform2, inSubShapeIDCreator1, ioCollector);
	visitor.mInvDirection.Set(inShapeCast.mDirection);
	shape->WalkTreePerTriangle(inSubShapeIDCreator2, visitor);
}

struct MeshShape::MSGetTrianglesContext
{
	JPH_INLINE		MSGetTrianglesContext(const MeshShape *inShape, const AABox &inBox, Vec3Arg inPositionCOM, QuatArg inRotation, Vec3Arg inScale) :
		mDecodeCtx(sGetNodeHeader(inShape->mTree)),
		mShape(inShape),
		mLocalBox(Mat44::sInverseRotationTranslation(inRotation, inPositionCOM), inBox),
		mMeshScale(inScale),
		mLocalToWorld(Mat44::sRotationTranslation(inRotation, inPositionCOM) * Mat44::sScale(inScale)),
		mIsInsideOut(ScaleHelpers::IsInsideOut(inScale))
	{
	}

	JPH_INLINE bool	ShouldAbort() const
	{
		return mShouldAbort;
	}

	JPH_INLINE bool	ShouldVisitNode([[maybe_unused]] int inStackTop) const
	{
		return true;
	}

	JPH_INLINE int	VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, [[maybe_unused]] int inStackTop) const
	{
		// Scale the bounding boxes of this node
		Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
		AABox4Scale(mMeshScale, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

		// Test which nodes collide
		UVec4 collides = AABox4VsBox(mLocalBox, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
		return CountAndSortTrues(collides, ioProperties);
	}

	JPH_INLINE void	VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, [[maybe_unused]] uint32 inTriangleBlockID)
	{
		// When the buffer is full and we cannot process the triangles, abort the tree walk. The next time GetTrianglesNext is called we will continue here.
		if (mNumTrianglesFound + inNumTriangles > mMaxTrianglesRequested)
		{
			mShouldAbort = true;
			return;
		}

		// Decode vertices
		JPH_ASSERT(inNumTriangles <= MaxTrianglesPerLeaf);
		Vec3 vertices[MaxTrianglesPerLeaf * 3];
		ioContext.Unpack(inTriangles, inNumTriangles, vertices);

		// Store vertices as Float3
		if (mIsInsideOut)
		{
			// Scaled inside out, flip the triangles
			for (const Vec3 *v = vertices, *v_end = v + 3 * inNumTriangles; v < v_end; v += 3)
			{
				(mLocalToWorld * v[0]).StoreFloat3(mTriangleVertices++);
				(mLocalToWorld * v[2]).StoreFloat3(mTriangleVertices++);
				(mLocalToWorld * v[1]).StoreFloat3(mTriangleVertices++);
			}
		}
		else
		{
			// Normal scale
			for (const Vec3 *v = vertices, *v_end = v + 3 * inNumTriangles; v < v_end; ++v)
				(mLocalToWorld * *v).StoreFloat3(mTriangleVertices++);
		}

		if (mMaterials != nullptr)
		{
			if (mShape->mMaterials.empty())
			{
				// No materials, output default
				const PhysicsMaterial *default_material = PhysicsMaterial::sDefault;
				for (int m = 0; m < inNumTriangles; ++m)
					*mMaterials++ = default_material;
			}
			else
			{
				// Decode triangle flags
				uint8 flags[MaxTrianglesPerLeaf];
				TriangleCodec::DecodingContext::sGetFlags(inTriangles, inNumTriangles, flags);

				// Store materials
				for (const uint8 *f = flags, *f_end = f + inNumTriangles; f < f_end; ++f)
					*mMaterials++ = mShape->mMaterials[*f & FLAGS_MATERIAL_MASK].GetPtr();
			}
		}

		// Accumulate triangles found
		mNumTrianglesFound += inNumTriangles;
	}

	NodeCodec::DecodingContext	mDecodeCtx;
	const MeshShape *			mShape;
	OrientedBox					mLocalBox;
	Vec3						mMeshScale;
	Mat44						mLocalToWorld;
	int							mMaxTrianglesRequested;
	Float3 *					mTriangleVertices;
	int							mNumTrianglesFound;
	const PhysicsMaterial **	mMaterials;
	bool						mShouldAbort;
	bool						mIsInsideOut;
};

void MeshShape::GetTrianglesStart(GetTrianglesContext &ioContext, const AABox &inBox, Vec3Arg inPositionCOM, QuatArg inRotation, Vec3Arg inScale) const
{
	static_assert(sizeof(MSGetTrianglesContext) <= sizeof(GetTrianglesContext), "GetTrianglesContext too small");
	JPH_ASSERT(IsAligned(&ioContext, alignof(MSGetTrianglesContext)));

	new (&ioContext) MSGetTrianglesContext(this, inBox, inPositionCOM, inRotation, inScale);
}

int MeshShape::GetTrianglesNext(GetTrianglesContext &ioContext, int inMaxTrianglesRequested, Float3 *outTriangleVertices, const PhysicsMaterial **outMaterials) const
{
	static_assert(cGetTrianglesMinTrianglesRequested >= MaxTrianglesPerLeaf, "cGetTrianglesMinTrianglesRequested is too small");
	JPH_ASSERT(inMaxTrianglesRequested >= cGetTrianglesMinTrianglesRequested);

	// Check if we're done
	MSGetTrianglesContext &context = (MSGetTrianglesContext &)ioContext;
	if (context.mDecodeCtx.IsDoneWalking())
		return 0;

	// Store parameters on context
	context.mMaxTrianglesRequested = inMaxTrianglesRequested;
	context.mTriangleVertices = outTriangleVertices;
	context.mMaterials = outMaterials;
	context.mShouldAbort = false; // Reset the abort flag
	context.mNumTrianglesFound = 0;

	// Continue (or start) walking the tree
	const TriangleCodec::DecodingContext triangle_ctx(sGetTriangleHeader(mTree));
	const uint8 *buffer_start = &mTree[0];
	context.mDecodeCtx.WalkTree(buffer_start, triangle_ctx, context);
	return context.mNumTrianglesFound;
}

template <bool Unscaled>
void MeshShape::sWalkCollideConvexVsMeshFast(const ConvexShape *inShape1, const MeshShape *inShape2, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector)
{
	struct LightCollideVisitor
	{
		LightCollideVisitor(const ConvexShape *inS1, Vec3Arg inSc1, Vec3Arg inSc2, Mat44Arg inT1, Mat44Arg inT2, const SubShapeID &inSub1, const SubShapeIDCreator &inSub2, uint inBlockBits, const CollideShapeSettings &inSettings, CollideShapeCollector &ioCol) :
			mShape1(inS1),
			mScale1(inSc1),
			mScale2(inSc2),
			mScale2X(inSc2.SplatX()),
			mScale2Y(inSc2.SplatY()),
			mScale2Z(inSc2.SplatZ()),
			mTransform1(inT1),
			mTransform2(inT2),
			mSubShapeID1(inSub1),
			mSubShapeIDCreator2(inSub2),
			mTriangleBlockIDBits(inBlockBits),
			mSettings(inSettings),
			mCollector(ioCol),
			mUseStage10d((g_playforge_stage10_flags.load(std::memory_order_relaxed) & 16) != 0)
		{
			Mat44 inverse_transform2 = inT2.InversedRotationTranslation();
			Mat44 transform1_to_2 = inverse_transform2 * inT1;
			AABox bounds_of_1 = inS1->GetLocalBounds().Scaled(inSc1);
			bounds_of_1.ExpandBy(Vec3::sReplicate(inSettings.mMaxSeparationDistance));
			mBoundsOf1InSpaceOf2 = bounds_of_1.Transformed(transform1_to_2);
			const Vec3 orig1 = transform1_to_2.GetTranslation();

			// PlayForge v7-29: Exact COM-centered tight bounding sphere for ConvexHull/Box/Capsule/Cylinder.
			// Tightens BVH query AABB (up to 3x smaller volume on rotated shapes) & enables 4-wide SOA sphere-plane + 3-edge Voronoi pre-cull!
			float tight_r = -1.0f;
			const EShapeSubType st1 = inS1->GetSubType();
			if (st1 == EShapeSubType::ConvexHull)
			{
				const float br = static_cast<const ConvexHullShape *>(inS1)->GetBoundingRadius();
				if (br > 0.0f)
					tight_r = br * inSc1.Abs().ReduceMax();
			}
			else if (st1 == EShapeSubType::Box)
			{
				tight_r = (static_cast<const BoxShape *>(inS1)->GetHalfExtent() * inSc1.Abs()).Length();
			}
			else if (st1 == EShapeSubType::Capsule)
			{
				const CapsuleShape *cap = static_cast<const CapsuleShape *>(inS1);
				tight_r = (cap->GetHalfHeightOfCylinder() + cap->GetRadius()) * inSc1.Abs().ReduceMax();
			}
			else if (st1 == EShapeSubType::Cylinder)
			{
				const CylinderShape *cyl = static_cast<const CylinderShape *>(inS1);
				const float hh = cyl->GetHalfHeight();
				const float rad = cyl->GetRadius();
				tight_r = sqrt(hh * hh + rad * rad) * inSc1.Abs().ReduceMax();
			}
			if (tight_r > 0.0f)
			{
				const float r_sep = tight_r + inSettings.mMaxSeparationDistance + 1.0e-4f;
				const Vec3 r_vec = Vec3::sReplicate(r_sep);
				const AABox sphere_aabb(orig1 - r_vec, orig1 + r_vec);
				mBoundsOf1InSpaceOf2.mMin = Vec3::sMax(mBoundsOf1InSpaceOf2.mMin, sphere_aabb.mMin);
				mBoundsOf1InSpaceOf2.mMax = Vec3::sMin(mBoundsOf1InSpaceOf2.mMax, sphere_aabb.mMax);
				mTightRadiusSepSq = Vec4::sReplicate(r_sep * r_sep * 1.002f);
				mHasTightSphere = true;
			}

			mBMinX = mBoundsOf1InSpaceOf2.mMin.SplatX();
			mBMinY = mBoundsOf1InSpaceOf2.mMin.SplatY();
			mBMinZ = mBoundsOf1InSpaceOf2.mMin.SplatZ();
			mBMaxX = mBoundsOf1InSpaceOf2.mMax.SplatX();
			mBMaxY = mBoundsOf1InSpaceOf2.mMax.SplatY();
			mBMaxZ = mBoundsOf1InSpaceOf2.mMax.SplatZ();
			mOrig1X = orig1.SplatX();
			mOrig1Y = orig1.SplatY();
			mOrig1Z = orig1.SplatZ();
			const Vec3 bc2 = mBoundsOf1InSpaceOf2.GetCenter();
			const Vec3 be2 = mBoundsOf1InSpaceOf2.GetExtent();
			mBC2X = bc2.SplatX();
			mBC2Y = bc2.SplatY();
			mBC2Z = bc2.SplatZ();
			mBE2X = be2.SplatX();
			mBE2Y = be2.SplatY();
			mBE2Z = be2.SplatZ();
			mScaleSign2 = ScaleHelpers::IsInsideOut(inSc2) ? -1.0f : 1.0f;
			mIgnoreBackFaces = (inSettings.mBackFaceMode == EBackFaceMode::IgnoreBackFaces);
			const float vel_len_sq = inSettings.mActiveEdgeMovementDirection.LengthSq();
			if (mIgnoreBackFaces && vel_len_sq > 0.0625f)
			{
				const Vec3 vel2 = inT2.Multiply3x3Transposed(inSettings.mActiveEdgeMovementDirection);
				mVel2X = vel2.SplatX();
				mVel2Y = vel2.SplatY();
				mVel2Z = vel2.SplatZ();
				// Cosine-cone threshold: (-vel · n_unit) > 0.25 * |vel|  <=>  vel_dot^2 > (0.0625 * |vel|^2) * |n|^2
				mVelConeSq = Vec4::sReplicate(0.0625f * vel_len_sq);
				mHasFastVel = true;
			}
		}

		~LightCollideVisitor()
		{
			if (mCollider != nullptr)
			{
				if (mOwnsHeap)
					delete mCollider;
				else
				{
					mCollider->~CollideConvexVsTriangles();
					s_pf_collide_convex_slot.mInUse = false;
				}
			}
		}

		JPH_INLINE bool ShouldAbort() const
		{
			return mCollector.ShouldEarlyOut();
		}

		JPH_INLINE bool ShouldVisitNode([[maybe_unused]] int inStackTop) const
		{
			return true;
		}

		JPH_INLINE int VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, [[maybe_unused]] int inStackTop) const
		{
			if constexpr (Unscaled)
			{
				UVec4 collides = AABox4VsBox(mBoundsOf1InSpaceOf2, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
				return CountAndSortTrues(collides, ioProperties);
			}
			else
			{
				Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
				AABox4Scale(mScale2, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
				UVec4 collides = AABox4VsBox(mBoundsOf1InSpaceOf2, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
				return CountAndSortTrues(collides, ioProperties);
			}
		}

		// PlayForge v7-4: Native 4-wide SIMD SOA triangle batch AABB culling (zero transpose for rejected triangles!)
		JPH_INLINE void VisitTriangles(const TriangleCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
		{
			const SubShapeIDCreator block_sub_id = mSubShapeIDCreator2.PushID(inTriangleBlockID, mTriangleBlockIDBits);
			ioContext.UnpackSOA(inTriangles, uint32(inNumTriangles), [&](Vec4Arg inV1x, Vec4Arg inV1y, Vec4Arg inV1z, Vec4Arg inV2x, Vec4Arg inV2y, Vec4Arg inV2z, Vec4Arg inV3x, Vec4Arg inV3y, Vec4Arg inV3z, const uint8 inFlags[4], uint32 inStartIdx, int inBlockCount)
			{
				uint32 mask = (1u << inBlockCount) - 1u;
				if (mUseStage10d)
				{
					Vec4 x1 = inV1x, y1 = inV1y, z1 = inV1z;
					Vec4 x2 = inV2x, y2 = inV2y, z2 = inV2z;
					Vec4 x3 = inV3x, y3 = inV3y, z3 = inV3z;
					if constexpr (!Unscaled)
					{
						x1 *= mScale2X; y1 *= mScale2Y; z1 *= mScale2Z;
						x2 *= mScale2X; y2 *= mScale2Y; z2 *= mScale2Z;
						x3 *= mScale2X; y3 *= mScale2Y; z3 *= mScale2Z;
					}
					const Vec4 tmin_x = Vec4::sMin(Vec4::sMin(x1, x2), x3);
					const Vec4 tmax_x = Vec4::sMax(Vec4::sMax(x1, x2), x3);
					const Vec4 tmin_y = Vec4::sMin(Vec4::sMin(y1, y2), y3);
					const Vec4 tmax_y = Vec4::sMax(Vec4::sMax(y1, y2), y3);
					const Vec4 tmin_z = Vec4::sMin(Vec4::sMin(z1, z2), z3);
					const Vec4 tmax_z = Vec4::sMax(Vec4::sMax(z1, z2), z3);
					const UVec4 ov_x = UVec4::sAnd(Vec4::sLessOrEqual(tmin_x, mBMaxX), Vec4::sGreaterOrEqual(tmax_x, mBMinX));
					const UVec4 ov_y = UVec4::sAnd(Vec4::sLessOrEqual(tmin_y, mBMaxY), Vec4::sGreaterOrEqual(tmax_y, mBMinY));
					const UVec4 ov_z = UVec4::sAnd(Vec4::sLessOrEqual(tmin_z, mBMaxZ), Vec4::sGreaterOrEqual(tmax_z, mBMinZ));
					mask &= uint32(UVec4::sAnd(UVec4::sAnd(ov_x, ov_y), ov_z).GetTrues());
					if (mask == 0u)
						return;

					// PlayForge v7-17 / v7-29: 4-wide SOA triangle backface, exact sphere-vs-plane, 3-edge Voronoi & AABB separation pre-cull
					// Eliminates scalar extraction & CollideConvexVsTriangles setup for backfacing / separated neighbor triangles.
					const Vec4 e1x = x2 - x1, e1y = y2 - y1, e1z = z2 - z1;
					const Vec4 e2x = x3 - x1, e2y = y3 - y1, e2z = z3 - z1;
					const Vec4 raw_nx = e1y * e2z - e1z * e2y;
					const Vec4 raw_ny = e1z * e2x - e1x * e2z;
					const Vec4 raw_nz = e1x * e2y - e1y * e2x;
					Vec4 nx = raw_nx, ny = raw_ny, nz = raw_nz;
					if constexpr (!Unscaled)
					{
						const Vec4 sgn = Vec4::sReplicate(mScaleSign2);
						nx *= sgn; ny *= sgn; nz *= sgn;
					}
					const Vec4 px0 = mOrig1X - x1, py0 = mOrig1Y - y1, pz0 = mOrig1Z - z1;
					const Vec4 signed_n_dot = nx * px0 + ny * py0 + nz * pz0;
					const Vec4 n_len_sq = raw_nx * raw_nx + raw_ny * raw_ny + raw_nz * raw_nz;
					if (mIgnoreBackFaces)
					{
						UVec4 bf = Vec4::sLess(signed_n_dot, Vec4::sReplicate(-1.0e-5f));
						if (mHasFastVel)
						{
							// PlayForge v7-44: Cosine-cone directional front-approach filter (-vel · n_unit > 0.25 * |vel|, |vel| > 0.25 m/s).
							// Keeps falling/recovering coins (#48/#49) on the recovery path while SIMD-culling tangential slides (#60/#61).
							const Vec4 vel_dot = nx * mVel2X + ny * mVel2Y + nz * mVel2Z;
							const UVec4 fast_front_approach = UVec4::sAnd(
								Vec4::sLess(vel_dot, Vec4::sZero()),
								Vec4::sGreater(vel_dot * vel_dot, mVelConeSq * n_len_sq));
							bf = UVec4::sAnd(bf, UVec4::sNot(fast_front_approach));
						}
						mask &= ~uint32(bf.GetTrues());
						if (mask == 0u)
							return;
					}
					if (mHasTightSphere)
					{
						const Vec4 r_sq_n = mTightRadiusSepSq * n_len_sq;
						const Vec4 eps_sq = Vec4::sReplicate(1.0e-10f);
						mask &= ~uint32(Vec4::sGreater(signed_n_dot * signed_n_dot, r_sq_n + eps_sq).GetTrues());
						if (mask == 0u)
							return;

						// Exact 4-wide Voronoi 3-edge outward half-space sphere rejection (zero false negatives: |en_k|^2 == |e_k|^2 * |raw_n|^2)
						const Vec4 zero4 = Vec4::sZero();
						const Vec4 en0x = e1y * raw_nz - e1z * raw_ny;
						const Vec4 en0y = e1z * raw_nx - e1x * raw_nz;
						const Vec4 en0z = e1x * raw_ny - e1y * raw_nx;
						const Vec4 d0 = en0x * px0 + en0y * py0 + en0z * pz0;
						const Vec4 e1_sq = e1x * e1x + e1y * e1y + e1z * e1z;
						const UVec4 out0 = UVec4::sAnd(Vec4::sGreater(d0, zero4), Vec4::sGreater(d0 * d0, r_sq_n * e1_sq + eps_sq));

						const Vec4 en2x = raw_ny * e2z - raw_nz * e2y;
						const Vec4 en2y = raw_nz * e2x - raw_nx * e2z;
						const Vec4 en2z = raw_nx * e2y - raw_ny * e2x;
						const Vec4 d2 = en2x * px0 + en2y * py0 + en2z * pz0;
						const Vec4 e2_sq = e2x * e2x + e2y * e2y + e2z * e2z;
						const UVec4 out2 = UVec4::sAnd(Vec4::sGreater(d2, zero4), Vec4::sGreater(d2 * d2, r_sq_n * e2_sq + eps_sq));

						const Vec4 e3x = x3 - x2, e3y = y3 - y2, e3z = z3 - z2;
						const Vec4 en3x = e3y * raw_nz - e3z * raw_ny;
						const Vec4 en3y = e3z * raw_nx - e3x * raw_nz;
						const Vec4 en3z = e3x * raw_ny - e3y * raw_nx;
						const Vec4 d3 = en3x * (mOrig1X - x2) + en3y * (mOrig1Y - y2) + en3z * (mOrig1Z - z2);
						const Vec4 e3_sq = e3x * e3x + e3y * e3y + e3z * e3z;
						const UVec4 out3 = UVec4::sAnd(Vec4::sGreater(d3, zero4), Vec4::sGreater(d3 * d3, r_sq_n * e3_sq + eps_sq));

						mask &= ~uint32(UVec4::sOr(UVec4::sOr(out0, out2), out3).GetTrues());
						if (mask == 0u)
							return;
					}
					const Vec4 dist_c = (nx * (mBC2X - x1) + ny * (mBC2Y - y1) + nz * (mBC2Z - z1)).Abs();
					const Vec4 r_plane = nx.Abs() * mBE2X + ny.Abs() * mBE2Y + nz.Abs() * mBE2Z;
					mask &= ~uint32(Vec4::sGreater(dist_c, r_plane * Vec4::sReplicate(1.001f) + Vec4::sReplicate(1.0e-4f)).GetTrues());
					if (mask == 0u)
						return;
				}
				if (mCollider == nullptr)
				{
					if (!s_pf_collide_convex_slot.mInUse)
					{
						s_pf_collide_convex_slot.mInUse = true;
						mCollider = new (s_pf_collide_convex_slot.mStorage) CollideConvexVsTriangles(mShape1, mScale1, mScale2, mTransform1, mTransform2, mSubShapeID1, mSettings, mCollector);
					}
					else
					{
						mCollider = new CollideConvexVsTriangles(mShape1, mScale1, mScale2, mTransform1, mTransform2, mSubShapeID1, mSettings, mCollector);
						mOwnsHeap = true;
					}
				}
				while (mask != 0u)
				{
					const uint32 lane = CountTrailingZeros(mask);
					mask &= mask - 1u;
					const Vec3 v0(inV1x[lane], inV1y[lane], inV1z[lane]);
					const Vec3 v1(inV2x[lane], inV2y[lane], inV2z[lane]);
					const Vec3 v2(inV3x[lane], inV3y[lane], inV3z[lane]);
					const uint8 active_edges = uint8(inFlags[lane] >> FLAGS_ACTIVE_EGDE_SHIFT);
					const SubShapeID sub_id = block_sub_id.PushID(inStartIdx + lane, NumTriangleBits).GetID();
					mCollider->Collide(v0, v1, v2, active_edges, sub_id);
					if (mCollector.ShouldEarlyOut())
						return;
				}
			});
		}

		const ConvexShape *			mShape1;
		Vec3						mScale1;
		Vec3						mScale2;
		Vec4						mScale2X, mScale2Y, mScale2Z;
		Mat44						mTransform1;
		Mat44						mTransform2;
		SubShapeID					mSubShapeID1;
		SubShapeIDCreator			mSubShapeIDCreator2;
		uint						mTriangleBlockIDBits;
		const CollideShapeSettings &mSettings;
		CollideShapeCollector &		mCollector;
		AABox						mBoundsOf1InSpaceOf2;
		Vec4						mBMinX, mBMinY, mBMinZ;
		Vec4						mBMaxX, mBMaxY, mBMaxZ;
		Vec4						mOrig1X, mOrig1Y, mOrig1Z;
		Vec4						mBC2X, mBC2Y, mBC2Z;
		Vec4						mBE2X, mBE2Y, mBE2Z;
		Vec4						mTightRadiusSepSq = Vec4::sZero();
		Vec4						mVel2X = Vec4::sZero(), mVel2Y = Vec4::sZero(), mVel2Z = Vec4::sZero();
		Vec4						mVelConeSq = Vec4::sZero();
		float						mScaleSign2 = 1.0f;
		CollideConvexVsTriangles *	mCollider = nullptr;
		bool						mOwnsHeap = false;
		bool						mUseStage10d = false;
		bool						mIgnoreBackFaces = false;
		bool						mHasTightSphere = false;
		bool						mHasFastVel = false;
	};

	const uint block_bits = NodeCodec::DecodingContext::sTriangleBlockIDBits(sGetNodeHeader(inShape2->mTree));
	LightCollideVisitor visitor(inShape1, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1.GetID(), inSubShapeIDCreator2, block_bits, inCollideShapeSettings, ioCollector);
	inShape2->WalkTree(visitor);
}

PLAYFORGE_NOINLINE void MeshShape::sCollideConvexVsMeshStock(const ConvexShape *shape1, const MeshShape *shape2, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector)
{
	struct Visitor : public CollideConvexVsTriangles
	{
		using CollideConvexVsTriangles::CollideConvexVsTriangles;

		JPH_INLINE bool	ShouldAbort() const
		{
			return mCollector.ShouldEarlyOut();
		}

		JPH_INLINE bool	ShouldVisitNode([[maybe_unused]] int inStackTop) const
		{
			return true;
		}

		JPH_INLINE int	VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, [[maybe_unused]] int inStackTop) const
		{
			// Scale the bounding boxes of this node
			Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
			AABox4Scale(mScale2, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Test which nodes collide
			UVec4 collides = AABox4VsBox(mBoundsOf1InSpaceOf2, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
			return CountAndSortTrues(collides, ioProperties);
		}

		JPH_INLINE void	VisitTriangle(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, SubShapeID inSubShapeID2)
		{
			Collide(inV0, inV1, inV2, inActiveEdges, inSubShapeID2);
		}
	};

	Visitor visitor(shape1, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1.GetID(), inCollideShapeSettings, ioCollector);
	shape2->WalkTreePerTriangle(inSubShapeIDCreator2, visitor);
}

void MeshShape::sCollideConvexVsMesh(const Shape *inShape1, const Shape *inShape2, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector, [[maybe_unused]] const ShapeFilter &inShapeFilter)
{
	JPH_PROFILE_FUNCTION();

	// Get the shapes
	JPH_ASSERT(inShape1->GetType() == EShapeType::Convex);
	JPH_ASSERT(inShape2->GetType() == EShapeType::Mesh);
	const ConvexShape *shape1 = static_cast<const ConvexShape *>(inShape1);
	const MeshShape *shape2 = static_cast<const MeshShape *>(inShape2);

	if ((g_playforge_stage6_flags.load(std::memory_order_relaxed) & 8) != 0)
	{
		if (ScaleHelpers::IsNotScaled(inScale2))
			sWalkCollideConvexVsMeshFast<true>(shape1, shape2, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, inCollideShapeSettings, ioCollector);
		else
			sWalkCollideConvexVsMeshFast<false>(shape1, shape2, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, inCollideShapeSettings, ioCollector);
		return;
	}

	sCollideConvexVsMeshStock(shape1, shape2, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1, inSubShapeIDCreator2, inCollideShapeSettings, ioCollector);
}

void MeshShape::sCollideSphereVsMesh(const Shape *inShape1, const Shape *inShape2, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector, [[maybe_unused]] const ShapeFilter &inShapeFilter)
{
	JPH_PROFILE_FUNCTION();

	// Get the shapes
	JPH_ASSERT(inShape1->GetSubType() == EShapeSubType::Sphere);
	JPH_ASSERT(inShape2->GetType() == EShapeType::Mesh);
	const SphereShape *shape1 = static_cast<const SphereShape *>(inShape1);
	const MeshShape *shape2 = static_cast<const MeshShape *>(inShape2);

	struct Visitor : public CollideSphereVsTriangles
	{
		using CollideSphereVsTriangles::CollideSphereVsTriangles;

		JPH_INLINE bool	ShouldAbort() const
		{
			return mCollector.ShouldEarlyOut();
		}

		JPH_INLINE bool	ShouldVisitNode([[maybe_unused]] int inStackTop) const
		{
			return true;
		}

		JPH_INLINE int	VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, [[maybe_unused]] int inStackTop) const
		{
			// Scale the bounding boxes of this node
			Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
			AABox4Scale(mScale2, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);

			// Test which nodes collide
			UVec4 collides = AABox4VsSphere(mSphereCenterIn2, mRadiusPlusMaxSeparationSq, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
			return CountAndSortTrues(collides, ioProperties);
		}

		JPH_INLINE void	VisitTriangle(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, SubShapeID inSubShapeID2)
		{
			Collide(inV0, inV1, inV2, inActiveEdges, inSubShapeID2);
		}
	};

	Visitor visitor(shape1, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1.GetID(), inCollideShapeSettings, ioCollector);
	shape2->WalkTreePerTriangle(inSubShapeIDCreator2, visitor);
}

void MeshShape::sCollideCapsuleVsMesh(const Shape *inShape1, const Shape *inShape2, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeIDCreator &inSubShapeIDCreator1, const SubShapeIDCreator &inSubShapeIDCreator2, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector, [[maybe_unused]] const ShapeFilter &inShapeFilter)
{
	JPH_PROFILE_FUNCTION();

	JPH_ASSERT(inShape1->GetSubType() == EShapeSubType::Capsule);
	JPH_ASSERT(inShape2->GetType() == EShapeType::Mesh);
	const CapsuleShape *shape1 = static_cast<const CapsuleShape *>(inShape1);
	const MeshShape *shape2 = static_cast<const MeshShape *>(inShape2);

	auto run_walk = [&](auto unscaled_tag)
	{
		constexpr bool cUnscaled = decltype(unscaled_tag)::value;
		struct Visitor : public CollideCapsuleVsTriangles
		{
			using CollideCapsuleVsTriangles::CollideCapsuleVsTriangles;

			JPH_INLINE bool ShouldAbort() const
			{
				return mCollector.ShouldEarlyOut();
			}

			JPH_INLINE bool ShouldVisitNode([[maybe_unused]] int inStackTop) const
			{
				return true;
			}

			JPH_INLINE int VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, [[maybe_unused]] int inStackTop) const
			{
				if constexpr (cUnscaled)
				{
					UVec4 collides = AABox4VsBox(mBoundsOf1InSpaceOf2, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ);
					return CountAndSortTrues(collides, ioProperties);
				}
				else
				{
					Vec4 bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z;
					AABox4Scale(mScale2, inBoundsMinX, inBoundsMinY, inBoundsMinZ, inBoundsMaxX, inBoundsMaxY, inBoundsMaxZ, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
					UVec4 collides = AABox4VsBox(mBoundsOf1InSpaceOf2, bounds_min_x, bounds_min_y, bounds_min_z, bounds_max_x, bounds_max_y, bounds_max_z);
					return CountAndSortTrues(collides, ioProperties);
				}
			}

			JPH_INLINE void VisitTriangle(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, SubShapeID inSubShapeID2)
			{
				Collide<cUnscaled>(inV0, inV1, inV2, inActiveEdges, inSubShapeID2);
			}
		};

		Visitor visitor(shape1, inScale1, inScale2, inCenterOfMassTransform1, inCenterOfMassTransform2, inSubShapeIDCreator1.GetID(), inCollideShapeSettings, ioCollector);
		shape2->WalkTreePerTriangle(inSubShapeIDCreator2, visitor);
	};

	if (ScaleHelpers::IsNotScaled(inScale2))
		run_walk(std::true_type {});
	else
		run_walk(std::false_type {});
}

void MeshShape::SaveBinaryState(StreamOut &inStream) const
{
	Shape::SaveBinaryState(inStream);

	inStream.Write(static_cast<const ByteBufferVector &>(mTree)); // Make sure we use the Array<> overload
}

void MeshShape::RestoreBinaryState(StreamIn &inStream)
{
	Shape::RestoreBinaryState(inStream);

	inStream.Read(static_cast<ByteBufferVector &>(mTree)); // Make sure we use the Array<> overload
}

void MeshShape::SaveMaterialState(PhysicsMaterialList &outMaterials) const
{
	outMaterials = mMaterials;
}

void MeshShape::RestoreMaterialState(const PhysicsMaterialRefC *inMaterials, uint inNumMaterials)
{
	mMaterials.assign(inMaterials, inMaterials + inNumMaterials);
}

Shape::Stats MeshShape::GetStats() const
{
	// Walk the tree to count the triangles
	struct Visitor
	{
		JPH_INLINE bool		ShouldAbort() const
		{
			return false;
		}

		JPH_INLINE bool		ShouldVisitNode([[maybe_unused]] int inStackTop) const
		{
			return true;
		}

		JPH_INLINE int		VisitNodes(Vec4Arg inBoundsMinX, Vec4Arg inBoundsMinY, Vec4Arg inBoundsMinZ, Vec4Arg inBoundsMaxX, Vec4Arg inBoundsMaxY, Vec4Arg inBoundsMaxZ, UVec4 &ioProperties, [[maybe_unused]] int inStackTop) const
		{
			// Visit all valid children
			UVec4 valid = UVec4::sOr(UVec4::sOr(Vec4::sLess(inBoundsMinX, inBoundsMaxX), Vec4::sLess(inBoundsMinY, inBoundsMaxY)), Vec4::sLess(inBoundsMinZ, inBoundsMaxZ));
			return CountAndSortTrues(valid, ioProperties);
		}

		JPH_INLINE void		VisitTriangles([[maybe_unused]] const TriangleCodec::DecodingContext &ioContext, [[maybe_unused]] const void *inTriangles, int inNumTriangles, [[maybe_unused]] uint32 inTriangleBlockID)
		{
			mNumTriangles += inNumTriangles;
		}

		uint				mNumTriangles = 0;
	};

	Visitor visitor;
	WalkTree(visitor);

	return Stats(sizeof(*this) + mMaterials.size() * sizeof(Ref<PhysicsMaterial>) + mTree.size() * sizeof(uint8), visitor.mNumTriangles);
}

uint32 MeshShape::GetTriangleUserData(const SubShapeID &inSubShapeID) const
{
	// Decode ID
	const void *block_start;
	uint32 triangle_idx;
	DecodeSubShapeID(inSubShapeID, block_start, triangle_idx);

	// Decode triangle
	const TriangleCodec::DecodingContext triangle_ctx(sGetTriangleHeader(mTree));
	return triangle_ctx.GetUserData(block_start, triangle_idx);
}

void MeshShape::sRegister()
{
	ShapeFunctions &f = ShapeFunctions::sGet(EShapeSubType::Mesh);
	f.mConstruct = []() -> Shape * { return new MeshShape; };
	f.mColor = Color::sRed;

	for (EShapeSubType s : sConvexSubShapeTypes)
	{
		CollisionDispatch::sRegisterCollideShape(s, EShapeSubType::Mesh, sCollideConvexVsMesh);
		CollisionDispatch::sRegisterCastShape(s, EShapeSubType::Mesh, sCastConvexVsMesh);

		CollisionDispatch::sRegisterCastShape(EShapeSubType::Mesh, s, CollisionDispatch::sReversedCastShape);
		CollisionDispatch::sRegisterCollideShape(EShapeSubType::Mesh, s, CollisionDispatch::sReversedCollideShape);
	}

	// Specialized collision functions
	CollisionDispatch::sRegisterCollideShape(EShapeSubType::Sphere, EShapeSubType::Mesh, sCollideSphereVsMesh);
	CollisionDispatch::sRegisterCollideShape(EShapeSubType::Capsule, EShapeSubType::Mesh, sCollideCapsuleVsMesh);
	CollisionDispatch::sRegisterCastShape(EShapeSubType::Sphere, EShapeSubType::Mesh, sCastSphereVsMesh);
}

JPH_NAMESPACE_END
