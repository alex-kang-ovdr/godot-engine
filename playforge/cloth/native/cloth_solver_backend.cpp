#include "cloth_solver_backend.h"

#include <algorithm>
#include <cmath>

namespace playforge_cloth {

namespace {

constexpr float kPi = 3.14159265358979323846f;
constexpr float kDegToRad = kPi / 180.0f;

inline float clampf(float v, float lo, float hi) {
	return std::fmax(lo, std::fmin(hi, v));
}

// Map intuitive stiffness [0..1] to XPBD compliance.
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

// Closest points between segment A(a0, a1) and segment B(b0, b1).
// Returns parameters s in [0,1] on A and t in [0,1] on B.
void closest_points_segments(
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
		out_s = 0.0f;
		out_t = 0.0f;
		return;
	}
	if (a <= 1e-8f) {
		s = 0.0f;
		t = clampf(f / e, 0.0f, 1.0f);
	} else {
		const float c = dot(d1, r);
		if (e <= 1e-8f) {
			t = 0.0f;
			s = clampf(-c / a, 0.0f, 1.0f);
		} else {
			const float b = dot(d1, d2);
			const float denom = a * e - b * b;
			if (denom > 1e-8f) {
				s = clampf((b * f - c * e) / denom, 0.0f, 1.0f);
			} else {
				s = 0.0f;
			}
			t = (b * s + f) / e;
			if (t < 0.0f) {
				t = 0.0f;
				s = clampf(-c / a, 0.0f, 1.0f);
			} else if (t > 1.0f) {
				t = 1.0f;
				s = clampf((b - c) / a, 0.0f, 1.0f);
			}
		}
	}

	out_s = s;
	out_t = t;
}

float signed_penetration_point_collider(const Vec3 &p, float p_radius, const ColliderDesc &c, Vec3 &out_push) {
	out_push = Vec3();
	if (c.type == ColliderType::SPHERE) {
		const Vec3 diff = p - c.p0;
		const float dist = diff.length();
		if (!c.inside) {
			const float min_d = c.r0 + p_radius;
			if (dist < min_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = min_d - dist;
				out_push = n * pen;
				return pen;
			}
		} else {
			const float max_d = std::fmax(0.001f, c.r0 - p_radius);
			if (dist > max_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = dist - max_d;
				out_push = -n * pen;
				return pen;
			}
		}
		return 0.0f;
	}

	if (c.type == ColliderType::TAPERED_CAPSULE) {
		const Vec3 ab = c.p1 - c.p0;
		const float ab_sq = ab.length_sq();
		float t = 0.0f;
		if (ab_sq > 1e-8f) {
			t = clampf(dot(p - c.p0, ab) / ab_sq, 0.0f, 1.0f);
		}
		const Vec3 closest = c.p0 + ab * t;
		const float cap_r = c.r0 + (c.r1 - c.r0) * t;
		const Vec3 diff = p - closest;
		const float dist = diff.length();
		if (!c.inside) {
			const float min_d = cap_r + p_radius;
			if (dist < min_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = min_d - dist;
				out_push = n * pen;
				return pen;
			}
		} else {
			const float max_d = std::fmax(0.001f, cap_r - p_radius);
			if (dist > max_d) {
				const Vec3 n = dist > 1e-6f ? (diff / dist) : Vec3(0.0f, 1.0f, 0.0f);
				const float pen = dist - max_d;
				out_push = -n * pen;
				return pen;
			}
		}
		return 0.0f;
	}

	// Plane: c.p0 = point on plane, c.p1 = unit normal.
	const Vec3 n = c.p1.normalized();
	const float signed_d = dot(p - c.p0, n);
	const float min_d = p_radius;
	if (signed_d < min_d) {
		const float pen = min_d - signed_d;
		out_push = n * pen;
		return pen;
	}
	return 0.0f;
}

} // namespace

