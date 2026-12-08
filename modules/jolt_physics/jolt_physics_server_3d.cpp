/**************************************************************************/
/*  jolt_physics_server_3d.cpp                                            */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#include "jolt_physics_server_3d.h"
#include "jolt_project_settings.h"

#include "joints/jolt_cone_twist_joint_3d.h"
#include "joints/jolt_generic_6dof_joint_3d.h"
#include "joints/jolt_hinge_joint_3d.h"
#include "joints/jolt_joint_3d.h"
#include "joints/jolt_pin_joint_3d.h"
#include "joints/jolt_slider_joint_3d.h"
#include "objects/jolt_area_3d.h"
#include "objects/jolt_body_3d.h"
#include "objects/jolt_soft_body_3d.h"
#include "shapes/jolt_box_shape_3d.h"
#include "shapes/jolt_capsule_shape_3d.h"
#include "shapes/jolt_concave_polygon_shape_3d.h"
#include "shapes/jolt_convex_polygon_shape_3d.h"
#include "shapes/jolt_cylinder_shape_3d.h"
#include "shapes/jolt_height_map_shape_3d.h"
#include "shapes/jolt_separation_ray_shape_3d.h"
#include "shapes/jolt_sphere_shape_3d.h"
#include "shapes/jolt_world_boundary_shape_3d.h"
#include "spaces/jolt_job_system.h"
#include "spaces/jolt_physics_direct_space_state_3d.h"
#include "spaces/jolt_space_3d.h"
#include "spaces/jolt_temp_allocator.h"

#include "core/config/project_settings.h"
#include "core/object/worker_thread_pool.h"
#include "core/os/os.h"

#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Physics/PhysicsSettings.h>
#ifndef WEB_ENABLED
#include <Jolt/Core/JobSystemThreadPool.h>
#elif !defined(THREADS_ENABLED)
#include <Jolt/Core/JobSystemSingleThreaded.h>
#endif

#include <atomic>
#include <chrono>

#ifndef WEB_ENABLED
static JPH::JobSystemThreadPool *g_playforge_thread_pool = nullptr;
static JPH::JobSystemThreadPool *g_playforge_med_thread_pool = nullptr;
#endif
static std::atomic<int64_t> g_playforge_last_step_ns{ 0 };
static std::atomic<uint64_t> g_playforge_step_epoch{ 1 };
static std::atomic<uint64_t> g_playforge_manual_xf_epoch{ 1 };

#ifdef ANDROID_ENABLED
#include <dlfcn.h>
#include <sys/syscall.h>
#include <unistd.h>

namespace {
// PlayForge P0-1: Platform-wide Android ADPF (APerformanceHintManager, API 31+, dynamic lookup).
// Registers main physics thread + Jolt worker TIDs with Android PowerHAL so big.LITTLE SoCs
// keep physics workers on Big/Prime cores and proactively boost DVFS without app-side code.
class PlayForgeAndroidAdpf {
	struct APerformanceHintManager;
	struct APerformanceHintSession;
	using GetMgrFn = APerformanceHintManager *(*)();
	using CreateSessFn = APerformanceHintSession *(*)(APerformanceHintManager *, const int32_t *, size_t, int64_t);
	using ReportFn = int (*)(APerformanceHintSession *, int64_t);
	using CloseFn = void (*)(APerformanceHintSession *);

	void *lib = nullptr;
	GetMgrFn fn_get_mgr = nullptr;
	CreateSessFn fn_create = nullptr;
	ReportFn fn_report = nullptr;
	CloseFn fn_close = nullptr;
	APerformanceHintManager *mgr = nullptr;
	APerformanceHintSession *sess = nullptr;
	bool initialized = false;
	bool dirty = true;
	int64_t last_report_ns = 0;
	int64_t window_max_ns = 0;

	void ensure_loaded() {
		if (initialized) {
			return;
		}
		initialized = true;
		lib = dlopen("libandroid.so", RTLD_NOW | RTLD_LOCAL);
		if (!lib) {
			return;
		}
		fn_get_mgr = reinterpret_cast<GetMgrFn>(dlsym(lib, "APerformanceHint_getManager"));
		fn_create = reinterpret_cast<CreateSessFn>(dlsym(lib, "APerformanceHint_createSession"));
		fn_report = reinterpret_cast<ReportFn>(dlsym(lib, "APerformanceHint_reportActualWorkDuration"));
		fn_close = reinterpret_cast<CloseFn>(dlsym(lib, "APerformanceHint_closeSession"));
		if (fn_get_mgr && fn_create && fn_report && fn_close) {
			mgr = fn_get_mgr();
		}
	}

public:
	void mark_dirty() {
		dirty = true;
	}

	void ensure_session(JPH::JobSystemThreadPool *p_pool, int64_t p_target_ns) {
		if (!dirty) {
			return;
		}
		dirty = false;
		ensure_loaded();
		if (!mgr) {
			return;
		}
		if (sess) {
			fn_close(sess);
			sess = nullptr;
		}
		int32_t tids[32] = {};
		size_t count = 0;
		const int32_t main_tid = static_cast<int32_t>(syscall(SYS_gettid));
		if (main_tid > 0) {
			tids[count++] = main_tid;
		}
		if (p_pool) {
			const uint32_t nw = p_pool->GetWorkerThreadIDs(tids + count, static_cast<uint32_t>(32 - count));
			count += nw;
		}
		if (count > 0) {
			const int64_t eff_target = p_target_ns > 0 ? p_target_ns : 16666667LL;
			sess = fn_create(mgr, tids, count, eff_target);
			if (sess) {
				// Prime PowerHAL thread placement once at session creation (avoids per-tick Binder IPC).
				fn_report(sess, eff_target);
				last_report_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
				window_max_ns = 0;
				print_line(vformat("[PlayForge-ADPF] PerformanceHintSession active (%d physics threads, target=%.2fms)", (int)count, (double)eff_target / 1e6));
			}
		}
	}

	void report(int64_t p_actual_ns, int64_t p_now_ns) {
		if (!sess || !fn_report || p_actual_ns <= 0) {
			return;
		}
		if (p_actual_ns > window_max_ns) {
			window_max_ns = p_actual_ns;
		}
		// PlayForge v7-6: APerformanceHint_reportActualWorkDuration() performs a synchronous Binder IPC
		// (~250-350 us on Android PowerHAL). Throttle to <= 4 Hz (every 250 ms) and only when step work
		// actually exceeds 1.5 ms, eliminating 99.5% of Binder overhead on light/medium scenes (#0: 0.28ms -> ~0.01ms).
		constexpr int64_t kReportIntervalNs = 250000000LL; // 250 ms
		constexpr int64_t kHeavyThresholdNs = 1500000LL;   // 1.5 ms
		if ((p_now_ns - last_report_ns) >= kReportIntervalNs) {
			last_report_ns = p_now_ns;
			const int64_t to_report = window_max_ns;
			window_max_ns = 0;
			if (to_report >= kHeavyThresholdNs) {
				fn_report(sess, to_report);
			}
		}
	}

	void shutdown() {
		if (sess && fn_close) {
			fn_close(sess);
			sess = nullptr;
		}
		dirty = true;
	}
};

static PlayForgeAndroidAdpf g_playforge_adpf;
} // namespace
#endif

JoltPhysicsServer3D::JoltPhysicsServer3D(bool p_on_separate_thread) :
		on_separate_thread(p_on_separate_thread) {
	singleton = this;
}

JoltPhysicsServer3D::~JoltPhysicsServer3D() {
	if (singleton == this) {
		singleton = nullptr;
	}
}

RID JoltPhysicsServer3D::world_boundary_shape_create() {
	JoltShape3D *shape = memnew(JoltWorldBoundaryShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::separation_ray_shape_create() {
	JoltShape3D *shape = memnew(JoltSeparationRayShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::sphere_shape_create() {
	JoltShape3D *shape = memnew(JoltSphereShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::box_shape_create() {
	JoltShape3D *shape = memnew(JoltBoxShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::capsule_shape_create() {
	JoltShape3D *shape = memnew(JoltCapsuleShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::cylinder_shape_create() {
	JoltShape3D *shape = memnew(JoltCylinderShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::convex_polygon_shape_create() {
	JoltShape3D *shape = memnew(JoltConvexPolygonShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::concave_polygon_shape_create() {
	JoltShape3D *shape = memnew(JoltConcavePolygonShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::heightmap_shape_create() {
	JoltShape3D *shape = memnew(JoltHeightMapShape3D);
	RID rid = shape_owner.make_rid(shape);
	shape->set_rid(rid);
	return rid;
}

RID JoltPhysicsServer3D::custom_shape_create() {
	ERR_FAIL_V_MSG(RID(), "Custom shapes are not supported.");
}

void JoltPhysicsServer3D::shape_set_data(RID p_shape, const Variant &p_data) {
	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	shape->set_data(p_data);
}

Variant JoltPhysicsServer3D::shape_get_data(RID p_shape) const {
	const JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL_V(shape, Variant());

	return shape->get_data();
}

void JoltPhysicsServer3D::shape_set_custom_solver_bias(RID p_shape, real_t p_bias) {
	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	shape->set_solver_bias((float)p_bias);
}

PhysicsServer3D::ShapeType JoltPhysicsServer3D::shape_get_type(RID p_shape) const {
	const JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL_V(shape, SHAPE_CUSTOM);

	return shape->get_type();
}

void JoltPhysicsServer3D::shape_set_margin(RID p_shape, real_t p_margin) {
	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	shape->set_margin((float)p_margin);
}

real_t JoltPhysicsServer3D::shape_get_margin(RID p_shape) const {
	const JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL_V(shape, 0.0);

	return (real_t)shape->get_margin();
}

real_t JoltPhysicsServer3D::shape_get_custom_solver_bias(RID p_shape) const {
	const JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL_V(shape, 0.0);

	return (real_t)shape->get_solver_bias();
}

RID JoltPhysicsServer3D::space_create() {
	JoltSpace3D *space = memnew(JoltSpace3D(job_system, temp_allocator));
	RID rid = space_owner.make_rid(space);
	space->set_rid(rid);

	const RID default_area_rid = area_create();
	JoltArea3D *default_area = area_owner.get_or_null(default_area_rid);
	ERR_FAIL_NULL_V(default_area, RID());
	space->set_default_area(default_area);
	default_area->set_space(space);

	return rid;
}

void JoltPhysicsServer3D::space_set_active(RID p_space, bool p_active) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL(space);

	if (p_active) {
		space->set_active(true);
		active_spaces.insert(space);
	} else {
		space->set_active(false);
		active_spaces.erase(space);
	}
}

bool JoltPhysicsServer3D::space_is_active(RID p_space) const {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, false);

	return active_spaces.has(space);
}

void JoltPhysicsServer3D::space_set_param(RID p_space, SpaceParameter p_param, real_t p_value) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL(space);

	space->set_param(p_param, (double)p_value);
}

real_t JoltPhysicsServer3D::space_get_param(RID p_space, SpaceParameter p_param) const {
	const JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, 0.0);

	return (real_t)space->get_param(p_param);
}

PhysicsDirectSpaceState3D *JoltPhysicsServer3D::space_get_direct_state(RID p_space) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, nullptr);
	ERR_FAIL_COND_V_MSG((on_separate_thread && !doing_sync) || space->is_stepping(), nullptr, "Space state is inaccessible right now, wait for iteration or physics process notification.");

	return space->get_direct_state();
}

void JoltPhysicsServer3D::space_set_debug_contacts(RID p_space, int p_max_contacts) {
#ifdef DEBUG_ENABLED
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL(space);

	space->set_max_debug_contacts(p_max_contacts);
#endif
}

PackedVector3Array JoltPhysicsServer3D::space_get_contacts(RID p_space) const {
#ifdef DEBUG_ENABLED
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, PackedVector3Array());

	return space->get_debug_contacts();
#else
	return PackedVector3Array();
#endif
}

int JoltPhysicsServer3D::space_get_contact_count(RID p_space) const {
#ifdef DEBUG_ENABLED
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, 0);

	return space->get_debug_contact_count();
#else
	return 0;
#endif
}

void JoltPhysicsServer3D::space_set_manual_step(RID p_space, bool p_enabled) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL(space);
	ERR_FAIL_COND_MSG(space->is_stepping(), "Cannot switch space manual-step mode while space is stepping.");
	space->set_manual_step(p_enabled);
}

bool JoltPhysicsServer3D::space_is_manual_step(RID p_space) const {
	const JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, false);
	return space->is_manual_step();
}

Error JoltPhysicsServer3D::space_step(RID p_space, real_t p_step, bool p_flush_queries, bool p_suppress_events) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, ERR_INVALID_PARAMETER);
	ERR_FAIL_COND_V_MSG(!space->is_manual_step(), ERR_UNAVAILABLE, "space_step() requires space_set_manual_step(space, true).");
	ERR_FAIL_COND_V_MSG(space->is_stepping(), ERR_BUSY, "space_step() cannot be called re-entrantly while space is stepping.");
	ERR_FAIL_COND_V_MSG(p_step <= 0.0 || !Math::is_finite(p_step), ERR_INVALID_PARAMETER, "space_step() requires a finite positive timestep.");

	if (temp_allocator != nullptr) {
		temp_allocator->maybe_grow_for_next_step();
	}

	if (godot_job_system != nullptr) {
		godot_job_system->pre_step();
	}

	space->step((float)p_step, p_suppress_events);
	g_playforge_step_epoch.fetch_add(1, std::memory_order_release);

	if (godot_job_system != nullptr) {
		godot_job_system->post_step();
	}

	if (p_flush_queries && !p_suppress_events) {
		flushing_queries = true;
		space->call_queries();
		flushing_queries = false;
	}

	return OK;
}

void JoltPhysicsServer3D::space_flush_queries(RID p_space) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL(space);
	ERR_FAIL_COND_MSG(space->is_stepping(), "space_flush_queries() cannot be called while space is stepping.");

	flushing_queries = true;
	space->call_queries();
	flushing_queries = false;
}

int64_t JoltPhysicsServer3D::space_get_step_count(RID p_space) const {
	const JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, 0);
	return (int64_t)space->get_step_count();
}

Dictionary JoltPhysicsServer3D::space_get_capabilities(RID p_space) const {
	JoltSpace3D *space = p_space.is_valid() ? space_owner.get_or_null(p_space) : nullptr;
	if (space != nullptr) {
		return space->get_capabilities();
	}
	Dictionary caps;
	caps["backend_id"] = "JoltPhysics3D";
	caps["backend_revision"] = "jolt-5.2.0-playforge-stage6";
	caps["capability_tier"] = "C2";
	caps["supports_manual_step"] = true;
	caps["supports_native_snapshot"] = true;
	caps["supports_replay_event_suppression"] = true;
	caps["deterministic_same_host"] = true;
	caps["cross_platform_deterministic"] = false;
	caps["snapshot_version"] = 1;
	caps["settings_hash"] = (int64_t)0;
	caps["topology_hash"] = (int64_t)0;
	return caps;
}

Dictionary JoltPhysicsServer3D::space_capture_snapshot(RID p_space, int64_t p_tick) const {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	if (space == nullptr) {
		Dictionary err;
		err["ok"] = false;
		err["error"] = (int)ERR_INVALID_PARAMETER;
		return err;
	}
	return space->capture_snapshot(p_tick);
}

Error JoltPhysicsServer3D::space_restore_snapshot(RID p_space, const Dictionary &p_snapshot) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, ERR_INVALID_PARAMETER);
	return space->restore_snapshot(p_snapshot);
}

