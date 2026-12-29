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
var _dir_blend_pos := {}
var selector_mixers := {}
var layer_mixers := {}
var time_scales := {}
var weights := {}
var custom_conditions: Callable
var modifier: SkeletonModifier3D
# Typed modifier stack (NM.*) from graph.modifiers.json; Kawaii chains stay in KawaiiPhysicsModifier.
const NmStack = preload("nm_modifier_stack.gd")
var nm_stack = NmStack.new()
var modifier_document: Dictionary = {}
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
var clip_pool := {}
var attachment_nodes := {}
var active_camera_shake: float = 0.0
var external_camera_override: bool = false
var active_particle_burst := {"name": "", "ttl": 0.0}
var last_payload_event := {}
var _modifier_timers := {}
var _delayed_mods := {}
var _extra_layer_mixers: Array = []
var last_transition_clip: String = ""
var dock_target: Transform3D = Transform3D.IDENTITY
var has_dock_target := false
var _dock_start_xf: Transform3D = Transform3D.IDENTITY
var _dock_active := false
var last_pose_match_clip := ""
var last_pose_match_costs: Dictionary = {}
var last_pose_match_yaw: float = NAN

func set_dock_target(target_xf: Transform3D) -> void:
	dock_target = target_xf
	has_dock_target = true

func clear_dock_target() -> void:
	has_dock_target = false
	_dock_active = false

func _score_clip_pose_match_aligned(skel: Skeleton3D, clip: Animation) -> Dictionary:
	if not is_instance_valid(skel) or clip == null:
		return {"cost": INF, "yaw": NAN}
	var rot_tracks := {}
	var anchor_bi := -1
	var phys_o = get("physical")
	if phys_o != null and "anchor_idx" in phys_o and int(phys_o.anchor_idx) >= 0:
		anchor_bi = int(phys_o.anchor_idx)
	for ti in clip.get_track_count():
		if clip.track_get_type(ti) != Animation.TYPE_ROTATION_3D:
			continue
		var tp := clip.track_get_path(ti)
		if tp.get_subname_count() == 0:
			continue
		var bname := str(tp.get_subname(0))
		var bi := skel.find_bone(bname)
		if bi < 0:
			continue
		rot_tracks[bi] = ti
		if anchor_bi < 0:
			var bl_anc := bname.to_lower()
			var p_idx := skel.get_bone_parent(bi)
			if "pelvis" in bl_anc or "hips" in bl_anc or p_idx < 0 or (p_idx >= 0 and skel.get_bone_name(p_idx).to_lower() == "root"):
				anchor_bi = bi
	var root_ancestors := {}
	var total := 0.0
	var matched := 0
	var opt_yaw: float = rotation.y
	if anchor_bi >= 0 and rot_tracks.has(anchor_bi):
		var ancestors: Array[int] = []
		var pa := skel.get_bone_parent(anchor_bi)
		while pa >= 0:
			ancestors.append(pa)
			var pan := skel.get_bone_name(pa).to_lower()
			if pan == "root" or skel.get_bone_parent(pa) < 0:
				root_ancestors[pa] = true
			pa = skel.get_bone_parent(pa)
		ancestors.reverse()
		var parent_clip_basis := Basis.IDENTITY
		for ai in ancestors:
			if rot_tracks.has(ai):
				parent_clip_basis = (parent_clip_basis * Basis(clip.rotation_track_interpolate(int(rot_tracks[ai]), 0.0).normalized())).orthonormalized()
			else:
				parent_clip_basis = (parent_clip_basis * skel.get_bone_rest(ai).basis.orthonormalized()).orthonormalized()
		var rel_actor_basis: Basis = (global_basis.inverse() * skel.global_basis * parent_clip_basis).orthonormalized()
		var q_clip_anc: Quaternion = clip.rotation_track_interpolate(int(rot_tracks[anchor_bi]), 0.0).normalized()
		var b_clip_actor: Basis = (rel_actor_basis * Basis(q_clip_anc)).orthonormalized()
		var b_cur_world: Basis = (skel.global_basis * skel.get_bone_global_pose(anchor_bi).basis).orthonormalized()
		var m: Basis = b_cur_world * b_clip_actor.transposed()
		var c_yaw: float = m.x.x + m.z.z
		var s_yaw: float = m.z.x - m.x.z
		opt_yaw = atan2(s_yaw, c_yaw) if (c_yaw * c_yaw + s_yaw * s_yaw) > 1e-6 else rotation.y
		var b_aligned: Basis = (Basis(Vector3.UP, opt_yaw) * b_clip_actor).orthonormalized()
		var q_res: Quaternion = (b_aligned.transposed() * b_cur_world).orthonormalized().get_rotation_quaternion()
		var anc_ang: float = 2.0 * acos(clampf(absf(q_res.w), 0.0, 1.0))
		var g_cur: Vector3 = (b_cur_world.transposed() * Vector3.UP).normalized()
		var g_clip: Vector3 = (b_clip_actor.transposed() * Vector3.UP).normalized()
		var up_ang: float = acos(clampf(g_cur.dot(g_clip), -1.0, 1.0))
		total += 12.0 * anc_ang * anc_ang + 8.0 * up_ang * up_ang
		matched += 1
	for bi_v in rot_tracks:
		var bi: int = int(bi_v)
		if bi == anchor_bi or root_ancestors.has(bi):
			continue
		var ti: int = int(rot_tracks[bi])
		var clip_q: Quaternion = clip.rotation_track_interpolate(ti, 0.0).normalized()
		var cur_q: Quaternion = skel.get_bone_pose_rotation(bi).normalized()
		var abs_dot := clampf(absf(cur_q.dot(clip_q)), 0.0, 1.0)
		var ang := 2.0 * acos(abs_dot)
		var bl := skel.get_bone_name(bi).to_lower()
		var w := 2.0 if ("spine" in bl or "ribcage" in bl or "chest" in bl or "thigh" in bl or "hip" in bl) else 1.0
		total += w * ang * ang
		matched += 1
	return {"cost": (INF if matched == 0 else total), "yaw": opt_yaw}

