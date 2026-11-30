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
#include "mesh_cloth_backend.h"

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/classes/skeleton3d.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

class PlayForgeClothWorld : public RefCounted {
	GDCLASS(PlayForgeClothWorld, RefCounted);

	struct RegisteredInstance {
		int32_t id = -1;
		std::unique_ptr<playforge_cloth::XPBDBoneClothInstance> solver;
	};

	struct GPUSurfaceBinding {
		int32_t target_id = -1; // -1 = primary mesh surface, >= 1 = deformed target_id
		RID mesh_rid;
		int32_t surface_index = 0;
		PackedByteArray vertex_buffer;
		uint32_t vertex_stride = 0;
		uint32_t normal_stride = 0;
		uint32_t offset_vertices = 0;
		uint32_t offset_normal = 0;
		bool has_normal_channel = false;
		bool buffer_ready = false;
	};

	struct RegisteredMeshInstance {
		int32_t id = -1;
		std::unique_ptr<playforge_cloth::XPBDMeshClothInstance> solver;
		GPUSurfaceBinding primary_gpu;
		std::vector<GPUSurfaceBinding> deformed_gpus;
		bool upload_primary = true;
	};

	enum class BatchKind : uint8_t {
		BONE_CLOTH = 0,
		MESH_CLOTH = 1,
	};

	std::vector<RegisteredInstance> instances;
	std::unordered_map<int32_t, size_t> id_to_slot;

	std::vector<RegisteredMeshInstance> mesh_instances;
	std::unordered_map<int32_t, size_t> mesh_id_to_slot;

	int32_t next_instance_id = 1;

	playforge_cloth::WindParams wind;

	// Persistent C++ worker thread pool shared across BoneCloth and unified MeshCloth batches.
	std::vector<std::thread> workers;
	std::mutex pool_mutex;
	std::condition_variable cv_start;
	std::condition_variable cv_done;
	uint64_t job_generation = 0;
	int32_t workers_remaining = 0;
	bool stop_pool = false;
	std::atomic<int32_t> next_job_idx{ 0 };
	float active_dt = 0.0f;
	BatchKind active_batch_kind = BatchKind::BONE_CLOTH;
	std::vector<size_t> active_slots;

	void _start_pool(int32_t p_thread_count);
	void _stop_pool();
	void _worker_loop(int32_t p_worker_index);

	playforge_cloth::XPBDBoneClothInstance *_find_instance(int32_t p_id) const;
	RegisteredMeshInstance *_find_mesh_instance(int32_t p_id);
	const RegisteredMeshInstance *_find_mesh_instance(int32_t p_id) const;

	void _ingest_skeleton_inputs(
			playforge_cloth::XPBDBoneClothInstance &r_inst,
			Skeleton3D *p_skeleton,
			const Transform3D &p_anchor_transform,
			bool p_has_anchor);
	void _write_skeleton_outputs(
			const playforge_cloth::XPBDBoneClothInstance &p_inst,
			Skeleton3D *p_skeleton);

	void _prepare_surface_gpu_buffer(GPUSurfaceBinding &r_gpu, int32_t p_expected_vcount);
	void _pack_surface_gpu_buffer(
			GPUSurfaceBinding &r_gpu,
			const std::vector<playforge_cloth::Vec3> &p_pos,
			const std::vector<playforge_cloth::Vec3> &p_norm);
	void _ingest_mesh_inputs(
			playforge_cloth::XPBDMeshClothInstance &r_inst,
			Skeleton3D *p_skeleton,
			const Transform3D &p_root_transform,
			const Transform3D &p_anchor_transform,
			bool p_has_anchor,
			float p_dt);
	void _pack_mesh_vertex_buffer(RegisteredMeshInstance &r_reg);
	void _upload_mesh_vertex_buffer(const RegisteredMeshInstance &p_reg);

protected:
	static void _bind_methods();

public:
	PlayForgeClothWorld() = default;
	~PlayForgeClothWorld() override;

	void configure_worker_pool(int32_t p_thread_count = 0);
	int32_t get_worker_count() const { return static_cast<int32_t>(workers.size()); }

	void set_wind(const Vector3 &p_direction, float p_speed, float p_turbulence = 0.25f, float p_frequency = 1.5f, float p_moving_wind_factor = 0.35f);
	Dictionary get_wind() const;

	// ---- Phase 1: BoneCloth API ----
	int32_t create_bone_cloth(Skeleton3D *p_skeleton, const Array &p_chains, const Dictionary &p_config);
	bool remove_bone_cloth(int32_t p_id);
	void clear_all();
	int32_t get_instance_count() const { return static_cast<int32_t>(instances.size()); }

