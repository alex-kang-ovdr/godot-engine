@tool
extends CharacterBody3D

# MotionStudio Character Controller with Havok Animation Studio (HAS) 2015.1 Runtime Parity
# + PIE Live Link auto-registration for multi-instance / multi-MotionStudio real-time debugging.

const Graph = preload("motion_graph.gd")
const NO_CONTACTS = {}
const NO_INPUTS = []
@export var graph: Dictionary = Graph.initial()
@export var jump_delay := 0.125
@export var jump_velocity := 5.0
@export var gravity := 19.2
@export var pelvis_compensation := 0.66
@export var character_debug_name := ""

var applied_revision := -1
var trace_enabled := false
var break_on_edge := ""
var paused := false
var origin := ""
var trace: Array = []
var trace_head := 0
var tick := 0
var trigger := ""
var pending_keys := {}
var last_result := []
var state_time := 0.0
var last_grounded := false
var playback: AnimationNodeStateMachinePlayback
var tree: AnimationTree
var pairs := {}
var mixers := {}
var selector_mixers := {}
var layer_mixers := {}
var time_scales := {}
var weights := {}
var custom_conditions: Callable
var modifier: SkeletonModifier3D
var flags := {}         # Bool view (100% backward compatible)
var variables := {}     # HAS 2015.1 typed variables (bool / int / float)
var fallback := ""

# HAS 2015.1 StateMachine Extended Runtime State
var previous_state := ""
var emitted_events: Array = []
var _fired_acyclic_triggers := {}
var _prev_clip_time := 0.0
var _active_transition := {}
var _transition_remaining := 0.0
var _delayed_choice := {}
var _live_instance_id := ""
var _live_event_override: Callable

# Native GDScript Behavior Script (hkbScriptGenerator parity)
var behavior_script: RefCounted = null
var behavior_script_path := ""
var behavior_script_enabled := true
var script_stats := {"activate": 0, "pre_update": 0, "generate": 0, "handle_event": 0, "deactivate": 0, "last_hook": "", "last_state": "", "last_error": ""}
var script_logs: Array = []
var _script_event_tick := -1
var _script_event_name := ""

func _reset_script_stats():
	script_stats = {"activate": 0, "pre_update": 0, "generate": 0, "handle_event": 0, "deactivate": 0, "last_hook": "", "last_state": "", "last_error": ""}
	script_logs.clear()
	_script_event_tick = -1
	_script_event_name = ""

func _reload_behavior_script():
	var spec: Dictionary = graph.get("script", {}) if graph.get("script") is Dictionary else {}
	var path: String = str(spec.get("path", "")).strip_edges()
	behavior_script_enabled = bool(spec.get("enabled", true))
	if path == "":
		behavior_script = null
		behavior_script_path = ""
		_reset_script_stats()
		return
	if not Graph.valid_script_path(path):
		behavior_script = null
		behavior_script_path = path
		script_stats.last_error = "Invalid script path: " + path
		return
	if not ResourceLoader.exists(path):
		behavior_script = null
		behavior_script_path = path
		script_stats.last_error = "Missing GDScript: " + path
		return
	var res = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
	if res == null or not res is Script or not res.can_instantiate():
		behavior_script = null
		behavior_script_path = path
		script_stats.last_error = "Failed to load GDScript: " + path
		return
	var inst = res.new()
	if not inst is RefCounted:
		behavior_script = null
		behavior_script_path = path
		script_stats.last_error = "Script must extend RefCounted / MotionBehaviorScript"
		return
	behavior_script = inst
	behavior_script_path = path
	script_stats.last_error = ""

func reload_behavior_script_live():
	_reset_script_stats()
	_reload_behavior_script()
	if running and state != "":
		_invoke_state_script("on_activate", state)

func _invoke_state_script(hook: String, target_state: String, arg = null):
	if not behavior_script_enabled or behavior_script == null or target_state == "":
		return
	var node_hooks: Dictionary = graph.nodes.get(target_state, {}).get("script", {})
	var method_name: String = str(node_hooks.get(hook, "")).strip_edges()
	if method_name == "":
		if behavior_script.has_method(hook):
			method_name = hook
		else:
			return
	if not behavior_script.has_method(method_name):
		script_stats.last_error = "Method missing: %s.%s" % [behavior_script_path.get_file(), method_name]
		return
	match hook:
		"on_activate":
			behavior_script.call(method_name, self, target_state)
			script_stats.activate = int(script_stats.activate) + 1
		"on_pre_update":
			behavior_script.call(method_name, self, target_state, float(arg) if arg != null else 0.0)
			script_stats.pre_update = int(script_stats.pre_update) + 1
		"on_generate":
			behavior_script.call(method_name, self, target_state, float(arg) if arg != null else 0.0)
			script_stats.generate = int(script_stats.generate) + 1
		"on_handle_event":
			behavior_script.call(method_name, self, target_state, str(arg) if arg != null else "")
			script_stats.handle_event = int(script_stats.handle_event) + 1
		"on_deactivate":
			behavior_script.call(method_name, self, target_state)
			script_stats.deactivate = int(script_stats.deactivate) + 1
	script_stats.last_hook = method_name
	script_stats.last_state = target_state
	script_stats.last_error = ""

