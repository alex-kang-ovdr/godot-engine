// PlayForge v7-48: Shared 2-arg MeshShape::CastRay implementation for portable SSE2/NEON and runtime-dispatched AVX2+F16C+FMA (NodeCodecQuadTreeHalfFloat vcvtph2ps + RayAABox4 + Moller-Trumbore).
bool PF_MESH_CAST_RAY_FN(const RayCast &inRay, const SubShapeIDCreator &inSubShapeIDCreator, RayCastResult &ioHit) const
{
	JPH_PROFILE_FUNCTION();

	using PfTriCodec = TriangleCodecIndexed8BitPackSOA4Flags;
	using PfNodeCodec = NodeCodecQuadTreeHalfFloat;

	const PfNodeCodec::Header *header = mTree.Get<PfNodeCodec::Header>(0);
	const PfTriCodec::TriangleHeader *tri_header = mTree.Get<PfTriCodec::TriangleHeader>(PfNodeCodec::HeaderSize);
	const RayInvDirection inv_dir(inRay.mDirection);
	const uint32 par_mask = uint32(inv_dir.mIsParallel.GetTrues()) & 7u;
	const uint block_bits = PfNodeCodec::DecodingContext::sTriangleBlockIDBits(header);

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

			JPH_INLINE void		VisitTriangles(const PfTriCodec::DecodingContext &ioContext, const void *inTriangles, int inNumTriangles, uint32 inTriangleBlockID)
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
			float				mDistanceStack[PfNodeCodec::StackSize];
		};

		Visitor visitor(ioHit, inRay, inv_dir, block_bits, inSubShapeIDCreator);
		PfNodeCodec::DecodingContext node_ctx(header);
		const PfTriCodec::DecodingContext triangle_ctx(tri_header);
		node_ctx.WalkTree(&mTree[0], triangle_ctx, visitor);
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