func _score_clip_pose_match(skel: Skeleton3D, clip: Animation) -> float:
	return float(_score_clip_pose_match_aligned(skel, clip).get("cost", INF))

func _step_docking_warp(clip_len: float) -> bool:
	if not _dock_active or not has_dock_target:
		return false
	var params: Dictionary = graph.nodes.get(state, {}).get("generator", {}).get("params", {})
	var u_start := float(params.get("u_start", 0.0))
	var u_end := maxf(u_start + 0.001, float(params.get("u_end", 0.65)))
	var xz_start := float(params.get("xz_start", u_start))
	var xz_end := maxf(xz_start + 0.001, float(params.get("xz_end", u_end)))
	var y_start := float(params.get("y_start", u_start))
	var y_end := maxf(y_start + 0.001, float(params.get("y_end", u_end)))
	var warp_y := bool(params.get("warp_y", false))
	var warp_rot := bool(params.get("warp_rotation", true))
	var no_collision := bool(params.get("no_collision", warp_y))
	var anim_span_fwd := float(params.get("anim_span_fwd", 0.0))
	var anim_span_y := float(params.get("anim_span_y", 0.0))
	var lock_xz_end := float(params.get("lock_xz_end", 0.22))
	var lock_y_start := float(params.get("lock_y_start", 0.18))
	var lock_y_end := float(params.get("lock_y_end", 0.42))
	var rot_end := float(params.get("rot_end", xz_end))
	var u := clampf(state_time / maxf(0.01, clip_len), 0.0, 1.0)
	var t_xz := smoothstep(xz_start, xz_end, u)
	var t_y := smoothstep(y_start, y_end, u)
	var use_anchored := warp_y and (anim_span_fwd > 0.001 or anim_span_y > 0.001)
	var desired_pos: Vector3
	if use_anchored:
		var target_fwd := -dock_target.basis.z
		target_fwd.y = 0.0
		target_fwd = target_fwd.normalized() if target_fwd.length_squared() > 0.0001 else Vector3.FORWARD
		var anim_pos := dock_target.origin - target_fwd * (anim_span_fwd * (1.0 - t_xz)) - Vector3.UP * (anim_span_y * (1.0 - t_y))
		var anim_start := dock_target.origin - target_fwd * anim_span_fwd - Vector3.UP * anim_span_y
		var start_err := _dock_start_xf.origin - anim_start
		var c_xz := smoothstep(0.0, maxf(0.02, lock_xz_end), u)
		var c_y := smoothstep(lock_y_start, maxf(lock_y_start + 0.02, lock_y_end), u)
		desired_pos = Vector3(
			anim_pos.x + start_err.x * (1.0 - c_xz),
			anim_pos.y + start_err.y * (1.0 - c_y),
			anim_pos.z + start_err.z * (1.0 - c_xz)
		)
	else:
		desired_pos = Vector3(
			lerpf(_dock_start_xf.origin.x, dock_target.origin.x, t_xz),
			lerpf(_dock_start_xf.origin.y, dock_target.origin.y, t_y) if warp_y else global_position.y,
			lerpf(_dock_start_xf.origin.z, dock_target.origin.z, t_xz)
		)
	var delta_move := desired_pos - global_position
	if no_collision:
		global_position = desired_pos
	elif delta_move.length_squared() > 0.0000001:
		move_and_collide(delta_move)
	if warp_rot:
		var t_rot := smoothstep(0.0, maxf(0.02, rot_end), u) if use_anchored else t_xz
		var start_yaw := _dock_start_xf.basis.get_euler().y
		var target_yaw := dock_target.basis.get_euler().y
		rotation.y = lerp_angle(start_yaw, target_yaw, t_rot)
	return true

# Native GDScript Behavior Script (hkbScriptGenerator parity)
var behavior_script: RefCounted = null
var behavior_script_path := ""
var behavior_script_enabled := true
var script_stats := {"activate": 0, "pre_update": 0, "generate": 0, "handle_event": 0, "deactivate": 0, "last_hook": "", "last_state": "", "last_error": ""}
var script_logs: Array = []
var _script_event_tick := -1
var _script_event_name := ""
var _script_event_handled := false

func _clear_trigger():
	trigger = ""
	_script_event_handled = false
	_script_event_name = ""

