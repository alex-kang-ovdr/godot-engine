#include "particle_solver.hpp"

namespace ball_simulator {

void ParticleSolver::apply_particle_friction_solver(
	float inv_ball_mass,
	const Vec3 &inv_inertia_tensor,
	float max_penetration_recovery_distance,
	float penetration_recovery_ratio,
	float after_bounce_angular_multiply,
	const Vec3 &contact_normal,
	float contact_distance,
	float max_time_to_integrate,
	float friction,
	float friction_contact_radius,
	float effective_restitution,
	Vec3 &in_out_linear_velocity,
	Vec3 &in_out_angular_velocity,
	float &out_normal_impulse_magnitude) {
	out_normal_impulse_magnitude = 0.0f;

	const Vec3 normal = contact_normal.get_safe_normal();
	if (normal.is_nearly_zero() || max_time_to_integrate <= kKindaSmallNumber) {
		return;
	}

	const float projected_linear_velocity = Vec3::dot(in_out_linear_velocity, -normal);

	const float max_penetration_recovery_speed_at_60fps = max_penetration_recovery_distance * 60.0f;
	const float recovery_velocity = (contact_distance < 0.0f)
		? bs_min(-contact_distance * penetration_recovery_ratio / bs_max(max_time_to_integrate, kKindaSmallNumber),
			max_penetration_recovery_speed_at_60fps)
		: 0.0f;
	const float linear_velocity_change = bs_max(projected_linear_velocity + recovery_velocity, 0.0f);
	const float linear_impulse_magnitude = (inv_ball_mass > kKindaSmallNumber) ? (linear_velocity_change / inv_ball_mass) : 0.0f;
	const float max_friction_impulse = friction * linear_impulse_magnitude;
	const Vec3 old_angular_velocity = in_out_angular_velocity;

	// r = -n * R
	const Vec3 friction_point = -normal * friction_contact_radius;

	// solve3dFriction: XY lane (tangential slip reduction).
	const Vec3 tangential_velocity_from_angular = Vec3::cross(in_out_angular_velocity, friction_point);
	const Vec3 tangential_velocity = tangential_velocity_from_angular
		+ in_out_linear_velocity
		- normal * Vec3::dot(normal, in_out_linear_velocity);
	const float tangential_speed = tangential_velocity.size();

	if (tangential_speed > kSmallNumber && max_friction_impulse > kSmallNumber) {
		const Vec3 tangential_direction = tangential_velocity / tangential_speed;
		const float denom_t = inv_ball_mass + inv_inertia_tensor.x * friction_point.size_squared();
		if (denom_t > kSmallNumber) {
			float tangential_impulse_magnitude = -tangential_speed / denom_t;
			tangential_impulse_magnitude = bs_clamp(tangential_impulse_magnitude, -max_friction_impulse, max_friction_impulse);
			const Vec3 tangential_impulse = tangential_direction * tangential_impulse_magnitude;

			in_out_linear_velocity += tangential_impulse * inv_ball_mass;
			const Vec3 torque_impulse = Vec3::cross(friction_point, tangential_impulse);
			in_out_angular_velocity += (inv_inertia_tensor * torque_impulse) * after_bounce_angular_multiply;
		}
	}

	// solve3dFriction: W lane (normal-axis spin damping).
	const float spin_velocity = Vec3::dot(in_out_angular_velocity, normal);
	const float spin_tangential_velocity = spin_velocity * friction_contact_radius;
	if (bs_fabs(spin_tangential_velocity) > kSmallNumber
		&& inv_inertia_tensor.x > kSmallNumber
		&& max_friction_impulse > kSmallNumber) {
		float spin_impulse = -spin_tangential_velocity / inv_inertia_tensor.x;
		spin_impulse = bs_clamp(spin_impulse, -max_friction_impulse, max_friction_impulse);
		in_out_angular_velocity += normal * (spin_impulse * inv_inertia_tensor.x * after_bounce_angular_multiply);
	}

	// Restitution applied after solve3dFriction.
	const float restitution_velocity_change = projected_linear_velocity * effective_restitution;
	const Vec3 angular_velocity_change = in_out_angular_velocity - old_angular_velocity;
	const Vec3 tangential_angular_velocity_change =
		angular_velocity_change - normal * Vec3::dot(angular_velocity_change, normal);
	const float effective_bounce_velocity_change =
		bs_max(restitution_velocity_change - tangential_angular_velocity_change.size(), 0.0f);

	const float normal_velocity_change = linear_velocity_change + effective_bounce_velocity_change;
	if (normal_velocity_change > kSmallNumber) {
		in_out_linear_velocity += normal * normal_velocity_change;
		out_normal_impulse_magnitude = (inv_ball_mass > kKindaSmallNumber)
			? (normal_velocity_change / inv_ball_mass)
			: 0.0f;
	}
}

void ParticleSolver::apply_friction_solver(
	float inv_ball_mass,
	const Vec3 &inv_inertia_tensor,
	float max_allowed_impulse,
	float after_bounce_angular_multiply,
	const BallCollisionHit &hit,
	const Vec3 &hit_before_position,
	float /*step_interval*/,
	float friction,
	float effective_restitution,
	Vec3 &in_out_linear_velocity,
	Vec3 &in_out_angular_velocity,
	float &out_normal_impulse_magnitude) {
	out_normal_impulse_magnitude = 0.0f;

	const Vec3 impact_normal = hit.impact_normal.get_safe_normal();
	if (impact_normal.is_nearly_zero()) {
		return;
	}

	// 1) Center-to-contact vector r = P - C
	const Vec3 center_to_contact = hit.impact_point - hit_before_position;

	// 2) Contact point velocity v + w x r
	const Vec3 contact_angular_vel_ws = Vec3::cross(in_out_angular_velocity, center_to_contact);
	const Vec3 contact_point_vel_ws = in_out_linear_velocity + contact_angular_vel_ws;

	// 3) Relative normal speed vRel = dot(v_contact, n)
	const float relative_normal_speed = Vec3::dot(contact_point_vel_ws, impact_normal);

	// 4) Normal (restitution) impulse denominator: InvMass + ((I^-1 * (r x n)) x r) . n
	const Vec3 r_cross_n = Vec3::cross(center_to_contact, impact_normal);
	const Vec3 inertia_r_cross_n = inv_inertia_tensor * r_cross_n;
	const Vec3 cross_term = Vec3::cross(inertia_r_cross_n, center_to_contact);
	const float normal_denominator = inv_ball_mass + Vec3::dot(cross_term, impact_normal);

	if (normal_denominator > kKindaSmallNumber) {
		out_normal_impulse_magnitude = -(1.0f + effective_restitution) * relative_normal_speed / normal_denominator;
		out_normal_impulse_magnitude = bs_clamp(out_normal_impulse_magnitude, 0.0f, max_allowed_impulse);
	}

	const Vec3 normal_impulse = impact_normal * out_normal_impulse_magnitude;
	in_out_linear_velocity += normal_impulse * inv_ball_mass;
	in_out_angular_velocity += inv_inertia_tensor * Vec3::cross(center_to_contact, normal_impulse);

	// Recompute contact point velocity after normal impulse for tangential Coulomb friction.
	const Vec3 updated_contact_vel = in_out_linear_velocity + Vec3::cross(in_out_angular_velocity, center_to_contact);
	const Vec3 tangent_vel = updated_contact_vel - impact_normal * Vec3::dot(updated_contact_vel, impact_normal);
	const float tangent_speed = tangent_vel.size();

	const float max_friction_impulse = friction * out_normal_impulse_magnitude;
	if (tangent_speed > kSmallNumber && max_friction_impulse > kSmallNumber) {
		const Vec3 tangent_direction = tangent_vel / tangent_speed;
		const Vec3 torque_axis = Vec3::cross(center_to_contact, tangent_direction);
		const float denom_t = inv_ball_mass + Vec3::dot(inv_inertia_tensor * torque_axis, torque_axis);
		if (denom_t > kSmallNumber) {
			float tangential_impulse_magnitude = -Vec3::dot(updated_contact_vel, tangent_direction) / denom_t;
			tangential_impulse_magnitude = bs_clamp(tangential_impulse_magnitude, -max_friction_impulse, max_friction_impulse);
			const Vec3 tangential_impulse = tangent_direction * tangential_impulse_magnitude;
			in_out_linear_velocity += tangential_impulse * inv_ball_mass;

			const Vec3 angular_delta = inv_inertia_tensor * Vec3::cross(center_to_contact, tangential_impulse);
			in_out_angular_velocity += angular_delta * after_bounce_angular_multiply;
		}
	}
}

bool ParticleSolver::solve_two_plane_hit(
	float ball_radius,
	float max_penetration_recovery_distance,
	float max_allowed_penetration_ratio,
	float hit_penetration_threshold,
	const BallCollisionHit &first_hit,
	const Vec3 &prev_linear_velocity,
	float friction,
	float contact_distance,
	Vec3 &in_out_position,
	Vec3 &in_out_linear_velocity,
	Vec3 &in_out_last_contact_normal0,
	Vec3 &in_out_last_contact_normal1,
	Vec3 &in_out_last_contact_point0) {
	const Vec3 axis_dir = Vec3::cross(in_out_last_contact_normal0, first_hit.impact_normal).get_safe_normal();
	if (axis_dir.is_nearly_zero()) {
		return false;
	}

	const float axis_velocity_scalar = Vec3::dot(prev_linear_velocity, axis_dir);
	const Vec3 axis_velocity = axis_dir * axis_velocity_scalar;
	const Vec3 perpendicular_velocity = prev_linear_velocity - axis_velocity;
	const bool velocity_between_two_planes =
		Vec3::dot(perpendicular_velocity, in_out_last_contact_normal0) < 0.0f
		&& Vec3::dot(perpendicular_velocity, first_hit.impact_normal) < 0.0f;

	if (!velocity_between_two_planes) {
		return false;
	}

	in_out_linear_velocity = axis_velocity;
	const float axis_speed = bs_fabs(axis_velocity_scalar);
	const float friction_drop = bs_min(friction * perpendicular_velocity.size(), axis_speed);
	in_out_linear_velocity -= axis_dir * (bs_sign(axis_velocity_scalar) * friction_drop);

	const float previous_plane_dist = Vec3::dot(in_out_position - in_out_last_contact_point0, in_out_last_contact_normal0) - ball_radius;
	const float current_plane_dist = contact_distance;
	const float max_allowed_recovery_move = bs_min(max_penetration_recovery_distance, ball_radius * max_allowed_penetration_ratio);
	Vec3 two_plane_recovery = Vec3::zero();
	if (compute_two_plane_recovery(
			first_hit.impact_normal, in_out_last_contact_normal0, axis_dir,
			current_plane_dist, previous_plane_dist, Vec3::zero(),
			max_allowed_recovery_move, hit_penetration_threshold, two_plane_recovery)) {
		in_out_position += two_plane_recovery;
	}

	in_out_last_contact_normal1 = in_out_last_contact_normal0;
	in_out_last_contact_normal0 = first_hit.impact_normal;
	in_out_last_contact_point0 = first_hit.impact_point;
	return true;
}

bool ParticleSolver::compute_two_plane_recovery(
	const Vec3 &current_plane_normal,
	const Vec3 &previous_plane_normal,
	const Vec3 &axis_dir,
	float current_plane_distance,
	float previous_plane_distance,
	const Vec3 &penetration_movement,
	float allowed_penetration,
	float hit_penetration_threshold,
	Vec3 &out_recovery_movement) {
	Vec3 recovery_movement = Vec3::zero();
	out_recovery_movement = Vec3::zero();

	const float plane_dot = Vec3::dot(previous_plane_normal, current_plane_normal);
	if (plane_dot >= 0.99f) {
		return false;
	}

	{
		const float dist_at_pos = current_plane_distance - Vec3::dot(penetration_movement, current_plane_normal);
		float recovery_dist = bs_min(bs_max(dist_at_pos, current_plane_distance), 0.0f);
		const Vec3 curr_dir = Vec3::cross(axis_dir, previous_plane_normal);
		const float proj = Vec3::dot(current_plane_normal, curr_dir);
		if (bs_fabs(proj) > kSmallNumber) {
			recovery_movement = curr_dir * (recovery_dist / proj);
		}
	}

	{
		const float dist_at_pos = previous_plane_distance - Vec3::dot(penetration_movement, previous_plane_normal);
		float recovery_dist = bs_min(bs_max(dist_at_pos, previous_plane_distance), 0.0f);
		const Vec3 last_dir = Vec3::cross(current_plane_normal, axis_dir);
		const float proj = Vec3::dot(previous_plane_normal, last_dir);
		if (bs_fabs(proj) > kSmallNumber) {
			recovery_movement -= last_dir * (recovery_dist / proj);
		}
	}

	const float recovery_dist_sq = recovery_movement.size_squared();
	if (recovery_dist_sq > allowed_penetration * allowed_penetration) {
		out_recovery_movement = recovery_movement.get_safe_normal() * allowed_penetration;
		return true;
	}

	out_recovery_movement = recovery_movement;
	return recovery_dist_sq >= hit_penetration_threshold * hit_penetration_threshold;
}

} // namespace ball_simulator
