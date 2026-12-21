#include "ball_simulator_core.hpp"

namespace ball_simulator {

void BallSimulatorCore::cleanup_simulation() {
	snapshot_count_ = 0;
	bounced_index_count_ = 0;
	replay_keyframe_count_ = 0;
	compacted_time_ = 0.0f;
	compacted_index_ = 0;
}

void BallSimulatorCore::truncate_snapshots(int32_t truncate_local_index) {
	if (truncate_local_index <= 0) {
		snapshot_count_ = 0;
		bounced_index_count_ = 0;
		return;
	}
	if (truncate_local_index < snapshot_count_) {
		snapshot_count_ = truncate_local_index;
	}
	int32_t kept = 0;
	for (int32_t i = 0; i < bounced_index_count_; ++i) {
		if (bounced_indices_[i] < snapshot_count_) {
			bounced_indices_[kept++] = bounced_indices_[i];
		}
	}
	bounced_index_count_ = kept;
}

void BallSimulatorCore::reset_replays(int32_t truncate_local_index) {
	if (truncate_local_index <= 0) {
		replay_keyframe_count_ = 0;
		return;
	}
	const int32_t cutoff_global = compacted_index_ + truncate_local_index;
	int32_t kept = 0;
	for (int32_t i = 0; i < replay_keyframe_count_; ++i) {
		if (replay_keyframes_[i].snapshot_index < cutoff_global) {
			replay_keyframes_[kept++] = replay_keyframes_[i];
		}
	}
	replay_keyframe_count_ = kept;
}

int32_t BallSimulatorCore::find_replay_keyframe_index(int32_t global_snapshot_index) const {
	for (int32_t i = 0; i < replay_keyframe_count_; ++i) {
		if (replay_keyframes_[i].snapshot_index == global_snapshot_index) {
			return i;
		}
	}
	return -1;
}

void BallSimulatorCore::add_replay_keyframe(const BallSnapshot &snapshot) {
	const int32_t existing = find_replay_keyframe_index(snapshot.snapshot_index);
	if (existing >= 0) {
		replay_keyframes_[existing] = snapshot;
		return;
	}
	if (replay_keyframe_count_ < kMaxReplayKeyframes) {
		replay_keyframes_[replay_keyframe_count_++] = snapshot;
	}
}

Vec3 BallSimulatorCore::get_gravity_at_height(float height_cm) const {
	if (!config.enable_gravity_falloff) {
		return { 0.0f, -config.base_gravity, 0.0f };
	}
	const float reduced_gravity = bs_map_range_clamped(
		config.gravity_falloff_start_height,
		config.gravity_falloff_end_height,
		config.base_gravity,
		config.min_falloff_gravity,
		height_cm);
	return { 0.0f, -reduced_gravity, 0.0f };
}

Vec3 BallSimulatorCore::resolve_spin_axis_ws(const Vec3 &spin_axis_input, const Vec3 &direction, bool forward_space) const {
	const Vec3 norm_axis = spin_axis_input.get_safe_normal();
	if (norm_axis.is_nearly_zero()) {
		return Vec3::zero();
	}
	if (!forward_space) {
		return norm_axis;
	}
	const Vec3 dir = direction.get_safe_normal();
	const float launch_yaw_rad = dir.is_nearly_zero() ? 0.0f : direction_to_yaw_rad(dir);
	const Quat yaw_quat = Quat::from_axis_angle(Vec3::up(), launch_yaw_rad);
	return yaw_quat.rotate_vector(norm_axis).get_safe_normal();
}

void BallSimulatorCore::apply_spin_to_rotation(const Vec3 &in_spin, const Quat &in_rotation, Quat &out_rotation, float step_dt) const {
	const Vec3 axis = in_spin.get_safe_normal();
	const float spin_speed = in_spin.size();
	if (axis.is_zero() || spin_speed <= kSmallNumber || step_dt <= 0.0f) {
		out_rotation = in_rotation;
		return;
	}
	const Quat delta_rot = Quat::from_axis_angle(axis, spin_speed * step_dt);
	out_rotation = (delta_rot * in_rotation).normalized();
}

void BallSimulatorCore::apply_magnus_force(
	Vec3 &in_out_linear_velocity,
	const Vec3 &in_angular_velocity,
	float in_speed,
	float in_spin_speed,
	float in_delta_time) const {
	const float spin_speed_for_magnus = bs_max(in_spin_speed, 0.0f);
	const float speed_for_magnus = bs_max(in_speed, 0.0f);
	const float effective_spin = bs_max(0.0f, spin_speed_for_magnus - config.min_spin_for_magnus);
	const float effective_speed = bs_clamp(
		speed_for_magnus - config.min_speed_for_magnus,
		0.0f,
		bs_max(config.max_speed_for_magnus - config.min_speed_for_magnus, 0.0f));

	if (effective_spin > kKindaSmallNumber && effective_speed > kKindaSmallNumber) {
		const Vec3 eff_angular = in_angular_velocity * (effective_spin / spin_speed_for_magnus);
		const Vec3 eff_linear = in_out_linear_velocity * (effective_speed / speed_for_magnus);
		const Vec3 magnus = Vec3::cross(eff_angular, eff_linear);
		in_out_linear_velocity += magnus * (config.spin_magnus_weight * in_delta_time);
	}
}

bool BallSimulatorCore::is_stuck_against_three_planes(
	const Vec3 &last_velocity,
	const Vec3 &plane_normal0,
	const Vec3 &plane_normal1,
	const Vec3 &new_plane_normal) const {
	const Vec3 axis01 = Vec3::cross(plane_normal0, plane_normal1);
	const Vec3 axis12 = Vec3::cross(plane_normal1, new_plane_normal);
	const Vec3 axis20 = Vec3::cross(new_plane_normal, plane_normal0);
	const float det = Vec3::dot(plane_normal0, axis12);
	if (bs_fabs(det) <= kKindaSmallNumber) {
		return false;
	}
	const bool blocking0 = Vec3::dot(last_velocity, plane_normal0) < 0.0f;
	const bool blocking1 = Vec3::dot(last_velocity, plane_normal1) < 0.0f;
	const bool blocking2 = Vec3::dot(last_velocity, new_plane_normal) < 0.0f;
	(void)axis01;
	(void)axis20;
	return blocking0 && blocking1 && blocking2;
}

bool BallSimulatorCore::apply_rolling_friction(
	Vec3 &in_out_linear_velocity,
	Vec3 &in_out_angular_velocity,
	float &in_out_speed,
	BallSnapshot &in_out_snapshot,
	float in_delta_time,
	const Vec3 &in_position) const {
	Vec3 ground_normal = Vec3::zero();
	if (in_out_snapshot.bounce_count > 0) {
		const BallBounce &last_bounce = in_out_snapshot.bounces[in_out_snapshot.bounce_count - 1];
		if (last_bounce.is_sliding_hit && Vec3::dot(last_bounce.hit.impact_normal, Vec3::up()) > 0.5f) {
			ground_normal = last_bounce.hit.impact_normal;
		}
	}
	if (ground_normal.is_zero()) {
		return false;
	}

	const float g_mag = bs_fabs(get_gravity_at_height(in_position.y).y);

	// 1) Rolling Resistance (F_rr = Crr * m * g)
	if (config.rolling_friction_coeff > kKindaSmallNumber && in_out_speed > kKindaSmallNumber) {
		const float roll_decel = config.rolling_friction_coeff * g_mag * in_delta_time;
		const float new_speed = bs_max(0.0f, in_out_speed - roll_decel);
		const float speed_scale = new_speed / in_out_speed;
		if (ball_radius_ > kKindaSmallNumber) {
			const Vec3 rolling_axis = Vec3::cross(ground_normal, in_out_linear_velocity).get_safe_normal();
			const float rolling_angular_speed = Vec3::dot(in_out_angular_velocity, rolling_axis);
			in_out_angular_velocity += rolling_axis * (rolling_angular_speed * (speed_scale - 1.0f));
		}
		in_out_linear_velocity *= speed_scale;
		in_out_speed = new_speed;
	}

	// 2) Yaw Spin Hook
	const float omega_n = Vec3::dot(in_out_angular_velocity, ground_normal);
	if (config.yaw_spin_friction_coeff > kKindaSmallNumber && bs_fabs(omega_n) > kKindaSmallNumber) {
		const Quat yaw_rot = Quat::from_axis_angle(ground_normal, omega_n * in_delta_time);
		in_out_linear_velocity = yaw_rot.rotate_vector(in_out_linear_velocity);
		if (ball_radius_ > kKindaSmallNumber) {
			const float spin_decel = config.yaw_spin_friction_coeff * g_mag / ball_radius_ * in_delta_time;
			in_out_angular_velocity += ground_normal * (-bs_sign(omega_n) * bs_min(bs_fabs(omega_n), spin_decel));
		}
	}

	// 3) Spin Hook (backspin/topspin ground grip)
	const Vec3 tangent_vel = in_out_linear_velocity - ground_normal * Vec3::dot(in_out_linear_velocity, ground_normal);
	const float tangent_speed = tangent_vel.size();
	if (config.spin_hook_friction_coeff > kKindaSmallNumber && ball_radius_ > kKindaSmallNumber
		&& inv_ball_mass_ > kKindaSmallNumber && tangent_speed > kKindaSmallNumber) {
		const Vec3 move_dir = tangent_vel / tangent_speed;
		const Vec3 rolling_axis = Vec3::cross(ground_normal, move_dir).get_safe_normal();
		const float rolling_angular_speed = Vec3::dot(in_out_angular_velocity, rolling_axis);
		const float slip_speed = tangent_speed - rolling_angular_speed * ball_radius_;

		if (bs_fabs(slip_speed) > kKindaSmallNumber) {
			const float max_delta_speed = config.spin_hook_friction_coeff * g_mag * in_delta_time;
			const float delta_speed = bs_min(bs_fabs(slip_speed), max_delta_speed);
			const Vec3 linear_delta = move_dir * (-bs_sign(slip_speed) * delta_speed);
			in_out_linear_velocity += linear_delta;

			const Vec3 tangent_impulse = linear_delta / inv_ball_mass_;
			const Vec3 torque = Vec3::cross(-ground_normal * ball_radius_, tangent_impulse);
			in_out_angular_velocity += inv_inertia_tensor_ * torque;
			in_out_speed = in_out_linear_velocity.size();
		}
	}

	return true;
}

bool BallSimulatorCore::apply_resting_contact(
	Vec3 &in_out_linear_velocity,
	Vec3 &in_out_angular_velocity,
	Quat &in_out_rotation,
	const Vec3 &in_position,
	const BallSnapshot &current_snapshot,
	float in_delta_time,
	const BallSnapshot &prev_snapshot) const {
	if (!config.use_resting_contact_to_sleep || current_snapshot.bounce_count == 0) {
		return false;
	}

	const BallBounce &last_bounce = current_snapshot.bounces[current_snapshot.bounce_count - 1];
	const BallCollisionHit &current_hit = last_bounce.hit;
	if (current_hit.collider_id == 0) {
		return false;
	}

	const bool same_surface = !prev_snapshot.last_contact_normal.is_nearly_zero()
		&& Vec3::dot(prev_snapshot.last_contact_normal, current_hit.impact_normal) > config.same_surface_normal_threshold;
	const bool epsilon_movement = (in_position - prev_snapshot.position).size_squared()
		<= (config.resting_movement_epsilon * config.resting_movement_epsilon);
	const bool resting_angular = in_out_angular_velocity.size_squared()
		<= (config.resting_angular_velocity_threshold * config.resting_angular_velocity_threshold);
	if (!same_surface || !epsilon_movement || !resting_angular) {
		return false;
	}

	const float friction = current_hit.has_phys_material ? current_hit.phys_friction : config.default_friction;
	in_out_linear_velocity = Vec3::zero();

	const float max_angular_brake = in_delta_time * bs_max(friction, 0.0f) / bs_max(ball_radius_, kKindaSmallNumber);
	if (max_angular_brake > kKindaSmallNumber) {
		in_out_angular_velocity -= in_out_angular_velocity.clamped_to_max_size(max_angular_brake);
	}
	if (resting_angular) {
		in_out_angular_velocity = Vec3::zero();
	} else {
		apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, in_delta_time);
	}
	return true;
}

