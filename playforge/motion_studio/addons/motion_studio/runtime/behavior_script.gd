@tool
class_name MotionBehaviorScript
extends RefCounted

# Havok Animation Studio (HAS) 2015.1 hkbScriptGenerator Native GDScript Adapter.
# Subclasses in res://scripts/*.gd implement custom callbacks matching Havok's
# onActivate, onPreUpdate, onGenerate, onHandleEvent, and onDeactivate lifecycle.

func on_activate(_actor, _state_id: String) -> void:
	pass

func on_pre_update(_actor, _state_id: String, _dt: float) -> void:
	pass

func on_generate(_actor, _state_id: String, _dt: float) -> void:
	pass

func on_handle_event(_actor, _state_id: String, _event_name: String) -> bool:
	return false

func on_deactivate(_actor, _state_id: String) -> void:
	pass

func get_var(actor, id: String, fallback = null):
	if actor != null and actor.has_method("get_variable"):
		return actor.get_variable(id, fallback)
	return fallback

func set_var(actor, id: String, value) -> bool:
	if actor != null and actor.has_method("set_variable"):
		return actor.set_variable(id, value)
	return false

func fire_event(actor, event_name: String) -> void:
	if actor != null and event_name != "" and actor.has_method("raise_live_event"):
		actor.raise_live_event(event_name)

func log_script(actor, msg: String) -> void:
	if actor == null or not ("script_logs" in actor):
		return
	var entry := "[%04d %s] %s" % [int(actor.get("tick")), str(actor.get("state")), msg]
	actor.script_logs.append(entry)
	if actor.script_logs.size() > 80:
		actor.script_logs.pop_front()

func set_dock_target(actor, target_xf: Transform3D) -> void:
	if actor != null and actor.has_method("set_dock_target"):
		actor.set_dock_target(target_xf)

func clear_dock_target(actor) -> void:
	if actor != null and actor.has_method("clear_dock_target"):
		actor.clear_dock_target()

func apply_hit_reaction(actor, hit_bone_name: String, world_impulse: Vector3, strength: float = 1.0) -> bool:
	if actor != null and ("modifier" in actor) and is_instance_valid(actor.modifier) and actor.modifier.has_method("apply_hit_reaction"):
		return actor.modifier.apply_hit_reaction(hit_bone_name, world_impulse, strength)
	return false

func raycast_world(actor, from_pos: Vector3, to_pos: Vector3, mask: int = 1) -> Dictionary:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3) or not actor3.is_inside_tree():
		return {}
	var world3d := actor3.get_world_3d()
	if world3d == null or world3d.direct_space_state == null:
		return {}
	var exclude: Array[RID] = []
	if actor3 is CollisionObject3D:
		exclude.append((actor3 as CollisionObject3D).get_rid())
	var q := PhysicsRayQueryParameters3D.create(from_pos, to_pos, mask, exclude)
	return world3d.direct_space_state.intersect_ray(q)

func probe_surface_fan(actor, origin_offset: Vector3, forward_dir: Vector3, max_distance: float, fan_angles_deg: Array = [-30.0, -15.0, 0.0, 15.0, 30.0], mask: int = 1) -> Array:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3) or not actor3.is_inside_tree():
		return []
	var origin: Vector3 = actor3.global_position + origin_offset
	var base_dir := Vector3(forward_dir.x, 0.0, forward_dir.z)
	if base_dir.length_squared() < 0.0001:
		base_dir = -actor3.global_basis.z
		base_dir.y = 0.0
	base_dir = base_dir.normalized()
	var hits := []
	for raw_deg in fan_angles_deg:
		var deg := float(raw_deg)
		var dir := base_dir.rotated(Vector3.UP, deg_to_rad(deg))
		var h := raycast_world(actor3, origin, origin + dir * maxf(0.05, max_distance), mask)
		if not h.is_empty():
			hits.append({
				"position": h.position,
				"normal": h.normal,
				"distance": origin.distance_to(h.position),
				"angle_deg": deg,
				"collider": h.get("collider", null),
			})
	hits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.distance) < float(b.distance))
	return hits