int64_t JoltPhysicsServer3D::space_compute_state_hash(RID p_space, real_t p_quantize) const {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL_V(space, 0);
	return (int64_t)space->compute_state_hash(p_quantize);
}

RID JoltPhysicsServer3D::area_create() {
	JoltArea3D *area = memnew(JoltArea3D);
	RID rid = area_owner.make_rid(area);
	area->set_rid(rid);
	return rid;
}

void JoltPhysicsServer3D::area_set_space(RID p_area, RID p_space) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	JoltSpace3D *space = nullptr;

	if (p_space.is_valid()) {
		space = space_owner.get_or_null(p_space);
		ERR_FAIL_NULL(space);
	}

	area->set_space(space);
}

void JoltPhysicsServer3D::soft_body_apply_point_impulse(RID p_body, int p_point_index, const Vector3 &p_impulse) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->apply_vertex_impulse(p_point_index, p_impulse);
}

void JoltPhysicsServer3D::soft_body_apply_point_force(RID p_body, int p_point_index, const Vector3 &p_force) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->apply_vertex_force(p_point_index, p_force);
}

void JoltPhysicsServer3D::soft_body_apply_central_impulse(RID p_body, const Vector3 &p_impulse) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->apply_central_impulse(p_impulse);
}

void JoltPhysicsServer3D::soft_body_apply_central_force(RID p_body, const Vector3 &p_force) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->apply_central_force(p_force);
}

RID JoltPhysicsServer3D::area_get_space(RID p_area) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, RID());

	const JoltSpace3D *space = area->get_space();

	if (space == nullptr) {
		return RID();
	}

	return space->get_rid();
}

void JoltPhysicsServer3D::area_add_shape(RID p_area, RID p_shape, const Transform3D &p_transform, bool p_disabled) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	area->add_shape(shape, p_transform, p_disabled);
}

void JoltPhysicsServer3D::area_set_shape(RID p_area, int p_shape_idx, RID p_shape) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	area->set_shape(p_shape_idx, shape);
}

RID JoltPhysicsServer3D::area_get_shape(RID p_area, int p_shape_idx) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, RID());

	const JoltShape3D *shape = area->get_shape(p_shape_idx);
	ERR_FAIL_NULL_V(shape, RID());

	return shape->get_rid();
}

void JoltPhysicsServer3D::area_set_shape_transform(RID p_area, int p_shape_idx, const Transform3D &p_transform) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_shape_transform(p_shape_idx, p_transform);
}

Transform3D JoltPhysicsServer3D::area_get_shape_transform(RID p_area, int p_shape_idx) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, Transform3D());

	return area->get_shape_transform_scaled(p_shape_idx);
}

int JoltPhysicsServer3D::area_get_shape_count(RID p_area) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, 0);

	return area->get_shape_count();
}

void JoltPhysicsServer3D::area_remove_shape(RID p_area, int p_shape_idx) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->remove_shape(p_shape_idx);
}

void JoltPhysicsServer3D::area_clear_shapes(RID p_area) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->clear_shapes();
}

void JoltPhysicsServer3D::area_set_shape_disabled(RID p_area, int p_shape_idx, bool p_disabled) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_shape_disabled(p_shape_idx, p_disabled);
}

void JoltPhysicsServer3D::area_attach_object_instance_id(RID p_area, ObjectID p_id) {
	RID area_rid = p_area;

	if (space_owner.owns(area_rid)) {
		const JoltSpace3D *space = space_owner.get_or_null(area_rid);
		area_rid = space->get_default_area()->get_rid();
	}

	JoltArea3D *area = area_owner.get_or_null(area_rid);
	ERR_FAIL_NULL(area);

	area->set_instance_id(p_id);
}

ObjectID JoltPhysicsServer3D::area_get_object_instance_id(RID p_area) const {
	RID area_rid = p_area;

	if (space_owner.owns(area_rid)) {
		const JoltSpace3D *space = space_owner.get_or_null(area_rid);
		area_rid = space->get_default_area()->get_rid();
	}

	JoltArea3D *area = area_owner.get_or_null(area_rid);
	ERR_FAIL_NULL_V(area, ObjectID());

	return area->get_instance_id();
}

void JoltPhysicsServer3D::area_set_param(RID p_area, AreaParameter p_param, const Variant &p_value) {
	RID area_rid = p_area;

	if (space_owner.owns(area_rid)) {
		const JoltSpace3D *space = space_owner.get_or_null(area_rid);
		area_rid = space->get_default_area()->get_rid();
	}

	JoltArea3D *area = area_owner.get_or_null(area_rid);
	ERR_FAIL_NULL(area);

	area->set_param(p_param, p_value);
}

Variant JoltPhysicsServer3D::area_get_param(RID p_area, AreaParameter p_param) const {
	RID area_rid = p_area;

	if (space_owner.owns(area_rid)) {
		const JoltSpace3D *space = space_owner.get_or_null(area_rid);
		area_rid = space->get_default_area()->get_rid();
	}

	JoltArea3D *area = area_owner.get_or_null(area_rid);
	ERR_FAIL_NULL_V(area, Variant());

	return area->get_param(p_param);
}

void JoltPhysicsServer3D::area_set_transform(RID p_area, const Transform3D &p_transform) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	return area->set_transform(p_transform);
}

Transform3D JoltPhysicsServer3D::area_get_transform(RID p_area) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, Transform3D());

	return area->get_transform_scaled();
}

void JoltPhysicsServer3D::area_set_collision_mask(RID p_area, uint32_t p_mask) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_collision_mask(p_mask);
}

uint32_t JoltPhysicsServer3D::area_get_collision_mask(RID p_area) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, 0);

	return area->get_collision_mask();
}

void JoltPhysicsServer3D::area_set_collision_layer(RID p_area, uint32_t p_layer) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_collision_layer(p_layer);
}

uint32_t JoltPhysicsServer3D::area_get_collision_layer(RID p_area) const {
	const JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL_V(area, 0);

	return area->get_collision_layer();
}

void JoltPhysicsServer3D::area_set_monitorable(RID p_area, bool p_monitorable) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_monitorable(p_monitorable);
}

void JoltPhysicsServer3D::area_set_monitor_callback(RID p_area, const Callable &p_callback) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_body_monitor_callback(p_callback);
}

void JoltPhysicsServer3D::area_set_area_monitor_callback(RID p_area, const Callable &p_callback) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_area_monitor_callback(p_callback);
}

void JoltPhysicsServer3D::area_set_ray_pickable(RID p_area, bool p_enable) {
	JoltArea3D *area = area_owner.get_or_null(p_area);
	ERR_FAIL_NULL(area);

	area->set_pickable(p_enable);
}

RID JoltPhysicsServer3D::body_create() {
	JoltBody3D *body = memnew(JoltBody3D);
	RID rid = body_owner.make_rid(body);
	body->set_rid(rid);
	return rid;
}

void JoltPhysicsServer3D::body_set_space(RID p_body, RID p_space) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	JoltSpace3D *space = nullptr;

	if (p_space.is_valid()) {
		space = space_owner.get_or_null(p_space);
		ERR_FAIL_NULL(space);
	}

	body->set_space(space);
	g_playforge_manual_xf_epoch.fetch_add(1, std::memory_order_release);
}

RID JoltPhysicsServer3D::body_get_space(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, RID());

	const JoltSpace3D *space = body->get_space();

	if (space == nullptr) {
		return RID();
	}

	return space->get_rid();
}

void JoltPhysicsServer3D::body_set_mode(RID p_body, BodyMode p_mode) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_mode(p_mode);
}

PhysicsServer3D::BodyMode JoltPhysicsServer3D::body_get_mode(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, BODY_MODE_STATIC);

	return body->get_mode();
}

void JoltPhysicsServer3D::body_add_shape(RID p_body, RID p_shape, const Transform3D &p_transform, bool p_disabled) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	body->add_shape(shape, p_transform, p_disabled);
}

void JoltPhysicsServer3D::body_set_shape(RID p_body, int p_shape_idx, RID p_shape) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL(shape);

	body->set_shape(p_shape_idx, shape);
}

