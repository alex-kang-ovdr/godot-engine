#include "playforge_cloth_world.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

#include <godot_cpp/core/class_db.hpp>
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
			instances[slot].solver->step(active_dt, wind);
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

	// Compute chain center for radially outward fallback normals (ideal for 360-degree skirts).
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

		// Virtual end particle along the last bone's forward axis.
		const Quat last_rot = to_pc(last_gp.basis.get_rotation_quaternion());
		const Vec3 tip_skel = to_pc(last_gp.origin) + last_rot.rotate(ch.local_axes[bcount - 1]) * ch.segment_lengths[bcount - 1];
		r_inst.anim_pos[p_base + bcount] = sim_from_skel.xform(tip_skel);
	}

	// Compute outward normals per particle for Backstop.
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
				// Radially outward from chain axis (skirts/tunics).
				const Vec3 p = r_inst.anim_pos[base + k];
				Vec3 radial = p - root_centroid;
				// Project orthogonal to chain down direction.
				const Vec3 down = (r_inst.anim_pos[base + bcount] - r_inst.anim_pos[base]).normalized();
				radial -= down * dot(radial, down);
				outward = radial.normalized();
			} else if (ccount >= 2) {
				// Cross product of down vector and lateral neighbor vector (capes/banners).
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

	// Update bone-attached colliders into simulation space.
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
	inst->colliders.clear();
	inst->colliders.reserve(static_cast<size_t>(p_colliders.size()));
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
		inst->colliders.push_back(col);
	}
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

	// Phase 1 (Main Thread): Ingest skeleton poses & perform distance/frustum culling.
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

	// Phase 2 (Worker Pool): Parallel XPBD solve across all non-culled cloth instances.
	if (!active_slots.empty()) {
		active_dt = static_cast<float>(p_delta);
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

	// Phase 3 (Main Thread): Write solved local bone rotations back to Skeleton3D.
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