func set_flag(id: String, enabled) -> bool:
	return set_variable(id, enabled)

func set_variable(id: String, value) -> bool:
	if not variables.has(id):
		if not graph.get("variables", {}).has(id):
			return false
	var spec: Dictionary = graph.get("variables", {}).get(id, {})
	var vtype: String = str(spec.get("type", Graph.infer_var_type(spec.get("value", value))))
	if not Graph.valid_var_value(value, vtype):
		return false
	var coerced = Graph.coerce_var_value(value, vtype)
	variables[id] = coerced
	flags[id] = bool(coerced)
	return true

func get_variable(id: String, default_val = null):
	if variables.has(id):
		return variables[id]
	return default_val

func raise_live_event(event_id: String):
	trigger = event_id
	origin = "LIVE"
	if running and state != "":
		_script_event_tick = tick
		_script_event_name = event_id
		_invoke_state_script("on_handle_event", state, event_id)
	if _live_event_override.is_valid():
		_live_event_override.call(event_id)

func clip_node(id: String) -> AnimationNodeAnimation:
	var clip := AnimationNodeAnimation.new()
	clip.animation = id
	return clip

func build_motion(id: String) -> AnimationRootNode:
	var data: Dictionary = graph.nodes[id]
	var base: AnimationRootNode = clip_node(id)
	var prefix := "parameters/" + id + "/"
	var has_layer := data.has("layer")
	var base_sub := "Base/" if has_layer else ""
	var pb: Dictionary = data.get("playback", {})
	var need_scale: bool = pb.has("clip_speed") or str(pb.get("speed_var", "")) != ""
	var scale_sub := "Inner/" if need_scale else ""

	if data.has("selector") and data.selector is Dictionary and not data.selector.get("clips", []).is_empty():
		var sel: Dictionary = data.selector
		var sclips: Array = sel.clips
		var sb := AnimationNodeBlendSpace1D.new()
		sb.blend_mode = AnimationNodeBlendSpace1D.BLEND_MODE_DISCRETE
		sb.min_space = 0.0
		sb.max_space = float(maxi(1, sclips.size() - 1))
		sb.sync_mode = AnimationNodeBlendSpace1D.SYNC_MODE_NONE
		for i in sclips.size():
			sb.add_blend_point(clip_node(str(sclips[i])), float(i), -1, str(sclips[i]))
		base = sb
		selector_mixers[id] = {
			"path": prefix + base_sub + scale_sub + "blend_position",
			"var_id": str(sel.get("var_id", "")),
			"clips": sclips.duplicate(),
		}
	elif data.has("blend"):
		var bdata: Dictionary = data.blend
		var sources: Array = bdata.clips
		var bmode: String = str(bdata.get("mode", "speed"))
		if bmode == "speed":
			var spd := AnimationNodeBlendSpace1D.new()
			spd.min_space = 0
			spd.max_space = 1
			spd.add_blend_point(clip_node(sources[0]), 0, -1, "Low")
			spd.add_blend_point(clip_node(sources[1]), 1, -1, "High")
			spd.sync_mode = AnimationNodeBlendSpace1D.SYNC_MODE_CYCLIC_MUTABLE
			base = spd
		elif bmode == "var_1d":
			var b1d := AnimationNodeBlendSpace1D.new()
			var min_x: float = float(bdata.get("min_x", 0.0))
			var max_x: float = float(bdata.get("max_x", 1.0))
			b1d.min_space = min_x
			b1d.max_space = max_x
			b1d.sync_mode = AnimationNodeBlendSpace1D.SYNC_MODE_CYCLIC_MUTABLE
			var cnt: int = sources.size()
			for i in cnt:
				var pos_x: float = lerpf(min_x, max_x, float(i) / maxf(1.0, float(cnt - 1)))
				b1d.add_blend_point(clip_node(str(sources[i])), pos_x, -1, str(sources[i]))
			base = b1d
		elif bmode == "var_2d":
			var b2d := AnimationNodeBlendSpace2D.new()
			var min_x: float = float(bdata.get("min_x", -1.0))
			var max_x: float = float(bdata.get("max_x", 1.0))
			var min_y: float = float(bdata.get("min_y", -1.0))
			var max_y: float = float(bdata.get("max_y", 1.0))
			b2d.min_space = Vector2(min_x, min_y)
			b2d.max_space = Vector2(max_x, max_y)
			b2d.add_blend_point(clip_node(id), Vector2((min_x + max_x) * 0.5, (min_y + max_y) * 0.5), -1, "Center")
			var pts := [Vector2(0.0, max_y), Vector2(max_x, 0.0), Vector2(0.0, min_y), Vector2(min_x, 0.0)]
			for i in 4:
				b2d.add_blend_point(clip_node(str(sources[i])), pts[i], -1, str(sources[i]))
			b2d.sync_mode = AnimationNodeBlendSpace2D.SYNC_MODE_CYCLIC_MUTABLE
			base = b2d
		else:
			var direction := AnimationNodeBlendSpace2D.new()
			direction.add_blend_point(clip_node(id), Vector2.ZERO, -1, "Center")
			var points := [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT]
			for i in 4:
				direction.add_blend_point(clip_node(sources[i]), points[i], -1, "Axis" + str(i))
			direction.sync_mode = AnimationNodeBlendSpace2D.SYNC_MODE_CYCLIC_MUTABLE
			base = direction
		mixers[id] = prefix + base_sub + scale_sub + "blend_position"

	if need_scale:
		var stree := AnimationNodeBlendTree.new()
		var tscale := AnimationNodeTimeScale.new()
		stree.add_node("Inner", base)
		stree.add_node("TimeScale", tscale)
		stree.connect_node("TimeScale", 0, "Inner")
		stree.connect_node("output", 0, "TimeScale")
		base = stree
		time_scales[id] = {
			"path": prefix + base_sub + "TimeScale/scale",
			"base_speed": float(pb.get("clip_speed", 1.0)),
			"speed_var": str(pb.get("speed_var", "")),
		}

	if not has_layer:
		return base
	var layer: Dictionary = data.layer
	var rigs := $Model.find_children("*", "Skeleton3D", true, false)
	if rigs.is_empty():
		return base
	var skeleton: Skeleton3D = rigs[0]
	var bone := skeleton.find_bone(layer.bone)
	if bone < 0:
		return base
	var blend: AnimationNode = AnimationNodeAdd2.new() if layer.additive else AnimationNodeBlend2.new()
	blend.filter_enabled = true
	var bones := [bone]
	while bones.size():
		var i: int = bones.pop_back()
		blend.set_filter_path(NodePath(str(get_path_to(skeleton)) + ":" + skeleton.get_bone_name(i)), true)
		for child in skeleton.get_bone_children(i):
			bones.append(child)
	var layers := AnimationNodeBlendTree.new()
	layers.add_node("Base", base)
	layers.add_node("Overlay", clip_node(layer.clip))
	layers.add_node("Mix", blend)
	layers.connect_node("Mix", 0, "Base")
	layers.connect_node("Mix", 1, "Overlay")
	layers.connect_node("output", 0, "Mix")
	var mix_param: String = prefix + "Mix/" + ("add_amount" if layer.additive else "blend_amount")
	layer_mixers[id] = {
		"path": mix_param,
		"weight": float(layer.get("weight", 0.0)),
		"weight_var": str(layer.get("weight_var", "")),
		"clip": str(layer.get("clip", "")),
		"current": float(layer.get("weight", 0.0)),
	}
	return layers