int32_t BallSimulatorCore::handle_collision(
	const IBallCollisionWorld *world,
	int32_t step_index,
	Vec3 &in_out_position,
	Quat &in_out_rotation,
	Vec3 &in_out_linear_velocity,
	Vec3 &in_out_angular_velocity,
	BallSnapshot &in_out_snapshot,
	float delta_time,
	int32_t hit_count,
	bool use_dynamic_collision) {
	if (!world) {
		in_out_position += in_out_linear_velocity * delta_time;
		apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, delta_time);
		return hit_count;
	}

	float remained_time = delta_time;
	int32_t sub_step_index = 0;
	const int32_t max_sub_steps = bs_max_i32(config.max_sub_steps, 1);
	const float sub_step_interval = delta_time / static_cast<float>(max_sub_steps);

	Vec3 last_contact_normal0 = Vec3::zero();
	Vec3 last_contact_normal1 = Vec3::zero();
	Vec3 last_contact_point0 = Vec3::zero();

	Vec3 step_prev_contact_normal = Vec3::zero();
	uint64_t step_prev_collider_id = 0;
	if (snapshot_count_ > 0) {
		const BallSnapshot &prev_snap = snapshots_[snapshot_count_ - 1];
		step_prev_contact_normal = prev_snap.last_contact_normal;
		step_prev_collider_id = prev_snap.last_hit_collider_id;
	}

	while (remained_time > kKindaSmallNumber && sub_step_index < max_sub_steps) {
		const Vec3 next_position_no_hit = in_out_position + in_out_linear_velocity * remained_time;
		const Vec3 prev_linear_vel = in_out_linear_velocity;
		const Vec3 prev_angular_vel = in_out_angular_velocity;

		BallCollisionHit first_hit{};
		BallCollisionHit second_hit{};
		int32_t num_hit_planes = 0;
		const bool found = world->sweep_sphere(
			in_out_position,
			next_position_no_hit,
			ball_radius_,
			config.collision_mask,
			use_dynamic_collision,
			first_hit,
			second_hit,
			num_hit_planes);

		if (!found || num_hit_planes == 0) {
			in_out_position = next_position_no_hit;
			apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, remained_time);
			remained_time = 0.0f;
			break;
		}

		const Vec3 best_normal = first_hit.impact_normal.get_safe_normal();
		const float best_hit_time_ratio = bs_clamp(first_hit.time_ratio, 0.0f, 1.0f);
		const float contact_distance = first_hit.start_penetrating ? -first_hit.penetration_depth : 0.0f;

		float time_to_before_hit = remained_time * best_hit_time_ratio - kSmallNumber;
		if (time_to_before_hit < 0.0f) {
			time_to_before_hit = 0.0f;
		}
		remained_time -= time_to_before_hit;

		const Vec3 movement_to_hit = in_out_linear_velocity * time_to_before_hit;
		const Vec3 hit_before_pos = in_out_position + movement_to_hit;

		const uint64_t current_collider_id = first_hit.collider_id;
		const bool same_surface_hit = (step_prev_collider_id != 0 && step_prev_collider_id == current_collider_id)
			&& !step_prev_contact_normal.is_nearly_zero()
			&& Vec3::dot(step_prev_contact_normal, best_normal) > config.same_surface_normal_threshold;

		const float hit_penetration_threshold = ball_radius_ * config.hit_penetration_threshold_ratio;
		const float penetration_threshold = same_surface_hit ? hit_penetration_threshold : 0.0f;
		const bool allowed_penetration = contact_distance > -penetration_threshold;

		if (allowed_penetration && same_surface_hit) {
			const float retry_advance_time = bs_min(remained_time, sub_step_interval);
			in_out_position = hit_before_pos + in_out_linear_velocity * retry_advance_time;
			apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, retry_advance_time);

			const bool sliding_exists = in_out_snapshot.bounce_count > 0
				&& in_out_snapshot.bounces[in_out_snapshot.bounce_count - 1].is_sliding_hit;
			if (!sliding_exists) {
				const float contact_speed = in_out_linear_velocity.size();
				BallBounce sliding{};
				sliding.direction = contact_speed > kKindaSmallNumber ? (in_out_linear_velocity / contact_speed) : Vec3::zero();
				sliding.speed = contact_speed;
				sliding.angular_velocity = in_out_angular_velocity;
				sliding.spin_speed = in_out_angular_velocity.size();
				sliding.start_pos = first_hit.trace_start;
				sliding.hit = first_hit;
				sliding.bounced_position = in_out_position;
				sliding.bounced_rotation = in_out_rotation;
				sliding.time_to_after_hit = time_to_before_hit;
				sliding.remaining_delta_time = remained_time;
				sliding.bounced_time = to_global_sim_time(static_cast<float>(step_index) * step_interval_ - remained_time);
				sliding.bounced_speed = contact_speed;
				sliding.bounced_direction = sliding.direction;
				sliding.bounced_spin = sliding.spin_speed;
				sliding.bounced_angular_velocity = in_out_angular_velocity;
				sliding.is_sliding_hit = true;
				sliding.is_bounced_hit = false;
				sliding.snapshot_index = step_index + compacted_index_;
				in_out_snapshot.add_bounce(sliding);
				++hit_count;
			}

			step_prev_contact_normal = best_normal;
			step_prev_collider_id = current_collider_id;
			remained_time -= retry_advance_time;
			++sub_step_index;
			continue;
		}

		float restitution = config.default_restitution;
		float friction = config.default_friction;
		if (first_hit.has_phys_material) {
			friction = (config.default_friction + first_hit.phys_friction) * 0.5f;
			restitution = (config.default_restitution + first_hit.phys_restitution) * 0.5f;
		}

		if (config.solve_multi_plane_hit) {
			if (num_hit_planes == 2) {
				if (ParticleSolver::solve_two_plane_hit(
						ball_radius_,
						config.max_penetration_recovery_distance,
						config.max_allowed_penetration_ratio,
						hit_penetration_threshold,
						first_hit,
						prev_linear_vel,
						friction,
						contact_distance,
						in_out_position,
						in_out_linear_velocity,
						last_contact_normal0,
						last_contact_normal1,
						last_contact_point0)) {
					++sub_step_index;
					continue;
				}
			} else if (num_hit_planes > 2) {
				const bool approaching_new = Vec3::dot(prev_linear_vel, -best_normal) >= 0.0f;
				if (approaching_new && is_stuck_against_three_planes(prev_linear_vel, last_contact_normal0, last_contact_normal1, best_normal)) {
					in_out_linear_velocity = Vec3::zero();
					remained_time = 0.0f;
					break;
				}
			}
		}

		if (first_hit.start_penetrating && config.skip_sub_step_when_start_penetrating) {
			const Vec3 pen_dir = first_hit.normal.is_nearly_zero() ? Vec3::up() : first_hit.normal;
			const float desired_correction = -Vec3::dot(in_out_linear_velocity, pen_dir);
			if (desired_correction > 0.0f) {
				const float retry_advance = bs_min(remained_time, sub_step_interval);
				in_out_position = hit_before_pos + in_out_linear_velocity * retry_advance;
				apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, retry_advance);
				remained_time -= retry_advance;
				++sub_step_index;
				continue;
			}
		}

		const Vec3 center_to_contact = first_hit.impact_point - hit_before_pos;
		const Vec3 angular_vel_before_friction = in_out_angular_velocity;

		const Vec3 contact_point_vel = in_out_linear_velocity + Vec3::cross(in_out_angular_velocity, center_to_contact);
		const float relative_normal_speed = Vec3::dot(contact_point_vel, best_normal);
		const float grav_normal_speed = bs_fabs(Vec3::dot(get_gravity_at_height(hit_before_pos.y), best_normal));
		const float clamped_restitution = bs_clamp(restitution, 0.0f, 1.0f);

		float effective_restitution = clamped_restitution;
		if (config.enable_micro_restitution_removal) {
			const float approach_normal_speed = bs_max(-relative_normal_speed, 0.0f);
			const float restitution_threshold = config.micro_restitution_ratio * grav_normal_speed * time_to_before_hit;
			effective_restitution = (approach_normal_speed > kKindaSmallNumber)
				? (bs_max(approach_normal_speed * clamped_restitution - restitution_threshold, 0.0f) / approach_normal_speed)
				: 0.0f;
		}

		in_out_angular_velocity *= config.before_bounce_angular_retention;

		float normal_impulse_magnitude = 0.0f;
		if (config.enable_particle_solver) {
			ParticleSolver::apply_particle_friction_solver(
				inv_ball_mass_,
				inv_inertia_tensor_,
				config.max_penetration_recovery_distance,
				config.penetration_recovery_ratio,
				config.after_bounce_angular_multiply,
				best_normal,
				contact_distance,
				remained_time,
				friction,
				ball_radius_,
				effective_restitution,
				in_out_linear_velocity,
				in_out_angular_velocity,
				normal_impulse_magnitude);
		} else {
			ParticleSolver::apply_friction_solver(
				inv_ball_mass_,
				inv_inertia_tensor_,
				config.max_allowed_impulse,
				config.after_bounce_angular_multiply,
				first_hit,
				hit_before_pos,
				step_interval_,
				friction,
				effective_restitution,
				in_out_linear_velocity,
				in_out_angular_velocity,
				normal_impulse_magnitude);
		}

		// Belt-and-suspenders post-clamp micro-bounce removal on same ground-like surface.
		if (config.enable_micro_bounce_removal && same_surface_hit) {
			const float post_normal_vel = Vec3::dot(in_out_linear_velocity, best_normal);
			if (bs_fabs(post_normal_vel) < grav_normal_speed) {
				in_out_linear_velocity -= best_normal * post_normal_vel;
			}
		}

		const bool is_bounced_hit = (!same_surface_hit && normal_impulse_magnitude >= config.detect_bounce_threshold);
		const bool is_sliding = !is_bounced_hit;

		apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, time_to_before_hit);
		in_out_position = hit_before_pos;

		const float dist_at_prev = contact_distance - Vec3::dot(movement_to_hit, best_normal);
		const float recovery_dist = bs_max(dist_at_prev, contact_distance);
		if (config.enable_penetration_recovery && recovery_dist < -hit_penetration_threshold) {
			const float max_allowed_recovery = bs_min(
				config.max_penetration_recovery_distance,
				ball_radius_ * config.max_allowed_penetration_ratio);
			const float recovery_move = bs_min(-recovery_dist, max_allowed_recovery);
			if (recovery_move > kKindaSmallNumber) {
				in_out_position += best_normal * recovery_move;
			}
		}

		const float bounced_speed = in_out_linear_velocity.size();
		const Vec3 bounced_direction = bounced_speed > kKindaSmallNumber ? (in_out_linear_velocity / bounced_speed) : Vec3::zero();

		BallBounce hit_cache{};
		hit_cache.direction = prev_linear_vel.get_safe_normal();
		hit_cache.speed = prev_linear_vel.size();
		hit_cache.angular_velocity = prev_angular_vel;
		hit_cache.spin_speed = prev_angular_vel.size();
		hit_cache.start_pos = first_hit.trace_start;
		hit_cache.hit = first_hit;
		hit_cache.bounced_position = in_out_position;
		hit_cache.bounced_rotation = in_out_rotation;
		hit_cache.time_to_after_hit = time_to_before_hit;
		hit_cache.remaining_delta_time = remained_time;
		hit_cache.bounced_time = to_global_sim_time(static_cast<float>(step_index) * step_interval_ - remained_time);
		hit_cache.bounced_speed = bounced_speed;
		hit_cache.bounced_direction = bounced_direction;
		hit_cache.bounced_spin = in_out_angular_velocity.size();
		hit_cache.bounced_angular_velocity = in_out_angular_velocity;
		hit_cache.v_rel = relative_normal_speed;
		hit_cache.normal_impulse_magnitude = normal_impulse_magnitude;
		hit_cache.angular_delta = in_out_angular_velocity - angular_vel_before_friction;
		hit_cache.angular_delta_size = hit_cache.angular_delta.size();
		hit_cache.is_bounced_hit = is_bounced_hit;
		hit_cache.is_sliding_hit = is_sliding;
		hit_cache.snapshot_index = step_index + compacted_index_;
		in_out_snapshot.add_bounce(hit_cache);
		++hit_count;

		if (config.solve_multi_plane_hit) {
			last_contact_normal0 = best_normal;
			last_contact_point0 = first_hit.impact_point;
			last_contact_normal1 = Vec3::zero();
		}

		step_prev_contact_normal = best_normal;
		step_prev_collider_id = current_collider_id;
		++sub_step_index;
	}

	if (remained_time > kKindaSmallNumber) {
		in_out_position += in_out_linear_velocity * remained_time;
		apply_spin_to_rotation(in_out_angular_velocity, in_out_rotation, in_out_rotation, remained_time);
	}

	return hit_count;
}

