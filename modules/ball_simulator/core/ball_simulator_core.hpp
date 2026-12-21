#pragma once

#include "ball_types.hpp"
#include "particle_solver.hpp"

namespace ball_simulator {

// 1:1 pure C++ port of OVERDARE Sandbox Master-Mono UBallSimulatorComponent.
// Owns simulation configuration, snapshot cache, bounce indices, replay keyframes,
// collision substepping, Magnus force, damping, rolling friction, resting sleep,
// target velocity solving, and playback frame interpolation.
// Contains ZERO game-specific rules or geometry.
class BallSimulatorCore {
public:
	BallSimulatorConfig config{};

	BallSimulatorCore() = default;

	bool simulate_ball_physics(const IBallCollisionWorld *world, const SimulateParams &params);
	bool continue_simulation(const IBallCollisionWorld *world, int32_t step_count, bool use_dynamic_collision = false);
	bool ensure_simulated_to_time(const IBallCollisionWorld *world, float global_time);
	bool re_simulate_at_time(const IBallCollisionWorld *world, const ReSimulateParams &params);
	bool simulate_replay_at_time(const IBallCollisionWorld *world, float playback_time, int32_t step_count = 60);

	int32_t compact_snapshots_before_time(float playback_time);
	void cleanup_simulation();
	void truncate_snapshots(int32_t truncate_local_index = 0);
	void reset_replays(int32_t truncate_local_index = 0);

	void solve_initial_velocity_to_target(
		const Vec3 &start,
		const Vec3 &target,
		const Vec3 &spin_axis,
		float spin_speed_rad_sec,
		float &out_solved_speed_cms,
		Vec3 &out_solved_direction,
		float &out_est_flight_time_sec,
		float desired_speed_cms = 0.0f,
		bool use_desired_speed = false,
		float desired_pitch_angle_deg = 0.0f,
		bool use_desired_pitch_angle = false) const;

	bool solve_best_velocity_to_target(
		Vec3 &out_direction,
		float &out_actual_speed_cms,
		float &out_time_to_target,
		const Vec3 &current_position,
		const Vec3 &target_position,
		float target_radius,
		float ball_radius_cm,
		const Vec3 &spin_axis,
		float spin_speed_rad_sec,
		bool forward_space_spin_axis = true,
		float desired_speed_cms = 0.0f,
		bool use_desired_speed = false,
		float desired_pitch_angle_deg = 0.0f,
		bool use_desired_pitch_angle = false,
		int32_t step_count = 60,
		int32_t max_sample_count = 16) const;

	bool predict_projectile_to_target(
		const Vec3 &target_position,
		float target_radius,
		float ball_mass_kg,
		float ball_radius_cm,
		const Vec3 &initial_position,
		const Quat &initial_rotation,
		const Vec3 &initial_direction,
		float init_speed_cms,
		const Vec3 &initial_spin_axis,
		float init_spin_speed_rad_sec,
		BallSnapshot &out_closest_a,
		BallSnapshot &out_closest_b,
		Vec3 &out_closest_point,
		float &out_closest_dist,
		float &out_time_to_target,
		int32_t &out_snapshot_count,
		int32_t step_count = 60,
		float delta_time = 0.0f) const;

	void apply_spin_to_rotation(const Vec3 &in_spin, const Quat &in_rotation, Quat &out_rotation, float step_dt) const;

	bool get_simulation_frame(float playback_time, SimulationFrame &out_frame) const;
	bool get_ball_properties_at_time(
		float playback_time,
		Vec3 &out_position,
		Quat &out_rotation,
		Vec3 &out_direction,
		float &out_speed,
		Vec3 &out_angular_velocity) const;
	bool get_ball_position_and_rotation_at_time(float playback_time, Vec3 &out_position, Quat &out_rotation) const;
	float get_ball_speed_at_time(float playback_time) const;
	bool get_ball_velocity_at_time(float playback_time, Vec3 &out_linear_velocity, Vec3 &out_angular_velocity) const;
	float get_remaining_playback_time(float playback_time) const;
	float get_playback_end_time() const;
	float get_total_duration() const;

	int32_t get_prev_local_index_at_time(float playback_time) const;
	int32_t get_next_local_index_at_time(float playback_time) const;
	int32_t get_prev_snapshot_index_at_time(float playback_time) const;
	int32_t get_next_snapshot_index_at_time(float playback_time) const;

