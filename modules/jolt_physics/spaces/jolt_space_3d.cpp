/**************************************************************************/
/*  jolt_space_3d.cpp                                                     */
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

#include "jolt_space_3d.h"

#include "core/object/worker_thread_pool.h"

#include "../joints/jolt_joint_3d.h"
#include "../jolt_physics_server_3d.h"
#include "../jolt_project_settings.h"
#include "../misc/jolt_stream_wrappers.h"
#include "../misc/jolt_type_conversions.h"
#include "../objects/jolt_area_3d.h"
#include "../objects/jolt_body_3d.h"
#include "../shapes/jolt_custom_shape_type.h"
#include "../shapes/jolt_shape_3d.h"
#include "jolt_body_activation_listener_3d.h"
#include "jolt_contact_listener_3d.h"
#include "jolt_layers.h"
#include "jolt_physics_direct_space_state_3d.h"

#include "core/io/file_access.h"
#include "core/os/time.h"
#include "core/string/print_string.h"
#include "core/variant/variant_utility.h"

#include <Jolt/Physics/Collision/CollideShapeVsShapePerLeaf.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/PlayForgeGskExperiment.h>
#include <Jolt/Physics/PhysicsScene.h>
#include <Jolt/Physics/StateRecorder.h>

#include <algorithm>
#include <cstring>

extern "C" bool playforge_jolt_has_explicit_solver_steps();
extern "C" JPH::JobSystem *playforge_jolt_get_med_job_system();

namespace {

constexpr double SPACE_DEFAULT_CONTACT_RECYCLE_RADIUS = 0.01;
constexpr double SPACE_DEFAULT_CONTACT_MAX_SEPARATION = 0.05;
constexpr double SPACE_DEFAULT_CONTACT_MAX_ALLOWED_PENETRATION = 0.01;
constexpr double SPACE_DEFAULT_CONTACT_DEFAULT_BIAS = 0.8;
constexpr double SPACE_DEFAULT_SLEEP_THRESHOLD_LINEAR = 0.1;
constexpr double SPACE_DEFAULT_SLEEP_THRESHOLD_ANGULAR = 8.0 * Math::PI / 180;
constexpr double SPACE_DEFAULT_SOLVER_ITERATIONS = 8;

} // namespace

void JoltSpace3D::_pre_step(float p_step) {
	flush_pending_objects();

	while (needs_optimization_list.first()) {
		JoltShapedObject3D *object = needs_optimization_list.first()->self();
		needs_optimization_list.remove(needs_optimization_list.first());
		object->commit_shapes(true);
	}

	if (contact_listener_attached) {
		contact_listener->pre_step();
	}

	const bool use_native_gravity = (default_area != nullptr)
			&& !default_area->is_point_gravity()
			&& (custom_pre_step_env_count == 0)
			&& (default_area_changed_count == last_synced_default_area_changed_count);

	if (use_native_gravity) {
		// PlayForge v7-1 / v7-10: Delegate uniform gravity + Godot-order pre-damping to Jolt's parallel JobApplyGravity
		// and only update PhysicsSystem when values actually change.
		const JPH::Vec3 grav = to_jolt(default_area->compute_gravity(Vector3()));
		const float lin_damp = default_area->get_linear_damp();
		const float ang_damp = default_area->get_angular_damp();
		if (!native_gravity_active || grav != cached_native_gravity) {
			physics_system->SetGravity(grav);
			cached_native_gravity = grav;
		}
		if (!native_gravity_active || lin_damp != cached_native_lin_damp || ang_damp != cached_native_ang_damp) {
			physics_system->SetPlayForgePreDamping(lin_damp, ang_damp);
			cached_native_lin_damp = lin_damp;
			cached_native_ang_damp = ang_damp;
		}
		native_gravity_active = true;

		for (SelfList<JoltBody3D> *elem = special_pre_step_list.first(); elem != nullptr; elem = elem->next()) {
			elem->self()->pre_step_fast(p_step);
		}
	} else {
		if (native_gravity_active) {
			physics_system->SetGravity(JPH::Vec3::sZero());
			physics_system->SetPlayForgePreDamping(0.0f, 0.0f);
			cached_native_gravity = JPH::Vec3::sZero();
			cached_native_lin_damp = 0.0f;
			cached_native_ang_damp = 0.0f;
			native_gravity_active = false;
		}

		const JPH::BodyLockInterface &lock_iface = get_lock_iface();
		const JPH::BodyID *active_rigid_bodies = physics_system->GetActiveBodiesUnsafe(JPH::EBodyType::RigidBody);
		const JPH::uint32 active_rigid_body_count = physics_system->GetNumActiveBodies(JPH::EBodyType::RigidBody);

#ifdef ANDROID_ENABLED
		// PlayForge platform optimization: Avoid dispatching JoltPreStep onto Godot's shared
		// WorkerThreadPool on Android big.LITTLE devices where Cortex-A55 LITTLE cores cause
		// 0.5-1.4ms straggler barrier stalls; running inline on the ADPF-boosted physics thread
		// is consistently faster and jitter-free.
		for (JPH::uint32 i = 0; i < active_rigid_body_count; i++) {
			JPH::Body *jolt_body = lock_iface.TryGetBody(active_rigid_bodies[i]);
			JoltObject3D *object = reinterpret_cast<JoltObject3D *>(jolt_body->GetUserData());
			object->pre_step(p_step);
		}
#else
		WorkerThreadPool *wtp = WorkerThreadPool::get_singleton();
		if (active_rigid_body_count >= 4096 && wtp != nullptr) {
			constexpr JPH::uint32 CHUNK_SIZE = 512;
			struct PreStepCtx {
				const JPH::BodyLockInterface *lock_iface;
				const JPH::BodyID *bodies;
				JPH::uint32 count;
				float step;
			} ctx{ &lock_iface, active_rigid_bodies, active_rigid_body_count, p_step };

			const int num_chunks = (int)((active_rigid_body_count + CHUNK_SIZE - 1) / CHUNK_SIZE);
			WorkerThreadPool::GroupID gid = wtp->add_native_group_task(
					[](void *p_ud, uint32_t p_idx) {
						const PreStepCtx *c = static_cast<const PreStepCtx *>(p_ud);
						const JPH::uint32 start = p_idx * CHUNK_SIZE;
						const JPH::uint32 end = MIN(start + CHUNK_SIZE, c->count);
						for (JPH::uint32 i = start; i < end; ++i) {
							JPH::Body *jolt_body = c->lock_iface->TryGetBody(c->bodies[i]);
							JoltObject3D *object = reinterpret_cast<JoltObject3D *>(jolt_body->GetUserData());
							object->pre_step(c->step);
						}
					},
					&ctx, num_chunks, -1, true, SNAME("JoltPreStep"));
			wtp->wait_for_group_task_completion(gid);
		} else {
			for (JPH::uint32 i = 0; i < active_rigid_body_count; i++) {
				JPH::Body *jolt_body = lock_iface.TryGetBody(active_rigid_bodies[i]);
				JoltObject3D *object = reinterpret_cast<JoltObject3D *>(jolt_body->GetUserData());
				object->pre_step(p_step);
			}
		}
#endif
		last_synced_default_area_changed_count = default_area_changed_count;
	}

	if (unlikely(soft_body_count > 0)) {
		const JPH::BodyID *active_soft_bodies = physics_system->GetActiveBodiesUnsafe(JPH::EBodyType::SoftBody);
		const JPH::uint32 active_soft_body_count = physics_system->GetNumActiveBodies(JPH::EBodyType::SoftBody);
		if (active_soft_body_count > 0) {
			const JPH::BodyLockInterface &lock_iface = get_lock_iface();
			for (JPH::uint32 i = 0; i < active_soft_body_count; i++) {
				JPH::Body *jolt_body = lock_iface.TryGetBody(active_soft_bodies[i]);
				JoltObject3D *object = reinterpret_cast<JoltObject3D *>(jolt_body->GetUserData());
				object->pre_step(p_step);
			}
		}
	}

	physics_system->SetBodyActivationListener(body_activation_listener);
}