RID JoltPhysicsServer3D::body_get_shape(RID p_body, int p_shape_idx) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, RID());

	const JoltShape3D *shape = body->get_shape(p_shape_idx);
	ERR_FAIL_NULL_V(shape, RID());

	return shape->get_rid();
}

void JoltPhysicsServer3D::body_set_shape_transform(RID p_body, int p_shape_idx, const Transform3D &p_transform) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_shape_transform(p_shape_idx, p_transform);
}

Transform3D JoltPhysicsServer3D::body_get_shape_transform(RID p_body, int p_shape_idx) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Transform3D());

	return body->get_shape_transform_scaled(p_shape_idx);
}

int JoltPhysicsServer3D::body_get_shape_count(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_shape_count();
}

void JoltPhysicsServer3D::body_remove_shape(RID p_body, int p_shape_idx) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->remove_shape(p_shape_idx);
}

void JoltPhysicsServer3D::body_clear_shapes(RID p_body) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->clear_shapes();
}

void JoltPhysicsServer3D::body_set_shape_disabled(RID p_body, int p_shape_idx, bool p_disabled) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_shape_disabled(p_shape_idx, p_disabled);
}

void JoltPhysicsServer3D::body_attach_object_instance_id(RID p_body, ObjectID p_id) {
	if (JoltBody3D *body = body_owner.get_or_null(p_body)) {
		body->set_instance_id(p_id);
	} else if (JoltSoftBody3D *soft_body = soft_body_owner.get_or_null(p_body)) {
		soft_body->set_instance_id(p_id);
	} else {
		ERR_FAIL();
	}
}

ObjectID JoltPhysicsServer3D::body_get_object_instance_id(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, ObjectID());

	return body->get_instance_id();
}

void JoltPhysicsServer3D::body_set_enable_continuous_collision_detection(RID p_body, bool p_enable) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_ccd_enabled(p_enable);
}

bool JoltPhysicsServer3D::body_is_continuous_collision_detection_enabled(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, false);

	return body->is_ccd_enabled();
}

void JoltPhysicsServer3D::body_set_collision_layer(RID p_body, uint32_t p_layer) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_collision_layer(p_layer);
}

uint32_t JoltPhysicsServer3D::body_get_collision_layer(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_collision_layer();
}

void JoltPhysicsServer3D::body_set_collision_mask(RID p_body, uint32_t p_mask) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_collision_mask(p_mask);
}

uint32_t JoltPhysicsServer3D::body_get_collision_mask(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_collision_mask();
}

void JoltPhysicsServer3D::body_set_collision_priority(RID p_body, real_t p_priority) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_collision_priority((float)p_priority);
}

real_t JoltPhysicsServer3D::body_get_collision_priority(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_collision_priority();
}

void JoltPhysicsServer3D::body_set_user_flags(RID p_body, uint32_t p_flags) {
	WARN_PRINT("Body user flags are not supported. Any such value will be ignored.");
}

uint32_t JoltPhysicsServer3D::body_get_user_flags(RID p_body) const {
	return 0;
}

void JoltPhysicsServer3D::body_set_param(RID p_body, BodyParameter p_param, const Variant &p_value) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_param(p_param, p_value);
}

Variant JoltPhysicsServer3D::body_get_param(RID p_body, BodyParameter p_param) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Variant());

	return body->get_param(p_param);
}

void JoltPhysicsServer3D::body_reset_mass_properties(RID p_body) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->reset_mass_properties();
}

void JoltPhysicsServer3D::body_set_state(RID p_body, BodyState p_state, const Variant &p_value) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_state(p_state, p_value);
	if (p_state == BODY_STATE_TRANSFORM) {
		g_playforge_manual_xf_epoch.fetch_add(1, std::memory_order_release);
	}
}

Variant JoltPhysicsServer3D::body_get_state(RID p_body, BodyState p_state) const {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Variant());

	return body->get_state(p_state);
}

void JoltPhysicsServer3D::body_apply_central_impulse(RID p_body, const Vector3 &p_impulse) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->apply_central_impulse(p_impulse);
}

void JoltPhysicsServer3D::body_apply_impulse(RID p_body, const Vector3 &p_impulse, const Vector3 &p_position) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->apply_impulse(p_impulse, p_position);
}

void JoltPhysicsServer3D::body_apply_torque_impulse(RID p_body, const Vector3 &p_impulse) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->apply_torque_impulse(p_impulse);
}

void JoltPhysicsServer3D::body_apply_central_force(RID p_body, const Vector3 &p_force) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->apply_central_force(p_force);
}

void JoltPhysicsServer3D::body_apply_force(RID p_body, const Vector3 &p_force, const Vector3 &p_position) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->apply_force(p_force, p_position);
}

void JoltPhysicsServer3D::body_apply_torque(RID p_body, const Vector3 &p_torque) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->apply_torque(p_torque);
}

void JoltPhysicsServer3D::body_add_constant_central_force(RID p_body, const Vector3 &p_force) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->add_constant_central_force(p_force);
}

void JoltPhysicsServer3D::body_add_constant_force(RID p_body, const Vector3 &p_force, const Vector3 &p_position) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->add_constant_force(p_force, p_position);
}

void JoltPhysicsServer3D::body_add_constant_torque(RID p_body, const Vector3 &p_torque) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->add_constant_torque(p_torque);
}

void JoltPhysicsServer3D::body_set_constant_force(RID p_body, const Vector3 &p_force) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_constant_force(p_force);
}

Vector3 JoltPhysicsServer3D::body_get_constant_force(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Vector3());

	return body->get_constant_force();
}

void JoltPhysicsServer3D::body_set_constant_torque(RID p_body, const Vector3 &p_torque) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_constant_torque(p_torque);
}

Vector3 JoltPhysicsServer3D::body_get_constant_torque(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Vector3());

	return body->get_constant_torque();
}

void JoltPhysicsServer3D::body_set_axis_velocity(RID p_body, const Vector3 &p_axis_velocity) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_axis_velocity(p_axis_velocity);
}

void JoltPhysicsServer3D::body_set_axis_lock(RID p_body, BodyAxis p_axis, bool p_lock) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_axis_lock(p_axis, p_lock);
}

bool JoltPhysicsServer3D::body_is_axis_locked(RID p_body, BodyAxis p_axis) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, false);

	return body->is_axis_locked(p_axis);
}

void JoltPhysicsServer3D::body_add_collision_exception(RID p_body, RID p_excepted_body) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->add_collision_exception(p_excepted_body);
}

void JoltPhysicsServer3D::body_remove_collision_exception(RID p_body, RID p_excepted_body) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->remove_collision_exception(p_excepted_body);
}

void JoltPhysicsServer3D::body_get_collision_exceptions(RID p_body, List<RID> *p_exceptions) {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	for (const RID &exception : body->get_collision_exceptions()) {
		p_exceptions->push_back(exception);
	}
}

void JoltPhysicsServer3D::body_set_max_contacts_reported(RID p_body, int p_amount) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_max_contacts_reported(p_amount);
}

int JoltPhysicsServer3D::body_get_max_contacts_reported(RID p_body) const {
	const JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_max_contacts_reported();
}

void JoltPhysicsServer3D::body_set_contacts_reported_depth_threshold(RID p_body, real_t p_threshold) {
	WARN_PRINT("Per-body contact depth threshold is not supported. Any such value will be ignored.");
}

real_t JoltPhysicsServer3D::body_get_contacts_reported_depth_threshold(RID p_body) const {
	return 0.0;
}

void JoltPhysicsServer3D::body_set_omit_force_integration(RID p_body, bool p_enable) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_custom_integrator(p_enable);
}

bool JoltPhysicsServer3D::body_is_omitting_force_integration(RID p_body) const {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, false);

	return body->has_custom_integrator();
}

void JoltPhysicsServer3D::body_set_state_sync_callback(RID p_body, const Callable &p_callable) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_state_sync_callback(p_callable);
}

void JoltPhysicsServer3D::body_set_force_integration_callback(RID p_body, const Callable &p_callable, const Variant &p_userdata) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_custom_integration_callback(p_callable, p_userdata);
}

void JoltPhysicsServer3D::body_set_ray_pickable(RID p_body, bool p_enable) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_pickable(p_enable);
}

bool JoltPhysicsServer3D::body_test_motion(RID p_body, const MotionParameters &p_parameters, MotionResult *r_result) {
	JoltBody3D *body = body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, false);

	JoltSpace3D *space = body->get_space();
	ERR_FAIL_NULL_V(space, false);

	return space->get_direct_state()->body_test_motion(*body, p_parameters, r_result);
}

PhysicsDirectBodyState3D *JoltPhysicsServer3D::body_get_direct_state(RID p_body) {
	ERR_FAIL_COND_V_MSG((on_separate_thread && !doing_sync), nullptr, "Body state is inaccessible right now, wait for iteration or physics process notification.");

	JoltBody3D *body = body_owner.get_or_null(p_body);
	if (unlikely(body == nullptr || body->get_space() == nullptr)) {
		return nullptr;
	}

	ERR_FAIL_COND_V_MSG(body->get_space()->is_stepping(), nullptr, "Body state is inaccessible right now, wait for iteration or physics process notification.");

	return body->get_direct_state();
}

RID JoltPhysicsServer3D::soft_body_create() {
	JoltSoftBody3D *body = memnew(JoltSoftBody3D);
	RID rid = soft_body_owner.make_rid(body);
	body->set_rid(rid);
	return rid;
}

void JoltPhysicsServer3D::soft_body_update_rendering_server(RID p_body, RequiredParam<PhysicsServer3DRenderingServerHandler> rp_rendering_server_handler) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);
	EXTRACT_PARAM_OR_FAIL(p_rendering_server_handler, rp_rendering_server_handler);

	return body->update_rendering_server(p_rendering_server_handler);
}

void JoltPhysicsServer3D::soft_body_set_space(RID p_body, RID p_space) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	JoltSpace3D *space = nullptr;

	if (p_space.is_valid()) {
		space = space_owner.get_or_null(p_space);
		ERR_FAIL_NULL(space);
	}

	body->set_space(space);
	g_playforge_manual_xf_epoch.fetch_add(1, std::memory_order_release);
}

RID JoltPhysicsServer3D::soft_body_get_space(RID p_body) const {
	const JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, RID());

	const JoltSpace3D *space = body->get_space();

	if (space == nullptr) {
		return RID();
	}

	return space->get_rid();
}

void JoltPhysicsServer3D::soft_body_set_mesh(RID p_body, RID p_mesh) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_mesh(p_mesh);
}

AABB JoltPhysicsServer3D::soft_body_get_bounds(RID p_body) const {
	const JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, AABB());

	return body->get_bounds();
}

void JoltPhysicsServer3D::soft_body_set_collision_layer(RID p_body, uint32_t p_layer) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_collision_layer(p_layer);
}

uint32_t JoltPhysicsServer3D::soft_body_get_collision_layer(RID p_body) const {
	const JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_collision_layer();
}

void JoltPhysicsServer3D::soft_body_set_collision_mask(RID p_body, uint32_t p_mask) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_collision_mask(p_mask);
}

uint32_t JoltPhysicsServer3D::soft_body_get_collision_mask(RID p_body) const {
	const JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_collision_mask();
}

void JoltPhysicsServer3D::soft_body_add_collision_exception(RID p_body, RID p_excepted_body) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->add_collision_exception(p_excepted_body);
}

void JoltPhysicsServer3D::soft_body_remove_collision_exception(RID p_body, RID p_excepted_body) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->remove_collision_exception(p_excepted_body);
}

void JoltPhysicsServer3D::soft_body_get_collision_exceptions(RID p_body, List<RID> *p_exceptions) {
	const JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	for (const RID &exception : body->get_collision_exceptions()) {
		p_exceptions->push_back(exception);
	}
}

void JoltPhysicsServer3D::soft_body_set_state(RID p_body, BodyState p_state, const Variant &p_value) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_state(p_state, p_value);
}

