#pragma once

#include "ball_types.hpp"

namespace ball_simulator {

constexpr int32_t kMaxPrimitiveColliders = 128;

// Generic, game-agnostic swept-sphere primitive collision world (OBB boxes & infinite planes).
// Used by the WebAssembly runtime and C++ unit tests without coupling to any game geometry.
class PrimitiveCollisionWorld final : public IBallCollisionWorld {
public:
	enum class Kind : uint8_t {
		Plane = 0,
		Box = 1,
	};

	struct Collider {
		Kind kind = Kind::Plane;
		uint64_t collider_id = 0;
		uint32_t collision_layer = 1u;
		Vec3 center = Vec3::zero();
		Vec3 axis_x = Vec3::right();
		Vec3 axis_y = Vec3::up();
		Vec3 axis_z = Vec3(0.0f, 0.0f, 1.0f);
		Vec3 half_extents = Vec3::zero();
		bool has_phys_material = false;
		float restitution = 0.0f;
		float friction = 0.0f;
	};

	void clear() { count_ = 0; }

	bool add_plane(
		uint64_t collider_id,
		uint32_t collision_layer,
		const Vec3 &point_cm,
		const Vec3 &normal,
		bool has_phys_material,
		float restitution,
		float friction) {
		if (count_ >= kMaxPrimitiveColliders) return false;
		Collider c{};
		c.kind = Kind::Plane;
		c.collider_id = collider_id;
		c.collision_layer = collision_layer;
		c.center = point_cm;
		c.axis_y = normal.get_safe_normal();
		c.has_phys_material = has_phys_material;
		c.restitution = restitution;
		c.friction = friction;
		colliders_[count_++] = c;
		return true;
	}

	bool add_box(
		uint64_t collider_id,
		uint32_t collision_layer,
		const Vec3 &center_cm,
		const Vec3 &axis_x,
		const Vec3 &axis_y,
		const Vec3 &axis_z,
		const Vec3 &half_extents_cm,
		bool has_phys_material,
		float restitution,
		float friction) {
		if (count_ >= kMaxPrimitiveColliders) return false;
		Collider c{};
		c.kind = Kind::Box;
		c.collider_id = collider_id;
		c.collision_layer = collision_layer;
		c.center = center_cm;
		c.axis_x = axis_x.get_safe_normal();
		c.axis_y = axis_y.get_safe_normal();
		c.axis_z = axis_z.get_safe_normal();
		c.half_extents = half_extents_cm;
		c.has_phys_material = has_phys_material;
		c.restitution = restitution;
		c.friction = friction;
		colliders_[count_++] = c;
		return true;
	}

	int32_t collider_count() const { return count_; }

	bool sweep_sphere(
		const Vec3 &p_start_cm,
		const Vec3 &p_end_cm,
		float p_radius_cm,
		uint32_t p_collision_mask,
		bool /*p_use_dynamic*/,
		BallCollisionHit &r_first_hit,
		BallCollisionHit &r_second_hit,
		int32_t &r_num_hit_planes) const override {
		r_first_hit = BallCollisionHit{};
		r_second_hit = BallCollisionHit{};
		r_num_hit_planes = 0;

		bool has_first = false;
		bool has_second = false;
		for (int32_t i = 0; i < count_; ++i) {
			const Collider &col = colliders_[i];
			if ((col.collision_layer & p_collision_mask) == 0u) {
				continue;
			}
			BallCollisionHit candidate{};
			const bool hit = (col.kind == Kind::Plane)
				? sweep_plane(col, p_start_cm, p_end_cm, p_radius_cm, candidate)
				: sweep_box(col, p_start_cm, p_end_cm, p_radius_cm, candidate);
			if (!hit) {
				continue;
			}
			++r_num_hit_planes;
			if (!has_first || candidate.time_ratio < r_first_hit.time_ratio) {
				if (has_first) {
					r_second_hit = r_first_hit;
					has_second = true;
				}
				r_first_hit = candidate;
				has_first = true;
			} else if (!has_second || candidate.time_ratio < r_second_hit.time_ratio) {
				r_second_hit = candidate;
				has_second = true;
			}
		}
		return has_first;
	}

private:
	static bool sweep_plane(
		const Collider &col,
		const Vec3 &start,
		const Vec3 &end,
		float radius,
		BallCollisionHit &out_hit) {
		const Vec3 n = col.axis_y;
		if (n.is_zero()) return false;
		const float d0 = Vec3::dot(start - col.center, n);
		const float d1 = Vec3::dot(end - col.center, n);
		const Vec3 motion = end - start;
		const float v_dot_n = Vec3::dot(motion, n);

		if (d0 <= radius) {
			if (v_dot_n >= 0.0f && d0 >= radius - kKindaSmallNumber) {
				return false;
			}
			out_hit.blocking_hit = true;
			out_hit.start_penetrating = d0 < radius;
			out_hit.time_ratio = 0.0f;
			out_hit.penetration_depth = bs_max(0.0f, radius - d0);
			out_hit.trace_start = start;
			out_hit.impact_normal = n;
			out_hit.normal = n;
			out_hit.impact_point = start - n * d0;
			out_hit.collider_id = col.collider_id;
			out_hit.has_phys_material = col.has_phys_material;
			out_hit.phys_restitution = col.restitution;
			out_hit.phys_friction = col.friction;
			return true;
		}
		if (d1 > radius || v_dot_n >= 0.0f) {
			return false;
		}
		const float denom = d0 - d1;
		if (denom <= kSmallNumber) {
			return false;
		}
		const float t = bs_clamp((d0 - radius) / denom, 0.0f, 1.0f);
		const Vec3 center_at_hit = Vec3::lerp(start, end, t);
		out_hit.blocking_hit = true;
		out_hit.start_penetrating = false;
		out_hit.time_ratio = t;
		out_hit.penetration_depth = 0.0f;
		out_hit.trace_start = start;
		out_hit.impact_normal = n;
		out_hit.normal = n;
		out_hit.impact_point = center_at_hit - n * radius;
		out_hit.collider_id = col.collider_id;
		out_hit.has_phys_material = col.has_phys_material;
		out_hit.phys_restitution = col.restitution;
		out_hit.phys_friction = col.friction;
		return true;
	}

