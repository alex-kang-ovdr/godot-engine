#include "simulation_ball.h"

#include "core/math/math_funcs.h"
#include "core/object/class_db.h"
#include "core/templates/vector.h"
#include "scene/3d/physics/collision_shape_3d.h"
#include "scene/3d/physics/static_body_3d.h"
#include "scene/resources/3d/box_shape_3d.h"
#include "scene/resources/3d/world_boundary_shape_3d.h"
#include "scene/resources/physics_material.h"

#include <cmath>

#define SB_BIND_PROP(m_type, m_name)                                                               \
	ClassDB::bind_method(D_METHOD("set_" #m_name, #m_name), &SimulationBall::set_##m_name);        \
	ClassDB::bind_method(D_METHOD("get_" #m_name), &SimulationBall::get_##m_name);                 \
	ADD_PROPERTY(PropertyInfo(m_type, #m_name), "set_" #m_name, "get_" #m_name);

SimulationBall::SimulationBall() {
	component_ = memnew(BallSimulatorComponent3D);
	component_->set_use_physics_world(use_physics_world);
	add_child(component_, false, INTERNAL_MODE_FRONT);
}

bool SimulationBall::is_backend_available() {
	return true;
}

bool SimulationBall::has_native_backend() const {
	return component_ != nullptr;
}

String SimulationBall::get_backend_name() const {
	return component_ != nullptr ? String("BallSimulatorComponent3D") : String("Unavailable");
}

void SimulationBall::set_use_physics_world(bool p_val) {
	use_physics_world = p_val;
	if (component_ != nullptr) {
		component_->set_use_physics_world(p_val);
	}
}

void SimulationBall::set_editor_ball_sim_params(const Ref<BallSimParams> &p_params) {
	editor_ball_sim_params = p_params;
}

Ref<BallSimParams> SimulationBall::get_editor_ball_sim_params() const {
	return editor_ball_sim_params;
}

Transform3D SimulationBall::_node_world_transform(const Node3D *p_node) {
	if (p_node == nullptr) {
		return Transform3D();
	}
	if (p_node->is_inside_tree()) {
		return p_node->get_global_transform();
	}
	Transform3D xform = p_node->get_transform();
	const Node *parent = p_node->get_parent();
	while (const Node3D *parent_3d = Object::cast_to<Node3D>(parent)) {
		xform = parent_3d->get_transform() * xform;
		parent = parent_3d->get_parent();
	}
	return xform;
}

int64_t SimulationBall::sync_scene_colliders(Node *p_scene_root) {
	if (component_ == nullptr || p_scene_root == nullptr) {
		return 0;
	}
	collider_node_by_id_.clear();
	component_->clear_primitive_colliders();

	int64_t added = 0;
	Vector<Node *> stack;
	stack.push_back(p_scene_root);
	while (!stack.is_empty()) {
		Node *node = stack[stack.size() - 1];
		stack.resize(stack.size() - 1);
		const int child_count = node->get_child_count();
		for (int i = 0; i < child_count; ++i) {
			stack.push_back(node->get_child(i));
		}
		if (StaticBody3D *body = Object::cast_to<StaticBody3D>(node)) {
			const ObjectID oid = body->get_instance_id();
			const int64_t cid = static_cast<int64_t>(static_cast<uint64_t>(oid));
			collider_node_by_id_.insert(cid, oid);
			Ref<PhysicsMaterial> phys_mat = body->get_physics_material_override();
			const bool has_mat = phys_mat.is_valid();
			const double rest = has_mat ? phys_mat->get_bounce() : 0.0;
			const double fric = has_mat ? phys_mat->get_friction() : 0.0;
			const int body_children = body->get_child_count();
			for (int j = 0; j < body_children; ++j) {
				CollisionShape3D *cs = Object::cast_to<CollisionShape3D>(body->get_child(j));
				if (cs == nullptr || cs->is_disabled()) {
					continue;
				}
				Ref<Shape3D> shape = cs->get_shape();
				if (!shape.is_valid()) {
					continue;
				}
				const Transform3D xform = _node_world_transform(cs);
				if (Ref<WorldBoundaryShape3D> wb = shape; wb.is_valid()) {
					const Plane plane = wb->get_plane();
					const Vector3 normal = xform.basis.xform(plane.normal).normalized();
					const Vector3 point = xform.xform(plane.normal * plane.d);
					component_->add_plane_collider(cid, body->get_collision_layer(), point, normal, has_mat, rest, fric);
					added += 1;
				} else if (Ref<BoxShape3D> box = shape; box.is_valid()) {
					const Vector3 half_ext = box->get_size() * 0.5;
					const Vector3 scale = xform.basis.get_scale();
					const Vector3 scaled_half(half_ext.x * scale.x, half_ext.y * scale.y, half_ext.z * scale.z);
					const Basis ortho = xform.basis.orthonormalized();
					component_->add_box_collider(cid, body->get_collision_layer(), Transform3D(ortho, xform.origin), scaled_half, has_mat, rest, fric);
					added += 1;
				}
			}
		}
	}
	return added;
}

Node *SimulationBall::get_collider_node(int64_t p_collider_id) const {
	if (const ObjectID *oid = collider_node_by_id_.getptr(p_collider_id)) {
		return Object::cast_to<Node>(ObjectDB::get_instance(*oid));
	}
	if (p_collider_id != 0) {
		return Object::cast_to<Node>(ObjectDB::get_instance(ObjectID(static_cast<uint64_t>(p_collider_id))));
	}
	return nullptr;
}

void SimulationBall::_apply_settings_to_core(const Ref<BallSimParams> &p_params) {
	if (component_ == nullptr || !p_params.is_valid()) {
		return;
	}
	component_->set_use_physics_world(use_physics_world);

	const double min_speed_cms = p_params->get_min_speed_for_magnus() * KMH_TO_CMS;
	const double max_speed_cms = MAX(p_params->get_max_speed_for_magnus() * KMH_TO_CMS, min_speed_cms + 0.0001);
	const float inertia_s = static_cast<float>(p_params->get_inertia_scale());

	ball_simulator::BallSimulatorConfig &c = component_->get_core().config;
	c.min_speed = 1.0f;
	c.spin_magnus_weight = static_cast<float>(p_params->get_spin_magnus_weight());
	c.min_spin_for_magnus = static_cast<float>(p_params->get_min_spin_for_magnus() * RPM_TO_RAD);
	c.min_speed_for_magnus = static_cast<float>(min_speed_cms);
	c.max_speed_for_magnus = static_cast<float>(max_speed_cms);
	c.linear_damping = static_cast<float>(p_params->get_damping_linear());
	c.angular_damping = static_cast<float>(p_params->get_damping_angular());
	c.rolling_friction_coeff = static_cast<float>(p_params->get_rolling_friction());
	c.yaw_spin_friction_coeff = static_cast<float>(yaw_spin_friction_coeff);
	c.spin_hook_friction_coeff = static_cast<float>(spin_hook_friction_coeff);
	c.bounced_spin_multiplier = 0.9f;
	c.default_restitution = static_cast<float>(p_params->get_restitution());
	c.default_friction = static_cast<float>(p_params->get_friction());
	c.inertia_tensor_scale = ball_simulator::Vec3(inertia_s, inertia_s, inertia_s);
	c.after_bounce_angular_multiply = static_cast<float>(after_bounce_angular_multiply);
	c.before_bounce_angular_retention = static_cast<float>(before_bounce_angular_retention);
	c.max_allowed_impulse = static_cast<float>(max_allowed_impulse);
	c.enable_particle_solver = enable_particle_solver;
	c.solve_multi_plane_hit = solve_multi_plane_hit;
	c.initial_overlap_threshold = static_cast<float>(initial_overlap_threshold);
	c.skip_sub_step_when_start_penetrating = skip_sub_step_when_start_penetrating;
	c.max_penetration_recovery_distance = static_cast<float>(max_penetration_recovery_distance);
	c.hit_penetration_threshold_ratio = static_cast<float>(hit_penetration_threshold_ratio);
	c.max_allowed_penetration_ratio = static_cast<float>(max_allowed_penetration_ratio);
	c.enable_penetration_recovery = enable_penetration_recovery;
	c.penetration_recovery_ratio = static_cast<float>(penetration_recovery_ratio);
	c.detect_bounce_threshold = static_cast<float>(detect_bounce_threshold);
	c.max_sub_steps = static_cast<int32_t>(max_sub_steps);
	c.same_surface_normal_threshold = static_cast<float>(std::cos(Math::deg_to_rad(CLAMP(same_surface_normal_degree, 0.0, 60.0))));
	c.enable_micro_bounce_removal = enable_micro_bounce_removal;
	c.enable_micro_restitution_removal = enable_micro_restitution_removal;
	c.micro_restitution_ratio = static_cast<float>(micro_restitution_ratio);
	c.use_resting_contact_to_sleep = use_resting_contact_to_sleep;
	c.resting_to_sleeping_frame_threshold = static_cast<int32_t>(resting_to_sleeping_frame_threshold);
	c.resting_movement_epsilon = static_cast<float>(resting_movement_epsilon);
	c.resting_angular_velocity_threshold = static_cast<float>(resting_spin_speed_threshold * RPM_TO_RAD);
	c.max_allowed_speed = static_cast<float>(max_allowed_speed);
	c.max_allowed_snapshots = static_cast<int32_t>(max_allowed_snapshots);
	c.base_gravity = static_cast<float>(p_params->get_base_gravity());
	c.enable_gravity_falloff = p_params->get_enable_gravity_falloff();
	c.min_falloff_gravity = static_cast<float>(p_params->get_min_falloff_gravity());
	c.gravity_falloff_start_height = static_cast<float>(p_params->get_gravity_falloff_start_height());
	c.gravity_falloff_end_height = static_cast<float>(p_params->get_gravity_falloff_end_height());
	c.collision_mask = static_cast<uint32_t>(collision_mask);
}

bool SimulationBall::simulate(const Ref<BallSimParams> &p_params, bool p_auto_play) {
	if (component_ == nullptr || !p_params.is_valid()) {
		return false;
	}
	editor_ball_sim_params = p_params->duplicate_params();
	playback_time = 0.0;
	_apply_settings_to_core(editor_ball_sim_params);

	const int64_t sps = editor_ball_sim_params->get_steps_per_second();
	const float dt = sps > 0 ? static_cast<float>(1.0 / static_cast<double>(sps)) : (1.0f / 60.0f);
	const Vector3 raw_dir = editor_ball_sim_params->get_initial_direction();
	const Vector3 dir = raw_dir.length_squared() > 0.000001 ? raw_dir.normalized() : Vector3(0.0, 0.0, -1.0);

	ball_simulator::SimulateParams sp{};
	sp.ball_mass = static_cast<float>(editor_ball_sim_params->get_mass());
	sp.ball_radius = static_cast<float>(ball_radius);
	sp.initial_position = BallSimulatorComponent3D::to_core_vec3(editor_ball_sim_params->get_initial_position()) * ball_simulator::kMetersToCm;
	sp.initial_rotation = BallSimulatorComponent3D::to_core_quat(editor_ball_sim_params->get_initial_rotation());
	sp.initial_direction = BallSimulatorComponent3D::to_core_vec3(dir);
	sp.init_speed_cms = static_cast<float>(editor_ball_sim_params->get_initial_speed() * KMH_TO_CMS);
	sp.initial_spin_axis = BallSimulatorComponent3D::to_core_vec3(editor_ball_sim_params->get_initial_spin_axis());
	sp.forward_space_spin_axis = editor_ball_sim_params->get_forward_space_spin_axis();
	sp.init_spin_speed_rad_sec = static_cast<float>(editor_ball_sim_params->get_initial_spin_speed() * RPM_TO_RAD);
	sp.simulation_steps = static_cast<int32_t>(editor_ball_sim_params->get_simsteps());
	sp.step_interval = dt;
	sp.collision_mask = static_cast<uint32_t>(collision_mask);

	GodotBallCollisionWorldAdapter adapter(nullptr);
	const ball_simulator::IBallCollisionWorld *world = component_->resolve_collision_world(adapter);
	const bool ok = component_->get_core().simulate_ball_physics(world, sp);

	if (!ok) {
		ball_state = "Stopped";
		cached_snapshots_.clear();
		cached_bounces_.clear();
		return false;
	}

	_refresh_caches();
	ball_state = p_auto_play ? "Playing" : "Simulated";
	_sync_transform(0.0);
	return true;
}

Ref<BallSimTargetResult> SimulationBall::_solve_best_velocity(
		const Vector3 &p_start_pos_m,
		const Vector3 &p_target_pos_m,
		double p_target_radius_cm,
		const Vector3 &p_spin_axis,
		double p_spin_speed_rpm,
		bool p_forward_space,
		double p_desired_speed_kmh,
		bool p_use_desired_speed,
		double p_desired_pitch_deg,
		bool p_use_desired_pitch,
		int64_t p_step_count,
		int64_t p_max_samples) const {
	Ref<BallSimTargetResult> out;
	out.instantiate();
	if (component_ == nullptr) {
		return out;
	}

	ball_simulator::Vec3 out_dir = ball_simulator::Vec3::forward();
	float actual_cms = 0.0f;
	float time_to_target = 0.0f;
	const bool solved = component_->get_core().solve_best_velocity_to_target(
			out_dir,
			actual_cms,
			time_to_target,
			BallSimulatorComponent3D::to_core_vec3(p_start_pos_m) * ball_simulator::kMetersToCm,
			BallSimulatorComponent3D::to_core_vec3(p_target_pos_m) * ball_simulator::kMetersToCm,
			static_cast<float>(p_target_radius_cm),
			static_cast<float>(ball_radius),
			BallSimulatorComponent3D::to_core_vec3(p_spin_axis),
			static_cast<float>(p_spin_speed_rpm * RPM_TO_RAD),
			p_forward_space,
			static_cast<float>(p_desired_speed_kmh * KMH_TO_CMS),
			p_use_desired_speed,
			static_cast<float>(p_desired_pitch_deg),
			p_use_desired_pitch,
			static_cast<int32_t>(p_step_count),
			static_cast<int32_t>(p_max_samples));

	out->set_solved(solved);
	out->set_direction(BallSimulatorComponent3D::to_godot_vec3(out_dir));
	out->set_actual_speed(static_cast<double>(actual_cms) * CMS_TO_KMH);
	out->set_target_reached_time(time_to_target);
	return out;
}

Ref<BallSimTargetResult> SimulationBall::simulate_to_target(
		const Ref<BallSimParams> &p_params,
		const Vector3 &p_target_position,
		bool p_use_desired_speed,
		bool p_auto_play,
		bool p_use_desired_pitch,
		double p_desired_pitch_deg) {
	Ref<BallSimTargetResult> out;
	out.instantiate();
	if (component_ == nullptr || !p_params.is_valid()) {
		return out;
	}
	_apply_settings_to_core(p_params);
	Ref<BallSimTargetResult> solved = _solve_best_velocity(
			p_params->get_initial_position(),
			p_target_position,
			target_radius,
			p_params->get_initial_spin_axis(),
			p_params->get_initial_spin_speed(),
			p_params->get_forward_space_spin_axis(),
			p_params->get_initial_speed(),
			p_use_desired_speed,
			p_desired_pitch_deg,
			p_use_desired_pitch,
			p_params->get_simsteps(),
			32);

	out->set_solved(solved->get_solved());
	out->set_actual_speed(solved->get_actual_speed());
	out->set_direction(solved->get_direction());
	out->set_target_reached_time(solved->get_target_reached_time());

	Ref<BallSimParams> launch_params = p_params->duplicate_params();
	launch_params->set_initial_direction(solved->get_direction());
	launch_params->set_initial_speed(solved->get_actual_speed());
	simulate(launch_params, p_auto_play);
	return out;
}

Vector3 SimulationBall::get_best_velocity_to_target_at_time(
		double p_playback_time,
		const Vector3 &p_target_position,
		double p_desired_speed_kmh,
		const Vector3 &p_spin_axis,
		double p_spin_speed_rpm,
		int64_t p_step_count,
		double p_target_radius_cm,
		int64_t p_max_sample_count,
		bool p_use_desired_pitch_angle,
		double p_desired_pitch_angle_deg) {
	if (component_ == nullptr) {
		return Vector3();
	}
	Ref<BallSimParams> active_params = editor_ball_sim_params;
	if (!active_params.is_valid()) {
		active_params.instantiate();
	}
	_apply_settings_to_core(active_params);
	const Vector3 start_pos = !cached_snapshots_.is_empty()
			? get_cframe_at_time(p_playback_time).origin
			: (is_inside_tree() ? get_global_position() : get_position());
	Ref<BallSimTargetResult> res = _solve_best_velocity(
			start_pos,
			p_target_position,
			p_target_radius_cm,
			p_spin_axis,
			p_spin_speed_rpm,
			active_params->get_forward_space_spin_axis(),
			p_desired_speed_kmh,
			p_desired_speed_kmh > 0.0,
			p_desired_pitch_angle_deg,
			p_use_desired_pitch_angle,
			p_step_count,
			p_max_sample_count);
	return res->get_direction() * res->get_actual_speed();
}

bool SimulationBall::re_simulate_at_time(
		double p_playback_time,
		const Vector3 &p_direction,
		double p_speed_kmh,
		const Vector3 &p_spin_axis,
		double p_spin_speed_rpm,
		int64_t p_step_count) {
	if (component_ == nullptr) {
		return false;
	}
	Ref<BallSimParams> active_params = editor_ball_sim_params;
	if (!active_params.is_valid()) {
		active_params.instantiate();
	}
	_apply_settings_to_core(active_params);
	const Vector3 dir = p_direction.length_squared() > 0.000001 ? p_direction.normalized() : Vector3(0.0, 0.0, -1.0);

	ball_simulator::ReSimulateParams rp{};
	rp.playback_time = static_cast<float>(p_playback_time);
	rp.direction = BallSimulatorComponent3D::to_core_vec3(dir);
	rp.speed = static_cast<float>(p_speed_kmh * KMH_TO_CMS);
	rp.spin_axis = BallSimulatorComponent3D::to_core_vec3(p_spin_axis);
	rp.spin_speed = static_cast<float>(p_spin_speed_rpm * RPM_TO_RAD);
	rp.step_count = static_cast<int32_t>(p_step_count);
	rp.use_dynamic_collision = false;
	rp.forward_space_spin_axis = active_params->get_forward_space_spin_axis();

	GodotBallCollisionWorldAdapter adapter(nullptr);
	const ball_simulator::IBallCollisionWorld *world = component_->resolve_collision_world(adapter);
	const bool ok = component_->get_core().re_simulate_at_time(world, rp);
	if (ok) {
		_refresh_caches();
	}
	return ok;
}

bool SimulationBall::re_simulate_with_delay(
		double p_delay_seconds,
		const Vector3 &p_direction,
		double p_speed_kmh,
		const Vector3 &p_spin_axis,
		double p_spin_speed_rpm,
		int64_t p_step_count) {
	return re_simulate_at_time(playback_time + MAX(0.0, p_delay_seconds), p_direction, p_speed_kmh, p_spin_axis, p_spin_speed_rpm, p_step_count);
}

Ref<BallSimTargetResult> SimulationBall::re_simulate_spin_to_target_with_delay(
		double p_delay_seconds,
		const Vector3 &p_target_position,
		double p_desired_speed_kmh,
		const Vector3 &p_spin_axis,
		double p_spin_speed_rpm,
		int64_t p_step_count,
		bool p_use_desired_speed) {
	const double resim_time = playback_time + MAX(0.0, p_delay_seconds);
	const Vector3 pos = get_cframe_at_time(resim_time).origin;
	const bool forward_space = editor_ball_sim_params.is_valid() ? editor_ball_sim_params->get_forward_space_spin_axis() : true;
	Ref<BallSimTargetResult> solved = _solve_best_velocity(
			pos, p_target_position, target_radius,
			p_spin_axis, p_spin_speed_rpm, forward_space,
			p_desired_speed_kmh, p_use_desired_speed, 0.0, false, p_step_count, 24);
	re_simulate_at_time(resim_time, solved->get_direction(), solved->get_actual_speed(), p_spin_axis, p_spin_speed_rpm, p_step_count);
	return solved;
}

Ref<BallSimTargetResult> SimulationBall::re_simulate_to_target_with_delay(
		double p_delay_seconds,
		const Vector3 &p_target_position,
		double p_desired_speed_kmh,
		int64_t p_step_count,
		bool p_use_desired_speed) {
	const double resim_time = playback_time + MAX(0.0, p_delay_seconds);
	const Vector3 ang_rad = get_angular_velocity_at_time(resim_time);
	const double spin_rpm = ang_rad.length() * RAD_TO_RPM;
	const Vector3 spin_axis = ang_rad.length_squared() > 0.000001 ? ang_rad.normalized() : Vector3();
	return re_simulate_spin_to_target_with_delay(p_delay_seconds, p_target_position, p_desired_speed_kmh, spin_axis, spin_rpm, p_step_count, p_use_desired_speed);
}

bool SimulationBall::continue_simulation(int64_t p_step_count) {
	if (component_ == nullptr) {
		return false;
	}
	const bool ok = component_->continue_simulation(p_step_count, false);
	if (ok) {
		_refresh_caches();
	}
	return ok;
}

void SimulationBall::play(bool p_reset_playback_time) {
	if (cached_snapshots_.is_empty()) {
		return;
	}
	if (p_reset_playback_time) {
		Ref<BallSnapshot> first = cached_snapshots_[0];
		if (first.is_valid()) {
			playback_time = first->get_playback_time();
		}
	}
	ball_state = "Playing";
	_sync_transform(playback_time);
}

void SimulationBall::pause() {
	if (ball_state == "Playing") {
		ball_state = "Paused";
	}
}

void SimulationBall::stop(bool p_reset_ball_cframe) {
	ball_state = "Stopped";
	playback_time = 0.0;
	if (p_reset_ball_cframe) {
		ball_cframe = is_inside_tree() ? get_global_transform() : get_transform();
	}
}

void SimulationBall::advance_playback(double p_delta_s) {
	if (ball_state != "Playing" || cached_snapshots_.is_empty()) {
		return;
	}
	const double end_t = get_playback_end_time();
	playback_time = MIN(playback_time + p_delta_s * MAX(slomo_factor, 0.001), end_t);
	_sync_transform(playback_time);
	if (paused_when_sleeping && is_sleeping()) {
		pause();
	}
}

void SimulationBall::set_playback_time(double p_playback_time) {
	if (cached_snapshots_.is_empty()) {
		playback_time = p_playback_time;
		return;
	}
	Ref<BallSnapshot> first = cached_snapshots_[0];
	const double start_t = first.is_valid() ? first->get_playback_time() : 0.0;
	playback_time = CLAMP(p_playback_time, start_t, get_playback_end_time());
	_sync_transform(playback_time);
}

double SimulationBall::get_playback_end_time() const {
	if (cached_snapshots_.is_empty()) {
		return 0.0;
	}
	Ref<BallSnapshot> last = cached_snapshots_[cached_snapshots_.size() - 1];
	return last.is_valid() ? last->get_playback_time() : 0.0;
}

bool SimulationBall::is_sleeping() const {
	Ref<BallSnapshot> prev = get_prev_snapshot();
	if (!prev.is_valid()) {
		return false;
	}
	return prev->get_resting_frame_count() >= resting_to_sleeping_frame_threshold;
}

Transform3D SimulationBall::get_cframe_at_time(double p_time) const {
	if (component_ == nullptr) {
		return ball_cframe;
	}
	ball_simulator::Vec3 pos;
	ball_simulator::Quat rot;
	if (!component_->get_core().get_ball_position_and_rotation_at_time(static_cast<float>(p_time), pos, rot)) {
		return ball_cframe;
	}
	return Transform3D(Basis(BallSimulatorComponent3D::to_godot_quat(rot)), BallSimulatorComponent3D::to_godot_vec3(pos * ball_simulator::kCmToMeters));
}

double SimulationBall::get_speed_at_time(double p_time) const {
	if (component_ == nullptr) {
		return 0.0;
	}
	ball_simulator::Vec3 pos, dir, ang;
	ball_simulator::Quat rot;
	float speed = 0.0f;
	if (!component_->get_core().get_ball_properties_at_time(static_cast<float>(p_time), pos, rot, dir, speed, ang)) {
		return 0.0;
	}
	return static_cast<double>(speed) * CMS_TO_KMH;
}

Vector3 SimulationBall::get_linear_velocity_at_time(double p_time) const {
	if (component_ == nullptr) {
		return Vector3();
	}
	ball_simulator::Vec3 pos, dir, ang;
	ball_simulator::Quat rot;
	float speed = 0.0f;
	if (!component_->get_core().get_ball_properties_at_time(static_cast<float>(p_time), pos, rot, dir, speed, ang)) {
		return Vector3();
	}
	return BallSimulatorComponent3D::to_godot_vec3(dir) * static_cast<double>(speed);
}

Vector3 SimulationBall::get_angular_velocity_at_time(double p_time) const {
	if (component_ == nullptr) {
		return Vector3();
	}
	ball_simulator::Vec3 pos, dir, ang;
	ball_simulator::Quat rot;
	float speed = 0.0f;
	if (!component_->get_core().get_ball_properties_at_time(static_cast<float>(p_time), pos, rot, dir, speed, ang)) {
		return Vector3();
	}
	return BallSimulatorComponent3D::to_godot_vec3(ang);
}

double SimulationBall::get_spin_speed_at_time(double p_time) const {
	return get_angular_velocity_at_time(p_time).length() * RAD_TO_RPM;
}

Vector3 SimulationBall::get_current_playback_position() const {
	return get_cframe_at_time(playback_time).origin;
}

int64_t SimulationBall::get_current_snapshot_index() const {
	Ref<BallSnapshot> prev = get_prev_snapshot();
	return prev.is_valid() ? prev->get_snapshot_index() : -1;
}

Ref<BallSnapshot> SimulationBall::get_prev_snapshot() const {
	if (cached_snapshots_.is_empty()) {
		return Ref<BallSnapshot>();
	}
	const int64_t sps = editor_ball_sim_params.is_valid() ? editor_ball_sim_params->get_steps_per_second() : 60;
	const double step = sps > 0 ? (1.0 / static_cast<double>(sps)) : (1.0 / 60.0);
	Ref<BallSnapshot> first = cached_snapshots_[0];
	const double start_t = first.is_valid() ? first->get_playback_time() : 0.0;
	const int64_t idx = CLAMP(static_cast<int64_t>(std::floor((playback_time - start_t) / step)), int64_t(0), static_cast<int64_t>(cached_snapshots_.size() - 1));
	return cached_snapshots_[static_cast<int>(idx)];
}

Ref<BallSnapshot> SimulationBall::get_next_snapshot() const {
	if (cached_snapshots_.is_empty()) {
		return Ref<BallSnapshot>();
	}
	const int64_t sps = editor_ball_sim_params.is_valid() ? editor_ball_sim_params->get_steps_per_second() : 60;
	const double step = sps > 0 ? (1.0 / static_cast<double>(sps)) : (1.0 / 60.0);
	Ref<BallSnapshot> first = cached_snapshots_[0];
	const double start_t = first.is_valid() ? first->get_playback_time() : 0.0;
	const int64_t idx = CLAMP(static_cast<int64_t>(std::floor((playback_time - start_t) / step)) + 1, int64_t(0), static_cast<int64_t>(cached_snapshots_.size() - 1));
	return cached_snapshots_[static_cast<int>(idx)];
}

bool SimulationBall::is_valid_bounce_index(int64_t p_index) const {
	return p_index >= 0 && p_index < cached_bounces_.size();
}

Ref<BallBounce> SimulationBall::get_ball_bounce_by_index(int64_t p_index) const {
	if (!is_valid_bounce_index(p_index)) {
		Ref<BallBounce> invalid;
		invalid.instantiate();
		return invalid;
	}
	return cached_bounces_[static_cast<int>(p_index)];
}

Ref<BallBounce> SimulationBall::find_next_ball_bounce(bool p_bounce_hit_only) const {
	for (int i = 0; i < cached_bounces_.size(); ++i) {
		Ref<BallBounce> b = cached_bounces_[i];
		if (!b.is_valid()) {
			continue;
		}
		if (p_bounce_hit_only && !b->get_is_bounced_hit()) {
			continue;
		}
		if (b->get_bounced_time() >= playback_time) {
			return b;
		}
	}
	Ref<BallBounce> invalid;
	invalid.instantiate();
	return invalid;
}

double SimulationBall::get_remained_time_for_next_bounce() const {
	Ref<BallBounce> b = find_next_ball_bounce(true);
	if (!b.is_valid() || !b->get_valid()) {
		return -1.0;
	}
	return MAX(0.0, b->get_bounced_time() - playback_time);
}

void SimulationBall::_sync_transform(double p_time) {
	ball_cframe = get_cframe_at_time(p_time);
}

void SimulationBall::_refresh_caches() {
	cached_snapshots_.clear();
	cached_bounces_.clear();
	if (component_ == nullptr) {
		return;
	}
	const ball_simulator::BallSimulatorCore &core = component_->get_core();
	const int32_t snap_count = core.snapshot_count();
	cached_snapshots_.resize(snap_count);
	for (int32_t i = 0; i < snap_count; ++i) {
		const ball_simulator::BallSnapshot &s = core.snapshot_at(i);
		Ref<BallSnapshot> snap;
		snap.instantiate();
		snap->set_snapshot_index(s.snapshot_index);
		snap->set_playback_time(s.playback_time);
		snap->set_position(BallSimulatorComponent3D::to_godot_vec3(s.position * ball_simulator::kCmToMeters));
		snap->set_rotation(BallSimulatorComponent3D::to_godot_quat(s.rotation));
		snap->set_direction(BallSimulatorComponent3D::to_godot_vec3(s.direction));
		snap->set_speed(static_cast<double>(s.speed) * CMS_TO_KMH);
		snap->set_spin_axis(BallSimulatorComponent3D::to_godot_vec3(s.spin_axis));
		snap->set_spin_speed(static_cast<double>(s.spin_speed) * RAD_TO_RPM);
		snap->set_hit_count(s.hit_count);
		snap->set_resting_frame_count(s.resting_frame_count);
		cached_snapshots_[i] = snap;

		for (int32_t j = 0; j < s.bounce_count; ++j) {
			const ball_simulator::BallBounce &cb = s.bounces[j];
			Ref<BallBounce> b;
			b.instantiate();
			b->set_valid(true);
			b->set_snapshot_index(s.snapshot_index);
			b->set_bounced_time(cb.bounced_time);
			b->set_time_to_after_hit(cb.time_to_after_hit);
			b->set_remaining_delta_time(cb.remaining_delta_time);
			b->set_direction(BallSimulatorComponent3D::to_godot_vec3(cb.direction));
			b->set_speed(static_cast<double>(cb.speed) * CMS_TO_KMH);
			b->set_spin_speed(static_cast<double>(cb.spin_speed) * RAD_TO_RPM);
			b->set_angular_velocity(BallSimulatorComponent3D::to_godot_vec3(cb.angular_velocity) * RAD_TO_RPM);
			b->set_bounced_direction(BallSimulatorComponent3D::to_godot_vec3(cb.bounced_direction));
			b->set_bounced_speed(static_cast<double>(cb.bounced_speed) * CMS_TO_KMH);
			b->set_bounced_spin(static_cast<double>(cb.bounced_spin) * RAD_TO_RPM);
			b->set_bounced_angular_velocity(BallSimulatorComponent3D::to_godot_vec3(cb.bounced_angular_velocity) * RAD_TO_RPM);
			b->set_bounced_position(BallSimulatorComponent3D::to_godot_vec3(cb.bounced_position * ball_simulator::kCmToMeters));
			b->set_bounced_rotation(BallSimulatorComponent3D::to_godot_quat(cb.bounced_rotation));
			b->set_start_pos(BallSimulatorComponent3D::to_godot_vec3(cb.start_pos * ball_simulator::kCmToMeters));
			b->set_impact_point(BallSimulatorComponent3D::to_godot_vec3(cb.hit.impact_point * ball_simulator::kCmToMeters));
			b->set_impact_normal(BallSimulatorComponent3D::to_godot_vec3(cb.hit.impact_normal));
			b->set_collider_id(static_cast<int64_t>(cb.hit.collider_id));
			b->set_is_bounced_hit(cb.is_bounced_hit);
			b->set_is_sliding_hit(cb.is_sliding_hit);
			b->set_v_rel(cb.v_rel);
			b->set_normal_impulse_magnitude(cb.normal_impulse_magnitude);
			b->set_angular_delta_size(cb.angular_delta_size);
			cached_bounces_.push_back(b);
		}
	}
}

void SimulationBall::_bind_methods() {
	ClassDB::bind_static_method("SimulationBall", D_METHOD("is_backend_available"), &SimulationBall::is_backend_available);
	ClassDB::bind_method(D_METHOD("has_native_backend"), &SimulationBall::has_native_backend);
	ClassDB::bind_method(D_METHOD("get_backend_name"), &SimulationBall::get_backend_name);
	ClassDB::bind_method(D_METHOD("get_component"), &SimulationBall::get_component);

	ClassDB::bind_method(D_METHOD("sync_scene_colliders", "scene_root"), &SimulationBall::sync_scene_colliders);
	ClassDB::bind_method(D_METHOD("get_collider_node", "collider_id"), &SimulationBall::get_collider_node);

	ClassDB::bind_method(D_METHOD("simulate", "params", "auto_play"), &SimulationBall::simulate, DEFVAL(true));
	ClassDB::bind_method(
			D_METHOD("simulate_to_target", "params", "target_position", "use_desired_speed", "auto_play", "use_desired_pitch", "desired_pitch_deg"),
			&SimulationBall::simulate_to_target,
			DEFVAL(false), DEFVAL(true), DEFVAL(false), DEFVAL(0.0));
	ClassDB::bind_method(
			D_METHOD("get_best_velocity_to_target_at_time", "in_playback_time", "target_position", "desired_speed_kmh", "spin_axis", "spin_speed_rpm", "step_count", "in_target_radius_cm", "max_sample_count", "use_desired_pitch_angle", "desired_pitch_angle_deg"),
			&SimulationBall::get_best_velocity_to_target_at_time,
			DEFVAL(120), DEFVAL(0.0), DEFVAL(32), DEFVAL(false), DEFVAL(0.0));

	ClassDB::bind_method(
			D_METHOD("re_simulate_at_time", "in_playback_time", "direction", "speed_kmh", "spin_axis", "spin_speed_rpm", "step_count"),
			&SimulationBall::re_simulate_at_time, DEFVAL(10));
	ClassDB::bind_method(
			D_METHOD("re_simulate_with_delay", "delay_seconds", "direction", "speed_kmh", "spin_axis", "spin_speed_rpm", "step_count"),
			&SimulationBall::re_simulate_with_delay, DEFVAL(10));
	ClassDB::bind_method(
			D_METHOD("re_simulate_spin_to_target_with_delay", "delay_seconds", "target_position", "desired_speed_kmh", "spin_axis", "spin_speed_rpm", "step_count", "use_desired_speed"),
			&SimulationBall::re_simulate_spin_to_target_with_delay, DEFVAL(10), DEFVAL(false));
	ClassDB::bind_method(
			D_METHOD("re_simulate_to_target_with_delay", "delay_seconds", "target_position", "desired_speed_kmh", "step_count", "use_desired_speed"),
			&SimulationBall::re_simulate_to_target_with_delay, DEFVAL(10), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("continue_simulation", "step_count"), &SimulationBall::continue_simulation);

	ClassDB::bind_method(D_METHOD("play", "reset_playback_time"), &SimulationBall::play, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("pause"), &SimulationBall::pause);
	ClassDB::bind_method(D_METHOD("stop", "reset_ball_cframe"), &SimulationBall::stop, DEFVAL(true));
	ClassDB::bind_method(D_METHOD("advance_playback", "delta_s"), &SimulationBall::advance_playback);

	ClassDB::bind_method(D_METHOD("get_playback_end_time"), &SimulationBall::get_playback_end_time);
	ClassDB::bind_method(D_METHOD("is_sleeping"), &SimulationBall::is_sleeping);
	ClassDB::bind_method(D_METHOD("get_cframe_at_time", "t"), &SimulationBall::get_cframe_at_time);
	ClassDB::bind_method(D_METHOD("get_speed_at_time", "t"), &SimulationBall::get_speed_at_time);
	ClassDB::bind_method(D_METHOD("get_linear_velocity_at_time", "t"), &SimulationBall::get_linear_velocity_at_time);
	ClassDB::bind_method(D_METHOD("get_angular_velocity_at_time", "t"), &SimulationBall::get_angular_velocity_at_time);
	ClassDB::bind_method(D_METHOD("get_spin_speed_at_time", "t"), &SimulationBall::get_spin_speed_at_time);
	ClassDB::bind_method(D_METHOD("get_current_playback_position"), &SimulationBall::get_current_playback_position);
	ClassDB::bind_method(D_METHOD("get_current_snapshot_index"), &SimulationBall::get_current_snapshot_index);
	ClassDB::bind_method(D_METHOD("get_prev_snapshot"), &SimulationBall::get_prev_snapshot);
	ClassDB::bind_method(D_METHOD("get_next_snapshot"), &SimulationBall::get_next_snapshot);

	ClassDB::bind_method(D_METHOD("get_ball_snapshots"), &SimulationBall::get_ball_snapshots);
	ClassDB::bind_method(D_METHOD("get_all_bounces"), &SimulationBall::get_all_bounces);
	ClassDB::bind_method(D_METHOD("is_valid_bounce_index", "index"), &SimulationBall::is_valid_bounce_index);
	ClassDB::bind_method(D_METHOD("get_ball_bounce_by_index", "index"), &SimulationBall::get_ball_bounce_by_index);
	ClassDB::bind_method(D_METHOD("find_next_ball_bounce", "bounce_hit_only"), &SimulationBall::find_next_ball_bounce, DEFVAL(true));
	ClassDB::bind_method(D_METHOD("get_remained_time_for_next_bounce"), &SimulationBall::get_remained_time_for_next_bounce);

	SB_BIND_PROP(Variant::FLOAT, ball_radius);
	SB_BIND_PROP(Variant::FLOAT, target_radius);
	SB_BIND_PROP(Variant::FLOAT, slomo_factor);
	SB_BIND_PROP(Variant::INT, collision_mask);
	SB_BIND_PROP(Variant::BOOL, use_physics_world);

	SB_BIND_PROP(Variant::FLOAT, after_bounce_angular_multiply);
	SB_BIND_PROP(Variant::FLOAT, before_bounce_angular_retention);
	SB_BIND_PROP(Variant::FLOAT, max_allowed_impulse);
	SB_BIND_PROP(Variant::BOOL, enable_particle_solver);
	SB_BIND_PROP(Variant::BOOL, solve_multi_plane_hit);
	SB_BIND_PROP(Variant::FLOAT, initial_overlap_threshold);
	SB_BIND_PROP(Variant::BOOL, skip_sub_step_when_start_penetrating);
	SB_BIND_PROP(Variant::FLOAT, max_penetration_recovery_distance);
	SB_BIND_PROP(Variant::FLOAT, hit_penetration_threshold_ratio);
	SB_BIND_PROP(Variant::FLOAT, max_allowed_penetration_ratio);
	SB_BIND_PROP(Variant::BOOL, enable_penetration_recovery);
	SB_BIND_PROP(Variant::FLOAT, penetration_recovery_ratio);
	SB_BIND_PROP(Variant::FLOAT, detect_bounce_threshold);
	SB_BIND_PROP(Variant::INT, max_sub_steps);
	SB_BIND_PROP(Variant::FLOAT, same_surface_normal_degree);
	SB_BIND_PROP(Variant::BOOL, enable_micro_bounce_removal);
	SB_BIND_PROP(Variant::BOOL, enable_micro_restitution_removal);
	SB_BIND_PROP(Variant::FLOAT, micro_restitution_ratio);
	SB_BIND_PROP(Variant::BOOL, use_resting_contact_to_sleep);
	SB_BIND_PROP(Variant::BOOL, paused_when_sleeping);
	SB_BIND_PROP(Variant::INT, resting_to_sleeping_frame_threshold);
	SB_BIND_PROP(Variant::FLOAT, resting_movement_epsilon);
	SB_BIND_PROP(Variant::FLOAT, resting_spin_speed_threshold);
	SB_BIND_PROP(Variant::FLOAT, yaw_spin_friction_coeff);
	SB_BIND_PROP(Variant::FLOAT, spin_hook_friction_coeff);
	SB_BIND_PROP(Variant::FLOAT, max_allowed_speed);
	SB_BIND_PROP(Variant::INT, max_allowed_snapshots);

	ClassDB::bind_method(D_METHOD("set_editor_ball_sim_params", "params"), &SimulationBall::set_editor_ball_sim_params);
	ClassDB::bind_method(D_METHOD("get_editor_ball_sim_params"), &SimulationBall::get_editor_ball_sim_params);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "editor_ball_sim_params", PROPERTY_HINT_RESOURCE_TYPE, "BallSimParams"), "set_editor_ball_sim_params", "get_editor_ball_sim_params");

	SB_BIND_PROP(Variant::FLOAT, playback_time);
	SB_BIND_PROP(Variant::STRING, ball_state);
	SB_BIND_PROP(Variant::TRANSFORM3D, ball_cframe);
}

#undef SB_BIND_PROP
