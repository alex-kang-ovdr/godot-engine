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