func frames_in_order() -> Array:
	return trace.slice(trace_head) + trace.slice(0, trace_head)

func inspect_frame(frame: Array) -> Dictionary:
	if frame.is_empty():
		return {}
	var tests := []
	Graph.evaluate(frame[1], frame[2], frame[3], tests)
	var p: Vector3 = frame[8]
	return {"tick": frame[0], "revision": frame[1].revision, "from": frame[2],
		"state": frame[4], "winner": frame[5], "keys": frame[6], "source": frame[7], "event": frame[3].event,
		"position": [p.x, p.y, p.z], "time": frame[9], "weights": frame[10], "conditions": tests,
		"contacts": frame[11], "travel": frame[12], "fallback": frame[13]}

func ready_to_play() -> bool:
	if graph.nodes.is_empty() or not graph.nodes.has(graph.start):
		return false
	for id in graph.nodes:
		if not $AnimationPlayer.has_animation(id):
			return false
	return true

func _choose_start_state() -> String:
	var mode_str: String = str(graph.get("start_mode", "default"))
	var ids: Array = graph.nodes.keys()
	if ids.is_empty():
		return ""
	if mode_str == "random":
		return str(ids[randi() % ids.size()])
	if mode_str == "sync":
		var svar: String = str(graph.get("sync_var", ""))
		if svar != "" and variables.has(svar):
			var idx: int = int(variables[svar])
			if idx >= 0 and idx < ids.size():
				return str(ids[idx])
	return graph.start if graph.nodes.has(graph.start) else str(ids[0])

func rebuild():
	if not tree:
		tree = AnimationTree.new()
		tree.process_physics_priority = -1
		add_child(tree)
		tree.anim_player = tree.get_path_to($AnimationPlayer)
		tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS
	tree.active = false
	for key in $AnimationPlayer.get_animation_list():
		if not graph.nodes.has(str(key)) and not "/" in key:
			$AnimationPlayer.get_animation_library("").remove_animation(key)
	var machine := AnimationNodeStateMachine.new()
	mixers.clear()
	selector_mixers.clear()
	layer_mixers.clear()
	time_scales.clear()
	for id in graph.nodes:
		machine.add_node(id, build_motion(id), Vector2(graph.nodes[id].x, graph.nodes[id].y))
	pairs.clear()
	for e in graph.edges.values():
		var sources: Array = graph.nodes.keys() if e.from == "*" else [e.from]
		for src in sources:
			if src == e.to and not e.get("allow_self", false):
				continue
			var pair: String = src + ":" + e.to
			if pairs.has(pair):
				continue
			var link := AnimationNodeStateMachineTransition.new()
			link.xfade_time = e.blend
			link.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED
			machine.add_transition(src, e.to, link)
			pairs[pair] = link
	tree.tree_root = machine
	for id in layer_mixers:
		var lm: Dictionary = layer_mixers[id]
		var w0: float = lm.weight
		if lm.weight_var != "" and variables.has(lm.weight_var):
			var raw = variables[lm.weight_var]
			w0 = (1.0 if raw else 0.0) if raw is bool else clampf(float(raw), 0.0, 1.0)
		lm.current = w0
		tree.set(lm.path, w0)
	for id in time_scales:
		var ts: Dictionary = time_scales[id]
		tree.set(ts.path, ts.base_speed)
	tree.active = true
	playback = tree.get("parameters/playback")
	if not graph.nodes.has(state):
		fallback = state
		state = _choose_start_state()
	playback.start(state, true)
	applied_revision = graph.revision
	state_time = 0.0
	_prev_clip_time = 0.0
	_fired_acyclic_triggers.clear()
	_reload_behavior_script()

