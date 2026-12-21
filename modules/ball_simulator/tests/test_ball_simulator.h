#pragma once

#include "../ball_sim_types.h"
#include "../ball_simulator_component_3d.h"
#include "../core/ball_simulator_core.hpp"
#include "../core/primitive_collision_world.hpp"
#include "../simulation_ball.h"

#include "core/object/class_db.h"
#include "tests/test_macros.h"

#include <cmath>
#include <memory>

namespace TestBallSimulator {

TEST_CASE("[BallSimulator] Damping, gravity, and Magnus force parity") {
	auto core_ptr = std::make_unique<ball_simulator::BallSimulatorCore>();
	ball_simulator::BallSimulatorCore &core = *core_ptr;
	core.config.base_gravity = 980.0f;
	core.config.enable_gravity_falloff = false;
	core.config.linear_damping = 0.05f;
	core.config.angular_damping = 0.08f;
	core.config.spin_magnus_weight = 0.01f;
	core.config.min_spin_for_magnus = 10.0f;
	core.config.min_speed_for_magnus = 1000.0f;
	core.config.max_speed_for_magnus = 3000.0f;

	ball_simulator::SimulateParams sp{};
	sp.ball_mass = 0.058f;
	sp.ball_radius = 3.3f;
	sp.initial_position = ball_simulator::Vec3(0.0f, 150.0f, 0.0f);
	sp.initial_direction = ball_simulator::Vec3(0.0f, 0.0f, -1.0f);
	sp.init_speed_cms = 2500.0f;
	sp.initial_spin_axis = ball_simulator::Vec3(-1.0f, 0.0f, 0.0f);
	sp.forward_space_spin_axis = false;
	sp.init_spin_speed_rad_sec = 80.0f;
	sp.simulation_steps = 2;
	sp.step_interval = 1.0f / 60.0f;

	CHECK(core.simulate_ball_physics(nullptr, sp));
	CHECK(core.snapshot_count() == 2);

	const float dt = 1.0f / 60.0f;
	ball_simulator::Vec3 v(0.0f, 0.0f, -2500.0f);
	ball_simulator::Vec3 w(-80.0f, 0.0f, 0.0f);
	v *= (1.0f - 0.05f * dt);
	w *= (1.0f - 0.08f * dt);
	v += ball_simulator::Vec3(0.0f, -980.0f * dt, 0.0f);
	const float eff_spin = 80.0f - 10.0f;
	const float eff_speed = 2500.0f - 1000.0f;
	const ball_simulator::Vec3 eff_w = w * (eff_spin / 80.0f);
	const ball_simulator::Vec3 eff_v = v * (eff_speed / 2500.0f);
	v += ball_simulator::Vec3::cross(eff_w, eff_v) * (0.01f * dt);
	const ball_simulator::Vec3 expected_pos = ball_simulator::Vec3(0.0f, 150.0f, 0.0f) + v * dt;

	const ball_simulator::BallSnapshot &s1 = core.snapshot_at(1);
	CHECK(std::fabs(s1.position.x - expected_pos.x) <= 1e-4f);
	CHECK(std::fabs(s1.position.y - expected_pos.y) <= 1e-3f);
	CHECK(std::fabs(s1.position.z - expected_pos.z) <= 1e-3f);
	CHECK(s1.direction.y * s1.speed < -980.0f * dt);
}

TEST_CASE("[BallSimulator] Gravity falloff parity") {
	auto core_ptr = std::make_unique<ball_simulator::BallSimulatorCore>();
	ball_simulator::BallSimulatorCore &core = *core_ptr;
	core.config.base_gravity = 980.0f;
	core.config.enable_gravity_falloff = true;
	core.config.min_falloff_gravity = 200.0f;
	core.config.gravity_falloff_start_height = 200.0f;
	core.config.gravity_falloff_end_height = 400.0f;
	core.config.linear_damping = 0.0f;
	core.config.angular_damping = 0.0f;

	ball_simulator::SimulateParams sp{};
	sp.ball_mass = 0.046f;
	sp.ball_radius = 2.13f;
	sp.initial_position = ball_simulator::Vec3(0.0f, 300.0f, 0.0f);
	sp.initial_direction = ball_simulator::Vec3(0.0f, 0.0f, -1.0f);
	sp.init_speed_cms = 0.0f;
	sp.simulation_steps = 2;
	sp.step_interval = 0.1f;

	CHECK(core.simulate_ball_physics(nullptr, sp));
	const ball_simulator::BallSnapshot &s1 = core.snapshot_at(1);
	CHECK(std::fabs(s1.speed - 59.0f) <= 1e-3f);
}

TEST_CASE("[BallSimulator] Friction solver and particle solver bounce parity") {
	ball_simulator::PrimitiveCollisionWorld world;
	world.add_plane(101, 1u, ball_simulator::Vec3(0.0f, 0.0f, 0.0f), ball_simulator::Vec3::up(), true, 0.8f, 0.3f);

	auto core_ptr = std::make_unique<ball_simulator::BallSimulatorCore>();
	ball_simulator::BallSimulatorCore &core = *core_ptr;
	core.config.default_restitution = 0.7f;
	core.config.default_friction = 0.3f;
	core.config.enable_particle_solver = false;
	core.config.linear_damping = 0.0f;
	core.config.angular_damping = 0.0f;

	ball_simulator::SimulateParams sp{};
	sp.ball_mass = 0.058f;
	sp.ball_radius = 3.3f;
	sp.initial_position = ball_simulator::Vec3(0.0f, 100.0f, 0.0f);
	sp.initial_direction = ball_simulator::Vec3(0.0f, -0.5f, -0.8660254f).get_safe_normal();
	sp.init_speed_cms = 1500.0f;
	sp.simulation_steps = 60;
	sp.step_interval = 1.0f / 60.0f;

	CHECK(core.simulate_ball_physics(&world, sp));
	CHECK(core.bounced_snapshot_count() >= 1);

	ball_simulator::BallBounce bounce{};
	int32_t bounce_idx = -1;
	CHECK(core.find_next_bounce_by_time(0.0f, bounce, bounce_idx, true));
	CHECK(bounce.is_bounced_hit);
	CHECK(bounce.bounced_direction.y > 0.0f);
	CHECK(bounce.bounced_spin > 1.0f);
	CHECK(bounce.hit.collider_id == 101);

	core.config.enable_particle_solver = true;
	CHECK(core.simulate_ball_physics(&world, sp));
	CHECK(core.find_next_bounce_by_time(0.0f, bounce, bounce_idx, true));
	CHECK(bounce.bounced_direction.y > 0.0f);
}

TEST_CASE("[BallSimulator] Rolling friction and resting sleep") {
	ball_simulator::PrimitiveCollisionWorld world;
	world.add_plane(202, 1u, ball_simulator::Vec3(0.0f, 0.0f, 0.0f), ball_simulator::Vec3::up(), false, 0.0f, 0.0f);

	auto core_ptr = std::make_unique<ball_simulator::BallSimulatorCore>();
	ball_simulator::BallSimulatorCore &core = *core_ptr;
	core.config.default_restitution = 0.0f;
	core.config.default_friction = 0.35f;
	core.config.rolling_friction_coeff = 0.15f;
	core.config.use_resting_contact_to_sleep = true;
	core.config.resting_to_sleeping_frame_threshold = 20;
	core.config.resting_movement_epsilon = 0.1f;

	ball_simulator::SimulateParams sp{};
	sp.ball_mass = 0.43f;
	sp.ball_radius = 11.0f;
	sp.initial_position = ball_simulator::Vec3(0.0f, 11.05f, 0.0f);
	sp.initial_direction = ball_simulator::Vec3(0.0f, 0.0f, -1.0f);
	sp.init_speed_cms = 120.0f;
	sp.simulation_steps = 240;
	sp.step_interval = 1.0f / 60.0f;

	CHECK(core.simulate_ball_physics(&world, sp));
	const ball_simulator::BallSnapshot &last = core.snapshot_at(core.snapshot_count() - 1);
	CHECK(last.speed < 5.0f);
	CHECK(last.resting_frame_count >= 1);
}

TEST_CASE("[BallSimulator] Box collider and target velocity solver") {
	ball_simulator::PrimitiveCollisionWorld world;
	world.add_plane(1, 1u, ball_simulator::Vec3(0.0f, 0.0f, 0.0f), ball_simulator::Vec3::up(), false, 0.0f, 0.0f);
	world.add_box(2, 1u, ball_simulator::Vec3(0.0f, 50.0f, -500.0f), ball_simulator::Vec3::right(), ball_simulator::Vec3::up(), ball_simulator::Vec3(0.0f, 0.0f, 1.0f), ball_simulator::Vec3(300.0f, 50.0f, 10.0f), true, 0.2f, 0.5f);

	auto core_ptr = std::make_unique<ball_simulator::BallSimulatorCore>();
	ball_simulator::BallSimulatorCore &core = *core_ptr;
	core.config.base_gravity = 980.0f;
	core.config.linear_damping = 0.02f;
	core.config.angular_damping = 0.05f;
	core.config.spin_magnus_weight = 0.005f;
	core.config.default_restitution = 0.72f;
	core.config.default_friction = 0.25f;

	ball_simulator::SimulateParams low_shot{};
	low_shot.ball_mass = 0.058f;
	low_shot.ball_radius = 3.3f;
	low_shot.initial_position = ball_simulator::Vec3(0.0f, 40.0f, 0.0f);
	low_shot.initial_direction = ball_simulator::Vec3(0.0f, 0.0f, -1.0f);
	low_shot.init_speed_cms = 2000.0f;
	low_shot.simulation_steps = 60;
	low_shot.step_interval = 1.0f / 60.0f;
	CHECK(core.simulate_ball_physics(&world, low_shot));

	ball_simulator::BallBounce hit{};
	int32_t snap_idx = -1;
	CHECK(core.find_next_bounce_by_time(0.0f, hit, snap_idx, false));
	CHECK(hit.hit.collider_id == 2);

	ball_simulator::Vec3 solved_dir = ball_simulator::Vec3::forward();
	float actual_cms = 0.0f;
	float t_target = 0.0f;
	const bool solved = core.solve_best_velocity_to_target(
			solved_dir, actual_cms, t_target,
			ball_simulator::Vec3(0.0f, 110.0f, 0.0f),
			ball_simulator::Vec3(150.0f, 5.0f, -1800.0f),
			12.0f, 3.3f,
			ball_simulator::Vec3(-1.0f, 0.0f, 0.0f), 60.0f, true,
			2200.0f, true, 0.0f, false, 120, 24);
	CHECK(solved);
	CHECK(t_target > 0.2f);
	CHECK(t_target < 3.0f);
}

TEST_CASE("[BallSimulator] Re-simulate mid-flight and interpolation") {
	ball_simulator::PrimitiveCollisionWorld world;
	world.add_plane(1, 1u, ball_simulator::Vec3(0.0f, 0.0f, 0.0f), ball_simulator::Vec3::up(), false, 0.0f, 0.0f);

	auto core_ptr = std::make_unique<ball_simulator::BallSimulatorCore>();
	ball_simulator::BallSimulatorCore &core = *core_ptr;
	ball_simulator::SimulateParams sp{};
	sp.ball_mass = 0.058f;
	sp.ball_radius = 3.3f;
	sp.initial_position = ball_simulator::Vec3(0.0f, 120.0f, 0.0f);
	sp.initial_direction = ball_simulator::Vec3(0.0f, 0.2f, -1.0f).get_safe_normal();
	sp.init_speed_cms = 1600.0f;
	sp.simulation_steps = 60;
	sp.step_interval = 1.0f / 60.0f;

	CHECK(core.simulate_ball_physics(&world, sp));
	ball_simulator::ReSimulateParams rp{};
	rp.playback_time = 0.25f;
	rp.direction = ball_simulator::Vec3(0.0f, 0.35f, 1.0f).get_safe_normal();
	rp.speed = 1800.0f;
	rp.spin_axis = ball_simulator::Vec3(1.0f, 0.0f, 0.0f);
	rp.spin_speed = 40.0f;
	rp.step_count = 40;
	CHECK(core.re_simulate_at_time(&world, rp));

	ball_simulator::Vec3 pos, dir, ang;
	ball_simulator::Quat rot;
	float spd = 0.0f;
	CHECK(core.get_ball_properties_at_time(0.35f, pos, rot, dir, spd, ang));
	CHECK(dir.z > 0.5f);
}

TEST_CASE("[BallSimulator] Native Godot SimulationBall and BallSimulatorComponent3D integration") {
	CHECK(ClassDB::class_exists("BallSimParams"));
	CHECK(ClassDB::class_exists("BallSnapshot"));
	CHECK(ClassDB::class_exists("BallBounce"));
	CHECK(ClassDB::class_exists("BallSimTargetResult"));
	CHECK(ClassDB::class_exists("BallSimulatorComponent3D"));
	CHECK(ClassDB::class_exists("SimulationBall"));
	CHECK(SimulationBall::is_backend_available());

	SimulationBall *ball = memnew(SimulationBall);
	CHECK(ball->has_native_backend());
	CHECK(ball->get_backend_name() == "BallSimulatorComponent3D");

	ball->set_ball_radius(3.3);
	ball->set_use_physics_world(false);
	BallSimulatorComponent3D *comp = ball->get_component();
	REQUIRE(comp != nullptr);
	comp->add_plane_collider(500, 1, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0), true, 0.75, 0.25);

	Ref<BallSimParams> params;
	params.instantiate();
	params->set_simsteps(120);
	params->set_steps_per_second(60);
	params->set_mass(0.058);
	params->set_initial_position(Vector3(0.0, 1.2, 0.0));
	params->set_initial_direction(Vector3(0.0, -0.25, -1.0).normalized());
	params->set_initial_speed(72.0);
	params->set_initial_spin_axis(Vector3(-1.0, 0.0, 0.0));
	params->set_initial_spin_speed(600.0);

	CHECK(ball->simulate(params, true));
	CHECK(ball->get_ball_state() == "Playing");
	CHECK(ball->get_ball_snapshots().size() == 120);
	CHECK(ball->get_all_bounces().size() >= 1);

	Ref<BallBounce> first_bounce = ball->find_next_ball_bounce(true);
	REQUIRE(first_bounce.is_valid());
	CHECK(first_bounce->get_valid());
	CHECK(first_bounce->get_collider_id() == 500);
	CHECK(first_bounce->get_bounced_direction().y > 0.0);

	ball->advance_playback(0.25);
	CHECK(ball->get_playback_time() > 0.24);
	CHECK(ball->get_current_playback_position().z < -1.0);

	memdelete(ball);
}

} // namespace TestBallSimulator
