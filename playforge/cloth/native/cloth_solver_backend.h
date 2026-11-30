#pragma once

#include <cmath>
#include <cstdint>
#include <vector>

namespace playforge_cloth {

// Lightweight engine-agnostic math primitives so IClothSolverBackend stays decoupled
// from Godot types and can later host Jolt / Havok / XPBD adapters cleanly.
struct Vec3 {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;

	Vec3() = default;
	Vec3(float p_x, float p_y, float p_z) : x(p_x), y(p_y), z(p_z) {}

	Vec3 operator+(const Vec3 &o) const { return Vec3(x + o.x, y + o.y, z + o.z); }
	Vec3 operator-(const Vec3 &o) const { return Vec3(x - o.x, y - o.y, z - o.z); }
	Vec3 operator-() const { return Vec3(-x, -y, -z); }
	Vec3 operator*(float s) const { return Vec3(x * s, y * s, z * s); }
	Vec3 operator/(float s) const { return Vec3(x / s, y / s, z / s); }
	Vec3 &operator+=(const Vec3 &o) { x += o.x; y += o.y; z += o.z; return *this; }
	Vec3 &operator-=(const Vec3 &o) { x -= o.x; y -= o.y; z -= o.z; return *this; }
	Vec3 &operator*=(float s) { x *= s; y *= s; z *= s; return *this; }
	Vec3 &operator/=(float s) { x /= s; y /= s; z /= s; return *this; }