void JoltSpace3D::_post_step(float p_step) {
	// We only want a listener during the step, as it will otherwise be called when pending bodies are flushed, which causes issues (e.g. GH-115322).
	physics_system->SetBodyActivationListener(nullptr);

	if (contact_listener_attached) {
		contact_listener->post_step();
	}

	while (shapes_changed_list.first()) {
		JoltShapedObject3D *object = shapes_changed_list.first()->self();
		shapes_changed_list.remove(shapes_changed_list.first());
		object->clear_previous_shape();
	}
}

JoltSpace3D::JoltSpace3D(JPH::JobSystem *p_job_system, JPH::TempAllocator *p_temp_allocator) :
		job_system(p_job_system),
		temp_allocator(p_temp_allocator),
		layers(new JoltLayers()),
		contact_listener(new JoltContactListener3D(this)),
		body_activation_listener(new JoltBodyActivationListener3D()),
		physics_system(new JPH::PhysicsSystem()) {
	physics_system->Init((JPH::uint)JoltProjectSettings::max_bodies, 0, (JPH::uint)JoltProjectSettings::max_body_pairs, (JPH::uint)JoltProjectSettings::max_contact_constraints, *layers, *layers, *layers);

	JPH::PhysicsSettings settings;
	settings.mBaumgarte = JoltProjectSettings::baumgarte_stabilization_factor;
	settings.mSpeculativeContactDistance = JoltProjectSettings::speculative_contact_distance;
	settings.mPenetrationSlop = JoltProjectSettings::penetration_slop;
	settings.mLinearCastThreshold = JoltProjectSettings::ccd_movement_threshold;
	settings.mLinearCastMaxPenetration = JoltProjectSettings::ccd_max_penetration;
	settings.mBodyPairCacheMaxDeltaPositionSq = JoltProjectSettings::body_pair_cache_distance_sq;
	settings.mBodyPairCacheCosMaxDeltaRotationDiv2 = JoltProjectSettings::body_pair_cache_angle_cos_div2;
	settings.mNumVelocitySteps = (JPH::uint)JoltProjectSettings::simulation_velocity_steps;
	settings.mNumPositionSteps = (JPH::uint)JoltProjectSettings::simulation_position_steps;
	settings.mMinVelocityForRestitution = JoltProjectSettings::bounce_velocity_threshold;
	settings.mTimeBeforeSleep = JoltProjectSettings::sleep_time_threshold;
	settings.mPointVelocitySleepThreshold = JoltProjectSettings::sleep_velocity_threshold;
	settings.mUseBodyPairContactCache = JoltProjectSettings::body_pair_contact_cache_enabled;
	settings.mAllowSleeping = JoltProjectSettings::sleep_allowed;
	settings.mMaxGroundedMassRatio = JoltProjectSettings::max_grounded_mass_ratio;

	last_solver_vel_steps = settings.mNumVelocitySteps;
	last_solver_pos_steps = settings.mNumPositionSteps;
	last_allow_sleeping = settings.mAllowSleeping;

	physics_system->SetPhysicsSettings(settings);
	physics_system->SetGravity(JPH::Vec3::sZero());
	physics_system->SetContactListener(contact_listener);
	physics_system->SetSoftBodyContactListener(contact_listener);

	physics_system->SetSimCollideBodyVsBody([](const JPH::Body &p_body1, const JPH::Body &p_body2, JPH::Mat44Arg p_transform_com1, JPH::Mat44Arg p_transform_com2, JPH::CollideShapeSettings &p_collide_shape_settings, JPH::CollideShapeCollector &p_collector, const JPH::ShapeFilter &p_shape_filter) {
		if (p_body1.IsSensor() || p_body2.IsSensor()) {
			JPH::CollideShapeSettings new_collide_shape_settings = p_collide_shape_settings;
			// Since we're breaking the sensor down into leaf shapes we'll end up stripping away our `JoltCustomDoubleSidedShape` decorator shape and thus any back-face collision, so we simply force-enable it like this rather than going through the trouble of reapplying the decorator.
			new_collide_shape_settings.mBackFaceMode = JPH::EBackFaceMode::CollideWithBackFaces;
			JPH::SubShapeIDCreator part1, part2;
			JPH::CollideShapeVsShapePerLeaf<JPH::AnyHitCollisionCollector<JPH::CollideShapeCollector>>(p_body1.GetShape(), p_body2.GetShape(), JPH::Vec3::sOne(), JPH::Vec3::sOne(), p_transform_com1, p_transform_com2, part1, part2, new_collide_shape_settings, p_collector, p_shape_filter);
		} else {
			JPH::PhysicsSystem::sDefaultSimCollideBodyVsBody(p_body1, p_body2, p_transform_com1, p_transform_com2, p_collide_shape_settings, p_collector, p_shape_filter);
		}
	});

	// PlayForge v7-1: Use inline AbsMin / ClampedSum modes instead of per-contact indirect lambda calls
	physics_system->SetCombineFrictionAbsMin();
	physics_system->SetCombineRestitutionClampedSum();

	// Stage 5C-1: Inform Jolt that OVERRIDE_USER_DATA is a pure pass-through DecoratedShape,
	// non-sensor SetSimCollideBodyVsBody delegates straight to sDefaultSimCollideBodyVsBody,
	// and JoltContactListener3D does not override OnContactValidate.
	JPH::g_playforge_passthrough_decorated_subtype.store((uint8_t)JoltCustomShapeSubType::OVERRIDE_USER_DATA, std::memory_order_relaxed);
	JPH::g_playforge_default_non_sensor_collide.store(true, std::memory_order_relaxed);
	JPH::g_playforge_skip_contact_validate.store(true, std::memory_order_relaxed);
}

JoltSpace3D::~JoltSpace3D() {
	if (direct_state != nullptr) {
		memdelete(direct_state);
		direct_state = nullptr;
	}

	if (physics_system != nullptr) {
		delete physics_system;
		physics_system = nullptr;
	}

	if (body_activation_listener != nullptr) {
		delete body_activation_listener;
		body_activation_listener = nullptr;
	}

	if (contact_listener != nullptr) {
		delete contact_listener;
		contact_listener = nullptr;
	}

	if (layers != nullptr) {
		delete layers;
		layers = nullptr;
	}
}

