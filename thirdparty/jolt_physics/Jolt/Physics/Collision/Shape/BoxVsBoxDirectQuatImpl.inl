// PlayForge v7-43: Single-source-of-truth implementation for BoxShape::sCollideBoxVsBoxDirectQuat
// Compiled both as portable SSE2/NEON (BoxShape.cpp) and as runtime-dispatched AVX2+FMA (PlayForgeAvx2FindKernels.cpp).
bool PF_BOX_DIRECT_QUAT_FN(const BoxShape *inBox1, const BoxShape *inBox2, QuatArg inRot1, QuatArg inRot2, Vec3Arg inDeltaPos, float inMaxSeparationDistance, float inManifoldTolerance, RVec3Arg inBaseOffset, ContactManifold &outManifold, float *outSepMargin, Vec3 *ioRelPos, Quat *ioRelRot, bool *ioHasRel)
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
	const Vec3 r0 = R.GetColumn3(0);
	const Vec3 r1 = R.GetColumn3(1);
	const Vec3 r2 = R.GetColumn3(2);
	const Vec3 v_max_sep = Vec3::sReplicate(max_sep);

	// 1. SIMD 3-axis Box 1 face reject (pure SIMD Swizzle splats, zero scalar lane extracts; runs BEFORE RT transpose!)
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

	const Mat44 RT = R.Transposed3x3();
	const Vec3 row0 = RT.GetColumn3(0);
	const Vec3 row1 = RT.GetColumn3(1);
	const Vec3 row2 = RT.GetColumn3(2);
	const Vec3 arow0 = row0.Abs();
	const Vec3 arow1 = row1.Abs();
	const Vec3 arow2 = row2.Abs();
	const float a0 = he1.GetX(), a1 = he1.GetY(), a2 = he1.GetZ();
	const float b0 = he2.GetX(), b1 = he2.GetY(), b2 = he2.GetZ();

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

	// 3. PlayForge v7-20: Fused single-pass 4-wide SIMD 9-edge cross-axis reject + best-axis refinement
	// (eliminates 12 XMM register spills/reloads and 3 redundant num*num passes across Group 0/1/2!)
	const float sep0 = sep_a.GetX(), sep1 = sep_a.GetY(), sep2 = sep_a.GetZ();
	const float sep3 = sep_b.GetX(), sep4 = sep_b.GetY(), sep5 = sep_b.GetZ();
	const float tp3 = tp_b.GetX(), tp4 = tp_b.GetY(), tp5 = tp_b.GetZ();

	float best_sep = sep0;
	int best_axis = 0;
	if (sep1 > best_sep) { best_sep = sep1; best_axis = 1; }
	if (sep2 > best_sep) { best_sep = sep2; best_axis = 2; }
	if (sep3 > best_sep) { best_sep = sep3; best_axis = 3; }
	if (sep4 > best_sep) { best_sep = sep4; best_axis = 4; }
	if (sep5 > best_sep) { best_sep = sep5; best_axis = 5; }
	float best_edge_sep = best_sep + 0.001f + 0.05f * std::fabs(best_sep);
	Vec3 best_n;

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

	auto process_edge_group = [&](int base_id, Vec4Arg inLenSq, Vec4Arg inTp, Vec4Arg inRa, Vec4Arg inRb, int ea) -> bool {
		const Vec4 num = inTp.Abs() - (inRa + inRb);
		const Vec4 num2 = num * num;
		const UVec4 valid = Vec4::sGreater(inLenSq, v_eps);
		const UVec4 pos_num = Vec4::sGreater(num, v_zero);
		const UVec4 rej = UVec4::sAnd(valid, UVec4::sAnd(pos_num, Vec4::sGreater(num2, v_m_thresh_sq * inLenSq)));
		if (rej.TestAnyTrue())
		{
			if (outSepMargin != nullptr)
			{
				float best_m = 0.0f;
				for (int j = 0; j < 3; ++j)
					if (inLenSq[j] > 1.0e-4f && num[j] > 0.0f)
						best_m = max(best_m, num[j] * PlayForgeFastRsqrt(inLenSq[j]) - m_thresh);
				*outSepMargin = best_m;
			}
			return false;
		}
		const float e_thresh = best_edge_sep + cr_sum;
		const Vec4 v_eth2 = Vec4::sReplicate(e_thresh * e_thresh) * inLenSq;
		const UVec4 cand = (e_thresh >= 0.0f)
			? UVec4::sAnd(valid, UVec4::sAnd(pos_num, Vec4::sGreater(num2, v_eth2)))
			: UVec4::sAnd(valid, UVec4::sOr(Vec4::sGreaterOrEqual(num, v_zero), Vec4::sLess(num2, v_eth2)));
		if (cand.TestAnyTrue())
		{
			for (int j = 0; j < 3; ++j)
			{
				const float lsq = inLenSq[j];
				if (lsq <= 1.0e-4f)
					continue;
				const float nval = num[j];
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
		}
		return true;
	};

	if (!process_edge_group(6,
			vrow2 * vrow2 + vrow1 * vrow1,
			Vec4::sReplicate(tz) * vrow1 - Vec4::sReplicate(ty) * vrow2,
			Vec4::sReplicate(ia1) * varow2 + Vec4::sReplicate(ia2) * varow1,
			v_ib_a * varow0.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Y, SWIZZLE_W>() + v_ib_b * varow0.Swizzle<SWIZZLE_Y, SWIZZLE_X, SWIZZLE_X, SWIZZLE_W>(),
			0))
		return false;

	if (!process_edge_group(9,
			vrow2 * vrow2 + vrow0 * vrow0,
			Vec4::sReplicate(tx) * vrow2 - Vec4::sReplicate(tz) * vrow0,
			Vec4::sReplicate(ia0) * varow2 + Vec4::sReplicate(ia2) * varow0,
			v_ib_a * varow1.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Y, SWIZZLE_W>() + v_ib_b * varow1.Swizzle<SWIZZLE_Y, SWIZZLE_X, SWIZZLE_X, SWIZZLE_W>(),
			1))
		return false;

	if (!process_edge_group(12,
			vrow1 * vrow1 + vrow0 * vrow0,
			Vec4::sReplicate(ty) * vrow0 - Vec4::sReplicate(tx) * vrow1,
			Vec4::sReplicate(ia0) * varow1 + Vec4::sReplicate(ia1) * varow0,
			v_ib_a * varow2.Swizzle<SWIZZLE_Z, SWIZZLE_Z, SWIZZLE_Y, SWIZZLE_W>() + v_ib_b * varow2.Swizzle<SWIZZLE_Y, SWIZZLE_X, SWIZZLE_X, SWIZZLE_W>(),
			2))
		return false;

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

	// Materialize face normal only on confirmed face hits (zero wasted normal writes on misses!)
	if (best_axis < 6)
	{
		switch (best_axis)
		{
		case 0: best_n = Vec3(tx >= 0.0f ? 1.0f : -1.0f, 0.0f, 0.0f); break;
		case 1: best_n = Vec3(0.0f, ty >= 0.0f ? 1.0f : -1.0f, 0.0f); break;
		case 2: best_n = Vec3(0.0f, 0.0f, tz >= 0.0f ? 1.0f : -1.0f); break;
		case 3: best_n = tp3 >= 0.0f ? r0 : -r0; break;
		case 4: best_n = tp4 >= 0.0f ? r1 : -r1; break;
		default: best_n = tp5 >= 0.0f ? r2 : -r2; break;
		}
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
		// PlayForge v7-42: Ericson §5.1.9 simultaneous edge-edge clamping + rounded-box bevel
		const int ea = (best_axis - 6) / 3;
		const int eb = (best_axis - 6) % 3;

		const float ia0 = max(0.0f, a0 - cr1), ia1 = max(0.0f, a1 - cr1), ia2 = max(0.0f, a2 - cr1);
		const float ib0 = max(0.0f, b0 - cr2), ib1 = max(0.0f, b1 - cr2), ib2 = max(0.0f, b2 - cr2);

		Vec3 c1(
			best_n.GetX() >= 0.0f ? ia0 : -ia0,
			best_n.GetY() >= 0.0f ? ia1 : -ia1,
			best_n.GetZ() >= 0.0f ? ia2 : -ia2);
		c1.SetComponent(ea, 0.0f);
		Vec3 u1 = Vec3::sZero();
		u1.SetComponent(ea, 1.0f);
		const float h1 = max(0.0f, he1[ea] - cr1);

		Vec3 c2_local(
			n_in_2.GetX() >= 0.0f ? -ib0 : ib0,
			n_in_2.GetY() >= 0.0f ? -ib1 : ib1,
			n_in_2.GetZ() >= 0.0f ? -ib2 : ib2);
		c2_local.SetComponent(eb, 0.0f);
		const Vec3 c2 = xf2_to_1 * c2_local;
		const Vec3 u2 = xf2_to_1.GetColumn3(eb);
		const float h2 = max(0.0f, he2[eb] - cr2);

		const Vec3 d = c1 - c2;
		float s = 0.0f, w = 0.0f;
		sClosestPointsSegmentSegment(u1.Dot(u2), u1.Dot(d), u2.Dot(d), h1, h2, s, w);
		point1 = (c1 + u1 * s) + best_n * cr1;
		point2 = (c2 + u2 * w) - best_n * cr2;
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
