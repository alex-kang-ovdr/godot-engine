#pragma once

#include "ball_sim_types.h"
#include "ball_simulator_component_3d.h"

#include "core/templates/hash_map.h"
#include "core/variant/typed_array.h"
#include "scene/3d/node_3d.h"

// Native Godot 4 Node3D mirroring OVERDARE Sandbox Master-Mono ALuaSimulationBall.
// Owns an internal BallSimulatorComponent3D child and runs pure C++ BallSimulatorCore
// identically across Desktop, Mobile, and Web (Emscripten) builds with zero game-specific rules.
class SimulationBall : public Node3D {
	GDCLASS(SimulationBall, Node3D);

public:
	static constexpr double KMH_TO_CMS = 100000.0 / 3600.0;
	static constexpr double CMS_TO_KMH = 3600.0 / 100000.0;
	static constexpr double RPM_TO_RAD = 0.1047197551;
	static constexpr double RAD_TO_RPM = 9.54929659;

private:
	// Core tuning properties matching ALuaSimulationBall
	double ball_radius = 50.0; // cm
	double target_radius = 10.0; // cm
	double slomo_factor = 1.0;
	int64_t collision_mask = 0xffffffff;
	bool use_physics_world = true;

	// Advanced BallSimulatorComponent tuning properties matching Master-Mono defaults
	double after_bounce_angular_multiply = 0.95;
	double before_bounce_angular_retention = 0.99;
	double max_allowed_impulse = 1000.0;
	bool enable_particle_solver = false;
	bool solve_multi_plane_hit = false;
	double initial_overlap_threshold = 0.2;
	bool skip_sub_step_when_start_penetrating = false;
	double max_penetration_recovery_distance = 2.5;
	double hit_penetration_threshold_ratio = 0.01;
	double max_allowed_penetration_ratio = 0.5;
	bool enable_penetration_recovery = true;
	double penetration_recovery_ratio = 0.3;
	double detect_bounce_threshold = 10.0;
	int64_t max_sub_steps = 5;
	double same_surface_normal_degree = 15.0;
	bool enable_micro_bounce_removal = true;
	bool enable_micro_restitution_removal = true;
	double micro_restitution_ratio = 1.2;
	bool use_resting_contact_to_sleep = true;
	bool paused_when_sleeping = true;
	int64_t resting_to_sleeping_frame_threshold = 30;
	double resting_movement_epsilon = 0.1;
	double resting_spin_speed_threshold = 1.909859; // RPM
	double yaw_spin_friction_coeff = 0.02;
	double spin_hook_friction_coeff = 0.02;
	double max_allowed_speed = 10000.0;
	int64_t max_allowed_snapshots = 1800;

	Ref<BallSimParams> editor_ball_sim_params;
	double playback_time = 0.0;
	String ball_state = "Stopped";
	Transform3D ball_cframe;

	BallSimulatorComponent3D *component_ = nullptr;
	TypedArray<BallSnapshot> cached_snapshots_;
	TypedArray<BallBounce> cached_bounces_;
	HashMap<int64_t, ObjectID> collider_node_by_id_;

	static Transform3D _node_world_transform(const Node3D *p_node);
	void _apply_settings_to_core(const Ref<BallSimParams> &p_params);
	Ref<BallSimTargetResult> _solve_best_velocity(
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
			int64_t p_max_samples) const;
	void _refresh_caches();
	void _sync_transform(double p_time);

protected:
	static void _bind_methods();

public:
	SimulationBall();
	~SimulationBall() override = default;

	static bool is_backend_available();
	bool has_native_backend() const;
	String get_backend_name() const;
	BallSimulatorComponent3D *get_component() const { return component_; }

	int64_t sync_scene_colliders(Node *p_scene_root);
	Node *get_collider_node(int64_t p_collider_id) const;

	bool simulate(const Ref<BallSimParams> &p_params, bool p_auto_play = true);
	Ref<BallSimTargetResult> simulate_to_target(
			const Ref<BallSimParams> &p_params,
			const Vector3 &p_target_position,
			bool p_use_desired_speed = false,
			bool p_auto_play = true,
			bool p_use_desired_pitch = false,
			double p_desired_pitch_deg = 0.0);

	Vector3 get_best_velocity_to_target_at_time(
			double p_playback_time,
			const Vector3 &p_target_position,
			double p_desired_speed_kmh,
			const Vector3 &p_spin_axis,
			double p_spin_speed_rpm,
			int64_t p_step_count = 120,
			double p_target_radius_cm = 0.0,
			int64_t p_max_sample_count = 32,
			bool p_use_desired_pitch_angle = false,
			double p_desired_pitch_angle_deg = 0.0);

