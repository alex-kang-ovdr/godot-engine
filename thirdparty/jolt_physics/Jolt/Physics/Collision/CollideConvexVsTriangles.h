// Jolt Physics Library (https://github.com/jrouwe/JoltPhysics)
// SPDX-FileCopyrightText: 2021 Jorrit Rouwe
// SPDX-License-Identifier: MIT

#pragma once

#include <Jolt/Geometry/AABox.h>
#include <Jolt/Physics/Collision/Shape/Shape.h>
#include <Jolt/Physics/Collision/Shape/SubShapeID.h>
#include <Jolt/Physics/Collision/Shape/ConvexShape.h>

JPH_NAMESPACE_BEGIN

class CollideShapeSettings;
class ConvexHullShape;

/// Collision detection helper that collides a convex object vs one or more triangles
class JPH_EXPORT CollideConvexVsTriangles
{
public:
	/// Constructor
	/// @param inShape1 The convex shape to collide against triangles
	/// @param inScale1 Local space scale for the convex object (scales relative to its center of mass)
	/// @param inScale2 Local space scale for the triangles
	/// @param inCenterOfMassTransform1 Transform that takes the center of mass of 1 into world space
	/// @param inCenterOfMassTransform2 Transform that takes the center of mass of 2 into world space
	/// @param inSubShapeID1 Sub shape ID of the convex object
	/// @param inCollideShapeSettings Settings for the collide shape query
	/// @param ioCollector The collector that will receive the results
									CollideConvexVsTriangles(const ConvexShape *inShape1, Vec3Arg inScale1, Vec3Arg inScale2, Mat44Arg inCenterOfMassTransform1, Mat44Arg inCenterOfMassTransform2, const SubShapeID &inSubShapeID1, const CollideShapeSettings &inCollideShapeSettings, CollideShapeCollector &ioCollector);

	/// Collide convex object with a single triangle
	/// @param inV0 , inV1 , inV2: CCW triangle vertices
	/// @param inActiveEdges bit 0 = edge v0..v1 is active, bit 1 = edge v1..v2 is active, bit 2 = edge v2..v0 is active
	/// An active edge is an edge that is not connected to another triangle in such a way that it is impossible to collide with the edge
	/// @param inSubShapeID2 The sub shape ID for the triangle
	void							Collide(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, uint8 inActiveEdges, const SubShapeID &inSubShapeID2);

protected:
	void							EmitHit(Vec3Arg inV0, Vec3Arg inV1, Vec3Arg inV2, Vec3Arg inTriNormal, bool inBackFacing, uint8 inActiveEdges, const SubShapeID &inSubShapeID2, Vec3Arg inPoint1, Vec3Arg inPoint2, Vec3Arg inPenetrationAxis, float inPenetrationDepth, float inMaxSep);

	const CollideShapeSettings &	mCollideShapeSettings;					///< Settings for this collision operation
	CollideShapeCollector &			mCollector;								///< The collector that will receive the results
	const ConvexShape *				mShape1;								///< The shape that we're colliding with
	Vec3							mScale1;								///< The scale of the shape (in shape local space) of the shape we're colliding with
	Vec3							mScale2;								///< The scale of the shape (in shape local space) of the shape we're colliding against
	Mat44							mTransform1;							///< Transform of the shape we're colliding with
	Mat44							mTransform2To1;							///< Transform that takes a point in space of the colliding shape to the shape we're colliding with
	AABox							mBoundsOf1;								///< Bounds of the colliding shape in local space
	AABox							mBoundsOf1InSpaceOf2;					///< Bounds of the colliding shape in space of shape we're colliding with
	Vec3							mBoundsCenter1;							///< Cached center of mBoundsOf1
	Vec3							mBoundsExtent1;							///< Cached half-extent of mBoundsOf1
	SubShapeID						mSubShapeID1;							///< Sub shape ID of colliding shape
	float							mScaleSign2;							///< Sign of the scale of object 2, -1 if object is inside out, 1 if not
	bool							mIsUnscaled2 = false;					///< True when mScale2 == (1,1,1)
	bool							mUseStage10d = false;					///< Cached Stage 10D flag
	bool							mHasFastVel = false;					///< PlayForge v7-44: True when |mActiveEdgeMovementDirection| > 0.25 m/s (gates thin-mesh front-face recovery)
	float							mVelConeSq = 0.0f;						///< PlayForge v7-44: 0.0625 * |vel|^2 for cosine-cone inward-normal approach test
	Vec3							mVelLocal = Vec3::sZero();				///< PlayForge v7-43: Relative linear velocity in shape 1 local space
	const ConvexHullShape *			mDirectHull1 = nullptr;					///< Non-null when unscaled ConvexHullShape direct SoA path is eligible
	bool							mDirectBox1 = false;					///< PlayForge v7-4: True when BoxShape direct SAT + zero-vtable GJK/EPA path is eligible
	Vec3							mBoxHalfExtent = Vec3::sZero();			///< PlayForge v7-4: Scaled BoxShape half-extent (excluding convex radius for GJK)
	Vec3							mBoxHalfExtentIncl = Vec3::sZero();		///< PlayForge v7-4: Scaled BoxShape full half-extent (including convex radius)
	float							mBoxConvexRadius = 0.0f;				///< PlayForge v7-4: Scaled BoxShape convex radius
	bool							mHasCachedFace = false;					///< Coplanar supporting-face cache valid
	Vec3							mCachedFaceAxis = Vec3::sZero();		///< Unit local axis for cached supporting face
	Shape::SupportingFace			mCachedFace;							///< Cached world-space supporting face of shape 1
	ConvexShape::SupportBuffer		mBufferExCvxRadius;						///< Buffer that holds the support function data excluding convex radius
	ConvexShape::SupportBuffer		mBufferIncCvxRadius;					///< Buffer that holds the support function data including convex radius
	const ConvexShape::Support *	mShape1ExCvxRadius = nullptr;			///< Actual support function object excluding convex radius
	const ConvexShape::Support *	mShape1IncCvxRadius = nullptr;			///< Actual support function object including convex radius
};

JPH_NAMESPACE_END
