#include "playforge_cloth_world.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <limits>

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/skin.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>

using namespace godot;
using namespace playforge_cloth;

namespace {

inline Vec3 to_pc(const Vector3 &v) {
	return Vec3(static_cast<float>(v.x), static_cast<float>(v.y), static_cast<float>(v.z));
}

inline Vector3 to_gd(const Vec3 &v) {
	return Vector3(v.x, v.y, v.z);
}

inline Quat to_pc(const Quaternion &q) {
	return Quat(static_cast<float>(q.x), static_cast<float>(q.y), static_cast<float>(q.z), static_cast<float>(q.w)).normalized();
}

inline Quaternion to_gd(const Quat &q) {
	return Quaternion(q.x, q.y, q.z, q.w).normalized();
}

inline Xform to_pc(const Transform3D &t) {
	return Xform(to_pc(t.origin), to_pc(t.basis.get_rotation_quaternion()));
}

inline uint32_t encode_octahedron_normal(const Vec3 &p_n) {
	const float denom = std::fabs(p_n.x) + std::fabs(p_n.y) + std::fabs(p_n.z);
	Vec3 n = denom > 1e-7f ? (p_n / denom) : Vec3(0.0f, 1.0f, 0.0f);
	float ox, oy;
	if (n.z >= 0.0f) {
		ox = n.x;
		oy = n.y;
	} else {
		ox = (1.0f - std::fabs(n.y)) * (n.x >= 0.0f ? 1.0f : -1.0f);
		oy = (1.0f - std::fabs(n.x)) * (n.y >= 0.0f ? 1.0f : -1.0f);
	}
	ox = std::fmax(0.0f, std::fmin(1.0f, ox * 0.5f + 0.5f));
	oy = std::fmax(0.0f, std::fmin(1.0f, oy * 0.5f + 0.5f));
	const uint32_t ux = static_cast<uint32_t>(std::fmax(0.0f, std::fmin(65535.0f, ox * 65535.0f)));
	const uint32_t uy = static_cast<uint32_t>(std::fmax(0.0f, std::fmin(65535.0f, oy * 65535.0f)));
	return (ux & 0xFFFFu) | ((uy & 0xFFFFu) << 16);
}

void parse_bone_cloth_params(const Dictionary &p_dict, BoneClothParams &r_params) {
	if (p_dict.has("substeps")) { r_params.substeps = static_cast<int32_t>(p_dict["substeps"]); }
	if (p_dict.has("iterations")) { r_params.iterations = static_cast<int32_t>(p_dict["iterations"]); }
	if (p_dict.has("gravity")) { r_params.gravity = static_cast<float>(double(p_dict["gravity"])); }
	if (p_dict.has("gravity_dir")) { r_params.gravity_dir = to_pc(Vector3(p_dict["gravity_dir"])); }
	if (p_dict.has("damping")) { r_params.damping = static_cast<float>(double(p_dict["damping"])); }
	if (p_dict.has("particle_radius")) { r_params.particle_radius = static_cast<float>(double(p_dict["particle_radius"])); }
	if (p_dict.has("structural_stiffness")) { r_params.structural_stiffness = static_cast<float>(double(p_dict["structural_stiffness"])); }
	if (p_dict.has("lateral_stiffness")) { r_params.lateral_stiffness = static_cast<float>(double(p_dict["lateral_stiffness"])); }
	if (p_dict.has("shear_stiffness")) { r_params.shear_stiffness = static_cast<float>(double(p_dict["shear_stiffness"])); }
	if (p_dict.has("bend_stiffness")) { r_params.bend_stiffness = static_cast<float>(double(p_dict["bend_stiffness"])); }
	if (p_dict.has("pose_stiffness")) { r_params.pose_stiffness = static_cast<float>(double(p_dict["pose_stiffness"])); }
	if (p_dict.has("lra_max_ratio")) { r_params.lra_max_ratio = static_cast<float>(double(p_dict["lra_max_ratio"])); }
	if (p_dict.has("enable_backstop")) { r_params.enable_backstop = bool(p_dict["enable_backstop"]); }
	if (p_dict.has("backstop_distance")) { r_params.backstop_distance = static_cast<float>(double(p_dict["backstop_distance"])); }
	if (p_dict.has("backstop_radius")) { r_params.backstop_radius = static_cast<float>(double(p_dict["backstop_radius"])); }
	if (p_dict.has("max_distance")) { r_params.max_distance = static_cast<float>(double(p_dict["max_distance"])); }
	if (p_dict.has("cone_angle_deg")) { r_params.cone_angle_deg = static_cast<float>(double(p_dict["cone_angle_deg"])); }
	if (p_dict.has("edge_collision")) { r_params.edge_collision = bool(p_dict["edge_collision"]); }
	if (p_dict.has("world_inertia")) { r_params.world_inertia = static_cast<float>(double(p_dict["world_inertia"])); }
	if (p_dict.has("max_move_speed")) { r_params.max_move_speed = static_cast<float>(double(p_dict["max_move_speed"])); }
	if (p_dict.has("max_rot_speed_deg")) { r_params.max_rot_speed_deg = static_cast<float>(double(p_dict["max_rot_speed_deg"])); }
	if (p_dict.has("teleport_distance")) { r_params.teleport_distance = static_cast<float>(double(p_dict["teleport_distance"])); }
	if (p_dict.has("teleport_angle_deg")) { r_params.teleport_angle_deg = static_cast<float>(double(p_dict["teleport_angle_deg"])); }
	if (p_dict.has("teleport_mode")) {
		r_params.teleport_mode = (static_cast<int32_t>(p_dict["teleport_mode"]) == 1) ? TeleportMode::KEEP : TeleportMode::RESET;
	}
	if (p_dict.has("wrap_loop")) { r_params.wrap_loop = bool(p_dict["wrap_loop"]); }
	if (p_dict.has("end_bone_length")) { r_params.end_bone_length = static_cast<float>(double(p_dict["end_bone_length"])); }
	if (p_dict.has("cull_distance")) { r_params.cull_distance = static_cast<float>(double(p_dict["cull_distance"])); }
}

void parse_mesh_cloth_params(const Dictionary &p_dict, MeshClothParams &r_params) {
	if (p_dict.has("substeps")) { r_params.substeps = static_cast<int32_t>(p_dict["substeps"]); }
	if (p_dict.has("iterations")) { r_params.iterations = static_cast<int32_t>(p_dict["iterations"]); }
	if (p_dict.has("gravity")) { r_params.gravity = static_cast<float>(double(p_dict["gravity"])); }
	if (p_dict.has("gravity_dir")) { r_params.gravity_dir = to_pc(Vector3(p_dict["gravity_dir"])); }
	if (p_dict.has("damping")) { r_params.damping = static_cast<float>(double(p_dict["damping"])); }
	if (p_dict.has("particle_radius")) { r_params.particle_radius = static_cast<float>(double(p_dict["particle_radius"])); }
	if (p_dict.has("stretch_stiffness")) { r_params.stretch_stiffness = static_cast<float>(double(p_dict["stretch_stiffness"])); }
	if (p_dict.has("bend_stiffness")) { r_params.bend_stiffness = static_cast<float>(double(p_dict["bend_stiffness"])); }
	if (p_dict.has("pose_stiffness")) { r_params.pose_stiffness = static_cast<float>(double(p_dict["pose_stiffness"])); }
	if (p_dict.has("lra_max_ratio")) { r_params.lra_max_ratio = static_cast<float>(double(p_dict["lra_max_ratio"])); }
	if (p_dict.has("use_geodesic_lra")) { r_params.use_geodesic_lra = bool(p_dict["use_geodesic_lra"]); }
	if (p_dict.has("enable_backstop")) { r_params.enable_backstop = bool(p_dict["enable_backstop"]); }
	if (p_dict.has("backstop_distance")) { r_params.default_backstop_distance = static_cast<float>(double(p_dict["backstop_distance"])); }
	if (p_dict.has("backstop_radius")) { r_params.default_backstop_radius = static_cast<float>(double(p_dict["backstop_radius"])); }
	if (p_dict.has("max_distance")) { r_params.default_max_distance = static_cast<float>(double(p_dict["max_distance"])); }
	if (p_dict.has("min_normal_distance")) { r_params.min_normal_distance = static_cast<float>(double(p_dict["min_normal_distance"])); }
	if (p_dict.has("max_normal_distance")) { r_params.max_normal_distance = static_cast<float>(double(p_dict["max_normal_distance"])); }
	if (p_dict.has("edge_collision")) { r_params.edge_collision = bool(p_dict["edge_collision"]); }
	if (p_dict.has("contact_friction")) { r_params.contact_friction = static_cast<float>(double(p_dict["contact_friction"])); }
	if (p_dict.has("world_inertia")) { r_params.world_inertia = static_cast<float>(double(p_dict["world_inertia"])); }
	if (p_dict.has("max_move_speed")) { r_params.max_move_speed = static_cast<float>(double(p_dict["max_move_speed"])); }
	if (p_dict.has("max_rot_speed_deg")) { r_params.max_rot_speed_deg = static_cast<float>(double(p_dict["max_rot_speed_deg"])); }
	if (p_dict.has("use_transfer_motion_ramp")) { r_params.use_transfer_motion_ramp = bool(p_dict["use_transfer_motion_ramp"]); }
	if (p_dict.has("min_trans_speed")) { r_params.min_trans_speed = static_cast<float>(double(p_dict["min_trans_speed"])); }
	if (p_dict.has("max_trans_speed")) { r_params.max_trans_speed = static_cast<float>(double(p_dict["max_trans_speed"])); }
	if (p_dict.has("min_trans_blend")) { r_params.min_trans_blend = static_cast<float>(double(p_dict["min_trans_blend"])); }
	if (p_dict.has("max_trans_blend")) { r_params.max_trans_blend = static_cast<float>(double(p_dict["max_trans_blend"])); }
	if (p_dict.has("min_rot_speed_deg")) { r_params.min_rot_speed_deg = static_cast<float>(double(p_dict["min_rot_speed_deg"])); }
	if (p_dict.has("max_rot_speed_deg_ramp")) { r_params.max_rot_speed_deg_ramp = static_cast<float>(double(p_dict["max_rot_speed_deg_ramp"])); }
	if (p_dict.has("min_rot_blend")) { r_params.min_rot_blend = static_cast<float>(double(p_dict["min_rot_blend"])); }
	if (p_dict.has("max_rot_blend")) { r_params.max_rot_blend = static_cast<float>(double(p_dict["max_rot_blend"])); }
	if (p_dict.has("reference_bone_index")) { r_params.reference_bone_index = static_cast<int32_t>(p_dict["reference_bone_index"]); }
	if (p_dict.has("teleport_distance")) { r_params.teleport_distance = static_cast<float>(double(p_dict["teleport_distance"])); }
	if (p_dict.has("teleport_angle_deg")) { r_params.teleport_angle_deg = static_cast<float>(double(p_dict["teleport_angle_deg"])); }
	if (p_dict.has("teleport_mode")) {
		r_params.teleport_mode = (static_cast<int32_t>(p_dict["teleport_mode"]) == 1) ? TeleportMode::KEEP : TeleportMode::RESET;
	}
	if (p_dict.has("max_fixup_dt")) { r_params.max_fixup_dt = static_cast<float>(double(p_dict["max_fixup_dt"])); }
	if (p_dict.has("reduction_cell_size")) { r_params.reduction_cell_size = static_cast<float>(double(p_dict["reduction_cell_size"])); }
	if (p_dict.has("seam_weld_epsilon")) { r_params.seam_weld_epsilon = static_cast<float>(double(p_dict["seam_weld_epsilon"])); }
	if (p_dict.has("auto_bind_floating_islands")) { r_params.auto_bind_floating_islands = bool(p_dict["auto_bind_floating_islands"]); }
	if (p_dict.has("stitch_overlap_distance")) { r_params.stitch_overlap_distance = static_cast<float>(double(p_dict["stitch_overlap_distance"])); }
	if (p_dict.has("stitch_allowed_distance")) { r_params.stitch_allowed_distance = static_cast<float>(double(p_dict["stitch_allowed_distance"])); }
	if (p_dict.has("stitch_stiffness")) { r_params.stitch_stiffness = static_cast<float>(double(p_dict["stitch_stiffness"])); }
	if (p_dict.has("cull_distance")) { r_params.cull_distance = static_cast<float>(double(p_dict["cull_distance"])); }
}

void parse_collider_array(const Array &p_colliders, std::vector<ColliderDesc> &r_out, bool p_preserve_prev) {
	std::vector<ColliderDesc> old_copy;
	if (p_preserve_prev) {
		old_copy = r_out;
	}
	r_out.clear();
	r_out.reserve(static_cast<size_t>(p_colliders.size()));
	for (int32_t i = 0; i < p_colliders.size(); ++i) {
		const Dictionary d = p_colliders[i];
		ColliderDesc col;
		const int32_t t = d.has("type") ? static_cast<int32_t>(d["type"]) : 0;
		col.type = (t == 1) ? ColliderType::TAPERED_CAPSULE : ((t == 2) ? ColliderType::PLANE : ColliderType::SPHERE);
		col.local_p0 = d.has("p0") ? to_pc(Vector3(d["p0"])) : Vec3();
		col.local_p1 = d.has("p1") ? to_pc(Vector3(d["p1"])) : Vec3(0.0f, 1.0f, 0.0f);
		col.p0 = col.local_p0;
		col.p1 = col.local_p1;
		col.r0 = d.has("r0") ? static_cast<float>(double(d["r0"])) : 0.1f;
		col.r1 = d.has("r1") ? static_cast<float>(double(d["r1"])) : col.r0;
		col.inside = d.has("inside") ? bool(d["inside"]) : false;
		col.bone_index = d.has("bone_index") ? static_cast<int32_t>(d["bone_index"]) : -1;
		col.friction = d.has("friction") ? static_cast<float>(double(d["friction"])) : -1.0f;
		if (p_preserve_prev && static_cast<size_t>(i) < old_copy.size() && old_copy[i].type == col.type) {
			col.prev_p0 = old_copy[i].prev_p0;
			col.prev_p1 = old_copy[i].prev_p1;
			col.linear_vel = old_copy[i].linear_vel;
			col.angular_vel = old_copy[i].angular_vel;
			col.has_prev = old_copy[i].has_prev;
		}
		r_out.push_back(col);
	}
}

void extract_mask_arrays(
		const Dictionary &p_masks,
		std::vector<uint8_t> &r_states,
		std::vector<float> &r_max_dist,
		std::vector<float> &r_backstop_dist,
		std::vector<float> &r_stiffness,
		std::vector<float> &r_stitch_weights) {
	r_states.clear();
	r_max_dist.clear();
	r_backstop_dist.clear();
	r_stiffness.clear();
	r_stitch_weights.clear();
	if (p_masks.has("states")) {
		const PackedByteArray a = p_masks["states"];
		r_states.resize(static_cast<size_t>(a.size()));
		if (a.size() > 0) {
			std::memcpy(r_states.data(), a.ptr(), static_cast<size_t>(a.size()));
		}
	}
	if (p_masks.has("max_distance")) {
		const PackedFloat32Array a = p_masks["max_distance"];
		r_max_dist.resize(static_cast<size_t>(a.size()));
		if (a.size() > 0) {
			std::memcpy(r_max_dist.data(), a.ptr(), static_cast<size_t>(a.size()) * sizeof(float));
		}
	}
	if (p_masks.has("backstop_distance")) {
		const PackedFloat32Array a = p_masks["backstop_distance"];
		r_backstop_dist.resize(static_cast<size_t>(a.size()));
		if (a.size() > 0) {
			std::memcpy(r_backstop_dist.data(), a.ptr(), static_cast<size_t>(a.size()) * sizeof(float));
		}
	}
	if (p_masks.has("stiffness")) {
		const PackedFloat32Array a = p_masks["stiffness"];
		r_stiffness.resize(static_cast<size_t>(a.size()));
		if (a.size() > 0) {
			std::memcpy(r_stiffness.data(), a.ptr(), static_cast<size_t>(a.size()) * sizeof(float));
		}
	}
	if (p_masks.has("stitch_weight")) {
		const PackedFloat32Array a = p_masks["stitch_weight"];
		r_stitch_weights.resize(static_cast<size_t>(a.size()));
		if (a.size() > 0) {
			std::memcpy(r_stitch_weights.data(), a.ptr(), static_cast<size_t>(a.size()) * sizeof(float));
		}
	}
}

bool extract_surface_geometry(
		const Array &p_surface_arrays,
		std::vector<Vec3> &r_pos,
		std::vector<Vec3> &r_norm,
		std::vector<int32_t> &r_idx,
		std::vector<VertexSkinWeights> &r_skin) {
	if (p_surface_arrays.size() <= Mesh::ARRAY_VERTEX) {
		return false;
	}
	const PackedVector3Array gd_verts = p_surface_arrays[Mesh::ARRAY_VERTEX];
	if (gd_verts.is_empty()) {
		return false;
	}
	const int32_t vcount = static_cast<int32_t>(gd_verts.size());
	r_pos.resize(vcount);
	for (int32_t i = 0; i < vcount; ++i) {
		r_pos[i] = to_pc(gd_verts[i]);
	}

	r_norm.assign(vcount, Vec3(0.0f, 0.0f, 1.0f));
	if (p_surface_arrays.size() > Mesh::ARRAY_NORMAL && p_surface_arrays[Mesh::ARRAY_NORMAL].get_type() == Variant::PACKED_VECTOR3_ARRAY) {
		const PackedVector3Array gd_norms = p_surface_arrays[Mesh::ARRAY_NORMAL];
		if (gd_norms.size() == vcount) {
			for (int32_t i = 0; i < vcount; ++i) {
				r_norm[i] = to_pc(gd_norms[i]).normalized();
			}
		}
	}

	r_idx.clear();
	if (p_surface_arrays.size() > Mesh::ARRAY_INDEX && p_surface_arrays[Mesh::ARRAY_INDEX].get_type() == Variant::PACKED_INT32_ARRAY) {
		const PackedInt32Array gd_indices = p_surface_arrays[Mesh::ARRAY_INDEX];
		if (gd_indices.size() >= 3) {
			r_idx.resize(static_cast<size_t>(gd_indices.size()));
			std::memcpy(r_idx.data(), gd_indices.ptr(), static_cast<size_t>(gd_indices.size()) * sizeof(int32_t));
		}
	}
	// Support non-indexed triangle surfaces (common in some procedural/imported meshes).
	if (r_idx.empty() && vcount >= 3 && (vcount % 3) == 0) {
		r_idx.resize(static_cast<size_t>(vcount));
		for (int32_t i = 0; i < vcount; ++i) {
			r_idx[i] = i;
		}
	}

	r_skin.assign(vcount, VertexSkinWeights());
	if (p_surface_arrays.size() > Mesh::ARRAY_WEIGHTS &&
			p_surface_arrays[Mesh::ARRAY_BONES].get_type() == Variant::PACKED_INT32_ARRAY &&
			p_surface_arrays[Mesh::ARRAY_WEIGHTS].get_type() == Variant::PACKED_FLOAT32_ARRAY) {
		const PackedInt32Array gd_bones = p_surface_arrays[Mesh::ARRAY_BONES];
		const PackedFloat32Array gd_weights = p_surface_arrays[Mesh::ARRAY_WEIGHTS];
		const int32_t weights_per_vert = (gd_bones.size() == vcount * 8) ? 8 : ((gd_bones.size() == vcount * 4) ? 4 : 0);
		if (weights_per_vert >= 4 && gd_weights.size() == vcount * weights_per_vert) {
			for (int32_t i = 0; i < vcount; ++i) {
				VertexSkinWeights sw;
				float wsum = 0.0f;
				for (int32_t k = 0; k < 4; ++k) {
					sw.bone[k] = gd_bones[i * weights_per_vert + k];
					sw.weight[k] = gd_weights[i * weights_per_vert + k];
					wsum += sw.weight[k];
				}
				sw.has_skin = (wsum > 1e-5f);
				r_skin[i] = sw;
			}
		}
	}
	return true;
}

} // namespace