	bool re_simulate_at_time(
			double p_playback_time,
			const Vector3 &p_direction,
			double p_speed_kmh,
			const Vector3 &p_spin_axis,
			double p_spin_speed_rpm,
			int64_t p_step_count = 10);

	bool re_simulate_with_delay(
			double p_delay_seconds,
			const Vector3 &p_direction,
			double p_speed_kmh,
			const Vector3 &p_spin_axis,
			double p_spin_speed_rpm,
			int64_t p_step_count = 10);

	Ref<BallSimTargetResult> re_simulate_spin_to_target_with_delay(
			double p_delay_seconds,
			const Vector3 &p_target_position,
			double p_desired_speed_kmh,
			const Vector3 &p_spin_axis,
			double p_spin_speed_rpm,
			int64_t p_step_count = 10,
			bool p_use_desired_speed = false);

	Ref<BallSimTargetResult> re_simulate_to_target_with_delay(
			double p_delay_seconds,
			const Vector3 &p_target_position,
			double p_desired_speed_kmh,
			int64_t p_step_count = 10,
			bool p_use_desired_speed = false);

	bool continue_simulation(int64_t p_step_count);

	void play(bool p_reset_playback_time = false);
	void pause();
	void stop(bool p_reset_ball_cframe = true);
	void advance_playback(double p_delta_s);

	void set_playback_time(double p_playback_time);
	double get_playback_time() const { return playback_time; }
	double get_playback_end_time() const;
	void set_ball_state(const String &p_state) { ball_state = p_state; }
	String get_ball_state() const { return ball_state; }
	void set_ball_cframe(const Transform3D &p_cframe) { ball_cframe = p_cframe; }
	Transform3D get_ball_cframe() const { return ball_cframe; }
	bool is_sleeping() const;

	Transform3D get_cframe_at_time(double p_time) const;
	double get_speed_at_time(double p_time) const;
	Vector3 get_linear_velocity_at_time(double p_time) const;
	Vector3 get_angular_velocity_at_time(double p_time) const;
	double get_spin_speed_at_time(double p_time) const;
	Vector3 get_current_playback_position() const;
	int64_t get_current_snapshot_index() const;
	Ref<BallSnapshot> get_prev_snapshot() const;
	Ref<BallSnapshot> get_next_snapshot() const;

	TypedArray<BallSnapshot> get_ball_snapshots() const { return cached_snapshots_; }
	TypedArray<BallBounce> get_all_bounces() const { return cached_bounces_; }
	bool is_valid_bounce_index(int64_t p_index) const;
	Ref<BallBounce> get_ball_bounce_by_index(int64_t p_index) const;
	Ref<BallBounce> find_next_ball_bounce(bool p_bounce_hit_only = true) const;
	double get_remained_time_for_next_bounce() const;

	void set_editor_ball_sim_params(const Ref<BallSimParams> &p_params);
	Ref<BallSimParams> get_editor_ball_sim_params() const;

	// Property accessors
	void set_ball_radius(double p_val) { ball_radius = p_val; }
	double get_ball_radius() const { return ball_radius; }
	void set_target_radius(double p_val) { target_radius = p_val; }
	double get_target_radius() const { return target_radius; }
	void set_slomo_factor(double p_val) { slomo_factor = p_val; }
	double get_slomo_factor() const { return slomo_factor; }
	void set_collision_mask(int64_t p_val) { collision_mask = p_val; }
	int64_t get_collision_mask() const { return collision_mask; }
	void set_use_physics_world(bool p_val);
	bool get_use_physics_world() const { return use_physics_world; }