# HAS 2015.1 Internal State Save / Restore (hkbBehaviorGraph::getInternalStateOfGraph / activateWithInternalState)
func get_internal_state() -> Dictionary:
	var clip_pos := 0.0
	if playback and playback.get_current_node() == state:
		clip_pos = playback.get_current_play_position()
	return {
		"state": state,
		"previous_state": previous_state,
		"state_time": state_time,
		"tick": tick,
		"variables": variables.duplicate(true),
		"flags": flags.duplicate(true),
		"transition_remaining": _transition_remaining,
		"active_transition": _active_transition.duplicate(true),
		"delayed_choice": _delayed_choice.duplicate(true),
		"fired_acyclic": _fired_acyclic_triggers.duplicate(true),
		"clip_pos": clip_pos,
		"position": [position.x, position.y, position.z],
		"yaw": rotation.y,
		"velocity": [velocity.x, velocity.y, velocity.z],
	}

func restore_internal_state(snap: Dictionary) -> bool:
	if snap.is_empty() or not snap.has("state"):
		return false
	var target_state: String = str(snap.state)
	if not graph.nodes.has(target_state):
		return false
	state = target_state
	previous_state = str(snap.get("previous_state", ""))
	state_time = float(snap.get("state_time", 0.0))
	tick = int(snap.get("tick", tick))
	if snap.get("variables") is Dictionary:
		variables = snap.variables.duplicate(true)
	if snap.get("flags") is Dictionary:
		flags = snap.flags.duplicate(true)
	_transition_remaining = float(snap.get("transition_remaining", 0.0))
	_active_transition = snap.get("active_transition", {}).duplicate(true)
	_delayed_choice = snap.get("delayed_choice", {}).duplicate(true)
	_fired_acyclic_triggers = snap.get("fired_acyclic", {}).duplicate(true)
	if snap.get("position") is Array and snap.position.size() == 3:
		position = Vector3(snap.position[0], snap.position[1], snap.position[2])
	if snap.has("yaw"):
		rotation.y = float(snap.yaw)
	if snap.get("velocity") is Array and snap.velocity.size() == 3:
		velocity = Vector3(snap.velocity[0], snap.velocity[1], snap.velocity[2])
	if playback:
		playback.start(state, true)
	return true

func stop():
	running = false
	if modifier:
		modifier.active = false
		modifier.capture = false
	paused = false
	if graph.revision != applied_revision:
		rebuild()
	inputs.clear()
	actions.clear()
	signals_now = {}
	_active_transition.clear()
	_delayed_choice.clear()
	_transition_remaining = 0.0
	if tree:
		tree.active = false
	$AnimationPlayer.play(graph.start)
	$AnimationPlayer.seek(0, true)
	$AnimationPlayer.pause()

@export var walk_speed := 2.0
@export var run_speed := 6.0
var running := false
var state := ""
var orbit := 0.0
var elevation := 0.18
var distance := 4.25
var inputs := {}
var actions := {}
var pushed := {}
var lifted := {}
var signals_now := {}
var options := {}

func default_keys() -> Dictionary:
	return Graph.BASIC

func keymap() -> Dictionary:
	return graph.controls if graph.has("controls") else default_keys()

func action_key(id: String) -> String:
	var keys: Array = keymap().get(id, [])
	return keys[0] if keys else ""

func controls_hint() -> String:
	var movement := ""
	for id in ["forward", "left", "back", "right"]:
		movement += action_key(id)
	return "%s 이동   %s 걷기\n%s 점프   우클릭 시점" % [movement, action_key("walk"), action_key("jump")]

func accepts_key(key: String) -> bool:
	for pair in keymap().values():
		if key in pair:
			return true
	for edge in graph.edges.values():
		if edge.get("key") == key:
			return true
	return false

func set_key(key: String, down: bool):
	if down:
		if not inputs.has(key):
			pending_keys["key:" + key] = true
		if not inputs.has(key) and key in keymap().get("jump", []):
			jump_requested = true
		inputs[key] = true
	else:
		inputs.erase(key)

func read_actions() -> Vector2:
	var previous := actions
	actions = {}
	pushed.clear()
	lifted.clear()
	var keys := keymap()
	for id in keys:
		for key in keys[id]:
			if inputs.has(key):
				actions[id] = true
				break
		if actions.has(id) and not previous.has(id):
			pushed[id] = true
		if previous.has(id) and not actions.has(id):
			lifted[id] = true
	if pushed.has("jump"):
		jump_requested = true
	return Vector2(float(actions.has("right")) - float(actions.has("left")), float(actions.has("back")) - float(actions.has("forward")))