void BallSimulatorCore::simulate_physics_internal(
	const IBallCollisionWorld *world,
	const BallSnapshot &init_snapshot,
	int32_t step_count,
	bool use_dynamic_collision) {
	Vec3 new_position = init_snapshot.position;
	Vec3 new_direction = init_snapshot.direction;
	Vec3 linear_velocity = init_snapshot.direction * init_snapshot.speed;
	float new_speed = init_snapshot.speed;
	Quat new_rotation = init_snapshot.rotation;
	Vec3 angular_velocity = init_snapshot.spin_axis * init_snapshot.spin_speed;
	float new_spin_speed = init_snapshot.spin_speed;

	const int32_t max_allowed = bs_min_i32(config.max_allowed_snapshots, kMaxAllowedSnapshots);

	for (int32_t i = 0; i < step_count; ++i) {
		if (snapshot_count_ >= max_allowed) {
			break;
		}
		const int32_t new_index = snapshot_count_;
		const int32_t global_index = compacted_index_ + new_index;

		const int32_t found_key = find_replay_keyframe_index(global_index);
		if (found_key >= 0) {
			const BallSnapshot &keyframe = replay_keyframes_[found_key];
			new_position = keyframe.position;
			new_rotation = keyframe.rotation;
			new_direction = keyframe.direction;
			new_speed = keyframe.speed;
			linear_velocity = keyframe.direction * keyframe.speed;
			angular_velocity = keyframe.spin_axis * keyframe.spin_speed;
			new_spin_speed = keyframe.spin_speed;
			snapshots_[snapshot_count_++] = keyframe;
			if (keyframe.hit_count > 0 && keyframe.bounce_count > 0 && bounced_index_count_ < kMaxAllowedSnapshots) {
				bounced_indices_[bounced_index_count_++] = new_index;
			}
			continue;
		}

		BallSnapshot next_snapshot{};
		const BallSnapshot &prev_snapshot = snapshots_[snapshot_count_ - 1];
		bool was_rolling_ground_contact = false;
		if (snapshot_count_ >= 2) {
			const BallSnapshot &prev_prev = snapshots_[snapshot_count_ - 2];
			was_rolling_ground_contact = prev_snapshot.last_ball_bounce.is_sliding_hit
				&& prev_prev.last_ball_bounce.is_sliding_hit;
		}

		// Exact Master-Mono order: damping -> gravity -> Magnus -> HandleCollision -> RollingFriction -> RestingContact.
		linear_velocity *= bs_clamp(1.0f - config.linear_damping * step_interval_, 0.0f, 1.0f);
		angular_velocity *= bs_clamp(1.0f - config.angular_damping * step_interval_, 0.0f, 1.0f);
		linear_velocity += get_gravity_at_height(new_position.y) * step_interval_;
		if (!was_rolling_ground_contact) {
			apply_magnus_force(linear_velocity, angular_velocity, new_speed, new_spin_speed, step_interval_);
		}

		int32_t hit_count = handle_collision(
			world,
			new_index,
			new_position,
			new_rotation,
			linear_velocity,
			angular_velocity,
			next_snapshot,
			step_interval_,
			0,
			use_dynamic_collision);

		if (was_rolling_ground_contact) {
			apply_rolling_friction(linear_velocity, angular_velocity, new_speed, next_snapshot, step_interval_, new_position);
		}

		const bool is_resting = apply_resting_contact(
			linear_velocity,
			angular_velocity,
			new_rotation,
			new_position,
			next_snapshot,
			step_interval_,
			prev_snapshot);

		new_speed = linear_velocity.size();
		if (new_speed > config.max_allowed_speed) {
			linear_velocity *= (config.max_allowed_speed / new_speed);
			new_speed = config.max_allowed_speed;
		}
		new_direction = new_speed > kKindaSmallNumber ? (linear_velocity / new_speed) : Vec3::zero();
		new_spin_speed = angular_velocity.size();
		const Vec3 new_spin_axis = new_spin_speed > kKindaSmallNumber ? (angular_velocity / new_spin_speed) : Vec3::zero();

		next_snapshot.snapshot_index = global_index;
		next_snapshot.playback_time = to_global_sim_time(static_cast<float>(new_index) * step_interval_);
		next_snapshot.position = new_position;
		next_snapshot.rotation = new_rotation;
		next_snapshot.direction = new_direction;
		next_snapshot.speed = new_speed;
		next_snapshot.spin_axis = new_spin_axis;
		next_snapshot.spin_speed = new_spin_speed;
		next_snapshot.resting_frame_count = is_resting ? bs_min_i32(prev_snapshot.resting_frame_count + 1, 255) : 0;
		next_snapshot.hit_count = hit_count;
		if (next_snapshot.bounce_count > 0) {
			next_snapshot.last_ball_bounce = next_snapshot.bounces[next_snapshot.bounce_count - 1];
			next_snapshot.last_contact_normal = next_snapshot.last_ball_bounce.hit.impact_normal;
			next_snapshot.last_hit_collider_id = next_snapshot.last_ball_bounce.hit.collider_id;
		}

		snapshots_[snapshot_count_++] = next_snapshot;

		if (hit_count > 0 && next_snapshot.bounce_count > 0) {
			if (bounced_index_count_ < kMaxAllowedSnapshots) {
				bounced_indices_[bounced_index_count_++] = new_index;
			}
			if (!next_snapshot.last_ball_bounce.is_sliding_hit) {
				add_replay_keyframe(next_snapshot);
			}
		}
	}
}

