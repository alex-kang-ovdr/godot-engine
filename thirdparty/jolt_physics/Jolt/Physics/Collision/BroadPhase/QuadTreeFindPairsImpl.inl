// PlayForge v7-43: Single-source-of-truth implementation for QuadTree::FindCollidingPairs & FindCollidingPairsAllActiveDynamic
// Compiled both as portable SSE2/NEON (QuadTree.cpp) and as runtime-dispatched AVX2+FMA+TZCNT (PlayForgeAvx2FindKernels.cpp).
void PF_QT_FIND_PAIRS_FN(const BodyVector &inBodies, const BodyID *inActiveBodies, int inNumActiveBodies, float inSpeculativeContactDistance, BodyPairCollector &ioPairCollector, const ObjectLayerPairFilter &inObjectLayerPairFilter, bool inIncrementalMovingOnly) const
{
	// Note that we don't lock the tree at this point. We know that the tree is not going to be swapped or deleted while finding collision pairs due to the way the jobs are scheduled in the PhysicsSystem::Update.
	// We double check this at the end of the function.
	const RootNode &root_node = GetCurrentRoot();
	JPH_ASSERT(root_node.mIndex != cInvalidNodeIndex);

	// Assert sane input
	JPH_ASSERT(inActiveBodies != nullptr);
	JPH_ASSERT(inNumActiveBodies > 0);

	Array<NodeID, STLLocalAllocator<NodeID, cStackSize>> node_stack_array;
	node_stack_array.resize(cStackSize);
	NodeID *node_stack = node_stack_array.data();

	const Body *const *bodies_ptr = inBodies.data();
	const Vec3 expand = Vec3::sReplicate(inSpeculativeContactDistance);
	const NodeID root_id = root_node.GetNodeID();

	// Handle degenerate single-body root
	if (root_id.IsBody())
	{
		const BodyID b2_id = root_id.GetBodyID();
		const Body &body2 = *bodies_ptr[b2_id.GetIndex()];
		const AABox bounds2 = body2.GetWorldSpaceBounds();
		for (int b1 = 0; b1 < inNumActiveBodies; ++b1)
		{
			const BodyID b1_id = inActiveBodies[b1];
			if (b1_id != b2_id)
			{
				const Body &body1 = *bodies_ptr[b1_id.GetIndex()];
				AABox bounds1 = body1.GetWorldSpaceBounds();
				bounds1.ExpandBy(expand);
				if (bounds1.Overlaps(bounds2)
					&& ((inIncrementalMovingOnly && !body2.IsStatic() && body2.IsPoseStaticStep() && !body2.IsSoftBody())
						? ((body1.GetCollideKinematicVsNonDynamic() || body2.GetCollideKinematicVsNonDynamic()
							|| body1.IsDynamic() || body2.IsDynamic()
							|| (body1.IsKinematic() && body2.IsSensor()) || (body2.IsKinematic() && body1.IsSensor()))
							&& body1.GetCollisionGroup().CanCollide(body2.GetCollisionGroup()))
						: Body::sFindCollidingPairsCanCollide(body1, body2))
					&& inObjectLayerPairFilter.ShouldCollide(body1.GetObjectLayer(), body2.GetObjectLayer()))
					ioPairCollector.AddHit({ b1_id, b2_id });
			}
		}
		JPH_ASSERT(root_node.mIndex != cInvalidNodeIndex);
		JPH_ASSERT(&root_node == &GetCurrentRoot());
		return;
	}

	// Loop over all active bodies (PlayForge v7-21: hoisted bounds1 splats, internal-only stack, dual-line Node prefetch + leaf MLP prefetch)
	for (int b1 = 0; b1 < inNumActiveBodies; ++b1)
	{
		if (b1 + 4 < inNumActiveBodies)
			PlayForgePrefetch(bodies_ptr[inActiveBodies[b1 + 4].GetIndex()]);

		BodyID b1_id = inActiveBodies[b1];
		const Body &body1 = *bodies_ptr[b1_id.GetIndex()];
		JPH_ASSERT(!body1.IsStatic());

	#ifdef JPH_TRACK_SIMULATION_STATS
		uint64 start_tick = GetProcessorTickCount();
	#endif

		// Expand the bounding box by the speculative contact distance
		AABox bounds1 = body1.GetWorldSpaceBounds();
		bounds1.ExpandBy(expand);

		const Vec4 b1_minx = bounds1.mMin.SplatX();
		const Vec4 b1_miny = bounds1.mMin.SplatY();
		const Vec4 b1_minz = bounds1.mMin.SplatZ();
		const Vec4 b1_maxx = bounds1.mMax.SplatX();
		const Vec4 b1_maxy = bounds1.mMax.SplatY();
		const Vec4 b1_maxz = bounds1.mMax.SplatZ();

		// Test each body with the tree (internal-node-only stack)
		node_stack[0] = root_id;
		int top = 0;
		do
		{
			const Node &node = mAllocator->Get(node_stack[top--].GetNodeIndex());
			JPH_ASSERT(IsAligned(&node, JPH_CACHE_LINE_SIZE));

			if (top >= 0)
			{
				const char *next_node_ptr = reinterpret_cast<const char *>(&mAllocator->Get(node_stack[top].GetNodeIndex()));
				PlayForgePrefetch(next_node_ptr);
				PlayForgePrefetch(next_node_ptr + 64);
			}

			const Vec4 bounds_minx = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMinX);
			const Vec4 bounds_miny = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMinY);
			const Vec4 bounds_minz = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMinZ);
			const Vec4 bounds_maxx = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMaxX);
			const Vec4 bounds_maxy = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMaxY);
			const Vec4 bounds_maxz = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMaxZ);

			const UVec4 nooverlapx = UVec4::sOr(Vec4::sGreater(b1_minx, bounds_maxx), Vec4::sGreater(bounds_minx, b1_maxx));
			const UVec4 nooverlapy = UVec4::sOr(Vec4::sGreater(b1_miny, bounds_maxy), Vec4::sGreater(bounds_miny, b1_maxy));
			const UVec4 nooverlapz = UVec4::sOr(Vec4::sGreater(b1_minz, bounds_maxz), Vec4::sGreater(bounds_minz, b1_maxz));
			uint32 mask = (~UVec4::sOr(UVec4::sOr(nooverlapx, nooverlapy), nooverlapz).GetTrues()) & 0xFu;

			if (mask != 0u)
			{
				if (top + 4 >= (int)node_stack_array.size())
				{
					sQuadTreePerformanceWarning();
					node_stack_array.resize(node_stack_array.size() << 1);
					node_stack = node_stack_array.data();
				}

				BodyID leaf_ids[4];
				int num_leaves = 0;
				do
				{
					const uint32 c = CountTrailingZeros(mask);
					mask &= mask - 1u;
					const NodeID child_id = node.mChildNodeID[c];
					if (child_id.IsBody())
					{
						const BodyID b2_id = child_id.GetBodyID();
						if (b1_id != b2_id)
						{
							PlayForgePrefetch(bodies_ptr[b2_id.GetIndex()]);
							leaf_ids[num_leaves++] = b2_id;
						}
					}
					else if (child_id.IsValid())
					{
						node_stack[++top] = child_id;
					}
				}
				while (mask != 0u);

				for (int l = 0; l < num_leaves; ++l)
				{
					const BodyID b2_id = leaf_ids[l];
					const Body &body2 = *bodies_ptr[b2_id.GetIndex()];
					if (bounds1.Overlaps(body2.GetWorldSpaceBounds()) // Cheap inline AABB check before virtual ShouldCollide
						&& ((inIncrementalMovingOnly && !body2.IsStatic() && body2.IsPoseStaticStep() && !body2.IsSoftBody())
							? ((body1.GetCollideKinematicVsNonDynamic() || body2.GetCollideKinematicVsNonDynamic()
								|| body1.IsDynamic() || body2.IsDynamic()
								|| (body1.IsKinematic() && body2.IsSensor()) || (body2.IsKinematic() && body1.IsSensor()))
								&& body1.GetCollisionGroup().CanCollide(body2.GetCollisionGroup()))
							: Body::sFindCollidingPairsCanCollide(body1, body2))
						&& inObjectLayerPairFilter.ShouldCollide(body1.GetObjectLayer(), body2.GetObjectLayer()))
					{
						ioPairCollector.AddHit({ b1_id, b2_id });
					}
				}
			}
		}
		while (top >= 0);

	#ifdef JPH_TRACK_SIMULATION_STATS
		uint64 num_ticks = GetProcessorTickCount() - start_tick;
		const_cast<MotionProperties::SimulationStats &>(body1.GetMotionPropertiesUnchecked()->GetSimulationStats()).mBroadPhaseTicks += num_ticks;
	#endif
	}

	// Test that the root node was not swapped while finding collision pairs.
	// This would mean that UpdateFinalize/DiscardOldTree ran during collision detection which should not be possible due to the way the jobs are scheduled.
	JPH_ASSERT(root_node.mIndex != cInvalidNodeIndex);
	JPH_ASSERT(&root_node == &GetCurrentRoot());
}