void JoltSpace3D::step(float p_step, bool p_suppress_events) {
	stepping = true;
	last_step = p_step;
	contact_listener->set_suppress_events(p_suppress_events);

	// PlayForge v7-1: Detach ContactListener when no sensors, contact reporters, surface velocities,
	// asymmetric collision layers, or debug contacts exist (eliminates 512B ContactManifold build +
	// 2x JoltBody3D heap chase + OnContactPersisted/Removed callbacks on every cached contact!).
	bool need_contact_listener = (contact_reporter_count > 0)
			|| (active_sensor_count > 0)
			|| (surface_velocity_body_count > 0)
			|| layers->has_asymmetric_collision();
#ifdef DEBUG_ENABLED
	if (contact_listener->get_max_debug_contacts() > 0) {
		need_contact_listener = true;
	}
#endif
	if (need_contact_listener != contact_listener_attached) {
		physics_system->SetContactListener(need_contact_listener ? contact_listener : nullptr);
		contact_listener_attached = need_contact_listener;
	}

	_pre_step(p_step);

	{
		const JPH::uint base_vel = (JPH::uint)CLAMP(JoltProjectSettings::simulation_velocity_steps, 1, 32);
		const JPH::uint base_pos = (JPH::uint)CLAMP(JoltProjectSettings::simulation_position_steps, 1, 16);
		JPH::uint target_vel = base_vel;
		if (!playforge_jolt_has_explicit_solver_steps() && (JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed) & 4) != 0) {
			const JPH::uint32 active_rb = physics_system->GetNumActiveBodies(JPH::EBodyType::RigidBody);
			// Preserve stock (10 vel / 2 pos) up to 11,999 active bodies (100% bit-exact for normal/large scenes).
			// Engage velocity step scaling (6 vel, keeping pos_steps = 2) on mega-scale (>= 12k) spikes with hysteresis (< 10k release)
			// to prevent 6 <-> 10 oscillation cliffs as stacks settle.
			if (active_rb >= 12000U || (last_solver_vel_steps <= 6U && active_rb >= 10000U)) {
				target_vel = MIN(base_vel, 6U);
			}
		}
		const JPH::uint target_pos = base_pos;
		// PlayForge v7-29: Automatically disable global mAllowSleeping when zero dynamic/soft bodies in the space allow sleep
		// (unlocks v7-28 L1-hot fused JobIntegrateVelocity+Bounds+ForceReset and eliminates the empty JobSolvePositionConstraints pass!).
		const bool target_allow_sleeping = JoltProjectSettings::sleep_allowed && (sleepable_dynamic_body_count > 0 || soft_body_count > 0);
		if (target_vel != last_solver_vel_steps || target_pos != last_solver_pos_steps || target_allow_sleeping != last_allow_sleeping) {
			JPH::PhysicsSettings settings = physics_system->GetPhysicsSettings();
			settings.mNumVelocitySteps = target_vel;
			settings.mNumPositionSteps = target_pos;
			settings.mAllowSleeping = target_allow_sleeping;
			physics_system->SetPhysicsSettings(settings);
			last_solver_vel_steps = target_vel;
			last_solver_pos_steps = target_pos;
			last_allow_sleeping = target_allow_sleeping;
		}
	}

	// PlayForge v7-18: Use dedicated 4-thread (3-worker) pool on medium scenes (128..511 active bodies)
	// when running on >4T desktops, avoiding 15-worker wakeup/barrier latency while scaling >=512 bodies across all threads.
	JPH::JobSystem *active_job_system = job_system;
	if (job_system != nullptr && job_system->GetMaxConcurrency() > 4) {
		const JPH::uint32 active_rb_pool = physics_system->GetNumActiveBodies(JPH::EBodyType::RigidBody);
		if (active_rb_pool >= 128U && active_rb_pool < 512U) {
			if (JPH::JobSystem *med_js = playforge_jolt_get_med_job_system()) {
				active_job_system = med_js;
			}
		}
	}

	const JPH::EPhysicsUpdateError update_error = physics_system->Update(p_step, 1, temp_allocator, active_job_system);

	if (unlikely(JPH::g_playforge_jolt_profile.load(std::memory_order_relaxed))) {
		static uint64_t prof_tick = 0;
		const auto &p = JPH::g_playforge_last_step_profile;
		const int64_t t_end = std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
		if (p.active_rb >= 1000 && (prof_tick % 10 == 0 || (prof_tick >= 25 && prof_tick <= 65 && prof_tick % 5 == 0))) {
			const double total_ms = (t_end - p.t_start_ns) * 1e-6;
			const double find_ms = (p.t_find_end_ns - p.t_start_ns) * 1e-6;
			const double fin_ms = (p.t_fin_end_ns - p.t_find_end_ns) * 1e-6;
			const double vel_ms = (p.t_vel_end_ns - p.t_fin_end_ns) * 1e-6;
			const double int_ms = (p.t_int_end_ns - p.t_vel_end_ns) * 1e-6;
			const double pos_ms = (p.t_pos_end_ns - p.t_int_end_ns) * 1e-6;
			const double rest_ms = (t_end - p.t_pos_end_ns) * 1e-6;
			print_line(vformat("JOLT_PROF tick=%d total=%.2fms [find=%.2f fin=%.2f vel=%.2f int=%.2f pos=%.2f rest=%.2f] active=%d contacts=%d islands=%d max_isl=%d(can_sleep=%d, contacts=%d) steps=%d/%d",
					(int64_t)prof_tick, total_ms, find_ms, fin_ms, vel_ms, int_ms, pos_ms, rest_ms,
					(int64_t)p.active_rb, (int64_t)p.num_contacts, (int64_t)p.num_islands,
					(int64_t)p.max_island_bodies, (int64_t)p.can_sleep_in_max_island, (int64_t)p.max_island_contacts,
					(int64_t)last_solver_vel_steps, (int64_t)last_solver_pos_steps));
			const auto &fb = JPH::g_playforge_find_breakdown;
			const double sort0_ms = p.sort0_ns * 1e-6;
			const double split0_ms = p.split0_ns * 1e-6;
			const double warm0_wall_ms = (p.t_warm0_end_ns > p.t_split0_end_ns && p.t_split0_end_ns > 0) ? (p.t_warm0_end_ns - p.t_split0_end_ns) * 1e-6 : 0.0;
			const double iter0_wall_ms = (p.t_vel_end_ns > p.t_warm0_end_ns && p.t_warm0_end_ns > 0) ? (p.t_vel_end_ns - p.t_warm0_end_ns) * 1e-6 : 0.0;
			print_line(vformat("JOLT_DETAIL tick=%d FIND_CPU[bp=%.2f cache=%.2f(%d/%d) dir=%.2f(%d/%d) gen=%.2f(%d) setup=%.2f(%d)] VEL_WALL[sort=%.2f split=%.2f warm=%.2f iter=%.2f splits=%d nonpar=%d]",
					(int64_t)prof_tick,
					fb.bp_ns.load(std::memory_order_relaxed) * 1e-6,
					fb.cache_ns.load(std::memory_order_relaxed) * 1e-6,
					(int64_t)fb.cache_hits.load(std::memory_order_relaxed),
					(int64_t)fb.bp_pairs.load(std::memory_order_relaxed),
					fb.direct_ns.load(std::memory_order_relaxed) * 1e-6,
					(int64_t)fb.direct_hits.load(std::memory_order_relaxed),
					(int64_t)fb.direct_calls.load(std::memory_order_relaxed),
					fb.generic_ns.load(std::memory_order_relaxed) * 1e-6,
					(int64_t)fb.generic_calls.load(std::memory_order_relaxed),
					fb.setup_ns.load(std::memory_order_relaxed) * 1e-6,
					(int64_t)fb.contacts_added.load(std::memory_order_relaxed),
					sort0_ms, split0_ms, warm0_wall_ms, iter0_wall_ms,
					(int64_t)p.split0_num_splits, (int64_t)p.split0_non_par));
		}
		if (p.active_rb >= 1000) {
			prof_tick++;
		}
	}

	if ((update_error & JPH::EPhysicsUpdateError::ManifoldCacheFull) != JPH::EPhysicsUpdateError::None) {
		WARN_PRINT_ONCE(vformat("Jolt Physics manifold cache exceeded capacity and contacts were ignored. "
								"Consider increasing maximum number of contact constraints in project settings. "
								"Maximum number of contact constraints is currently set to %d.",
				JoltProjectSettings::max_contact_constraints));
	}

	if ((update_error & JPH::EPhysicsUpdateError::BodyPairCacheFull) != JPH::EPhysicsUpdateError::None) {
		WARN_PRINT_ONCE(vformat("Jolt Physics body pair cache exceeded capacity and contacts were ignored. "
								"Consider increasing maximum number of body pairs in project settings. "
								"Maximum number of body pairs is currently set to %d.",
				JoltProjectSettings::max_body_pairs));
	}

	if ((update_error & JPH::EPhysicsUpdateError::ContactConstraintsFull) != JPH::EPhysicsUpdateError::None) {
		WARN_PRINT_ONCE(vformat("Jolt Physics contact constraint buffer exceeded capacity and contacts were ignored. "
								"Consider increasing maximum number of contact constraints in project settings. "
								"Maximum number of contact constraints is currently set to %d.",
				JoltProjectSettings::max_contact_constraints));
	}

	_post_step(p_step);

	contact_listener->set_suppress_events(false);
	step_count++;
	stepping = false;
}