func input_conditions(facts: Dictionary):
	facts.merge(pending_keys)
	pending_keys.clear()
	for id in actions:
		facts["held:" + id] = true
	for id in pushed:
		facts["pressed:" + id] = true
	for id in lifted:
		facts["released:" + id] = true
	signals_now = facts

func _notification(what):
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and not controlled:
		inputs.clear()
		pending_keys.clear()
		jump_requested = false

var controlled := false
var jump_requested := false
var jumping := false
var jump_time := 0.0
var launch_speed := 0.0
var jump_duration := 0.0
var heading := 0.0

func _ready():
	if not Engine.is_editor_hint() and not controlled and has_node("AnimationPlayer") and get_parent().has_node("FollowCamera") and ready_to_play():
		start.call_deferred()
	if not Engine.is_editor_hint() and not controlled:
		_register_pie_live_link.call_deferred()

func _exit_tree():
	if _live_instance_id != "":
		var hub = get_tree().root.get_node_or_null("MotionStudioLiveLink") if get_tree() else null
		if is_instance_valid(hub):
			hub.unregister_instance(_live_instance_id)
		_live_instance_id = ""

func _register_pie_live_link():
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	var link_script := load("res://runtime/pie_live_link.gd")
	if link_script:
		var display_name: String = character_debug_name if character_debug_name != "" else str(name)
		_live_instance_id = link_script.register_actor(get_tree(), self, display_name)

func _init_variables():
	flags.clear()
	variables.clear()
	for id in graph.get("variables", {}):
		var spec: Dictionary = graph.variables[id]
		var vtype: String = str(spec.get("type", Graph.infer_var_type(spec.value)))
		var coerced = Graph.coerce_var_value(spec.value, vtype)
		variables[id] = coerced
		flags[id] = bool(coerced)

func start():
	running = true
	_init_variables()
	fallback = ""
	previous_state = ""
	emitted_events.clear()
	_fired_acyclic_triggers.clear()
	_active_transition.clear()
	_delayed_choice.clear()
	_transition_remaining = 0.0
	orbit = 0
	elevation = 0.18
	pending_keys.clear()
	inputs.clear()
	actions.clear()
	signals_now = {}
	options = graph.get("settings", {})
	if options.has("yaw"):
		orbit = deg_to_rad(options.yaw)
		elevation = deg_to_rad(options.pitch)
		distance = options.range
		frame_camera()
	jumping = false
	jump_requested = false
	velocity = Vector3.ZERO
	state = _choose_start_state()
	tick = 0
	trace.clear()
	trace_head = 0
	trigger = ""
	last_result = []
	paused = false
	last_grounded = false
	$AnimationPlayer.stop()
	var needs_mirror: bool = graph.get("variables", {}).has("MirrorEnabled")
	if not needs_mirror:
		for nd in graph.nodes.values():
			if bool(nd.get("playback", {}).get("mirror", false)):
				needs_mirror = true
				break
	if graph.has("rig") or needs_mirror:
		var rigs_found := $Model.find_children("*", "Skeleton3D", true, false)
		if not rigs_found.is_empty():
			var rig: Skeleton3D = rigs_found[0]
			if not modifier:
				modifier = preload("pose_modifier.gd").new()
				rig.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
				rig.add_child(modifier)
			modifier.configure(self, graph.get("rig", {}))
	rebuild()
	_reset_script_stats()
	_reload_behavior_script()
	_invoke_state_script("on_activate", state)
	update_camera(1.0)

func _unhandled_input(event):
	if not running or controlled:
		return
	if event is InputEventKey and not event.echo:
		var key := OS.get_keycode_string(event.physical_keycode if event.physical_keycode else event.keycode)
		if accepts_key(key):
			set_key(key, event.pressed)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and accepts_key("RMB"):
		set_key("RMB", event.pressed)
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		orbit -= event.relative.x * 0.006
		elevation = clampf(elevation + event.relative.y * 0.005, -0.1, 1.15)
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(1.7, distance - 0.35)
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(9, distance + 0.35)

func _evaluate_clip_triggers(clip_len: float, delta: float):
	# HAS 2015.1 hkbClipGenerator::m_triggers (cyclic / acyclic / relative_to_end, Manual p.38)
	var node_def: Dictionary = graph.nodes.get(state, {})
	var trig_list: Array = node_def.get("triggers", [])
	if trig_list.is_empty() or clip_len <= 0.0001:
		return
	var anim: Animation = $AnimationPlayer.get_animation(state)
	var is_cyclic: bool = anim != null and anim.loop_mode != Animation.LOOP_NONE
	var cur_local := fmod(state_time, clip_len) if is_cyclic else minf(state_time, clip_len)
	var prev_local := fmod(maxf(0.0, state_time - delta), clip_len) if is_cyclic else maxf(0.0, state_time - delta)
	var wrapped: bool = is_cyclic and cur_local < prev_local
	for idx in trig_list.size():
		var t: Dictionary = trig_list[idx]
		var rel_end: bool = bool(t.get("relative_to_end", false))
		var acyclic: bool = bool(t.get("acyclic", false))
		var tkey := state + ":" + str(idx)
		if acyclic and _fired_acyclic_triggers.has(tkey):
			continue
		var target_t: float = maxf(0.0, clip_len - float(t.time)) if rel_end else float(t.time)
		var crossed := false
		if acyclic:
			crossed = (state_time - delta) < target_t and state_time >= target_t
		elif wrapped:
			crossed = (target_t >= prev_local and target_t <= clip_len) or (target_t >= 0.0 and target_t <= cur_local)
		else:
			crossed = prev_local < target_t and cur_local >= target_t
		if crossed:
			var ev_name: String = str(t.event)
			if acyclic:
				_fired_acyclic_triggers[tkey] = true
			emitted_events.append(ev_name)
			if trigger == "":
				trigger = ev_name