Variant JoltPhysicsServer3D::soft_body_get_state(RID p_body, BodyState p_state) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Variant());

	return body->get_state(p_state);
}

void JoltPhysicsServer3D::soft_body_set_transform(RID p_body, const Transform3D &p_transform) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_transform(p_transform);
}

void JoltPhysicsServer3D::soft_body_set_ray_pickable(RID p_body, bool p_enable) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_pickable(p_enable);
}

void JoltPhysicsServer3D::soft_body_set_simulation_precision(RID p_body, int p_precision) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_simulation_precision(p_precision);
}

int JoltPhysicsServer3D::soft_body_get_simulation_precision(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0);

	return body->get_simulation_precision();
}

void JoltPhysicsServer3D::soft_body_set_total_mass(RID p_body, real_t p_total_mass) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_mass((float)p_total_mass);
}

real_t JoltPhysicsServer3D::soft_body_get_total_mass(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_mass();
}

void JoltPhysicsServer3D::soft_body_set_linear_stiffness(RID p_body, real_t p_coefficient) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_stiffness_coefficient((float)p_coefficient);
}

real_t JoltPhysicsServer3D::soft_body_get_linear_stiffness(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_stiffness_coefficient();
}

void JoltPhysicsServer3D::soft_body_set_shrinking_factor(RID p_body, real_t p_shrinking_factor) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_shrinking_factor((float)p_shrinking_factor);
}

real_t JoltPhysicsServer3D::soft_body_get_shrinking_factor(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_shrinking_factor();
}

void JoltPhysicsServer3D::soft_body_set_pressure_coefficient(RID p_body, real_t p_coefficient) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_pressure((float)p_coefficient);
}

real_t JoltPhysicsServer3D::soft_body_get_pressure_coefficient(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_pressure();
}

void JoltPhysicsServer3D::soft_body_set_damping_coefficient(RID p_body, real_t p_coefficient) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_linear_damping((float)p_coefficient);
}

real_t JoltPhysicsServer3D::soft_body_get_damping_coefficient(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_linear_damping();
}

void JoltPhysicsServer3D::soft_body_set_drag_coefficient(RID p_body, real_t p_coefficient) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	return body->set_drag((float)p_coefficient);
}

real_t JoltPhysicsServer3D::soft_body_get_drag_coefficient(RID p_body) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, 0.0);

	return (real_t)body->get_drag();
}

void JoltPhysicsServer3D::soft_body_move_point(RID p_body, int p_point_index, const Vector3 &p_global_position) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->set_vertex_position(p_point_index, p_global_position);
}

Vector3 JoltPhysicsServer3D::soft_body_get_point_global_position(RID p_body, int p_point_index) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, Vector3());

	return body->get_vertex_position(p_point_index);
}

void JoltPhysicsServer3D::soft_body_remove_all_pinned_points(RID p_body) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	body->unpin_all_vertices();
}

void JoltPhysicsServer3D::soft_body_pin_point(RID p_body, int p_point_index, bool p_pin) {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL(body);

	if (p_pin) {
		body->pin_vertex(p_point_index);
	} else {
		body->unpin_vertex(p_point_index);
	}
}

bool JoltPhysicsServer3D::soft_body_is_point_pinned(RID p_body, int p_point_index) const {
	JoltSoftBody3D *body = soft_body_owner.get_or_null(p_body);
	ERR_FAIL_NULL_V(body, false);

	return body->is_vertex_pinned(p_point_index);
}

RID JoltPhysicsServer3D::joint_create() {
	JoltJoint3D *joint = memnew(JoltJoint3D);
	RID rid = joint_owner.make_rid(joint);
	joint->set_rid(rid);
	return rid;
}

void JoltPhysicsServer3D::joint_clear(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	if (joint->get_type() != JOINT_TYPE_MAX) {
		JoltJoint3D *empty_joint = memnew(JoltJoint3D);
		empty_joint->set_rid(joint->get_rid());

		memdelete(joint);
		joint = nullptr;

		joint_owner.replace(p_joint, empty_joint);
	}
}

void JoltPhysicsServer3D::joint_make_pin(RID p_joint, RID p_body_a, const Vector3 &p_local_a, RID p_body_b, const Vector3 &p_local_b) {
	JoltJoint3D *old_joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(old_joint);

	JoltBody3D *body_a = body_owner.get_or_null(p_body_a);
	ERR_FAIL_NULL(body_a);

	JoltBody3D *body_b = body_owner.get_or_null(p_body_b);
	ERR_FAIL_COND(body_a == body_b);

	JoltJoint3D *new_joint = memnew(JoltPinJoint3D(*old_joint, body_a, body_b, p_local_a, p_local_b));

	memdelete(old_joint);
	old_joint = nullptr;

	joint_owner.replace(p_joint, new_joint);
}

void JoltPhysicsServer3D::pin_joint_set_param(RID p_joint, PinJointParam p_param, real_t p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_PIN);
	JoltPinJoint3D *pin_joint = static_cast<JoltPinJoint3D *>(joint);

	pin_joint->set_param(p_param, (double)p_value);
}

real_t JoltPhysicsServer3D::pin_joint_get_param(RID p_joint, PinJointParam p_param) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_PIN, 0.0);
	const JoltPinJoint3D *pin_joint = static_cast<const JoltPinJoint3D *>(joint);

	return (real_t)pin_joint->get_param(p_param);
}

void JoltPhysicsServer3D::pin_joint_set_local_a(RID p_joint, const Vector3 &p_local_a) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_PIN);
	JoltPinJoint3D *pin_joint = static_cast<JoltPinJoint3D *>(joint);

	pin_joint->set_local_a(p_local_a);
}

Vector3 JoltPhysicsServer3D::pin_joint_get_local_a(RID p_joint) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, Vector3());

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_PIN, Vector3());
	const JoltPinJoint3D *pin_joint = static_cast<const JoltPinJoint3D *>(joint);

	return pin_joint->get_local_a();
}

void JoltPhysicsServer3D::pin_joint_set_local_b(RID p_joint, const Vector3 &p_local_b) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_PIN);
	JoltPinJoint3D *pin_joint = static_cast<JoltPinJoint3D *>(joint);

	pin_joint->set_local_b(p_local_b);
}

Vector3 JoltPhysicsServer3D::pin_joint_get_local_b(RID p_joint) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, Vector3());

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_PIN, Vector3());
	const JoltPinJoint3D *pin_joint = static_cast<const JoltPinJoint3D *>(joint);

	return pin_joint->get_local_b();
}

void JoltPhysicsServer3D::joint_make_hinge(RID p_joint, RID p_body_a, const Transform3D &p_hinge_a, RID p_body_b, const Transform3D &p_hinge_b) {
	JoltJoint3D *old_joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(old_joint);

	JoltBody3D *body_a = body_owner.get_or_null(p_body_a);
	ERR_FAIL_NULL(body_a);

	JoltBody3D *body_b = body_owner.get_or_null(p_body_b);
	ERR_FAIL_COND(body_a == body_b);

	JoltJoint3D *new_joint = memnew(JoltHingeJoint3D(*old_joint, body_a, body_b, p_hinge_a, p_hinge_b));

	memdelete(old_joint);
	old_joint = nullptr;

	joint_owner.replace(p_joint, new_joint);
}

void JoltPhysicsServer3D::joint_make_hinge_simple(RID p_joint, RID p_body_a, const Vector3 &p_pivot_a, const Vector3 &p_axis_a, RID p_body_b, const Vector3 &p_pivot_b, const Vector3 &p_axis_b) {
	ERR_FAIL_MSG("Simple hinge joints are not supported when using Jolt Physics.");
}

void JoltPhysicsServer3D::hinge_joint_set_param(RID p_joint, HingeJointParam p_param, real_t p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_HINGE);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->set_param(p_param, (double)p_value);
}

real_t JoltPhysicsServer3D::hinge_joint_get_param(RID p_joint, HingeJointParam p_param) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_HINGE, 0.0);
	const JoltHingeJoint3D *hinge_joint = static_cast<const JoltHingeJoint3D *>(joint);

	return (real_t)hinge_joint->get_param(p_param);
}

void JoltPhysicsServer3D::hinge_joint_set_flag(RID p_joint, HingeJointFlag p_flag, bool p_enabled) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_HINGE);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->set_flag(p_flag, p_enabled);
}

bool JoltPhysicsServer3D::hinge_joint_get_flag(RID p_joint, HingeJointFlag p_flag) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_HINGE, false);
	const JoltHingeJoint3D *hinge_joint = static_cast<const JoltHingeJoint3D *>(joint);

	return hinge_joint->get_flag(p_flag);
}

void JoltPhysicsServer3D::joint_make_slider(RID p_joint, RID p_body_a, const Transform3D &p_local_ref_a, RID p_body_b, const Transform3D &p_local_ref_b) {
	JoltJoint3D *old_joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(old_joint);

	JoltBody3D *body_a = body_owner.get_or_null(p_body_a);
	ERR_FAIL_NULL(body_a);

	JoltBody3D *body_b = body_owner.get_or_null(p_body_b);
	ERR_FAIL_COND(body_a == body_b);

	JoltJoint3D *new_joint = memnew(JoltSliderJoint3D(*old_joint, body_a, body_b, p_local_ref_a, p_local_ref_b));

	memdelete(old_joint);
	old_joint = nullptr;

	joint_owner.replace(p_joint, new_joint);
}

void JoltPhysicsServer3D::slider_joint_set_param(RID p_joint, SliderJointParam p_param, real_t p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_SLIDER);
	JoltSliderJoint3D *slider_joint = static_cast<JoltSliderJoint3D *>(joint);

	return slider_joint->set_param(p_param, (real_t)p_value);
}

real_t JoltPhysicsServer3D::slider_joint_get_param(RID p_joint, SliderJointParam p_param) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_SLIDER, 0.0);
	const JoltSliderJoint3D *slider_joint = static_cast<const JoltSliderJoint3D *>(joint);

	return slider_joint->get_param(p_param);
}

void JoltPhysicsServer3D::joint_make_cone_twist(RID p_joint, RID p_body_a, const Transform3D &p_local_ref_a, RID p_body_b, const Transform3D &p_local_ref_b) {
	JoltJoint3D *old_joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(old_joint);

	JoltBody3D *body_a = body_owner.get_or_null(p_body_a);
	ERR_FAIL_NULL(body_a);

	JoltBody3D *body_b = body_owner.get_or_null(p_body_b);
	ERR_FAIL_COND(body_a == body_b);

	JoltJoint3D *new_joint = memnew(JoltConeTwistJoint3D(*old_joint, body_a, body_b, p_local_ref_a, p_local_ref_b));

	memdelete(old_joint);
	old_joint = nullptr;

	joint_owner.replace(p_joint, new_joint);
}

void JoltPhysicsServer3D::cone_twist_joint_set_param(RID p_joint, ConeTwistJointParam p_param, real_t p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_CONE_TWIST);
	JoltConeTwistJoint3D *cone_twist_joint = static_cast<JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->set_param(p_param, (double)p_value);
}

real_t JoltPhysicsServer3D::cone_twist_joint_get_param(RID p_joint, ConeTwistJointParam p_param) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_CONE_TWIST, 0.0);
	const JoltConeTwistJoint3D *cone_twist_joint = static_cast<const JoltConeTwistJoint3D *>(joint);

	return (real_t)cone_twist_joint->get_param(p_param);
}

void JoltPhysicsServer3D::joint_make_generic_6dof(RID p_joint, RID p_body_a, const Transform3D &p_local_ref_a, RID p_body_b, const Transform3D &p_local_ref_b) {
	JoltJoint3D *old_joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(old_joint);

	JoltBody3D *body_a = body_owner.get_or_null(p_body_a);
	ERR_FAIL_NULL(body_a);

	JoltBody3D *body_b = body_owner.get_or_null(p_body_b);
	ERR_FAIL_COND(body_a == body_b);

	JoltJoint3D *new_joint = memnew(JoltGeneric6DOFJoint3D(*old_joint, body_a, body_b, p_local_ref_a, p_local_ref_b));

	memdelete(old_joint);
	old_joint = nullptr;

	joint_owner.replace(p_joint, new_joint);
}

