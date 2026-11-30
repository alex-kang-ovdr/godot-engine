#pragma once

#include <cstdint>
#include <vector>

#include "cloth_solver_backend.h"

namespace playforge_cloth {

enum class VertexMaskState : uint8_t {
	FIXED = 0,   // Hard-skinned / rigidly transformed to animated pose (inv_mass = 0)
	MOVE = 1,    // Dynamically simulated
	INVALID = 2, // Excluded from simulation, hard-skinned
};

struct MeshClothParams {
	int32_t substeps = 2;
	int32_t iterations = 5;

	float gravity = 9.8f;
	Vec3 gravity_dir = Vec3(0.0f, -1.0f, 0.0f);
	float damping = 3.0f;
	float particle_radius = 0.015f;

	// XPBD constraint stiffness (0..1).
	float stretch_stiffness = 0.98f;
	float bend_stiffness = 0.55f; // True dihedral bend stiffness.
	float pose_stiffness = 0.05f;
	float lra_max_ratio = 1.03f;  // Geodesic LRA tether ratio.
	bool use_geodesic_lra = true;

	// Global defaults (overridable per vertex via ClothData masks / Vertex Colors).
	bool enable_backstop = true;
	float default_backstop_distance = 0.015f;
	float default_backstop_radius = 0.35f;
	float default_max_distance = 0.0f; // >0 caps excursion from animated pose.

	// Bidirectional normal distance limits (EzCloth ClothDistanceSpring parity; < 0 disables).
	float min_normal_distance = -1.0f; // Max inward travel along -anim_normal.
	float max_normal_distance = -1.0f; // Max outward travel along +anim_normal.

	// Collision & contact friction (EzCloth Solve1Contacts + Collidable surface velocity).
	bool edge_collision = true;
	float contact_friction = 0.0f; // 0..1 tangential friction with collider surface velocity.

	// Inertia / 2-point ramp Motion Transfer (EzCloth ApplyTransferMotion) / Teleport.
	float world_inertia = 0.85f;
	float max_move_speed = 12.0f;
	float max_rot_speed_deg = 720.0f;
	bool use_transfer_motion_ramp = false;
	float min_trans_speed = 1.0f;
	float max_trans_speed = 12.0f;
	float min_trans_blend = 0.0f;
	float max_trans_blend = 0.85f;
	float min_rot_speed_deg = 45.0f;
	float max_rot_speed_deg_ramp = 540.0f;
	float min_rot_blend = 0.0f;
	float max_rot_blend = 0.85f;
	int32_t reference_bone_index = -1; // Optional SkeletalMesh bone (e.g. Hips) for motion transfer.

	float teleport_distance = 1.5f;
	float teleport_angle_deg = 75.0f;
	TeleportMode teleport_mode = TeleportMode::RESET;

	// Variable timestep fixup (EzCloth FixupVariableTimeStep; <= 0 disables).
	float max_fixup_dt = 0.033333f;

	// Proxy mesh auto-reduction & Static/Skeletal topology helpers.
	// cell_size > 0 welds render vertices into a spatial grid of that size; <= 0 welds UV seams within seam_weld_epsilon.
	float reduction_cell_size = 0.0f;
	float seam_weld_epsilon = 0.0005f;
	bool auto_bind_floating_islands = true;

	// Stitch constraints for double-layer cloth / seam sewing (EzCloth ClothStitchSpring).
	float stitch_overlap_distance = 0.0f; // > 0 builds stitch links between non-adjacent nearby vertices.
	float stitch_allowed_distance = 0.005f;
	float stitch_stiffness = 0.85f;

	// Culling.
	float cull_distance = 35.0f;
};

struct VertexSkinWeights {
	int32_t bone[4] = { 0, 0, 0, 0 };
	float weight[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
	bool has_skin = false;
};

struct DihedralBendConstraint {
	int32_t p0 = 0; // Shared edge vertex 0
	int32_t p1 = 0; // Shared edge vertex 1
	int32_t p2 = 0; // Opposite vertex in triangle A
	int32_t p3 = 0; // Opposite vertex in triangle B
	float rest_angle = 0.0f;
	float compliance = 0.0f;
};

struct StitchConstraint {
	int32_t a = 0;
	int32_t b = 0;
	float allowed_distance = 0.005f;
	float compliance = 0.0f;
};

struct TriFrame {
	Vec3 origin;
	Vec3 tangent;
	Vec3 bitangent;
	Vec3 normal;
	bool valid = false;

	Vec3 to_local(const Vec3 &p) const {
		const Vec3 d = p - origin;
		return Vec3(dot(d, tangent), dot(d, bitangent), dot(d, normal));
	}

