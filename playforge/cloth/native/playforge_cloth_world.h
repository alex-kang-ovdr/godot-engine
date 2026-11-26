#pragma once

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <vector>

#include "cloth_solver_backend.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/skeleton3d.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

class PlayForgeClothWorld : public RefCounted {
	GDCLASS(PlayForgeClothWorld, RefCounted);

	struct RegisteredInstance {
		int32_t id = -1;
		std::unique_ptr<playforge_cloth::XPBDBoneClothInstance> solver;
	};

	std::vector<RegisteredInstance> instances;
	std::unordered_map<int32_t, size_t> id_to_slot;
	int32_t next_instance_id = 1;

	playforge_cloth::WindParams wind;

	// Persistent C++ worker thread pool for zero per-tick thread creation overhead.
	std::vector<std::thread> workers;
	std::mutex pool_mutex;
	std::condition_variable cv_start;
	std::condition_variable cv_done;
	uint64_t job_generation = 0;
	int32_t workers_remaining = 0;
	bool stop_pool = false;
	std::atomic<int32_t> next_job_idx{ 0 };
	float active_dt = 0.0f;
	std::vector<size_t> active_slots;

	void _start_pool(int32_t p_thread_count);
	void _stop_pool();
	void _worker_loop(int32_t p_worker_index);

	playforge_cloth::XPBDBoneClothInstance *_find_instance(int32_t p_id) const;
	void _ingest_skeleton_inputs(
			playforge_cloth::XPBDBoneClothInstance &r_inst,
			Skeleton3D *p_skeleton,
			const Transform3D &p_anchor_transform,
			bool p_has_anchor);
	void _write_skeleton_outputs(
			const playforge_cloth::XPBDBoneClothInstance &p_inst,
			Skeleton3D *p_skeleton);

protected:
	static void _bind_methods();

public:
	PlayForgeClothWorld() = default;
	~PlayForgeClothWorld() override;

	void configure_worker_pool(int32_t p_thread_count = 0);
	int32_t get_worker_count() const { return static_cast<int32_t>(workers.size()); }

	void set_wind(const Vector3 &p_direction, float p_speed, float p_turbulence = 0.25f, float p_frequency = 1.5f, float p_moving_wind_factor = 0.35f);
	Dictionary get_wind() const;

	// Register a multi-chain BoneCloth instance from a Skeleton3D.
	// p_chains: Array of PackedInt32Array (each array is bone indices from root to end).
	// p_config: Dictionary of BoneClothParams fields.
	int32_t create_bone_cloth(Skeleton3D *p_skeleton, const Array &p_chains, const Dictionary &p_config);
	bool remove_bone_cloth(int32_t p_id);
	void clear_all();
	int32_t get_instance_count() const { return static_cast<int32_t>(instances.size()); }

	bool update_bone_cloth_config(int32_t p_id, const Dictionary &p_config);
	bool set_instance_colliders(int32_t p_id, const Array &p_colliders);
	bool set_instance_state(int32_t p_id, int32_t p_state);
	bool reset_instance(int32_t p_id, Skeleton3D *p_skeleton, const Transform3D &p_anchor_transform = Transform3D(), bool p_has_anchor = false);

	// Snapshot / replay for deterministic verification.
	PackedByteArray save_instance_state(int32_t p_id) const;
	bool restore_instance_state(int32_t p_id, const PackedByteArray &p_bytes);

	// Step single instance directly (for SkeletonModifier3D standalone mode).
	Dictionary step_instance(
			int32_t p_id,
			double p_delta,
			Skeleton3D *p_skeleton,
			const Transform3D &p_anchor_transform = Transform3D(),
			bool p_has_anchor = false,
			bool p_culled = false);

	// Step a batch of instances in parallel on the persistent C++ worker pool.
	// p_instance_ids: PackedInt32Array, p_skeletons: Array of Skeleton3D,
	// p_camera_pos / p_camera_forward / p_fov_cos enable distance + cone frustum culling when p_enable_culling is true.
	Dictionary step_batch_parallel(
			double p_delta,
			const PackedInt32Array &p_instance_ids,
			const Array &p_skeletons,
			bool p_enable_culling = false,
			const Vector3 &p_camera_pos = Vector3(),
			const Vector3 &p_camera_forward = Vector3(0.0f, 0.0f, -1.0f),
			float p_frustum_cos = 0.0f);

	// Diagnostics & debug visualization.
	PackedVector3Array get_instance_particle_positions(int32_t p_id) const;
	Dictionary get_instance_diagnostics(int32_t p_id) const;
};

} // namespace godot