void JoltPhysicsServer3D::generic_6dof_joint_set_param(RID p_joint, Vector3::Axis p_axis, PhysicsServer3D::G6DOFJointAxisParam p_param, real_t p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_6DOF);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->set_param(p_axis, p_param, (double)p_value);
}

real_t JoltPhysicsServer3D::generic_6dof_joint_get_param(RID p_joint, Vector3::Axis p_axis, PhysicsServer3D::G6DOFJointAxisParam p_param) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_6DOF, 0.0);
	const JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<const JoltGeneric6DOFJoint3D *>(joint);

	return (real_t)g6dof_joint->get_param(p_axis, p_param);
}

void JoltPhysicsServer3D::generic_6dof_joint_set_flag(RID p_joint, Vector3::Axis p_axis, PhysicsServer3D::G6DOFJointAxisFlag p_flag, bool p_enable) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_6DOF);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->set_flag(p_axis, p_flag, p_enable);
}

bool JoltPhysicsServer3D::generic_6dof_joint_get_flag(RID p_joint, Vector3::Axis p_axis, PhysicsServer3D::G6DOFJointAxisFlag p_flag) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_6DOF, false);
	const JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<const JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->get_flag(p_axis, p_flag);
}

PhysicsServer3D::JointType JoltPhysicsServer3D::joint_get_type(RID p_joint) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, JOINT_TYPE_PIN);

	return joint->get_type();
}

void JoltPhysicsServer3D::joint_set_solver_priority(RID p_joint, int p_priority) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	joint->set_solver_priority(p_priority);
}

int JoltPhysicsServer3D::joint_get_solver_priority(RID p_joint) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0);

	return joint->get_solver_priority();
}

void JoltPhysicsServer3D::joint_disable_collisions_between_bodies(RID p_joint, bool p_disable) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	joint->set_collision_disabled(p_disable);
}

bool JoltPhysicsServer3D::joint_is_disabled_collisions_between_bodies(RID p_joint) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	return joint->is_collision_disabled();
}

void JoltPhysicsServer3D::free_rid(RID p_rid) {
	if (JoltShape3D *shape = shape_owner.get_or_null(p_rid)) {
		free_shape(shape);
	} else if (JoltBody3D *body = body_owner.get_or_null(p_rid)) {
		free_body(body);
	} else if (JoltJoint3D *joint = joint_owner.get_or_null(p_rid)) {
		free_joint(joint);
	} else if (JoltArea3D *area = area_owner.get_or_null(p_rid)) {
		free_area(area);
	} else if (JoltSoftBody3D *soft_body = soft_body_owner.get_or_null(p_rid)) {
		free_soft_body(soft_body);
	} else if (JoltSpace3D *space = space_owner.get_or_null(p_rid)) {
		free_space(space);
	} else {
		ERR_FAIL_MSG("Failed to free RID: The specified RID has no owner.");
	}
}

void JoltPhysicsServer3D::set_active(bool p_active) {
	active = p_active;
}

void JoltPhysicsServer3D::init() {
	JPH::PlayForgeApplyPhysicsProfile(JoltProjectSettings::performance_profile);
	const String env_perf_prof = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_PERF_PROFILE").strip_edges();
	if (!env_perf_prof.is_empty()) {
		const int parsed = JPH::PlayForgeParsePhysicsProfileEnv(env_perf_prof.utf8().get_data());
		if (parsed >= 0) {
			JPH::PlayForgeApplyPhysicsProfile(parsed);
		}
	}
	const String env_stage4 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE4");
	if (!env_stage4.is_empty() && env_stage4.is_valid_int()) {
		JPH::g_playforge_stage4_flags.store(env_stage4.to_int(), std::memory_order_relaxed);
	}
	const String env_stage5 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE5");
	if (!env_stage5.is_empty() && env_stage5.is_valid_int()) {
		JPH::g_playforge_stage5_flags.store(env_stage5.to_int(), std::memory_order_relaxed);
	}
	const String env_stage6 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE6");
	if (!env_stage6.is_empty() && env_stage6.is_valid_int()) {
		JPH::g_playforge_stage6_flags.store(env_stage6.to_int(), std::memory_order_relaxed);
	}
	const String env_stage7 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE7");
	if (!env_stage7.is_empty() && env_stage7.is_valid_int()) {
		JPH::g_playforge_stage7_flags.store(env_stage7.to_int(), std::memory_order_relaxed);
	}
	const String env_stage8 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE8");
	if (!env_stage8.is_empty() && env_stage8.is_valid_int()) {
		JPH::g_playforge_stage8_flags.store(env_stage8.to_int(), std::memory_order_relaxed);
	}
	const String env_stage9 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE9");
	if (!env_stage9.is_empty() && env_stage9.is_valid_int()) {
		JPH::g_playforge_stage9_flags.store(env_stage9.to_int(), std::memory_order_relaxed);
	}
	const String env_stage10 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE10");
	if (!env_stage10.is_empty() && env_stage10.is_valid_int()) {
		JPH::g_playforge_stage10_flags.store(env_stage10.to_int(), std::memory_order_relaxed);
	}
	const String env_stage11 = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_STAGE11");
	if (!env_stage11.is_empty() && env_stage11.is_valid_int()) {
		JPH::g_playforge_stage11_flags.store(env_stage11.to_int(), std::memory_order_relaxed);
	}
	const String env_approx = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_APPROX");
	if (!env_approx.is_empty() && env_approx.is_valid_int()) {
		JPH::g_playforge_approx_flags.store(env_approx.to_int(), std::memory_order_relaxed);
	}
	const String env_prof = OS::get_singleton()->get_environment("PLAYFORGE_JOLT_PROFILE");
	if (env_prof == "1" || env_prof == "true") {
		JPH::g_playforge_jolt_profile.store(true, std::memory_order_relaxed);
	}
#ifndef WEB_ENABLED
	int total_threads = OS::get_singleton()->get_processor_count();
#ifdef ANDROID_ENABLED
	// PlayForge P0-1: Match Android big.LITTLE Big+Prime cluster size (<= 4) so workers never spill onto LITTLE cores
	if (total_threads > 4) {
		total_threads = 4;
	}
#endif
	const String env_threads = OS::get_singleton()->get_environment("PLAYFORGE_PHYSICS_THREADS");
	if (!env_threads.is_empty() && env_threads.is_valid_int()) {
		const int req = env_threads.to_int();
		if (req >= 1 && req <= OS::get_singleton()->get_processor_count()) {
			total_threads = req;
		}
	} else if (ProjectSettings::get_singleton() && ProjectSettings::get_singleton()->has_setting("physics/jolt_physics_3d/simulation/max_threads")) {
		const int req = (int)ProjectSettings::get_singleton()->get_setting("physics/jolt_physics_3d/simulation/max_threads");
		if (req >= 1 && req <= OS::get_singleton()->get_processor_count()) {
			total_threads = req;
		}
	}
	const int worker_threads = (total_threads <= 1) ? 0 : (total_threads - 1);
	print_line(vformat("[PlayForge-Jolt] JobSystemThreadPool total_threads=%d workers=%d (cpu=%d)", total_threads, worker_threads, OS::get_singleton()->get_processor_count()));
	g_playforge_thread_pool = new JPH::JobSystemThreadPool(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, worker_threads);
	job_system = g_playforge_thread_pool;
	godot_job_system = nullptr;
#elif !defined(THREADS_ENABLED)
	job_system = new JPH::JobSystemSingleThreaded(JPH::cMaxPhysicsJobs);
	godot_job_system = nullptr;
#else
	godot_job_system = new JoltJobSystem();
	job_system = godot_job_system;
#endif
	temp_allocator = new JoltTempAllocator();
}

void JoltPhysicsServer3D::finish() {
#ifdef ANDROID_ENABLED
	g_playforge_adpf.shutdown();
#endif
	if (temp_allocator != nullptr) {
		delete temp_allocator;
		temp_allocator = nullptr;
	}

	if (job_system != nullptr) {
#ifndef WEB_ENABLED
		g_playforge_thread_pool = nullptr;
		if (g_playforge_med_thread_pool != nullptr) {
			delete g_playforge_med_thread_pool;
			g_playforge_med_thread_pool = nullptr;
		}
#endif
		delete job_system;
		job_system = nullptr;
		godot_job_system = nullptr;
	}
}

void JoltPhysicsServer3D::step(real_t p_step) {
	if (!active) {
		return;
	}

#ifdef ANDROID_ENABLED
	static thread_local bool s_step_thread_affinity_set = false;
	if (unlikely(!s_step_thread_affinity_set && g_playforge_thread_pool != nullptr)) {
		s_step_thread_affinity_set = true;
		g_playforge_thread_pool->EnsureCurrentThreadBigCoreAffinity();
	}
	const int64_t frame_ns = (p_step > 0.0) ? static_cast<int64_t>(p_step * 1e9) : 16666667LL;
	// PlayForge v7-11: Physics step budget is a fraction of frame time (<= 4.0 ms) so 30fps (33.3ms) runs
	// do not report 5-6ms steps as "under budget" and trigger PowerHAL DVFS downclocking.
	const int64_t target_ns = MIN(frame_ns / 4LL, 4000000LL);
	g_playforge_adpf.ensure_session(g_playforge_thread_pool, target_ns);
#endif

	const auto step_t0 = std::chrono::steady_clock::now();

	if (temp_allocator != nullptr) {
		temp_allocator->maybe_grow_for_next_step();
	}

	for (JoltSpace3D *active_space : active_spaces) {
		if (active_space->is_manual_step()) {
			continue;
		}
		if (godot_job_system != nullptr) {
			godot_job_system->pre_step();
		}

		active_space->step((float)p_step);

		if (godot_job_system != nullptr) {
			godot_job_system->post_step();
		}
	}

	const auto step_t1 = std::chrono::steady_clock::now();
	const int64_t step_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(step_t1 - step_t0).count();
	g_playforge_last_step_ns.store(step_ns, std::memory_order_relaxed);
	if (!active_spaces.is_empty()) {
		g_playforge_step_epoch.fetch_add(1, std::memory_order_release);
	}

#ifdef ANDROID_ENABLED
	const int64_t now_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(step_t1.time_since_epoch()).count();
	g_playforge_adpf.report(step_ns, now_ns);
#endif
}

void JoltPhysicsServer3D::sync() {
	doing_sync = true;
}

void JoltPhysicsServer3D::end_sync() {
	doing_sync = false;
}

void JoltPhysicsServer3D::flush_queries() {
	if (!active) {
		return;
	}

	flushing_queries = true;

	for (JoltSpace3D *space : active_spaces) {
		if (space->is_manual_step()) {
			continue;
		}
		space->call_queries();
	}

	flushing_queries = false;

#ifdef DEBUG_ENABLED
	if (godot_job_system != nullptr) {
		godot_job_system->flush_timings();
	}
#endif
}

bool JoltPhysicsServer3D::is_flushing_queries() const {
	return flushing_queries;
}

int JoltPhysicsServer3D::get_process_info(ProcessInfo p_process_info) {
	return 0;
}

