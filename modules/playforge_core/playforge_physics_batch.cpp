#include "playforge_physics_batch.h"

#include "core/object/class_db.h"
#include "core/templates/local_vector.h"
#include "servers/physics_3d/physics_server_3d.h"
#include "servers/rendering/rendering_server.h"

static PackedFloat32Array g_playforge_mm_buffer;
struct PlayForgeMmSyncCache {
	RID mm_rid;
	int64_t count = 0;
	int64_t first_rid = 0;
	int64_t last_rid = 0;
	uint64_t last_step_epoch = 0;
	uint64_t last_manual_epoch = 0;
	bool any_still_active = true;
	bool initialized = false;
	LocalVector<uint8_t> was_active;

	void reset() {
		mm_rid = RID();
		count = 0;
		first_rid = 0;
		last_rid = 0;
		last_step_epoch = 0;
		last_manual_epoch = 0;
		any_still_active = true;
		initialized = false;
		was_active.clear();
	}
};
static PlayForgeMmSyncCache g_playforge_mm_cache;

extern "C" void playforge_jolt_set_gsk_mode(int p_mode);
extern "C" int playforge_jolt_get_gsk_mode();
extern "C" void playforge_jolt_set_narrow_stats_enabled(bool p_enabled);
extern "C" void playforge_jolt_reset_narrow_stats();
extern "C" void playforge_jolt_get_narrow_stats(uint64_t *p_out9);
extern "C" void playforge_jolt_set_stage7_flags(int p_flags);
extern "C" int playforge_jolt_get_stage7_flags();
extern "C" void playforge_jolt_set_thread_count(int p_threads);
extern "C" int playforge_jolt_get_thread_count();
extern "C" void playforge_jolt_set_solver_steps(int p_vel_steps, int p_pos_steps);
extern "C" int playforge_jolt_get_velocity_steps();
extern "C" int playforge_jolt_get_position_steps();
extern "C" int64_t playforge_jolt_get_last_step_ns();
extern "C" int64_t playforge_jolt_get_last_step_us();
extern "C" void playforge_jolt_get_sync_epochs(uint64_t *r_step_epoch, uint64_t *r_manual_epoch);
extern "C" int64_t playforge_jolt_sync_multimesh_dirty(const int64_t *p_body_rids, const float *p_custom_r, int64_t p_count, float *r_dst, uint8_t *io_was_active, bool p_full_init, bool *r_any_still_active);
extern "C" int64_t playforge_jolt_create_bodies_batch(uint64_t p_space_id, uint64_t p_shape_id, const Vector3 *p_positions, int64_t p_count, float p_mass, float p_friction, float p_bounce, bool p_can_sleep, uint32_t p_layer, uint32_t p_mask, int64_t *r_out_rids);
extern "C" int64_t playforge_jolt_apply_radial_velocity_batch(const int64_t *p_body_rids, int64_t p_count, const Vector3 &p_center, float p_radius, float p_speed, bool p_wake_all);
extern "C" int64_t playforge_jolt_cast_rays_batch_count(PhysicsDirectSpaceState3D *p_dss, const Vector3 *p_from, const Vector3 *p_to, int64_t p_count, uint32_t p_collision_mask, bool p_collide_with_bodies, bool p_collide_with_areas);
extern "C" bool playforge_jolt_cast_rays_batch(PhysicsDirectSpaceState3D *p_dss, const Vector3 *p_from, const Vector3 *p_to, int64_t p_count, uint32_t p_collision_mask, bool p_collide_with_bodies, bool p_collide_with_areas, float *p_out_7f);

