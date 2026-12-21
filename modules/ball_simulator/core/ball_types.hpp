#pragma once

#include "ball_math.hpp"

namespace ball_simulator {

constexpr int32_t kMaxSimulationSteps = 600;
constexpr int32_t kMaxAllowedSnapshots = 1800;
constexpr int32_t kMaxBouncesPerSnapshot = 8;
constexpr int32_t kMaxReplayKeyframes = 256;

// Engine-agnostic sphere sweep collision hit (units in cm, Godot Y-up).
struct BallCollisionHit {
	bool blocking_hit = false;
	bool start_penetrating = false;
	float time_ratio = 1.0f;
	float penetration_depth = 0.0f;
	Vec3 trace_start = Vec3::zero();
	Vec3 impact_point = Vec3::zero();
	Vec3 impact_normal = Vec3::zero();
	Vec3 normal = Vec3::zero();
	uint64_t collider_id = 0;
	bool has_phys_material = false;
	float phys_restitution = 0.0f;
	float phys_friction = 0.0f;
};

// Strictly observer-only world query boundary.
// Implementations query static/dynamic collision geometry without mutating physics state.
class IBallCollisionWorld {
public:
	virtual ~IBallCollisionWorld() = default;
	virtual bool sweep_sphere(
		const Vec3 &p_start_cm,
		const Vec3 &p_end_cm,
		float p_radius_cm,
		uint32_t p_collision_mask,
		bool p_use_dynamic,
		BallCollisionHit &r_first_hit,
		BallCollisionHit &r_second_hit,
		int32_t &r_num_hit_planes) const = 0;
};

// Mirrors OVERDARE Sandbox Master-Mono FBallBounce (cm, cm/s, rad/s, s).
struct BallBounce {
	int32_t snapshot_index = -1;
	float time_to_after_hit = 0.0f;
	float remaining_delta_time = 0.0f;
	Vec3 direction = Vec3::zero();
	float speed = 0.0f;
	float spin_speed = 0.0f;
	Vec3 angular_velocity = Vec3::zero();
	Vec3 bounced_direction = Vec3::zero();
	float bounced_time = 0.0f;
	float bounced_speed = 0.0f;
	float bounced_spin = 0.0f;
	Vec3 bounced_position = Vec3::zero();
	Quat bounced_rotation = Quat::identity();
	Vec3 bounced_angular_velocity = Vec3::zero();
	BallCollisionHit hit{};
	Vec3 start_pos = Vec3::zero();
	bool is_bounced_hit = false;
	bool is_sliding_hit = false;
	Vec3 desired_next_pos = Vec3::zero();
	float v_rel = 0.0f;
	float normal_impulse_magnitude = 0.0f;
	float tangent_impulse_magnitude = 0.0f;
	Vec3 angular_delta = Vec3::zero();
	float angular_delta_size = 0.0f;
};

// Mirrors OVERDARE Sandbox Master-Mono FBallSnapshot.
struct BallSnapshot {
	int32_t snapshot_index = 0;
	float playback_time = 0.0f;
	Vec3 position = Vec3::zero();
	Quat rotation = Quat::identity();
	Vec3 direction = Vec3::zero();
	float speed = 0.0f;
	int32_t hit_count = 0;
	int32_t resting_frame_count = 0;
	Vec3 spin_axis = Vec3::zero();
	float spin_speed = 0.0f;
	BallBounce last_ball_bounce{};
	Vec3 last_contact_normal = Vec3::zero();
	uint64_t last_hit_collider_id = 0;
	int32_t bounce_count = 0;
	BallBounce bounces[kMaxBouncesPerSnapshot]{};

	void clear_bounces() {
		bounce_count = 0;
	}