	bool find_bounce_between_time(
		float prev_playback_time,
		float playback_time,
		BallBounce &out_ball_bounce,
		int32_t &out_bounced_snapshot_index,
		bool bounce_hit_only = true) const;
	bool find_next_bounce_by_time(
		float playback_time,
		BallBounce &out_ball_bounce,
		int32_t &out_bounced_snapshot_index,
		bool bounce_hit_only = true) const;
	bool get_bounce_by_index(
		int32_t bounce_index,
		BallBounce &out_ball_bounce,
		int32_t &out_bounced_snapshot_index) const;
	bool find_prev_keyframe_at_time(float playback_time, BallSnapshot &out_snapshot) const;

	// Read-only state accessors
	int32_t snapshot_count() const { return snapshot_count_; }
	const BallSnapshot *snapshots() const { return snapshots_; }
	const BallSnapshot &snapshot_at(int32_t local_index) const { return snapshots_[local_index]; }
	int32_t bounced_snapshot_count() const { return bounced_index_count_; }
	int32_t bounced_snapshot_local_index(int32_t i) const { return bounced_indices_[i]; }
	float step_interval() const { return step_interval_; }
	float ball_radius_cm() const { return ball_radius_; }
	float ball_mass_kg() const { return ball_mass_; }
	float compacted_time() const { return compacted_time_; }
	int32_t compacted_index() const { return compacted_index_; }

private:
	void simulate_physics_internal(
		const IBallCollisionWorld *world,
		const BallSnapshot &init_snapshot,
		int32_t step_count,
		bool use_dynamic_collision);

	int32_t handle_collision(
		const IBallCollisionWorld *world,
		int32_t step_index,
		Vec3 &in_out_position,
		Quat &in_out_rotation,
		Vec3 &in_out_linear_velocity,
		Vec3 &in_out_angular_velocity,
		BallSnapshot &in_out_snapshot,
		float delta_time,
		int32_t hit_count,
		bool use_dynamic_collision);

	void apply_magnus_force(
		Vec3 &in_out_linear_velocity,
		const Vec3 &in_angular_velocity,
		float in_speed,
		float in_spin_speed,
		float in_delta_time) const;

	bool apply_rolling_friction(
		Vec3 &in_out_linear_velocity,
		Vec3 &in_out_angular_velocity,
		float &in_out_speed,
		BallSnapshot &in_out_snapshot,
		float in_delta_time,
		const Vec3 &in_position) const;

	bool apply_resting_contact(
		Vec3 &in_out_linear_velocity,
		Vec3 &in_out_angular_velocity,
		Quat &in_out_rotation,
		const Vec3 &in_position,
		const BallSnapshot &current_snapshot,
		float in_delta_time,
		const BallSnapshot &prev_snapshot) const;

	bool is_stuck_against_three_planes(
		const Vec3 &last_velocity,
		const Vec3 &plane_normal0,
		const Vec3 &plane_normal1,
		const Vec3 &new_plane_normal) const;

	Vec3 get_gravity_at_height(float height_cm) const;
	Vec3 resolve_spin_axis_ws(const Vec3 &spin_axis_input, const Vec3 &direction, bool forward_space) const;
	static void get_closest_point_on_line_segment(
		const Vec3 &particle_pos,
		const Vec3 &line_start,
		const Vec3 &line_end,
		Vec3 &out_closest_point,
		float &out_closest_dist,
		float &out_alpha);

	float to_local_sim_time(float global_time) const { return bs_max(global_time - compacted_time_, 0.0f); }
	float to_global_sim_time(float local_time) const { return local_time + compacted_time_; }
	int32_t find_replay_keyframe_index(int32_t global_snapshot_index) const;
	void add_replay_keyframe(const BallSnapshot &snapshot);

	float step_interval_ = 1.0f / 60.0f;
	float ball_radius_ = 11.0f;
	float ball_mass_ = 0.046f;
	float inv_ball_mass_ = 1.0f / 0.046f;
	Vec3 scaled_inertia_ = Vec3::zero();
	Vec3 inv_inertia_tensor_ = Vec3::zero();
	float compacted_time_ = 0.0f;
	int32_t compacted_index_ = 0;

	int32_t snapshot_count_ = 0;
	BallSnapshot snapshots_[kMaxAllowedSnapshots]{};

	int32_t bounced_index_count_ = 0;
	int32_t bounced_indices_[kMaxAllowedSnapshots]{};

	int32_t replay_keyframe_count_ = 0;
	BallSnapshot replay_keyframes_[kMaxReplayKeyframes]{};
};

} // namespace ball_simulator
