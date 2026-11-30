#pragma once

#include <cstdint>
#include <vector>

#include "cloth_solver_backend.h"

namespace playforge_cloth {

enum class VertexMaskState : uint8_t {
	FIXED = 0,   // Hard-skinned to animated pose (inv_mass = 0)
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

	// Global defaults (overridable per vertex via ClothData masks).
	bool enable_backstop = true;
	float default_backstop_distance = 0.015f;
	float default_backstop_radius = 0.35f;
	float default_max_distance = 0.0f; // >0 caps excursion from animated pose.

	// Collision.
	bool edge_collision = true;

	// Inertia / teleport.
	float world_inertia = 0.85f;
	float max_move_speed = 12.0f;
	float max_rot_speed_deg = 720.0f;
	float teleport_distance = 1.5f;
	float teleport_angle_deg = 75.0f;
	TeleportMode teleport_mode = TeleportMode::RESET;

	// Proxy mesh auto-reduction.
	// cell_size > 0 welds render vertices into a spatial grid of that size; <= 0 keeps 1:1 welded mesh.
	float reduction_cell_size = 0.0f;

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

struct RenderVertexBinding {
	int32_t proxy_tri = -1; // Index into proxy_triangles (x3)
	int32_t fallback_proxy = 0;
	float bary_u = 1.0f;
	float bary_v = 0.0f;
	float bary_w = 0.0f;
	float normal_offset = 0.0f;
};

struct MeshClothSnapshot {
	std::vector<Vec3> pos;
	std::vector<Vec3> prev_pos;
	std::vector<Vec3> prev_anim_pos;
	Xform prev_sim_root;
	double sim_time = 0.0;
	bool initialized = false;
};

// Concrete Phase 2 Skinned MeshCloth XPBD solver with Proxy Reduction, Dihedral Bend,
// Geodesic LRA, Per-Vertex Backstop/MaxDistance, and Render-to-Proxy Skinmap binding.
class XPBDMeshClothInstance final : public IClothSolverBackend {
public:
	MeshClothParams params;
	ClothSimState state = ClothSimState::SIMULATE;

	// High-res render mesh topology (bind pose, skeleton-local space).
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

	// Reduced proxy mesh topology & skin weights.
	int32_t proxy_vertex_count = 0;
	std::vector<Vec3> proxy_rest_pos;
	std::vector<Vec3> proxy_rest_normal;
	std::vector<int32_t> proxy_triangles; // Flat triples of proxy vertex indices.
	std::vector<VertexSkinWeights> proxy_skin;

	// Per-proxy-vertex paint masks.
	std::vector<VertexMaskState> proxy_state;
	std::vector<float> proxy_max_distance;
	std::vector<float> proxy_backstop_distance;
	std::vector<float> proxy_backstop_radius;
	std::vector<float> proxy_stiffness_scale;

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

	// Skeleton skinning matrices (copied from Skeleton3D on main thread).
	std::vector<Xform> inv_bind_xforms; // Skeleton global rest inverse per bone.
	std::vector<Xform> bone_skin_xforms; // bone_global_pose * inv_bind_xform per bone.

	// Frame transforms & flags.
	Xform root_world;
	Xform anchor_world;
	Xform prev_sim_root;
	bool has_anchor = false;
	bool initialized = false;
	bool culled = false;
	bool teleported_last_step = false;
	double sim_time = 0.0;

	// Colliders in simulation space.
	std::vector<ColliderDesc> colliders;

	const char *backend_name() const override { return "PlayForgeXPBD_SkinnedMeshCloth"; }

	// Builds proxy mesh (with automatic spatial vertex clustering reduction if cell_size > 0),
	// binds high-res render vertices via barycentric + normal-offset skinmap, and generates
	// stretch edges, dihedral bend constraints, and geodesic/euclidean LRA tethers.
	bool configure_mesh(
			const std::vector<Vec3> &p_render_pos,
			const std::vector<Vec3> &p_render_normal,
			const std::vector<int32_t> &p_render_indices,
			const std::vector<VertexSkinWeights> &p_render_skin,
			const std::vector<uint8_t> &p_render_states,
			const std::vector<float> &p_render_max_dist,
			const std::vector<float> &p_render_backstop_dist,
			const std::vector<float> &p_render_stiffness,
			const std::vector<Xform> &p_inv_bind_xforms,
			const MeshClothParams &p_params);

	// Re-apply per-render-vertex paint masks dynamically (e.g. after 3D brush paint or mask import).
	void apply_render_masks(
			const std::vector<uint8_t> &p_render_states,
			const std::vector<float> &p_render_max_dist,
			const std::vector<float> &p_render_backstop_dist,
			const std::vector<float> &p_render_stiffness);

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

private:
	// Maps each render vertex to the proxy vertex it was clustered into (used to re-aggregate masks).
	std::vector<int32_t> render_to_proxy_cluster;

	void _build_proxy_and_bindings(
			const std::vector<uint8_t> &p_render_states,
			const std::vector<float> &p_render_max_dist,
			const std::vector<float> &p_render_backstop_dist,
			const std::vector<float> &p_render_stiffness);
	void _build_constraints();
	void _build_lra_constraints();
	void _apply_inertia_and_teleport(float p_dt, const Xform &p_cur_sim_root, Vec3 &r_root_vel_sim);
	void _solve_edge_constraint(const DistanceConstraint &p_c, float p_inv_dt2);
	void _solve_dihedral_bend(const DihedralBendConstraint &p_b, float p_inv_dt2);
	void _solve_colliders_vertex(int32_t p_idx);
	void _solve_colliders_edge(int32_t p_a, int32_t p_b);
	void _solve_backstop_and_max_distance(int32_t p_idx);
};

} // namespace playforge_cloth
