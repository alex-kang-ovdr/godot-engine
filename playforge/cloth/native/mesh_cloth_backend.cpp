#include "mesh_cloth_backend.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <queue>
#include <unordered_map>
#include <unordered_set>

namespace playforge_cloth {

namespace {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kDegToRad = kPi / 180.0f;
constexpr float kRadToDeg = 180.0f / kPi;

inline float clampf(float v, float lo, float hi) {
	return std::fmax(lo, std::fmin(hi, v));
}

inline float mapped_range_clamped(float value, float in_min, float in_max, float out_min, float out_max) {
	if (std::fabs(in_max - in_min) < 1e-6f) {
		return value >= in_max ? out_max : out_min;
	}
	const float t = clampf((value - in_min) / (in_max - in_min), 0.0f, 1.0f);
	return out_min + (out_max - out_min) * t;
}

inline float stiffness_to_compliance(float p_stiffness) {
	const float s = clampf(p_stiffness, 0.0f, 1.0f);
	if (s >= 0.999f) {
		return 0.0f;
	}
	if (s <= 0.001f) {
		return 1e6f;
	}
	const float inv = (1.0f - s) / s;
	return inv * inv * 0.0005f;
}

inline float bend_stiffness_to_compliance(float p_stiffness) {
	const float s = clampf(p_stiffness, 0.0f, 1.0f);
	if (s >= 0.999f) {
		return 0.00001f;
	}
	if (s <= 0.001f) {
		return 1e7f;
	}
	const float inv = (1.0f - s) / s;
	return inv * inv * 0.02f;
}

inline float compute_signed_dihedral_angle(const Vec3 &p0, const Vec3 &p1, const Vec3 &p2, const Vec3 &p3) {
	const Vec3 e = p1 - p0;
	const float elen = e.length();
	if (elen < 1e-7f) {
		return 0.0f;
	}
	const Vec3 e_hat = e / elen;
	const Vec3 n1 = cross(e, p2 - p0).normalized();
	const Vec3 n2 = cross(p3 - p0, e).normalized();
	if (n1.length_sq() < 0.25f || n2.length_sq() < 0.25f) {
		return 0.0f;
	}
	const float cos_a = clampf(dot(n1, n2), -1.0f, 1.0f);
	const float sin_a = dot(cross(n2, n1), e_hat);
	return std::atan2(sin_a, cos_a);
}

inline float wrap_angle_pi(float a) {
	while (a > kPi) {
		a -= 2.0f * kPi;
	}
	while (a < -kPi) {
		a += 2.0f * kPi;
	}
	return a;
}

struct CellKey {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;
	bool operator==(const CellKey &o) const { return x == o.x && y == o.y && z == o.z; }
};

struct CellKeyHash {
	size_t operator()(const CellKey &k) const {
		size_t h = static_cast<size_t>(k.x) * 73856093u;
		h ^= static_cast<size_t>(k.y) * 19349663u;
		h ^= static_cast<size_t>(k.z) * 83492791u;
		return h;
	}
};

inline uint64_t make_edge_key(int32_t a, int32_t b) {
	const uint32_t lo = static_cast<uint32_t>(std::min(a, b));
	const uint32_t hi = static_cast<uint32_t>(std::max(a, b));
	return (static_cast<uint64_t>(lo) << 32) | static_cast<uint64_t>(hi);
}

// Project point P onto triangle (A, B, C) and return clamped barycentric coordinates + squared distance.
float closest_point_on_triangle(
		const Vec3 &p, const Vec3 &a, const Vec3 &b, const Vec3 &c,
		float &out_u, float &out_v, float &out_w, Vec3 &out_closest) {
	const Vec3 ab = b - a;
	const Vec3 ac = c - a;
	const Vec3 ap = p - a;
	const float d1 = dot(ab, ap);
	const float d2 = dot(ac, ap);
	if (d1 <= 0.0f && d2 <= 0.0f) {
		out_u = 1.0f; out_v = 0.0f; out_w = 0.0f; out_closest = a;
		return (p - out_closest).length_sq();
	}

	const Vec3 bp = p - b;
	const float d3 = dot(ab, bp);
	const float d4 = dot(ac, bp);
	if (d3 >= 0.0f && d4 <= d3) {
		out_u = 0.0f; out_v = 1.0f; out_w = 0.0f; out_closest = b;
		return (p - out_closest).length_sq();
	}

	const float vc = d1 * d4 - d3 * d2;
	if (vc <= 0.0f && d1 >= 0.0f && d3 <= 0.0f) {
		const float v = d1 / std::fmax(1e-8f, d1 - d3);
		out_u = 1.0f - v; out_v = v; out_w = 0.0f; out_closest = a + ab * v;
		return (p - out_closest).length_sq();
	}

	const Vec3 cp = p - c;
	const float d5 = dot(ab, cp);
	const float d6 = dot(ac, cp);
	if (d6 >= 0.0f && d5 <= d6) {
		out_u = 0.0f; out_v = 0.0f; out_w = 1.0f; out_closest = c;
		return (p - out_closest).length_sq();
	}

	const float vb = d5 * d2 - d1 * d6;
	if (vb <= 0.0f && d2 >= 0.0f && d6 <= 0.0f) {
		const float w = d2 / std::fmax(1e-8f, d2 - d6);
		out_u = 1.0f - w; out_v = 0.0f; out_w = w; out_closest = a + ac * w;
		return (p - out_closest).length_sq();
	}

	const float va = d3 * d6 - d5 * d4;
	if (va <= 0.0f && (d4 - d3) >= 0.0f && (d5 - d6) >= 0.0f) {
		const float w = (d4 - d3) / std::fmax(1e-8f, (d4 - d3) + (d5 - d6));
		out_u = 0.0f; out_v = 1.0f - w; out_w = w; out_closest = b + (c - b) * w;
		return (p - out_closest).length_sq();
	}

	const float denom = 1.0f / std::fmax(1e-8f, va + vb + vc);
	const float v = vb * denom;
	const float w = vc * denom;
	out_u = 1.0f - v - w;
	out_v = v;
	out_w = w;
	out_closest = a * out_u + b * out_v + c * out_w;
	return (p - out_closest).length_sq();
}

void closest_points_segments_mesh(
		const Vec3 &a0, const Vec3 &a1,
		const Vec3 &b0, const Vec3 &b1,
		float &out_s, float &out_t) {
	const Vec3 d1 = a1 - a0;
	const Vec3 d2 = b1 - b0;
	const Vec3 r = a0 - b0;
	const float a = dot(d1, d1);
	const float e = dot(d2, d2);
	const float f = dot(d2, r);
	float s = 0.0f;
	float t = 0.0f;
	if (a <= 1e-8f && e <= 1e-8f) {
		out_s = 0.0f; out_t = 0.0f; return;
	}
	if (a <= 1e-8f) {
		s = 0.0f; t = clampf(f / e, 0.0f, 1.0f);
	} else {
		const float c = dot(d1, r);
		if (e <= 1e-8f) {
			t = 0.0f; s = clampf(-c / a, 0.0f, 1.0f);
		} else {
			const float b = dot(d1, d2);
			const float denom = a * e - b * b;
			s = denom > 1e-8f ? clampf((b * f - c * e) / denom, 0.0f, 1.0f) : 0.0f;
			t = (b * s + f) / e;
			if (t < 0.0f) {
				t = 0.0f; s = clampf(-c / a, 0.0f, 1.0f);
			} else if (t > 1.0f) {
				t = 1.0f; s = clampf((b - c) / a, 0.0f, 1.0f);
			}
		}
	}
	out_s = s; out_t = t;
}

float signed_penetration_mesh_ex(
		const Vec3 &p,
		float p_radius,
		const ColliderDesc &c,
		Vec3 &out_push,
		Vec3 &out_contact_pt,
		Vec3 &out_contact_normal,
		Vec3 &out_col_center) {
	out_push = Vec3();
	out_contact_pt = p;
	out_contact_normal = Vec3(0.0f, 1.0f, 0.0f);
	out_col_center = c.p0;
	if (c.type == ColliderType::SPHERE) {
		const Vec3 diff = p - c.p0;
		const float dist = diff.length();
		if (!c.inside) {
			const float min_d = c.r0 + p_radius;
			if (dist < min_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = min_d - dist;
				out_push = n * pen;
				out_contact_normal = n;
				out_contact_pt = c.p0 + n * c.r0;
				return pen;
			}
		} else {
			const float max_d = std::fmax(0.001f, c.r0 - p_radius);
			if (dist > max_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = dist - max_d;
				out_push = -n * pen;
				out_contact_normal = -n;
				out_contact_pt = c.p0 + n * c.r0;
				return pen;
			}
		}
		return 0.0f;
	}
	if (c.type == ColliderType::TAPERED_CAPSULE) {
		const Vec3 ab = c.p1 - c.p0;
		const float ab_sq = ab.length_sq();
		const float t = ab_sq > 1e-8f ? clampf(dot(p - c.p0, ab) / ab_sq, 0.0f, 1.0f) : 0.0f;
		const Vec3 closest = c.p0 + ab * t;
		const float cap_r = c.r0 + (c.r1 - c.r0) * t;
		const Vec3 diff = p - closest;
		const float dist = diff.length();
		out_col_center = (c.p0 + c.p1) * 0.5f;
		if (!c.inside) {
			const float min_d = cap_r + p_radius;
			if (dist < min_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = min_d - dist;
				out_push = n * pen;
				out_contact_normal = n;
				out_contact_pt = closest + n * cap_r;
				return pen;
			}
		} else {
			const float max_d = std::fmax(0.001f, cap_r - p_radius);
			if (dist > max_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = dist - max_d;
				out_push = -n * pen;
				out_contact_normal = -n;
				out_contact_pt = closest + n * cap_r;
				return pen;
			}
		}
		return 0.0f;
	}
	const Vec3 n = c.p1.normalized();
	const float signed_d = dot(p - c.p0, n);
	if (signed_d < p_radius) {
		const float pen = p_radius - signed_d;
		out_push = n * pen;
		out_contact_normal = n;
		out_contact_pt = p - n * signed_d;
		return pen;
	}
	return 0.0f;
}

} // namespace

TriFrame XPBDMeshClothInstance::_compute_tri_frame(const Vec3 &a, const Vec3 &b, const Vec3 &c) {
	TriFrame f;
	f.origin = (a + b + c) * (1.0f / 3.0f);
	const Vec3 ab = b - a;
	const Vec3 ac = c - a;
	const Vec3 t = ab.normalized();
	const Vec3 n = cross(ab, ac).normalized();
	if (t.length_sq() < 0.25f || n.length_sq() < 0.25f) {
		f.tangent = Vec3(1.0f, 0.0f, 0.0f);
		f.normal = Vec3(0.0f, 1.0f, 0.0f);
		f.bitangent = Vec3(0.0f, 0.0f, 1.0f);
		f.valid = false;
		return f;
	}
	f.tangent = t;
	f.normal = n;
	f.bitangent = cross(n, t).normalized();
	f.valid = true;
	return f;
}

bool XPBDMeshClothInstance::configure_mesh(
		const std::vector<Vec3> &p_render_pos,
		const std::vector<Vec3> &p_render_normal,
		const std::vector<int32_t> &p_render_indices,
		const std::vector<VertexSkinWeights> &p_render_skin,
		const std::vector<uint8_t> &p_render_states,
		const std::vector<float> &p_render_max_dist,
		const std::vector<float> &p_render_backstop_dist,
		const std::vector<float> &p_render_stiffness,
		const std::vector<float> &p_render_stitch_weights,
		const std::vector<Xform> &p_inv_bind_xforms,
		const MeshClothParams &p_params) {
	if (p_render_pos.empty() || p_render_indices.size() < 3) {
		return false;
	}

	params = p_params;
	render_vertex_count = static_cast<int32_t>(p_render_pos.size());
	render_rest_pos = p_render_pos;
	render_rest_normal = p_render_normal;
	if (static_cast<int32_t>(render_rest_normal.size()) != render_vertex_count) {
		render_rest_normal.assign(render_vertex_count, Vec3(0.0f, 0.0f, 1.0f));
	}
	render_indices = p_render_indices;
	render_skin = p_render_skin;
	if (static_cast<int32_t>(render_skin.size()) != render_vertex_count) {
		render_skin.assign(render_vertex_count, VertexSkinWeights());
	}
	inv_bind_xforms = p_inv_bind_xforms;
	bone_skin_xforms.assign(inv_bind_xforms.size(), Xform());

	render_out_pos = render_rest_pos;
	render_out_normal = render_rest_normal;
	deformed_targets.clear();

	_build_proxy_and_bindings(p_render_states, p_render_max_dist, p_render_backstop_dist, p_render_stiffness, p_render_stitch_weights);
	_build_floating_islands();
	_build_constraints();
	_build_lra_constraints();
	_build_stitch_constraints();

	pos.assign(proxy_vertex_count, Vec3());
	prev_pos.assign(proxy_vertex_count, Vec3());
	anim_pos.assign(proxy_vertex_count, Vec3());
	prev_anim_pos.assign(proxy_vertex_count, Vec3());
	anim_normal.assign(proxy_vertex_count, Vec3(0.0f, 0.0f, 1.0f));

	initialized = false;
	sim_time = 0.0;
	return proxy_vertex_count > 0 && !proxy_triangles.empty();
}

void XPBDMeshClothInstance::_build_proxy_and_bindings(
		const std::vector<uint8_t> &p_render_states,
		const std::vector<float> &p_render_max_dist,
		const std::vector<float> &p_render_backstop_dist,
		const std::vector<float> &p_render_stiffness,
		const std::vector<float> &p_render_stitch_weights) {
	// Spatial vertex clustering: reduces high-poly mesh by reduction_cell_size, or welds UV-seam duplicates via seam_weld_epsilon.
	const float cell = params.reduction_cell_size > 1e-4f
			? params.reduction_cell_size
			: std::fmax(1e-5f, params.seam_weld_epsilon);
	const float inv_cell = 1.0f / cell;

	std::unordered_map<CellKey, int32_t, CellKeyHash> cell_to_proxy;
	cell_to_proxy.reserve(static_cast<size_t>(render_vertex_count));
	render_to_proxy_cluster.assign(render_vertex_count, 0);

	std::vector<Vec3> accum_pos;
	std::vector<Vec3> accum_norm;
	std::vector<int32_t> accum_count;
	std::vector<VertexSkinWeights> first_skin;

	for (int32_t i = 0; i < render_vertex_count; ++i) {
		const Vec3 &rp = render_rest_pos[i];
		const CellKey key{
			static_cast<int32_t>(std::floor(rp.x * inv_cell + 0.5f)),
			static_cast<int32_t>(std::floor(rp.y * inv_cell + 0.5f)),
			static_cast<int32_t>(std::floor(rp.z * inv_cell + 0.5f)),
		};
		auto it = cell_to_proxy.find(key);
		if (it == cell_to_proxy.end()) {
			const int32_t pid = static_cast<int32_t>(accum_pos.size());
			cell_to_proxy.emplace(key, pid);
			accum_pos.push_back(rp);
			accum_norm.push_back(render_rest_normal[i]);
			accum_count.push_back(1);
			first_skin.push_back(render_skin[i]);
			render_to_proxy_cluster[i] = pid;
		} else {
			const int32_t pid = it->second;
			accum_pos[pid] += rp;
			accum_norm[pid] += render_rest_normal[i];
			accum_count[pid] += 1;
			render_to_proxy_cluster[i] = pid;
		}
	}

	proxy_vertex_count = static_cast<int32_t>(accum_pos.size());
	proxy_rest_pos.resize(proxy_vertex_count);
	proxy_rest_normal.resize(proxy_vertex_count);
	proxy_skin = std::move(first_skin);
	for (int32_t p = 0; p < proxy_vertex_count; ++p) {
		proxy_rest_pos[p] = accum_pos[p] / static_cast<float>(accum_count[p]);
		Vec3 n = accum_norm[p].normalized();
		proxy_rest_normal[p] = n.length_sq() > 0.25f ? n : Vec3(0.0f, 0.0f, 1.0f);
	}

	// Build deduplicated non-degenerate proxy triangles.
	proxy_triangles.clear();
	struct TriKey {
		int32_t a, b, c;
		bool operator==(const TriKey &o) const { return a == o.a && b == o.b && c == o.c; }
	};
	struct TriKeyHash {
		size_t operator()(const TriKey &t) const {
			return (static_cast<size_t>(t.a) * 73856093u) ^ (static_cast<size_t>(t.b) * 19349663u) ^ (static_cast<size_t>(t.c) * 83492791u);
		}
	};
	std::unordered_map<TriKey, int32_t, TriKeyHash> seen_tris;
	const size_t tri_count_in = render_indices.size() / 3;
	proxy_triangles.reserve(tri_count_in * 3);

	std::vector<std::vector<int32_t>> proxy_vert_tris(proxy_vertex_count);

	for (size_t t = 0; t < tri_count_in; ++t) {
		const int32_t r0 = render_indices[t * 3 + 0];
		const int32_t r1 = render_indices[t * 3 + 1];
		const int32_t r2 = render_indices[t * 3 + 2];
		if (r0 < 0 || r1 < 0 || r2 < 0 || r0 >= render_vertex_count || r1 >= render_vertex_count || r2 >= render_vertex_count) {
			continue;
		}
		const int32_t p0 = render_to_proxy_cluster[r0];
		const int32_t p1 = render_to_proxy_cluster[r1];
		const int32_t p2 = render_to_proxy_cluster[r2];
		if (p0 == p1 || p1 == p2 || p2 == p0) {
			continue;
		}
		int32_t s[3] = { p0, p1, p2 };
		std::sort(s, s + 3);
		const TriKey tk{ s[0], s[1], s[2] };
		if (seen_tris.find(tk) != seen_tris.end()) {
			continue;
		}
		const Vec3 area_vec = cross(proxy_rest_pos[p1] - proxy_rest_pos[p0], proxy_rest_pos[p2] - proxy_rest_pos[p0]);
		if (area_vec.length_sq() < 1e-10f) {
			continue;
		}
		const int32_t pt_idx = static_cast<int32_t>(proxy_triangles.size() / 3);
		seen_tris.emplace(tk, pt_idx);
		proxy_triangles.push_back(p0);
		proxy_triangles.push_back(p1);
		proxy_triangles.push_back(p2);
		proxy_vert_tris[p0].push_back(pt_idx);
		proxy_vert_tris[p1].push_back(pt_idx);
		proxy_vert_tris[p2].push_back(pt_idx);
	}

	// Precompute rest triangle frames for floating island & Sim->Display multi-triangle deformation.
	const int32_t proxy_tri_count = static_cast<int32_t>(proxy_triangles.size() / 3);
	proxy_rest_frames.resize(proxy_tri_count);
	for (int32_t pt = 0; pt < proxy_tri_count; ++pt) {
		proxy_rest_frames[pt] = _compute_tri_frame(
				proxy_rest_pos[proxy_triangles[pt * 3 + 0]],
				proxy_rest_pos[proxy_triangles[pt * 3 + 1]],
				proxy_rest_pos[proxy_triangles[pt * 3 + 2]]);
	}

	// Bind every high-res render vertex to the closest proxy triangle incident to its cluster.
	render_bindings.resize(render_vertex_count);
	for (int32_t i = 0; i < render_vertex_count; ++i) {
		const int32_t pid = render_to_proxy_cluster[i];
		RenderVertexBinding bind;
		bind.fallback_proxy = pid;

		const auto &candidates = proxy_vert_tris[pid];
		float best_dist_sq = std::numeric_limits<float>::max();
		int32_t best_tri = -1;
		float best_u = 1.0f, best_v = 0.0f, best_w = 0.0f;
		Vec3 best_closest = proxy_rest_pos[pid];

		auto eval_tri = [&](int32_t pt) {
			const Vec3 &a = proxy_rest_pos[proxy_triangles[pt * 3 + 0]];
			const Vec3 &b = proxy_rest_pos[proxy_triangles[pt * 3 + 1]];
			const Vec3 &c = proxy_rest_pos[proxy_triangles[pt * 3 + 2]];
			float u, v, w;
			Vec3 cl;
			const float d2 = closest_point_on_triangle(render_rest_pos[i], a, b, c, u, v, w, cl);
			if (d2 < best_dist_sq) {
				best_dist_sq = d2;
				best_tri = pt;
				best_u = u;
				best_v = v;
				best_w = w;
				best_closest = cl;
			}
		};

		if (!candidates.empty()) {
			for (int32_t pt : candidates) {
				eval_tri(pt);
			}
		} else if (proxy_tri_count > 0) {
			for (int32_t pt = 0; pt < proxy_tri_count; ++pt) {
				eval_tri(pt);
			}
		}

		if (best_tri >= 0) {
			const Vec3 &a = proxy_rest_pos[proxy_triangles[best_tri * 3 + 0]];
			const Vec3 &b = proxy_rest_pos[proxy_triangles[best_tri * 3 + 1]];
			const Vec3 &c = proxy_rest_pos[proxy_triangles[best_tri * 3 + 2]];
			const Vec3 tri_n = cross(b - a, c - a).normalized();
			bind.proxy_tri = best_tri;
			bind.bary_u = best_u;
			bind.bary_v = best_v;
			bind.bary_w = best_w;
			bind.normal_offset = tri_n.length_sq() > 0.25f ? dot(render_rest_pos[i] - best_closest, tri_n) : 0.0f;
		}
		render_bindings[i] = bind;
	}

	apply_render_masks(p_render_states, p_render_max_dist, p_render_backstop_dist, p_render_stiffness, p_render_stitch_weights);
}

void XPBDMeshClothInstance::apply_render_masks(
		const std::vector<uint8_t> &p_render_states,
		const std::vector<float> &p_render_max_dist,
		const std::vector<float> &p_render_backstop_dist,
		const std::vector<float> &p_render_stiffness,
		const std::vector<float> &p_render_stitch_weights) {
	proxy_state.assign(proxy_vertex_count, VertexMaskState::MOVE);
	proxy_max_distance.assign(proxy_vertex_count, params.default_max_distance);
	proxy_backstop_distance.assign(proxy_vertex_count, params.default_backstop_distance);
	proxy_backstop_radius.assign(proxy_vertex_count, params.default_backstop_radius);
	proxy_stiffness_scale.assign(proxy_vertex_count, 1.0f);
	proxy_stitch_weight.assign(proxy_vertex_count, 1.0f);

	std::vector<int32_t> counts(proxy_vertex_count, 0);
	std::vector<float> sum_md(proxy_vertex_count, 0.0f);
	std::vector<float> sum_bs(proxy_vertex_count, 0.0f);
	std::vector<float> sum_st(proxy_vertex_count, 0.0f);
	std::vector<float> sum_sw(proxy_vertex_count, 0.0f);
	std::vector<bool> any_fixed(proxy_vertex_count, false);
	std::vector<bool> all_invalid(proxy_vertex_count, true);

	const bool has_states = static_cast<int32_t>(p_render_states.size()) == render_vertex_count;
	const bool has_md = static_cast<int32_t>(p_render_max_dist.size()) == render_vertex_count;
	const bool has_bs = static_cast<int32_t>(p_render_backstop_dist.size()) == render_vertex_count;
	const bool has_st = static_cast<int32_t>(p_render_stiffness.size()) == render_vertex_count;
	const bool has_sw = static_cast<int32_t>(p_render_stitch_weights.size()) == render_vertex_count;

	for (int32_t i = 0; i < render_vertex_count; ++i) {
		const int32_t p = render_to_proxy_cluster[i];
		counts[p]++;
		const uint8_t st = has_states ? p_render_states[i] : 1;
		if (st == 0) {
			any_fixed[p] = true;
			all_invalid[p] = false;
		} else if (st == 1) {
			all_invalid[p] = false;
		}
		sum_md[p] += has_md ? p_render_max_dist[i] : params.default_max_distance;
		sum_bs[p] += has_bs ? p_render_backstop_dist[i] : params.default_backstop_distance;
		sum_st[p] += has_st ? p_render_stiffness[i] : 1.0f;
		sum_sw[p] += has_sw ? p_render_stitch_weights[i] : 1.0f;
	}

	inv_mass.assign(proxy_vertex_count, 1.0f);
	for (int32_t p = 0; p < proxy_vertex_count; ++p) {
		if (any_fixed[p]) {
			proxy_state[p] = VertexMaskState::FIXED;
			inv_mass[p] = 0.0f;
		} else if (all_invalid[p] && has_states) {
			proxy_state[p] = VertexMaskState::INVALID;
			inv_mass[p] = 0.0f;
		} else {
			proxy_state[p] = VertexMaskState::MOVE;
			inv_mass[p] = 1.0f;
		}
		if (counts[p] > 0) {
			const float inv_c = 1.0f / static_cast<float>(counts[p]);
			proxy_max_distance[p] = sum_md[p] * inv_c;
			proxy_backstop_distance[p] = sum_bs[p] * inv_c;
			proxy_stiffness_scale[p] = clampf(sum_st[p] * inv_c, 0.05f, 1.0f);
			proxy_stitch_weight[p] = clampf(sum_sw[p] * inv_c, 0.0f, 1.0f);
		}
	}

	if (!edge_constraints.empty()) {
		_build_floating_islands();
		_build_constraints();
		_build_lra_constraints();
		_build_stitch_constraints();
	}
}

void XPBDMeshClothInstance::update_params(const MeshClothParams &p_params) {
	const bool rebuild_constraints =
			(std::fabs(params.stretch_stiffness - p_params.stretch_stiffness) > 1e-5f) ||
			(std::fabs(params.bend_stiffness - p_params.bend_stiffness) > 1e-5f) ||
			(std::fabs(params.lra_max_ratio - p_params.lra_max_ratio) > 1e-5f) ||
			(params.use_geodesic_lra != p_params.use_geodesic_lra) ||
			(params.auto_bind_floating_islands != p_params.auto_bind_floating_islands) ||
			(std::fabs(params.stitch_overlap_distance - p_params.stitch_overlap_distance) > 1e-5f) ||
			(std::fabs(params.stitch_allowed_distance - p_params.stitch_allowed_distance) > 1e-5f) ||
			(std::fabs(params.stitch_stiffness - p_params.stitch_stiffness) > 1e-5f);
	params = p_params;
	if (rebuild_constraints && proxy_vertex_count > 0) {
		// Restore base inv_mass from proxy_state before recomputing floating islands.
		for (int32_t p = 0; p < proxy_vertex_count; ++p) {
			inv_mass[p] = (proxy_state[p] == VertexMaskState::MOVE) ? 1.0f : 0.0f;
		}
		_build_floating_islands();
		_build_constraints();
		_build_lra_constraints();
		_build_stitch_constraints();
	}
}

void XPBDMeshClothInstance::_build_floating_islands() {
	proxy_is_floating_island.assign(proxy_vertex_count, 0);
	floating_island_bindings.clear();
	if (!params.auto_bind_floating_islands || proxy_vertex_count <= 0) {
		return;
	}

	// Only detect floating islands if the mesh actually has anchored FIXED vertices.
	int32_t total_fixed = 0;
	for (int32_t p = 0; p < proxy_vertex_count; ++p) {
		if (proxy_state[p] == VertexMaskState::FIXED) {
			total_fixed++;
		}
	}
	if (total_fixed == 0) {
		return;
	}

	const int32_t tri_count = static_cast<int32_t>(proxy_triangles.size() / 3);
	std::vector<std::vector<int32_t>> adj(proxy_vertex_count);
	for (int32_t t = 0; t < tri_count; ++t) {
		const int32_t a = proxy_triangles[t * 3 + 0];
		const int32_t b = proxy_triangles[t * 3 + 1];
		const int32_t c = proxy_triangles[t * 3 + 2];
		adj[a].push_back(b); adj[a].push_back(c);
		adj[b].push_back(a); adj[b].push_back(c);
		adj[c].push_back(a); adj[c].push_back(b);
	}

	std::vector<int32_t> comp_id(proxy_vertex_count, -1);
	std::vector<bool> comp_anchored;
	std::queue<int32_t> q;

	for (int32_t p = 0; p < proxy_vertex_count; ++p) {
		if (comp_id[p] >= 0) {
			continue;
		}
		const int32_t cid = static_cast<int32_t>(comp_anchored.size());
		bool has_fixed = false;
		comp_id[p] = cid;
		q.push(p);
		while (!q.empty()) {
			const int32_t u = q.front();
			q.pop();
			if (proxy_state[u] == VertexMaskState::FIXED) {
				has_fixed = true;
			}
			for (int32_t v : adj[u]) {
				if (comp_id[v] < 0) {
					comp_id[v] = cid;
					q.push(v);
				}
			}
		}
		comp_anchored.push_back(has_fixed);
	}

	std::vector<int32_t> anchored_tris;
	anchored_tris.reserve(tri_count);
	for (int32_t t = 0; t < tri_count; ++t) {
		const int32_t a = proxy_triangles[t * 3 + 0];
		if (comp_id[a] >= 0 && comp_anchored[comp_id[a]] && proxy_rest_frames[t].valid) {
			anchored_tris.push_back(t);
		}
	}
	if (anchored_tris.empty()) {
		return;
	}

	for (int32_t p = 0; p < proxy_vertex_count; ++p) {
		if (comp_id[p] < 0 || comp_anchored[comp_id[p]]) {
			continue;
		}
		if (proxy_state[p] != VertexMaskState::MOVE) {
			continue;
		}
		// Floating island vertex: bind to closest anchored triangle frame so it rides smoothly without falling away.
		float best_d2 = std::numeric_limits<float>::max();
		int32_t best_tri = -1;
		for (int32_t t : anchored_tris) {
			const Vec3 &a = proxy_rest_pos[proxy_triangles[t * 3 + 0]];
			const Vec3 &b = proxy_rest_pos[proxy_triangles[t * 3 + 1]];
			const Vec3 &c = proxy_rest_pos[proxy_triangles[t * 3 + 2]];
			float u, v, w;
			Vec3 cl;
			const float d2 = closest_point_on_triangle(proxy_rest_pos[p], a, b, c, u, v, w, cl);
			if (d2 < best_d2) {
				best_d2 = d2;
				best_tri = t;
			}
		}
		if (best_tri >= 0) {
			proxy_is_floating_island[p] = 1;
			inv_mass[p] = 0.0f;
			floating_island_bindings.push_back({ p, best_tri, proxy_rest_frames[best_tri].to_local(proxy_rest_pos[p]) });
		}
	}
}

void XPBDMeshClothInstance::_build_constraints() {
	edge_constraints.clear();
	bend_constraints.clear();

	struct EdgeAdj {
		int32_t p0 = -1;
		int32_t p1 = -1;
		int32_t opp0 = -1;
		int32_t opp1 = -1;
	};
	std::unordered_map<uint64_t, EdgeAdj> edge_map;
	const int32_t tri_count = static_cast<int32_t>(proxy_triangles.size() / 3);
	edge_map.reserve(static_cast<size_t>(tri_count) * 2);

	for (int32_t t = 0; t < tri_count; ++t) {
		const int32_t v[3] = {
			proxy_triangles[t * 3 + 0],
			proxy_triangles[t * 3 + 1],
			proxy_triangles[t * 3 + 2],
		};
		if (proxy_is_floating_island[v[0]] && proxy_is_floating_island[v[1]] && proxy_is_floating_island[v[2]]) {
			continue;
		}
		for (int32_t e = 0; e < 3; ++e) {
			const int32_t a = v[e];
			const int32_t b = v[(e + 1) % 3];
			const int32_t opp = v[(e + 2) % 3];
			const uint64_t key = make_edge_key(a, b);
			auto it = edge_map.find(key);
			if (it == edge_map.end()) {
				edge_map.emplace(key, EdgeAdj{ a, b, opp, -1 });
			} else if (it->second.opp1 < 0 && opp != it->second.opp0) {
				it->second.opp1 = opp;
			}
		}
	}

	edge_constraints.reserve(edge_map.size());
	bend_constraints.reserve(edge_map.size());

	for (const auto &kv : edge_map) {
		const EdgeAdj &ea = kv.second;
		const float rest_len = (proxy_rest_pos[ea.p1] - proxy_rest_pos[ea.p0]).length();
		if (rest_len > 1e-5f) {
			const float st_scale = 0.5f * (proxy_stiffness_scale[ea.p0] + proxy_stiffness_scale[ea.p1]);
			const float eff_stretch = clampf(params.stretch_stiffness * st_scale, 0.0f, 1.0f);
			edge_constraints.push_back({ ea.p0, ea.p1, rest_len, stiffness_to_compliance(eff_stretch), 0 });
		}

		// True dihedral bend constraint for every interior edge shared by two triangles.
		if (ea.opp0 >= 0 && ea.opp1 >= 0 && params.bend_stiffness > 0.001f) {
			const float rest_phi = compute_signed_dihedral_angle(
					proxy_rest_pos[ea.p0], proxy_rest_pos[ea.p1],
					proxy_rest_pos[ea.opp0], proxy_rest_pos[ea.opp1]);
			const float st_scale = 0.5f * (proxy_stiffness_scale[ea.p0] + proxy_stiffness_scale[ea.p1]);
			const float eff_bend = clampf(params.bend_stiffness * st_scale, 0.0f, 1.0f);
			bend_constraints.push_back({
				ea.p0, ea.p1, ea.opp0, ea.opp1,
				rest_phi,
				bend_stiffness_to_compliance(eff_bend)
			});
		}
	}
}

void XPBDMeshClothInstance::_build_lra_constraints() {
	lra_constraints.clear();
	geodesic_depth.assign(proxy_vertex_count, 1.0f);
	if (proxy_vertex_count <= 0) {
		return;
	}

	std::vector<std::vector<std::pair<int32_t, float>>> adj(proxy_vertex_count);
	for (const DistanceConstraint &ec : edge_constraints) {
		adj[ec.a].emplace_back(ec.b, ec.rest_length);
		adj[ec.b].emplace_back(ec.a, ec.rest_length);
	}

	std::vector<float> dist(proxy_vertex_count, std::numeric_limits<float>::max());
	std::vector<int32_t> nearest_fixed(proxy_vertex_count, -1);

	using QNode = std::pair<float, int32_t>;
	std::priority_queue<QNode, std::vector<QNode>, std::greater<QNode>> pq;

	for (int32_t i = 0; i < proxy_vertex_count; ++i) {
		if (proxy_state[i] == VertexMaskState::FIXED) {
			dist[i] = 0.0f;
			nearest_fixed[i] = i;
			pq.emplace(0.0f, i);
		}
	}

	if (pq.empty()) {
		return;
	}

	while (!pq.empty()) {
		const auto [d, u] = pq.top();
		pq.pop();
		if (d > dist[u]) {
			continue;
		}
		for (const auto &[v, w] : adj[u]) {
			const float nd = d + w;
			if (nd < dist[v]) {
				dist[v] = nd;
				nearest_fixed[v] = nearest_fixed[u];
				pq.emplace(nd, v);
			}
		}
	}

	float max_geo = 0.001f;
	for (int32_t i = 0; i < proxy_vertex_count; ++i) {
		if (nearest_fixed[i] >= 0 && dist[i] < std::numeric_limits<float>::max()) {
			max_geo = std::fmax(max_geo, dist[i]);
		}
	}

	for (int32_t i = 0; i < proxy_vertex_count; ++i) {
		const int32_t root = nearest_fixed[i];
		if (root < 0 || proxy_state[i] != VertexMaskState::MOVE || proxy_is_floating_island[i]) {
			geodesic_depth[i] = 0.0f;
			continue;
		}
		geodesic_depth[i] = clampf(dist[i] / max_geo, 0.0f, 1.0f);
		const float base_len = params.use_geodesic_lra
				? dist[i]
				: (proxy_rest_pos[i] - proxy_rest_pos[root]).length();
		if (base_len > 1e-4f) {
			lra_constraints.push_back({ root, i, base_len * params.lra_max_ratio });
		}
	}
}

void XPBDMeshClothInstance::_build_stitch_constraints() {
	stitch_constraints.clear();
	if (params.stitch_overlap_distance <= 1e-5f || params.stitch_stiffness <= 0.001f || proxy_vertex_count <= 1) {
		return;
	}

	std::unordered_set<uint64_t> existing_edges;
	existing_edges.reserve(edge_constraints.size() * 2);
	for (const DistanceConstraint &ec : edge_constraints) {
		existing_edges.insert(make_edge_key(ec.a, ec.b));
	}

	const float cell = params.stitch_overlap_distance;
	const float inv_cell = 1.0f / cell;
	const float max_d2 = cell * cell;

	std::unordered_map<CellKey, std::vector<int32_t>, CellKeyHash> grid;
	grid.reserve(static_cast<size_t>(proxy_vertex_count));
	for (int32_t i = 0; i < proxy_vertex_count; ++i) {
		if (inv_mass[i] <= 0.0f || proxy_is_floating_island[i] || proxy_stitch_weight[i] <= 0.01f) {
			continue;
		}
		const Vec3 &p = proxy_rest_pos[i];
		const CellKey k{
			static_cast<int32_t>(std::floor(p.x * inv_cell)),
			static_cast<int32_t>(std::floor(p.y * inv_cell)),
			static_cast<int32_t>(std::floor(p.z * inv_cell)),
		};
		grid[k].push_back(i);
	}

	std::unordered_set<uint64_t> seen_stitches;
	for (int32_t a = 0; a < proxy_vertex_count; ++a) {
		if (inv_mass[a] <= 0.0f || proxy_is_floating_island[a] || proxy_stitch_weight[a] <= 0.01f) {
			continue;
		}
		const Vec3 &pa = proxy_rest_pos[a];
		const int32_t cx = static_cast<int32_t>(std::floor(pa.x * inv_cell));
		const int32_t cy = static_cast<int32_t>(std::floor(pa.y * inv_cell));
		const int32_t cz = static_cast<int32_t>(std::floor(pa.z * inv_cell));

		int32_t best_b = -1;
		float best_d2 = max_d2;
		for (int32_t dx = -1; dx <= 1; ++dx) {
			for (int32_t dy = -1; dy <= 1; ++dy) {
				for (int32_t dz = -1; dz <= 1; ++dz) {
					auto it = grid.find(CellKey{ cx + dx, cy + dy, cz + dz });
					if (it == grid.end()) {
						continue;
					}
					for (int32_t b : it->second) {
						if (b == a) {
							continue;
						}
						const uint64_t ek = make_edge_key(a, b);
						if (existing_edges.find(ek) != existing_edges.end()) {
							continue;
						}
						const float d2 = (proxy_rest_pos[b] - pa).length_sq();
						if (d2 < best_d2) {
							best_d2 = d2;
							best_b = b;
						}
					}
				}
			}
		}

		if (best_b >= 0) {
			const uint64_t sk = make_edge_key(a, best_b);
			if (seen_stitches.insert(sk).second) {
				const float eff_s = clampf(params.stitch_stiffness * 0.5f * (proxy_stitch_weight[a] + proxy_stitch_weight[best_b]), 0.0f, 1.0f);
				stitch_constraints.push_back({
					a,
					best_b,
					std::fmax(0.0f, params.stitch_allowed_distance),
					stiffness_to_compliance(eff_s)
				});
			}
		}
	}
}

int32_t XPBDMeshClothInstance::attach_deformed_surface(
		const std::vector<Vec3> &p_pos,
		const std::vector<Vec3> &p_normal,
		const std::vector<int32_t> &p_indices,
		const std::vector<VertexSkinWeights> &p_skin,
		int32_t p_max_tris_per_vert,
		float p_influence_radius,
		bool p_allow_skin_fallback) {
	if (p_pos.empty() || proxy_triangles.empty()) {
		return -1;
	}

	const int32_t max_k = std::max<int32_t>(1, std::min<int32_t>(4, p_max_tris_per_vert));
	const int32_t vcount = static_cast<int32_t>(p_pos.size());
	const int32_t pt_count = static_cast<int32_t>(proxy_triangles.size() / 3);
	const float radius_sq = p_influence_radius > 0.0f ? (p_influence_radius * p_influence_radius) : -1.0f;

	DeformedSurfaceTarget target;
	target.target_id = next_deformed_target_id++;
	target.vertex_count = vcount;
	target.rest_pos = p_pos;
	target.rest_normal = p_normal;
	if (static_cast<int32_t>(target.rest_normal.size()) != vcount) {
		target.rest_normal.assign(vcount, Vec3(0.0f, 0.0f, 1.0f));
	}
	target.indices = p_indices;
	target.skin = p_skin;
	if (static_cast<int32_t>(target.skin.size()) != vcount) {
		target.skin.assign(vcount, VertexSkinWeights());
	}
	target.out_pos = target.rest_pos;
	target.out_normal = target.rest_normal;
	target.bindings.resize(vcount);
	target.allow_skin_fallback = p_allow_skin_fallback;

	// Precompute proxy triangle bounding radii for quick pruning.
	std::vector<Vec3> tri_center(pt_count);
	std::vector<float> tri_rad(pt_count, 0.0f);
	for (int32_t t = 0; t < pt_count; ++t) {
		const Vec3 &a = proxy_rest_pos[proxy_triangles[t * 3 + 0]];
		const Vec3 &b = proxy_rest_pos[proxy_triangles[t * 3 + 1]];
		const Vec3 &c = proxy_rest_pos[proxy_triangles[t * 3 + 2]];
		const Vec3 cen = (a + b + c) * (1.0f / 3.0f);
		tri_center[t] = cen;
		tri_rad[t] = std::sqrt(std::fmax((a - cen).length_sq(), std::fmax((b - cen).length_sq(), (c - cen).length_sq())));
	}

	for (int32_t i = 0; i < vcount; ++i) {
		const Vec3 &vp = target.rest_pos[i];
		const Vec3 &vn = target.rest_normal[i];

		int32_t top_tri[4] = { -1, -1, -1, -1 };
		float top_d2[4] = {
			std::numeric_limits<float>::max(),
			std::numeric_limits<float>::max(),
			std::numeric_limits<float>::max(),
			std::numeric_limits<float>::max(),
		};
		int32_t found = 0;

		int32_t nearest_any_tri = -1;
		float nearest_any_d2 = std::numeric_limits<float>::max();

		for (int32_t t = 0; t < pt_count; ++t) {
			if (!proxy_rest_frames[t].valid) {
				continue;
			}
			// Quick bounding-sphere rejection against worst current slot.
			const float max_need = (found == max_k) ? std::sqrt(top_d2[max_k - 1]) : (radius_sq > 0.0f ? p_influence_radius : 1e9f);
			if (found == max_k) {
				const float cen_d = (vp - tri_center[t]).length();
				if (cen_d - tri_rad[t] > max_need) {
					continue;
				}
			}

			const Vec3 &a = proxy_rest_pos[proxy_triangles[t * 3 + 0]];
			const Vec3 &b = proxy_rest_pos[proxy_triangles[t * 3 + 1]];
			const Vec3 &c = proxy_rest_pos[proxy_triangles[t * 3 + 2]];
			float u, v, w;
			Vec3 cl;
			const float d2 = closest_point_on_triangle(vp, a, b, c, u, v, w, cl);

			if (d2 < nearest_any_d2) {
				nearest_any_d2 = d2;
				nearest_any_tri = t;
			}
			if (radius_sq > 0.0f && d2 > radius_sq) {
				continue;
			}

			// Insert into sorted top-k array.
			int32_t insert_at = -1;
			for (int32_t k = 0; k < max_k; ++k) {
				if (d2 < top_d2[k]) {
					insert_at = k;
					break;
				}
			}
			if (insert_at >= 0) {
				const int32_t limit = std::min<int32_t>(found, max_k - 1);
				for (int32_t k = limit; k > insert_at; --k) {
					top_tri[k] = top_tri[k - 1];
					top_d2[k] = top_d2[k - 1];
				}
				top_tri[insert_at] = t;
				top_d2[insert_at] = d2;
				if (found < max_k) {
					found++;
				}
			}
		}

		// If nothing fell within influence_radius and skin fallback is disabled, bind to single nearest triangle.
		if (found == 0 && !p_allow_skin_fallback && nearest_any_tri >= 0) {
			top_tri[0] = nearest_any_tri;
			top_d2[0] = nearest_any_d2;
			found = 1;
		}

		MultiTriVertexBinding bind;
		bind.count = found;
		float wsum = 0.0f;
		for (int32_t k = 0; k < found; ++k) {
			const int32_t pt = top_tri[k];
			bind.tri[k] = pt;
			const float d = std::sqrt(std::fmax(0.0f, top_d2[k]));
			const float w = 1.0f / ((d + 0.002f) * (d + 0.002f));
			bind.weight[k] = w;
			bind.local_pos[k] = proxy_rest_frames[pt].to_local(vp);
			bind.local_normal[k] = proxy_rest_frames[pt].dir_to_local(vn);
			wsum += w;
		}
		if (wsum > 1e-8f) {
			const float inv_w = 1.0f / wsum;
			for (int32_t k = 0; k < found; ++k) {
				bind.weight[k] *= inv_w;
			}
		}
		target.bindings[i] = bind;
	}

	const int32_t tid = target.target_id;
	deformed_targets.push_back(std::move(target));
	if (initialized) {
		reconstruct_render_mesh();
	}
	return tid;
}

void XPBDMeshClothInstance::clear_deformed_surfaces() {
	deformed_targets.clear();
}

bool XPBDMeshClothInstance::set_deformed_surface_explode(int32_t p_target_id, float p_explode_offset) {
	for (DeformedSurfaceTarget &t : deformed_targets) {
		if (t.target_id == p_target_id) {
			t.explode_offset = p_explode_offset;
			return true;
		}
	}
	return false;
}

const DeformedSurfaceTarget *XPBDMeshClothInstance::find_deformed_surface(int32_t p_target_id) const {
	for (const DeformedSurfaceTarget &t : deformed_targets) {
		if (t.target_id == p_target_id) {
			return &t;
		}
	}
	return nullptr;
}

void XPBDMeshClothInstance::evaluate_skinned_anim_pose() {
	const Xform sim_from_skel = has_anchor ? (anchor_world.inverse() * root_world) : root_world;
	const int32_t bcount = static_cast<int32_t>(bone_skin_xforms.size());

	for (int32_t i = 0; i < proxy_vertex_count; ++i) {
		Vec3 skel_p = proxy_rest_pos[i];
		Vec3 skel_n = proxy_rest_normal[i];

		const VertexSkinWeights &sw = proxy_skin[i];
		if (sw.has_skin && bcount > 0) {
			Vec3 sp;
			Vec3 sn;
			float wsum = 0.0f;
			for (int k = 0; k < 4; ++k) {
				const float w = sw.weight[k];
				const int32_t b = sw.bone[k];
				if (w > 1e-5f && b >= 0 && b < bcount) {
					sp += bone_skin_xforms[b].xform(proxy_rest_pos[i]) * w;
					sn += bone_skin_xforms[b].rot.rotate(proxy_rest_normal[i]) * w;
					wsum += w;
				}
			}
			if (wsum > 1e-5f) {
				skel_p = sp / wsum;
				skel_n = sn.normalized();
			}
		}

		anim_pos[i] = sim_from_skel.xform(skel_p);
		Vec3 n_sim = sim_from_skel.rot.rotate(skel_n).normalized();
		anim_normal[i] = n_sim.length_sq() > 0.25f ? n_sim : Vec3(0.0f, 0.0f, 1.0f);
	}
}

void XPBDMeshClothInstance::reset() {
	const Xform cur_sim_root = has_anchor ? (anchor_world.inverse() * root_world) : root_world;
	const Xform cur_motion_root = has_anchor ? (anchor_world.inverse() * motion_root_world) : motion_root_world;
	prev_sim_root = cur_sim_root;
	prev_motion_root = cur_motion_root;
	pos = anim_pos;
	prev_pos = anim_pos;
	prev_anim_pos = anim_pos;
	for (ColliderDesc &c : colliders) {
		c.has_prev = false;
		c.linear_vel = Vec3();
		c.angular_vel = Vec3();
	}
	teleported_last_step = false;
	initialized = true;
	reconstruct_render_mesh();
}

MeshClothSnapshot XPBDMeshClothInstance::capture_snapshot() const {
	MeshClothSnapshot snap;
	snap.pos = pos;
	snap.prev_pos = prev_pos;
	snap.prev_anim_pos = prev_anim_pos;
	snap.prev_sim_root = prev_sim_root;
	snap.prev_motion_root = prev_motion_root;
	snap.sim_time = sim_time;
	snap.initialized = initialized;
	return snap;
}

bool XPBDMeshClothInstance::restore_snapshot(const MeshClothSnapshot &p_snap) {
	if (static_cast<int32_t>(p_snap.pos.size()) != proxy_vertex_count ||
			static_cast<int32_t>(p_snap.prev_pos.size()) != proxy_vertex_count ||
			static_cast<int32_t>(p_snap.prev_anim_pos.size()) != proxy_vertex_count) {
		return false;
	}
	pos = p_snap.pos;
	prev_pos = p_snap.prev_pos;
	prev_anim_pos = p_snap.prev_anim_pos;
	prev_sim_root = p_snap.prev_sim_root;
	prev_motion_root = p_snap.prev_motion_root;
	sim_time = p_snap.sim_time;
	initialized = p_snap.initialized;
	teleported_last_step = false;
	reconstruct_render_mesh();
	return true;
}

void XPBDMeshClothInstance::_apply_inertia_and_teleport(
		float p_dt,
		const Xform &p_cur_sim_root,
		const Xform &p_cur_motion_root,
		Vec3 &r_root_vel_sim) {
	teleported_last_step = false;
	const Vec3 delta_pos = p_cur_motion_root.origin - prev_motion_root.origin;
	const Quat delta_rot = (p_cur_motion_root.rot * prev_motion_root.rot.inverse()).normalized();
	const float move_dist = delta_pos.length();
	const float rot_angle = delta_rot.angle();

	r_root_vel_sim = (p_dt > 1e-6f) ? (delta_pos / p_dt) : Vec3();

	const float tp_angle_rad = params.teleport_angle_deg * kDegToRad;
	if ((params.teleport_distance > 0.0f && move_dist >= params.teleport_distance) ||
			(tp_angle_rad > 0.0f && rot_angle >= tp_angle_rad)) {
		teleported_last_step = true;
		r_root_vel_sim = Vec3();
		if (params.teleport_mode == TeleportMode::RESET) {
			pos = anim_pos;
			prev_pos = anim_pos;
			prev_anim_pos = anim_pos;
		} else {
			const Xform transport = p_cur_motion_root * prev_motion_root.inverse();
			for (int32_t i = 0; i < proxy_vertex_count; ++i) {
				pos[i] = transport.xform(pos[i]);
				prev_pos[i] = transport.xform(prev_pos[i]);
			}
			prev_anim_pos = anim_pos;
		}
		prev_sim_root = p_cur_sim_root;
		prev_motion_root = p_cur_motion_root;
		return;
	}

	float absorb_move_ratio = 0.0f;
	float absorb_rot_ratio = 0.0f;

	if (params.use_transfer_motion_ramp) {
		const float speed = (p_dt > 1e-6f) ? (move_dist / p_dt) : 0.0f;
		const float ang_speed_deg = (p_dt > 1e-6f) ? (rot_angle * kRadToDeg / p_dt) : 0.0f;
		const float trans_ramp = mapped_range_clamped(speed, params.min_trans_speed, params.max_trans_speed, params.min_trans_blend, params.max_trans_blend);
		const float rot_ramp = mapped_range_clamped(ang_speed_deg, params.min_rot_speed_deg, params.max_rot_speed_deg_ramp, params.min_rot_blend, params.max_rot_blend);
		const float base_absorb = 1.0f - clampf(params.world_inertia, 0.0f, 1.0f);
		absorb_move_ratio = clampf(std::fmax(base_absorb, trans_ramp), 0.0f, 1.0f);
		absorb_rot_ratio = clampf(std::fmax(base_absorb, rot_ramp), 0.0f, 1.0f);
	} else {
		float keep_move_ratio = clampf(params.world_inertia, 0.0f, 1.0f);
		if (params.max_move_speed > 0.0f && p_dt > 1e-6f && move_dist > 1e-6f) {
			const float max_dist = params.max_move_speed * p_dt;
			if (move_dist * keep_move_ratio > max_dist) {
				keep_move_ratio = max_dist / move_dist;
			}
		}
		absorb_move_ratio = 1.0f - keep_move_ratio;

		float keep_rot_ratio = clampf(params.world_inertia, 0.0f, 1.0f);
		const float max_rot_rad = params.max_rot_speed_deg * kDegToRad * p_dt;
		if (max_rot_rad > 0.0f && rot_angle > 1e-6f && rot_angle * keep_rot_ratio > max_rot_rad) {
			keep_rot_ratio = max_rot_rad / rot_angle;
		}
		absorb_rot_ratio = 1.0f - keep_rot_ratio;
	}

	if (absorb_move_ratio > 1e-5f || absorb_rot_ratio > 1e-5f) {
		const Vec3 shift = delta_pos * absorb_move_ratio;
		Quat rot_shift;
		if (absorb_rot_ratio > 1e-5f && rot_angle > 1e-5f) {
			const Vec3 axis_v(delta_rot.x, delta_rot.y, delta_rot.z);
			const float sin_half = axis_v.length();
			if (sin_half > 1e-6f) {
				const float sign = delta_rot.w >= 0.0f ? 1.0f : -1.0f;
				rot_shift = Quat::from_axis_angle(axis_v / sin_half, sign * rot_angle * absorb_rot_ratio);
			}
		}
		const Vec3 pivot = prev_motion_root.origin;
		for (int32_t i = 0; i < proxy_vertex_count; ++i) {
			if (inv_mass[i] <= 0.0f) {
				continue;
			}
			pos[i] = pivot + rot_shift.rotate(pos[i] - pivot) + shift;
			prev_pos[i] = pivot + rot_shift.rotate(prev_pos[i] - pivot) + shift;
		}
		r_root_vel_sim *= (1.0f - absorb_move_ratio);
	}

	prev_sim_root = p_cur_sim_root;
	prev_motion_root = p_cur_motion_root;
}

void XPBDMeshClothInstance::_solve_edge_constraint(const DistanceConstraint &p_c, float p_inv_dt2) {
	const float w0 = inv_mass[p_c.a];
	const float w1 = inv_mass[p_c.b];
	const float w_sum = w0 + w1;
	if (w_sum <= 0.0f) {
		return;
	}
	const Vec3 diff = pos[p_c.b] - pos[p_c.a];
	const float dist = diff.length();
	if (dist < 1e-7f) {
		return;
	}
	const float C = dist - p_c.rest_length;
	const float lambda = -C / (w_sum + p_c.compliance * p_inv_dt2);
	const Vec3 corr = (diff / dist) * lambda;
	if (w0 > 0.0f) { pos[p_c.a] -= corr * w0; }
	if (w1 > 0.0f) { pos[p_c.b] += corr * w1; }
}

void XPBDMeshClothInstance::_solve_stitch_constraint(const StitchConstraint &p_s, float p_inv_dt2) {
	const float w0 = inv_mass[p_s.a];
	const float w1 = inv_mass[p_s.b];
	const float w_sum = w0 + w1;
	if (w_sum <= 0.0f) {
		return;
	}
	const Vec3 diff = pos[p_s.b] - pos[p_s.a];
	const float dist = diff.length();
	if (dist <= p_s.allowed_distance || dist < 1e-7f) {
		return;
	}
	const float C = dist - p_s.allowed_distance;
	const float lambda = -C / (w_sum + p_s.compliance * p_inv_dt2);
	const Vec3 corr = (diff / dist) * lambda;
	if (w0 > 0.0f) { pos[p_s.a] -= corr * w0; }
	if (w1 > 0.0f) { pos[p_s.b] += corr * w1; }
}

void XPBDMeshClothInstance::_solve_dihedral_bend(const DihedralBendConstraint &p_b, float p_inv_dt2) {
	const float w0 = inv_mass[p_b.p0];
	const float w1 = inv_mass[p_b.p1];
	const float w2 = inv_mass[p_b.p2];
	const float w3 = inv_mass[p_b.p3];
	if (w0 + w1 + w2 + w3 <= 0.0f) {
		return;
	}

	const Vec3 &x0 = pos[p_b.p0];
	const Vec3 &x1 = pos[p_b.p1];
	const Vec3 &x2 = pos[p_b.p2];
	const Vec3 &x3 = pos[p_b.p3];

	const Vec3 e = x1 - x0;
	const float elen = e.length();
	if (elen < 1e-6f) {
		return;
	}
	const Vec3 e_hat = e / elen;

	const Vec3 N1 = cross(e, x2 - x0);
	const Vec3 N2 = cross(x3 - x0, e);
	const float A1 = N1.length();
	const float A2 = N2.length();
	if (A1 < 1e-7f || A2 < 1e-7f) {
		return;
	}
	const Vec3 n1 = N1 / A1;
	const Vec3 n2 = N2 / A2;

	const float cos_phi = clampf(dot(n1, n2), -1.0f, 1.0f);
	const float sin_phi = dot(cross(n2, n1), e_hat);
	const float phi = std::atan2(sin_phi, cos_phi);
	const float C = wrap_angle_pi(phi - p_b.rest_angle);
	if (std::fabs(C) < 1e-5f) {
		return;
	}

	const Vec3 q2 = n1 * (elen / A1);
	const Vec3 q3 = n2 * (elen / A2);
	const Vec3 q0 = n1 * (dot(x2 - x1, e_hat) / A1) + n2 * (dot(x3 - x1, e_hat) / A2);
	const Vec3 q1 = n1 * (dot(x0 - x2, e_hat) / A1) + n2 * (dot(x0 - x3, e_hat) / A2);

	const float denom = w0 * q0.length_sq() + w1 * q1.length_sq() + w2 * q2.length_sq() + w3 * q3.length_sq() + p_b.compliance * p_inv_dt2;
	if (denom < 1e-9f) {
		return;
	}
	const float lambda = -C / denom;
	if (w0 > 0.0f) { pos[p_b.p0] += q0 * (lambda * w0); }
	if (w1 > 0.0f) { pos[p_b.p1] += q1 * (lambda * w1); }
	if (w2 > 0.0f) { pos[p_b.p2] += q2 * (lambda * w2); }
	if (w3 > 0.0f) { pos[p_b.p3] += q3 * (lambda * w3); }
}

void XPBDMeshClothInstance::_solve_colliders_vertex(int32_t p_idx, float p_sub_dt, bool p_apply_friction) {
	if (inv_mass[p_idx] <= 0.0f) {
		return;
	}
	Vec3 push;
	Vec3 contact_pt;
	Vec3 contact_normal;
	Vec3 col_center;
	for (const ColliderDesc &c : colliders) {
		if (signed_penetration_mesh_ex(pos[p_idx], params.particle_radius, c, push, contact_pt, contact_normal, col_center) > 0.0f) {
			pos[p_idx] += push;
			if (p_apply_friction) {
				const float mu = clampf(c.friction >= 0.0f ? c.friction : params.contact_friction, 0.0f, 1.0f);
				if (mu > 1e-4f) {
					const Vec3 col_vel = c.linear_vel + cross(c.angular_vel, contact_pt - col_center);
					const Vec3 col_disp = col_vel * p_sub_dt;
					const Vec3 rel_disp = (pos[p_idx] - prev_pos[p_idx]) - col_disp;
					const Vec3 tan_slip = rel_disp - contact_normal * dot(rel_disp, contact_normal);
					pos[p_idx] -= tan_slip * mu;
				}
			}
		}
	}
}

void XPBDMeshClothInstance::_solve_colliders_edge(int32_t p_a, int32_t p_b) {
	const float wa = inv_mass[p_a];
	const float wb = inv_mass[p_b];
	if (wa <= 0.0f && wb <= 0.0f) {
		return;
	}
	const float pr = params.particle_radius;
	const Vec3 &pa = pos[p_a];
	const Vec3 &pb = pos[p_b];
	const Vec3 edge_mid = (pa + pb) * 0.5f;
	const float edge_half = (pb - pa).length() * 0.5f;

	for (const ColliderDesc &c : colliders) {
		if (c.inside || c.type == ColliderType::PLANE) {
			continue;
		}
		float s = 0.5f;
		Vec3 closest_col;
		float col_r = c.r0;
		if (c.type == ColliderType::SPHERE) {
			const float reach = edge_half + c.r0 + pr;
			if ((edge_mid - c.p0).length_sq() > reach * reach) {
				continue;
			}
			const Vec3 ab = pb - pa;
			const float ab_sq = ab.length_sq();
			s = ab_sq > 1e-8f ? clampf(dot(c.p0 - pa, ab) / ab_sq, 0.0f, 1.0f) : 0.5f;
			closest_col = c.p0;
		} else {
			const Vec3 cap_mid = (c.p0 + c.p1) * 0.5f;
			const float cap_half = (c.p1 - c.p0).length() * 0.5f;
			const float reach = edge_half + cap_half + std::fmax(c.r0, c.r1) + pr;
			if ((edge_mid - cap_mid).length_sq() > reach * reach) {
				continue;
			}
			float t = 0.0f;
			closest_points_segments_mesh(pa, pb, c.p0, c.p1, s, t);
			closest_col = c.p0 + (c.p1 - c.p0) * t;
			col_r = c.r0 + (c.r1 - c.r0) * t;
		}

		const Vec3 edge_pt = pa * (1.0f - s) + pb * s;
		const Vec3 diff = edge_pt - closest_col;
		const float dist_sq = diff.length_sq();
		const float min_d = col_r + pr;
		if (dist_sq < min_d * min_d) {
			const float dist = std::sqrt(dist_sq);
			const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
			const float pen = min_d - dist;
			const float w0 = (1.0f - s) * (1.0f - s) * wa;
			const float w1 = s * s * wb;
			const float denom = w0 + w1;
			if (denom > 1e-7f) {
				const Vec3 corr = n * (pen / denom);
				if (wa > 0.0f) { pos[p_a] += corr * ((1.0f - s) * wa); }
				if (wb > 0.0f) { pos[p_b] += corr * (s * wb); }
			}
		}
	}
}

void XPBDMeshClothInstance::_solve_backstop_and_max_distance(int32_t p_idx) {
	if (inv_mass[p_idx] <= 0.0f) {
		return;
	}
	const Vec3 &ap = anim_pos[p_idx];
	const float md = proxy_max_distance[p_idx];
	if (md > 0.0f) {
		const Vec3 off = pos[p_idx] - ap;
		const float d = off.length();
		if (d > md && d > 1e-6f) {
			pos[p_idx] = ap + off * (md / d);
		}
	}

	const Vec3 &n = anim_normal[p_idx];
	if (n.length_sq() > 0.5f) {
		if (params.enable_backstop) {
			const float bs_r = std::fmax(0.01f, proxy_backstop_radius[p_idx]);
			const float bs_d = std::fmax(0.0f, proxy_backstop_distance[p_idx]);
			const Vec3 center = ap - n * (bs_d + bs_r);
			const Vec3 diff = pos[p_idx] - center;
			const float d = diff.length();
			if (d < bs_r) {
				const Vec3 push_dir = d > 1e-6f ? (diff / d) : n;
				pos[p_idx] = center + push_dir * bs_r;
			}
		}

		// Bidirectional normal distance limits (EzCloth ClothDistanceSpring Min/MaxNormalDistance).
		if (params.min_normal_distance >= 0.0f || params.max_normal_distance >= 0.0f) {
			const float n_proj = dot(pos[p_idx] - ap, n);
			if (params.min_normal_distance >= 0.0f && n_proj < -params.min_normal_distance) {
				pos[p_idx] += n * (-params.min_normal_distance - n_proj);
			}
			if (params.max_normal_distance >= 0.0f && n_proj > params.max_normal_distance) {
				pos[p_idx] -= n * (n_proj - params.max_normal_distance);
			}
		}
	}
}

void XPBDMeshClothInstance::_update_floating_island_positions() {
	if (floating_island_bindings.empty()) {
		return;
	}
	for (const FloatingIslandBinding &fb : floating_island_bindings) {
		const int32_t t = fb.host_tri;
		const TriFrame cur = _compute_tri_frame(
				pos[proxy_triangles[t * 3 + 0]],
				pos[proxy_triangles[t * 3 + 1]],
				pos[proxy_triangles[t * 3 + 2]]);
		if (cur.valid) {
			prev_pos[fb.proxy_idx] = pos[fb.proxy_idx];
			pos[fb.proxy_idx] = cur.to_world(fb.local_pos);
		}
	}
}

void XPBDMeshClothInstance::_reconstruct_deformed_targets(
		const std::vector<Vec3> &p_proxy_local,
		const std::vector<TriFrame> &p_cur_frames) {
	if (deformed_targets.empty()) {
		return;
	}
	const int32_t bcount = static_cast<int32_t>(bone_skin_xforms.size());
	const int32_t pt_count = static_cast<int32_t>(p_cur_frames.size());

	for (DeformedSurfaceTarget &target : deformed_targets) {
		target.aabb_min = Vec3(std::numeric_limits<float>::max(), std::numeric_limits<float>::max(), std::numeric_limits<float>::max());
		target.aabb_max = Vec3(-std::numeric_limits<float>::max(), -std::numeric_limits<float>::max(), -std::numeric_limits<float>::max());

		for (int32_t i = 0; i < target.vertex_count; ++i) {
			const MultiTriVertexBinding &b = target.bindings[i];
			Vec3 out_p;
			Vec3 out_n;
			if (b.count > 0) {
				float wsum = 0.0f;
				for (int32_t k = 0; k < b.count; ++k) {
					const int32_t pt = b.tri[k];
					if (pt >= 0 && pt < pt_count && p_cur_frames[pt].valid) {
						out_p += p_cur_frames[pt].to_world(b.local_pos[k]) * b.weight[k];
						out_n += p_cur_frames[pt].dir_to_world(b.local_normal[k]) * b.weight[k];
						wsum += b.weight[k];
					}
				}
				if (wsum > 1e-6f) {
					out_p /= wsum;
					out_n = out_n.normalized();
				} else {
					out_p = target.rest_pos[i];
					out_n = target.rest_normal[i];
				}
			} else if (target.allow_skin_fallback && target.skin[i].has_skin && bcount > 0) {
				const VertexSkinWeights &sw = target.skin[i];
				float wsum = 0.0f;
				for (int k = 0; k < 4; ++k) {
					if (sw.weight[k] > 1e-5f && sw.bone[k] >= 0 && sw.bone[k] < bcount) {
						out_p += bone_skin_xforms[sw.bone[k]].xform(target.rest_pos[i]) * sw.weight[k];
						out_n += bone_skin_xforms[sw.bone[k]].rot.rotate(target.rest_normal[i]) * sw.weight[k];
						wsum += sw.weight[k];
					}
				}
				if (wsum > 1e-5f) {
					out_p /= wsum;
					out_n = out_n.normalized();
				} else {
					out_p = target.rest_pos[i];
					out_n = target.rest_normal[i];
				}
			} else {
				out_p = target.rest_pos[i];
				out_n = target.rest_normal[i];
			}

			if (out_n.length_sq() < 0.25f) {
				out_n = Vec3(0.0f, 1.0f, 0.0f);
			}
			if (std::fabs(target.explode_offset) > 1e-5f) {
				out_p += out_n * target.explode_offset;
			}

			target.out_pos[i] = out_p;
			target.out_normal[i] = out_n;
			target.aabb_min.x = std::fmin(target.aabb_min.x, out_p.x);
			target.aabb_min.y = std::fmin(target.aabb_min.y, out_p.y);
			target.aabb_min.z = std::fmin(target.aabb_min.z, out_p.z);
			target.aabb_max.x = std::fmax(target.aabb_max.x, out_p.x);
			target.aabb_max.y = std::fmax(target.aabb_max.y, out_p.y);
			target.aabb_max.z = std::fmax(target.aabb_max.z, out_p.z);
		}
	}
	(void)p_proxy_local;
}

void XPBDMeshClothInstance::reconstruct_render_mesh() {
	if (render_vertex_count <= 0 || proxy_vertex_count <= 0) {
		return;
	}

	const Xform sim_from_skel = has_anchor ? (anchor_world.inverse() * root_world) : root_world;
	const Xform skel_from_sim = sim_from_skel.inverse();

	// Transform proxy vertices into skeleton/mesh local space once.
	std::vector<Vec3> proxy_local(proxy_vertex_count);
	for (int32_t p = 0; p < proxy_vertex_count; ++p) {
		proxy_local[p] = skel_from_sim.xform(pos[p]);
	}

	const int32_t pt_count = static_cast<int32_t>(proxy_triangles.size() / 3);
	std::vector<Vec3> proxy_tri_normals(pt_count, Vec3(0.0f, 0.0f, 1.0f));
	std::vector<TriFrame> cur_frames;
	const bool need_frames = !deformed_targets.empty();
	if (need_frames) {
		cur_frames.resize(pt_count);
	}
	for (int32_t t = 0; t < pt_count; ++t) {
		const Vec3 &a = proxy_local[proxy_triangles[t * 3 + 0]];
		const Vec3 &b = proxy_local[proxy_triangles[t * 3 + 1]];
		const Vec3 &c = proxy_local[proxy_triangles[t * 3 + 2]];
		const Vec3 n = cross(b - a, c - a).normalized();
		if (n.length_sq() > 0.25f) {
			proxy_tri_normals[t] = n;
		}
		if (need_frames) {
			cur_frames[t] = _compute_tri_frame(a, b, c);
		}
	}

	render_aabb_min = Vec3(std::numeric_limits<float>::max(), std::numeric_limits<float>::max(), std::numeric_limits<float>::max());
	render_aabb_max = Vec3(-std::numeric_limits<float>::max(), -std::numeric_limits<float>::max(), -std::numeric_limits<float>::max());

	for (int32_t i = 0; i < render_vertex_count; ++i) {
		const RenderVertexBinding &b = render_bindings[i];
		Vec3 out_p;
		if (b.proxy_tri >= 0 && b.proxy_tri < pt_count) {
			const int32_t p0 = proxy_triangles[b.proxy_tri * 3 + 0];
			const int32_t p1 = proxy_triangles[b.proxy_tri * 3 + 1];
			const int32_t p2 = proxy_triangles[b.proxy_tri * 3 + 2];
			out_p = proxy_local[p0] * b.bary_u + proxy_local[p1] * b.bary_v + proxy_local[p2] * b.bary_w +
					proxy_tri_normals[b.proxy_tri] * b.normal_offset;
		} else {
			out_p = proxy_local[b.fallback_proxy];
		}
		render_out_pos[i] = out_p;
		render_out_normal[i] = Vec3();

		render_aabb_min.x = std::fmin(render_aabb_min.x, out_p.x);
		render_aabb_min.y = std::fmin(render_aabb_min.y, out_p.y);
		render_aabb_min.z = std::fmin(render_aabb_min.z, out_p.z);
		render_aabb_max.x = std::fmax(render_aabb_max.x, out_p.x);
		render_aabb_max.y = std::fmax(render_aabb_max.y, out_p.y);
		render_aabb_max.z = std::fmax(render_aabb_max.z, out_p.z);
	}

	const size_t rtri_count = render_indices.size() / 3;
	for (size_t t = 0; t < rtri_count; ++t) {
		const int32_t i0 = render_indices[t * 3 + 0];
		const int32_t i1 = render_indices[t * 3 + 1];
		const int32_t i2 = render_indices[t * 3 + 2];
		const Vec3 fn = cross(render_out_pos[i1] - render_out_pos[i0], render_out_pos[i2] - render_out_pos[i0]);
		render_out_normal[i0] += fn;
		render_out_normal[i1] += fn;
		render_out_normal[i2] += fn;
	}
	for (int32_t i = 0; i < render_vertex_count; ++i) {
		const Vec3 n = render_out_normal[i].normalized();
		render_out_normal[i] = n.length_sq() > 0.25f ? n : Vec3(0.0f, 1.0f, 0.0f);
	}

	if (need_frames) {
		_reconstruct_deformed_targets(proxy_local, cur_frames);
	}
}

void XPBDMeshClothInstance::step(float p_dt, const WindParams &p_wind) {
	if (proxy_vertex_count <= 0) {
		return;
	}

	evaluate_skinned_anim_pose();
	const Xform cur_sim_root = has_anchor ? (anchor_world.inverse() * root_world) : root_world;
	const Xform cur_motion_root = has_anchor ? (anchor_world.inverse() * motion_root_world) : motion_root_world;

	if (!initialized) {
		reset();
		return;
	}

	if (state == ClothSimState::SKIN_ONLY || culled || p_dt <= 1e-6f) {
		pos = anim_pos;
		prev_pos = anim_pos;
		prev_anim_pos = anim_pos;
		prev_sim_root = cur_sim_root;
		prev_motion_root = cur_motion_root;
		teleported_last_step = false;
		if (!culled) {
			reconstruct_render_mesh();
		}
		return;
	}

	// Variable timestep fixup (EzCloth FixupVariableTimeStep) to prevent frame-drop explosions.
	float eff_dt = p_dt;
	if (params.max_fixup_dt > 1e-4f && p_dt > params.max_fixup_dt) {
		const float fixup_ratio = params.max_fixup_dt / p_dt;
		for (int32_t i = 0; i < proxy_vertex_count; ++i) {
			if (inv_mass[i] > 0.0f) {
				const Vec3 diff = pos[i] - prev_pos[i];
				prev_pos[i] = pos[i] - diff * fixup_ratio;
			}
		}
		eff_dt = params.max_fixup_dt;
	}

	Vec3 root_vel_sim;
	_apply_inertia_and_teleport(eff_dt, cur_sim_root, cur_motion_root, root_vel_sim);
	if (teleported_last_step && params.teleport_mode == TeleportMode::RESET) {
		_update_floating_island_positions();
		reconstruct_render_mesh();
		return;
	}

	const int32_t substeps = std::max<int32_t>(1, params.substeps);
	const int32_t iterations = std::max<int32_t>(1, params.iterations);
	const float sub_dt = eff_dt / static_cast<float>(substeps);
	const float sub_dt2 = sub_dt * sub_dt;
	const float inv_sub_dt2 = 1.0f / std::fmax(1e-10f, sub_dt2);
	const float damp_factor = std::exp(-std::fmax(0.0f, params.damping) * sub_dt);

	const Quat inv_anchor_rot = has_anchor ? anchor_world.rot.inverse() : Quat();
	const Vec3 grav_acc = inv_anchor_rot.rotate(params.gravity_dir.normalized()) * params.gravity;
	const Vec3 wind_dir_sim = inv_anchor_rot.rotate(p_wind.direction.normalized());
	const Vec3 moving_wind_acc = (-root_vel_sim) * p_wind.moving_wind_factor;

	for (int32_t step_i = 0; step_i < substeps; ++step_i) {
		sim_time += static_cast<double>(sub_dt);
		const float alpha_sub = static_cast<float>(step_i + 1) / static_cast<float>(substeps);

		// 1. Predict dynamic vertices & interpolate fixed vertices.
		for (int32_t i = 0; i < proxy_vertex_count; ++i) {
			if (proxy_is_floating_island[i]) {
				continue;
			}
			if (inv_mass[i] <= 0.0f) {
				const Vec3 pin = prev_anim_pos[i] * (1.0f - alpha_sub) + anim_pos[i] * alpha_sub;
				prev_pos[i] = pos[i];
				pos[i] = pin;
				continue;
			}
			const Vec3 vel = (pos[i] - prev_pos[i]) * damp_factor;
			prev_pos[i] = pos[i];

			Vec3 wind_acc;
			const float depth = geodesic_depth[i];
			if (p_wind.speed > 1e-4f) {
				const float phase = static_cast<float>(sim_time) * p_wind.frequency * 2.0f * kPi +
						pos[i].x * 1.7f + pos[i].y * 0.9f + pos[i].z * 1.3f;
				const float gust = 1.0f + p_wind.turbulence * std::sin(phase);
				wind_acc += wind_dir_sim * (p_wind.speed * gust * (0.25f + 0.75f * depth));
			}
			wind_acc += moving_wind_acc * (0.25f + 0.75f * depth);

			Vec3 pose_acc;
			if (params.pose_stiffness > 1e-4f) {
				const Vec3 target_anim = prev_anim_pos[i] * (1.0f - alpha_sub) + anim_pos[i] * alpha_sub;
				pose_acc = (target_anim - pos[i]) * (params.pose_stiffness * 60.0f);
			}

			pos[i] += vel + (grav_acc + wind_acc + pose_acc) * sub_dt2;
		}

		// 2. XPBD Constraint iterations: Collide -> Stretch -> Stitch -> Dihedral Bend -> LRA -> Backstop/NormalLimits.
		for (int32_t iter = 0; iter < iterations; ++iter) {
			const bool apply_fric = (iter == 0);
			if (!colliders.empty()) {
				if (params.edge_collision && iter >= iterations - 2) {
					for (const DistanceConstraint &ec : edge_constraints) {
						_solve_colliders_edge(ec.a, ec.b);
					}
				}
				for (int32_t i = 0; i < proxy_vertex_count; ++i) {
					_solve_colliders_vertex(i, sub_dt, apply_fric);
				}
			}

			for (const DistanceConstraint &ec : edge_constraints) {
				_solve_edge_constraint(ec, inv_sub_dt2);
			}

			for (const StitchConstraint &sc : stitch_constraints) {
				_solve_stitch_constraint(sc, inv_sub_dt2);
			}

			if (params.bend_stiffness > 0.001f) {
				for (const DihedralBendConstraint &bc : bend_constraints) {
					_solve_dihedral_bend(bc, inv_sub_dt2);
				}
			}

			for (const LRAConstraint &lra : lra_constraints) {
				const Vec3 diff = pos[lra.particle_idx] - pos[lra.root_idx];
				const float d = diff.length();
				if (d > lra.max_length && d > 1e-6f) {
					pos[lra.particle_idx] = pos[lra.root_idx] + diff * (lra.max_length / d);
				}
			}

			for (int32_t i = 0; i < proxy_vertex_count; ++i) {
				_solve_backstop_and_max_distance(i);
			}
		}

		// Final collider projection for clean penetration guarantee.
		if (!colliders.empty()) {
			for (int32_t i = 0; i < proxy_vertex_count; ++i) {
				_solve_colliders_vertex(i, sub_dt, false);
			}
		}

		// Update floating islands bound to anchored host triangles.
		_update_floating_island_positions();
	}

	prev_anim_pos = anim_pos;
	reconstruct_render_mesh();
}

float XPBDMeshClothInstance::compute_max_edge_stretch_ratio() const {
	float max_err = 0.0f;
	for (const DistanceConstraint &ec : edge_constraints) {
		if (ec.rest_length <= 1e-6f) {
			continue;
		}
		const float cur = (pos[ec.b] - pos[ec.a]).length();
		max_err = std::fmax(max_err, std::fabs(cur - ec.rest_length) / ec.rest_length);
	}
	return max_err;
}

float XPBDMeshClothInstance::compute_max_lra_stretch_ratio() const {
	float max_r = 0.0f;
	for (const LRAConstraint &lra : lra_constraints) {
		if (lra.max_length <= 1e-6f) {
			continue;
		}
		const float cur = (pos[lra.particle_idx] - pos[lra.root_idx]).length();
		max_r = std::fmax(max_r, cur / (lra.max_length / std::fmax(0.01f, params.lra_max_ratio)));
	}
	return max_r;
}

float XPBDMeshClothInstance::compute_mean_dihedral_angle_deg() const {
	if (bend_constraints.empty()) {
		return 0.0f;
	}
	float sum = 0.0f;
	for (const DihedralBendConstraint &bc : bend_constraints) {
		const float phi = compute_signed_dihedral_angle(pos[bc.p0], pos[bc.p1], pos[bc.p2], pos[bc.p3]);
		sum += std::fabs(wrap_angle_pi(phi - bc.rest_angle)) * kRadToDeg;
	}
	return sum / static_cast<float>(bend_constraints.size());
}

float XPBDMeshClothInstance::compute_max_collider_penetration() const {
	float max_pen = 0.0f;
	Vec3 push, cp, cn, cc;
	for (int32_t i = 0; i < proxy_vertex_count; ++i) {
		if (inv_mass[i] <= 0.0f) {
			continue;
		}
		for (const ColliderDesc &c : colliders) {
			max_pen = std::fmax(max_pen, signed_penetration_mesh_ex(pos[i], params.particle_radius, c, push, cp, cn, cc));
		}
	}
	return max_pen;
}

float XPBDMeshClothInstance::compute_max_stitch_distance() const {
	float max_d = 0.0f;
	for (const StitchConstraint &sc : stitch_constraints) {
		max_d = std::fmax(max_d, (pos[sc.b] - pos[sc.a]).length());
	}
	return max_d;
}

} // namespace playforge_cloth