func _reset_script_stats():
	script_stats = {"activate": 0, "pre_update": 0, "generate": 0, "handle_event": 0, "deactivate": 0, "last_hook": "", "last_state": "", "last_error": ""}
	script_logs.clear()
	_script_event_tick = -1
	_script_event_name = ""
	_script_event_handled = false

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
	_script_event_handled = false
	if running and state != "":
		_script_event_handled = true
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
			var center_id := str(bdata.get("center_clip", id))
			direction.add_blend_point(clip_node(center_id), Vector2.ZERO, -1, "Center")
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

	if not has_layer and not (data.has("layers") and data.layers is Array and not data.layers.is_empty()) and not (data.has("generator") and data.generator is Dictionary):
		return base
	var rigs := $Model.find_children("*", "Skeleton3D", true, false)
	if data.has("generator") and data.generator is Dictionary and not data.has("blend") and not data.has("selector"):
		var gen: Dictionary = data.generator
		var gclips: Array = gen.get("clips", [])
		if gclips.size() >= 2:
			var gb := AnimationNodeBlendSpace1D.new()
			gb.min_space = 0.0
			gb.max_space = float(gclips.size() - 1)
			gb.sync_mode = AnimationNodeBlendSpace1D.SYNC_MODE_NONE if str(gen.get("kind", "")) == "sequence" else AnimationNodeBlendSpace1D.SYNC_MODE_CYCLIC_MUTABLE
			for gi in gclips.size():
				var gcn := str(gclips[gi])
				if $AnimationPlayer.has_animation(gcn):
					gb.add_blend_point(clip_node(gcn), float(gi), -1, gcn)
			if gb.get_blend_point_count() > 0:
				base = gb
				mixers[id] = prefix + base_sub + scale_sub + "blend_position"

	if has_layer and not rigs.is_empty():
		var skeleton: Skeleton3D = rigs[0]
		var layer: Dictionary = data.layer
		var has_explicit_bones: bool = layer.get("bones") is Array and not (layer.get("bones") as Array).is_empty()
		var bone := skeleton.find_bone(str(layer.get("bone", ""))) if str(layer.get("bone", "")) != "" else -1
		if bone >= 0 or has_explicit_bones:
			var blend: AnimationNode = AnimationNodeAdd2.new() if bool(layer.get("additive", false)) else AnimationNodeBlend2.new()
			var masked_bones := _apply_layer_bone_filter(blend, skeleton, layer)
			var layers := AnimationNodeBlendTree.new()
			layers.add_node("Base", base)
			layers.add_node("Overlay", clip_node(layer.clip))
			layers.add_node("Mix", blend)
			layers.connect_node("Mix", 0, "Base")
			layers.connect_node("Mix", 1, "Overlay")
			layers.connect_node("output", 0, "Mix")
			var mix_param: String = prefix + "Mix/" + ("add_amount" if bool(layer.get("additive", false)) else "blend_amount")
			layer_mixers[id] = {
				"path": mix_param,
				"weight": float(layer.get("weight", 0.0)),
				"weight_var": str(layer.get("weight_var", "")),
				"clip": str(layer.get("clip", "")),
				"current": float(layer.get("weight", 0.0)),
				"state_id": id,
				"masked_bones": masked_bones,
			}
			base = layers

	if data.has("layers") and data.layers is Array and not data.layers.is_empty() and not rigs.is_empty():
		var skel2: Skeleton3D = rigs[0]
		var cur_root: AnimationRootNode = base
		for li in data.layers.size():
			var ly: Dictionary = data.layers[li]
			var lclip := str(ly.get("clip", ""))
			if lclip == "" or not $AnimationPlayer.has_animation(lclip):
				continue
			var is_add := bool(ly.get("additive", false))
			var bl: AnimationNode = AnimationNodeAdd2.new() if is_add else AnimationNodeBlend2.new()
			var masked_bones2 := _apply_layer_bone_filter(bl, skel2, ly)
			var ltree := AnimationNodeBlendTree.new()
			ltree.add_node("Base", cur_root)
			ltree.add_node("Overlay", clip_node(lclip))
			ltree.add_node("Mix", bl)
			ltree.connect_node("Mix", 0, "Base")
			ltree.connect_node("Mix", 1, "Overlay")
			ltree.connect_node("output", 0, "Mix")
			# Shift existing nested parameter paths when wrapping inside ltree/Base
			var prefix_shifted := prefix + "Base/"
			var m_key := id
			if mixers.has(id):
				mixers[id] = str(mixers[id]).replace(prefix, prefix_shifted)
			if selector_mixers.has(id):
				selector_mixers[id]["path"] = str(selector_mixers[id]["path"]).replace(prefix, prefix_shifted)
			if time_scales.has(id):
				time_scales[id]["path"] = str(time_scales[id]["path"]).replace(prefix, prefix_shifted)
			if layer_mixers.has(id):
				layer_mixers[id]["path"] = str(layer_mixers[id]["path"]).replace(prefix, prefix_shifted)
			for em in _extra_layer_mixers:
				if str(em.get("state_id", "")) == id:
					em["path"] = str(em["path"]).replace(prefix, prefix_shifted)
			var param_p: String = prefix + "Mix/" + ("add_amount" if is_add else "blend_amount")
			_extra_layer_mixers.append({
				"state_id": m_key,
				"path": param_p,
				"weight": float(ly.get("weight", 1.0)),
				"weight_var": str(ly.get("weight_var", "")),
				"clip": lclip,
				"current": float(ly.get("weight", 1.0)),
				"masked_bones": masked_bones2,
			})
			cur_root = ltree
		base = cur_root
	return base

func _apply_layer_bone_filter(blend: AnimationNode, skeleton: Skeleton3D, layer_cfg: Dictionary) -> Array[String]:
	blend.filter_enabled = true
	var exclude_set := {}
	for ex in layer_cfg.get("exclude_bones", []):
		var exs := str(ex).strip_edges()
		if exs != "":
			exclude_set[exs] = true
	var skel_prefix := str(get_path_to(skeleton)) + ":"
	var enabled_names: Array[String] = []
	var explicit_bones = layer_cfg.get("bones", [])
	if explicit_bones is Array and not explicit_bones.is_empty():
		for raw_bn in explicit_bones:
			var bn := str(raw_bn).strip_edges()
			if bn == "" or exclude_set.has(bn):
				continue
			if skeleton.find_bone(bn) >= 0:
				blend.set_filter_path(NodePath(skel_prefix + bn), true)
				enabled_names.append(bn)
		return enabled_names
	var root_name := str(layer_cfg.get("bone", "")).strip_edges()
	var root_idx := skeleton.find_bone(root_name) if root_name != "" else 0
	if root_idx < 0:
		root_idx = 0
	var stack := [root_idx]
	while stack.size() > 0:
		var bi: int = stack.pop_back()
		var bn := skeleton.get_bone_name(bi)
		if exclude_set.has(bn):
			continue
		blend.set_filter_path(NodePath(skel_prefix + bn), true)
		enabled_names.append(bn)
		for ch in skeleton.get_bone_children(bi):
			stack.append(ch)
	return enabled_names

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