void PF_QT_FIND_ALL_ACTIVE_FN(const BodyVector &inBodies, const BodyID *inActiveBodies, int inNumActiveBodies, float inSpeculativeContactDistance, BodyPairCollector &ioPairCollector, bool inAllNoGroupFilter, bool inIncrementalMovingOnly) const
{
	JPH_PROFILE_FUNCTION();

	const RootNode &root_node = GetCurrentRoot();
	if (root_node.mIndex == cInvalidNodeIndex)
		return;

	JPH_ASSERT(inActiveBodies != nullptr);
	JPH_ASSERT(inNumActiveBodies > 0);

	Array<NodeID, STLLocalAllocator<NodeID, cStackSize>> node_stack_array;
	node_stack_array.resize(cStackSize);
	NodeID *node_stack = node_stack_array.data();

	const Body *const *bodies_ptr = inBodies.data();
	const Vec3 expand = Vec3::sReplicate(inSpeculativeContactDistance);
	const NodeID root_id = root_node.GetNodeID();

	// Handle degenerate single-body root
	if (root_id.IsBody())
		return;

	for (int b1 = 0; b1 < inNumActiveBodies; ++b1)
	{
		if (b1 + 4 < inNumActiveBodies)
			PlayForgePrefetch(bodies_ptr[inActiveBodies[b1 + 4].GetIndex()]);

		BodyID b1_id = inActiveBodies[b1];
		const Body &body1 = *bodies_ptr[b1_id.GetIndex()];
		AABox bounds1 = body1.GetWorldSpaceBounds();
		bounds1.ExpandBy(expand);

		// PlayForge v6: Hoist 6x Vec4 splats of bounds1 ONCE per body (eliminates 6 shuffles per QuadTree node visit!)
		const Vec4 b1_minx = bounds1.mMin.SplatX();
		const Vec4 b1_miny = bounds1.mMin.SplatY();
		const Vec4 b1_minz = bounds1.mMin.SplatZ();
		const Vec4 b1_maxx = bounds1.mMax.SplatX();
		const Vec4 b1_maxy = bounds1.mMax.SplatY();
		const Vec4 b1_maxz = bounds1.mMax.SplatZ();

		// PlayForge v6 / v7-21 / v7-25 / v7-30: Internal-node-only stack + dual cache-line Node prefetch (+0,+64)
		// + cross-node 32-leaf Body prefetch buffer + incremental moving-vs-pose-static symmetry
		BodyID pending_leaves[32];
		int num_pending = 0;
		auto flush_pending = [&]() {
			if (inAllNoGroupFilter)
			{
				if (inIncrementalMovingOnly)
				{
					for (int l = 0; l < num_pending; ++l)
					{
						const BodyID b2_id = pending_leaves[l];
						const Body &body2 = *bodies_ptr[b2_id.GetIndex()];
						if ((body2.IsPoseStaticStep() || b1_id < b2_id) && bounds1.Overlaps(body2.GetWorldSpaceBounds()))
							ioPairCollector.AddHit({ b1_id, b2_id });
					}
				}
				else
				{
					for (int l = 0; l < num_pending; ++l)
					{
						const BodyID b2_id = pending_leaves[l];
						const Body &body2 = *bodies_ptr[b2_id.GetIndex()];
						if (bounds1.Overlaps(body2.GetWorldSpaceBounds()))
							ioPairCollector.AddHit({ b1_id, b2_id });
					}
				}
			}
			else
			{
				for (int l = 0; l < num_pending; ++l)
				{
					const BodyID b2_id = pending_leaves[l];
					const Body &body2 = *bodies_ptr[b2_id.GetIndex()];
					if ((!inIncrementalMovingOnly || body2.IsPoseStaticStep() || b1_id < b2_id)
						&& bounds1.Overlaps(body2.GetWorldSpaceBounds())
						&& body1.GetCollisionGroup().CanCollide(body2.GetCollisionGroup()))
						ioPairCollector.AddHit({ b1_id, b2_id });
				}
			}
			num_pending = 0;
		};

		node_stack[0] = root_id;
		int top = 0;
		do
		{
			const Node &node = mAllocator->Get(node_stack[top--].GetNodeIndex());
			JPH_ASSERT(IsAligned(&node, JPH_CACHE_LINE_SIZE));

			if (top >= 0)
			{
				const char *next_node_ptr = reinterpret_cast<const char *>(&mAllocator->Get(node_stack[top].GetNodeIndex()));
				PlayForgePrefetch(next_node_ptr);
				PlayForgePrefetch(next_node_ptr + 64);
			}

			const Vec4 bounds_minx = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMinX);
			const Vec4 bounds_miny = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMinY);
			const Vec4 bounds_minz = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMinZ);
			const Vec4 bounds_maxx = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMaxX);
			const Vec4 bounds_maxy = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMaxY);
			const Vec4 bounds_maxz = Vec4::sLoadFloat4Aligned((const Float4 *)&node.mBoundsMaxZ);

			const UVec4 nooverlapx = UVec4::sOr(Vec4::sGreater(b1_minx, bounds_maxx), Vec4::sGreater(bounds_minx, b1_maxx));
			const UVec4 nooverlapy = UVec4::sOr(Vec4::sGreater(b1_miny, bounds_maxy), Vec4::sGreater(bounds_miny, b1_maxy));
			const UVec4 nooverlapz = UVec4::sOr(Vec4::sGreater(b1_minz, bounds_maxz), Vec4::sGreater(bounds_minz, b1_maxz));
			uint32 mask = (~UVec4::sOr(UVec4::sOr(nooverlapx, nooverlapy), nooverlapz).GetTrues()) & 0xFu;

			if (mask != 0u)
			{
				if (top + 4 >= (int)node_stack_array.size())
				{
					sQuadTreePerformanceWarning();
					node_stack_array.resize(node_stack_array.size() << 1);
					node_stack = node_stack_array.data();
				}

				if (num_pending >= 28)
					flush_pending();

				do
				{
					const uint32 c = CountTrailingZeros(mask);
					mask &= mask - 1u;
					const NodeID child_id = node.mChildNodeID[c];
					if (child_id.IsBody())
					{
						// Stage 9B-1 / v7-30: Canonical pair check (or all b2 != b1 in incremental moving-only mode)
						const BodyID b2_id = child_id.GetBodyID();
						if (inIncrementalMovingOnly ? (b1_id != b2_id) : (b1_id < b2_id))
						{
							PlayForgePrefetch(bodies_ptr[b2_id.GetIndex()]);
							pending_leaves[num_pending++] = b2_id;
						}
					}
					else if (child_id.IsValid())
					{
						node_stack[++top] = child_id;
					}
				}
				while (mask != 0u);
			}
		}
		while (top >= 0);

		if (num_pending > 0)
			flush_pending();
	}
}
