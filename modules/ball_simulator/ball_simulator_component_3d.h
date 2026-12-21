#pragma once

#include "core/ball_simulator_core.hpp"
#include "core/primitive_collision_world.hpp"

#include "core/math/quaternion.h"
#include "core/math/transform_3d.h"
#include "core/math/vector3.h"
#include "core/variant/array.h"
#include "core/variant/dictionary.h"
#include "scene/3d/node_3d.h"
#include "scene/resources/3d/sphere_shape_3d.h"
#include "servers/physics_3d/physics_server_3d.h"

class GodotBallCollisionWorldAdapter final : public ball_simulator::IBallCollisionWorld {
public:
	explicit GodotBallCollisionWorldAdapter(PhysicsDirectSpaceState3D *p_space);

	bool valid() const { return space_ != nullptr && sphere_.is_valid(); }

	bool sweep_sphere(
			const ball_simulator::Vec3 &p_start_cm,
			const ball_simulator::Vec3 &p_end_cm,
			float p_radius_cm,
			uint32_t p_collision_mask,
			bool p_use_dynamic,
			ball_simulator::BallCollisionHit &r_first_hit,
			ball_simulator::BallCollisionHit &r_second_hit,
			int32_t &r_num_hit_planes) const override;

private:
	PhysicsDirectSpaceState3D *space_ = nullptr;
	mutable Ref<SphereShape3D> sphere_;
};

// Native Godot 4 module component mirroring OVERDARE Sandbox Master-Mono UBallSimulatorComponent.
// Owns BallSimulatorCore and queries Godot PhysicsDirectSpaceState3D (observer-only 1-way sweep).
// Contains ZERO game-specific logic or constants.
class BallSimulatorComponent3D : public Node3D {
	GDCLASS(BallSimulatorComponent3D, Node3D);

public:
	BallSimulatorComponent3D() = default;
	~BallSimulatorComponent3D() override = default;

	void apply_config(const Dictionary &p_config);
	Dictionary get_config() const;

	// Optional generic primitive collider mirror (observer-only fallback when queried outside physics step).
	void clear_primitive_colliders();
	void add_plane_collider(
			int64_t p_collider_id,
			int64_t p_collision_layer,
			const Vector3 &p_point_m,
			const Vector3 &p_normal,
			bool p_has_phys_material,
			double p_restitution,
			double p_friction);
	void add_box_collider(
			int64_t p_collider_id,
			int64_t p_collision_layer,
			const Transform3D &p_transform_m,
			const Vector3 &p_half_extents_m,
			bool p_has_phys_material,
			double p_restitution,
			double p_friction);
	void set_use_physics_world(bool p_enabled);
	bool get_use_physics_world() const;

	Dictionary simulate_ball_physics(const Dictionary &p_params);
	bool continue_simulation(int64_t p_step_count, bool p_use_dynamic = false);
	bool ensure_simulated_to_time(double p_global_time);
	bool re_simulate_at_time(const Dictionary &p_params);
	bool simulate_replay_at_time(double p_playback_time, int64_t p_step_count = 60);

	int64_t compact_snapshots_before_time(double p_playback_time);
	void cleanup_simulation();
	void truncate_snapshots(int64_t p_local_index = 0);
	void reset_replays(int64_t p_local_index = 0);

	Dictionary solve_initial_velocity_to_target(const Dictionary &p_params) const;
	Dictionary solve_best_velocity_to_target(const Dictionary &p_params) const;

	Dictionary get_ball_properties_at_time(double p_playback_time) const;
	Dictionary get_ball_position_and_rotation_at_time(double p_playback_time) const;
	double get_ball_speed_at_time(double p_playback_time) const;
	Dictionary get_ball_velocity_at_time(double p_playback_time) const;
	double get_remaining_playback_time(double p_playback_time) const;
	double get_playback_end_time() const;
	double get_total_duration() const;

	int64_t get_prev_local_index_at_time(double p_playback_time) const;
	int64_t get_next_local_index_at_time(double p_playback_time) const;
	int64_t get_prev_snapshot_index_at_time(double p_playback_time) const;
	int64_t get_next_snapshot_index_at_time(double p_playback_time) const;

	int64_t get_snapshot_count() const;
	Dictionary get_snapshot_at_index(int64_t p_local_index) const;
	Array get_ball_snapshots() const;

	int64_t get_bounced_snapshot_count() const;
	bool is_valid_bounce_index(int64_t p_index) const;
	Dictionary get_bounce_by_index(int64_t p_index) const;
	Dictionary find_bounce_between_time(double p_prev_time, double p_time, bool p_bounce_hit_only = true) const;
	Dictionary find_next_bounce_by_time(double p_time, bool p_bounce_hit_only = true) const;

	// Direct C++ accessors for SimulationBall (zero Dictionary marshaling).
	ball_simulator::BallSimulatorCore &get_core() { return core_; }
	const ball_simulator::BallSimulatorCore &get_core() const { return core_; }
	const ball_simulator::IBallCollisionWorld *resolve_collision_world(GodotBallCollisionWorldAdapter &r_adapter) const;

	static ball_simulator::Vec3 to_core_vec3(const Vector3 &p_v);
	static Vector3 to_godot_vec3(const ball_simulator::Vec3 &p_v);
	static ball_simulator::Quat to_core_quat(const Quaternion &p_q);
	static Quaternion to_godot_quat(const ball_simulator::Quat &p_q);

protected:
	static void _bind_methods();

private:
	static Dictionary bounce_to_dict(const ball_simulator::BallBounce &p_b, int32_t p_snapshot_index);
	static Dictionary snapshot_to_dict(const ball_simulator::BallSnapshot &p_s);

	ball_simulator::BallSimulatorCore core_{};
	ball_simulator::PrimitiveCollisionWorld primitive_world_{};
	bool use_physics_world_ = true;
};