void XPBDBoneClothInstance::configure_topology(
		const std::vector<BoneChainTopology> &p_chains,
		const BoneClothParams &p_params) {
	params = p_params;
	chains = p_chains;
	chain_particle_offsets.clear();
	chain_bone_offsets.clear();
	constraints.clear();
	lra_constraints.clear();
	lateral_edge_a.clear();
	lateral_edge_b.clear();

	int32_t total_particles = 0;
	int32_t total_bones = 0;
	for (const BoneChainTopology &ch : chains) {
		chain_particle_offsets.push_back(total_particles);
		chain_bone_offsets.push_back(total_bones);
		const int32_t bcount = static_cast<int32_t>(ch.bone_indices.size());
		total_bones += bcount;
		total_particles += (bcount > 0) ? (bcount + 1) : 0;
	}

	particle_count = total_particles;
	pos.assign(particle_count, Vec3());
	prev_pos.assign(particle_count, Vec3());
	anim_pos.assign(particle_count, Vec3());
	prev_anim_pos.assign(particle_count, Vec3());
	anim_normal.assign(particle_count, Vec3(0.0f, 0.0f, 1.0f));
	inv_mass.assign(particle_count, 1.0f);
	depth_ratio.assign(particle_count, 0.0f);

	chain_root_parent_global_rot.assign(chains.size(), Quat());
	anim_bone_local_rot.assign(total_bones, Quat());
	out_bone_local_rot.assign(total_bones, Quat());

	for (size_t c = 0; c < chains.size(); ++c) {
		const int32_t bcount = static_cast<int32_t>(chains[c].bone_indices.size());
		if (bcount <= 0) {
			continue;
		}
		const int32_t base = chain_particle_offsets[c];
		inv_mass[base] = 0.0f; // Chain root is pinned to animated skeleton pose.
		depth_ratio[base] = 0.0f;
		for (int32_t k = 1; k <= bcount; ++k) {
			const float d = static_cast<float>(k) / static_cast<float>(bcount);
			depth_ratio[base + k] = d;
			// Slightly lighter tips give more natural wave propagation.
			const float mass = 1.0f - 0.35f * d;
			inv_mass[base + k] = 1.0f / std::fmax(0.25f, mass);
		}
	}

	initialized = false;
	sim_time = 0.0;
}

void XPBDBoneClothInstance::build_rest_constraints_from_anim_pose() {
	constraints.clear();
	lra_constraints.clear();
	lateral_edge_a.clear();
	lateral_edge_b.clear();

	const float struct_comp = stiffness_to_compliance(params.structural_stiffness);
	const float lat_comp = stiffness_to_compliance(params.lateral_stiffness);
	const float shear_comp = stiffness_to_compliance(params.shear_stiffness);
	const float bend_comp = stiffness_to_compliance(params.bend_stiffness);

	const size_t chain_count = chains.size();

	// 1. Structural (longitudinal), 2-hop longitudinal bend, and LRA tether constraints.
	for (size_t c = 0; c < chain_count; ++c) {
		const int32_t bcount = static_cast<int32_t>(chains[c].bone_indices.size());
		if (bcount <= 0) {
			continue;
		}
		const int32_t base = chain_particle_offsets[c];
		float accum_len = 0.0f;
		for (int32_t k = 0; k < bcount; ++k) {
			const float seg_len = (k < static_cast<int32_t>(chains[c].segment_lengths.size()))
					? chains[c].segment_lengths[k]
					: (anim_pos[base + k + 1] - anim_pos[base + k]).length();
			const float safe_len = std::fmax(0.001f, seg_len);
			constraints.push_back({ base + k, base + k + 1, safe_len, struct_comp, 0 });
			accum_len += safe_len;
			lra_constraints.push_back({ base, base + k + 1, accum_len * params.lra_max_ratio });

			if (k + 2 <= bcount && params.bend_stiffness > 0.001f) {
				const float bend_len = (anim_pos[base + k + 2] - anim_pos[base + k]).length();
				if (bend_len > 0.001f) {
					constraints.push_back({ base + k, base + k + 2, bend_len, bend_comp, 3 });
				}
			}
		}
	}

	// 2. Lateral (transverse), shear (diagonal), and lateral 2-hop bending between adjacent chains.
	if (chain_count >= 2 && params.lateral_stiffness > 0.001f) {
		const size_t pair_count = params.wrap_loop ? chain_count : (chain_count - 1);
		for (size_t c = 0; c < pair_count; ++c) {
			const size_t cn = (c + 1) % chain_count;
			const int32_t b0 = static_cast<int32_t>(chains[c].bone_indices.size());
			const int32_t b1 = static_cast<int32_t>(chains[cn].bone_indices.size());
			const int32_t shared_depth = std::min(b0, b1);
			const int32_t base0 = chain_particle_offsets[c];
			const int32_t base1 = chain_particle_offsets[cn];

			for (int32_t k = 1; k <= shared_depth; ++k) {
				const int32_t p0 = base0 + k;
				const int32_t p1 = base1 + k;
				const float rest_d = (anim_pos[p1] - anim_pos[p0]).length();
				if (rest_d > 0.001f) {
					constraints.push_back({ p0, p1, rest_d, lat_comp, 1 });
					lateral_edge_a.push_back(p0);
					lateral_edge_b.push_back(p1);
				}

				if (params.shear_stiffness > 0.001f) {
					const int32_t p0_prev = base0 + (k - 1);
					const int32_t p1_prev = base1 + (k - 1);
					const float d_a = (anim_pos[p1] - anim_pos[p0_prev]).length();
					const float d_b = (anim_pos[p0] - anim_pos[p1_prev]).length();
					if (d_a > 0.001f) {
						constraints.push_back({ p0_prev, p1, d_a, shear_comp, 2 });
					}
					if (d_b > 0.001f) {
						constraints.push_back({ p1_prev, p0, d_b, shear_comp, 2 });
					}
				}
			}

			// 2-hop lateral bending for smooth curvature across skirts/capes.
			if (chain_count >= 3 && params.bend_stiffness > 0.001f && (params.wrap_loop || c + 2 < chain_count)) {
				const size_t c2 = (c + 2) % chain_count;
				const int32_t b2 = static_cast<int32_t>(chains[c2].bone_indices.size());
				const int32_t shared2 = std::min(b0, b2);
				const int32_t base2 = chain_particle_offsets[c2];
				for (int32_t k = 1; k <= shared2; ++k) {
					const float d2 = (anim_pos[base2 + k] - anim_pos[base0 + k]).length();
					if (d2 > 0.001f) {
						constraints.push_back({ base0 + k, base2 + k, d2, bend_comp, 3 });
					}
				}
			}
		}
	}
}

