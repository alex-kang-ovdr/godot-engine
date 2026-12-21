#pragma once

#include "core/io/resource.h"
#include "core/math/quaternion.h"
#include "core/math/transform_3d.h"
#include "core/math/vector3.h"
#include "core/object/ref_counted.h"

class BallSimParams : public Resource {
	GDCLASS(BallSimParams, Resource);

	int64_t simsteps = 120;
	int64_t steps_per_second = 60;
	double mass = 0.046;
	double inertia_scale = 1.0;

	Vector3 initial_position = Vector3(0.0, 0.0, 0.0);
	Quaternion initial_rotation = Quaternion();
	double initial_speed = 60.0;
	Vector3 initial_direction = Vector3(0.0, 0.0, -1.0);
	double initial_spin_speed = 0.0;
	Vector3 initial_spin_axis = Vector3(1.0, 0.0, 0.0);
	bool forward_space_spin_axis = true;

	double base_gravity = 980.0;
	bool enable_gravity_falloff = false;
	double min_falloff_gravity = 200.0;
	double gravity_falloff_start_height = 200.0;
	double gravity_falloff_end_height = 1000.0;

	double damping_linear = 0.012;
	double damping_angular = 0.05;
	double restitution = 0.68;
	double friction = 0.25;
	double rolling_friction = 0.1;
	double spin_magnus_weight = 0.005;
	double min_spin_for_magnus = 95.49297;
	double min_speed_for_magnus = 36.0;
	double max_speed_for_magnus = 108.0;

protected:
	static void _bind_methods();

public:
	void set_simsteps(int64_t p_val) { simsteps = p_val; }
	int64_t get_simsteps() const { return simsteps; }

	void set_steps_per_second(int64_t p_val) { steps_per_second = p_val; }
	int64_t get_steps_per_second() const { return steps_per_second; }

	void set_mass(double p_val) { mass = p_val; }
	double get_mass() const { return mass; }

	void set_inertia_scale(double p_val) { inertia_scale = p_val; }
	double get_inertia_scale() const { return inertia_scale; }

	void set_initial_position(const Vector3 &p_val) { initial_position = p_val; }
	Vector3 get_initial_position() const { return initial_position; }

	void set_initial_rotation(const Quaternion &p_val) { initial_rotation = p_val; }
	Quaternion get_initial_rotation() const { return initial_rotation; }

	void set_initial_speed(double p_val) { initial_speed = p_val; }
	double get_initial_speed() const { return initial_speed; }

	void set_initial_direction(const Vector3 &p_val) { initial_direction = p_val; }
	Vector3 get_initial_direction() const { return initial_direction; }

	void set_initial_spin_speed(double p_val) { initial_spin_speed = p_val; }
	double get_initial_spin_speed() const { return initial_spin_speed; }

	void set_initial_spin_axis(const Vector3 &p_val) { initial_spin_axis = p_val; }
	Vector3 get_initial_spin_axis() const { return initial_spin_axis; }

	void set_forward_space_spin_axis(bool p_val) { forward_space_spin_axis = p_val; }
	bool get_forward_space_spin_axis() const { return forward_space_spin_axis; }

	void set_base_gravity(double p_val) { base_gravity = p_val; }
	double get_base_gravity() const { return base_gravity; }

	void set_enable_gravity_falloff(bool p_val) { enable_gravity_falloff = p_val; }
	bool get_enable_gravity_falloff() const { return enable_gravity_falloff; }

	void set_min_falloff_gravity(double p_val) { min_falloff_gravity = p_val; }
	double get_min_falloff_gravity() const { return min_falloff_gravity; }

	void set_gravity_falloff_start_height(double p_val) { gravity_falloff_start_height = p_val; }
	double get_gravity_falloff_start_height() const { return gravity_falloff_start_height; }

	void set_gravity_falloff_end_height(double p_val) { gravity_falloff_end_height = p_val; }
	double get_gravity_falloff_end_height() const { return gravity_falloff_end_height; }

	void set_damping_linear(double p_val) { damping_linear = p_val; }
	double get_damping_linear() const { return damping_linear; }

	void set_damping_angular(double p_val) { damping_angular = p_val; }
	double get_damping_angular() const { return damping_angular; }

	void set_restitution(double p_val) { restitution = p_val; }
	double get_restitution() const { return restitution; }