	static Vec3 box_closest_point_local(const Vec3 &p, const Vec3 &half_ext) {
		return {
			bs_clamp(p.x, -half_ext.x, half_ext.x),
			bs_clamp(p.y, -half_ext.y, half_ext.y),
			bs_clamp(p.z, -half_ext.z, half_ext.z),
		};
	}

	static bool sweep_box(
		const Collider &col,
		const Vec3 &start,
		const Vec3 &end,
		float radius,
		BallCollisionHit &out_hit) {
		const Vec3 rel_start = start - col.center;
		const Vec3 rel_end = end - col.center;
		const Vec3 p0(
			Vec3::dot(rel_start, col.axis_x),
			Vec3::dot(rel_start, col.axis_y),
			Vec3::dot(rel_start, col.axis_z));
		const Vec3 p1(
			Vec3::dot(rel_end, col.axis_x),
			Vec3::dot(rel_end, col.axis_y),
			Vec3::dot(rel_end, col.axis_z));
		const Vec3 d = p1 - p0;
		const Vec3 h = col.half_extents;

		// 1) Initial overlap check against exact rounded box (sphere vs AABB).
		const Vec3 q0 = box_closest_point_local(p0, h);
		const Vec3 diff0 = p0 - q0;
		const float dist0_sq = diff0.size_squared();
		if (dist0_sq <= radius * radius) {
			Vec3 n_local = Vec3::zero();
			float pen = 0.0f;
			Vec3 impact_local = q0;
			if (dist0_sq > kSmallNumber) {
				const float dist0 = bs_sqrt(dist0_sq);
				n_local = diff0 / dist0;
				pen = radius - dist0;
			} else {
				// Center is inside the box; push out along minimum penetration face.
				const float dx = h.x - bs_fabs(p0.x);
				const float dy = h.y - bs_fabs(p0.y);
				const float dz = h.z - bs_fabs(p0.z);
				if (dy <= dx && dy <= dz) {
					const float s = p0.y >= 0.0f ? 1.0f : -1.0f;
					n_local = { 0.0f, s, 0.0f };
					impact_local.y = s * h.y;
					pen = dy + radius;
				} else if (dx <= dz) {
					const float s = p0.x >= 0.0f ? 1.0f : -1.0f;
					n_local = { s, 0.0f, 0.0f };
					impact_local.x = s * h.x;
					pen = dx + radius;
				} else {
					const float s = p0.z >= 0.0f ? 1.0f : -1.0f;
					n_local = { 0.0f, 0.0f, s };
					impact_local.z = s * h.z;
					pen = dz + radius;
				}
			}
			// Ignore separating grazing contact.
			if (Vec3::dot(d, n_local) >= 0.0f && pen <= kKindaSmallNumber) {
				return false;
			}
			const Vec3 n_world = (col.axis_x * n_local.x + col.axis_y * n_local.y + col.axis_z * n_local.z).get_safe_normal();
			const Vec3 pt_world = col.center + col.axis_x * impact_local.x + col.axis_y * impact_local.y + col.axis_z * impact_local.z;
			out_hit.blocking_hit = true;
			out_hit.start_penetrating = pen > 0.0f;
			out_hit.time_ratio = 0.0f;
			out_hit.penetration_depth = pen;
			out_hit.trace_start = start;
			out_hit.impact_normal = n_world;
			out_hit.normal = n_world;
			out_hit.impact_point = pt_world;
			out_hit.collider_id = col.collider_id;
			out_hit.has_phys_material = col.has_phys_material;
			out_hit.phys_restitution = col.restitution;
			out_hit.phys_friction = col.friction;
			return true;
		}

		// 2) Broad slab test against expanded AABB (h + radius).
		const Vec3 he(h.x + radius, h.y + radius, h.z + radius);
		float t_min = 0.0f;
		float t_max = 1.0f;
		const float p0a[3] = { p0.x, p0.y, p0.z };
		const float da[3] = { d.x, d.y, d.z };
		const float hea[3] = { he.x, he.y, he.z };
		for (int axis = 0; axis < 3; ++axis) {
			if (bs_fabs(da[axis]) <= kSmallNumber) {
				if (p0a[axis] < -hea[axis] || p0a[axis] > hea[axis]) {
					return false;
				}
			} else {
				const float inv = 1.0f / da[axis];
				float t1 = (-hea[axis] - p0a[axis]) * inv;
				float t2 = (hea[axis] - p0a[axis]) * inv;
				if (t1 > t2) {
					const float tmp = t1; t1 = t2; t2 = tmp;
				}
				t_min = bs_max(t_min, t1);
				t_max = bs_min(t_max, t2);
				if (t_min > t_max) {
					return false;
				}
			}
		}

		// 3) Refine exact rounded-box TOI on [t_min, t_max] (handles faces, edges, corners cleanly).
		auto dist_at = [&](float t) -> float {
			const Vec3 pt = p0 + d * t;
			const Vec3 cl = box_closest_point_local(pt, h);
			return (pt - cl).size() - radius;
		};

		float lo = t_min;
		float hi = t_max;
		float f_lo = dist_at(lo);
		bool hit_found = false;
		if (f_lo <= 0.0f) {
			hi = lo;
			hit_found = true;
		} else {
			// Scan small subintervals inside [t_min, t_max] to handle grazing edge crossings.
			constexpr int kSlices = 8;
			float prev_t = lo;
			for (int s = 1; s <= kSlices; ++s) {
				const float cur_t = bs_lerp(lo, t_max, static_cast<float>(s) / static_cast<float>(kSlices));
				const float f_cur = dist_at(cur_t);
				if (f_cur <= 0.0f) {
					lo = prev_t;
					hi = cur_t;
					hit_found = true;
					break;
				}
				prev_t = cur_t;
			}
			if (!hit_found) {
				return false;
			}
			for (int iter = 0; iter < 16; ++iter) {
				const float mid = 0.5f * (lo + hi);
				if (dist_at(mid) <= 0.0f) {
					hi = mid;
				} else {
					lo = mid;
				}
			}
		}

		const float hit_t = bs_clamp(hi, 0.0f, 1.0f);
		const Vec3 pt_hit = p0 + d * hit_t;
		const Vec3 cl_hit = box_closest_point_local(pt_hit, h);
		Vec3 n_local = (pt_hit - cl_hit).get_safe_normal();
		if (n_local.is_zero()) {
			n_local = (-d).get_safe_normal();
		}
		if (Vec3::dot(d, n_local) >= 0.0f) {
			return false;
		}

		const Vec3 n_world = (col.axis_x * n_local.x + col.axis_y * n_local.y + col.axis_z * n_local.z).get_safe_normal();
		const Vec3 impact_world = col.center + col.axis_x * cl_hit.x + col.axis_y * cl_hit.y + col.axis_z * cl_hit.z;
		out_hit.blocking_hit = true;
		out_hit.start_penetrating = false;
		out_hit.time_ratio = hit_t;
		out_hit.penetration_depth = 0.0f;
		out_hit.trace_start = start;
		out_hit.impact_normal = n_world;
		out_hit.normal = n_world;
		out_hit.impact_point = impact_world;
		out_hit.collider_id = col.collider_id;
		out_hit.has_phys_material = col.has_phys_material;
		out_hit.phys_restitution = col.restitution;
		out_hit.phys_friction = col.friction;
		return true;
	}

	int32_t count_ = 0;
	Collider colliders_[kMaxPrimitiveColliders]{};
};

} // namespace ball_simulator