void XPBDBoneClothInstance::reset() {
	const Xform cur_sim_root = has_anchor ? (anchor_world.inverse() * root_world) : root_world;
	prev_sim_root = cur_sim_root;
	pos = anim_pos;
	prev_pos = anim_pos;
	prev_anim_pos = anim_pos;
	teleported_last_step = false;
	initialized = true;
	_compute_output_rotations();
}

ClothSnapshot XPBDBoneClothInstance::capture_snapshot() const {
	ClothSnapshot snap;
	snap.pos = pos;
	snap.prev_pos = prev_pos;
	snap.prev_anim_pos = prev_anim_pos;
	snap.prev_sim_root = prev_sim_root;
	snap.sim_time = sim_time;
	snap.initialized = initialized;
	return snap;
}

bool XPBDBoneClothInstance::restore_snapshot(const ClothSnapshot &p_snap) {
	if (static_cast<int32_t>(p_snap.pos.size()) != particle_count ||
			static_cast<int32_t>(p_snap.prev_pos.size()) != particle_count ||
			static_cast<int32_t>(p_snap.prev_anim_pos.size()) != particle_count) {
		return false;
	}
	pos = p_snap.pos;
	prev_pos = p_snap.prev_pos;
	prev_anim_pos = p_snap.prev_anim_pos;
	prev_sim_root = p_snap.prev_sim_root;
	sim_time = p_snap.sim_time;
	initialized = p_snap.initialized;
	teleported_last_step = false;
	_compute_output_rotations();
	return true;
}