	void set_friction(double p_val) { friction = p_val; }
	double get_friction() const { return friction; }

	void set_rolling_friction(double p_val) { rolling_friction = p_val; }
	double get_rolling_friction() const { return rolling_friction; }

	void set_spin_magnus_weight(double p_val) { spin_magnus_weight = p_val; }
	double get_spin_magnus_weight() const { return spin_magnus_weight; }

	void set_min_spin_for_magnus(double p_val) { min_spin_for_magnus = p_val; }
	double get_min_spin_for_magnus() const { return min_spin_for_magnus; }

	void set_min_speed_for_magnus(double p_val) { min_speed_for_magnus = p_val; }
	double get_min_speed_for_magnus() const { return min_speed_for_magnus; }

	void set_max_speed_for_magnus(double p_val) { max_speed_for_magnus = p_val; }
	double get_max_speed_for_magnus() const { return max_speed_for_magnus; }

	Ref<BallSimParams> duplicate_params() const;
};

class BallSnapshot : public RefCounted {
	GDCLASS(BallSnapshot, RefCounted);

	int64_t snapshot_index = 0;
	double playback_time = 0.0;
	Vector3 position = Vector3(0.0, 0.0, 0.0);
	Quaternion rotation = Quaternion();
	Vector3 direction = Vector3(0.0, 0.0, 0.0);
	double speed = 0.0;
	int64_t hit_count = 0;
	int64_t resting_frame_count = 0;
	Vector3 spin_axis = Vector3(0.0, 0.0, 0.0);
	double spin_speed = 0.0;

protected:
	static void _bind_methods();

public:
	void set_snapshot_index(int64_t p_val) { snapshot_index = p_val; }
	int64_t get_snapshot_index() const { return snapshot_index; }

	void set_playback_time(double p_val) { playback_time = p_val; }
	double get_playback_time() const { return playback_time; }

	void set_position(const Vector3 &p_val) { position = p_val; }
	Vector3 get_position() const { return position; }

	void set_rotation(const Quaternion &p_val) { rotation = p_val; }
	Quaternion get_rotation() const { return rotation; }

	void set_direction(const Vector3 &p_val) { direction = p_val; }
	Vector3 get_direction() const { return direction; }

	void set_speed(double p_val) { speed = p_val; }
	double get_speed() const { return speed; }

	void set_hit_count(int64_t p_val) { hit_count = p_val; }
	int64_t get_hit_count() const { return hit_count; }

	void set_resting_frame_count(int64_t p_val) { resting_frame_count = p_val; }
	int64_t get_resting_frame_count() const { return resting_frame_count; }

	void set_spin_axis(const Vector3 &p_val) { spin_axis = p_val; }
	Vector3 get_spin_axis() const { return spin_axis; }

	void set_spin_speed(double p_val) { spin_speed = p_val; }
	double get_spin_speed() const { return spin_speed; }

	Transform3D get_cframe() const { return Transform3D(Basis(rotation), position); }
};

class BallBounce : public RefCounted {
	GDCLASS(BallBounce, RefCounted);

	bool valid = false;
	int64_t snapshot_index = -1;
	double bounced_time = 0.0;
	double time_to_after_hit = 0.0;
	double remaining_delta_time = 0.0;
	Vector3 direction = Vector3(0.0, 0.0, 0.0);
	double speed = 0.0;
	double spin_speed = 0.0;
	Vector3 angular_velocity = Vector3(0.0, 0.0, 0.0);
	Vector3 bounced_direction = Vector3(0.0, 0.0, 0.0);
	double bounced_speed = 0.0;
	double bounced_spin = 0.0;
	Vector3 bounced_angular_velocity = Vector3(0.0, 0.0, 0.0);
	Vector3 bounced_position = Vector3(0.0, 0.0, 0.0);
	Quaternion bounced_rotation = Quaternion();
	Vector3 start_pos = Vector3(0.0, 0.0, 0.0);
	Vector3 impact_point = Vector3(0.0, 0.0, 0.0);
	Vector3 impact_normal = Vector3(0.0, 0.0, 0.0);
	int64_t collider_id = 0;
	bool is_bounced_hit = false;
	bool is_sliding_hit = false;
	double v_rel = 0.0;
	double normal_impulse_magnitude = 0.0;
	double angular_delta_size = 0.0;

protected:
	static void _bind_methods();

public:
	void set_valid(bool p_val) { valid = p_val; }
	bool get_valid() const { return valid; }