func _commit_state_transition(from_state: String, choice: Dictionary, already_blended: bool = false):
	var to_state: String = choice.to
	# Emit HAS exit / enter notify events (Manual p.47)
	var exit_ev: String = str(graph.nodes.get(from_state, {}).get("exit_event", ""))
	if exit_ev != "":
		emitted_events.append(exit_ev)
	var exit_sets: Dictionary = graph.nodes.get(from_state, {}).get("on_exit_set", {})
	for vk in exit_sets:
		set_variable(str(vk), exit_sets[vk])
	_invoke_state_script("on_deactivate", from_state)
	if from_state != to_state:
		previous_state = from_state
	state = to_state
	var enter_ev: String = str(graph.nodes.get(to_state, {}).get("enter_event", ""))
	if enter_ev != "":
		emitted_events.append(enter_ev)
	var enter_sets: Dictionary = graph.nodes.get(to_state, {}).get("on_enter_set", {})
	for vk in enter_sets:
		set_variable(str(vk), enter_sets[vk])
	_invoke_state_script("on_activate", to_state)
	# Sync variable update for START_STATE_MODE_SYNC
	var svar: String = str(graph.get("sync_var", ""))
	if svar != "" and variables.has(svar):
		var ids: Array = graph.nodes.keys()
		var idx: int = ids.find(to_state)
		if idx >= 0:
			set_variable(svar, idx)
	state_time = 0.0
	_prev_clip_time = 0.0
	_fired_acyclic_triggers.clear()
	if already_blended:
		_active_transition.clear()
		_transition_remaining = 0.0
		return
	_active_transition = choice.duplicate()
	_transition_remaining = float(choice.get("blend", 0.0))
	if from_state == to_state:
		var smode: String = str(choice.get("self_mode", "continue"))
		if smode == "reset" or smode == "blend":
			playback.start(state, true)
	else:
		var pair_key := from_state + ":" + to_state
		if pairs.has(pair_key):
			pairs[pair_key].xfade_time = float(choice.get("blend", 0.15))
		playback.travel(state)

func _step_has_state_machine(clip_len: float, delta: float, facts: Dictionary) -> Dictionary:
	# Shared HAS 2015.1 StateMachine step used by both character_controller.gd and locomotion.gd
	if behavior_script_enabled and behavior_script != null and state != "":
		var ev_str: String = str(facts.get("event", ""))
		if ev_str != "" and not (_script_event_tick == tick and _script_event_name == ev_str):
			_script_event_tick = tick
			_script_event_name = ev_str
			_invoke_state_script("on_handle_event", state, ev_str)
		_invoke_state_script("on_pre_update", state, delta)
		if trigger != "":
			facts["event"] = trigger
		for vid in flags:
			facts["flag:" + vid] = flags[vid]
		for vid in variables:
			facts["var:" + vid] = variables[vid]
	if _transition_remaining > 0.0:
		_transition_remaining = maxf(0.0, _transition_remaining - delta)
		if _transition_remaining <= 0.0:
			if not _delayed_choice.is_empty():
				var pending := _delayed_choice
				_delayed_choice = {}
				_commit_state_transition(state, pending, true)
			else:
				_active_transition.clear()

	var choice := {}
	var ret_ev: String = str(graph.get("return_prev_event", ""))
	if trigger != "" and (trigger == "__RETURN_PREV__" or (ret_ev != "" and trigger == ret_ev)) and previous_state != "" and graph.nodes.has(previous_state):
		var back_target := previous_state
		previous_state = ""
		choice = {"id": "__return_prev__", "to": back_target, "priority": 999, "blend": 0.15}
	else:
		choice = Graph.evaluate(graph, state, facts)

	if not choice.is_empty() and _transition_remaining > 0.0 and _active_transition.get("uninterruptible", false):
		if int(choice.get("priority", 0)) <= int(_active_transition.get("priority", 0)):
			choice = {}

	if not choice.is_empty() and choice.get("abut_end", false):
		var remain := clip_len - state_time
		if remain > float(choice.get("blend", 0.15)) + delta:
			choice = {}

	var before := state
	if not choice.is_empty() and (choice.to != state or choice.get("allow_self", false)):
		if choice.get("delay_state_change", false) and float(choice.get("blend", 0.0)) > 0.0:
			if _delayed_choice.is_empty() or _delayed_choice.get("id", "") != choice.get("id", ""):
				_delayed_choice = choice
				_active_transition = choice.duplicate()
				_transition_remaining = float(choice.blend)
				var pair_key: String = before + ":" + str(choice.to)
				if pairs.has(pair_key):
					pairs[pair_key].xfade_time = float(choice.blend)
				playback.travel(choice.to)
		else:
			_delayed_choice.clear()
			_commit_state_transition(before, choice, false)
	_invoke_state_script("on_generate", state, delta)
	return choice