PlayForgeClothWorld::~PlayForgeClothWorld() {
	_stop_pool();
}

void PlayForgeClothWorld::_bind_methods() {
	ClassDB::bind_method(D_METHOD("configure_worker_pool", "thread_count"), &PlayForgeClothWorld::configure_worker_pool, DEFVAL(0));
	ClassDB::bind_method(D_METHOD("get_worker_count"), &PlayForgeClothWorld::get_worker_count);

	ClassDB::bind_method(D_METHOD("set_wind", "direction", "speed", "turbulence", "frequency", "moving_wind_factor"),
			&PlayForgeClothWorld::set_wind, DEFVAL(0.25f), DEFVAL(1.5f), DEFVAL(0.35f));
	ClassDB::bind_method(D_METHOD("get_wind"), &PlayForgeClothWorld::get_wind);

	// Phase 1: BoneCloth.
	ClassDB::bind_method(D_METHOD("create_bone_cloth", "skeleton", "chains", "config"), &PlayForgeClothWorld::create_bone_cloth);
	ClassDB::bind_method(D_METHOD("remove_bone_cloth", "id"), &PlayForgeClothWorld::remove_bone_cloth);
	ClassDB::bind_method(D_METHOD("clear_all"), &PlayForgeClothWorld::clear_all);
	ClassDB::bind_method(D_METHOD("get_instance_count"), &PlayForgeClothWorld::get_instance_count);

	ClassDB::bind_method(D_METHOD("update_bone_cloth_config", "id", "config"), &PlayForgeClothWorld::update_bone_cloth_config);
	ClassDB::bind_method(D_METHOD("set_instance_colliders", "id", "colliders"), &PlayForgeClothWorld::set_instance_colliders);
	ClassDB::bind_method(D_METHOD("set_instance_state", "id", "state"), &PlayForgeClothWorld::set_instance_state);
	ClassDB::bind_method(D_METHOD("reset_instance", "id", "skeleton", "anchor_transform", "has_anchor"),
			&PlayForgeClothWorld::reset_instance, DEFVAL(Transform3D()), DEFVAL(false));

	ClassDB::bind_method(D_METHOD("save_instance_state", "id"), &PlayForgeClothWorld::save_instance_state);
	ClassDB::bind_method(D_METHOD("restore_instance_state", "id", "bytes"), &PlayForgeClothWorld::restore_instance_state);

	ClassDB::bind_method(D_METHOD("step_instance", "id", "delta", "skeleton", "anchor_transform", "has_anchor", "culled"),
			&PlayForgeClothWorld::step_instance, DEFVAL(Transform3D()), DEFVAL(false), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("step_batch_parallel", "delta", "instance_ids", "skeletons", "enable_culling", "camera_pos", "camera_forward", "frustum_cos"),
			&PlayForgeClothWorld::step_batch_parallel, DEFVAL(false), DEFVAL(Vector3()), DEFVAL(Vector3(0.0f, 0.0f, -1.0f)), DEFVAL(0.0f));

	ClassDB::bind_method(D_METHOD("get_instance_particle_positions", "id"), &PlayForgeClothWorld::get_instance_particle_positions);
	ClassDB::bind_method(D_METHOD("get_instance_diagnostics", "id"), &PlayForgeClothWorld::get_instance_diagnostics);

	// Phase 2 & 3: Unified StaticMesh + SkeletalMesh Cloth.
	ClassDB::bind_method(D_METHOD("create_mesh_cloth", "mesh_rid", "surface_index", "skeleton", "surface_arrays", "masks", "config"),
			&PlayForgeClothWorld::create_mesh_cloth);
	ClassDB::bind_method(D_METHOD("remove_mesh_cloth", "id"), &PlayForgeClothWorld::remove_mesh_cloth);
	ClassDB::bind_method(D_METHOD("get_mesh_instance_count"), &PlayForgeClothWorld::get_mesh_instance_count);

	ClassDB::bind_method(D_METHOD("update_mesh_cloth_config", "id", "config"), &PlayForgeClothWorld::update_mesh_cloth_config);
	ClassDB::bind_method(D_METHOD("update_mesh_cloth_masks", "id", "masks"), &PlayForgeClothWorld::update_mesh_cloth_masks);
	ClassDB::bind_method(D_METHOD("set_mesh_cloth_colliders", "id", "colliders"), &PlayForgeClothWorld::set_mesh_cloth_colliders);
	ClassDB::bind_method(D_METHOD("set_mesh_cloth_state", "id", "state"), &PlayForgeClothWorld::set_mesh_cloth_state);
	ClassDB::bind_method(D_METHOD("set_mesh_cloth_upload_primary", "id", "upload_primary"), &PlayForgeClothWorld::set_mesh_cloth_upload_primary);
	ClassDB::bind_method(D_METHOD("reset_mesh_cloth", "id", "skeleton", "root_transform", "anchor_transform", "has_anchor"),
			&PlayForgeClothWorld::reset_mesh_cloth, DEFVAL(Transform3D()), DEFVAL(Transform3D()), DEFVAL(false));

	ClassDB::bind_method(D_METHOD("attach_deformed_surface", "id", "mesh_rid", "surface_index", "surface_arrays", "max_tris_per_vert", "influence_radius", "allow_skin_fallback"),
			&PlayForgeClothWorld::attach_deformed_surface, DEFVAL(4), DEFVAL(0.25f), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("clear_deformed_surfaces", "id"), &PlayForgeClothWorld::clear_deformed_surfaces);
	ClassDB::bind_method(D_METHOD("set_deformed_surface_explode", "id", "target_id", "explode_offset"), &PlayForgeClothWorld::set_deformed_surface_explode);
	ClassDB::bind_method(D_METHOD("get_mesh_cloth_deformed_vertices", "id", "target_id"), &PlayForgeClothWorld::get_mesh_cloth_deformed_vertices);

	ClassDB::bind_method(D_METHOD("save_mesh_cloth_state", "id"), &PlayForgeClothWorld::save_mesh_cloth_state);
	ClassDB::bind_method(D_METHOD("restore_mesh_cloth_state", "id", "bytes"), &PlayForgeClothWorld::restore_mesh_cloth_state);

	ClassDB::bind_method(D_METHOD("step_mesh_cloth", "id", "delta", "skeleton", "root_transform", "anchor_transform", "has_anchor", "culled", "upload_to_gpu"),
			&PlayForgeClothWorld::step_mesh_cloth, DEFVAL(Transform3D()), DEFVAL(false), DEFVAL(false), DEFVAL(true));
	ClassDB::bind_method(D_METHOD("step_mesh_batch_parallel", "delta", "instance_ids", "skeletons", "root_transforms", "enable_culling", "camera_pos", "camera_forward", "frustum_cos", "upload_to_gpu"),
			&PlayForgeClothWorld::step_mesh_batch_parallel, DEFVAL(false), DEFVAL(Vector3()), DEFVAL(Vector3(0.0f, 0.0f, -1.0f)), DEFVAL(0.0f), DEFVAL(true));

	ClassDB::bind_method(D_METHOD("get_mesh_cloth_render_vertices", "id"), &PlayForgeClothWorld::get_mesh_cloth_render_vertices);
	ClassDB::bind_method(D_METHOD("get_mesh_cloth_proxy_positions", "id"), &PlayForgeClothWorld::get_mesh_cloth_proxy_positions);
	ClassDB::bind_method(D_METHOD("get_mesh_cloth_diagnostics", "id"), &PlayForgeClothWorld::get_mesh_cloth_diagnostics);
	ClassDB::bind_method(D_METHOD("get_mesh_cloth_debug_data", "id"), &PlayForgeClothWorld::get_mesh_cloth_debug_data);
}