	float length_sq() const { return x * x + y * y + z * z; }
	float length() const { return std::sqrt(length_sq()); }
	Vec3 normalized() const {
		const float l = length();
		return l > 1e-7f ? Vec3(x / l, y / l, z / l) : Vec3(0.0f, 0.0f, 0.0f);
	}
};

inline float dot(const Vec3 &a, const Vec3 &b) {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

inline Vec3 cross(const Vec3 &a, const Vec3 &b) {
	return Vec3(
			a.y * b.z - a.z * b.y,
			a.z * b.x - a.x * b.z,
			a.x * b.y - a.y * b.x);
}

struct Quat {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
	float w = 1.0f;

	Quat() = default;
	Quat(float p_x, float p_y, float p_z, float p_w) : x(p_x), y(p_y), z(p_z), w(p_w) {}

	Quat normalized() const {
		const float l = std::sqrt(x * x + y * y + z * z + w * w);
		return l > 1e-7f ? Quat(x / l, y / l, z / l, w / l) : Quat();
	}

	Quat inverse() const {
		return Quat(-x, -y, -z, w);
	}

	Quat operator*(const Quat &q) const {
		return Quat(
				w * q.x + x * q.w + y * q.z - z * q.y,
				w * q.y - x * q.z + y * q.w + z * q.x,
				w * q.z + x * q.y - y * q.x + z * q.w,
				w * q.w - x * q.x - y * q.y - z * q.z);
	}

	Vec3 rotate(const Vec3 &v) const {
		const Vec3 u(x, y, z);
		const Vec3 t = cross(u, v) * 2.0f;
		return v + t * w + cross(u, t);
	}

	float angle() const {
		const float clamped_w = std::fmax(-1.0f, std::fmin(1.0f, std::fabs(w)));
		return 2.0f * std::acos(clamped_w);
	}

	static Quat from_axis_angle(const Vec3 &axis, float rad) {
		const float half = rad * 0.5f;
		const float s = std::sin(half);
		return Quat(axis.x * s, axis.y * s, axis.z * s, std::cos(half)).normalized();
	}

	static Quat from_to(const Vec3 &from, const Vec3 &to) {
		const Vec3 a = from.normalized();
		const Vec3 b = to.normalized();
		const float d = dot(a, b);
		if (d >= 0.999999f) {
			return Quat();
		}
		if (d <= -0.999999f) {
			Vec3 ortho = cross(Vec3(1.0f, 0.0f, 0.0f), a);
			if (ortho.length_sq() < 1e-5f) {
				ortho = cross(Vec3(0.0f, 1.0f, 0.0f), a);
			}
			return from_axis_angle(ortho.normalized(), 3.1415926535f);
		}
		const Vec3 c = cross(a, b);
		return Quat(c.x, c.y, c.z, 1.0f + d).normalized();
	}
};

struct Xform {
	Vec3 origin;
	Quat rot;

	Xform() = default;
	Xform(const Vec3 &p_o, const Quat &p_r) : origin(p_o), rot(p_r) {}

	Vec3 xform(const Vec3 &p) const {
		return origin + rot.rotate(p);
	}

	Vec3 xform_inv(const Vec3 &p) const {
		return rot.inverse().rotate(p - origin);
	}

	Xform inverse() const {
		const Quat inv_r = rot.inverse();
		return Xform(inv_r.rotate(-origin), inv_r);
	}

	Xform operator*(const Xform &o) const {
		return Xform(origin + rot.rotate(o.origin), (rot * o.rot).normalized());
	}
};

enum class ColliderType : int32_t {
	SPHERE = 0,
	TAPERED_CAPSULE = 1,
	PLANE = 2,
};

enum class TeleportMode : int32_t {
	RESET = 0,
	KEEP = 1,
};

enum class ClothSimState : int32_t {
	SIMULATE = 0,
	SKIN_ONLY = 1,
};

struct ColliderDesc {
	ColliderType type = ColliderType::SPHERE;
	Vec3 p0;
	Vec3 p1; // For capsule: tail point; for plane: unit normal.
	float r0 = 0.1f;
	float r1 = 0.1f; // Tapered capsule tail radius.
	bool inside = false;
	int32_t bone_index = -1; // Optional skeleton bone index (-1 = world space).
	Vec3 local_p0;
	Vec3 local_p1;
	float friction = -1.0f; // < 0 uses instance params.contact_friction; 0..1 overrides per collider.

	// Previous simulation-space state for collider surface velocity & tangential friction.
	Vec3 prev_p0;
	Vec3 prev_p1;
	Vec3 linear_vel;
	Vec3 angular_vel;
	bool has_prev = false;
};

struct WindParams {
	Vec3 direction = Vec3(1.0f, 0.0f, 0.0f);
	float speed = 0.0f;
	float turbulence = 0.25f;
	float frequency = 1.5f;
	float moving_wind_factor = 0.35f;
};

struct BoneClothParams {
	int32_t substeps = 2;
	int32_t iterations = 4;

	float gravity = 9.8f;
	Vec3 gravity_dir = Vec3(0.0f, -1.0f, 0.0f);
	float damping = 3.5f; // Exponential velocity damping per second.
	float particle_radius = 0.025f;

	// XPBD constraint stiffness (0..1) mapped to compliance.
	float structural_stiffness = 1.0f;
	float lateral_stiffness = 0.85f;
	float shear_stiffness = 0.55f;
	float bend_stiffness = 0.35f;
	float pose_stiffness = 0.15f; // Soft pull toward animated pose.
	float lra_max_ratio = 1.03f;  // Tether upper stretch ratio.

	// Backstop & cone limit.
	bool enable_backstop = true;
	float backstop_distance = 0.02f; // Max inward travel behind anim pose normal.
	float backstop_radius = 0.35f;   // Barrier sphere radius.
	float max_distance = 0.0f;       // >0 caps max excursion from anim pose (scaled by depth).
	float cone_angle_deg = 0.0f;     // >0 caps cone angle per bone segment from anim dir.

	// Collision options.
	bool edge_collision = true;

	// Inertia / teleport.
	float world_inertia = 0.85f; // 0 = pure local, 1 = full world inertia.
	float max_move_speed = 12.0f;
	float max_rot_speed_deg = 720.0f;
	float teleport_distance = 1.5f;
	float teleport_angle_deg = 75.0f;
	TeleportMode teleport_mode = TeleportMode::RESET;

	// Topology.
	bool wrap_loop = false;       // Connect last chain back to chain 0 (e.g. skirts).
	float end_bone_length = 0.15f;

	// Culling.
	float cull_distance = 35.0f;
};

struct BoneChainTopology {
	std::vector<int32_t> bone_indices;
	std::vector<Vec3> local_axes;        // Forward unit axis in each bone's local space.
	std::vector<float> segment_lengths;  // Length of each bone segment.
	int32_t parent_of_root = -1;         // Parent bone index of bone_indices[0], or -1.
};

struct DistanceConstraint {
	int32_t a = 0;
	int32_t b = 0;
	float rest_length = 0.0f;
	float compliance = 0.0f;
	uint8_t kind = 0; // 0=structural, 1=lateral, 2=shear, 3=bend
};

struct LRAConstraint {
	int32_t root_idx = 0;
	int32_t particle_idx = 0;
	float max_length = 0.0f;
};

struct ClothSnapshot {
	std::vector<Vec3> pos;
	std::vector<Vec3> prev_pos;
	std::vector<Vec3> prev_anim_pos;
	Xform prev_sim_root;
	double sim_time = 0.0;
	bool initialized = false;
};

// Backend-agnostic solver interface (Phase 1: XPBD BoneCloth; Phase 2+: MeshCloth / Jolt / Havok).
class IClothSolverBackend {
public:
	virtual ~IClothSolverBackend() = default;
	virtual const char *backend_name() const = 0;
	virtual void reset() = 0;
	virtual void step(float p_dt, const WindParams &p_wind) = 0;
};

// Concrete Phase 1 XPBD BoneCloth solver instance.
class XPBDBoneClothInstance final : public IClothSolverBackend {
public:
	BoneClothParams params;
	ClothSimState state = ClothSimState::SIMULATE;

	// Chains & particle mapping.
	std::vector<BoneChainTopology> chains;
	std::vector<int32_t> chain_particle_offsets; // Start index in `pos` for each chain.
	int32_t particle_count = 0;

	// Per-particle state (in simulation space = anchor^-1 * world).
	std::vector<Vec3> pos;
	std::vector<Vec3> prev_pos;
	std::vector<Vec3> anim_pos;
	std::vector<Vec3> prev_anim_pos;
	std::vector<Vec3> anim_normal;
	std::vector<float> inv_mass;
	std::vector<float> depth_ratio; // 0 at root, 1 at chain tip.

	// Constraints.
	std::vector<DistanceConstraint> constraints;
	std::vector<LRAConstraint> lra_constraints;
	std::vector<int32_t> lateral_edge_a;
	std::vector<int32_t> lateral_edge_b;

	// Per-frame inputs written on main thread before worker dispatch.
	Xform root_world;
	Xform anchor_world;
	Xform prev_sim_root;
	bool has_anchor = false;
	bool initialized = false;
	bool culled = false;
	bool teleported_last_step = false;
	double sim_time = 0.0;

	// Per-bone animated local pose & parent global rotations (skeleton local space) for exact output writeback.
	std::vector<Quat> chain_root_parent_global_rot; // Size = chains.size()
	std::vector<Quat> anim_bone_local_rot;          // Flat across all chain bones
	std::vector<Quat> out_bone_local_rot;           // Flat across all chain bones
	std::vector<int32_t> chain_bone_offsets;

	// Colliders in simulation space for current step.
	std::vector<ColliderDesc> colliders;

	const char *backend_name() const override { return "PlayForgeXPBD_BoneCloth"; }

	void configure_topology(const std::vector<BoneChainTopology> &p_chains, const BoneClothParams &p_params);
	void build_rest_constraints_from_anim_pose();
	void reset() override;
	void step(float p_dt, const WindParams &p_wind) override;

	ClothSnapshot capture_snapshot() const;
	bool restore_snapshot(const ClothSnapshot &p_snap);

	// Diagnostics for verification tests.
	float compute_max_lateral_stretch_ratio() const;
	float compute_max_collider_penetration() const;

private:
	void _apply_inertia_and_teleport(float p_dt, const Xform &p_cur_sim_root, Vec3 &r_root_vel_sim);
	void _solve_distance_constraint(const DistanceConstraint &p_c, float p_inv_dt2);
	void _solve_colliders_vertex(int32_t p_idx);
	void _solve_colliders_edge(int32_t p_a, int32_t p_b);
	void _solve_backstop_and_max_distance(int32_t p_idx);
	void _solve_cone_limit(int32_t p_chain_idx);
	void _project_bone_lengths();
	void _compute_output_rotations();
};

} // namespace playforge_cloth