bool BallSimulatorCore::simulate_ball_physics(const IBallCollisionWorld *world, const SimulateParams &params) {
	if (params.simulation_steps <= 0 || params.simulation_steps > kMaxSimulationSteps) {
		return false;
	}
	if (!bs_is_finite(params.step_interval) || params.step_interval <= 0.0f
		|| params.initial_position.contains_nan() || params.initial_position.abs_max() > kHalfWorldMax
		|| params.initial_direction.contains_nan()
		|| params.initial_spin_axis.contains_nan()
		|| params.initial_rotation.contains_nan() || !params.initial_rotation.is_normalized()
		|| !bs_is_finite(params.ball_radius) || params.ball_radius <= 0.0f
		|| !bs_is_finite(params.ball_mass) || params.ball_mass <= 0.0f
		|| !bs_is_finite(params.init_speed_cms)
		|| !bs_is_finite(params.init_spin_speed_rad_sec)) {
		return false;
	}

	cleanup_simulation();
	config.collision_mask = params.collision_mask;

	ball_mass_ = params.ball_mass > 0.01f ? params.ball_mass : 0.01f;
	inv_ball_mass_ = 1.0f / ball_mass_;
	ball_radius_ = params.ball_radius;
	const float base_inertia = 0.4f * ball_mass_ * ball_radius_ * ball_radius_;
	scaled_inertia_ = Vec3(base_inertia) * config.inertia_tensor_scale;
	inv_inertia_tensor_ = {
		scaled_inertia_.x > kKindaSmallNumber ? (1.0f / scaled_inertia_.x) : 0.0f,
		scaled_inertia_.y > kKindaSmallNumber ? (1.0f / scaled_inertia_.y) : 0.0f,
		scaled_inertia_.z > kKindaSmallNumber ? (1.0f / scaled_inertia_.z) : 0.0f,
	};

	const Vec3 launch_dir = params.initial_direction.get_safe_normal();
	const Vec3 linear_vel = launch_dir * params.init_speed_cms;
	const float speed = linear_vel.size();
	const Vec3 direction = linear_vel.get_safe_normal();
	const Vec3 spin_axis_ws = resolve_spin_axis_ws(params.initial_spin_axis, direction, params.forward_space_spin_axis);

	step_interval_ = params.step_interval;

	BallSnapshot init_snapshot{};
	init_snapshot.position = params.initial_position;
	init_snapshot.rotation = params.initial_rotation;
	init_snapshot.direction = direction;
	init_snapshot.speed = speed;
	init_snapshot.spin_axis = spin_axis_ws;
	init_snapshot.spin_speed = params.init_spin_speed_rad_sec;
	init_snapshot.snapshot_index = compacted_index_;
	init_snapshot.playback_time = 0.0f;

	snapshots_[snapshot_count_++] = init_snapshot;
	add_replay_keyframe(init_snapshot);
	simulate_physics_internal(world, init_snapshot, params.simulation_steps - 1, false);
	return true;
}

bool BallSimulatorCore::continue_simulation(const IBallCollisionWorld *world, int32_t step_count, bool use_dynamic_collision) {
	if (snapshot_count_ <= 0 || step_count <= 0 || step_count > kMaxSimulationSteps) {
		return false;
	}
	const int32_t max_allowed = bs_min_i32(config.max_allowed_snapshots, kMaxAllowedSnapshots);
	if (snapshot_count_ + step_count > max_allowed) {
		return false;
	}
	const BallSnapshot last_snapshot = snapshots_[snapshot_count_ - 1];
	simulate_physics_internal(world, last_snapshot, step_count, use_dynamic_collision);
	return true;
}

bool BallSimulatorCore::ensure_simulated_to_time(const IBallCollisionWorld *world, float global_time) {
	if (snapshot_count_ <= 0 || step_interval_ <= 0.0f) {
		return false;
	}
	const float end_time = get_playback_end_time();
	if (global_time <= end_time) {
		return true;
	}
	const int32_t needed_steps = bs_floor_to_int((global_time - end_time) / step_interval_) + 2;
	return continue_simulation(world, bs_min_i32(needed_steps, kMaxSimulationSteps), false);
}