	bool update_bone_cloth_config(int32_t p_id, const Dictionary &p_config);
	bool set_instance_colliders(int32_t p_id, const Array &p_colliders);
	bool set_instance_state(int32_t p_id, int32_t p_state);
	bool reset_instance(int32_t p_id, Skeleton3D *p_skeleton, const Transform3D &p_anchor_transform = Transform3D(), bool p_has_anchor = false);

	PackedByteArray save_instance_state(int32_t p_id) const;
	bool restore_instance_state(int32_t p_id, const PackedByteArray &p_bytes);

	Dictionary step_instance(
			int32_t p_id,
			double p_delta,
			Skeleton3D *p_skeleton,
			const Transform3D &p_anchor_transform = Transform3D(),
			bool p_has_anchor = false,
			bool p_culled = false);

	Dictionary step_batch_parallel(
			double p_delta,
			const PackedInt32Array &p_instance_ids,
			const Array &p_skeletons,
			bool p_enable_culling = false,
			const Vector3 &p_camera_pos = Vector3(),
			const Vector3 &p_camera_forward = Vector3(0.0f, 0.0f, -1.0f),
			float p_frustum_cos = 0.0f);

	PackedVector3Array get_instance_particle_positions(int32_t p_id) const;
	Dictionary get_instance_diagnostics(int32_t p_id) const;

	// ---- Phase 2 & 3: Unified StaticMesh + SkeletalMesh Cloth API ----
	int32_t create_mesh_cloth(
			const RID &p_mesh_rid,
			int32_t p_surface_index,
			Skeleton3D *p_skeleton,
			const Array &p_surface_arrays,
			const Dictionary &p_masks,
			const Dictionary &p_config);
	bool remove_mesh_cloth(int32_t p_id);
	int32_t get_mesh_instance_count() const { return static_cast<int32_t>(mesh_instances.size()); }

	bool update_mesh_cloth_config(int32_t p_id, const Dictionary &p_config);
	bool update_mesh_cloth_masks(int32_t p_id, const Dictionary &p_masks);
	bool set_mesh_cloth_colliders(int32_t p_id, const Array &p_colliders);
	bool set_mesh_cloth_state(int32_t p_id, int32_t p_state);
	bool set_mesh_cloth_upload_primary(int32_t p_id, bool p_upload_primary);
	bool reset_mesh_cloth(
			int32_t p_id,
			Skeleton3D *p_skeleton,
			const Transform3D &p_root_transform = Transform3D(),
			const Transform3D &p_anchor_transform = Transform3D(),
			bool p_has_anchor = false);

	// Multi-Triangle Sim-Section -> Display-Section deformation attachment.
	int32_t attach_deformed_surface(
			int32_t p_id,
			const RID &p_mesh_rid,
			int32_t p_surface_index,
			const Array &p_surface_arrays,
			int32_t p_max_tris_per_vert = 4,
			float p_influence_radius = 0.25f,
			bool p_allow_skin_fallback = false);
	bool clear_deformed_surfaces(int32_t p_id);
	bool set_deformed_surface_explode(int32_t p_id, int32_t p_target_id, float p_explode_offset);
	PackedVector3Array get_mesh_cloth_deformed_vertices(int32_t p_id, int32_t p_target_id) const;

	PackedByteArray save_mesh_cloth_state(int32_t p_id) const;
	bool restore_mesh_cloth_state(int32_t p_id, const PackedByteArray &p_bytes);

	Dictionary step_mesh_cloth(
			int32_t p_id,
			double p_delta,
			Skeleton3D *p_skeleton,
			const Transform3D &p_root_transform,
			const Transform3D &p_anchor_transform = Transform3D(),
			bool p_has_anchor = false,
			bool p_culled = false,
			bool p_upload_to_gpu = true);

	Dictionary step_mesh_batch_parallel(
			double p_delta,
			const PackedInt32Array &p_instance_ids,
			const Array &p_skeletons,
			const Array &p_root_transforms,
			bool p_enable_culling = false,
			const Vector3 &p_camera_pos = Vector3(),
			const Vector3 &p_camera_forward = Vector3(0.0f, 0.0f, -1.0f),
			float p_frustum_cos = 0.0f,
			bool p_upload_to_gpu = true);

	PackedVector3Array get_mesh_cloth_render_vertices(int32_t p_id) const;
	PackedVector3Array get_mesh_cloth_proxy_positions(int32_t p_id) const;
	Dictionary get_mesh_cloth_diagnostics(int32_t p_id) const;
	Dictionary get_mesh_cloth_debug_data(int32_t p_id) const;
};

} // namespace godot
