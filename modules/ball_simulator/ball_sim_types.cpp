#include "ball_sim_types.h"

#include "core/object/class_db.h"

#define BS_BIND_PROP(m_class, m_type, m_name)                                                      \
	ClassDB::bind_method(D_METHOD("set_" #m_name, #m_name), &m_class::set_##m_name);               \
	ClassDB::bind_method(D_METHOD("get_" #m_name), &m_class::get_##m_name);                        \
	ADD_PROPERTY(PropertyInfo(m_type, #m_name), "set_" #m_name, "get_" #m_name);

Ref<BallSimParams> BallSimParams::duplicate_params() const {
	Ref<BallSimParams> copy;
	copy.instantiate();
	copy->simsteps = simsteps;
	copy->steps_per_second = steps_per_second;
	copy->mass = mass;
	copy->inertia_scale = inertia_scale;
	copy->initial_position = initial_position;
	copy->initial_rotation = initial_rotation;
	copy->initial_speed = initial_speed;
	copy->initial_direction = initial_direction;
	copy->initial_spin_speed = initial_spin_speed;
	copy->initial_spin_axis = initial_spin_axis;
	copy->forward_space_spin_axis = forward_space_spin_axis;
	copy->base_gravity = base_gravity;
	copy->enable_gravity_falloff = enable_gravity_falloff;
	copy->min_falloff_gravity = min_falloff_gravity;
	copy->gravity_falloff_start_height = gravity_falloff_start_height;
	copy->gravity_falloff_end_height = gravity_falloff_end_height;
	copy->damping_linear = damping_linear;
	copy->damping_angular = damping_angular;
	copy->restitution = restitution;
	copy->friction = friction;
	copy->rolling_friction = rolling_friction;
	copy->spin_magnus_weight = spin_magnus_weight;
	copy->min_spin_for_magnus = min_spin_for_magnus;
	copy->min_speed_for_magnus = min_speed_for_magnus;
	copy->max_speed_for_magnus = max_speed_for_magnus;
	return copy;
}

void BallSimParams::_bind_methods() {
	BS_BIND_PROP(BallSimParams, Variant::INT, simsteps);
	BS_BIND_PROP(BallSimParams, Variant::INT, steps_per_second);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, mass);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, inertia_scale);

	BS_BIND_PROP(BallSimParams, Variant::VECTOR3, initial_position);
	BS_BIND_PROP(BallSimParams, Variant::QUATERNION, initial_rotation);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, initial_speed);
	BS_BIND_PROP(BallSimParams, Variant::VECTOR3, initial_direction);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, initial_spin_speed);
	BS_BIND_PROP(BallSimParams, Variant::VECTOR3, initial_spin_axis);
	BS_BIND_PROP(BallSimParams, Variant::BOOL, forward_space_spin_axis);

	BS_BIND_PROP(BallSimParams, Variant::FLOAT, base_gravity);
	BS_BIND_PROP(BallSimParams, Variant::BOOL, enable_gravity_falloff);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, min_falloff_gravity);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, gravity_falloff_start_height);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, gravity_falloff_end_height);

	BS_BIND_PROP(BallSimParams, Variant::FLOAT, damping_linear);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, damping_angular);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, restitution);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, friction);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, rolling_friction);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, spin_magnus_weight);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, min_spin_for_magnus);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, min_speed_for_magnus);
	BS_BIND_PROP(BallSimParams, Variant::FLOAT, max_speed_for_magnus);

	ClassDB::bind_method(D_METHOD("duplicate_params"), &BallSimParams::duplicate_params);
}

void BallSnapshot::_bind_methods() {
	BS_BIND_PROP(BallSnapshot, Variant::INT, snapshot_index);
	BS_BIND_PROP(BallSnapshot, Variant::FLOAT, playback_time);
	BS_BIND_PROP(BallSnapshot, Variant::VECTOR3, position);
	BS_BIND_PROP(BallSnapshot, Variant::QUATERNION, rotation);
	BS_BIND_PROP(BallSnapshot, Variant::VECTOR3, direction);
	BS_BIND_PROP(BallSnapshot, Variant::FLOAT, speed);
	BS_BIND_PROP(BallSnapshot, Variant::INT, hit_count);
	BS_BIND_PROP(BallSnapshot, Variant::INT, resting_frame_count);
	BS_BIND_PROP(BallSnapshot, Variant::VECTOR3, spin_axis);
	BS_BIND_PROP(BallSnapshot, Variant::FLOAT, spin_speed);

	ClassDB::bind_method(D_METHOD("get_cframe"), &BallSnapshot::get_cframe);
}

void BallBounce::_bind_methods() {
	BS_BIND_PROP(BallBounce, Variant::BOOL, valid);
	BS_BIND_PROP(BallBounce, Variant::INT, snapshot_index);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, bounced_time);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, time_to_after_hit);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, remaining_delta_time);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, direction);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, speed);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, spin_speed);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, angular_velocity);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, bounced_direction);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, bounced_speed);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, bounced_spin);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, bounced_angular_velocity);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, bounced_position);
	BS_BIND_PROP(BallBounce, Variant::QUATERNION, bounced_rotation);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, start_pos);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, impact_point);
	BS_BIND_PROP(BallBounce, Variant::VECTOR3, impact_normal);
	BS_BIND_PROP(BallBounce, Variant::INT, collider_id);
	BS_BIND_PROP(BallBounce, Variant::BOOL, is_bounced_hit);
	BS_BIND_PROP(BallBounce, Variant::BOOL, is_sliding_hit);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, v_rel);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, normal_impulse_magnitude);
	BS_BIND_PROP(BallBounce, Variant::FLOAT, angular_delta_size);

	ClassDB::bind_method(D_METHOD("get_cframe"), &BallBounce::get_cframe);
}

void BallSimTargetResult::_bind_methods() {
	BS_BIND_PROP(BallSimTargetResult, Variant::BOOL, solved);
	BS_BIND_PROP(BallSimTargetResult, Variant::FLOAT, actual_speed);
	BS_BIND_PROP(BallSimTargetResult, Variant::VECTOR3, direction);
	BS_BIND_PROP(BallSimTargetResult, Variant::FLOAT, target_reached_time);
}

#undef BS_BIND_PROP