void JoltSpace3D::call_queries() {
	while (body_call_queries_list.first()) {
		JoltBody3D *body = body_call_queries_list.first()->self();
		body_call_queries_list.remove(body_call_queries_list.first());
		body->call_queries();
	}

	while (area_call_queries_list.first()) {
		JoltArea3D *body = area_call_queries_list.first()->self();
		area_call_queries_list.remove(area_call_queries_list.first());
		body->call_queries();
	}
}

double JoltSpace3D::get_param(PhysicsServer3D::SpaceParameter p_param) const {
	switch (p_param) {
		case PhysicsServer3D::SPACE_PARAM_CONTACT_RECYCLE_RADIUS: {
			return SPACE_DEFAULT_CONTACT_RECYCLE_RADIUS;
		}
		case PhysicsServer3D::SPACE_PARAM_CONTACT_MAX_SEPARATION: {
			return SPACE_DEFAULT_CONTACT_MAX_SEPARATION;
		}
		case PhysicsServer3D::SPACE_PARAM_CONTACT_MAX_ALLOWED_PENETRATION: {
			return SPACE_DEFAULT_CONTACT_MAX_ALLOWED_PENETRATION;
		}
		case PhysicsServer3D::SPACE_PARAM_CONTACT_DEFAULT_BIAS: {
			return SPACE_DEFAULT_CONTACT_DEFAULT_BIAS;
		}
		case PhysicsServer3D::SPACE_PARAM_BODY_LINEAR_VELOCITY_SLEEP_THRESHOLD: {
			return SPACE_DEFAULT_SLEEP_THRESHOLD_LINEAR;
		}
		case PhysicsServer3D::SPACE_PARAM_BODY_ANGULAR_VELOCITY_SLEEP_THRESHOLD: {
			return SPACE_DEFAULT_SLEEP_THRESHOLD_ANGULAR;
		}
		case PhysicsServer3D::SPACE_PARAM_BODY_TIME_TO_SLEEP: {
			return JoltProjectSettings::sleep_time_threshold;
		}
		case PhysicsServer3D::SPACE_PARAM_SOLVER_ITERATIONS: {
			return SPACE_DEFAULT_SOLVER_ITERATIONS;
		}
		default: {
			ERR_FAIL_V_MSG(0.0, vformat("Unhandled space parameter: '%d'. This should not happen. Please report this.", p_param));
		}
	}
}

