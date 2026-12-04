#pragma once

#include "core/object/object.h"
#include "core/variant/variant.h"

class PlayForgePhysicsBatch : public Object {
	GDCLASS(PlayForgePhysicsBatch, Object);

protected:
	static void _bind_methods();

public:
	static int64_t sync_multimesh_from_bodies(RID p_multimesh, const PackedInt64Array &p_body_rids, const PackedFloat32Array &p_custom_data);
	static int64_t sync_multimesh_from_bodies_scaled(RID p_multimesh, const PackedInt64Array &p_body_rids, const PackedVector3Array &p_scales, const PackedFloat32Array &p_colors_rgba);
	static PackedFloat32Array cast_rays_batch(RID p_space, const PackedVector3Array &p_from, const PackedVector3Array &p_to, uint32_t p_collision_mask = 0xFFFFFFFF, bool p_collide_with_bodies = true, bool p_collide_with_areas = false);
	static int64_t cast_rays_batch_count(RID p_space, const PackedVector3Array &p_from, const PackedVector3Array &p_to, uint32_t p_collision_mask = 0xFFFFFFFF, bool p_collide_with_bodies = true, bool p_collide_with_areas = false);
	static void clear_cache();
	static void set_jolt_gsk_mode(int p_mode);
	static int get_jolt_gsk_mode();
	static void set_jolt_narrow_stats_enabled(bool p_enabled);
	static void reset_jolt_narrow_stats();
	static Dictionary get_jolt_narrow_stats();
	static void set_jolt_stage7_flags(int p_flags);
	static int get_jolt_stage7_flags();
	static void set_jolt_thread_count(int p_threads);
	static int get_jolt_thread_count();
	static void set_jolt_solver_steps(int p_vel_steps, int p_pos_steps);
	static int get_jolt_velocity_steps();
	static int get_jolt_position_steps();
	static int64_t get_last_step_ns();
	static int64_t get_last_step_us();
};