## Loads a modifier document (graph.modifiers.json v6 or flat kawaii_modifiers.json). Typed records go
## to nm_stack; Kawaii chains update an existing KawaiiPhysicsModifier. `states` are checked against
## the current graph's state names.
func load_modifier_document(doc: Dictionary) -> Dictionary:
	var known := {}
	for nd in graph.get("nodes", {}).values():
		known[str(nd.get("name", ""))] = true
	known.erase("")
	var parsed: Dictionary = nm_stack.load_document(doc, known, nm_context())
	if not parsed.ok:
		return parsed
	modifier_document = doc.duplicate(true)
	if not parsed.modifiers.is_empty():
		for k in _skeleton_modifier_nodes():
			k.set_modifiers(parsed.modifiers)
	_notify_modifier_state()
	return parsed

func modifier_state_name() -> String:
	return str(graph.get("nodes", {}).get(state, {}).get("name", state))

func _skeleton_modifier_nodes() -> Array:
	var out := []
	if not has_node("Model"):
		return out
	for n in get_node("Model").find_children("*", "SkeletonModifier3D", true, false):
		if n.has_method("set_modifier_state") and n.has_method("set_modifiers"):
			out.append(n)
	return out

func _kawaii_nodes() -> Array:
	return _skeleton_modifier_nodes()

func _notify_modifier_state() -> void:
	var name_now := modifier_state_name()
	nm_stack.set_modifier_state(name_now)
	for k in _skeleton_modifier_nodes():
		k.set_modifier_state(name_now)