int64_t JoltPhysicsServer3D::batch_fill_multimesh_buffer(const int64_t *p_body_rids, const float *p_custom_r, int64_t p_count, float *r_dst) const {
	if (!p_body_rids || !r_dst || p_count <= 0) {
		return 0;
	}

	auto fill_range = [&](int64_t p_start, int64_t p_end) {
		for (int64_t i = p_start; i < p_end; ++i) {
			const RID rid = RID::from_uint64(static_cast<uint64_t>(p_body_rids[i]));
			JoltBody3D *body = body_owner.get_or_null(rid);
			if (unlikely(body == nullptr)) {
				continue;
			}
			float *out = r_dst + i * 16;
			if (likely(body->in_space())) {
				const JPH::Body *jb = body->get_jolt_body();
				const JPH::RMat44 m = jb->GetWorldTransform();
				const JPH::Vec3 c0 = m.GetColumn3(0);
				const JPH::Vec3 c1 = m.GetColumn3(1);
				const JPH::Vec3 c2 = m.GetColumn3(2);
				const JPH::RVec3 t = m.GetTranslation();
				const Vector3 sc = body->get_scale();
				if (likely(sc.x == 1.0f && sc.y == 1.0f && sc.z == 1.0f)) {
					out[0] = c0.GetX();
					out[1] = c1.GetX();
					out[2] = c2.GetX();
					out[3] = (float)t.GetX();
					out[4] = c0.GetY();
					out[5] = c1.GetY();
					out[6] = c2.GetY();
					out[7] = (float)t.GetY();
					out[8] = c0.GetZ();
					out[9] = c1.GetZ();
					out[10] = c2.GetZ();
					out[11] = (float)t.GetZ();
				} else {
					out[0] = c0.GetX() * (float)sc.x;
					out[1] = c1.GetX() * (float)sc.y;
					out[2] = c2.GetX() * (float)sc.z;
					out[3] = (float)t.GetX();
					out[4] = c0.GetY() * (float)sc.x;
					out[5] = c1.GetY() * (float)sc.y;
					out[6] = c2.GetY() * (float)sc.z;
					out[7] = (float)t.GetY();
					out[8] = c0.GetZ() * (float)sc.x;
					out[9] = c1.GetZ() * (float)sc.y;
					out[10] = c2.GetZ() * (float)sc.z;
					out[11] = (float)t.GetZ();
				}
			} else {
				const Transform3D xf = body->get_transform_scaled();
				out[0] = (float)xf.basis.rows[0].x;
				out[1] = (float)xf.basis.rows[0].y;
				out[2] = (float)xf.basis.rows[0].z;
				out[3] = (float)xf.origin.x;
				out[4] = (float)xf.basis.rows[1].x;
				out[5] = (float)xf.basis.rows[1].y;
				out[6] = (float)xf.basis.rows[1].z;
				out[7] = (float)xf.origin.y;
				out[8] = (float)xf.basis.rows[2].x;
				out[9] = (float)xf.basis.rows[2].y;
				out[10] = (float)xf.basis.rows[2].z;
				out[11] = (float)xf.origin.z;
			}
			out[12] = p_custom_r ? p_custom_r[i] : 0.0f;
			out[13] = 0.0f;
			out[14] = 0.0f;
			out[15] = 0.0f;
		}
	};

	constexpr int64_t CHUNK_SIZE = 512;
#ifndef ANDROID_ENABLED
	WorkerThreadPool *wtp = WorkerThreadPool::get_singleton();
	if (p_count >= 4096 && wtp != nullptr) {
		struct BatchCtx {
			decltype(fill_range) *fn;
			int64_t count;
			int64_t chunk_size;
		} ctx{ &fill_range, p_count, CHUNK_SIZE };

		const int num_chunks = (int)((p_count + CHUNK_SIZE - 1) / CHUNK_SIZE);
		WorkerThreadPool::GroupID gid = wtp->add_native_group_task(
				[](void *p_ud, uint32_t p_idx) {
					const BatchCtx *c = static_cast<const BatchCtx *>(p_ud);
					const int64_t start = (int64_t)p_idx * c->chunk_size;
					const int64_t end = MIN(start + c->chunk_size, c->count);
					(*c->fn)(start, end);
				},
				&ctx, num_chunks, -1, true, SNAME("JoltBatchSync"));
		wtp->wait_for_group_task_completion(gid);
	} else
#endif
	{
		fill_range(0, p_count);
	}

	return p_count;
}

int64_t JoltPhysicsServer3D::batch_fill_multimesh_buffer_dirty(const int64_t *p_body_rids, const float *p_custom_r, int64_t p_count, float *r_dst, uint8_t *io_was_active, bool p_full_init, bool *r_any_still_active) const {
	if (!p_body_rids || !r_dst || !io_was_active || p_count <= 0) {
		return 0;
	}

	if (!p_full_init) {
		uint32_t total_active_rb = 0;
		for (const JoltSpace3D *sp : active_spaces) {
			total_active_rb += sp->get_physics_system().GetNumActiveBodies(JPH::EBodyType::RigidBody);
		}
		const bool prev_any = (r_any_still_active != nullptr) ? *r_any_still_active : true;
		if (total_active_rb == 0 && !prev_any) {
			return 0;
		}
	}

	std::atomic<int64_t> total_updated{ 0 };
	std::atomic<bool> any_still_active{ false };

	auto fill_range = [&](int64_t p_start, int64_t p_end) {
		int64_t local_updated = 0;
		bool local_active = false;
		for (int64_t i = p_start; i < p_end; ++i) {
			const RID rid = RID::from_uint64(static_cast<uint64_t>(p_body_rids[i]));
			JoltBody3D *body = body_owner.get_or_null(rid);
			if (unlikely(body == nullptr)) {
				continue;
			}
			float *out = r_dst + i * 16;
			if (likely(body->in_space())) {
				const JPH::Body *jb = body->get_jolt_body();
				const bool active_now = jb->IsActive();
				if (!p_full_init && !active_now && io_was_active[i] == 0) {
					continue;
				}
				io_was_active[i] = active_now ? 1 : 0;
				if (active_now) {
					local_active = true;
				}
				const JPH::RMat44 m = jb->GetWorldTransform();
				const JPH::Vec3 c0 = m.GetColumn3(0);
				const JPH::Vec3 c1 = m.GetColumn3(1);
				const JPH::Vec3 c2 = m.GetColumn3(2);
				const JPH::RVec3 t = m.GetTranslation();
				const Vector3 sc = body->get_scale();
				if (likely(sc.x == 1.0f && sc.y == 1.0f && sc.z == 1.0f)) {
					out[0] = c0.GetX();
					out[1] = c1.GetX();
					out[2] = c2.GetX();
					out[3] = (float)t.GetX();
					out[4] = c0.GetY();
					out[5] = c1.GetY();
					out[6] = c2.GetY();
					out[7] = (float)t.GetY();
					out[8] = c0.GetZ();
					out[9] = c1.GetZ();
					out[10] = c2.GetZ();
					out[11] = (float)t.GetZ();
				} else {
					out[0] = c0.GetX() * (float)sc.x;
					out[1] = c1.GetX() * (float)sc.y;
					out[2] = c2.GetX() * (float)sc.z;
					out[3] = (float)t.GetX();
					out[4] = c0.GetY() * (float)sc.x;
					out[5] = c1.GetY() * (float)sc.y;
					out[6] = c2.GetY() * (float)sc.z;
					out[7] = (float)t.GetY();
					out[8] = c0.GetZ() * (float)sc.x;
					out[9] = c1.GetZ() * (float)sc.y;
					out[10] = c2.GetZ() * (float)sc.z;
					out[11] = (float)t.GetZ();
				}
				if (p_full_init) {
					out[12] = p_custom_r ? p_custom_r[i] : 0.0f;
					out[13] = 0.0f;
					out[14] = 0.0f;
					out[15] = 0.0f;
				}
				local_updated++;
			} else {
				const Transform3D xf = body->get_transform_scaled();
				out[0] = (float)xf.basis.rows[0].x;
				out[1] = (float)xf.basis.rows[0].y;
				out[2] = (float)xf.basis.rows[0].z;
				out[3] = (float)xf.origin.x;
				out[4] = (float)xf.basis.rows[1].x;
				out[5] = (float)xf.basis.rows[1].y;
				out[6] = (float)xf.basis.rows[1].z;
				out[7] = (float)xf.origin.y;
				out[8] = (float)xf.basis.rows[2].x;
				out[9] = (float)xf.basis.rows[2].y;
				out[10] = (float)xf.basis.rows[2].z;
				out[11] = (float)xf.origin.z;
				out[12] = p_custom_r ? p_custom_r[i] : 0.0f;
				out[13] = 0.0f;
				out[14] = 0.0f;
				out[15] = 0.0f;
				io_was_active[i] = 1;
				local_active = true;
				local_updated++;
			}
		}
		if (local_updated > 0) {
			total_updated.fetch_add(local_updated, std::memory_order_relaxed);
		}
		if (local_active) {
			any_still_active.store(true, std::memory_order_relaxed);
		}
	};

	constexpr int64_t CHUNK_SIZE = 512;
#ifndef ANDROID_ENABLED
	WorkerThreadPool *wtp = WorkerThreadPool::get_singleton();
	if (p_count >= 4096 && wtp != nullptr) {
		struct BatchCtx {
			decltype(fill_range) *fn;
			int64_t count;
			int64_t chunk_size;
		} ctx{ &fill_range, p_count, CHUNK_SIZE };

		const int num_chunks = (int)((p_count + CHUNK_SIZE - 1) / CHUNK_SIZE);
		WorkerThreadPool::GroupID gid = wtp->add_native_group_task(
				[](void *p_ud, uint32_t p_idx) {
					const BatchCtx *c = static_cast<const BatchCtx *>(p_ud);
					const int64_t start = (int64_t)p_idx * c->chunk_size;
					const int64_t end = MIN(start + c->chunk_size, c->count);
					(*c->fn)(start, end);
				},
				&ctx, num_chunks, -1, true, SNAME("JoltBatchSyncDirty"));
		wtp->wait_for_group_task_completion(gid);
	} else
#endif
	{
		fill_range(0, p_count);
	}

	if (r_any_still_active != nullptr) {
		*r_any_still_active = any_still_active.load(std::memory_order_relaxed);
	}
	return total_updated.load(std::memory_order_relaxed);
}

int64_t JoltPhysicsServer3D::create_bodies_batch(RID p_space, RID p_shape, const Vector3 *p_positions, int64_t p_count, float p_mass, float p_friction, float p_bounce, bool p_can_sleep, uint32_t p_layer, uint32_t p_mask, int64_t *r_out_rids) {
	if (!p_positions || !r_out_rids || p_count <= 0) {
		return 0;
	}
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	JoltShape3D *shape = shape_owner.get_or_null(p_shape);
	ERR_FAIL_NULL_V(space, 0);
	ERR_FAIL_NULL_V(shape, 0);

	const Variant v_mass(p_mass);
	const Variant v_friction(p_friction);
	const Variant v_bounce(p_bounce);
	const Transform3D identity_xf;

	for (int64_t i = 0; i < p_count; ++i) {
		JoltBody3D *body = memnew(JoltBody3D());
		RID rid = body_owner.make_rid(body);
		body->set_rid(rid);

		body->set_mode(PhysicsServer3D::BODY_MODE_RIGID);
		body->add_shape(shape, identity_xf, false);
		body->set_param(PhysicsServer3D::BODY_PARAM_MASS, v_mass);
		body->set_param(PhysicsServer3D::BODY_PARAM_FRICTION, v_friction);
		body->set_param(PhysicsServer3D::BODY_PARAM_BOUNCE, v_bounce);
		body->set_is_sleep_allowed(p_can_sleep);
		body->set_collision_layer(p_layer);
		body->set_collision_mask(p_mask);
		body->set_transform(Transform3D(Basis(), p_positions[i]));
		body->set_space(space);

		r_out_rids[i] = static_cast<int64_t>(rid.get_id());
	}

	g_playforge_manual_xf_epoch.fetch_add(1, std::memory_order_release);
	return p_count;
}