void XPBDBoneClothInstance::_apply_inertia_and_teleport(float p_dt, const Xform &p_cur_sim_root, Vec3 &r_root_vel_sim) {
	teleported_last_step = false;
	const Vec3 delta_pos = p_cur_sim_root.origin - prev_sim_root.origin;
	const Quat delta_rot = (p_cur_sim_root.rot * prev_sim_root.rot.inverse()).normalized();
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
			// TELEPORT_KEEP: rigidly transport particle cloud + velocity frame to new root.
			const Xform transport = p_cur_sim_root * prev_sim_root.inverse();
			for (int32_t i = 0; i < particle_count; ++i) {
				pos[i] = transport.xform(pos[i]);
				prev_pos[i] = transport.xform(prev_pos[i]);
			}
			prev_anim_pos = anim_pos;
		}
		prev_sim_root = p_cur_sim_root;
		return;
	}

	// Non-teleport world inertia scaling + speed clamping.
	float keep_move_ratio = clampf(params.world_inertia, 0.0f, 1.0f);
	if (params.max_move_speed > 0.0f && p_dt > 1e-6f && move_dist > 1e-6f) {
		const float max_dist = params.max_move_speed * p_dt;
		if (move_dist * keep_move_ratio > max_dist) {
			keep_move_ratio = max_dist / move_dist;
		}
	}
	const float absorb_move_ratio = 1.0f - keep_move_ratio;

	float keep_rot_ratio = clampf(params.world_inertia, 0.0f, 1.0f);
	const float max_rot_rad = params.max_rot_speed_deg * kDegToRad * p_dt;
	if (max_rot_rad > 0.0f && rot_angle > 1e-6f && rot_angle * keep_rot_ratio > max_rot_rad) {
		keep_rot_ratio = max_rot_rad / rot_angle;
	}
	const float absorb_rot_ratio = 1.0f - keep_rot_ratio;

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
		const Vec3 pivot = prev_sim_root.origin;
		for (int32_t i = 0; i < particle_count; ++i) {
			if (inv_mass[i] <= 0.0f) {
				continue;
			}
			pos[i] = pivot + rot_shift.rotate(pos[i] - pivot) + shift;
			prev_pos[i] = pivot + rot_shift.rotate(prev_pos[i] - pivot) + shift;
		}
		r_root_vel_sim *= keep_move_ratio;
	}

	prev_sim_root = p_cur_sim_root;
}

void XPBDBoneClothInstance::_solve_distance_constraint(const DistanceConstraint &p_c, float p_inv_dt2) {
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
	const float alpha_tilde = p_c.compliance * p_inv_dt2;
	const float lambda = -C / (w_sum + alpha_tilde);
	const Vec3 corr = (diff / dist) * lambda;
	if (w0 > 0.0f) {
		pos[p_c.a] -= corr * w0;
	}
	if (w1 > 0.0f) {
		pos[p_c.b] += corr * w1;
	}
}

void XPBDBoneClothInstance::_solve_colliders_vertex(int32_t p_idx) {
	if (inv_mass[p_idx] <= 0.0f) {
		return;
	}
	Vec3 push;
	for (const ColliderDesc &c : colliders) {
		if (signed_penetration_point_collider(pos[p_idx], params.particle_radius, c, push) > 0.0f) {
			pos[p_idx] += push;
		}
	}
}

void XPBDBoneClothInstance::_solve_colliders_edge(int32_t p_a, int32_t p_b) {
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
		if (c.inside) {
			continue; // Inside colliders act cleanly per-vertex.
		}
		float s = 0.5f;
		Vec3 closest_col;
		float col_r = c.r0;

		if (c.type == ColliderType::SPHERE) {
			const float max_reach = edge_half + c.r0 + pr;
			if ((edge_mid - c.p0).length_sq() > max_reach * max_reach) {
				continue;
			}
			const Vec3 ab = pb - pa;
			const float ab_sq = ab.length_sq();
			s = ab_sq > 1e-8f ? clampf(dot(c.p0 - pa, ab) / ab_sq, 0.0f, 1.0f) : 0.5f;
			closest_col = c.p0;
			col_r = c.r0;
		} else if (c.type == ColliderType::TAPERED_CAPSULE) {
			const Vec3 cap_mid = (c.p0 + c.p1) * 0.5f;
			const float cap_half = (c.p1 - c.p0).length() * 0.5f;
			const float max_reach = edge_half + cap_half + std::fmax(c.r0, c.r1) + pr;
			if ((edge_mid - cap_mid).length_sq() > max_reach * max_reach) {
				continue;
			}
			float t = 0.0f;
			closest_points_segments(pa, pb, c.p0, c.p1, s, t);
			closest_col = c.p0 + (c.p1 - c.p0) * t;
			col_r = c.r0 + (c.r1 - c.r0) * t;
		} else {
			// Plane edge check: vertex checks already cover convex segments against a plane.
			continue;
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
				if (wa > 0.0f) {
					pos[p_a] += corr * ((1.0f - s) * wa);
				}
				if (wb > 0.0f) {
					pos[p_b] += corr * (s * wb);
				}
			}
		}
	}
}