## Context handed to typed modifiers. locomotion.gd adds the ragdoll bodies.
func nm_context() -> Dictionary:
	var rigs: Array = get_node("Model").find_children("*", "Skeleton3D", true, false) if has_node("Model") else []
	return {"actor": self, "skeleton": rigs[0] if not rigs.is_empty() else null, "bodies": {}, "simulating": false}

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
	_dir_blend_pos.clear()
	selector_mixers.clear()
	layer_mixers.clear()
	_extra_layer_mixers.clear()
	time_scales.clear()
	for id in graph.nodes:
		machine.add_node(id, build_motion(id), Vector2(graph.nodes[id].x, graph.nodes[id].y))
	pairs.clear()
	for e in graph.edges.values():
		var sources: Array = []
		if e.from == "*":
			for sid in graph.nodes.keys():
				if Graph.edge_can_ever_match_source(graph, e, str(sid)):
					sources.append(sid)
		else:
			sources = [e.from]
		for src in sources:
			if src == e.to:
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
	for lm2 in _extra_layer_mixers:
		var w2: float = float(lm2.weight)
		if lm2.weight_var != "" and variables.has(lm2.weight_var):
			var raw2 = variables[lm2.weight_var]
			w2 = (1.0 if raw2 else 0.0) if raw2 is bool else clampf(float(raw2), 0.0, 1.0)
		lm2.current = w2
		tree.set(lm2.path, w2)
	for id in time_scales:
		var ts: Dictionary = time_scales[id]
		tree.set(ts.path, ts.base_speed)
	tree.active = true
	playback = tree.get("parameters/playback")
	if not graph.nodes.has(state):
		fallback = state
		state = _choose_start_state()
	_notify_modifier_state()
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
	_notify_modifier_state()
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
		if modifier.has_method("clear_pose_blend"):
			modifier.clear_pose_blend()
	paused = false
	_dock_active = false
	has_dock_target = false
	if graph.revision != applied_revision:
		rebuild()
	inputs.clear()
	actions.clear()
	signals_now = {}
	_clear_trigger()
	_dir_blend_pos.clear()
	_active_transition.clear()
	_delayed_choice.clear()
	_transition_remaining = 0.0
	_clear_attachments()
	active_camera_shake = 0.0
	active_particle_burst = {"name": "", "ttl": 0.0}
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
var suppress_camera := false
var camera_midpoint_partner: Node3D = null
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
	var link_script := load("res://addons/motion_studio/runtime/pie_live_link.gd")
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
	_dock_active = false
	has_dock_target = false
	last_pose_match_clip = ""
	last_pose_match_costs.clear()
	velocity = Vector3.ZERO
	state = _choose_start_state()
	_notify_modifier_state()
	tick = 0
	trace.clear()
	trace_head = 0
	_clear_trigger()
	_dir_blend_pos.clear()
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
	if graph.has("rig") or needs_mirror or not graph.get("modifiers", []).is_empty():
		var rigs_found := $Model.find_children("*", "Skeleton3D", true, false)
		if not rigs_found.is_empty():
			var rig: Skeleton3D = rigs_found[0]
			if not modifier:
				modifier = preload("pose_modifier.gd").new()
				rig.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
				rig.add_child(modifier)
			modifier.configure(self, graph.get("rig", {}))
	_rebuild_attachments()
	if str(graph.get("active_anim_set", "")) != "":
		apply_animation_set(str(graph.active_anim_set))
	if str(graph.get("active_anim_bundle", "")) != "":
		apply_animation_bundle(str(graph.active_anim_bundle))
	_modifier_timers.clear()
	_delayed_mods.clear()
	active_camera_shake = 0.0
	active_particle_burst = {"name": "", "ttl": 0.0}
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
				_script_event_handled = false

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
	_notify_modifier_state()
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
	_modifier_timers.clear()
	_delayed_mods.clear()
	last_transition_clip = str(choice.get("transition_clip", ""))
	# PoseMatching Generator parity: choose lowest-error clip among N candidates or Front vs Back fallback
	var to_gen: Dictionary = graph.nodes.get(to_state, {}).get("generator", {})
	_dock_active = (str(to_gen.get("kind", "")) == "docking" and has_dock_target)
	if _dock_active:
		_dock_start_xf = global_transform
	last_pose_match_yaw = NAN
	if str(to_gen.get("kind", "")) == "pose_matching":
		var pm_clips: Array = to_gen.get("clips", [])
		if pm_clips.size() >= 2:
			var phys_o = get("physical")
			var in_rag: bool = phys_o != null and is_instance_valid(phys_o.get("anchor"))
			var use_angle: bool = in_rag or pm_clips.size() > 2 or bool(to_gen.get("params", {}).get("angle_match", false))
			var chosen_clip := ""
			var best_yaw := NAN
			last_pose_match_costs.clear()
			if use_angle and has_node("Model"):
				var skels := $Model.find_children("*", "Skeleton3D", true, false)
				var ap_pm: AnimationPlayer = get_node_or_null("AnimationPlayer") as AnimationPlayer
				if not skels.is_empty():
					var skel_pm: Skeleton3D = skels[0]
					var best_cost := INF
					for raw_c in pm_clips:
						var cn := str(raw_c)
						var anim_c: Animation = clip_pool.get(cn, null)
						if anim_c == null and is_instance_valid(ap_pm) and ap_pm.has_animation(cn):
							anim_c = ap_pm.get_animation(cn)
						var scored: Dictionary = _score_clip_pose_match_aligned(skel_pm, anim_c)
						var cost := float(scored.get("cost", INF))
						last_pose_match_costs[cn] = cost
						if cost < best_cost:
							best_cost = cost
							chosen_clip = cn
							best_yaw = float(scored.get("yaw", NAN))
			if chosen_clip == "":
				var face_up := false
				if in_rag:
					face_up = (phys_o.anchor.global_basis * phys_o.face_axis).y > 0.0
				elif bool(variables.get("PoseMatchBack", false)):
					face_up = true
				chosen_clip = str(pm_clips[1] if face_up else pm_clips[0])
			last_pose_match_clip = chosen_clip
			last_pose_match_yaw = best_yaw
			if clip_pool.has(chosen_clip):
				_apply_clip_overridden_safe({to_state: chosen_clip})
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
		if ev_str != "" and not (_script_event_handled and _script_event_name == ev_str):
			_script_event_handled = true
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
	if trigger != "":
		_apply_event_payload(trigger)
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
		var nd_gen: Dictionary = graph.nodes[id].get("generator", {})
		if graph.nodes[id].has("blend"):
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
				var target_axis := move_input / maxf(1, absf(move_input.x) + absf(move_input.y))
				var prev_axis: Vector2 = _dir_blend_pos.get(id, target_axis)
				var axis := prev_axis.lerp(target_axis, 1.0 - exp(-delta * 10.0))
				_dir_blend_pos[id] = axis
				tree.set(mixers[id], axis)
				if id == state:
					cur_weights = {"center": 1 - absf(axis.x) - absf(axis.y), "forward": maxf(0, -axis.y), "right": maxf(0, axis.x), "back": maxf(0, axis.y), "left": maxf(0, -axis.x)}
		elif not nd_gen.is_empty():
			var gclips: Array = nd_gen.get("clips", [])
			if not gclips.is_empty():
				var pv: String = str(nd_gen.get("params", {}).get("param_var", ""))
				var pos_v := float(variables.get(pv, fmod(state_time * 0.8, float(gclips.size())))) if pv != "" else fmod(state_time * 0.8, float(gclips.size()))
				pos_v = clampf(pos_v, 0.0, float(maxi(0, gclips.size() - 1)))
				tree.set(mixers[id], pos_v)
				if id == state:
					var ci := mini(gclips.size() - 1, floori(pos_v))
					cur_weights[str(gclips[ci])] = 1.0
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
	for lm2 in _extra_layer_mixers:
		var tw2: float = float(lm2.weight)
		if lm2.weight_var != "" and variables.has(lm2.weight_var):
			var raw2 = variables[lm2.weight_var]
			tw2 = (1.0 if raw2 else 0.0) if raw2 is bool else clampf(float(raw2), 0.0, 1.0)
		lm2.current = move_toward(float(lm2.current), tw2, delta * 6.0)
		tree.set(lm2.path, lm2.current)
		if str(lm2.state_id) == state and str(lm2.clip) != "":
			cur_weights["layer:" + str(lm2.clip)] = lm2.current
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
	var can_jump_from_state: bool = graph.nodes[state].get("playback", {}).get("speed", -1) != 0 or graph.edges.values().any(func(e): return Graph.edge_can_ever_match_source(graph, e, state) and str(e.when) == "jumping")
	var requested_jump: bool = jump_requested and is_on_floor() and not jumping and can_jump_from_state
	if requested_jump:
		jumping = true
		jump_time = 0.0
	if is_on_floor() or tick > 2:
		jump_requested = false
	var facts := {"always": true, "idle": not moving and not jumping, "walking": moving and slow and not jumping,
		"running": moving and not slow and not jumping, "jumping": jumping, "grounded": is_on_floor(),
		"airborne": not is_on_floor(), "landed": is_on_floor() and not last_grounded and tick > 2,
		"speed_above": Vector2(velocity.x, velocity.z).length(), "event": trigger,
		"finished": state_time >= clip_len, "__state_time": state_time,
		"__norm_time": clampf(state_time / maxf(0.001, clip_len), 0.0, 1.0)}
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
	_evaluate_curves()
	_evaluate_modifiers(delta)
	_update_attachments(delta)
	var choice := _step_has_state_machine(clip_len, delta, facts)

	var motion: Dictionary = graph.nodes[state].get("playback", {})
	var speed_override: float = motion.get("speed", -1)
	if _dock_active and has_dock_target:
		_step_docking_warp(clip_len)
		velocity = Vector3.ZERO
	else:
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
	_clear_trigger()
	if not (_dock_active and has_dock_target):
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
	if active_camera_shake > 0.0:
		active_camera_shake = maxf(0.0, active_camera_shake - delta * 2.8)
	if float(active_particle_burst.get("ttl", 0.0)) > 0.0:
		active_particle_burst.ttl = maxf(0.0, float(active_particle_burst.ttl) - delta)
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
	if suppress_camera or external_camera_override:
		return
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
	var base_pos := (global_position + camera_midpoint_partner.global_position) * 0.5 if is_instance_valid(camera_midpoint_partner) else global_position
	var aim: Vector3 = base_pos + Vector3.UP * (options.get("height", 1.16) + $Model.position.y * 0.75)
	var desired := aim + Vector3(0, sin(elevation), cos(elevation)).rotated(Vector3.UP, orbit) * distance
	var query := PhysicsRayQueryParameters3D.create(aim, desired, 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		desired = hit.position + hit.normal * 0.12
	camera.global_position = camera.global_position.lerp(desired, 1.0 - exp(-delta * 14))
	if active_camera_shake > 0.005:
		camera.global_position += Vector3(sin(float(tick) * 1.9), cos(float(tick) * 2.3), 0.0) * minf(active_camera_shake, 1.0) * 0.08
	if camera.global_position.distance_to(aim) > 0.001:
		camera.look_at(aim, Vector3.UP)

# --- Extended HAS 2015.1 Attachments, AnimationSets/Bundles, Curves, Modifiers & EventPayloads ---

func _clear_attachments():
	for k in attachment_nodes:
		var rec: Dictionary = attachment_nodes[k]
		if is_instance_valid(rec.get("attach")):
			rec.attach.queue_free()
		if is_instance_valid(rec.get("detached")):
			rec.detached.queue_free()
	attachment_nodes.clear()

func _make_prop_visual(shape_name: String, asset_ref: String) -> Dictionary:
	var out := {"root": null, "anim_player": null}
	if asset_ref != "":
		if (asset_ref.ends_with(".scn") or asset_ref.ends_with(".tscn")) and ResourceLoader.exists(asset_ref):
			var direct_ps := ResourceLoader.load(asset_ref) as PackedScene
			if direct_ps:
				var direct_scene := direct_ps.instantiate()
				if direct_scene:
					var d_aps := direct_scene.find_children("*", "AnimationPlayer", true, false)
					if not d_aps.is_empty():
						out.anim_player = d_aps[0]
					out.root = direct_scene
					return out
		var scene: Node = null
		var cooked_model := "res://.cooked/Assets/%s/model.scn" % asset_ref
		if ResourceLoader.exists(cooked_model):
			var ps := ResourceLoader.load(cooked_model) as PackedScene
			if ps:
				scene = ps.instantiate()
		if scene == null:
			var glb_path := "res://.local-assets/%s/rig.glb" % asset_ref
			if FileAccess.file_exists(glb_path) and ResourceLoader.exists("res://addons/motion_studio/rig_import.gd"):
				var rig_imp = load("res://addons/motion_studio/rig_import.gd")
				if rig_imp and rig_imp.has_method("load_glb_prop_scene"):
					scene = rig_imp.load_glb_prop_scene(glb_path)
		if scene:
			var aps := scene.find_children("*", "AnimationPlayer", true, false)
			if not aps.is_empty():
				out.anim_player = aps[0]
			scene.scale = Vector3.ONE * 0.35
			out.root = scene
			return out
	var holder := Node3D.new()
	var mi := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	if shape_name == "gun" or shape_name == "discharger":
		var bm := BoxMesh.new()
		bm.size = Vector3(0.11, 0.14, 0.44)
		mi.mesh = bm
		mat.albedo_color = Color("5fe0b5")
		mat.metallic = 0.65
		mi.position = Vector3(0, 0, -0.18)
	elif shape_name == "shield":
		var cm := CylinderMesh.new()
		cm.top_radius = 0.28
		cm.bottom_radius = 0.28
		cm.height = 0.05
		mi.mesh = cm
		mat.albedo_color = Color("7b94b8")
		mi.rotation_degrees = Vector3(90, 0, 0)
	elif shape_name == "staff":
		var sm := CylinderMesh.new()
		sm.top_radius = 0.025
		sm.bottom_radius = 0.025
		sm.height = 1.45
		mi.mesh = sm
		mat.albedo_color = Color("b68250")
		mi.rotation_degrees = Vector3(90, 0, 0)
	elif shape_name == "scabbard":
		var scb := BoxMesh.new()
		scb.size = Vector3(0.055, 0.085, 0.72)
		mi.mesh = scb
		mat.albedo_color = Color("423127")
		mat.metallic = 0.25
		mat.roughness = 0.65
		mi.position = Vector3(0, 0, -0.32)
	elif shape_name == "box":
		var bx := BoxMesh.new()
		bx.size = Vector3(0.16, 0.16, 0.28)
		mi.mesh = bx
		mat.albedo_color = Color("5a4636")
		mat.metallic = 0.20
		mat.roughness = 0.70
	else:
		var blade := BoxMesh.new()
		blade.size = Vector3(0.035, 0.06, 0.78)
		mi.mesh = blade
		mat.albedo_color = Color("cfe4f8")
		mat.metallic = 0.85
		mi.position = Vector3(0, 0, -0.34)
	mi.material_override = mat
	holder.add_child(mi)
	out.root = holder
	return out

func _apply_attachment_mount(ba: BoneAttachment3D, mount: Node3D, skel: Skeleton3D, bone_name: String, off: Array, rot_d: Array, sc: float):
	if is_instance_valid(skel) and bone_name != "" and skel.find_bone(bone_name) >= 0:
		if ba.bone_name != bone_name:
			ba.bone_name = bone_name
	elif is_instance_valid(skel) and skel.get_bone_count() > 0 and ba.bone_name == "":
		ba.bone_name = skel.get_bone_name(0)
	if is_instance_valid(mount):
		mount.position = Vector3(float(off[0]), float(off[1]), float(off[2])) if off.size() >= 3 else Vector3.ZERO
		mount.rotation_degrees = Vector3(float(rot_d[0]), float(rot_d[1]), float(rot_d[2])) if rot_d.size() >= 3 else Vector3.ZERO
		mount.scale = Vector3.ONE * sc

func _rebuild_attachments():
	_clear_attachments()
	var defs: Dictionary = graph.get("attachments", {})
	if defs.is_empty():
		return
	var rigs := $Model.find_children("*", "Skeleton3D", true, false)
	if rigs.is_empty():
		return
	var skel: Skeleton3D = rigs[0]
	for aid in defs:
		var spec: Dictionary = defs[aid]
		var ba := BoneAttachment3D.new()
		ba.name = "Attach_" + str(aid)
		var mount := Node3D.new()
		mount.name = "Mount"
		skel.add_child(ba)
		ba.add_child(mount)
		var bname := str(spec.get("bone", ""))
		var off: Array = spec.get("offset", [0.0, 0.0, 0.0])
		var rot_d: Array = spec.get("rotation", [0.0, 0.0, 0.0])
		var sc: float = float(spec.get("scale", 1.0))
		_apply_attachment_mount(ba, mount, skel, bname, off, rot_d, sc)
		var pv := _make_prop_visual(str(spec.get("shape", "sword")), str(spec.get("asset", "")))
		if is_instance_valid(pv.root):
			mount.add_child(pv.root)
		attachment_nodes[aid] = {
			"attach": ba,
			"mount": mount,
			"skeleton": skel,
			"detached": null,
			"anim_player": pv.anim_player,
			"spec": spec.duplicate(true),
			"is_detached": false,
			"active_state": true,
		}
	_update_attachments(0.0)

func _update_attachments(_delta: float):
	if attachment_nodes.is_empty():
		return
	var ev_low := trigger.to_lower()
	for aid in attachment_nodes:
		var rec: Dictionary = attachment_nodes[aid]
		var spec: Dictionary = rec.spec
		var ba: BoneAttachment3D = rec.attach
		var mount: Node3D = rec.get("mount")
		var skel: Skeleton3D = rec.get("skeleton")
		if not is_instance_valid(ba):
			continue
		var en_var := str(spec.get("enabled_var", ""))
		var active := true
		if en_var != "" and variables.has(en_var):
			active = bool(variables[en_var])
		var inactive_bone := str(spec.get("inactive_bone", ""))
		if not bool(rec.is_detached):
			if inactive_bone != "":
				ba.visible = true
				if active:
					_apply_attachment_mount(ba, mount, skel, str(spec.get("bone", "")), spec.get("offset", [0.0, 0.0, 0.0]), spec.get("rotation", [0.0, 0.0, 0.0]), float(spec.get("scale", 1.0)))
				else:
					_apply_attachment_mount(ba, mount, skel, inactive_bone, spec.get("inactive_offset", spec.get("offset", [0.0, 0.0, 0.0])), spec.get("inactive_rotation", spec.get("rotation", [0.0, 0.0, 0.0])), float(spec.get("inactive_scale", spec.get("scale", 1.0))))
			else:
				ba.visible = active
		rec.active_state = active
		if ev_low != "":
			if "attach" in ev_low and is_instance_valid(rec.get("detached")):
				rec.detached.queue_free()
				rec.detached = null
				rec.is_detached = false
				ba.visible = true
			elif ("fire" in ev_low or "shoot" in ev_low or "attack" in ev_low) and is_instance_valid(rec.get("anim_player")):
				var ap: AnimationPlayer = rec.anim_player
				var clip_to_play := str(spec.get("anim_clip", ""))
				if clip_to_play != "" and ap.has_animation(clip_to_play):
					ap.play(clip_to_play)
				elif not ap.get_animation_list().is_empty():
					ap.play(ap.get_animation_list()[0])
		if bool(spec.get("ragdoll_detach", false)) and not bool(rec.is_detached):
			var keep_att := bool(graph.nodes.get(state, {}).get("physics", {}).get("keep_attachments", false))
			if "detach" in ev_low or ((str(get("mode")) == "ragdoll" or state in ["Knockdown", "RigidRagdoll"]) and not keep_att):
				rec.is_detached = true
				var gx := ba.global_transform
				ba.visible = false
				var rb := RigidBody3D.new()
				rb.name = "Detached_" + str(aid)
				rb.global_transform = gx
				var cs := CollisionShape3D.new()
				var box := BoxShape3D.new()
				box.size = Vector3(0.15, 0.15, 0.55)
				cs.shape = box
				rb.add_child(cs)
				var pv := _make_prop_visual(str(spec.get("shape", "sword")), str(spec.get("asset", "")))
				if is_instance_valid(pv.root):
					rb.add_child(pv.root)
				if get_parent():
					get_parent().add_child(rb)
				rb.apply_central_impulse(Vector3(0.4, 1.5, -0.4))
				rec.detached = rb

func apply_animation_set(set_name: String) -> bool:
	var sets: Dictionary = graph.get("animation_sets", {})
	if not sets.has(set_name) or not (sets[set_name] is Dictionary):
		return false
	graph.active_anim_set = set_name
	return _apply_clip_override_map(sets[set_name])

func apply_animation_bundle(bundle_name: String) -> bool:
	var bundles: Dictionary = graph.get("animation_bundles", graph.get("anim_bundles", {}))
	if not bundles.has(bundle_name):
		return false
	var entry = bundles[bundle_name]
	graph.active_anim_bundle = bundle_name
	if entry is Dictionary:
		return _apply_clip_overridden_safe(entry)
	elif entry is Array:
		var mapping := {}
		for ck in entry:
			var s := str(ck)
			if graph.nodes.has(s) and clip_pool.has(s):
				mapping[s] = s
		return _apply_clip_overridden_safe(mapping) if not mapping.is_empty() else true
	return false

func _apply_clip_overridden_safe(mapping: Dictionary) -> bool:
	if mapping.is_empty():
		return false
	return _apply_clip_override_map(mapping)

func _apply_clip_override_map(mapping: Dictionary) -> bool:
	var ap: AnimationPlayer = get_node_or_null("AnimationPlayer") as AnimationPlayer
	if not is_instance_valid(ap) or clip_pool.is_empty():
		return false
	var lib := ap.get_animation_library("")
	if not lib:
		return false
	var changed := false
	for slot in mapping:
		if not graph.nodes.has(slot):
			continue
		var cname := str(mapping[slot])
		if clip_pool.has(cname):
			var cloned: Animation = clip_pool[cname].duplicate(true)
			var loop_b: bool = bool(graph.nodes[slot].get("playback", {}).get("loop", true))
			cloned.loop_mode = Animation.LOOP_LINEAR if loop_b else Animation.LOOP_NONE
			if lib.has_animation(slot):
				lib.remove_animation(slot)
			lib.add_animation(slot, cloned)
			changed = true
	if changed and running and tree:
		rebuild()
	return changed

func _evaluate_curves():
	var curves: Dictionary = graph.get("curves", {})
	for cid in curves:
		var c: Dictionary = curves[cid]
		var in_v := str(c.get("input_var", ""))
		var out_v := str(c.get("output_var", ""))
		var pts: Array = c.get("points", [])
		if in_v == "" or out_v == "" or pts.is_empty() or not variables.has(in_v):
			continue
		var x := float(variables[in_v])
		var y := float(pts[0][1])
		for i in pts.size() - 1:
			var x0 := float(pts[i][0])
			var y0 := float(pts[i][1])
			var x1 := float(pts[i + 1][0])
			var y1 := float(pts[i + 1][1])
			if x <= x0:
				y = y0
				break
			elif x <= x1:
				var u := (x - x0) / maxf(0.0001, x1 - x0)
				y = lerpf(y0, y1, u)
				break
			y = y1
		set_variable(out_v, y)

func _evaluate_modifiers(delta: float):
	var lists := [graph.get("modifiers", []), graph.nodes.get(state, {}).get("modifiers", [])]
	for mod_list in lists:
		for mi in mod_list.size():
			var m: Dictionary = mod_list[mi]
			var kind := str(m.get("kind", ""))
			var params: Dictionary = m.get("params", {})
			match kind:
				"timer":
					var tkey := state + ":" + str(mi)
					var dur_s := float(params.get("alarm_time", params.get("seconds", 2.0)))
					var elapsed_m := float(_modifier_timers.get(tkey, 0.0)) + delta
					_modifier_timers[tkey] = elapsed_m
					if elapsed_m >= dur_s:
						_modifier_timers[tkey] = 0.0
						var ev_out := str(params.get("event", ""))
						if ev_out != "":
							emitted_events.append(ev_out)
							if trigger == "":
								trigger = ev_out
								_script_event_handled = false
				"delayed":
					var dkey := state + ":d:" + str(mi)
					var delay_s := float(params.get("delay", 0.35))
					var cur_d := float(_delayed_mods.get(dkey, 0.0)) + delta
					_delayed_mods[dkey] = cur_d
					var out_v := str(params.get("var_id", ""))
					if cur_d >= delay_s and out_v != "":
						set_variable(out_v, params.get("value", true))
				"rotate_character":
					var spd_deg := float(params.get("speed_deg", params.get("angle_deg", variables.get("RotateSpeed", 0.0))))
					if absf(spd_deg) > 0.001:
						rotation.y += deg_to_rad(spd_deg) * delta
				"expression":
					var expr_str := str(params.get("expr", "")).strip_edges()
					if "->" in expr_str:
						var halves := expr_str.split("->", false, 2)
						if halves.size() == 2:
							var lhs := halves[0].strip_edges()
							var out_name := halves[1].strip_edges()
							for op_sym in ["<=", ">=", "==", "<", ">"]:
								if op_sym in lhs:
									var toks := lhs.split(op_sym, false, 2)
									if toks.size() == 2:
										var sv := toks[0].strip_edges()
										var rhs := float(toks[1].strip_edges())
										if variables.has(sv) and variables.has(out_name):
											var lv := float(variables[sv])
											var res := false
											match op_sym:
												"<=": res = lv <= rhs
												">=": res = lv >= rhs
												"==": res = absf(lv - rhs) < 0.001
												"<": res = lv < rhs
												">": res = lv > rhs
											set_variable(out_name, res)
									break
					else:
						var expr_var := str(params.get("var_id", ""))
						var scale_f := float(params.get("scale", 1.0))
						var src_v := str(params.get("source_var", ""))
						if expr_var != "" and src_v != "" and variables.has(src_v):
							set_variable(expr_var, float(variables[src_v]) * scale_f)

func _apply_event_payload(ev_name: String):
	var payloads: Dictionary = graph.get("event_payloads", {})
	if not payloads.has(ev_name):
		return
	var p: Dictionary = payloads[ev_name]
	var kind := str(p.get("kind", "int"))
	last_payload_event = {"event": ev_name, "kind": kind, "value": p.get("value", 1.0), "tick": tick}
	match kind:
		"camera_shake":
			active_camera_shake = clampf(float(p.get("intensity", 0.5)), 0.0, 2.0)
		"particle":
			active_particle_burst = {"name": ev_name, "ttl": float(p.get("duration", 0.5))}
		"int", "real":
			var target_var := str(p.get("var_id", ""))
			if target_var != "" and variables.has(target_var):
				set_variable(target_var, p.get("value", 1.0))