void PlayForgePhysicsBatch::_bind_methods() {
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("sync_multimesh_from_bodies", "multimesh_rid", "body_rids", "custom_data"), &PlayForgePhysicsBatch::sync_multimesh_from_bodies);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("sync_multimesh_from_bodies_scaled", "multimesh_rid", "body_rids", "scales", "colors_rgba"), &PlayForgePhysicsBatch::sync_multimesh_from_bodies_scaled);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("create_bodies_batch", "space_rid", "shape_rid", "positions", "mass", "friction", "bounce", "can_sleep", "collision_layer", "collision_mask"), &PlayForgePhysicsBatch::create_bodies_batch, DEFVAL(1.0f), DEFVAL(0.5f), DEFVAL(0.0f), DEFVAL(true), DEFVAL(1u), DEFVAL(1u));
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("apply_radial_velocity_batch", "body_rids", "center", "radius", "speed", "wake_all"), &PlayForgePhysicsBatch::apply_radial_velocity_batch, DEFVAL(false));
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("cast_rays_batch", "space_rid", "from_points", "to_points", "collision_mask", "collide_with_bodies", "collide_with_areas"), &PlayForgePhysicsBatch::cast_rays_batch, DEFVAL(0xFFFFFFFFu), DEFVAL(true), DEFVAL(false));
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("cast_rays_batch_count", "space_rid", "from_points", "to_points", "collision_mask", "collide_with_bodies", "collide_with_areas"), &PlayForgePhysicsBatch::cast_rays_batch_count, DEFVAL(0xFFFFFFFFu), DEFVAL(true), DEFVAL(false));
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("clear_cache"), &PlayForgePhysicsBatch::clear_cache);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("set_jolt_gsk_mode", "mode"), &PlayForgePhysicsBatch::set_jolt_gsk_mode);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_jolt_gsk_mode"), &PlayForgePhysicsBatch::get_jolt_gsk_mode);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("set_jolt_narrow_stats_enabled", "enabled"), &PlayForgePhysicsBatch::set_jolt_narrow_stats_enabled);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("reset_jolt_narrow_stats"), &PlayForgePhysicsBatch::reset_jolt_narrow_stats);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_jolt_narrow_stats"), &PlayForgePhysicsBatch::get_jolt_narrow_stats);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("set_jolt_stage7_flags", "flags"), &PlayForgePhysicsBatch::set_jolt_stage7_flags);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_jolt_stage7_flags"), &PlayForgePhysicsBatch::get_jolt_stage7_flags);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("set_jolt_thread_count", "threads"), &PlayForgePhysicsBatch::set_jolt_thread_count);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_jolt_thread_count"), &PlayForgePhysicsBatch::get_jolt_thread_count);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("set_jolt_solver_steps", "vel_steps", "pos_steps"), &PlayForgePhysicsBatch::set_jolt_solver_steps);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_jolt_velocity_steps"), &PlayForgePhysicsBatch::get_jolt_velocity_steps);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_jolt_position_steps"), &PlayForgePhysicsBatch::get_jolt_position_steps);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_last_step_ns"), &PlayForgePhysicsBatch::get_last_step_ns);
	ClassDB::bind_static_method("PlayForgePhysicsBatch", D_METHOD("get_last_step_us"), &PlayForgePhysicsBatch::get_last_step_us);
}