	Vec3 dir_to_local(const Vec3 &v) const {
		return Vec3(dot(v, tangent), dot(v, bitangent), dot(v, normal));
	}

	Vec3 to_world(const Vec3 &lp) const {
		return origin + tangent * lp.x + bitangent * lp.y + normal * lp.z;
	}

	Vec3 dir_to_world(const Vec3 &lv) const {
		return tangent * lv.x + bitangent * lv.y + normal * lv.z;
	}
};

struct FloatingIslandBinding {
	int32_t proxy_idx = -1;
	int32_t host_tri = -1;
	Vec3 local_pos;
};

struct RenderVertexBinding {
	int32_t proxy_tri = -1; // Index into proxy_triangles (x3)
	int32_t fallback_proxy = 0;
	float bary_u = 1.0f;
	float bary_v = 0.0f;
	float bary_w = 0.0f;
	float normal_offset = 0.0f;
};

// Multi-triangle (up to 4) Sim-Section -> Display-Section deformation binding
// (completes EzCloth422 UClothDeformationSetup for both StaticMesh and SkeletalMesh).
struct MultiTriVertexBinding {
	int32_t count = 0;
	int32_t tri[4] = { -1, -1, -1, -1 };
	float weight[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
	Vec3 local_pos[4];
	Vec3 local_normal[4];
};

struct DeformedSurfaceTarget {
	int32_t target_id = 0;
	int32_t vertex_count = 0;
	std::vector<Vec3> rest_pos;
	std::vector<Vec3> rest_normal;
	std::vector<int32_t> indices;
	std::vector<VertexSkinWeights> skin;
	std::vector<MultiTriVertexBinding> bindings;
	std::vector<Vec3> out_pos;
	std::vector<Vec3> out_normal;
	Vec3 aabb_min;
	Vec3 aabb_max;
	float explode_offset = 0.0f;
	bool allow_skin_fallback = false;
};

struct MeshClothSnapshot {
	std::vector<Vec3> pos;
	std::vector<Vec3> prev_pos;
	std::vector<Vec3> prev_anim_pos;
	Xform prev_sim_root;
	Xform prev_motion_root;
	double sim_time = 0.0;
	bool initialized = false;
};

// Unified StaticMesh + SkeletalMesh XPBD Cloth solver:
// Proxy Reduction, UV-Seam Welding, Floating Island Auto-Bind, Multi-Triangle Sim->Display Deformation,
// Stitch Constraints, Dihedral Bend, Geodesic LRA, Backstop/Normal Limits, TransferMotion Ramp & Friction.
class XPBDMeshClothInstance final : public IClothSolverBackend {
public:
	MeshClothParams params;
	ClothSimState state = ClothSimState::SIMULATE;

	// High-res render mesh topology (bind/rest pose, mesh/skeleton-local space).
	int32_t render_vertex_count = 0;
	std::vector<Vec3> render_rest_pos;
	std::vector<Vec3> render_rest_normal;
	std::vector<int32_t> render_indices;
	std::vector<VertexSkinWeights> render_skin;

	// Render-to-proxy binding & deformed render outputs (mesh/skeleton-local space).
	std::vector<RenderVertexBinding> render_bindings;
	std::vector<Vec3> render_out_pos;
	std::vector<Vec3> render_out_normal;
	Vec3 render_aabb_min;
	Vec3 render_aabb_max;

	// Reduced / seam-welded proxy mesh topology & skin weights.
	int32_t proxy_vertex_count = 0;
	std::vector<Vec3> proxy_rest_pos;
	std::vector<Vec3> proxy_rest_normal;
	std::vector<int32_t> proxy_triangles; // Flat triples of proxy vertex indices.
	std::vector<TriFrame> proxy_rest_frames;
	std::vector<VertexSkinWeights> proxy_skin;

	// Per-proxy-vertex paint / vertex-color masks.
	std::vector<VertexMaskState> proxy_state;
	std::vector<float> proxy_max_distance;
	std::vector<float> proxy_backstop_distance;
	std::vector<float> proxy_backstop_radius;
	std::vector<float> proxy_stiffness_scale;
	std::vector<float> proxy_stitch_weight;
	std::vector<uint8_t> proxy_is_floating_island;
	std::vector<FloatingIslandBinding> floating_island_bindings;

	// Per-proxy-vertex simulation state (simulation space = anchor^-1 * world).
	std::vector<Vec3> pos;
	std::vector<Vec3> prev_pos;
	std::vector<Vec3> anim_pos;
	std::vector<Vec3> prev_anim_pos;
	std::vector<Vec3> anim_normal;
	std::vector<float> inv_mass;
	std::vector<float> geodesic_depth; // 0 at FIXED, normalized 0..1 away from FIXED.