	void set_after_bounce_angular_multiply(double p_val) { after_bounce_angular_multiply = p_val; }
	double get_after_bounce_angular_multiply() const { return after_bounce_angular_multiply; }
	void set_before_bounce_angular_retention(double p_val) { before_bounce_angular_retention = p_val; }
	double get_before_bounce_angular_retention() const { return before_bounce_angular_retention; }
	void set_max_allowed_impulse(double p_val) { max_allowed_impulse = p_val; }
	double get_max_allowed_impulse() const { return max_allowed_impulse; }
	void set_enable_particle_solver(bool p_val) { enable_particle_solver = p_val; }
	bool get_enable_particle_solver() const { return enable_particle_solver; }
	void set_solve_multi_plane_hit(bool p_val) { solve_multi_plane_hit = p_val; }
	bool get_solve_multi_plane_hit() const { return solve_multi_plane_hit; }
	void set_initial_overlap_threshold(double p_val) { initial_overlap_threshold = p_val; }
	double get_initial_overlap_threshold() const { return initial_overlap_threshold; }
	void set_skip_sub_step_when_start_penetrating(bool p_val) { skip_sub_step_when_start_penetrating = p_val; }
	bool get_skip_sub_step_when_start_penetrating() const { return skip_sub_step_when_start_penetrating; }
	void set_max_penetration_recovery_distance(double p_val) { max_penetration_recovery_distance = p_val; }
	double get_max_penetration_recovery_distance() const { return max_penetration_recovery_distance; }
	void set_hit_penetration_threshold_ratio(double p_val) { hit_penetration_threshold_ratio = p_val; }
	double get_hit_penetration_threshold_ratio() const { return hit_penetration_threshold_ratio; }
	void set_max_allowed_penetration_ratio(double p_val) { max_allowed_penetration_ratio = p_val; }
	double get_max_allowed_penetration_ratio() const { return max_allowed_penetration_ratio; }
	void set_enable_penetration_recovery(bool p_val) { enable_penetration_recovery = p_val; }
	bool get_enable_penetration_recovery() const { return enable_penetration_recovery; }
	void set_penetration_recovery_ratio(double p_val) { penetration_recovery_ratio = p_val; }
	double get_penetration_recovery_ratio() const { return penetration_recovery_ratio; }
	void set_detect_bounce_threshold(double p_val) { detect_bounce_threshold = p_val; }
	double get_detect_bounce_threshold() const { return detect_bounce_threshold; }
	void set_max_sub_steps(int64_t p_val) { max_sub_steps = p_val; }
	int64_t get_max_sub_steps() const { return max_sub_steps; }
	void set_same_surface_normal_degree(double p_val) { same_surface_normal_degree = p_val; }
	double get_same_surface_normal_degree() const { return same_surface_normal_degree; }
	void set_enable_micro_bounce_removal(bool p_val) { enable_micro_bounce_removal = p_val; }
	bool get_enable_micro_bounce_removal() const { return enable_micro_bounce_removal; }
	void set_enable_micro_restitution_removal(bool p_val) { enable_micro_restitution_removal = p_val; }
	bool get_enable_micro_restitution_removal() const { return enable_micro_restitution_removal; }
	void set_micro_restitution_ratio(double p_val) { micro_restitution_ratio = p_val; }
	double get_micro_restitution_ratio() const { return micro_restitution_ratio; }
	void set_use_resting_contact_to_sleep(bool p_val) { use_resting_contact_to_sleep = p_val; }
	bool get_use_resting_contact_to_sleep() const { return use_resting_contact_to_sleep; }
	void set_paused_when_sleeping(bool p_val) { paused_when_sleeping = p_val; }
	bool get_paused_when_sleeping() const { return paused_when_sleeping; }
	void set_resting_to_sleeping_frame_threshold(int64_t p_val) { resting_to_sleeping_frame_threshold = p_val; }
	int64_t get_resting_to_sleeping_frame_threshold() const { return resting_to_sleeping_frame_threshold; }
	void set_resting_movement_epsilon(double p_val) { resting_movement_epsilon = p_val; }
	double get_resting_movement_epsilon() const { return resting_movement_epsilon; }
	void set_resting_spin_speed_threshold(double p_val) { resting_spin_speed_threshold = p_val; }
	double get_resting_spin_speed_threshold() const { return resting_spin_speed_threshold; }
	void set_yaw_spin_friction_coeff(double p_val) { yaw_spin_friction_coeff = p_val; }
	double get_yaw_spin_friction_coeff() const { return yaw_spin_friction_coeff; }
	void set_spin_hook_friction_coeff(double p_val) { spin_hook_friction_coeff = p_val; }
	double get_spin_hook_friction_coeff() const { return spin_hook_friction_coeff; }
	void set_max_allowed_speed(double p_val) { max_allowed_speed = p_val; }
	double get_max_allowed_speed() const { return max_allowed_speed; }
	void set_max_allowed_snapshots(int64_t p_val) { max_allowed_snapshots = p_val; }
	int64_t get_max_allowed_snapshots() const { return max_allowed_snapshots; }
};