	void set_snapshot_index(int64_t p_val) { snapshot_index = p_val; }
	int64_t get_snapshot_index() const { return snapshot_index; }

	void set_bounced_time(double p_val) { bounced_time = p_val; }
	double get_bounced_time() const { return bounced_time; }

	void set_time_to_after_hit(double p_val) { time_to_after_hit = p_val; }
	double get_time_to_after_hit() const { return time_to_after_hit; }

	void set_remaining_delta_time(double p_val) { remaining_delta_time = p_val; }
	double get_remaining_delta_time() const { return remaining_delta_time; }

	void set_direction(const Vector3 &p_val) { direction = p_val; }
	Vector3 get_direction() const { return direction; }

	void set_speed(double p_val) { speed = p_val; }
	double get_speed() const { return speed; }

	void set_spin_speed(double p_val) { spin_speed = p_val; }
	double get_spin_speed() const { return spin_speed; }

	void set_angular_velocity(const Vector3 &p_val) { angular_velocity = p_val; }
	Vector3 get_angular_velocity() const { return angular_velocity; }

	void set_bounced_direction(const Vector3 &p_val) { bounced_direction = p_val; }
	Vector3 get_bounced_direction() const { return bounced_direction; }

	void set_bounced_speed(double p_val) { bounced_speed = p_val; }
	double get_bounced_speed() const { return bounced_speed; }

	void set_bounced_spin(double p_val) { bounced_spin = p_val; }
	double get_bounced_spin() const { return bounced_spin; }

	void set_bounced_angular_velocity(const Vector3 &p_val) { bounced_angular_velocity = p_val; }
	Vector3 get_bounced_angular_velocity() const { return bounced_angular_velocity; }

	void set_bounced_position(const Vector3 &p_val) { bounced_position = p_val; }
	Vector3 get_bounced_position() const { return bounced_position; }

	void set_bounced_rotation(const Quaternion &p_val) { bounced_rotation = p_val; }
	Quaternion get_bounced_rotation() const { return bounced_rotation; }

	void set_start_pos(const Vector3 &p_val) { start_pos = p_val; }
	Vector3 get_start_pos() const { return start_pos; }

	void set_impact_point(const Vector3 &p_val) { impact_point = p_val; }
	Vector3 get_impact_point() const { return impact_point; }

	void set_impact_normal(const Vector3 &p_val) { impact_normal = p_val; }
	Vector3 get_impact_normal() const { return impact_normal; }

	void set_collider_id(int64_t p_val) { collider_id = p_val; }
	int64_t get_collider_id() const { return collider_id; }

	void set_is_bounced_hit(bool p_val) { is_bounced_hit = p_val; }
	bool get_is_bounced_hit() const { return is_bounced_hit; }

	void set_is_sliding_hit(bool p_val) { is_sliding_hit = p_val; }
	bool get_is_sliding_hit() const { return is_sliding_hit; }

	void set_v_rel(double p_val) { v_rel = p_val; }
	double get_v_rel() const { return v_rel; }

	void set_normal_impulse_magnitude(double p_val) { normal_impulse_magnitude = p_val; }
	double get_normal_impulse_magnitude() const { return normal_impulse_magnitude; }

	void set_angular_delta_size(double p_val) { angular_delta_size = p_val; }
	double get_angular_delta_size() const { return angular_delta_size; }

	Transform3D get_cframe() const { return Transform3D(Basis(bounced_rotation), bounced_position); }
};

class BallSimTargetResult : public RefCounted {
	GDCLASS(BallSimTargetResult, RefCounted);

	bool solved = false;
	double actual_speed = 0.0;
	Vector3 direction = Vector3(0.0, 0.0, -1.0);
	double target_reached_time = 0.0;

protected:
	static void _bind_methods();

public:
	void set_solved(bool p_val) { solved = p_val; }
	bool get_solved() const { return solved; }

	void set_actual_speed(double p_val) { actual_speed = p_val; }
	double get_actual_speed() const { return actual_speed; }

	void set_direction(const Vector3 &p_val) { direction = p_val; }
	Vector3 get_direction() const { return direction; }

	void set_target_reached_time(double p_val) { target_reached_time = p_val; }
	double get_target_reached_time() const { return target_reached_time; }
};