	// XPBD Constraints.
	std::vector<DistanceConstraint> edge_constraints;
	std::vector<DihedralBendConstraint> bend_constraints;
	std::vector<LRAConstraint> lra_constraints;
	std::vector<StitchConstraint> stitch_constraints;

	// Attached DEFORMED_BY_SIM display surfaces driven by this simulation mesh.
	std::vector<DeformedSurfaceTarget> deformed_targets;
	int32_t next_deformed_target_id = 1;

	// Skeleton skinning matrices (copied from Skeleton3D + optional Skin on main thread).
	std::vector<Xform> inv_bind_xforms; // Inverse bind pose per bone.
	std::vector<Xform> bone_skin_xforms; // bone_global_pose * inv_bind_xform per bone.

	// Frame transforms & flags.
	Xform root_world;
	Xform motion_root_world; // Usually root_world, or reference bone world transform for SkeletalMesh.
	Xform anchor_world;
	Xform prev_sim_root;
	Xform prev_motion_root;
	bool has_anchor = false;
	bool initialized = false;
	bool culled = false;
	bool teleported_last_step = false;
	double sim_time = 0.0;

	// Colliders in simulation space.
	std::vector<ColliderDesc> colliders;

	const char *backend_name() const override { return "PlayForgeXPBD_UnifiedMeshCloth"; }

	bool configure_mesh(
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
			const MeshClothParams &p_params);

	void apply_render_masks(
			const std::vector<uint8_t> &p_render_states,
			const std::vector<float> &p_render_max_dist,
			const std::vector<float> &p_render_backstop_dist,
			const std::vector<float> &p_render_stiffness,
			const std::vector<float> &p_render_stitch_weights = {});

	void update_params(const MeshClothParams &p_params);

	// Attach a separate Display surface (DEFORMED_BY_SIM) driven by multi-triangle local frames.
	int32_t attach_deformed_surface(
			const std::vector<Vec3> &p_pos,
			const std::vector<Vec3> &p_normal,
			const std::vector<int32_t> &p_indices,
			const std::vector<VertexSkinWeights> &p_skin,
			int32_t p_max_tris_per_vert = 4,
			float p_influence_radius = 0.25f,
			bool p_allow_skin_fallback = false);
	void clear_deformed_surfaces();
	bool set_deformed_surface_explode(int32_t p_target_id, float p_explode_offset);
	const DeformedSurfaceTarget *find_deformed_surface(int32_t p_target_id) const;

	void evaluate_skinned_anim_pose();
	void reset() override;
	void step(float p_dt, const WindParams &p_wind) override;
	void reconstruct_render_mesh();

	MeshClothSnapshot capture_snapshot() const;
	bool restore_snapshot(const MeshClothSnapshot &p_snap);

	// Verification diagnostics.
	float compute_max_edge_stretch_ratio() const;
	float compute_max_lra_stretch_ratio() const;
	float compute_mean_dihedral_angle_deg() const;
	float compute_max_collider_penetration() const;
	float compute_max_stitch_distance() const;
	int32_t get_floating_island_vertex_count() const { return static_cast<int32_t>(floating_island_bindings.size()); }

private:
	std::vector<int32_t> render_to_proxy_cluster;

	static TriFrame _compute_tri_frame(const Vec3 &a, const Vec3 &b, const Vec3 &c);
	void _build_proxy_and_bindings(
			const std::vector<uint8_t> &p_render_states,
			const std::vector<float> &p_render_max_dist,
			const std::vector<float> &p_render_backstop_dist,
			const std::vector<float> &p_render_stiffness,
			const std::vector<float> &p_render_stitch_weights);
	void _build_constraints();
	void _build_floating_islands();
	void _build_lra_constraints();
	void _build_stitch_constraints();
	void _update_floating_island_positions();
	void _reconstruct_deformed_targets(const std::vector<Vec3> &p_proxy_local, const std::vector<TriFrame> &p_cur_frames);
	void _apply_inertia_and_teleport(float p_dt, const Xform &p_cur_sim_root, const Xform &p_cur_motion_root, Vec3 &r_root_vel_sim);
	void _solve_edge_constraint(const DistanceConstraint &p_c, float p_inv_dt2);
	void _solve_dihedral_bend(const DihedralBendConstraint &p_b, float p_inv_dt2);
	void _solve_stitch_constraint(const StitchConstraint &p_s, float p_inv_dt2);
	void _solve_colliders_vertex(int32_t p_idx, float p_sub_dt, bool p_apply_friction);
	void _solve_colliders_edge(int32_t p_a, int32_t p_b);
	void _solve_backstop_and_max_distance(int32_t p_idx);
};

} // namespace playforge_cloth