int64_t JoltPhysicsServer3D::apply_radial_velocity_batch(const int64_t *p_body_rids, int64_t p_count, const Vector3 &p_center, float p_radius, float p_speed, bool p_wake_all) {
	if (!p_body_rids || p_count <= 0 || p_radius <= 0.0f) {
		return 0;
	}
	const double radius_d = (double)p_radius;
	const double radius_sq = radius_d * radius_d;
	const double inv_radius = 1.0 / radius_d;
	const double speed_d = (double)p_speed;
	int64_t affected = 0;

	for (int64_t i = 0; i < p_count; ++i) {
		JoltBody3D *body = body_owner.get_or_null(RID::from_uint64(static_cast<uint64_t>(p_body_rids[i])));
		if (unlikely(body == nullptr || !body->in_space())) {
			continue;
		}
		const JPH::Body *jb = body->get_jolt_body();
		const JPH::RVec3 pos = jb->GetPosition();
		const double dx = (double)pos.GetX() - (double)p_center.x;
		const double dy = (double)pos.GetY() - (double)p_center.y;
		const double dz = (double)pos.GetZ() - (double)p_center.z;
		const double d2 = dx * dx + dy * dy + dz * dz;
		if (d2 >= radius_sq) {
			if (p_wake_all) {
				body->set_is_sleeping(false);
			}
			continue;
		}
		const double dist = sqrt(d2);
		Vector3 dir = (dist > 0.0001) ? Vector3((real_t)(dx / dist), (real_t)(dy / dist), (real_t)(dz / dist)) : Vector3(0, 1, 0);
		const real_t mag = (real_t)(speed_d * (1.0 - dist * inv_radius));
		const JPH::Vec3 cur_v = jb->GetLinearVelocity();
		Vector3 new_v((real_t)cur_v.GetX() + dir.x * mag, (real_t)cur_v.GetY() + dir.y * mag, (real_t)cur_v.GetZ() + dir.z * mag);
		body->set_is_sleeping(false);
		body->set_linear_velocity(new_v);
		affected++;
	}
	return affected;
}

int64_t JoltPhysicsServer3D::batch_fill_multimesh_buffer_scaled(const int64_t *p_body_rids, const Vector3 *p_scales, const float *p_colors_rgba, int64_t p_count, float *r_dst) const {
	if (!p_body_rids || !r_dst || p_count <= 0) {
		return 0;
	}

	const int64_t stride = p_colors_rgba ? 16 : 12;

	auto fill_range = [&](int64_t p_start, int64_t p_end) {
		for (int64_t i = p_start; i < p_end; ++i) {
			const RID rid = RID::from_uint64(static_cast<uint64_t>(p_body_rids[i]));
			JoltBody3D *body = body_owner.get_or_null(rid);
			if (unlikely(body == nullptr)) {
				continue;
			}
			const float sx = p_scales ? (float)p_scales[i].x : 1.0f;
			const float sy = p_scales ? (float)p_scales[i].y : 1.0f;
			const float sz = p_scales ? (float)p_scales[i].z : 1.0f;
			float *out = r_dst + i * stride;
			if (likely(body->in_space())) {
				const JPH::Body *jb = body->get_jolt_body();
				const JPH::RMat44 m = jb->GetWorldTransform();
				const JPH::Vec3 c0 = m.GetColumn3(0);
				const JPH::Vec3 c1 = m.GetColumn3(1);
				const JPH::Vec3 c2 = m.GetColumn3(2);
				const JPH::RVec3 t = m.GetTranslation();
				out[0] = c0.GetX() * sx;
				out[1] = c1.GetX() * sy;
				out[2] = c2.GetX() * sz;
				out[3] = (float)t.GetX();
				out[4] = c0.GetY() * sx;
				out[5] = c1.GetY() * sy;
				out[6] = c2.GetY() * sz;
				out[7] = (float)t.GetY();
				out[8] = c0.GetZ() * sx;
				out[9] = c1.GetZ() * sy;
				out[10] = c2.GetZ() * sz;
				out[11] = (float)t.GetZ();
			} else {
				const Transform3D xf = body->get_transform_scaled();
				out[0] = (float)xf.basis.rows[0].x * sx;
				out[1] = (float)xf.basis.rows[0].y * sy;
				out[2] = (float)xf.basis.rows[0].z * sz;
				out[3] = (float)xf.origin.x;
				out[4] = (float)xf.basis.rows[1].x * sx;
				out[5] = (float)xf.basis.rows[1].y * sy;
				out[6] = (float)xf.basis.rows[1].z * sz;
				out[7] = (float)xf.origin.y;
				out[8] = (float)xf.basis.rows[2].x * sx;
				out[9] = (float)xf.basis.rows[2].y * sy;
				out[10] = (float)xf.basis.rows[2].z * sz;
				out[11] = (float)xf.origin.z;
			}
			if (p_colors_rgba) {
				const float *c = p_colors_rgba + i * 4;
				out[12] = c[0];
				out[13] = c[1];
				out[14] = c[2];
				out[15] = c[3];
			}
		}
	};

#ifndef ANDROID_ENABLED
	constexpr int64_t CHUNK_SIZE = 512;
	WorkerThreadPool *wtp = WorkerThreadPool::get_singleton();
	if (p_count >= 4096 && wtp != nullptr) {
		struct BatchCtx {
			decltype(fill_range) *fn;
			int64_t count;
			int64_t chunk_size;
		} ctx{ &fill_range, p_count, CHUNK_SIZE };

		const int num_chunks = (int)((p_count + CHUNK_SIZE - 1) / CHUNK_SIZE);
		WorkerThreadPool::GroupID gid = wtp->add_native_group_task(
				[](void *p_ud, uint32_t p_idx) {
					const BatchCtx *c = static_cast<const BatchCtx *>(p_ud);
					const int64_t start = (int64_t)p_idx * c->chunk_size;
					const int64_t end = MIN(start + c->chunk_size, c->count);
					(*c->fn)(start, end);
				},
				&ctx, num_chunks, -1, true, SNAME("JoltBatchSyncScaled"));
		wtp->wait_for_group_task_completion(gid);
	} else
#endif
	{
		fill_range(0, p_count);
	}

	return p_count;
}

void JoltPhysicsServer3D::free_space(JoltSpace3D *p_space) {
	ERR_FAIL_NULL(p_space);

	free_area(p_space->get_default_area());
	space_set_active(p_space->get_rid(), false);
	space_owner.free(p_space->get_rid());
	memdelete(p_space);
}

void JoltPhysicsServer3D::free_area(JoltArea3D *p_area) {
	ERR_FAIL_NULL(p_area);

	p_area->set_space(nullptr);
	area_owner.free(p_area->get_rid());
	memdelete(p_area);
}

void JoltPhysicsServer3D::free_body(JoltBody3D *p_body) {
	ERR_FAIL_NULL(p_body);

	p_body->set_space(nullptr);
	body_owner.free(p_body->get_rid());
	memdelete(p_body);
}

void JoltPhysicsServer3D::free_soft_body(JoltSoftBody3D *p_body) {
	ERR_FAIL_NULL(p_body);

	p_body->set_space(nullptr);
	soft_body_owner.free(p_body->get_rid());
	memdelete(p_body);
}

void JoltPhysicsServer3D::free_shape(JoltShape3D *p_shape) {
	ERR_FAIL_NULL(p_shape);

	p_shape->remove_self();
	shape_owner.free(p_shape->get_rid());
	memdelete(p_shape);
}

void JoltPhysicsServer3D::free_joint(JoltJoint3D *p_joint) {
	ERR_FAIL_NULL(p_joint);

	joint_owner.free(p_joint->get_rid());
	memdelete(p_joint);
}

#ifdef DEBUG_ENABLED

void JoltPhysicsServer3D::dump_debug_snapshots(const String &p_dir) {
	for (JoltSpace3D *space : active_spaces) {
		space->dump_debug_snapshot(p_dir);
	}
}

void JoltPhysicsServer3D::space_dump_debug_snapshot(RID p_space, const String &p_dir) {
	JoltSpace3D *space = space_owner.get_or_null(p_space);
	ERR_FAIL_NULL(space);

	space->dump_debug_snapshot(p_dir);
}

#endif

bool JoltPhysicsServer3D::joint_get_enabled(RID p_joint) const {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	return joint->is_enabled();
}

void JoltPhysicsServer3D::joint_set_enabled(RID p_joint, bool p_enabled) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	joint->set_enabled(p_enabled);
}

int JoltPhysicsServer3D::joint_get_solver_velocity_iterations(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0);

	return joint->get_solver_velocity_iterations();
}

void JoltPhysicsServer3D::joint_set_solver_velocity_iterations(RID p_joint, int p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	return joint->set_solver_velocity_iterations(p_value);
}

int JoltPhysicsServer3D::joint_get_solver_position_iterations(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0);

	return joint->get_solver_position_iterations();
}

void JoltPhysicsServer3D::joint_set_solver_position_iterations(RID p_joint, int p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	return joint->set_solver_position_iterations(p_value);
}

float JoltPhysicsServer3D::pin_joint_get_applied_force(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_PIN, 0.0);
	JoltPinJoint3D *pin_joint = static_cast<JoltPinJoint3D *>(joint);

	return pin_joint->get_applied_force();
}

double JoltPhysicsServer3D::hinge_joint_get_jolt_param(RID p_joint, HingeJointParamJolt p_param) const {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_HINGE, 0.0);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->get_jolt_param(p_param);
}

void JoltPhysicsServer3D::hinge_joint_set_jolt_param(RID p_joint, HingeJointParamJolt p_param, double p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_HINGE);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->set_jolt_param(p_param, p_value);
}

bool JoltPhysicsServer3D::hinge_joint_get_jolt_flag(RID p_joint, HingeJointFlagJolt p_flag) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_HINGE, false);
	const JoltHingeJoint3D *hinge_joint = static_cast<const JoltHingeJoint3D *>(joint);

	return hinge_joint->get_jolt_flag(p_flag);
}

void JoltPhysicsServer3D::hinge_joint_set_jolt_flag(RID p_joint, HingeJointFlagJolt p_flag, bool p_enabled) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_HINGE);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->set_jolt_flag(p_flag, p_enabled);
}

float JoltPhysicsServer3D::hinge_joint_get_applied_force(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_HINGE, 0.0f);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->get_applied_force();
}

float JoltPhysicsServer3D::hinge_joint_get_applied_torque(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_HINGE, 0.0f);
	JoltHingeJoint3D *hinge_joint = static_cast<JoltHingeJoint3D *>(joint);

	return hinge_joint->get_applied_torque();
}

double JoltPhysicsServer3D::slider_joint_get_jolt_param(RID p_joint, SliderJointParamJolt p_param) const {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_SLIDER, 0.0);
	JoltSliderJoint3D *slider_joint = static_cast<JoltSliderJoint3D *>(joint);

	return slider_joint->get_jolt_param(p_param);
}

void JoltPhysicsServer3D::slider_joint_set_jolt_param(RID p_joint, SliderJointParamJolt p_param, double p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_SLIDER);
	JoltSliderJoint3D *slider_joint = static_cast<JoltSliderJoint3D *>(joint);

	return slider_joint->set_jolt_param(p_param, p_value);
}

bool JoltPhysicsServer3D::slider_joint_get_jolt_flag(RID p_joint, SliderJointFlagJolt p_flag) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_SLIDER, false);
	const JoltSliderJoint3D *slider_joint = static_cast<const JoltSliderJoint3D *>(joint);

	return slider_joint->get_jolt_flag(p_flag);
}

void JoltPhysicsServer3D::slider_joint_set_jolt_flag(RID p_joint, SliderJointFlagJolt p_flag, bool p_enabled) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_SLIDER);
	JoltSliderJoint3D *slider_joint = static_cast<JoltSliderJoint3D *>(joint);

	return slider_joint->set_jolt_flag(p_flag, p_enabled);
}

float JoltPhysicsServer3D::slider_joint_get_applied_force(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_SLIDER, 0.0f);
	JoltSliderJoint3D *slider_joint = static_cast<JoltSliderJoint3D *>(joint);

	return slider_joint->get_applied_force();
}