bool BallSimulatorCore::re_simulate_at_time(const IBallCollisionWorld *world, const ReSimulateParams &params) {
	if (params.step_count <= 0 || params.step_count > kMaxSimulationSteps
		|| !bs_is_finite(params.playback_time) || params.playback_time < 0.0f
		|| params.direction.contains_nan() || !bs_is_finite(params.speed)
		|| params.spin_axis.contains_nan() || !bs_is_finite(params.spin_speed)) {
		return false;
	}
	if (!ensure_simulated_to_time(world, params.playback_time)) {
		return false;
	}

	Vec3 pos_at_time, dir_at_time, ang_at_time;
	Quat rot_at_time;
	float speed_at_time = 0.0f;
	if (!get_ball_properties_at_time(params.playback_time, pos_at_time, rot_at_time, dir_at_time, speed_at_time, ang_at_time)) {
		return false;
	}

	const int32_t prev_local = get_prev_local_index_at_time(params.playback_time);
	const int32_t next_local = prev_local + 1;
	if (prev_local < 0 || next_local >= snapshot_count_) {
		return false;
	}
	const int32_t max_allowed = bs_min_i32(config.max_allowed_snapshots, kMaxAllowedSnapshots);
	if (next_local + params.step_count > max_allowed) {
		return false;
	}

	BallSnapshot prev_snapshot = snapshots_[prev_local];
	BallSnapshot next_snapshot = snapshots_[next_local];
	prev_snapshot.resting_frame_count = 0;

	truncate_snapshots(next_local);
	reset_replays(next_local);

	const float prev_local_time = static_cast<float>(prev_local) * step_interval_;
	const float dt_to_hit = to_local_sim_time(params.playback_time) - prev_local_time;
	const float remaining_dt = step_interval_ - dt_to_hit;

	for (int32_t i = 0; i < next_snapshot.bounce_count; ++i) {
		if (next_snapshot.bounces[i].time_to_after_hit >= dt_to_hit - kSmallNumber) {
			next_snapshot.bounce_count = i;
			break;
		}
	}

	Vec3 position = pos_at_time;
	Quat rotation = rot_at_time;
	const Vec3 in_dir = params.direction.get_safe_normal();
	Vec3 linear_velocity = in_dir * params.speed;
	const Vec3 spin_axis_ws = resolve_spin_axis_ws(params.spin_axis, in_dir, params.forward_space_spin_axis);
	Vec3 angular_velocity = spin_axis_ws * params.spin_speed;

	BallBounce resim_bounce{};
	resim_bounce.snapshot_index = next_local + compacted_index_;
	resim_bounce.direction = dir_at_time;
	resim_bounce.speed = speed_at_time;
	resim_bounce.spin_speed = ang_at_time.size();
	resim_bounce.angular_velocity = ang_at_time;
	resim_bounce.time_to_after_hit = dt_to_hit;
	resim_bounce.remaining_delta_time = remaining_dt;
	resim_bounce.bounced_time = to_global_sim_time(static_cast<float>(next_local) * step_interval_ - remaining_dt);
	resim_bounce.bounced_direction = in_dir;
	resim_bounce.bounced_speed = params.speed;
	resim_bounce.bounced_spin = params.spin_speed;
	resim_bounce.bounced_angular_velocity = angular_velocity;
	resim_bounce.start_pos = pos_at_time;
	resim_bounce.bounced_position = pos_at_time;
	resim_bounce.bounced_rotation = rot_at_time;
	next_snapshot.add_bounce(resim_bounce);

	linear_velocity *= bs_clamp(1.0f - config.linear_damping * remaining_dt, 0.0f, 1.0f);
	angular_velocity *= bs_clamp(1.0f - config.angular_damping * remaining_dt, 0.0f, 1.0f);
	linear_velocity += get_gravity_at_height(position.y) * remaining_dt;

	int32_t hit_count = handle_collision(
		world,
		next_local,
		position,
		rotation,
		linear_velocity,
		angular_velocity,
		next_snapshot,
		remaining_dt,
		next_snapshot.bounce_count,
		params.use_dynamic_collision);
	const bool is_resting = apply_resting_contact(
		linear_velocity,
		angular_velocity,
		rotation,
		position,
		next_snapshot,
		remaining_dt,
		prev_snapshot);

	if (next_snapshot.bounce_count > 0) {
		next_snapshot.last_ball_bounce = next_snapshot.bounces[next_snapshot.bounce_count - 1];
		next_snapshot.last_contact_normal = next_snapshot.last_ball_bounce.hit.impact_normal;
		next_snapshot.last_hit_collider_id = next_snapshot.last_ball_bounce.hit.collider_id;
	}

	const float next_speed = linear_velocity.size();
	const Vec3 next_dir = next_speed > kKindaSmallNumber ? (linear_velocity / next_speed) : Vec3::zero();
	const float next_spin = angular_velocity.size();
	const Vec3 next_spin_axis = next_spin > kKindaSmallNumber ? (angular_velocity / next_spin) : Vec3::zero();

	next_snapshot.playback_time = to_global_sim_time(static_cast<float>(next_local) * step_interval_);
	next_snapshot.position = position;
	next_snapshot.rotation = rotation;
	next_snapshot.direction = next_dir;
	next_snapshot.speed = next_speed;
	next_snapshot.resting_frame_count = is_resting ? bs_min_i32(prev_snapshot.resting_frame_count + 1, 255) : 0;
	next_snapshot.spin_axis = next_spin_axis;
	next_snapshot.spin_speed = next_spin;
	next_snapshot.hit_count = hit_count;
	next_snapshot.snapshot_index = next_local + compacted_index_;

	snapshots_[snapshot_count_++] = next_snapshot;
	if (bounced_index_count_ < kMaxAllowedSnapshots) {
		bounced_indices_[bounced_index_count_++] = next_local;
	}
	add_replay_keyframe(next_snapshot);
	simulate_physics_internal(world, next_snapshot, params.step_count - 1, params.use_dynamic_collision);
	return true;
}

bool BallSimulatorCore::simulate_replay_at_time(const IBallCollisionWorld *world, float playback_time, int32_t step_count) {
	if (step_count <= 0 || replay_keyframe_count_ <= 0) {
		return false;
	}
	BallSnapshot keyframe{};
	if (!find_prev_keyframe_at_time(playback_time, keyframe)) {
		return false;
	}
	snapshot_count_ = 0;
	bounced_index_count_ = 0;
	compacted_index_ = keyframe.snapshot_index;
	compacted_time_ = keyframe.playback_time;
	snapshots_[snapshot_count_++] = keyframe;
	if (keyframe.hit_count > 0 && keyframe.bounce_count > 0) {
		bounced_indices_[bounced_index_count_++] = 0;
	}
	simulate_physics_internal(world, keyframe, step_count - 1, false);
	return true;
}

int32_t BallSimulatorCore::compact_snapshots_before_time(float playback_time) {
	const int32_t prev_local = get_prev_local_index_at_time(playback_time);
	if (prev_local <= 0 || prev_local >= snapshot_count_) {
		return 0;
	}
	const int32_t new_count = snapshot_count_ - prev_local;
	for (int32_t i = 0; i < new_count; ++i) {
		snapshots_[i] = snapshots_[i + prev_local];
	}
	snapshot_count_ = new_count;
	compacted_index_ += prev_local;
	compacted_time_ += static_cast<float>(prev_local) * step_interval_;

	int32_t kept = 0;
	for (int32_t i = 0; i < bounced_index_count_; ++i) {
		if (bounced_indices_[i] >= prev_local) {
			bounced_indices_[kept++] = bounced_indices_[i] - prev_local;
		}
	}
	bounced_index_count_ = kept;
	return prev_local;
}

void BallSimulatorCore::get_closest_point_on_line_segment(
	const Vec3 &particle_pos,
	const Vec3 &line_start,
	const Vec3 &line_end,
	Vec3 &out_closest_point,
	float &out_closest_dist,
	float &out_alpha) {
	const Vec3 segment = line_end - line_start;
	const float seg_len_sq = segment.size_squared();
	if (seg_len_sq <= kKindaSmallNumber) {
		out_closest_point = line_start;
		out_closest_dist = (particle_pos - line_start).size();
		out_alpha = 0.0f;
		return;
	}
	const Vec3 to_particle = particle_pos - line_start;
	out_alpha = bs_clamp(Vec3::dot(to_particle, segment) / seg_len_sq, 0.0f, 1.0f);
	out_closest_point = line_start + segment * out_alpha;
	out_closest_dist = (particle_pos - out_closest_point).size();
}