void XPBDBoneClothInstance::_solve_backstop_and_max_distance(int32_t p_idx) {
	if (inv_mass[p_idx] <= 0.0f) {
		return;
	}
	const Vec3 &ap = anim_pos[p_idx];
	const float depth = depth_ratio[p_idx];

	// MaxDistance constraint around animated position.
	if (params.max_distance > 0.0f) {
		const float limit = params.max_distance * depth;
		const Vec3 offset = pos[p_idx] - ap;
		const float d = offset.length();
		if (d > limit && d > 1e-6f) {
			pos[p_idx] = ap + offset * (limit / d);
		}
	}

	// Backstop sphere behind animated surface normal (Magica Cloth 2 / Jolt Skinned backstop model).
	if (params.enable_backstop) {
		const Vec3 n = anim_normal[p_idx].normalized();
		if (n.length_sq() > 0.5f) {
			const float bs_radius = std::fmax(0.01f, params.backstop_radius);
			const float bs_dist = std::fmax(0.0f, params.backstop_distance);
			const Vec3 sphere_center = ap - n * (bs_dist + bs_radius);
			const Vec3 diff = pos[p_idx] - sphere_center;
			const float d = diff.length();
			if (d < bs_radius) {
				const Vec3 push_dir = d > 1e-6f ? (diff / d) : n;
				pos[p_idx] = sphere_center + push_dir * bs_radius;
			}
		}
	}
}

void XPBDBoneClothInstance::_solve_cone_limit(int32_t p_chain_idx) {
	if (params.cone_angle_deg <= 0.0f) {
		return;
	}
	const float max_rad = params.cone_angle_deg * kDegToRad;
	const float cos_max = std::cos(max_rad);
	const int32_t bcount = static_cast<int32_t>(chains[p_chain_idx].bone_indices.size());
	const int32_t base = chain_particle_offsets[p_chain_idx];

	for (int32_t k = 0; k < bcount; ++k) {
		const int32_t p0 = base + k;
		const int32_t p1 = base + k + 1;
		const Vec3 ref_dir = (anim_pos[p1] - anim_pos[p0]).normalized();
		const Vec3 cur_vec = pos[p1] - pos[p0];
		const float cur_len = cur_vec.length();
		if (cur_len < 1e-6f || ref_dir.length_sq() < 0.5f) {
			continue;
		}
		const Vec3 cur_dir = cur_vec / cur_len;
		const float c = clampf(dot(ref_dir, cur_dir), -1.0f, 1.0f);
		if (c < cos_max) {
			Vec3 tangent = cur_dir - ref_dir * c;
			const float t_len = tangent.length();
			if (t_len > 1e-6f) {
				tangent /= t_len;
				const Vec3 clamped_dir = ref_dir * cos_max + tangent * std::sin(max_rad);
				pos[p1] = pos[p0] + clamped_dir * cur_len;
			}
		}
	}
}

void XPBDBoneClothInstance::_project_bone_lengths() {
	for (size_t c = 0; c < chains.size(); ++c) {
		const int32_t bcount = static_cast<int32_t>(chains[c].bone_indices.size());
		const int32_t base = chain_particle_offsets[c];
		for (int32_t k = 0; k < bcount; ++k) {
			const float seg_len = chains[c].segment_lengths[k];
			const Vec3 diff = pos[base + k + 1] - pos[base + k];
			const float d = diff.length();
			if (d > 1e-6f) {
				pos[base + k + 1] = pos[base + k] + diff * (seg_len / d);
			}
		}
	}
}

void XPBDBoneClothInstance::_compute_output_rotations() {
	const Xform cur_sim_root = has_anchor ? (anchor_world.inverse() * root_world) : root_world;
	const Quat inv_root_rot = cur_sim_root.rot.inverse();

	for (size_t c = 0; c < chains.size(); ++c) {
		const BoneChainTopology &ch = chains[c];
		const int32_t bcount = static_cast<int32_t>(ch.bone_indices.size());
		if (bcount <= 0) {
			continue;
		}
		const int32_t p_base = chain_particle_offsets[c];
		const int32_t b_base = chain_bone_offsets[c];

		Quat cur_parent_global = chain_root_parent_global_rot[c];
		for (int32_t k = 0; k < bcount; ++k) {
			const Quat expected_global = (cur_parent_global * anim_bone_local_rot[b_base + k]).normalized();
			const Vec3 from_dir = expected_global.rotate(ch.local_axes[k]).normalized();
			const Vec3 sim_seg = pos[p_base + k + 1] - pos[p_base + k];
			const Vec3 to_dir = inv_root_rot.rotate(sim_seg).normalized();

			Quat new_global = expected_global;
			if (from_dir.length_sq() > 0.5f && to_dir.length_sq() > 0.5f) {
				const Quat delta = Quat::from_to(from_dir, to_dir);
				new_global = (delta * expected_global).normalized();
			}
			out_bone_local_rot[b_base + k] = (cur_parent_global.inverse() * new_global).normalized();
			cur_parent_global = new_global;
		}
	}
}