int64_t PlayForgePhysicsBatch::sync_multimesh_from_bodies(RID p_multimesh, const PackedInt64Array &p_body_rids, const PackedFloat32Array &p_custom_data) {
	if (!p_multimesh.is_valid()) {
		return 0;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	RenderingServer *rs = RenderingServer::get_singleton();
	if (!ps || !rs) {
		return 0;
	}
	const int64_t count = p_body_rids.size();
	if (count <= 0) {
		return 0;
	}

	const int64_t *rids_ptr = p_body_rids.ptr();
	const float *custom_ptr = (p_custom_data.size() >= count) ? p_custom_data.ptr() : nullptr;

	// PlayForge v7-19 (P0-1): Skip redundant per-render-frame copies/SSBO uploads when physics step_epoch
	// has not advanced, and only refresh active (or just-slept) bodies on subsequent physics ticks.
	uint64_t cur_step_epoch = 0;
	uint64_t cur_manual_epoch = 0;
	playforge_jolt_get_sync_epochs(&cur_step_epoch, &cur_manual_epoch);
	if (cur_step_epoch != 0) {
		const bool same_binding = g_playforge_mm_cache.initialized
				&& g_playforge_mm_cache.mm_rid == p_multimesh
				&& g_playforge_mm_cache.count == count
				&& g_playforge_mm_cache.first_rid == rids_ptr[0]
				&& g_playforge_mm_cache.last_rid == rids_ptr[count - 1];
		if (same_binding && cur_step_epoch == g_playforge_mm_cache.last_step_epoch && cur_manual_epoch == g_playforge_mm_cache.last_manual_epoch) {
			return 0;
		}
		const int64_t needed = count * 16;
		const bool full_init = (!same_binding) || (cur_manual_epoch != g_playforge_mm_cache.last_manual_epoch) || (g_playforge_mm_buffer.size() != needed);
		if (full_init) {
			if (g_playforge_mm_buffer.size() != needed) {
				g_playforge_mm_buffer.resize(needed);
			}
			g_playforge_mm_cache.was_active.resize(count);
			g_playforge_mm_cache.any_still_active = true;
		}
		float *dst = g_playforge_mm_buffer.ptrw();
		const int64_t written = playforge_jolt_sync_multimesh_dirty(rids_ptr, custom_ptr, count, dst, g_playforge_mm_cache.was_active.ptr(), full_init, &g_playforge_mm_cache.any_still_active);
		if (written >= 0) {
			g_playforge_mm_cache.mm_rid = p_multimesh;
			g_playforge_mm_cache.count = count;
			g_playforge_mm_cache.first_rid = rids_ptr[0];
			g_playforge_mm_cache.last_rid = rids_ptr[count - 1];
			g_playforge_mm_cache.last_step_epoch = cur_step_epoch;
			g_playforge_mm_cache.last_manual_epoch = cur_manual_epoch;
			g_playforge_mm_cache.initialized = true;
			if (written > 0) {
				rs->multimesh_set_buffer(p_multimesh, g_playforge_mm_buffer);
			}
			return written;
		}
	}

	const int64_t needed = count * 16;
	if (g_playforge_mm_buffer.size() != needed) {
		g_playforge_mm_buffer.resize(needed);
	}
	float *dst = g_playforge_mm_buffer.ptrw();
	const int64_t written = ps->batch_fill_multimesh_buffer(rids_ptr, custom_ptr, count, dst);
	rs->multimesh_set_buffer(p_multimesh, g_playforge_mm_buffer);
	return written;
}

PackedInt64Array PlayForgePhysicsBatch::create_bodies_batch(RID p_space, RID p_shape, const PackedVector3Array &p_positions, float p_mass, float p_friction, float p_bounce, bool p_can_sleep, uint32_t p_layer, uint32_t p_mask) {
	PackedInt64Array out;
	const int64_t count = p_positions.size();
	if (!p_space.is_valid() || !p_shape.is_valid() || count <= 0) {
		return out;
	}
	out.resize(count);
	const int64_t created = playforge_jolt_create_bodies_batch(p_space.get_id(), p_shape.get_id(), p_positions.ptr(), count, p_mass, p_friction, p_bounce, p_can_sleep, p_layer, p_mask, out.ptrw());
	if (created == count) {
		return out;
	}
	// Fallback for non-Jolt PhysicsServer3D
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	if (!ps) {
		out.clear();
		return out;
	}
	const Vector3 *pos_ptr = p_positions.ptr();
	int64_t *out_ptr = out.ptrw();
	const Transform3D id_xf;
	for (int64_t i = 0; i < count; ++i) {
		RID br = ps->body_create();
		ps->body_set_mode(br, PhysicsServer3D::BODY_MODE_RIGID);
		ps->body_add_shape(br, p_shape, id_xf, false);
		ps->body_set_param(br, PhysicsServer3D::BODY_PARAM_MASS, p_mass);
		ps->body_set_param(br, PhysicsServer3D::BODY_PARAM_FRICTION, p_friction);
		ps->body_set_param(br, PhysicsServer3D::BODY_PARAM_BOUNCE, p_bounce);
		ps->body_set_state(br, PhysicsServer3D::BODY_STATE_CAN_SLEEP, p_can_sleep);
		ps->body_set_collision_layer(br, p_layer);
		ps->body_set_collision_mask(br, p_mask);
		ps->body_set_state(br, PhysicsServer3D::BODY_STATE_TRANSFORM, Transform3D(Basis(), pos_ptr[i]));
		ps->body_set_space(br, p_space);
		out_ptr[i] = static_cast<int64_t>(br.get_id());
	}
	return out;
}

int64_t PlayForgePhysicsBatch::apply_radial_velocity_batch(const PackedInt64Array &p_body_rids, const Vector3 &p_center, float p_radius, float p_speed, bool p_wake_all) {
	const int64_t count = p_body_rids.size();
	if (count <= 0 || p_radius <= 0.0f) {
		return 0;
	}
	const int64_t fast = playforge_jolt_apply_radial_velocity_batch(p_body_rids.ptr(), count, p_center, p_radius, p_speed, p_wake_all);
	if (fast >= 0) {
		return fast;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	if (!ps) {
		return 0;
	}
	const int64_t *rids_ptr = p_body_rids.ptr();
	int64_t affected = 0;
	for (int64_t i = 0; i < count; ++i) {
		RID br = RID::from_uint64(static_cast<uint64_t>(rids_ptr[i]));
		Transform3D xf = ps->body_get_state(br, PhysicsServer3D::BODY_STATE_TRANSFORM);
		Vector3 offset = xf.origin - p_center;
		real_t dist = offset.length();
		if (dist >= p_radius) {
			if (p_wake_all) {
				ps->body_set_state(br, PhysicsServer3D::BODY_STATE_SLEEPING, false);
			}
			continue;
		}
		Vector3 dir = (dist > 0.0001f) ? (offset / dist) : Vector3(0, 1, 0);
		Vector3 dv = dir * (p_speed * (1.0f - dist / p_radius));
		Vector3 cur_v = ps->body_get_state(br, PhysicsServer3D::BODY_STATE_LINEAR_VELOCITY);
		ps->body_set_state(br, PhysicsServer3D::BODY_STATE_SLEEPING, false);
		ps->body_set_state(br, PhysicsServer3D::BODY_STATE_LINEAR_VELOCITY, cur_v + dv);
		affected++;
	}
	return affected;
}

int64_t PlayForgePhysicsBatch::sync_multimesh_from_bodies_scaled(RID p_multimesh, const PackedInt64Array &p_body_rids, const PackedVector3Array &p_scales, const PackedFloat32Array &p_colors_rgba) {
	if (!p_multimesh.is_valid()) {
		return 0;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	RenderingServer *rs = RenderingServer::get_singleton();
	if (!ps || !rs) {
		return 0;
	}
	const int64_t count = p_body_rids.size();
	if (count <= 0) {
		return 0;
	}

	const bool has_colors = (p_colors_rgba.size() >= count * 4);
	const int64_t needed = count * (has_colors ? 16 : 12);
	if (g_playforge_mm_buffer.size() != needed) {
		g_playforge_mm_buffer.resize(needed);
	}

	const int64_t *rids_ptr = p_body_rids.ptr();
	const Vector3 *scales_ptr = (p_scales.size() >= count) ? p_scales.ptr() : nullptr;
	const float *colors_ptr = has_colors ? p_colors_rgba.ptr() : nullptr;
	float *dst = g_playforge_mm_buffer.ptrw();

	const int64_t written = ps->batch_fill_multimesh_buffer_scaled(rids_ptr, scales_ptr, colors_ptr, count, dst);
	rs->multimesh_set_buffer(p_multimesh, g_playforge_mm_buffer);
	return written;
}

PackedFloat32Array PlayForgePhysicsBatch::cast_rays_batch(RID p_space, const PackedVector3Array &p_from, const PackedVector3Array &p_to, uint32_t p_collision_mask, bool p_collide_with_bodies, bool p_collide_with_areas) {
	PackedFloat32Array out;
	if (!p_space.is_valid()) {
		return out;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	if (!ps) {
		return out;
	}
	PhysicsDirectSpaceState3D *dss = ps->space_get_direct_state(p_space);
	if (!dss) {
		return out;
	}
	const int64_t count = MIN(p_from.size(), p_to.size());
	if (count <= 0) {
		return out;
	}
	out.resize(count * 7);
	float *dst = out.ptrw();
	const Vector3 *from_ptr = p_from.ptr();
	const Vector3 *to_ptr = p_to.ptr();

	if (playforge_jolt_cast_rays_batch(dss, from_ptr, to_ptr, count, p_collision_mask, p_collide_with_bodies, p_collide_with_areas, dst)) {
		return out;
	}

	PhysicsDirectSpaceState3D::RayParameters rp;
	rp.collision_mask = p_collision_mask;
	rp.collide_with_bodies = p_collide_with_bodies;
	rp.collide_with_areas = p_collide_with_areas;
	PhysicsDirectSpaceState3D::RayResult rr;

	for (int64_t i = 0; i < count; ++i) {
		rp.from = from_ptr[i];
		rp.to = to_ptr[i];
		float *o = dst + i * 7;
		if (dss->intersect_ray(rp, rr)) {
			o[0] = 1.0f;
			o[1] = (float)rr.position.x;
			o[2] = (float)rr.position.y;
			o[3] = (float)rr.position.z;
			o[4] = (float)rr.normal.x;
			o[5] = (float)rr.normal.y;
			o[6] = (float)rr.normal.z;
		} else {
			o[0] = 0.0f;
			o[1] = 0.0f;
			o[2] = 0.0f;
			o[3] = 0.0f;
			o[4] = 0.0f;
			o[5] = 0.0f;
			o[6] = 0.0f;
		}
	}
	return out;
}

int64_t PlayForgePhysicsBatch::cast_rays_batch_count(RID p_space, const PackedVector3Array &p_from, const PackedVector3Array &p_to, uint32_t p_collision_mask, bool p_collide_with_bodies, bool p_collide_with_areas) {
	if (!p_space.is_valid()) {
		return 0;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	if (!ps) {
		return 0;
	}
	PhysicsDirectSpaceState3D *dss = ps->space_get_direct_state(p_space);
	if (!dss) {
		return 0;
	}
	const int64_t count = MIN(p_from.size(), p_to.size());
	if (count <= 0) {
		return 0;
	}
	const Vector3 *from_ptr = p_from.ptr();
	const Vector3 *to_ptr = p_to.ptr();

	const int64_t fast_hits = playforge_jolt_cast_rays_batch_count(dss, from_ptr, to_ptr, count, p_collision_mask, p_collide_with_bodies, p_collide_with_areas);
	if (fast_hits >= 0) {
		return fast_hits;
	}

	PhysicsDirectSpaceState3D::RayParameters rp;
	rp.collision_mask = p_collision_mask;
	rp.collide_with_bodies = p_collide_with_bodies;
	rp.collide_with_areas = p_collide_with_areas;
	PhysicsDirectSpaceState3D::RayResult rr;

	int64_t hits = 0;
	for (int64_t i = 0; i < count; ++i) {
		rp.from = from_ptr[i];
		rp.to = to_ptr[i];
		if (dss->intersect_ray(rp, rr)) {
			++hits;
		}
	}
	return hits;
}

void PlayForgePhysicsBatch::clear_cache() {
	g_playforge_mm_buffer.clear();
	g_playforge_mm_cache.reset();
}

void PlayForgePhysicsBatch::set_jolt_gsk_mode(int p_mode) {
	playforge_jolt_set_gsk_mode(p_mode);
}

int PlayForgePhysicsBatch::get_jolt_gsk_mode() {
	return playforge_jolt_get_gsk_mode();
}

void PlayForgePhysicsBatch::set_jolt_narrow_stats_enabled(bool p_enabled) {
	playforge_jolt_set_narrow_stats_enabled(p_enabled);
}

void PlayForgePhysicsBatch::reset_jolt_narrow_stats() {
	playforge_jolt_reset_narrow_stats();
}

Dictionary PlayForgePhysicsBatch::get_jolt_narrow_stats() {
	uint64_t s[9] = {};
	playforge_jolt_get_narrow_stats(s);
	Dictionary d;
	d["pair_total"] = (int64_t)s[0];
	d["pair_cache_hits"] = (int64_t)s[1];
	d["pair_cache_misses"] = (int64_t)s[2];
	d["gsk_warm_hits"] = (int64_t)s[3];
	d["gsk_early_sep"] = (int64_t)s[4];
	d["gjk_calls"] = (int64_t)s[5];
	d["gjk_iters"] = (int64_t)s[6];
	d["epa_calls"] = (int64_t)s[7];
	d["narrow_phase_ms"] = (double)s[8] / 1e6;
	return d;
}

void PlayForgePhysicsBatch::set_jolt_stage7_flags(int p_flags) {
	playforge_jolt_set_stage7_flags(p_flags);
}

int PlayForgePhysicsBatch::get_jolt_stage7_flags() {
	return playforge_jolt_get_stage7_flags();
}

void PlayForgePhysicsBatch::set_jolt_thread_count(int p_threads) {
	playforge_jolt_set_thread_count(p_threads);
}

int PlayForgePhysicsBatch::get_jolt_thread_count() {
	return playforge_jolt_get_thread_count();
}

int64_t PlayForgePhysicsBatch::get_last_step_ns() {
	return playforge_jolt_get_last_step_ns();
}

void PlayForgePhysicsBatch::set_jolt_solver_steps(int p_vel_steps, int p_pos_steps) {
	playforge_jolt_set_solver_steps(p_vel_steps, p_pos_steps);
}

int PlayForgePhysicsBatch::get_jolt_velocity_steps() {
	return playforge_jolt_get_velocity_steps();
}

int PlayForgePhysicsBatch::get_jolt_position_steps() {
	return playforge_jolt_get_position_steps();
}

int64_t PlayForgePhysicsBatch::get_last_step_us() {
	return playforge_jolt_get_last_step_us();
}