void PlayForgeClothWorld::_start_pool(int32_t p_thread_count) {
	_stop_pool();
	int32_t count = p_thread_count;
	if (count <= 0) {
		const unsigned int hw = std::thread::hardware_concurrency();
		count = static_cast<int32_t>(std::max(2u, std::min(8u, hw > 1u ? hw - 1u : 2u)));
	}
	count = std::max<int32_t>(1, std::min<int32_t>(16, count));

	stop_pool = false;
	job_generation = 0;
	workers_remaining = 0;
	workers.reserve(count);
	for (int32_t i = 0; i < count; ++i) {
		workers.emplace_back(&PlayForgeClothWorld::_worker_loop, this, i);
	}
}

void PlayForgeClothWorld::_stop_pool() {
	if (workers.empty()) {
		return;
	}
	{
		std::lock_guard<std::mutex> lock(pool_mutex);
		stop_pool = true;
	}
	cv_start.notify_all();
	for (std::thread &t : workers) {
		if (t.joinable()) {
			t.join();
		}
	}
	workers.clear();
}

void PlayForgeClothWorld::_worker_loop(int32_t /*p_worker_index*/) {
	uint64_t seen_gen = 0;
	for (;;) {
		{
			std::unique_lock<std::mutex> lock(pool_mutex);
			cv_start.wait(lock, [&]() { return stop_pool || job_generation != seen_gen; });
			if (stop_pool) {
				return;
			}
			seen_gen = job_generation;
		}

		const int32_t total = static_cast<int32_t>(active_slots.size());
		for (;;) {
			const int32_t job_idx = next_job_idx.fetch_add(1, std::memory_order_relaxed);
			if (job_idx >= total) {
				break;
			}
			const size_t slot = active_slots[static_cast<size_t>(job_idx)];
			if (active_batch_kind == BatchKind::BONE_CLOTH) {
				instances[slot].solver->step(active_dt, wind);
			} else {
				RegisteredMeshInstance &reg = mesh_instances[slot];
				reg.solver->step(active_dt, wind);
				_pack_mesh_vertex_buffer(reg);
			}
		}

		{
			std::lock_guard<std::mutex> lock(pool_mutex);
			workers_remaining--;
			if (workers_remaining == 0) {
				cv_done.notify_one();
			}
		}
	}
}

void PlayForgeClothWorld::configure_worker_pool(int32_t p_thread_count) {
	_start_pool(p_thread_count);
}

void PlayForgeClothWorld::set_wind(const Vector3 &p_direction, float p_speed, float p_turbulence, float p_frequency, float p_moving_wind_factor) {
	wind.direction = to_pc(p_direction).normalized();
	if (wind.direction.length_sq() < 0.5f) {
		wind.direction = Vec3(1.0f, 0.0f, 0.0f);
	}
	wind.speed = p_speed;
	wind.turbulence = p_turbulence;
	wind.frequency = p_frequency;
	wind.moving_wind_factor = p_moving_wind_factor;
}

Dictionary PlayForgeClothWorld::get_wind() const {
	Dictionary d;
	d["direction"] = to_gd(wind.direction);
	d["speed"] = wind.speed;
	d["turbulence"] = wind.turbulence;
	d["frequency"] = wind.frequency;
	d["moving_wind_factor"] = wind.moving_wind_factor;
	return d;
}

XPBDBoneClothInstance *PlayForgeClothWorld::_find_instance(int32_t p_id) const {
	const auto it = id_to_slot.find(p_id);
	if (it == id_to_slot.end()) {
		return nullptr;
	}
	return instances[it->second].solver.get();
}

PlayForgeClothWorld::RegisteredMeshInstance *PlayForgeClothWorld::_find_mesh_instance(int32_t p_id) {
	const auto it = mesh_id_to_slot.find(p_id);
	if (it == mesh_id_to_slot.end()) {
		return nullptr;
	}
	return &mesh_instances[it->second];
}

const PlayForgeClothWorld::RegisteredMeshInstance *PlayForgeClothWorld::_find_mesh_instance(int32_t p_id) const {
	const auto it = mesh_id_to_slot.find(p_id);
	if (it == mesh_id_to_slot.end()) {
		return nullptr;
	}
	return &mesh_instances[it->second];
}