func _update_graph_parameters(delta: float, move_input: Vector2):
	var cur_weights := {}
	for id in mixers:
		var bdata: Dictionary = graph.nodes[id].get("blend", {})
		var mode: String = str(bdata.get("mode", "speed"))
		var spd := Vector2(velocity.x, velocity.z).length()
		if mode == "speed":
			var w := clampf((spd - walk_speed) / maxf(0.01, run_speed - walk_speed), 0, 1)
			tree.set(mixers[id], w)
			if id == state:
				cur_weights[str(bdata.clips[0])] = 1.0 - w
				cur_weights[str(bdata.clips[1])] = w
		elif mode == "var_1d":
			var px: String = str(bdata.get("param_x", ""))
			var min_x: float = float(bdata.get("min_x", 0.0))
			var max_x: float = float(bdata.get("max_x", 1.0))
			var val: float = clampf(float(variables.get(px, min_x)), min_x, max_x)
			tree.set(mixers[id], val)
			if id == state:
				var u := (val - min_x) / maxf(0.0001, max_x - min_x)
				var bclips: Array = bdata.clips
				var pos := u * float(bclips.size() - 1)
				var i0 := mini(bclips.size() - 1, floori(pos))
				var i1 := mini(bclips.size() - 1, i0 + 1)
				var frac := pos - float(i0)
				if i0 == i1:
					cur_weights[str(bclips[i0])] = 1.0
				else:
					cur_weights[str(bclips[i0])] = 1.0 - frac
					cur_weights[str(bclips[i1])] = frac
		elif mode == "var_2d":
			var px: String = str(bdata.get("param_x", ""))
			var py: String = str(bdata.get("param_y", ""))
			var vx: float = clampf(float(variables.get(px, 0.0)), float(bdata.get("min_x", -1.0)), float(bdata.get("max_x", 1.0)))
			var vy: float = clampf(float(variables.get(py, 0.0)), float(bdata.get("min_y", -1.0)), float(bdata.get("max_y", 1.0)))
			tree.set(mixers[id], Vector2(vx, vy))
			if id == state:
				var bclips: Array = bdata.clips
				cur_weights["center"] = clampf(1.0 - maxf(absf(vx), absf(vy)), 0.0, 1.0)
				cur_weights[str(bclips[0])] = maxf(0.0, vy)
				cur_weights[str(bclips[1])] = maxf(0.0, vx)
				cur_weights[str(bclips[2])] = maxf(0.0, -vy)
				cur_weights[str(bclips[3])] = maxf(0.0, -vx)
		else:
			var axis := move_input / maxf(1, absf(move_input.x) + absf(move_input.y))
			tree.set(mixers[id], axis)
			if id == state:
				cur_weights = {"center": 1 - absf(axis.x) - absf(axis.y), "forward": maxf(0, -axis.y), "right": maxf(0, axis.x), "back": maxf(0, axis.y), "left": maxf(0, -axis.x)}
	for id in selector_mixers:
		var smx: Dictionary = selector_mixers[id]
		var sclips: Array = smx.clips
		var raw_idx: int = int(variables.get(smx.var_id, 0))
		var idx: int = clampi(raw_idx, 0, maxi(0, sclips.size() - 1))
		tree.set(smx.path, float(idx))
		if id == state and not sclips.is_empty():
			cur_weights[str(sclips[idx])] = 1.0
	for id in layer_mixers:
		var lm: Dictionary = layer_mixers[id]
		var target_w: float = float(lm.weight)
		if lm.weight_var != "" and variables.has(lm.weight_var):
			var raw = variables[lm.weight_var]
			target_w = (1.0 if raw else 0.0) if raw is bool else clampf(float(raw), 0.0, 1.0)
		lm.current = move_toward(float(lm.current), target_w, delta * 6.0)
		tree.set(lm.path, lm.current)
		if id == state and lm.clip != "":
			cur_weights["layer:" + lm.clip] = lm.current
	for id in time_scales:
		var ts: Dictionary = time_scales[id]
		var s: float = float(ts.base_speed)
		if ts.speed_var != "" and variables.has(ts.speed_var):
			s *= clampf(float(variables[ts.speed_var]), 0.05, 5.0)
		tree.set(ts.path, s)
	weights = cur_weights