	bool add_bounce(const BallBounce &b) {
		if (bounce_count >= kMaxBouncesPerSnapshot) {
			return false;
		}
		bounces[bounce_count++] = b;
		return true;
	}
};

// Mirrors OVERDARE Sandbox Master-Mono FSimulationFrame.
struct SimulationFrame {
	int32_t prev_local_index = -1;
	int32_t next_local_index = -1;
	bool is_bounced = false;
	float time_a = 0.0f;
	float time_b = 0.0f;
	Vec3 direction_a = Vec3::zero();
	Vec3 direction_b = Vec3::zero();
	float speed_a = 0.0f;
	float speed_b = 0.0f;
	Vec3 angular_velocity = Vec3::zero();
	Vec3 position_a = Vec3::zero();
	Vec3 position_b = Vec3::zero();
	Quat rotation_a = Quat::identity();
	Quat rotation_b = Quat::identity();
};

// Mirrors OVERDARE Sandbox Master-Mono FSimulateParams (internal units: kg, cm, cm/s, rad/s, s).
struct SimulateParams {
	float ball_mass = 0.046f;
	float ball_radius = 11.0f;
	Vec3 initial_position = Vec3::zero();
	Quat initial_rotation = Quat::identity();
	Vec3 initial_direction = Vec3::forward();
	float init_speed_cms = 0.0f;
	Vec3 initial_spin_axis = Vec3::zero();
	bool forward_space_spin_axis = true;
	float init_spin_speed_rad_sec = 0.0f;
	int32_t simulation_steps = 60;
	float step_interval = 1.0f / 60.0f;
	uint32_t collision_mask = 0xffffffffu;
};

// Mirrors OVERDARE Sandbox Master-Mono FReSimulateParams.
struct ReSimulateParams {
	float playback_time = 0.0f;
	Vec3 direction = Vec3::forward();
	float speed = 0.0f;
	Vec3 spin_axis = Vec3::zero();
	float spin_speed = 0.0f;
	int32_t step_count = 10;
	bool use_dynamic_collision = false;
	bool forward_space_spin_axis = false;
};

// Mirrors all tunable properties on OVERDARE Sandbox Master-Mono UBallSimulatorComponent.
struct BallSimulatorConfig {
	float min_speed = 1.0f;
	float spin_magnus_weight = 0.005f;
	float min_spin_for_magnus = 10.0f;
	float min_speed_for_magnus = 1000.0f;
	float max_speed_for_magnus = 3000.0f;
	float linear_damping = 0.1f;
	float angular_damping = 0.1f;
	float rolling_friction_coeff = 0.1f;
	float yaw_spin_friction_coeff = 0.02f;
	float spin_hook_friction_coeff = 0.02f;
	float bounced_spin_multiplier = 0.9f;
	float default_restitution = 0.7f;
	float default_friction = 0.3f;
	Vec3 inertia_tensor_scale = Vec3(1.0f, 1.0f, 1.0f);
	float after_bounce_angular_multiply = 0.95f;
	float before_bounce_angular_retention = 0.99f;
	float max_allowed_impulse = 1000.0f;
	bool enable_particle_solver = false;
	bool solve_multi_plane_hit = false;
	float initial_overlap_threshold = 0.2f;
	bool skip_sub_step_when_start_penetrating = false;
	float max_penetration_recovery_distance = 2.5f;
	float hit_penetration_threshold_ratio = 0.01f;
	float max_allowed_penetration_ratio = 0.5f;
	bool enable_penetration_recovery = true;
	float penetration_recovery_ratio = 0.3f;
	float detect_bounce_threshold = 10.0f;
	int32_t max_sub_steps = 5;
	float depenetration_time_fraction = 0.25f;
	float depenetration_vrel_threshold = 2.0f;
	float same_surface_normal_threshold = 0.966f;
	bool enable_micro_bounce_removal = true;
	bool enable_micro_restitution_removal = true;
	float micro_restitution_ratio = 1.2f;
	bool use_resting_contact_to_sleep = true;
	int32_t resting_to_sleeping_frame_threshold = 30;
	float resting_movement_epsilon = 0.05f;
	float resting_angular_velocity_threshold = 0.2f;
	float max_allowed_speed = 10000.0f;
	int32_t max_allowed_snapshots = kMaxAllowedSnapshots;
	float base_gravity = 980.0f;
	bool enable_gravity_falloff = false;
	float min_falloff_gravity = 200.0f;
	float gravity_falloff_start_height = 200.0f;
	float gravity_falloff_end_height = 400.0f;
	uint32_t collision_mask = 0xffffffffu;
};

struct TargetSolveResult {
	bool solved = false;
	float actual_speed_cms = 0.0f;
	Vec3 direction = Vec3::forward();
	float time_to_target = 0.0f;
};

} // namespace ball_simulator