void PlayForgeClothWorld::_ingest_skeleton_inputs(
		XPBDBoneClothInstance &r_inst,
		Skeleton3D *p_skeleton,
		const Transform3D &p_anchor_transform,
		bool p_has_anchor) {
	if (p_skeleton == nullptr) {
		return;
	}

	r_inst.root_world = to_pc(p_skeleton->get_global_transform());
	r_inst.anchor_world = p_has_anchor ? to_pc(p_anchor_transform) : Xform();
	r_inst.has_anchor = p_has_anchor;

	const Xform sim_from_skel = p_has_anchor
			? (r_inst.anchor_world.inverse() * r_inst.root_world)
			: r_inst.root_world;

	Vec3 root_centroid;
	int32_t valid_roots = 0;
	for (size_t c = 0; c < r_inst.chains.size(); ++c) {
		const BoneChainTopology &ch = r_inst.chains[c];
		if (ch.bone_indices.empty()) {
			continue;
		}
		const Transform3D gp = p_skeleton->get_bone_global_pose(ch.bone_indices[0]);
		root_centroid += sim_from_skel.xform(to_pc(gp.origin));
		valid_roots++;
	}
	if (valid_roots > 0) {
		root_centroid *= (1.0f / static_cast<float>(valid_roots));
	}

	for (size_t c = 0; c < r_inst.chains.size(); ++c) {
		const BoneChainTopology &ch = r_inst.chains[c];
		const int32_t bcount = static_cast<int32_t>(ch.bone_indices.size());
		if (bcount <= 0) {
			continue;
		}
		const int32_t p_base = r_inst.chain_particle_offsets[c];
		const int32_t b_base = r_inst.chain_bone_offsets[c];

		if (ch.parent_of_root >= 0) {
			const Transform3D parent_gp = p_skeleton->get_bone_global_pose(ch.parent_of_root);
			r_inst.chain_root_parent_global_rot[c] = to_pc(parent_gp.basis.get_rotation_quaternion());
		} else {
			r_inst.chain_root_parent_global_rot[c] = Quat();
		}

		Transform3D last_gp;
		for (int32_t k = 0; k < bcount; ++k) {
			const int32_t bone_idx = ch.bone_indices[k];
			last_gp = p_skeleton->get_bone_global_pose(bone_idx);
			r_inst.anim_pos[p_base + k] = sim_from_skel.xform(to_pc(last_gp.origin));
			r_inst.anim_bone_local_rot[b_base + k] = to_pc(p_skeleton->get_bone_pose_rotation(bone_idx));
		}

		const Quat last_rot = to_pc(last_gp.basis.get_rotation_quaternion());
		const Vec3 tip_skel = to_pc(last_gp.origin) + last_rot.rotate(ch.local_axes[bcount - 1]) * ch.segment_lengths[bcount - 1];
		r_inst.anim_pos[p_base + bcount] = sim_from_skel.xform(tip_skel);
	}

	const size_t ccount = r_inst.chains.size();
	for (size_t c = 0; c < ccount; ++c) {
		const int32_t bcount = static_cast<int32_t>(r_inst.chains[c].bone_indices.size());
		if (bcount <= 0) {
			continue;
		}
		const int32_t base = r_inst.chain_particle_offsets[c];
		for (int32_t k = 0; k <= bcount; ++k) {
			Vec3 outward;
			if (r_inst.params.wrap_loop && valid_roots >= 3) {
				const Vec3 p = r_inst.anim_pos[base + k];
				Vec3 radial = p - root_centroid;
				const Vec3 down = (r_inst.anim_pos[base + bcount] - r_inst.anim_pos[base]).normalized();
				radial -= down * dot(radial, down);
				outward = radial.normalized();
			} else if (ccount >= 2) {
				const size_t prev_c = (c > 0) ? (c - 1) : c;
				const size_t next_c = (c + 1 < ccount) ? (c + 1) : c;
				const int32_t k_prev = std::min(k, static_cast<int32_t>(r_inst.chains[prev_c].bone_indices.size()));
				const int32_t k_next = std::min(k, static_cast<int32_t>(r_inst.chains[next_c].bone_indices.size()));
				const Vec3 lat = r_inst.anim_pos[r_inst.chain_particle_offsets[next_c] + k_next] -
						r_inst.anim_pos[r_inst.chain_particle_offsets[prev_c] + k_prev];
				const Vec3 down = r_inst.anim_pos[base + std::min(k + 1, bcount)] -
						r_inst.anim_pos[base + std::max(k - 1, 0)];
				outward = cross(lat, down).normalized();
			}
			if (outward.length_sq() < 0.25f) {
				outward = sim_from_skel.rot.rotate(Vec3(0.0f, 0.0f, 1.0f)).normalized();
			}
			r_inst.anim_normal[base + k] = outward;
		}
	}

	const Xform inv_anchor = p_has_anchor ? r_inst.anchor_world.inverse() : Xform();
	for (ColliderDesc &col : r_inst.colliders) {
		if (col.bone_index >= 0 && col.bone_index < p_skeleton->get_bone_count()) {
			const Transform3D bone_gp = p_skeleton->get_bone_global_pose(col.bone_index);
			const Xform bone_sim = sim_from_skel * to_pc(bone_gp);
			col.p0 = bone_sim.xform(col.local_p0);
			if (col.type == ColliderType::PLANE) {
				col.p1 = bone_sim.rot.rotate(col.local_p1).normalized();
			} else {
				col.p1 = bone_sim.xform(col.local_p1);
			}
		} else {
			col.p0 = inv_anchor.xform(col.local_p0);
			if (col.type == ColliderType::PLANE) {
				col.p1 = inv_anchor.rot.rotate(col.local_p1).normalized();
			} else {
				col.p1 = inv_anchor.xform(col.local_p1);
			}
		}
	}
}

void PlayForgeClothWorld::_write_skeleton_outputs(
		const XPBDBoneClothInstance &p_inst,
		Skeleton3D *p_skeleton) {
	if (p_skeleton == nullptr) {
		return;
	}
	for (size_t c = 0; c < p_inst.chains.size(); ++c) {
		const BoneChainTopology &ch = p_inst.chains[c];
		const int32_t bcount = static_cast<int32_t>(ch.bone_indices.size());
		const int32_t b_base = p_inst.chain_bone_offsets[c];
		for (int32_t k = 0; k < bcount; ++k) {
			p_skeleton->set_bone_pose_rotation(ch.bone_indices[k], to_gd(p_inst.out_bone_local_rot[b_base + k]));
		}
	}
}

int32_t PlayForgeClothWorld::create_bone_cloth(Skeleton3D *p_skeleton, const Array &p_chains, const Dictionary &p_config) {
	if (p_skeleton == nullptr || p_chains.is_empty()) {
		return -1;
	}

	BoneClothParams params;
	parse_bone_cloth_params(p_config, params);

	const int32_t skel_bone_count = p_skeleton->get_bone_count();
	std::vector<BoneChainTopology> topo;
	topo.reserve(static_cast<size_t>(p_chains.size()));

	for (int32_t c = 0; c < p_chains.size(); ++c) {
		const PackedInt32Array bone_ids = p_chains[c];
		if (bone_ids.is_empty()) {
			continue;
		}
		BoneChainTopology ch;
		ch.bone_indices.reserve(static_cast<size_t>(bone_ids.size()));
		for (int32_t k = 0; k < bone_ids.size(); ++k) {
			const int32_t bid = bone_ids[k];
			if (bid >= 0 && bid < skel_bone_count) {
				ch.bone_indices.push_back(bid);
			}
		}
		if (ch.bone_indices.empty()) {
			continue;
		}

		ch.parent_of_root = p_skeleton->get_bone_parent(ch.bone_indices[0]);
		const size_t bcount = ch.bone_indices.size();
		ch.local_axes.resize(bcount, Vec3(0.0f, -1.0f, 0.0f));
		ch.segment_lengths.resize(bcount, params.end_bone_length);

		for (size_t k = 0; k < bcount; ++k) {
			if (k + 1 < bcount) {
				const Vec3 child_local_origin = to_pc(p_skeleton->get_bone_rest(ch.bone_indices[k + 1]).origin);
				const float len = child_local_origin.length();
				if (len > 1e-5f) {
					ch.local_axes[k] = child_local_origin / len;
					ch.segment_lengths[k] = len;
				} else {
					const Transform3D gp0 = p_skeleton->get_bone_global_rest(ch.bone_indices[k]);
					const Transform3D gp1 = p_skeleton->get_bone_global_rest(ch.bone_indices[k + 1]);
					const Vec3 diff = to_pc(gp1.origin - gp0.origin);
					const float glen = diff.length();
					if (glen > 1e-5f) {
						ch.local_axes[k] = to_pc(gp0.basis.get_rotation_quaternion()).inverse().rotate(diff / glen);
						ch.segment_lengths[k] = glen;
					}
				}
			} else {
				ch.local_axes[k] = (bcount >= 2) ? ch.local_axes[k - 1] : Vec3(0.0f, -1.0f, 0.0f);
				ch.segment_lengths[k] = std::fmax(0.01f, params.end_bone_length);
			}
		}

		topo.push_back(std::move(ch));
	}

	if (topo.empty()) {
		return -1;
	}

	auto solver = std::make_unique<XPBDBoneClothInstance>();
	solver->configure_topology(topo, params);
	_ingest_skeleton_inputs(*solver, p_skeleton, Transform3D(), false);
	solver->build_rest_constraints_from_anim_pose();
	solver->reset();

	const int32_t id = next_instance_id++;
	const size_t slot = instances.size();
	instances.push_back({ id, std::move(solver) });
	id_to_slot[id] = slot;
	return id;
}

bool PlayForgeClothWorld::remove_bone_cloth(int32_t p_id) {
	const auto it = id_to_slot.find(p_id);
	if (it == id_to_slot.end()) {
		return false;
	}
	const size_t slot = it->second;
	const size_t last = instances.size() - 1;
	if (slot != last) {
		instances[slot] = std::move(instances[last]);
		id_to_slot[instances[slot].id] = slot;
	}
	instances.pop_back();
	id_to_slot.erase(it);
	return true;
}

void PlayForgeClothWorld::clear_all() {
	instances.clear();
	id_to_slot.clear();
	mesh_instances.clear();
	mesh_id_to_slot.clear();
}

bool PlayForgeClothWorld::update_bone_cloth_config(int32_t p_id, const Dictionary &p_config) {
	XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return false;
	}
	parse_bone_cloth_params(p_config, inst->params);
	inst->build_rest_constraints_from_anim_pose();
	return true;
}

bool PlayForgeClothWorld::set_instance_colliders(int32_t p_id, const Array &p_colliders) {
	XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return false;
	}
	parse_collider_array(p_colliders, inst->colliders, false);
	return true;
}

bool PlayForgeClothWorld::set_instance_state(int32_t p_id, int32_t p_state) {
	XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return false;
	}
	inst->state = (p_state == 1) ? ClothSimState::SKIN_ONLY : ClothSimState::SIMULATE;
	return true;
}

bool PlayForgeClothWorld::reset_instance(int32_t p_id, Skeleton3D *p_skeleton, const Transform3D &p_anchor_transform, bool p_has_anchor) {
	XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return false;
	}
	if (p_skeleton != nullptr) {
		_ingest_skeleton_inputs(*inst, p_skeleton, p_anchor_transform, p_has_anchor);
	}
	inst->reset();
	if (p_skeleton != nullptr) {
		_write_skeleton_outputs(*inst, p_skeleton);
	}
	return true;
}

PackedByteArray PlayForgeClothWorld::save_instance_state(int32_t p_id) const {
	PackedByteArray bytes;
	const XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return bytes;
	}
	const ClothSnapshot snap = inst->capture_snapshot();
	const int32_t n = static_cast<int32_t>(snap.pos.size());
	const size_t header_sz = sizeof(int32_t) + sizeof(Xform) + sizeof(double) + sizeof(uint8_t);
	const size_t total_sz = header_sz + static_cast<size_t>(n) * sizeof(Vec3) * 3;
	bytes.resize(static_cast<int64_t>(total_sz));
	uint8_t *w = bytes.ptrw();
	size_t off = 0;
	std::memcpy(w + off, &n, sizeof(int32_t)); off += sizeof(int32_t);
	std::memcpy(w + off, &snap.prev_sim_root, sizeof(Xform)); off += sizeof(Xform);
	std::memcpy(w + off, &snap.sim_time, sizeof(double)); off += sizeof(double);
	const uint8_t init_b = snap.initialized ? 1 : 0;
	std::memcpy(w + off, &init_b, sizeof(uint8_t)); off += sizeof(uint8_t);
	if (n > 0) {
		const size_t vec_bytes = static_cast<size_t>(n) * sizeof(Vec3);
		std::memcpy(w + off, snap.pos.data(), vec_bytes); off += vec_bytes;
		std::memcpy(w + off, snap.prev_pos.data(), vec_bytes); off += vec_bytes;
		std::memcpy(w + off, snap.prev_anim_pos.data(), vec_bytes);
	}
	return bytes;
}