void BallSimulatorCore::solve_initial_velocity_to_target(
	const Vec3 &start,
	const Vec3 &target,
	const Vec3 &spin_axis,
	float spin_speed_rad_sec,
	float &out_solved_speed_cms,
	Vec3 &out_solved_direction,
	float &out_est_flight_time_sec,
	float desired_speed_cms,
	bool use_desired_speed,
	float desired_pitch_angle_deg,
	bool use_desired_pitch_angle) const {
	out_solved_speed_cms = 0.0f;
	out_solved_direction = Vec3::forward();
	out_est_flight_time_sec = 0.0f;

	const Vec3 delta = target - start;
	const Vec3 horiz_delta(delta.x, 0.0f, delta.z);
	const float R = horiz_delta.size();
	const float h = delta.y;
	const float g = bs_fabs(config.base_gravity);
	const float target_yaw_rad = horiz_delta.is_nearly_zero()
		? (delta.is_nearly_zero() ? 0.0f : direction_to_yaw_rad(delta.get_safe_normal()))
		: direction_to_yaw_rad(horiz_delta.get_safe_normal());

	float min_speed_cms = 0.0f;
	if (g <= kKindaSmallNumber) {
		min_speed_cms = 0.0f;
	} else if (use_desired_pitch_angle) {
		const Vec3 launch_dir = yaw_pitch_to_direction(0.0f, desired_pitch_angle_deg * kDegToRad);
		const float horiz_frac = bs_sqrt(launch_dir.x * launch_dir.x + launch_dir.z * launch_dir.z);
		const float vert_comp = launch_dir.y;
		if (R <= kKindaSmallNumber || horiz_frac <= kKindaSmallNumber) {
			min_speed_cms = (h > 0.0f && vert_comp > kKindaSmallNumber)
				? (bs_sqrt(2.0f * g * h) / vert_comp)
				: 0.0f;
		} else {
			const float reach_denom = 2.0f * horiz_frac * (R * vert_comp - h * horiz_frac);
			if (reach_denom > kKindaSmallNumber) {
				min_speed_cms = bs_sqrt(g * R * R / reach_denom);
			} else {
				min_speed_cms = bs_sqrt(bs_max(0.0f, g * (h + bs_sqrt(h * h + R * R))));
			}
		}
	} else if (R <= kKindaSmallNumber) {
		min_speed_cms = h > 0.0f ? bs_sqrt(2.0f * g * h) : 0.0f;
	} else {
		min_speed_cms = bs_sqrt(bs_max(0.0f, g * (h + bs_sqrt(h * h + R * R))));
	}

	constexpr float kMinSpeedSafetyFactor = 1.2f;
	const float min_required = min_speed_cms * kMinSpeedSafetyFactor;
	float solve_speed_cms = desired_speed_cms;
	if (!use_desired_speed) {
		solve_speed_cms = bs_max(desired_speed_cms, min_required);
	}

	const float s_diag = bs_sqrt(h * h + R * R);
	const float hps = h + s_diag;
	const float dist = delta.size();
	out_est_flight_time_sec = (g > kKindaSmallNumber && hps > kKindaSmallNumber)
		? bs_sqrt((R * R + hps * hps) / (g * hps))
		: (solve_speed_cms > kKindaSmallNumber ? (dist / solve_speed_cms) : 0.0f);

	if (dist <= kKindaSmallNumber || solve_speed_cms <= kKindaSmallNumber) {
		if (use_desired_pitch_angle) {
			out_solved_direction = yaw_pitch_to_direction(target_yaw_rad, desired_pitch_angle_deg * kDegToRad);
		} else {
			out_solved_direction = dist > kKindaSmallNumber ? (delta / dist) : Vec3::forward();
		}
		out_solved_speed_cms = solve_speed_cms;
		return;
	}

	const Vec3 straight_dir = delta / dist;
	const float approx_time = out_est_flight_time_sec;
	const Vec3 gravity_comp = Vec3::up() * (0.5f * g * approx_time * approx_time);

	Vec3 magnus_comp = Vec3::zero();
	{
		const float eff_spin = bs_max(0.0f, bs_fabs(spin_speed_rad_sec) - config.min_spin_for_magnus);
		const float eff_speed = bs_clamp(
			solve_speed_cms - config.min_speed_for_magnus,
			0.0f,
			bs_max(config.max_speed_for_magnus - config.min_speed_for_magnus, 0.0f));
		if (eff_spin > kKindaSmallNumber && eff_speed > kKindaSmallNumber) {
			const float half_time = approx_time * 0.5f;
			const float speed_retention = bs_exp(-config.linear_damping * half_time);
			const float spin_retention = bs_exp(-config.angular_damping * half_time);
			const Vec3 magnus_dir = Vec3::cross(spin_axis, straight_dir);
			const float a_mag = config.spin_magnus_weight * (eff_spin * spin_retention) * (eff_speed * speed_retention);
			const float mag_offset = 0.5f * a_mag * approx_time * approx_time;
			if (mag_offset > kKindaSmallNumber) {
				magnus_comp = -magnus_dir * mag_offset;
			}
		}
	}

	if (use_desired_pitch_angle) {
		out_solved_direction = yaw_pitch_to_direction(target_yaw_rad, desired_pitch_angle_deg * kDegToRad);
	} else {
		out_solved_direction = (target + gravity_comp + magnus_comp - start).get_safe_normal();
	}
	out_solved_speed_cms = solve_speed_cms;
}

bool BallSimulatorCore::predict_projectile_to_target(
	const Vec3 &target_position,
	float target_radius,
	float /*ball_mass_kg*/,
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
	int32_t step_count,
	float delta_time) const {
	out_snapshot_count = 0;
	if (step_count <= 0 || step_interval_ <= 0.0f) {
		return false;
	}
	const float effective_dt = delta_time > 0.0f ? delta_time : step_interval_;
	if (init_speed_cms <= config.min_speed) {
		return false;
	}

	const Vec3 to_target = target_position - initial_position;
	const float target_dist = to_target.size();
	const Vec3 dir_norm = initial_direction.get_safe_normal();
	const Vec3 to_target_norm = to_target.get_safe_normal();
	if (Vec3::dot(dir_norm, to_target_norm) <= 0.0f) {
		return false;
	}

	const float total_predict_time = static_cast<float>(step_count) * effective_dt;
	const float max_path_len = init_speed_cms * total_predict_time
		+ 0.5f * config.base_gravity * total_predict_time * total_predict_time;
	const float combined_radius = target_radius + ball_radius_cm;
	const float combined_radius_sq = combined_radius > 0.0f ? (combined_radius * combined_radius) : 0.0f;
	if (target_dist - combined_radius > max_path_len) {
		return false;
	}

	Vec3 position = initial_position;
	const Vec3 spin_axis = initial_spin_axis.get_safe_normal();
	Vec3 linear_velocity = dir_norm * init_speed_cms;
	Vec3 angular_velocity = spin_axis * init_spin_speed_rad_sec;
	Quat rotation = initial_rotation;

	BallSnapshot init_snap{};
	init_snap.playback_time = 0.0f;
	init_snap.position = initial_position;
	init_snap.rotation = initial_rotation;
	init_snap.direction = dir_norm;
	init_snap.speed = init_speed_cms;
	init_snap.spin_axis = spin_axis;
	init_snap.spin_speed = init_spin_speed_rad_sec;
	init_snap.snapshot_index = compacted_index_;
	out_snapshot_count = 1;

	out_closest_a = init_snap;
	out_closest_b = init_snap;
	float closest_dist_sq = (initial_position - target_position).size_squared();
	if (combined_radius_sq > 0.0f && closest_dist_sq <= combined_radius_sq) {
		out_closest_point = initial_position;
		out_closest_dist = bs_sqrt(closest_dist_sq);
		out_time_to_target = 0.0f;
		return true;
	}

	bool found_hit = false;
	int32_t hit_step_index = -1;
	out_closest_point = initial_position;
	out_closest_dist = 1.0e30f;
	out_time_to_target = -1.0f;
	float speed = init_speed_cms;

	for (int32_t step = 1; step < step_count; ++step) {
		const Vec3 prev_pos = position;
		const Quat prev_rot = rotation;

		linear_velocity += get_gravity_at_height(position.y) * effective_dt;
		linear_velocity *= bs_clamp(1.0f - config.linear_damping * effective_dt, 0.0f, 1.0f);
		angular_velocity *= bs_clamp(1.0f - config.angular_damping * effective_dt, 0.0f, 1.0f);

		const float spin_speed = angular_velocity.size();
		apply_magnus_force(linear_velocity, angular_velocity, speed, spin_speed, effective_dt);

		speed = linear_velocity.size();
		const Vec3 dir = speed > kKindaSmallNumber ? (linear_velocity / speed) : Vec3::zero();
		const Vec3 spin_axis_new = spin_speed > kKindaSmallNumber ? (angular_velocity / spin_speed) : Vec3::zero();

		position = prev_pos + linear_velocity * effective_dt;
		apply_spin_to_rotation(angular_velocity, prev_rot, rotation, effective_dt);

		const float dist_sq = (position - target_position).size_squared();
		const float current_time = to_global_sim_time(static_cast<float>(step) * effective_dt);

		BallSnapshot snap{};
		snap.playback_time = current_time;
		snap.position = position;
		snap.direction = dir;
		snap.rotation = rotation;
		snap.speed = speed;
		snap.spin_axis = spin_axis_new;
		snap.spin_speed = spin_speed;
		snap.snapshot_index = out_snapshot_count + compacted_index_;
		++out_snapshot_count;

		if (dist_sq < closest_dist_sq) {
			closest_dist_sq = dist_sq;
			out_closest_a = out_closest_b;
			out_closest_b = snap;
		}
		if (combined_radius_sq > 0.0f && dist_sq <= combined_radius_sq) {
			if (!found_hit) {
				found_hit = true;
				hit_step_index = step;
			}
		}
		if (found_hit && step >= hit_step_index + 1) {
			break;
		}
	}

	float alpha = 0.0f;
	get_closest_point_on_line_segment(
		target_position,
		out_closest_a.position,
		out_closest_b.position,
		out_closest_point,
		out_closest_dist,
		alpha);

	if (!found_hit && combined_radius > 0.0f && out_closest_dist <= combined_radius) {
		found_hit = true;
	}
	out_time_to_target = bs_lerp(out_closest_a.playback_time, out_closest_b.playback_time, alpha);
	return found_hit;
}