void JoltSpace3D::set_param(PhysicsServer3D::SpaceParameter p_param, double p_value) {
	switch (p_param) {
		case PhysicsServer3D::SPACE_PARAM_CONTACT_RECYCLE_RADIUS: {
			WARN_PRINT("Space-specific contact recycle radius is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_CONTACT_MAX_SEPARATION: {
			WARN_PRINT("Space-specific contact max separation is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_CONTACT_MAX_ALLOWED_PENETRATION: {
			WARN_PRINT("Space-specific contact max allowed penetration is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_CONTACT_DEFAULT_BIAS: {
			WARN_PRINT("Space-specific contact default bias is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_BODY_LINEAR_VELOCITY_SLEEP_THRESHOLD: {
			WARN_PRINT("Space-specific linear velocity sleep threshold is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_BODY_ANGULAR_VELOCITY_SLEEP_THRESHOLD: {
			WARN_PRINT("Space-specific angular velocity sleep threshold is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_BODY_TIME_TO_SLEEP: {
			WARN_PRINT("Space-specific body sleep time is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		case PhysicsServer3D::SPACE_PARAM_SOLVER_ITERATIONS: {
			WARN_PRINT("Space-specific solver iterations is not supported when using Jolt Physics. Any such value will be ignored.");
		} break;
		default: {
			ERR_FAIL_MSG(vformat("Unhandled space parameter: '%d'. This should not happen. Please report this.", p_param));
		} break;
	}
}

JPH::BodyInterface &JoltSpace3D::get_body_iface() {
	return physics_system->GetBodyInterfaceNoLock();
}

const JPH::BodyInterface &JoltSpace3D::get_body_iface() const {
	return physics_system->GetBodyInterfaceNoLock();
}

const JPH::BodyLockInterface &JoltSpace3D::get_lock_iface() const {
	return physics_system->GetBodyLockInterfaceNoLock();
}

const JPH::BroadPhaseQuery &JoltSpace3D::get_broad_phase_query() const {
	return physics_system->GetBroadPhaseQuery();
}

const JPH::NarrowPhaseQuery &JoltSpace3D::get_narrow_phase_query() const {
	return physics_system->GetNarrowPhaseQueryNoLock();
}

JPH::ObjectLayer JoltSpace3D::map_to_object_layer(JPH::BroadPhaseLayer p_broad_phase_layer, uint32_t p_collision_layer, uint32_t p_collision_mask) {
	return layers->to_object_layer(p_broad_phase_layer, p_collision_layer, p_collision_mask);
}

void JoltSpace3D::map_from_object_layer(JPH::ObjectLayer p_object_layer, JPH::BroadPhaseLayer &r_broad_phase_layer, uint32_t &r_collision_layer, uint32_t &r_collision_mask) const {
	layers->from_object_layer(p_object_layer, r_broad_phase_layer, r_collision_layer, r_collision_mask);
}

JPH::Body *JoltSpace3D::try_get_jolt_body(const JPH::BodyID &p_body_id) const {
	return get_lock_iface().TryGetBody(p_body_id);
}

JoltObject3D *JoltSpace3D::try_get_object(const JPH::BodyID &p_body_id) const {
	const JPH::Body *jolt_body = try_get_jolt_body(p_body_id);
	if (unlikely(jolt_body == nullptr)) {
		return nullptr;
	}

	return reinterpret_cast<JoltObject3D *>(jolt_body->GetUserData());
}

JoltShapedObject3D *JoltSpace3D::try_get_shaped(const JPH::BodyID &p_body_id) const {
	JoltObject3D *object = try_get_object(p_body_id);
	if (unlikely(object == nullptr)) {
		return nullptr;
	}

	return object->as_shaped();
}

JoltBody3D *JoltSpace3D::try_get_body(const JPH::BodyID &p_body_id) const {
	JoltObject3D *object = try_get_object(p_body_id);
	if (unlikely(object == nullptr)) {
		return nullptr;
	}

	return object->as_body();
}

JoltArea3D *JoltSpace3D::try_get_area(const JPH::BodyID &p_body_id) const {
	JoltObject3D *object = try_get_object(p_body_id);
	if (unlikely(object == nullptr)) {
		return nullptr;
	}

	return object->as_area();
}

JoltSoftBody3D *JoltSpace3D::try_get_soft_body(const JPH::BodyID &p_body_id) const {
	JoltObject3D *object = try_get_object(p_body_id);
	if (unlikely(object == nullptr)) {
		return nullptr;
	}

	return object->as_soft_body();
}

JoltPhysicsDirectSpaceState3D *JoltSpace3D::get_direct_state() {
	if (direct_state == nullptr) {
		direct_state = memnew(JoltPhysicsDirectSpaceState3D(this));
	}

	return direct_state;
}

JPH::Body *JoltSpace3D::add_object(const JoltObject3D &p_object, const JPH::BodyCreationSettings &p_settings, bool p_sleeping) {
	JPH::BodyInterface &body_iface = get_body_iface();
	JPH::Body *jolt_body = body_iface.CreateBody(p_settings);
	if (unlikely(jolt_body == nullptr)) {
		ERR_PRINT_ONCE(vformat("Failed to create underlying Jolt Physics body for '%s'. "
							   "Consider increasing maximum number of bodies in project settings. "
							   "Maximum number of bodies is currently set to %d.",
				p_object.to_string(), JoltProjectSettings::max_bodies));

		return nullptr;
	}

	if (p_settings.mIsSensor && &p_object != default_area) {
		active_sensor_count++;
	}

	layers->add_object_layer_ref(p_settings.mObjectLayer);

	if (p_sleeping) {
		pending_objects_sleeping.push_back(jolt_body->GetID());
	} else {
		pending_objects_awake.push_back(jolt_body->GetID());
	}

	return jolt_body;
}

JPH::Body *JoltSpace3D::add_object(const JoltObject3D &p_object, const JPH::SoftBodyCreationSettings &p_settings, bool p_sleeping) {
	JPH::BodyInterface &body_iface = get_body_iface();
	JPH::Body *jolt_body = body_iface.CreateSoftBody(p_settings);
	if (unlikely(jolt_body == nullptr)) {
		ERR_PRINT_ONCE(vformat("Failed to create underlying Jolt Physics body for '%s'. "
							   "Consider increasing maximum number of bodies in project settings. "
							   "Maximum number of bodies is currently set to %d.",
				p_object.to_string(), JoltProjectSettings::max_bodies));

		return nullptr;
	}

	layers->add_object_layer_ref(p_settings.mObjectLayer);

	if (p_sleeping) {
		pending_objects_sleeping.push_back(jolt_body->GetID());
	} else {
		pending_objects_awake.push_back(jolt_body->GetID());
	}

	soft_body_count++;

	return jolt_body;
}

void JoltSpace3D::set_object_layer(const JPH::BodyID &p_jolt_id, JPH::ObjectLayer p_object_layer) {
	const JPH::Body *jolt_body = try_get_jolt_body(p_jolt_id);
	if (unlikely(jolt_body == nullptr)) {
		return;
	}

	const JPH::ObjectLayer prev_layer = jolt_body->GetObjectLayer();
	if (prev_layer == p_object_layer) {
		return;
	}

	layers->remove_object_layer_ref(prev_layer);
	get_body_iface().SetObjectLayer(p_jolt_id, p_object_layer);
	layers->add_object_layer_ref(p_object_layer);
}

void JoltSpace3D::remove_object(const JPH::BodyID &p_jolt_id) {
	if (const JPH::Body *jolt_body = try_get_jolt_body(p_jolt_id)) {
		layers->remove_object_layer_ref(jolt_body->GetObjectLayer());
		if (const JoltObject3D *obj = reinterpret_cast<const JoltObject3D *>(jolt_body->GetUserData())) {
			if (obj->is_area() && obj != default_area && active_sensor_count > 0) {
				active_sensor_count--;
			} else if (obj->is_soft_body() && soft_body_count > 0) {
				soft_body_count--;
			}
		}
	}

	JPH::BodyInterface &body_iface = get_body_iface();

	JPH::AABox wake_bounds;
	bool should_wake_neighbors = false;

	if (!pending_objects_sleeping.erase_unordered(p_jolt_id) && !pending_objects_awake.erase_unordered(p_jolt_id)) {
		if (JoltPhysicsServer3D::get_singleton()->is_active() && physics_system->GetNumBodies() > 1) {
			const JPH::BodyLockRead lock(physics_system->GetBodyLockInterfaceNoLock(), p_jolt_id);
			if (lock.SucceededAndIsInBroadPhase() && !lock.GetBody().IsSensor()) {
				wake_bounds = lock.GetBody().GetWorldSpaceBounds();
				wake_bounds.ExpandBy(JPH::Vec3::sReplicate(0.05f));
				should_wake_neighbors = true;
			}
		}
		body_iface.RemoveBody(p_jolt_id);
	}

	body_iface.DestroyBody(p_jolt_id);

	// Stage 5B safety: wake resting/sleeping bodies whose support was just removed (prevents floating towers/debris).
	if (should_wake_neighbors) {
		body_iface.ActivateBodiesInAABox(wake_bounds, JPH::BroadPhaseLayerFilter(), JPH::ObjectLayerFilter());
	}

	// If we're never going to step this space, like in the editor viewport, we need to manually clean up Jolt's broad phase instead, otherwise performance can degrade when doing things like switching scenes.
	// We'll never actually have zero bodies in any space though, since we always have the default area, so we check if there's one or fewer left instead.
	if (!JoltPhysicsServer3D::get_singleton()->is_active() && physics_system->GetNumBodies() <= 1) {
		physics_system->OptimizeBroadPhase();
	}
}

void JoltSpace3D::flush_pending_objects() {
	if (pending_objects_sleeping.is_empty() && pending_objects_awake.is_empty()) {
		return;
	}

	// We only care about locking within this method, because it's called when performing queries, which aren't covered by `PhysicsServer3DWrapMT`.
	MutexLock pending_objects_lock(pending_objects_mutex);

	JPH::BodyInterface &body_iface = get_body_iface();

	uint32_t total_added = 0;

	if (!pending_objects_sleeping.is_empty()) {
		total_added += pending_objects_sleeping.size();
		JPH::BodyInterface::AddState add_state = body_iface.AddBodiesPrepare(pending_objects_sleeping.ptr(), pending_objects_sleeping.size());
		body_iface.AddBodiesFinalize(pending_objects_sleeping.ptr(), pending_objects_sleeping.size(), add_state, JPH::EActivation::DontActivate);
		pending_objects_sleeping.reset();
	}

	if (!pending_objects_awake.is_empty()) {
		total_added += pending_objects_awake.size();
		JPH::BodyInterface::AddState add_state = body_iface.AddBodiesPrepare(pending_objects_awake.ptr(), pending_objects_awake.size());
		body_iface.AddBodiesFinalize(pending_objects_awake.ptr(), pending_objects_awake.size(), add_state, JPH::EActivation::Activate);
		pending_objects_awake.reset();
	}

	// PlayForge v7-10: Optimize broadphase QuadTree once after bulk scene/wave insertion (>= 64 bodies)
	// so newly spawned worlds start with balanced broadphase trees from Tick 0 (matching native Jolt best practice).
	if (total_added >= 64u) {
		physics_system->OptimizeBroadPhase();
	}
}

void JoltSpace3D::set_is_object_sleeping(const JPH::BodyID &p_jolt_id, bool p_enable) {
	if (p_enable) {
		if (pending_objects_awake.erase_unordered(p_jolt_id)) {
			pending_objects_sleeping.push_back(p_jolt_id);
		} else if (pending_objects_sleeping.has(p_jolt_id)) {
			// Do nothing.
		} else {
			get_body_iface().DeactivateBody(p_jolt_id);
		}
	} else {
		if (pending_objects_sleeping.erase_unordered(p_jolt_id)) {
			pending_objects_awake.push_back(p_jolt_id);
		} else if (pending_objects_awake.has(p_jolt_id)) {
			// Do nothing.
		} else {
			get_body_iface().ActivateBody(p_jolt_id);
		}
	}
}

void JoltSpace3D::enqueue_call_queries(SelfList<JoltBody3D> *p_body) {
	// This method will be called from the body activation listener on multiple threads during the simulation step.
	MutexLock body_call_queries_lock(body_call_queries_mutex);

	if (!p_body->in_list()) {
		body_call_queries_list.add(p_body);
	}
}

void JoltSpace3D::enqueue_call_queries(SelfList<JoltArea3D> *p_area) {
	if (!p_area->in_list()) {
		area_call_queries_list.add(p_area);
	}
}

void JoltSpace3D::dequeue_call_queries(SelfList<JoltBody3D> *p_body) {
	if (p_body->in_list()) {
		body_call_queries_list.remove(p_body);
	}
}

void JoltSpace3D::dequeue_call_queries(SelfList<JoltArea3D> *p_area) {
	if (p_area->in_list()) {
		area_call_queries_list.remove(p_area);
	}
}

void JoltSpace3D::enqueue_special_pre_step(SelfList<JoltBody3D> *p_body) {
	if (!p_body->in_list()) {
		special_pre_step_list.add(p_body);
	}
}

void JoltSpace3D::dequeue_special_pre_step(SelfList<JoltBody3D> *p_body) {
	if (p_body->in_list()) {
		special_pre_step_list.remove(p_body);
	}
}

void JoltSpace3D::enqueue_shapes_changed(SelfList<JoltShapedObject3D> *p_object) {
	if (!p_object->in_list()) {
		shapes_changed_list.add(p_object);
	}
}

void JoltSpace3D::dequeue_shapes_changed(SelfList<JoltShapedObject3D> *p_object) {
	if (p_object->in_list()) {
		shapes_changed_list.remove(p_object);
	}
}

void JoltSpace3D::enqueue_needs_optimization(SelfList<JoltShapedObject3D> *p_object) {
	if (!p_object->in_list()) {
		needs_optimization_list.add(p_object);
	}
}

void JoltSpace3D::dequeue_needs_optimization(SelfList<JoltShapedObject3D> *p_object) {
	if (p_object->in_list()) {
		needs_optimization_list.remove(p_object);
	}
}

void JoltSpace3D::add_joint(JPH::Constraint *p_jolt_ref) {
	physics_system->AddConstraint(p_jolt_ref);
	constraint_count++;
}

void JoltSpace3D::add_joint(JoltJoint3D *p_joint) {
	add_joint(p_joint->get_jolt_ref());
}

void JoltSpace3D::remove_joint(JPH::Constraint *p_jolt_ref) {
	physics_system->RemoveConstraint(p_jolt_ref);
	if (constraint_count > 0) {
		constraint_count--;
	}
}

void JoltSpace3D::remove_joint(JoltJoint3D *p_joint) {
	remove_joint(p_joint->get_jolt_ref());
}

namespace {

constexpr uint64_t PF_FNV1A_OFFSET = 14695981039346656037ULL;
constexpr uint64_t PF_FNV1A_PRIME = 1099511628211ULL;
constexpr int PF_JOLT_SNAPSHOT_VERSION = 1;

static inline uint64_t pf_fnv1a_bytes(uint64_t p_hash, const void *p_data, size_t p_size) {
	const uint8_t *bytes = static_cast<const uint8_t *>(p_data);
	for (size_t i = 0; i < p_size; ++i) {
		p_hash ^= (uint64_t)bytes[i];
		p_hash *= PF_FNV1A_PRIME;
	}
	return p_hash;
}

template <typename T>
static inline uint64_t pf_fnv1a_pod(uint64_t p_hash, const T &p_val) {
	return pf_fnv1a_bytes(p_hash, &p_val, sizeof(T));
}

static inline uint64_t pf_fnv1a_float(uint64_t p_hash, float p_val, double p_quantize) {
	if (p_quantize > 0.0) {
		const int64_t q = (int64_t)Math::round((double)p_val / p_quantize);
		return pf_fnv1a_pod(p_hash, q);
	}
	const float norm = (p_val == 0.0f) ? 0.0f : p_val;
	uint32_t bits = 0;
	memcpy(&bits, &norm, sizeof(bits));
	return pf_fnv1a_pod(p_hash, bits);
}

class JoltBufferStateRecorder final : public JPH::StateRecorder {
	LocalVector<uint8_t> write_buf;
	const uint8_t *read_ptr = nullptr;
	size_t read_size = 0;
	size_t read_pos = 0;
	bool eof = false;
	bool failed = false;

public:
	JoltBufferStateRecorder() = default;
	JoltBufferStateRecorder(const uint8_t *p_data, size_t p_size) :
			read_ptr(p_data), read_size(p_size) {}

	virtual void WriteBytes(const void *inData, size_t inNumBytes) override {
		if (inNumBytes == 0) {
			return;
		}
		const uint32_t old_size = write_buf.size();
		write_buf.resize(old_size + (uint32_t)inNumBytes);
		memcpy(write_buf.ptr() + old_size, inData, inNumBytes);
	}

	virtual void ReadBytes(void *outData, size_t inNumBytes) override {
		if (inNumBytes == 0) {
			return;
		}
		if (read_ptr == nullptr || read_pos + inNumBytes > read_size) {
			eof = true;
			failed = true;
			return;
		}
		memcpy(outData, read_ptr + read_pos, inNumBytes);
		read_pos += inNumBytes;
	}

	virtual bool IsEOF() const override { return eof; }
	virtual bool IsFailed() const override { return failed; }

	const LocalVector<uint8_t> &get_write_buffer() const { return write_buf; }
};

} // namespace

uint64_t JoltSpace3D::compute_settings_hash() const {
	uint64_t h = PF_FNV1A_OFFSET;
	const JPH::PhysicsSettings s = physics_system->GetPhysicsSettings();
	h = pf_fnv1a_pod(h, s.mBaumgarte);
	h = pf_fnv1a_pod(h, s.mSpeculativeContactDistance);
	h = pf_fnv1a_pod(h, s.mPenetrationSlop);
	h = pf_fnv1a_pod(h, s.mLinearCastThreshold);
	h = pf_fnv1a_pod(h, s.mLinearCastMaxPenetration);
	h = pf_fnv1a_pod(h, s.mBodyPairCacheMaxDeltaPositionSq);
	h = pf_fnv1a_pod(h, s.mBodyPairCacheCosMaxDeltaRotationDiv2);
	h = pf_fnv1a_pod(h, s.mNumVelocitySteps);
	h = pf_fnv1a_pod(h, s.mNumPositionSteps);
	h = pf_fnv1a_pod(h, s.mMinVelocityForRestitution);
	h = pf_fnv1a_pod(h, s.mTimeBeforeSleep);
	h = pf_fnv1a_pod(h, s.mPointVelocitySleepThreshold);
	const uint8_t b_flags = (s.mUseBodyPairContactCache ? 1u : 0u) | (s.mAllowSleeping ? 2u : 0u);
	h = pf_fnv1a_pod(h, b_flags);
	const JPH::Vec3 g = physics_system->GetGravity();
	h = pf_fnv1a_float(h, g.GetX(), 0.0);
	h = pf_fnv1a_float(h, g.GetY(), 0.0);
	h = pf_fnv1a_float(h, g.GetZ(), 0.0);
	const int32_t gsk_mode = JPH::g_playforge_gsk_mode.load(std::memory_order_relaxed);
	const int32_t s4 = JPH::g_playforge_stage4_flags.load(std::memory_order_relaxed);
	const int32_t s5 = JPH::g_playforge_stage5_flags.load(std::memory_order_relaxed);
	const int32_t s6 = JPH::g_playforge_stage6_flags.load(std::memory_order_relaxed);
	const int32_t s7 = JPH::g_playforge_stage7_flags.load(std::memory_order_relaxed);
	const int32_t s8 = JPH::g_playforge_stage8_flags.load(std::memory_order_relaxed);
	const int32_t s9 = JPH::g_playforge_stage9_flags.load(std::memory_order_relaxed);
	const int32_t s10 = JPH::g_playforge_stage10_flags.load(std::memory_order_relaxed);
	const int32_t s11 = JPH::g_playforge_stage11_flags.load(std::memory_order_relaxed);
	const int32_t approx = JPH::g_playforge_approx_flags.load(std::memory_order_relaxed);
	h = pf_fnv1a_pod(h, gsk_mode);
	h = pf_fnv1a_pod(h, s4);
	h = pf_fnv1a_pod(h, s5);
	h = pf_fnv1a_pod(h, s6);
	h = pf_fnv1a_pod(h, s7);
	h = pf_fnv1a_pod(h, s8);
	h = pf_fnv1a_pod(h, s9);
	h = pf_fnv1a_pod(h, s10);
	h = pf_fnv1a_pod(h, s11);
	h = pf_fnv1a_pod(h, approx);
	return h;
}

uint64_t JoltSpace3D::compute_topology_hash() {
	if (!stepping) {
		flush_pending_objects();
	}
	JPH::BodyIDVector body_ids;
	physics_system->GetBodies(body_ids);
	std::sort(body_ids.begin(), body_ids.end(), [](const JPH::BodyID &p_a, const JPH::BodyID &p_b) {
		return p_a.GetIndexAndSequenceNumber() < p_b.GetIndexAndSequenceNumber();
	});

	uint64_t h = PF_FNV1A_OFFSET;
	const uint32_t num_bodies = (uint32_t)body_ids.size();
	h = pf_fnv1a_pod(h, num_bodies);
	h = pf_fnv1a_pod(h, constraint_count);
	for (const JPH::BodyID &id : body_ids) {
		const uint32_t raw_id = id.GetIndexAndSequenceNumber();
		h = pf_fnv1a_pod(h, raw_id);
	}
	return h;
}

uint64_t JoltSpace3D::compute_state_hash(real_t p_quantize) {
	if (!stepping) {
		flush_pending_objects();
	}
	JPH::BodyIDVector body_ids;
	physics_system->GetBodies(body_ids);
	std::sort(body_ids.begin(), body_ids.end(), [](const JPH::BodyID &p_a, const JPH::BodyID &p_b) {
		return p_a.GetIndexAndSequenceNumber() < p_b.GetIndexAndSequenceNumber();
	});

	const double q = (double)p_quantize;
	uint64_t h = PF_FNV1A_OFFSET;
	for (const JPH::BodyID &id : body_ids) {
		const JPH::Body *jb = try_get_jolt_body(id);
		if (jb == nullptr || jb->IsSensor()) {
			continue;
		}
		const uint32_t raw_id = id.GetIndexAndSequenceNumber();
		const uint8_t active_flag = jb->IsActive() ? 1u : 0u;
		h = pf_fnv1a_pod(h, raw_id);
		h = pf_fnv1a_pod(h, active_flag);

		const JPH::RVec3 pos = jb->GetPosition();
		h = pf_fnv1a_float(h, (float)pos.GetX(), q);
		h = pf_fnv1a_float(h, (float)pos.GetY(), q);
		h = pf_fnv1a_float(h, (float)pos.GetZ(), q);

		JPH::Quat rot = jb->GetRotation();
		if (rot.GetW() < 0.0f) {
			rot = -rot;
		}
		h = pf_fnv1a_float(h, rot.GetX(), q);
		h = pf_fnv1a_float(h, rot.GetY(), q);
		h = pf_fnv1a_float(h, rot.GetZ(), q);
		h = pf_fnv1a_float(h, rot.GetW(), q);

		const JPH::Vec3 lv = jb->GetLinearVelocity();
		h = pf_fnv1a_float(h, lv.GetX(), q);
		h = pf_fnv1a_float(h, lv.GetY(), q);
		h = pf_fnv1a_float(h, lv.GetZ(), q);

		const JPH::Vec3 av = jb->GetAngularVelocity();
		h = pf_fnv1a_float(h, av.GetX(), q);
		h = pf_fnv1a_float(h, av.GetY(), q);
		h = pf_fnv1a_float(h, av.GetZ(), q);
	}
	return h;
}

Dictionary JoltSpace3D::get_capabilities() {
	Dictionary caps;
	caps["backend_id"] = "JoltPhysics3D";
	caps["backend_revision"] = "jolt-5.2.0-playforge-stage6";
	caps["capability_tier"] = "C2";
	caps["supports_manual_step"] = true;
	caps["supports_native_snapshot"] = true;
	caps["supports_replay_event_suppression"] = true;
	caps["deterministic_same_host"] = true;
	caps["cross_platform_deterministic"] = false;
	caps["snapshot_version"] = PF_JOLT_SNAPSHOT_VERSION;
	caps["settings_hash"] = (int64_t)compute_settings_hash();
	caps["topology_hash"] = (int64_t)compute_topology_hash();
	caps["step_count"] = (int64_t)step_count;
	caps["manual_step"] = manual_step;
	caps["body_count"] = (int64_t)physics_system->GetNumBodies();
	caps["constraint_count"] = (int64_t)constraint_count;
	return caps;
}

Dictionary JoltSpace3D::capture_snapshot(int64_t p_tick) {
	Dictionary snap;
	if (stepping) {
		snap["ok"] = false;
		snap["error"] = (int)ERR_BUSY;
		return snap;
	}

	flush_pending_objects();
	while (needs_optimization_list.first()) {
		JoltShapedObject3D *object = needs_optimization_list.first()->self();
		needs_optimization_list.remove(needs_optimization_list.first());
		object->commit_shapes(true);
	}

	JPH::BodyIDVector body_ids;
	physics_system->GetBodies(body_ids);
	std::sort(body_ids.begin(), body_ids.end(), [](const JPH::BodyID &p_a, const JPH::BodyID &p_b) {
		return p_a.GetIndexAndSequenceNumber() < p_b.GetIndexAndSequenceNumber();
	});

	JoltBufferStateRecorder recorder;
	physics_system->SaveState(recorder, JPH::EStateRecorderState::All);
	if (recorder.IsFailed()) {
		snap["ok"] = false;
		snap["error"] = (int)FAILED;
		return snap;
	}

	const LocalVector<uint8_t> &raw_jolt = recorder.get_write_buffer();
	PackedByteArray backend_blob;
	backend_blob.resize((int64_t)raw_jolt.size());
	if (!raw_jolt.is_empty()) {
		memcpy(backend_blob.ptrw(), raw_jolt.ptr(), raw_jolt.size());
	}

	LocalVector<JoltBody3D::SnapshotExtraState> extra_states;
	extra_states.reserve(body_ids.size());
	PackedInt64Array body_id_map;
	body_id_map.resize((int64_t)body_ids.size() * 2);
	int64_t *id_map_w = body_id_map.ptrw();

	for (size_t i = 0; i < body_ids.size(); ++i) {
		const JPH::BodyID &id = body_ids[i];
		const JoltObject3D *obj = try_get_object(id);
		id_map_w[i * 2] = obj ? (int64_t)obj->get_rid().get_id() : 0;
		id_map_w[i * 2 + 1] = (int64_t)id.GetIndexAndSequenceNumber();
		if (obj != nullptr) {
			if (const JoltBody3D *body = obj->as_body()) {
				JoltBody3D::SnapshotExtraState extra;
				body->write_snapshot_extra(extra);
				extra_states.push_back(extra);
			}
		}
	}

	PackedByteArray godot_body_blob;
	const size_t extra_bytes = extra_states.size() * sizeof(JoltBody3D::SnapshotExtraState);
	godot_body_blob.resize((int64_t)extra_bytes);
	if (extra_bytes > 0) {
		memcpy(godot_body_blob.ptrw(), extra_states.ptr(), extra_bytes);
	}

	snap["ok"] = true;
	snap["error"] = (int)OK;
	snap["snapshot_version"] = PF_JOLT_SNAPSHOT_VERSION;
	snap["tick"] = (p_tick >= 0) ? p_tick : (int64_t)step_count;
	snap["step_count"] = (int64_t)step_count;
	snap["last_step"] = (double)last_step;
	snap["solver_vel_steps"] = (int64_t)last_solver_vel_steps;
	snap["solver_pos_steps"] = (int64_t)last_solver_pos_steps;
	snap["backend_id"] = "JoltPhysics3D";
	snap["backend_revision"] = "jolt-5.2.0-playforge-stage6";
	snap["settings_hash"] = (int64_t)compute_settings_hash();
	snap["topology_hash"] = (int64_t)compute_topology_hash();
	snap["body_count"] = (int64_t)body_ids.size();
	snap["constraint_count"] = (int64_t)constraint_count;
	snap["body_id_map"] = body_id_map;
	snap["backend_blob"] = backend_blob;
	snap["godot_body_blob"] = godot_body_blob;
	return snap;
}

Error JoltSpace3D::restore_snapshot(const Dictionary &p_snapshot) {
	if (stepping) {
		return ERR_BUSY;
	}
	if (!p_snapshot.get("ok", false)) {
		return ERR_INVALID_DATA;
	}
	if ((int)p_snapshot.get("snapshot_version", 0) != PF_JOLT_SNAPSHOT_VERSION) {
		return ERR_INVALID_DATA;
	}
	if (String(p_snapshot.get("backend_id", "")) != "JoltPhysics3D") {
		return ERR_INVALID_DATA;
	}

	flush_pending_objects();
	while (needs_optimization_list.first()) {
		JoltShapedObject3D *object = needs_optimization_list.first()->self();
		needs_optimization_list.remove(needs_optimization_list.first());
		object->commit_shapes(true);
	}

	const uint64_t snap_settings_hash = (uint64_t)(int64_t)p_snapshot.get("settings_hash", 0);
	const uint64_t cur_settings_hash = compute_settings_hash();
	if (snap_settings_hash != cur_settings_hash) {
		return ERR_INVALID_DATA;
	}

	const uint64_t snap_topology_hash = (uint64_t)(int64_t)p_snapshot.get("topology_hash", 0);
	const uint64_t cur_topology_hash = compute_topology_hash();
	if (snap_topology_hash != cur_topology_hash) {
		return ERR_INVALID_DATA;
	}

	const PackedByteArray backend_blob = p_snapshot.get("backend_blob", PackedByteArray());
	if (backend_blob.is_empty()) {
		return ERR_INVALID_DATA;
	}

	const PackedByteArray godot_body_blob = p_snapshot.get("godot_body_blob", PackedByteArray());
	if ((size_t)godot_body_blob.size() % sizeof(JoltBody3D::SnapshotExtraState) != 0) {
		return ERR_INVALID_DATA;
	}

	// Clear stale callbacks & contact buffers before restoring internal Jolt state.
	while (body_call_queries_list.first()) {
		body_call_queries_list.remove(body_call_queries_list.first());
	}
	while (area_call_queries_list.first()) {
		area_call_queries_list.remove(area_call_queries_list.first());
	}
	contact_listener->reset_for_restore();

	JoltBufferStateRecorder recorder(backend_blob.ptr(), (size_t)backend_blob.size());
	if (!physics_system->RestoreState(recorder) || recorder.IsFailed()) {
		return ERR_FILE_CORRUPT;
	}

	// Restore Godot-side per-body dynamic state (constant forces, kinematic targets, dampings).
	const size_t extra_count = (size_t)godot_body_blob.size() / sizeof(JoltBody3D::SnapshotExtraState);
	const JoltBody3D::SnapshotExtraState *extras = reinterpret_cast<const JoltBody3D::SnapshotExtraState *>(godot_body_blob.ptr());
	for (size_t i = 0; i < extra_count; ++i) {
		const JPH::BodyID bid(extras[i].jolt_body_id);
		if (JoltBody3D *body = try_get_body(bid)) {
			body->restore_snapshot_extra(extras[i]);
		}
	}

	const JPH::uint vel_steps = (JPH::uint)(int64_t)p_snapshot.get("solver_vel_steps", (int64_t)last_solver_vel_steps);
	const JPH::uint pos_steps = (JPH::uint)(int64_t)p_snapshot.get("solver_pos_steps", (int64_t)last_solver_pos_steps);
	if (vel_steps != last_solver_vel_steps || pos_steps != last_solver_pos_steps) {
		JPH::PhysicsSettings settings = physics_system->GetPhysicsSettings();
		settings.mNumVelocitySteps = vel_steps;
		settings.mNumPositionSteps = pos_steps;
		physics_system->SetPhysicsSettings(settings);
		last_solver_vel_steps = vel_steps;
		last_solver_pos_steps = pos_steps;
	}

	step_count = (uint64_t)(int64_t)p_snapshot.get("step_count", 0);
	last_step = (float)(double)p_snapshot.get("last_step", 0.0);
	return OK;
}

#ifdef DEBUG_ENABLED

void JoltSpace3D::dump_debug_snapshot(const String &p_dir) {
	const Dictionary datetime = Time::get_singleton()->get_datetime_dict_from_system();
	const String datetime_str = vformat("%04d-%02d-%02d_%02d-%02d-%02d", datetime["year"], datetime["month"], datetime["day"], datetime["hour"], datetime["minute"], datetime["second"]);
	const String path = p_dir + vformat("/jolt_snapshot_%s_%d.bin", datetime_str, rid.get_id());

	Ref<FileAccess> file_access = FileAccess::open(path, FileAccess::ModeFlags::WRITE);
	ERR_FAIL_COND_MSG(file_access.is_null(), vformat("Failed to open '%s' for writing when saving snapshot of physics space with RID '%d'.", path, rid.get_id()));

	JPH::PhysicsScene physics_scene;
	physics_scene.FromPhysicsSystem(physics_system);

	for (JPH::BodyCreationSettings &settings : physics_scene.GetBodies()) {
		const JoltObject3D *object = reinterpret_cast<const JoltObject3D *>(settings.mUserData);

		if (const JoltBody3D *body = object->as_body()) {
			// Since we apply our own damping, while leaving Jolt's own values at zero, we need to transfer over the correct values.
			settings.mLinearDamping = body->get_total_linear_damp();
			settings.mAngularDamping = body->get_total_angular_damp();
		}

		settings.SetShape(JoltShape3D::without_custom_shapes(settings.GetShape()));
	}

	JoltStreamOutputWrapper output_stream(file_access);
	physics_scene.SaveBinaryState(output_stream, true, false);

	ERR_FAIL_COND_MSG(file_access->get_error() != OK, vformat("Writing snapshot of physics space with RID '%d' to '%s' failed with error '%s'.", rid.get_id(), path, VariantUtilityFunctions::error_string(file_access->get_error())));

	print_line(vformat("Snapshot of physics space with RID '%d' saved to '%s'.", rid.get_id(), path));
}

const PackedVector3Array &JoltSpace3D::get_debug_contacts() const {
	return contact_listener->get_debug_contacts();
}

int JoltSpace3D::get_debug_contact_count() const {
	return contact_listener->get_debug_contact_count();
}

int JoltSpace3D::get_max_debug_contacts() const {
	return contact_listener->get_max_debug_contacts();
}

void JoltSpace3D::set_max_debug_contacts(int p_count) {
	contact_listener->set_max_debug_contacts(p_count);
}

#endif