bool PlayForgeClothWorld::restore_instance_state(int32_t p_id, const PackedByteArray &p_bytes) {
	XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return false;
	}
	const size_t header_sz = sizeof(int32_t) + sizeof(Xform) + sizeof(double) + sizeof(uint8_t);
	if (static_cast<size_t>(p_bytes.size()) < header_sz) {
		return false;
	}
	const uint8_t *r = p_bytes.ptr();
	size_t off = 0;
	int32_t n = 0;
	ClothSnapshot snap;
	uint8_t init_b = 0;
	std::memcpy(&n, r + off, sizeof(int32_t)); off += sizeof(int32_t);
	std::memcpy(&snap.prev_sim_root, r + off, sizeof(Xform)); off += sizeof(Xform);
	std::memcpy(&snap.sim_time, r + off, sizeof(double)); off += sizeof(double);
	std::memcpy(&init_b, r + off, sizeof(uint8_t)); off += sizeof(uint8_t);
	snap.initialized = (init_b != 0);
	const size_t expected = header_sz + static_cast<size_t>(n) * sizeof(Vec3) * 3;
	if (n < 0 || static_cast<size_t>(p_bytes.size()) != expected) {
		return false;
	}
	snap.pos.resize(static_cast<size_t>(n));
	snap.prev_pos.resize(static_cast<size_t>(n));
	snap.prev_anim_pos.resize(static_cast<size_t>(n));
	if (n > 0) {
		const size_t vec_bytes = static_cast<size_t>(n) * sizeof(Vec3);
		std::memcpy(snap.pos.data(), r + off, vec_bytes); off += vec_bytes;
		std::memcpy(snap.prev_pos.data(), r + off, vec_bytes); off += vec_bytes;
		std::memcpy(snap.prev_anim_pos.data(), r + off, vec_bytes);
	}
	return inst->restore_snapshot(snap);
}

Dictionary PlayForgeClothWorld::step_instance(
		int32_t p_id,
		double p_delta,
		Skeleton3D *p_skeleton,
		const Transform3D &p_anchor_transform,
		bool p_has_anchor,
		bool p_culled) {
	Dictionary stats;
	XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr || p_skeleton == nullptr) {
		stats["ok"] = false;
		return stats;
	}

	const auto t0 = std::chrono::steady_clock::now();
	inst->culled = p_culled;
	_ingest_skeleton_inputs(*inst, p_skeleton, p_anchor_transform, p_has_anchor);
	const auto t1 = std::chrono::steady_clock::now();
	inst->step(static_cast<float>(p_delta), wind);
	const auto t2 = std::chrono::steady_clock::now();
	_write_skeleton_outputs(*inst, p_skeleton);
	const auto t3 = std::chrono::steady_clock::now();

	stats["ok"] = true;
	stats["culled"] = inst->culled;
	stats["teleported"] = inst->teleported_last_step;
	stats["ingest_ms"] = std::chrono::duration<double, std::milli>(t1 - t0).count();
	stats["solve_ms"] = std::chrono::duration<double, std::milli>(t2 - t1).count();
	stats["apply_ms"] = std::chrono::duration<double, std::milli>(t3 - t2).count();
	stats["total_ms"] = std::chrono::duration<double, std::milli>(t3 - t0).count();
	return stats;
}

Dictionary PlayForgeClothWorld::step_batch_parallel(
		double p_delta,
		const PackedInt32Array &p_instance_ids,
		const Array &p_skeletons,
		bool p_enable_culling,
		const Vector3 &p_camera_pos,
		const Vector3 &p_camera_forward,
		float p_frustum_cos) {
	Dictionary stats;
	const int32_t count = static_cast<int32_t>(p_instance_ids.size());
	if (count <= 0 || p_skeletons.size() != count) {
		stats["ok"] = false;
		return stats;
	}

	if (workers.empty()) {
		_start_pool(0);
	}

	const auto t0 = std::chrono::steady_clock::now();

	active_slots.clear();
	active_slots.reserve(static_cast<size_t>(count));
	std::vector<Skeleton3D *> skel_ptrs(static_cast<size_t>(count), nullptr);
	std::vector<size_t> all_slots(static_cast<size_t>(count), SIZE_MAX);

	const Vec3 cam_pos = to_pc(p_camera_pos);
	const Vec3 cam_fwd = to_pc(p_camera_forward).normalized();

	int32_t culled_count = 0;
	int32_t simulated_count = 0;

	for (int32_t i = 0; i < count; ++i) {
		const int32_t id = p_instance_ids[i];
		const auto it = id_to_slot.find(id);
		Skeleton3D *sk = Object::cast_to<Skeleton3D>(p_skeletons[i]);
		if (it == id_to_slot.end() || sk == nullptr) {
			continue;
		}
		const size_t slot = it->second;
		skel_ptrs[static_cast<size_t>(i)] = sk;
		all_slots[static_cast<size_t>(i)] = slot;
		XPBDBoneClothInstance &inst = *instances[slot].solver;

		bool is_culled = false;
		if (p_enable_culling) {
			const Vec3 skel_pos = to_pc(sk->get_global_transform().origin);
			const Vec3 to_obj = skel_pos - cam_pos;
			const float dist = to_obj.length();
			if (inst.params.cull_distance > 0.0f && dist > inst.params.cull_distance) {
				is_culled = true;
			} else if (p_frustum_cos > -0.99f && dist > 1.5f) {
				const float cos_ang = dot(to_obj / dist, cam_fwd);
				if (cos_ang < p_frustum_cos) {
					is_culled = true;
				}
			}
		}

		inst.culled = is_culled;
		if (is_culled) {
			culled_count++;
			continue;
		}

		_ingest_skeleton_inputs(inst, sk, Transform3D(), false);
		active_slots.push_back(slot);
		simulated_count++;
	}

	const auto t1 = std::chrono::steady_clock::now();

	if (!active_slots.empty()) {
		active_dt = static_cast<float>(p_delta);
		active_batch_kind = BatchKind::BONE_CLOTH;
		if (workers.size() <= 1 || active_slots.size() == 1) {
			for (size_t slot : active_slots) {
				instances[slot].solver->step(active_dt, wind);
			}
		} else {
			next_job_idx.store(0, std::memory_order_relaxed);
			{
				std::lock_guard<std::mutex> lock(pool_mutex);
				workers_remaining = static_cast<int32_t>(workers.size());
				job_generation++;
			}
			cv_start.notify_all();
			{
				std::unique_lock<std::mutex> lock(pool_mutex);
				cv_done.wait(lock, [&]() { return workers_remaining == 0; });
			}
		}
	}

	const auto t2 = std::chrono::steady_clock::now();

	for (int32_t i = 0; i < count; ++i) {
		const size_t slot = all_slots[static_cast<size_t>(i)];
		Skeleton3D *sk = skel_ptrs[static_cast<size_t>(i)];
		if (slot == SIZE_MAX || sk == nullptr) {
			continue;
		}
		const XPBDBoneClothInstance &inst = *instances[slot].solver;
		if (!inst.culled) {
			_write_skeleton_outputs(inst, sk);
		}
	}

	const auto t3 = std::chrono::steady_clock::now();

	stats["ok"] = true;
	stats["simulated_count"] = simulated_count;
	stats["culled_count"] = culled_count;
	stats["worker_count"] = static_cast<int32_t>(workers.size());
	stats["ingest_ms"] = std::chrono::duration<double, std::milli>(t1 - t0).count();
	stats["worker_ms"] = std::chrono::duration<double, std::milli>(t2 - t1).count();
	stats["apply_ms"] = std::chrono::duration<double, std::milli>(t3 - t2).count();
	stats["total_ms"] = std::chrono::duration<double, std::milli>(t3 - t0).count();
	return stats;
}

PackedVector3Array PlayForgeClothWorld::get_instance_particle_positions(int32_t p_id) const {
	PackedVector3Array out;
	const XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		return out;
	}
	out.resize(inst->particle_count);
	for (int32_t i = 0; i < inst->particle_count; ++i) {
		const Vec3 wp = inst->has_anchor ? inst->anchor_world.xform(inst->pos[i]) : inst->pos[i];
		out.set(i, to_gd(wp));
	}
	return out;
}

Dictionary PlayForgeClothWorld::get_instance_diagnostics(int32_t p_id) const {
	Dictionary d;
	const XPBDBoneClothInstance *inst = _find_instance(p_id);
	if (inst == nullptr) {
		d["ok"] = false;
		return d;
	}
	d["ok"] = true;
	d["backend"] = String(inst->backend_name());
	d["particle_count"] = inst->particle_count;
	d["constraint_count"] = static_cast<int32_t>(inst->constraints.size());
	d["lra_count"] = static_cast<int32_t>(inst->lra_constraints.size());
	d["collider_count"] = static_cast<int32_t>(inst->colliders.size());
	d["culled"] = inst->culled;
	d["teleported"] = inst->teleported_last_step;
	d["max_lateral_stretch_ratio"] = inst->compute_max_lateral_stretch_ratio();
	d["max_collider_penetration"] = inst->compute_max_collider_penetration();
	return d;
}

// ============================================================================
// Phase 2 & 3: Unified StaticMesh + SkeletalMesh Cloth + Multi-Surface GPU Writeback
// ============================================================================