bool BallSimulatorCore::solve_best_velocity_to_target(
	Vec3 &out_direction,
	float &out_actual_speed_cms,
	float &out_time_to_target,
	const Vec3 &current_position,
	const Vec3 &target_position,
	float target_radius,
	float ball_radius_cm,
	const Vec3 &spin_axis,
	float spin_speed_rad_sec,
	bool forward_space_spin_axis,
	float desired_speed_cms,
	bool use_desired_speed,
	float desired_pitch_angle_deg,
	bool use_desired_pitch_angle,
	int32_t step_count,
	int32_t max_sample_count) const {
	out_time_to_target = 0.0f;
	if (step_count <= 0 || max_sample_count <= 0) {
		return false;
	}
	if (use_desired_speed && desired_speed_cms <= config.min_speed) {
		return false;
	}

	const Vec3 straight_dir = (target_position - current_position).get_safe_normal();
	const Vec3 spin_axis_ws = resolve_spin_axis_ws(spin_axis, straight_dir, forward_space_spin_axis);

	Vec3 initial_dir = Vec3::forward();
	float solve_speed_cms = 0.0f;
	float est_flight_time = 0.0f;
	solve_initial_velocity_to_target(
		current_position, target_position, spin_axis_ws, spin_speed_rad_sec,
		solve_speed_cms, initial_dir, est_flight_time,
		desired_speed_cms, use_desired_speed, desired_pitch_angle_deg, use_desired_pitch_angle);
	out_actual_speed_cms = solve_speed_cms;
	if (solve_speed_cms <= config.min_speed) {
		return false;
	}

	const Vec3 base_dir = initial_dir.is_nearly_zero() ? Vec3::forward() : initial_dir;
	const float predict_dt = (est_flight_time + 0.5f) / static_cast<float>(step_count);
	const float base_yaw_deg = direction_to_yaw_rad(base_dir) * kRadToDeg;
	const float base_pitch_deg = direction_to_pitch_rad(base_dir) * kRadToDeg;

	float acc_yaw_deg = 0.0f;
	float acc_pitch_deg = 0.0f;
	Vec3 best_direction = base_dir;
	float best_dist = 1.0e30f;

	constexpr float kOvershootScale = 0.7f;
	float yaw_step_deg = 6.0f;
	float pitch_step_deg = 3.0f;
	float prev_horiz_err = 0.0f;
	float prev_vert_err = 0.0f;
	int32_t no_progress = 0;

	for (int32_t sample = 0; sample < max_sample_count; ++sample) {
		const float shoot_yaw_rad = (base_yaw_deg + acc_yaw_deg) * kDegToRad;
		const float shoot_pitch_rad = bs_clamp(base_pitch_deg + acc_pitch_deg, -85.0f, 85.0f) * kDegToRad;
		const Vec3 shoot_dir = yaw_pitch_to_direction(shoot_yaw_rad, shoot_pitch_rad);
		const Vec3 spin_for_predict = resolve_spin_axis_ws(spin_axis, shoot_dir, forward_space_spin_axis);

		BallSnapshot closest_a{}, closest_b{};
		Vec3 closest_point = Vec3::zero();
		float closest_dist = 1.0e30f;
		float sample_time = 0.0f;
		int32_t snap_cnt = 0;
		const bool solved = predict_projectile_to_target(
			target_position, target_radius, ball_mass_, ball_radius_cm,
			current_position, Quat::identity(), shoot_dir, solve_speed_cms,
			spin_for_predict, spin_speed_rad_sec,
			closest_a, closest_b, closest_point, closest_dist, sample_time, snap_cnt,
			step_count, predict_dt);

		if (solved) {
			out_direction = shoot_dir;
			out_time_to_target = sample_time;
			return true;
		}
		if (snap_cnt == 0) {
			break;
		}

		const Vec3 error_local = world_to_aim_local(closest_point - target_position, shoot_yaw_rad, shoot_pitch_rad);
		const Vec3 closest_local = world_to_aim_local(closest_point - current_position, shoot_yaw_rad, shoot_pitch_rad);
		const float forward_dist = bs_max(10.0f, bs_fabs(closest_local.x));
		const float horiz_err = error_local.y;
		const float vert_err = error_local.z;

		const bool overshoot_flip = (horiz_err * prev_horiz_err < 0.0f) || (vert_err * prev_vert_err < 0.0f);
		if (closest_dist < best_dist) {
			best_dist = closest_dist;
			best_direction = shoot_dir;
			out_time_to_target = sample_time;
			no_progress = 0;
		} else if (!overshoot_flip) {
			++no_progress;
		}
		if (no_progress >= 2) {
			break;
		}

		if (horiz_err * prev_horiz_err < 0.0f) {
			yaw_step_deg *= kOvershootScale;
		}
		if (vert_err * prev_vert_err < 0.0f) {
			pitch_step_deg *= kOvershootScale;
		}
		if (yaw_step_deg < 0.1f || pitch_step_deg < 0.1f) {
			break;
		}
		prev_horiz_err = horiz_err;
		prev_vert_err = vert_err;

		// Right-handed Y-up yaw: positive yaw rotates -Z toward -X (left), so positive right-error (+horiz_err) needs positive yaw (+left).
		const float desired_yaw_delta_deg = bs_atan2(horiz_err, forward_dist) * kRadToDeg;
		const float desired_pitch_delta_deg = -bs_atan2(vert_err, forward_dist) * kRadToDeg;
		acc_yaw_deg += bs_clamp(desired_yaw_delta_deg, -yaw_step_deg, yaw_step_deg);
		acc_pitch_deg += bs_clamp(desired_pitch_delta_deg, -pitch_step_deg, pitch_step_deg);
	}

	out_direction = best_direction;
	return false;
}

float BallSimulatorCore::get_total_duration() const {
	return snapshot_count_ > 0 ? static_cast<float>(snapshot_count_ - 1) * step_interval_ : 0.0f;
}

float BallSimulatorCore::get_playback_end_time() const {
	return snapshot_count_ > 0 ? snapshots_[snapshot_count_ - 1].playback_time : 0.0f;
}

float BallSimulatorCore::get_remaining_playback_time(float playback_time) const {
	return bs_max(0.0f, get_playback_end_time() - playback_time);
}

int32_t BallSimulatorCore::get_prev_local_index_at_time(float playback_time) const {
	if (snapshot_count_ <= 0 || step_interval_ <= 0.0f) {
		return -1;
	}
	const float local_time = to_local_sim_time(playback_time);
	const int32_t idx = bs_floor_to_int(local_time / step_interval_);
	return (idx >= 0 && idx < snapshot_count_) ? idx : -1;
}

int32_t BallSimulatorCore::get_next_local_index_at_time(float playback_time) const {
	if (snapshot_count_ <= 0 || step_interval_ <= 0.0f) {
		return -1;
	}
	const float local_time = to_local_sim_time(playback_time);
	const int32_t next_idx = bs_floor_to_int(local_time / step_interval_) + 1;
	return (next_idx >= 0 && next_idx < snapshot_count_) ? next_idx : -1;
}

int32_t BallSimulatorCore::get_prev_snapshot_index_at_time(float playback_time) const {
	const int32_t idx = get_prev_local_index_at_time(playback_time);
	return idx >= 0 ? (idx + compacted_index_) : -1;
}

int32_t BallSimulatorCore::get_next_snapshot_index_at_time(float playback_time) const {
	const int32_t idx = get_next_local_index_at_time(playback_time);
	return idx >= 0 ? (idx + compacted_index_) : -1;
}

bool BallSimulatorCore::find_prev_keyframe_at_time(float playback_time, BallSnapshot &out_snapshot) const {
	if (replay_keyframe_count_ <= 0 || step_interval_ <= 0.0f) {
		return false;
	}
	int32_t best = -1;
	for (int32_t i = 0; i < replay_keyframe_count_; ++i) {
		if (replay_keyframes_[i].playback_time <= playback_time) {
			best = i;
		} else {
			break;
		}
	}
	if (best < 0) {
		return false;
	}
	out_snapshot = replay_keyframes_[best];
	return true;
}