float JoltPhysicsServer3D::slider_joint_get_applied_torque(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_SLIDER, 0.0f);
	JoltSliderJoint3D *slider_joint = static_cast<JoltSliderJoint3D *>(joint);

	return slider_joint->get_applied_torque();
}

double JoltPhysicsServer3D::cone_twist_joint_get_jolt_param(RID p_joint, ConeTwistJointParamJolt p_param) const {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_CONE_TWIST, 0.0);
	JoltConeTwistJoint3D *cone_twist_joint = static_cast<JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->get_jolt_param(p_param);
}

void JoltPhysicsServer3D::cone_twist_joint_set_jolt_param(RID p_joint, ConeTwistJointParamJolt p_param, double p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_CONE_TWIST);
	JoltConeTwistJoint3D *cone_twist_joint = static_cast<JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->set_jolt_param(p_param, p_value);
}

bool JoltPhysicsServer3D::cone_twist_joint_get_jolt_flag(RID p_joint, ConeTwistJointFlagJolt p_flag) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_CONE_TWIST, false);
	const JoltConeTwistJoint3D *cone_twist_joint = static_cast<const JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->get_jolt_flag(p_flag);
}

void JoltPhysicsServer3D::cone_twist_joint_set_jolt_flag(RID p_joint, ConeTwistJointFlagJolt p_flag, bool p_enabled) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_CONE_TWIST);
	JoltConeTwistJoint3D *cone_twist_joint = static_cast<JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->set_jolt_flag(p_flag, p_enabled);
}

float JoltPhysicsServer3D::cone_twist_joint_get_applied_force(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_CONE_TWIST, 0.0f);
	JoltConeTwistJoint3D *cone_twist_joint = static_cast<JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->get_applied_force();
}

float JoltPhysicsServer3D::cone_twist_joint_get_applied_torque(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_CONE_TWIST, 0.0f);
	JoltConeTwistJoint3D *cone_twist_joint = static_cast<JoltConeTwistJoint3D *>(joint);

	return cone_twist_joint->get_applied_torque();
}

double JoltPhysicsServer3D::generic_6dof_joint_get_jolt_param(RID p_joint, Vector3::Axis p_axis, G6DOFJointAxisParamJolt p_param) const {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_6DOF, 0.0);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->get_jolt_param(p_axis, p_param);
}

void JoltPhysicsServer3D::generic_6dof_joint_set_jolt_param(RID p_joint, Vector3::Axis p_axis, G6DOFJointAxisParamJolt p_param, double p_value) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_6DOF);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->set_jolt_param(p_axis, p_param, p_value);
}

bool JoltPhysicsServer3D::generic_6dof_joint_get_jolt_flag(RID p_joint, Vector3::Axis p_axis, G6DOFJointAxisFlagJolt p_flag) const {
	const JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, false);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_6DOF, false);
	const JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<const JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->get_jolt_flag(p_axis, p_flag);
}

void JoltPhysicsServer3D::generic_6dof_joint_set_jolt_flag(RID p_joint, Vector3::Axis p_axis, G6DOFJointAxisFlagJolt p_flag, bool p_enabled) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL(joint);

	ERR_FAIL_COND(joint->get_type() != JOINT_TYPE_6DOF);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->set_jolt_flag(p_axis, p_flag, p_enabled);
}

float JoltPhysicsServer3D::generic_6dof_joint_get_applied_force(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_6DOF, 0.0f);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->get_applied_force();
}

float JoltPhysicsServer3D::generic_6dof_joint_get_applied_torque(RID p_joint) {
	JoltJoint3D *joint = joint_owner.get_or_null(p_joint);
	ERR_FAIL_NULL_V(joint, 0.0f);

	ERR_FAIL_COND_V(joint->get_type() != JOINT_TYPE_6DOF, 0.0f);
	JoltGeneric6DOFJoint3D *g6dof_joint = static_cast<JoltGeneric6DOFJoint3D *>(joint);

	return g6dof_joint->get_applied_torque();
}

extern "C" void playforge_jolt_set_gsk_mode(int p_mode) {
	JPH::g_playforge_gsk_mode.store(p_mode, std::memory_order_relaxed);
}

extern "C" int playforge_jolt_get_gsk_mode() {
	return JPH::g_playforge_gsk_mode.load(std::memory_order_relaxed);
}

extern "C" void playforge_jolt_set_narrow_stats_enabled(bool p_enabled) {
	JPH::g_playforge_narrow_stats_enabled.store(p_enabled, std::memory_order_relaxed);
}

extern "C" void playforge_jolt_reset_narrow_stats() {
	JPH::g_playforge_gsk_stats.Reset();
}

extern "C" void playforge_jolt_get_narrow_stats(uint64_t *p_out9) {
	p_out9[0] = JPH::g_playforge_gsk_stats.pair_total.load(std::memory_order_relaxed);
	p_out9[1] = JPH::g_playforge_gsk_stats.pair_cache_hits.load(std::memory_order_relaxed);
	p_out9[2] = JPH::g_playforge_gsk_stats.pair_cache_misses.load(std::memory_order_relaxed);
	p_out9[3] = JPH::g_playforge_gsk_stats.gsk_warm_hits.load(std::memory_order_relaxed);
	p_out9[4] = JPH::g_playforge_gsk_stats.gsk_early_sep.load(std::memory_order_relaxed);
	p_out9[5] = JPH::g_playforge_gsk_stats.gjk_calls.load(std::memory_order_relaxed);
	p_out9[6] = JPH::g_playforge_gsk_stats.gjk_iters.load(std::memory_order_relaxed);
	p_out9[7] = JPH::g_playforge_gsk_stats.epa_calls.load(std::memory_order_relaxed);
	p_out9[8] = JPH::g_playforge_gsk_stats.narrow_phase_ns.load(std::memory_order_relaxed);
}

extern "C" void playforge_jolt_set_stage7_flags(int p_flags) {
	JPH::g_playforge_stage7_flags.store(p_flags, std::memory_order_relaxed);
}

extern "C" int playforge_jolt_get_stage7_flags() {
	return JPH::g_playforge_stage7_flags.load(std::memory_order_relaxed);
}

extern "C" void playforge_jolt_set_thread_count(int p_threads) {
#ifndef WEB_ENABLED
	if (g_playforge_thread_pool == nullptr) {
		return;
	}
	int max_cpu = OS::get_singleton() ? OS::get_singleton()->get_processor_count() : 4;
	int clamped = CLAMP(p_threads, 1, max_cpu);
	if (clamped == g_playforge_thread_pool->GetMaxConcurrency()) {
		return;
	}
	g_playforge_thread_pool->SetNumThreads(clamped - 1);
#ifdef ANDROID_ENABLED
	g_playforge_adpf.mark_dirty();
#endif
	print_line(vformat("[PlayForge-Jolt] Runtime threads -> %d (workers=%d)", clamped, clamped - 1));
#else
	(void)p_threads;
#endif
}

extern "C" int playforge_jolt_get_thread_count() {
#ifndef WEB_ENABLED
	if (g_playforge_thread_pool != nullptr) {
		return g_playforge_thread_pool->GetMaxConcurrency();
	}
#endif
	return OS::get_singleton() ? OS::get_singleton()->get_processor_count() : 1;
}

static std::atomic<bool> g_playforge_solver_steps_explicit{ false };

extern "C" void playforge_jolt_set_solver_steps(int p_vel_steps, int p_pos_steps) {
	const int vel = CLAMP(p_vel_steps, 1, 32);
	const int pos = CLAMP(p_pos_steps, 1, 16);
	JoltProjectSettings::simulation_velocity_steps = vel;
	JoltProjectSettings::simulation_position_steps = pos;
	g_playforge_solver_steps_explicit.store(true, std::memory_order_relaxed);
	if (ProjectSettings::get_singleton() != nullptr) {
		ProjectSettings::get_singleton()->set_setting("physics/jolt_physics_3d/simulation/velocity_steps", vel);
		ProjectSettings::get_singleton()->set_setting("physics/jolt_physics_3d/simulation/position_steps", pos);
	}
	print_line(vformat("[PlayForge-Jolt] Runtime solver steps -> %d/%d", vel, pos));
}

extern "C" int playforge_jolt_get_velocity_steps() {
	return JoltProjectSettings::simulation_velocity_steps;
}

extern "C" int playforge_jolt_get_position_steps() {
	return JoltProjectSettings::simulation_position_steps;
}

extern "C" bool playforge_jolt_has_explicit_solver_steps() {
	return g_playforge_solver_steps_explicit.load(std::memory_order_relaxed);
}

extern "C" int64_t playforge_jolt_get_last_step_ns() {
	return g_playforge_last_step_ns.load(std::memory_order_relaxed);
}

extern "C" int64_t playforge_jolt_get_last_step_us() {
	return g_playforge_last_step_ns.load(std::memory_order_relaxed) / 1000;
}

extern "C" void playforge_jolt_get_sync_epochs(uint64_t *r_step_epoch, uint64_t *r_manual_epoch) {
	if (JoltPhysicsServer3D::get_singleton() == nullptr) {
		if (r_step_epoch) {
			*r_step_epoch = 0;
		}
		if (r_manual_epoch) {
			*r_manual_epoch = 0;
		}
		return;
	}
	if (r_step_epoch) {
		*r_step_epoch = g_playforge_step_epoch.load(std::memory_order_acquire);
	}
	if (r_manual_epoch) {
		*r_manual_epoch = g_playforge_manual_xf_epoch.load(std::memory_order_acquire);
	}
}

extern "C" int64_t playforge_jolt_sync_multimesh_dirty(const int64_t *p_body_rids, const float *p_custom_r, int64_t p_count, float *r_dst, uint8_t *io_was_active, bool p_full_init, bool *r_any_still_active) {
	JoltPhysicsServer3D *jps = JoltPhysicsServer3D::get_singleton();
	if (jps == nullptr) {
		return -1;
	}
	return jps->batch_fill_multimesh_buffer_dirty(p_body_rids, p_custom_r, p_count, r_dst, io_was_active, p_full_init, r_any_still_active);
}

extern "C" int64_t playforge_jolt_create_bodies_batch(uint64_t p_space_id, uint64_t p_shape_id, const Vector3 *p_positions, int64_t p_count, float p_mass, float p_friction, float p_bounce, bool p_can_sleep, uint32_t p_layer, uint32_t p_mask, int64_t *r_out_rids) {
	JoltPhysicsServer3D *jps = JoltPhysicsServer3D::get_singleton();
	if (jps == nullptr) {
		return -1;
	}
	return jps->create_bodies_batch(RID::from_uint64(p_space_id), RID::from_uint64(p_shape_id), p_positions, p_count, p_mass, p_friction, p_bounce, p_can_sleep, p_layer, p_mask, r_out_rids);
}

extern "C" int64_t playforge_jolt_apply_radial_velocity_batch(const int64_t *p_body_rids, int64_t p_count, const Vector3 &p_center, float p_radius, float p_speed, bool p_wake_all) {
	JoltPhysicsServer3D *jps = JoltPhysicsServer3D::get_singleton();
	if (jps == nullptr) {
		return -1;
	}
	return jps->apply_radial_velocity_batch(p_body_rids, p_count, p_center, p_radius, p_speed, p_wake_all);
}

extern "C" JPH::JobSystem *playforge_jolt_get_med_job_system() {
#ifndef WEB_ENABLED
	if (g_playforge_thread_pool == nullptr || g_playforge_thread_pool->GetMaxConcurrency() <= 4) {
		return nullptr;
	}
	if (g_playforge_med_thread_pool == nullptr) {
		g_playforge_med_thread_pool = new JPH::JobSystemThreadPool(JPH::cMaxPhysicsJobs, JPH::cMaxPhysicsBarriers, 3);
	}
	return g_playforge_med_thread_pool;
#else
	return nullptr;
#endif
}