void PlayForgeClothWorld::_prepare_surface_gpu_buffer(GPUSurfaceBinding &r_gpu, int32_t p_expected_vcount) {
	r_gpu.buffer_ready = false;
	if (!r_gpu.mesh_rid.is_valid()) {
		return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	if (rs == nullptr || r_gpu.surface_index < 0 || r_gpu.surface_index >= rs->mesh_get_surface_count(r_gpu.mesh_rid)) {
		return;
	}

	const Dictionary sdata = rs->mesh_get_surface(r_gpu.mesh_rid, r_gpu.surface_index);
	if (sdata.is_empty() || !sdata.has("format") || !sdata.has("vertex_count") || !sdata.has("vertex_data")) {
		return;
	}

	const uint64_t format_bits = static_cast<uint64_t>(int64_t(sdata["format"]));
	const int32_t vcount = static_cast<int32_t>(sdata["vertex_count"]);
	if (vcount != p_expected_vcount) {
		return;
	}

	const BitField<RenderingServer::ArrayFormat> fmt(format_bits);
	r_gpu.vertex_buffer = PackedByteArray(sdata["vertex_data"]);
	r_gpu.vertex_stride = rs->mesh_surface_get_format_vertex_stride(fmt, vcount);
	r_gpu.normal_stride = rs->mesh_surface_get_format_normal_tangent_stride(fmt, vcount);
	r_gpu.offset_vertices = rs->mesh_surface_get_format_offset(fmt, vcount, RenderingServer::ARRAY_VERTEX);
	r_gpu.has_normal_channel = (format_bits & static_cast<uint64_t>(RenderingServer::ARRAY_FORMAT_NORMAL)) != 0;
	r_gpu.offset_normal = r_gpu.has_normal_channel
			? rs->mesh_surface_get_format_offset(fmt, vcount, RenderingServer::ARRAY_NORMAL)
			: 0;
	r_gpu.buffer_ready = (r_gpu.vertex_buffer.size() > 0 && r_gpu.vertex_stride >= 12);
}

void PlayForgeClothWorld::_pack_surface_gpu_buffer(
		GPUSurfaceBinding &r_gpu,
		const std::vector<Vec3> &p_pos,
		const std::vector<Vec3> &p_norm) {
	if (!r_gpu.buffer_ready) {
		return;
	}
	const int32_t vcount = static_cast<int32_t>(p_pos.size());
	const size_t buf_sz = static_cast<size_t>(r_gpu.vertex_buffer.size());
	uint8_t *w = r_gpu.vertex_buffer.ptrw();

	for (int32_t i = 0; i < vcount; ++i) {
		const size_t v_off = static_cast<size_t>(i) * r_gpu.vertex_stride + r_gpu.offset_vertices;
		if (v_off + 12 <= buf_sz) {
			float *vf = reinterpret_cast<float *>(w + v_off);
			vf[0] = p_pos[i].x;
			vf[1] = p_pos[i].y;
			vf[2] = p_pos[i].z;
		}
		if (r_gpu.has_normal_channel && r_gpu.normal_stride >= 4) {
			const size_t n_off = static_cast<size_t>(i) * r_gpu.normal_stride + r_gpu.offset_normal;
			if (n_off + 4 <= buf_sz) {
				const uint32_t enc = encode_octahedron_normal(p_norm[i]);
				std::memcpy(w + n_off, &enc, sizeof(uint32_t));
			}
		}
	}
}

void PlayForgeClothWorld::_ingest_mesh_inputs(
		XPBDMeshClothInstance &r_inst,
		Skeleton3D *p_skeleton,
		const Transform3D &p_root_transform,
		const Transform3D &p_anchor_transform,
		bool p_has_anchor,
		float p_dt) {
	r_inst.root_world = to_pc(p_skeleton != nullptr ? p_skeleton->get_global_transform() : p_root_transform);
	r_inst.motion_root_world = r_inst.root_world;
	r_inst.anchor_world = p_has_anchor ? to_pc(p_anchor_transform) : Xform();
	r_inst.has_anchor = p_has_anchor;

	const Xform sim_from_skel = p_has_anchor
			? (r_inst.anchor_world.inverse() * r_inst.root_world)
			: r_inst.root_world;

	if (p_skeleton != nullptr) {
		const int32_t skel_bones = p_skeleton->get_bone_count();
		const int32_t bcount = std::min<int32_t>(skel_bones, static_cast<int32_t>(r_inst.inv_bind_xforms.size()));
		r_inst.bone_skin_xforms.resize(static_cast<size_t>(bcount));
		for (int32_t b = 0; b < bcount; ++b) {
			const Xform gp = to_pc(p_skeleton->get_bone_global_pose(b));
			r_inst.bone_skin_xforms[b] = gp * r_inst.inv_bind_xforms[b];
		}
		if (r_inst.params.reference_bone_index >= 0 && r_inst.params.reference_bone_index < skel_bones) {
			const Xform ref_gp = to_pc(p_skeleton->get_bone_global_pose(r_inst.params.reference_bone_index));
			r_inst.motion_root_world = r_inst.root_world * ref_gp;
		}
	}

	const Xform inv_anchor = p_has_anchor ? r_inst.anchor_world.inverse() : Xform();
	const int32_t skel_bones = p_skeleton != nullptr ? p_skeleton->get_bone_count() : 0;
	const float inv_dt = p_dt > 1e-5f ? (1.0f / p_dt) : 0.0f;

	for (ColliderDesc &col : r_inst.colliders) {
		Vec3 new_p0;
		Vec3 new_p1;
		if (p_skeleton != nullptr && col.bone_index >= 0 && col.bone_index < skel_bones) {
			const Xform bone_sim = sim_from_skel * to_pc(p_skeleton->get_bone_global_pose(col.bone_index));
			new_p0 = bone_sim.xform(col.local_p0);
			new_p1 = (col.type == ColliderType::PLANE)
					? bone_sim.rot.rotate(col.local_p1).normalized()
					: bone_sim.xform(col.local_p1);
		} else {
			new_p0 = inv_anchor.xform(col.local_p0);
			new_p1 = (col.type == ColliderType::PLANE)
					? inv_anchor.rot.rotate(col.local_p1).normalized()
					: inv_anchor.xform(col.local_p1);
		}

		if (col.has_prev && inv_dt > 0.0f) {
			const Vec3 prev_center = (col.type == ColliderType::TAPERED_CAPSULE) ? ((col.prev_p0 + col.prev_p1) * 0.5f) : col.prev_p0;
			const Vec3 cur_center = (col.type == ColliderType::TAPERED_CAPSULE) ? ((new_p0 + new_p1) * 0.5f) : new_p0;
			col.linear_vel = (cur_center - prev_center) * inv_dt;
			if (col.type == ColliderType::TAPERED_CAPSULE) {
				const Vec3 prev_axis = (col.prev_p1 - col.prev_p0).normalized();
				const Vec3 cur_axis = (new_p1 - new_p0).normalized();
				if (prev_axis.length_sq() > 0.5f && cur_axis.length_sq() > 0.5f) {
					const Quat dq = Quat::from_to(prev_axis, cur_axis);
					const float ang = dq.angle();
					const Vec3 qv(dq.x, dq.y, dq.z);
					const float qv_len = qv.length();
					col.angular_vel = (qv_len > 1e-6f && ang > 1e-6f) ? ((qv / qv_len) * (ang * inv_dt)) : Vec3();
				} else {
					col.angular_vel = Vec3();
				}
			} else {
				col.angular_vel = Vec3();
			}
		} else {
			col.linear_vel = Vec3();
			col.angular_vel = Vec3();
		}

		col.p0 = new_p0;
		col.p1 = new_p1;
		col.prev_p0 = new_p0;
		col.prev_p1 = new_p1;
		col.has_prev = true;
	}
}

void PlayForgeClothWorld::_pack_mesh_vertex_buffer(RegisteredMeshInstance &r_reg) {
	const XPBDMeshClothInstance &inst = *r_reg.solver;
	if (r_reg.upload_primary && r_reg.primary_gpu.buffer_ready) {
		_pack_surface_gpu_buffer(r_reg.primary_gpu, inst.render_out_pos, inst.render_out_normal);
	}
	for (GPUSurfaceBinding &dgpu : r_reg.deformed_gpus) {
		if (!dgpu.buffer_ready) {
			continue;
		}
		const DeformedSurfaceTarget *target = inst.find_deformed_surface(dgpu.target_id);
		if (target != nullptr) {
			_pack_surface_gpu_buffer(dgpu, target->out_pos, target->out_normal);
		}
	}
}

void PlayForgeClothWorld::_upload_mesh_vertex_buffer(const RegisteredMeshInstance &p_reg) {
	RenderingServer *rs = RenderingServer::get_singleton();
	if (rs == nullptr) {
		return;
	}
	const XPBDMeshClothInstance &inst = *p_reg.solver;

	bool has_primary_aabb = false;
	Vec3 merged_min = inst.render_aabb_min;
	Vec3 merged_max = inst.render_aabb_max;

	if (p_reg.upload_primary && p_reg.primary_gpu.buffer_ready && p_reg.primary_gpu.mesh_rid.is_valid()) {
		rs->mesh_surface_update_vertex_region(p_reg.primary_gpu.mesh_rid, p_reg.primary_gpu.surface_index, 0, p_reg.primary_gpu.vertex_buffer);
		has_primary_aabb = true;
	}

	for (const GPUSurfaceBinding &dgpu : p_reg.deformed_gpus) {
		if (!dgpu.buffer_ready || !dgpu.mesh_rid.is_valid()) {
			continue;
		}
		const DeformedSurfaceTarget *target = inst.find_deformed_surface(dgpu.target_id);
		if (target == nullptr) {
			continue;
		}
		rs->mesh_surface_update_vertex_region(dgpu.mesh_rid, dgpu.surface_index, 0, dgpu.vertex_buffer);
		if (dgpu.mesh_rid == p_reg.primary_gpu.mesh_rid) {
			if (!has_primary_aabb) {
				merged_min = target->aabb_min;
				merged_max = target->aabb_max;
				has_primary_aabb = true;
			} else {
				merged_min.x = std::fmin(merged_min.x, target->aabb_min.x);
				merged_min.y = std::fmin(merged_min.y, target->aabb_min.y);
				merged_min.z = std::fmin(merged_min.z, target->aabb_min.z);
				merged_max.x = std::fmax(merged_max.x, target->aabb_max.x);
				merged_max.y = std::fmax(merged_max.y, target->aabb_max.y);
				merged_max.z = std::fmax(merged_max.z, target->aabb_max.z);
			}
		} else {
			const Vector3 amin = to_gd(target->aabb_min);
			const Vector3 amax = to_gd(target->aabb_max);
			const Vector3 size = (amax - amin).max(Vector3(0.01f, 0.01f, 0.01f));
			rs->mesh_set_custom_aabb(dgpu.mesh_rid, AABB(amin, size));
		}
	}

	if (has_primary_aabb && p_reg.primary_gpu.mesh_rid.is_valid()) {
		const Vector3 amin = to_gd(merged_min);
		const Vector3 amax = to_gd(merged_max);
		const Vector3 size = (amax - amin).max(Vector3(0.01f, 0.01f, 0.01f));
		rs->mesh_set_custom_aabb(p_reg.primary_gpu.mesh_rid, AABB(amin, size));
	}
}

int32_t PlayForgeClothWorld::create_mesh_cloth(
		const RID &p_mesh_rid,
		int32_t p_surface_index,
		Skeleton3D *p_skeleton,
		const Array &p_surface_arrays,
		const Dictionary &p_masks,
		const Dictionary &p_config) {
	std::vector<Vec3> r_pos;
	std::vector<Vec3> r_norm;
	std::vector<int32_t> r_idx;
	std::vector<VertexSkinWeights> r_skin;
	if (!extract_surface_geometry(p_surface_arrays, r_pos, r_norm, r_idx, r_skin) || r_idx.size() < 3) {
		return -1;
	}

	std::vector<Xform> inv_binds;
	if (p_skeleton != nullptr) {
		const int32_t bcount = p_skeleton->get_bone_count();
		inv_binds.resize(static_cast<size_t>(bcount));
		for (int32_t b = 0; b < bcount; ++b) {
			inv_binds[b] = to_pc(p_skeleton->get_bone_global_rest(b)).inverse();
		}
		// Override with exact Godot Skin bind poses when provided (critical for imported .glb / FBX characters).
		if (p_config.has("skin")) {
			Skin *skin = Object::cast_to<Skin>(p_config["skin"]);
			if (skin != nullptr) {
				const int32_t bind_count = skin->get_bind_count();
				for (int32_t k = 0; k < bind_count; ++k) {
					int32_t bidx = skin->get_bind_bone(k);
					if (bidx < 0) {
						const String bname = skin->get_bind_name(k);
						if (!bname.is_empty()) {
							bidx = p_skeleton->find_bone(bname);
						}
					}
					if (bidx >= 0 && bidx < bcount) {
						inv_binds[bidx] = to_pc(skin->get_bind_pose(k));
					}
				}
			}
		}
	}

	std::vector<uint8_t> states;
	std::vector<float> max_dist;
	std::vector<float> backstop_dist;
	std::vector<float> stiffness;
	std::vector<float> stitch_weights;
	extract_mask_arrays(p_masks, states, max_dist, backstop_dist, stiffness, stitch_weights);

	MeshClothParams params;
	parse_mesh_cloth_params(p_config, params);

	auto solver = std::make_unique<XPBDMeshClothInstance>();
	if (!solver->configure_mesh(r_pos, r_norm, r_idx, r_skin, states, max_dist, backstop_dist, stiffness, stitch_weights, inv_binds, params)) {
		return -1;
	}

	const int32_t id = next_instance_id++;
	const size_t slot = mesh_instances.size();
	RegisteredMeshInstance reg;
	reg.id = id;
	reg.solver = std::move(solver);
	reg.primary_gpu.target_id = -1;
	reg.primary_gpu.mesh_rid = p_mesh_rid;
	reg.primary_gpu.surface_index = p_surface_index;
	reg.upload_primary = p_config.has("upload_primary") ? bool(p_config["upload_primary"]) : true;
	_prepare_surface_gpu_buffer(reg.primary_gpu, reg.solver->render_vertex_count);
	_ingest_mesh_inputs(*reg.solver, p_skeleton, Transform3D(), Transform3D(), false, 0.0f);
	reg.solver->evaluate_skinned_anim_pose();
	reg.solver->reset();
	_pack_mesh_vertex_buffer(reg);

	mesh_instances.push_back(std::move(reg));
	mesh_id_to_slot[id] = slot;
	return id;
}

bool PlayForgeClothWorld::remove_mesh_cloth(int32_t p_id) {
	const auto it = mesh_id_to_slot.find(p_id);
	if (it == mesh_id_to_slot.end()) {
		return false;
	}
	const size_t slot = it->second;
	const size_t last = mesh_instances.size() - 1;
	if (slot != last) {
		mesh_instances[slot] = std::move(mesh_instances[last]);
		mesh_id_to_slot[mesh_instances[slot].id] = slot;
	}
	mesh_instances.pop_back();
	mesh_id_to_slot.erase(it);
	return true;
}

bool PlayForgeClothWorld::update_mesh_cloth_config(int32_t p_id, const Dictionary &p_config) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	MeshClothParams p = reg->solver->params;
	parse_mesh_cloth_params(p_config, p);
	reg->solver->update_params(p);
	if (p_config.has("upload_primary")) {
		reg->upload_primary = bool(p_config["upload_primary"]);
	}
	return true;
}

