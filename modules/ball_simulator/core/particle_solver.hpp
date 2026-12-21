#pragma once

#include "ball_types.hpp"

namespace ball_simulator {

// 1:1 pure C++ port of OVERDARE Sandbox Master-Mono FParticleSolver.
// Stateless physics helper: friction/restitution impulse solvers and 2-plane wedge resolution.
class ParticleSolver {
public:
	static void apply_particle_friction_solver(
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
		float &out_normal_impulse_magnitude);

	static void apply_friction_solver(
		float inv_ball_mass,
		const Vec3 &inv_inertia_tensor,
		float max_allowed_impulse,
		float after_bounce_angular_multiply,
		const BallCollisionHit &hit,
		const Vec3 &hit_before_position,
		float step_interval,
		float friction,
		float effective_restitution,
		Vec3 &in_out_linear_velocity,
		Vec3 &in_out_angular_velocity,
		float &out_normal_impulse_magnitude);

	static bool solve_two_plane_hit(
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
		Vec3 &in_out_last_contact_point0);

private:
	static bool compute_two_plane_recovery(
		const Vec3 &current_plane_normal,
		const Vec3 &previous_plane_normal,
		const Vec3 &axis_dir,
		float current_plane_distance,
		float previous_plane_distance,
		const Vec3 &penetration_movement,
		float allowed_penetration,
		float hit_penetration_threshold,
		Vec3 &out_recovery_movement);
};

} // namespace ball_simulator