void XPBDBoneClothInstance::step(float p_dt, const WindParams &p_wind) {
	if (particle_count <= 0) {
		return;
	}

	const Xform cur_sim_root = has_anchor ? (anchor_world.inverse() * root_world) : root_world;

	if (!initialized) {
		build_rest_constraints_from_anim_pose();
		reset();
		return;
	}

	// SKIN_ONLY or Culled: snap cleanly to animated pose and skip solver cost.
	if (state == ClothSimState::SKIN_ONLY || culled || p_dt <= 1e-6f) {
		pos = anim_pos;
		prev_pos = anim_pos;
		prev_anim_pos = anim_pos;
		prev_sim_root = cur_sim_root;
		teleported_last_step = false;
		_compute_output_rotations();
		return;
	}

	Vec3 root_vel_sim;
	_apply_inertia_and_teleport(p_dt, cur_sim_root, root_vel_sim);

	if (teleported_last_step && params.teleport_mode == TeleportMode::RESET) {
		_compute_output_rotations();
		return;
	}

	const int32_t substeps = std::max<int32_t>(1, params.substeps);
	const int32_t iterations = std::max<int32_t>(1, params.iterations);
	const float sub_dt = p_dt / static_cast<float>(substeps);
	const float sub_dt2 = sub_dt * sub_dt;
	const float inv_sub_dt2 = 1.0f / std::fmax(1e-10f, sub_dt2);
	const float damp_factor = std::exp(-std::fmax(0.0f, params.damping) * sub_dt);

	// Transform gravity & global wind direction into simulation space.
	const Quat inv_anchor_rot = has_anchor ? anchor_world.rot.inverse() : Quat();
	const Vec3 grav_acc = inv_anchor_rot.rotate(params.gravity_dir.normalized()) * params.gravity;
	const Vec3 wind_dir_sim = inv_anchor_rot.rotate(p_wind.direction.normalized());
	const Vec3 moving_wind_acc = (-root_vel_sim) * p_wind.moving_wind_factor;

	for (int32_t step_i = 0; step_i < substeps; ++step_i) {
		sim_time += static_cast<double>(sub_dt);
		const float alpha_sub = static_cast<float>(step_i + 1) / static_cast<float>(substeps);

		// 1. Predict positions & update pinned roots.
		for (int32_t i = 0; i < particle_count; ++i) {
			if (inv_mass[i] <= 0.0f) {
				const Vec3 pin_target = prev_anim_pos[i] * (1.0f - alpha_sub) + anim_pos[i] * alpha_sub;
				prev_pos[i] = pos[i];
				pos[i] = pin_target;
				continue;
			}

			const Vec3 vel = (pos[i] - prev_pos[i]) * damp_factor;
			prev_pos[i] = pos[i];

			// Smooth deterministic wind turbulence per particle position.
			Vec3 wind_acc;
			const float depth = depth_ratio[i];
			if (p_wind.speed > 1e-4f) {
				const float phase = static_cast<float>(sim_time) * p_wind.frequency * 2.0f * kPi +
						pos[i].x * 1.7f + pos[i].y * 0.9f + pos[i].z * 1.3f;
				const float gust = 1.0f + p_wind.turbulence * std::sin(phase);
				wind_acc += wind_dir_sim * (p_wind.speed * gust * (0.25f + 0.75f * depth));
			}
			wind_acc += moving_wind_acc * (0.25f + 0.75f * depth);

			// Soft restoration force toward animated pose.
			Vec3 pose_acc;
			if (params.pose_stiffness > 1e-4f) {
				const Vec3 target_anim = prev_anim_pos[i] * (1.0f - alpha_sub) + anim_pos[i] * alpha_sub;
				pose_acc = (target_anim - pos[i]) * (params.pose_stiffness * 60.0f);
			}

			pos[i] += vel + (grav_acc + wind_acc + pose_acc) * sub_dt2;
		}

		// 2. Constraint solver iterations: Collide -> Solve Constraints so colliding chains drag neighbors smoothly.
		for (int32_t iter = 0; iter < iterations; ++iter) {
			if (!colliders.empty()) {
				if (params.edge_collision && iter >= iterations - 2) {
					for (size_t c = 0; c < chains.size(); ++c) {
						const int32_t bcount = static_cast<int32_t>(chains[c].bone_indices.size());
						const int32_t base = chain_particle_offsets[c];
						for (int32_t k = 0; k < bcount; ++k) {
							_solve_colliders_edge(base + k, base + k + 1);
						}
					}
					for (size_t e = 0; e < lateral_edge_a.size(); ++e) {
						_solve_colliders_edge(lateral_edge_a[e], lateral_edge_b[e]);
					}
				}
				for (int32_t i = 0; i < particle_count; ++i) {
					_solve_colliders_vertex(i);
				}
			}

			for (const DistanceConstraint &dc : constraints) {
				_solve_distance_constraint(dc, inv_sub_dt2);
			}

			// LRA tether constraints prevent rubber-banding under heavy force.
			for (const LRAConstraint &lra : lra_constraints) {
				const Vec3 diff = pos[lra.particle_idx] - pos[lra.root_idx];
				const float d = diff.length();
				if (d > lra.max_length && d > 1e-6f) {
					pos[lra.particle_idx] = pos[lra.root_idx] + diff * (lra.max_length / d);
				}
			}

			for (size_t c = 0; c < chains.size(); ++c) {
				_solve_cone_limit(static_cast<int32_t>(c));
			}

			for (int32_t i = 0; i < particle_count; ++i) {
				_solve_backstop_and_max_distance(i);
			}
		}

		// Preserve exact bone lengths and run final lateral-sync + collision verification pass.
		_project_bone_lengths();
		if (!colliders.empty()) {
			for (int32_t pass = 0; pass < 2; ++pass) {
				if (params.edge_collision) {
					for (size_t e = 0; e < lateral_edge_a.size(); ++e) {
						_solve_colliders_edge(lateral_edge_a[e], lateral_edge_b[e]);
					}
				}
				for (int32_t i = 0; i < particle_count; ++i) {
					_solve_colliders_vertex(i);
				}
				if (pass == 0) {
					for (const DistanceConstraint &dc : constraints) {
						if (dc.kind == 1) {
							_solve_distance_constraint(dc, inv_sub_dt2);
						}
					}
					_project_bone_lengths();
				}
			}
		}
	}

	prev_anim_pos = anim_pos;
	_compute_output_rotations();
}