bool PlayForgeClothWorld::update_mesh_cloth_masks(int32_t p_id, const Dictionary &p_masks) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	std::vector<uint8_t> states;
	std::vector<float> max_dist;
	std::vector<float> backstop_dist;
	std::vector<float> stiffness;
	std::vector<float> stitch_weights;
	extract_mask_arrays(p_masks, states, max_dist, backstop_dist, stiffness, stitch_weights);
	reg->solver->apply_render_masks(states, max_dist, backstop_dist, stiffness, stitch_weights);
	return true;
}

bool PlayForgeClothWorld::set_mesh_cloth_colliders(int32_t p_id, const Array &p_colliders) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	parse_collider_array(p_colliders, reg->solver->colliders, true);
	return true;
}

bool PlayForgeClothWorld::set_mesh_cloth_state(int32_t p_id, int32_t p_state) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	reg->solver->state = (p_state == 1) ? ClothSimState::SKIN_ONLY : ClothSimState::SIMULATE;
	return true;
}

bool PlayForgeClothWorld::set_mesh_cloth_upload_primary(int32_t p_id, bool p_upload_primary) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	reg->upload_primary = p_upload_primary;
	return true;
}

bool PlayForgeClothWorld::reset_mesh_cloth(
		int32_t p_id,
		Skeleton3D *p_skeleton,
		const Transform3D &p_root_transform,
		const Transform3D &p_anchor_transform,
		bool p_has_anchor) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	_ingest_mesh_inputs(*reg->solver, p_skeleton, p_root_transform, p_anchor_transform, p_has_anchor, 0.0f);
	reg->solver->evaluate_skinned_anim_pose();
	reg->solver->reset();
	_pack_mesh_vertex_buffer(*reg);
	_upload_mesh_vertex_buffer(*reg);
	return true;
}

int32_t PlayForgeClothWorld::attach_deformed_surface(
		int32_t p_id,
		const RID &p_mesh_rid,
		int32_t p_surface_index,
		const Array &p_surface_arrays,
		int32_t p_max_tris_per_vert,
		float p_influence_radius,
		bool p_allow_skin_fallback) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return -1;
	}
	std::vector<Vec3> d_pos;
	std::vector<Vec3> d_norm;
	std::vector<int32_t> d_idx;
	std::vector<VertexSkinWeights> d_skin;
	if (!extract_surface_geometry(p_surface_arrays, d_pos, d_norm, d_idx, d_skin)) {
		return -1;
	}
	const int32_t target_id = reg->solver->attach_deformed_surface(
			d_pos, d_norm, d_idx, d_skin,
			p_max_tris_per_vert, p_influence_radius, p_allow_skin_fallback);
	if (target_id < 0) {
		return -1;
	}

	GPUSurfaceBinding gpu;
	gpu.target_id = target_id;
	gpu.mesh_rid = p_mesh_rid;
	gpu.surface_index = p_surface_index;
	_prepare_surface_gpu_buffer(gpu, static_cast<int32_t>(d_pos.size()));
	reg->deformed_gpus.push_back(std::move(gpu));

	_pack_mesh_vertex_buffer(*reg);
	return target_id;
}

bool PlayForgeClothWorld::clear_deformed_surfaces(int32_t p_id) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	reg->solver->clear_deformed_surfaces();
	reg->deformed_gpus.clear();
	return true;
}

bool PlayForgeClothWorld::set_deformed_surface_explode(int32_t p_id, int32_t p_target_id, float p_explode_offset) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	const bool ok = reg->solver->set_deformed_surface_explode(p_target_id, p_explode_offset);
	if (ok) {
		reg->solver->reconstruct_render_mesh();
		_pack_mesh_vertex_buffer(*reg);
		_upload_mesh_vertex_buffer(*reg);
	}
	return ok;
}

PackedVector3Array PlayForgeClothWorld::get_mesh_cloth_deformed_vertices(int32_t p_id, int32_t p_target_id) const {
	PackedVector3Array out;
	const RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return out;
	}
	const DeformedSurfaceTarget *target = reg->solver->find_deformed_surface(p_target_id);
	if (target == nullptr) {
		return out;
	}
	out.resize(target->vertex_count);
	for (int32_t i = 0; i < target->vertex_count; ++i) {
		out.set(i, to_gd(target->out_pos[i]));
	}
	return out;
}

PackedByteArray PlayForgeClothWorld::save_mesh_cloth_state(int32_t p_id) const {
	PackedByteArray bytes;
	const RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return bytes;
	}
	const MeshClothSnapshot snap = reg->solver->capture_snapshot();
	const int32_t n = static_cast<int32_t>(snap.pos.size());
	const size_t header_sz = sizeof(int32_t) + sizeof(Xform) * 2 + sizeof(double) + sizeof(uint8_t);
	const size_t total_sz = header_sz + static_cast<size_t>(n) * sizeof(Vec3) * 3;
	bytes.resize(static_cast<int64_t>(total_sz));
	uint8_t *w = bytes.ptrw();
	size_t off = 0;
	std::memcpy(w + off, &n, sizeof(int32_t)); off += sizeof(int32_t);
	std::memcpy(w + off, &snap.prev_sim_root, sizeof(Xform)); off += sizeof(Xform);
	std::memcpy(w + off, &snap.prev_motion_root, sizeof(Xform)); off += sizeof(Xform);
	std::memcpy(w + off, &snap.sim_time, sizeof(double)); off += sizeof(double);
	const uint8_t init_b = snap.initialized ? 1 : 0;
	std::memcpy(w + off, &init_b, sizeof(uint8_t)); off += sizeof(uint8_t);
	if (n > 0) {
		const size_t vec_bytes = static_cast<size_t>(n) * sizeof(Vec3);
		std::memcpy(w + off, snap.pos.data(), vec_bytes); off += vec_bytes;
		std::memcpy(w + off, snap.prev_pos.data(), vec_bytes); off += vec_bytes;
		std::memcpy(w + off, snap.prev_anim_pos.data(), vec_bytes);
	}
	return bytes;
}

bool PlayForgeClothWorld::restore_mesh_cloth_state(int32_t p_id, const PackedByteArray &p_bytes) {
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return false;
	}
	const size_t header_sz = sizeof(int32_t) + sizeof(Xform) * 2 + sizeof(double) + sizeof(uint8_t);
	if (static_cast<size_t>(p_bytes.size()) < header_sz) {
		return false;
	}
	const uint8_t *r = p_bytes.ptr();
	size_t off = 0;
	int32_t n = 0;
	MeshClothSnapshot snap;
	uint8_t init_b = 0;
	std::memcpy(&n, r + off, sizeof(int32_t)); off += sizeof(int32_t);
	std::memcpy(&snap.prev_sim_root, r + off, sizeof(Xform)); off += sizeof(Xform);
	std::memcpy(&snap.prev_motion_root, r + off, sizeof(Xform)); off += sizeof(Xform);
	std::memcpy(&snap.sim_time, r + off, sizeof(double)); off += sizeof(double);
	std::memcpy(&init_b, r + off, sizeof(uint8_t)); off += sizeof(uint8_t);
	snap.initialized = (init_b != 0);
	const size_t expected = header_sz + static_cast<size_t>(n) * sizeof(Vec3) * 3;
	if (n < 0 || static_cast<size_t>(p_bytes.size()) != expected) {
		return false;
	}
	snap.pos.resize(static_cast<size_t>(n));
	snap.prev_pos.resize(static_cast<size_t>(n));
	snap.prev_anim_pos.resize(static_cast<size_t>(n));
	if (n > 0) {
		const size_t vec_bytes = static_cast<size_t>(n) * sizeof(Vec3);
		std::memcpy(snap.pos.data(), r + off, vec_bytes); off += vec_bytes;
		std::memcpy(snap.prev_pos.data(), r + off, vec_bytes); off += vec_bytes;
		std::memcpy(snap.prev_anim_pos.data(), r + off, vec_bytes);
	}
	const bool ok = reg->solver->restore_snapshot(snap);
	if (ok) {
		_pack_mesh_vertex_buffer(*reg);
	}
	return ok;
}