bool BallSimulatorCore::get_simulation_frame(float playback_time, SimulationFrame &out_frame) const {
	int32_t prev_index = get_prev_local_index_at_time(playback_time);
	if (prev_index < 0 || snapshot_count_ < 2) {
		return false;
	}
	prev_index = bs_clamp_i32(prev_index, 0, snapshot_count_ - 2);
	const int32_t next_index = prev_index + 1;

	out_frame = SimulationFrame{};
	out_frame.prev_local_index = prev_index;
	out_frame.next_local_index = next_index;

	const BallSnapshot &prev_snap = snapshots_[prev_index];
	const BallSnapshot &next_snap = snapshots_[next_index];
	out_frame.time_a = static_cast<float>(prev_index + compacted_index_) * step_interval_;
	out_frame.time_b = static_cast<float>(next_index + compacted_index_) * step_interval_;

	if (next_snap.hit_count > 0 && next_snap.bounce_count > 0) {
		out_frame.is_bounced = true;
		float acc_hit_time = out_frame.time_a;
		int32_t closest_next_hit = -1;
		float closest_next_time = 0.0f;
		int32_t closest_prev_hit = -1;
		float closest_prev_time = 0.0f;

		for (int32_t i = 0; i < next_snap.bounce_count; ++i) {
			acc_hit_time += next_snap.bounces[i].time_to_after_hit;
			if (acc_hit_time >= playback_time) {
				closest_next_hit = i;
				closest_next_time = acc_hit_time;
				break;
			}
			closest_prev_hit = i;
			closest_prev_time = acc_hit_time;
		}

		if (closest_prev_hit >= 0) {
			const BallBounce &b = next_snap.bounces[closest_prev_hit];
			out_frame.time_a = closest_prev_time;
			out_frame.position_a = b.bounced_position;
			out_frame.rotation_a = b.bounced_rotation;
			out_frame.direction_a = b.bounced_direction;
			out_frame.speed_a = b.bounced_speed;
			out_frame.angular_velocity = b.bounced_angular_velocity;
		} else {
			out_frame.time_a = static_cast<float>(prev_snap.snapshot_index) * step_interval_;
			out_frame.position_a = prev_snap.position;
			out_frame.rotation_a = prev_snap.rotation;
			out_frame.direction_a = prev_snap.direction;
			out_frame.speed_a = prev_snap.speed;
			out_frame.angular_velocity = prev_snap.spin_axis * prev_snap.spin_speed;
		}

		if (closest_next_hit >= 0) {
			const BallBounce &b = next_snap.bounces[closest_next_hit];
			out_frame.time_b = closest_next_time;
			out_frame.position_b = b.bounced_position;
			out_frame.rotation_b = b.bounced_rotation;
			out_frame.speed_b = b.bounced_speed;
			out_frame.direction_b = b.bounced_direction;
		} else {
			out_frame.time_b = static_cast<float>(next_snap.snapshot_index) * step_interval_;
			out_frame.position_b = next_snap.position;
			out_frame.rotation_b = next_snap.rotation;
			out_frame.direction_b = next_snap.direction;
			out_frame.speed_b = next_snap.speed;
		}
	} else {
		out_frame.time_a = static_cast<float>(prev_snap.snapshot_index) * step_interval_;
		out_frame.time_b = static_cast<float>(next_snap.snapshot_index) * step_interval_;
		out_frame.speed_a = prev_snap.speed;
		out_frame.speed_b = next_snap.speed;
		out_frame.position_a = prev_snap.position;
		out_frame.position_b = next_snap.position;
		out_frame.direction_a = prev_snap.direction;
		out_frame.direction_b = next_snap.direction;
		out_frame.rotation_a = prev_snap.rotation;
		out_frame.rotation_b = next_snap.rotation;
		out_frame.angular_velocity = prev_snap.spin_axis * prev_snap.spin_speed;
	}
	return true;
}

bool BallSimulatorCore::get_ball_properties_at_time(
	float playback_time,
	Vec3 &out_position,
	Quat &out_rotation,
	Vec3 &out_direction,
	float &out_speed,
	Vec3 &out_angular_velocity) const {
	const float local_time = to_local_sim_time(playback_time);
	if (local_time > get_total_duration() || local_time < 0.0f || snapshot_count_ < 2 || step_interval_ <= 0.0f) {
		return false;
	}
	SimulationFrame frame{};
	if (!get_simulation_frame(playback_time, frame)) {
		return false;
	}
	const float span = frame.time_b - frame.time_a;
	const float alpha = span > kSmallNumber ? bs_clamp((playback_time - frame.time_a) / span, 0.0f, 1.0f) : 0.0f;
	out_position = Vec3::lerp(frame.position_a, frame.position_b, alpha);
	if (Quat::dot(frame.rotation_a, frame.rotation_b) >= 0.0f) {
		out_rotation = Quat::slerp(frame.rotation_a, frame.rotation_b, alpha);
	} else {
		apply_spin_to_rotation(frame.angular_velocity, frame.rotation_a, out_rotation, playback_time - frame.time_a);
	}
	out_angular_velocity = frame.angular_velocity;
	out_direction = frame.direction_a;
	out_speed = bs_lerp(frame.speed_a, frame.speed_b, alpha);
	return true;
}

bool BallSimulatorCore::get_ball_position_and_rotation_at_time(float playback_time, Vec3 &out_position, Quat &out_rotation) const {
	Vec3 dir, ang;
	float spd = 0.0f;
	return get_ball_properties_at_time(playback_time, out_position, out_rotation, dir, spd, ang);
}

float BallSimulatorCore::get_ball_speed_at_time(float playback_time) const {
	Vec3 pos, dir, ang;
	Quat rot;
	float spd = 0.0f;
	return get_ball_properties_at_time(playback_time, pos, rot, dir, spd, ang) ? spd : 0.0f;
}

bool BallSimulatorCore::get_ball_velocity_at_time(float playback_time, Vec3 &out_linear_velocity, Vec3 &out_angular_velocity) const {
	Vec3 pos, dir;
	Quat rot;
	float spd = 0.0f;
	if (!get_ball_properties_at_time(playback_time, pos, rot, dir, spd, out_angular_velocity)) {
		return false;
	}
	out_linear_velocity = dir * spd;
	return true;
}

bool BallSimulatorCore::find_bounce_between_time(
	float prev_playback_time,
	float playback_time,
	BallBounce &out_ball_bounce,
	int32_t &out_bounced_snapshot_index,
	bool bounce_hit_only) const {
	out_bounced_snapshot_index = -1;
	for (int32_t i = 0; i < bounced_index_count_; ++i) {
		const int32_t local_idx = bounced_indices_[i];
		if (local_idx < 0 || local_idx >= snapshot_count_) continue;
		const BallSnapshot &snap = snapshots_[local_idx];
		for (int32_t b = 0; b < snap.bounce_count; ++b) {
			const BallBounce &bounce = snap.bounces[b];
			if (bounce_hit_only && !bounce.is_bounced_hit) continue;
			if (bounce.bounced_time > prev_playback_time && bounce.bounced_time <= playback_time) {
				out_ball_bounce = bounce;
				out_bounced_snapshot_index = snap.snapshot_index;
				return true;
			}
		}
	}
	return false;
}

bool BallSimulatorCore::find_next_bounce_by_time(
	float playback_time,
	BallBounce &out_ball_bounce,
	int32_t &out_bounced_snapshot_index,
	bool bounce_hit_only) const {
	out_bounced_snapshot_index = -1;
	for (int32_t i = 0; i < bounced_index_count_; ++i) {
		const int32_t local_idx = bounced_indices_[i];
		if (local_idx < 0 || local_idx >= snapshot_count_) continue;
		const BallSnapshot &snap = snapshots_[local_idx];
		for (int32_t b = 0; b < snap.bounce_count; ++b) {
			const BallBounce &bounce = snap.bounces[b];
			if (bounce_hit_only && !bounce.is_bounced_hit) continue;
			if (bounce.bounced_time >= playback_time) {
				out_ball_bounce = bounce;
				out_bounced_snapshot_index = snap.snapshot_index;
				return true;
			}
		}
	}
	return false;
}

bool BallSimulatorCore::get_bounce_by_index(
	int32_t bounce_index,
	BallBounce &out_ball_bounce,
	int32_t &out_bounced_snapshot_index) const {
	out_bounced_snapshot_index = -1;
	if (bounce_index < 0 || bounce_index >= bounced_index_count_) {
		return false;
	}
	const int32_t local_idx = bounced_indices_[bounce_index];
	if (local_idx < 0 || local_idx >= snapshot_count_) {
		return false;
	}
	const BallSnapshot &snap = snapshots_[local_idx];
	if (snap.bounce_count <= 0) {
		return false;
	}
	out_ball_bounce = snap.bounces[0];
	out_bounced_snapshot_index = snap.snapshot_index;
	return true;
}

} // namespace ball_simulator