func _physics_process(delta):
	if not running or paused:
		return
	if applied_revision != graph.revision:
		rebuild()
	tick += 1
	state_time += delta
	emitted_events.clear()
	var clip_len: float = $AnimationPlayer.get_animation(state).length
	_evaluate_clip_triggers(clip_len, delta)

	var input := read_actions()
	var slow := actions.has("walk")
	orbit += (float(actions.has("turn_left")) - float(actions.has("turn_right"))) * 1.75 * delta
	var direction := Vector3(input.x, 0, input.y).normalized().rotated(Vector3.UP, orbit)
	var moving := direction.length_squared() > 0.01
	var requested_jump: bool = jump_requested and is_on_floor() and not jumping and graph.nodes[state].get("playback", {}).get("speed", -1) != 0
	if requested_jump:
		jumping = true
		jump_time = 0.0
	jump_requested = false
	var facts := {"always": true, "idle": not moving and not jumping, "walking": moving and slow and not jumping,
		"running": moving and not slow and not jumping, "jumping": jumping, "grounded": is_on_floor(),
		"airborne": not is_on_floor(), "landed": is_on_floor() and not last_grounded and tick > 2,
		"speed_above": Vector2(velocity.x, velocity.z).length(), "event": trigger,
		"finished": state_time >= clip_len, "__state_time": state_time}
	last_grounded = is_on_floor()
	for id in flags:
		facts["flag:" + id] = flags[id]
	for id in variables:
		facts["var:" + id] = variables[id]
	if custom_conditions.is_valid():
		var extra = custom_conditions.call(facts.duplicate())
		if extra is Dictionary:
			for k in extra:
				if k in Graph.CONDITIONS and extra[k] is bool and facts.get(k) is bool:
					facts[k] = extra[k]
	input_conditions(facts)

	var before := state
	var choice := _step_has_state_machine(clip_len, delta, facts)

	var motion: Dictionary = graph.nodes[state].get("playback", {})
	var speed_override: float = motion.get("speed", -1)
	if moving and speed_override != 0:
		heading = atan2(-direction.x, -direction.z)
		rotation.y = lerp_angle(rotation.y, heading, 1.0 - exp(-delta * 13))
	var target := direction * (walk_speed if slow else run_speed)
	if speed_override >= 0:
		target = (direction if moving else -global_basis.z) * speed_override
	velocity.x = move_toward(velocity.x, target.x, delta * 24)
	velocity.z = move_toward(velocity.z, target.z, delta * 24)
	if requested_jump or (before != state and motion.get("launch", 0) > 0 and is_on_floor()):
		jumping = true
		jump_time = 0
		launch_speed = motion.launch if motion.get("launch", 0) > 0 else jump_velocity
		jump_duration = $AnimationPlayer.get_animation(state).length if before != state else 0.0
	_update_graph_parameters(delta, input)
	trigger = ""
	if jumping:
		var previous := jump_time
		jump_time += delta
		if previous <= jump_delay and jump_time > jump_delay:
			velocity.y = launch_speed
		if jump_time > jump_delay + delta and is_on_floor() and jump_time >= jump_duration:
			jumping = false
	velocity.y -= gravity * delta
	move_and_slide()
	if jumping and not is_on_floor():
		$Model.position.y = -minf(pelvis_compensation, maxf(0.0, (jump_time - jump_delay) * (launch_speed - 0.5 * gravity * (jump_time - jump_delay))))
	else:
		$Model.position.y = move_toward($Model.position.y, 0.0, delta * 4)
	update_camera(delta)
	if trace_enabled:
		last_result = [tick, graph, before, facts, state, choice.get("id", ""), inputs.keys() if inputs else NO_INPUTS, origin, position, state_time, weights,
			modifier.contacts if modifier else NO_CONTACTS, get_position_delta().length(), fallback]
		if trace.size() < 600:
			trace.append(last_result)
		else:
			trace[trace_head] = last_result
			trace_head = (trace_head + 1) % 600
		if break_on_edge and inspect_frame(last_result).conditions.any(func(c): return c.id == break_on_edge and not c.passed):
			paused = true
			tree.active = false
	origin = ""
	fallback = ""

func frame_camera():
	var camera: Camera3D = get_parent().get_node("FollowCamera")
	var view: Dictionary = graph.settings
	camera.set_perspective(view.angle, view.near, view.far)
	var aim := global_position + Vector3.UP * float(view.height)
	var pitch := deg_to_rad(float(view.pitch))
	camera.global_position = aim + Vector3(0, sin(pitch), cos(pitch)).rotated(Vector3.UP, deg_to_rad(view.yaw)) * float(view.range)
	camera.look_at(aim, Vector3.UP)

func update_camera(delta: float):
	if bool(graph.get("first_person", false)) or bool(variables.get("FirstPerson", false)):
		var camera: Camera3D = get_parent().get_node("FollowCamera")
		var eye := global_position + Vector3.UP * 1.62 + (-global_basis.z) * 0.16
		var look_dir := (-global_basis.z).rotated(global_basis.x, clampf(-elevation * 0.5, -0.6, 0.6))
		camera.global_position = camera.global_position.lerp(eye, 1.0 - exp(-delta * 18))
		camera.look_at(camera.global_position + look_dir * 4.0, Vector3.UP)
		return
	if options.get("fixed", 0):
		return
	var camera: Camera3D = get_parent().get_node("FollowCamera")
	var aim: Vector3 = global_position + Vector3.UP * (options.get("height", 1.16) + $Model.position.y * 0.75)
	var desired := aim + Vector3(0, sin(elevation), cos(elevation)).rotated(Vector3.UP, orbit) * distance
	var query := PhysicsRayQueryParameters3D.create(aim, desired, 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		desired = hit.position + hit.normal * 0.12
	camera.global_position = camera.global_position.lerp(desired, 1.0 - exp(-delta * 14))
	if camera.global_position.distance_to(aim) > 0.001:
		camera.look_at(aim, Vector3.UP)