Dictionary PlayForgeClothWorld::step_mesh_cloth(
		int32_t p_id,
		double p_delta,
		Skeleton3D *p_skeleton,
		const Transform3D &p_root_transform,
		const Transform3D &p_anchor_transform,
		bool p_has_anchor,
		bool p_culled,
		bool p_upload_to_gpu) {
	Dictionary stats;
	RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		stats["ok"] = false;
		return stats;
	}

	const auto t0 = std::chrono::steady_clock::now();
	reg->solver->culled = p_culled;
	_ingest_mesh_inputs(*reg->solver, p_skeleton, p_root_transform, p_anchor_transform, p_has_anchor, static_cast<float>(p_delta));
	const auto t1 = std::chrono::steady_clock::now();
	reg->solver->step(static_cast<float>(p_delta), wind);
	_pack_mesh_vertex_buffer(*reg);
	const auto t2 = std::chrono::steady_clock::now();
	if (p_upload_to_gpu && !p_culled) {
		_upload_mesh_vertex_buffer(*reg);
	}
	const auto t3 = std::chrono::steady_clock::now();

	stats["ok"] = true;
	stats["culled"] = reg->solver->culled;
	stats["teleported"] = reg->solver->teleported_last_step;
	stats["ingest_ms"] = std::chrono::duration<double, std::milli>(t1 - t0).count();
	stats["solve_ms"] = std::chrono::duration<double, std::milli>(t2 - t1).count();
	stats["upload_ms"] = std::chrono::duration<double, std::milli>(t3 - t2).count();
	stats["total_ms"] = std::chrono::duration<double, std::milli>(t3 - t0).count();
	return stats;
}

Dictionary PlayForgeClothWorld::step_mesh_batch_parallel(
		double p_delta,
		const PackedInt32Array &p_instance_ids,
		const Array &p_skeletons,
		const Array &p_root_transforms,
		bool p_enable_culling,
		const Vector3 &p_camera_pos,
		const Vector3 &p_camera_forward,
		float p_frustum_cos,
		bool p_upload_to_gpu) {
	Dictionary stats;
	const int32_t count = static_cast<int32_t>(p_instance_ids.size());
	if (count <= 0 || p_skeletons.size() != count || p_root_transforms.size() != count) {
		stats["ok"] = false;
		return stats;
	}
	if (workers.empty()) {
		_start_pool(0);
	}

	const auto t0 = std::chrono::steady_clock::now();
	active_slots.clear();
	active_slots.reserve(static_cast<size_t>(count));

	const Vec3 cam_pos = to_pc(p_camera_pos);
	const Vec3 cam_fwd = to_pc(p_camera_forward).normalized();

	int32_t culled_count = 0;
	int32_t simulated_count = 0;

	for (int32_t i = 0; i < count; ++i) {
		const int32_t id = p_instance_ids[i];
		const auto it = mesh_id_to_slot.find(id);
		if (it == mesh_id_to_slot.end()) {
			continue;
		}
		const size_t slot = it->second;
		RegisteredMeshInstance &reg = mesh_instances[slot];
		Skeleton3D *sk = Object::cast_to<Skeleton3D>(p_skeletons[i]);
		const Transform3D rt = Transform3D(p_root_transforms[i]);
		const Vector3 world_origin = sk != nullptr ? sk->get_global_transform().origin : rt.origin;

		bool is_culled = false;
		if (p_enable_culling) {
			const Vec3 to_obj = to_pc(world_origin) - cam_pos;
			const float dist = to_obj.length();
			if (reg.solver->params.cull_distance > 0.0f && dist > reg.solver->params.cull_distance) {
				is_culled = true;
			} else if (p_frustum_cos > -0.99f && dist > 1.5f) {
				if (dot(to_obj / dist, cam_fwd) < p_frustum_cos) {
					is_culled = true;
				}
			}
		}

		reg.solver->culled = is_culled;
		if (is_culled) {
			culled_count++;
			continue;
		}

		_ingest_mesh_inputs(*reg.solver, sk, rt, Transform3D(), false, static_cast<float>(p_delta));
		active_slots.push_back(slot);
		simulated_count++;
	}

	const auto t1 = std::chrono::steady_clock::now();

	if (!active_slots.empty()) {
		active_dt = static_cast<float>(p_delta);
		active_batch_kind = BatchKind::MESH_CLOTH;
		if (workers.size() <= 1 || active_slots.size() == 1) {
			for (size_t slot : active_slots) {
				mesh_instances[slot].solver->step(active_dt, wind);
				_pack_mesh_vertex_buffer(mesh_instances[slot]);
			}
		} else {
			next_job_idx.store(0, std::memory_order_relaxed);
			{
				std::lock_guard<std::mutex> lock(pool_mutex);
				workers_remaining = static_cast<int32_t>(workers.size());
				job_generation++;
			}
			cv_start.notify_all();
			{
				std::unique_lock<std::mutex> lock(pool_mutex);
				cv_done.wait(lock, [&]() { return workers_remaining == 0; });
			}
		}
	}

	const auto t2 = std::chrono::steady_clock::now();

	if (p_upload_to_gpu) {
		for (size_t slot : active_slots) {
			_upload_mesh_vertex_buffer(mesh_instances[slot]);
		}
	}

	const auto t3 = std::chrono::steady_clock::now();

	stats["ok"] = true;
	stats["simulated_count"] = simulated_count;
	stats["culled_count"] = culled_count;
	stats["worker_count"] = static_cast<int32_t>(workers.size());
	stats["ingest_ms"] = std::chrono::duration<double, std::milli>(t1 - t0).count();
	stats["worker_ms"] = std::chrono::duration<double, std::milli>(t2 - t1).count();
	stats["upload_ms"] = std::chrono::duration<double, std::milli>(t3 - t2).count();
	stats["total_ms"] = std::chrono::duration<double, std::milli>(t3 - t0).count();
	return stats;
}

PackedVector3Array PlayForgeClothWorld::get_mesh_cloth_render_vertices(int32_t p_id) const {
	PackedVector3Array out;
	const RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return out;
	}
	const XPBDMeshClothInstance &inst = *reg->solver;
	out.resize(inst.render_vertex_count);
	for (int32_t i = 0; i < inst.render_vertex_count; ++i) {
		out.set(i, to_gd(inst.render_out_pos[i]));
	}
	return out;
}

PackedVector3Array PlayForgeClothWorld::get_mesh_cloth_proxy_positions(int32_t p_id) const {
	PackedVector3Array out;
	const RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		return out;
	}
	const XPBDMeshClothInstance &inst = *reg->solver;
	out.resize(inst.proxy_vertex_count);
	for (int32_t i = 0; i < inst.proxy_vertex_count; ++i) {
		const Vec3 wp = inst.has_anchor ? inst.anchor_world.xform(inst.pos[i]) : inst.pos[i];
		out.set(i, to_gd(wp));
	}
	return out;
}

Dictionary PlayForgeClothWorld::get_mesh_cloth_diagnostics(int32_t p_id) const {
	Dictionary d;
	const RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		d["ok"] = false;
		return d;
	}
	const XPBDMeshClothInstance &inst = *reg->solver;
	d["ok"] = true;
	d["backend"] = String(inst.backend_name());
	d["render_vertex_count"] = inst.render_vertex_count;
	d["proxy_vertex_count"] = inst.proxy_vertex_count;
	d["proxy_triangle_count"] = static_cast<int32_t>(inst.proxy_triangles.size() / 3);
	d["reduction_ratio"] = inst.render_vertex_count > 0
			? 1.0f - (static_cast<float>(inst.proxy_vertex_count) / static_cast<float>(inst.render_vertex_count))
			: 0.0f;
	d["edge_count"] = static_cast<int32_t>(inst.edge_constraints.size());
	d["dihedral_bend_count"] = static_cast<int32_t>(inst.bend_constraints.size());
	d["lra_count"] = static_cast<int32_t>(inst.lra_constraints.size());
	d["stitch_count"] = static_cast<int32_t>(inst.stitch_constraints.size());
	d["floating_island_count"] = inst.get_floating_island_vertex_count();
	d["deformed_surface_count"] = static_cast<int32_t>(inst.deformed_targets.size());
	d["collider_count"] = static_cast<int32_t>(inst.colliders.size());
	d["buffer_ready"] = reg->primary_gpu.buffer_ready;
	d["culled"] = inst.culled;
	d["teleported"] = inst.teleported_last_step;
	d["max_edge_stretch_ratio"] = inst.compute_max_edge_stretch_ratio();
	d["max_lra_stretch_ratio"] = inst.compute_max_lra_stretch_ratio();
	d["mean_dihedral_angle_deg"] = inst.compute_mean_dihedral_angle_deg();
	d["max_collider_penetration"] = inst.compute_max_collider_penetration();
	d["max_stitch_distance"] = inst.compute_max_stitch_distance();
	return d;
}

Dictionary PlayForgeClothWorld::get_mesh_cloth_debug_data(int32_t p_id) const {
	Dictionary d;
	const RegisteredMeshInstance *reg = _find_mesh_instance(p_id);
	if (reg == nullptr) {
		d["ok"] = false;
		return d;
	}
	const XPBDMeshClothInstance &inst = *reg->solver;
	const Xform sim_from_skel = inst.has_anchor ? (inst.anchor_world.inverse() * inst.root_world) : inst.root_world;
	const Xform skel_from_sim = sim_from_skel.inverse();

	PackedVector3Array p_local;
	p_local.resize(inst.proxy_vertex_count);
	PackedByteArray p_states;
	p_states.resize(inst.proxy_vertex_count);
	PackedByteArray p_floating;
	p_floating.resize(inst.proxy_vertex_count);
	for (int32_t i = 0; i < inst.proxy_vertex_count; ++i) {
		p_local.set(i, to_gd(skel_from_sim.xform(inst.pos[i])));
		p_states.set(i, static_cast<uint8_t>(inst.proxy_state[i]));
		p_floating.set(i, inst.proxy_is_floating_island[i]);
	}

	PackedInt32Array p_tris;
	p_tris.resize(static_cast<int64_t>(inst.proxy_triangles.size()));
	if (!inst.proxy_triangles.empty()) {
		std::memcpy(p_tris.ptrw(), inst.proxy_triangles.data(), inst.proxy_triangles.size() * sizeof(int32_t));
	}

	PackedInt32Array stitch_pairs;
	stitch_pairs.resize(static_cast<int64_t>(inst.stitch_constraints.size() * 2));
	for (size_t i = 0; i < inst.stitch_constraints.size(); ++i) {
		stitch_pairs.set(static_cast<int64_t>(i * 2), inst.stitch_constraints[i].a);
		stitch_pairs.set(static_cast<int64_t>(i * 2 + 1), inst.stitch_constraints[i].b);
	}

	d["ok"] = true;
	d["proxy_local_positions"] = p_local;
	d["proxy_states"] = p_states;
	d["proxy_floating"] = p_floating;
	d["proxy_triangles"] = p_tris;
	d["stitch_pairs"] = stitch_pairs;
	return d;
}