float XPBDBoneClothInstance::compute_max_lateral_stretch_ratio() const {
	float max_err = 0.0f;
	for (const DistanceConstraint &dc : constraints) {
		if (dc.kind != 1 || dc.rest_length <= 1e-6f) {
			continue;
		}
		const float cur = (pos[dc.b] - pos[dc.a]).length();
		const float ratio_err = std::fabs(cur - dc.rest_length) / dc.rest_length;
		if (ratio_err > max_err) {
			max_err = ratio_err;
		}
	}
	return max_err;
}

float XPBDBoneClothInstance::compute_max_collider_penetration() const {
	float max_pen = 0.0f;
	Vec3 push;
	for (int32_t i = 0; i < particle_count; ++i) {
		if (inv_mass[i] <= 0.0f) {
			continue;
		}
		for (const ColliderDesc &c : colliders) {
			const float pen = signed_penetration_point_collider(pos[i], params.particle_radius, c, push);
			if (pen > max_pen) {
				max_pen = pen;
			}
		}
	}
	if (params.edge_collision && !colliders.empty()) {
		for (size_t e = 0; e < lateral_edge_a.size(); ++e) {
			const Vec3 mid = (pos[lateral_edge_a[e]] + pos[lateral_edge_b[e]]) * 0.5f;
			for (const ColliderDesc &c : colliders) {
				if (c.inside) {
					continue;
				}
				const float pen = signed_penetration_point_collider(mid, params.particle_radius, c, push);
				if (pen > max_pen) {
					max_pen = pen;
				}
			}
		}
	}
	return max_pen;
}

} // namespace playforge_cloth
