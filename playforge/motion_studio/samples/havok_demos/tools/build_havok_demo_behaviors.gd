@tool
extends SceneTree

# Reconstructs Havok Animation Studio / Animation Tool (HAS/HAT) 2015.1 Hero, Ninja,
# and Soldier Behavior Graphs as playable, editable MotionStudio History files:
#   res://Maps/History/Hero.json
#   res://Maps/History/Ninja.json
#   res://Maps/History/Soldier.json
#
# Run with:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../playforge/motion_studio -s res://tools/build_havok_demo_behaviors.gd

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")

var _step_err := ""

func _do(builder: Builder, history: History, world: Node3D, tool_id: String, args: Dictionary) -> bool:
	history.append(tool_id, args, "MCP", 0.0)
	var ok := true
	match tool_id:
		"floor": builder.add_floor(world)
		"lighting": builder.add_light(world)
		"camera": builder.add_camera(world)
		"character": ok = builder.add_actor(world, str(args.asset))
		"graph": ok = builder.edit_graph(args)
		"bind": ok = builder.bind_motion(str(args.slot), str(args.clip))
		"speed":
			if is_instance_valid(builder.actor):
				builder.actor.run_speed = float(args.value)
		_: ok = false
	if not ok:
		_step_err = "FAIL [%s] %s -> %s" % [tool_id, JSON.stringify(args), builder.error]
		push_error(_step_err)
		return false
	return true

func _g(builder: Builder, history: History, world: Node3D, args: Dictionary) -> bool:
	return _do(builder, history, world, "graph", args)

func _add_state(builder: Builder, history: History, world: Node3D, id: String, name: String, clip: String, x: float, y: float, group := "", loop := true, speed := -1.0, launch := 0.0) -> bool:
	if not _g(builder, history, world, {"op": "state", "id": id, "name": name, "x": x, "y": y}):
		return false
	if is_instance_valid(builder.actor) and builder.actor.uses_physics():
		if not loop or speed >= 0.0 or launch > 0.0:
			var pmode: String = "motion" if loop else "once"
			var spd: float = speed if speed >= 0.0 else 0.0
			if not _g(builder, history, world, {"op": "physics", "id": id, "mode": pmode, "speed": spd, "launch": launch, "gravity": 9.8}):
				return false
	elif not _g(builder, history, world, {"op": "playback", "id": id, "loop": loop, "speed": speed, "launch": launch}):
		return false
	if not _do(builder, history, world, "bind", {"slot": id, "clip": clip}):
		return false
	if group != "":
		if not _g(builder, history, world, {"op": "state_group", "id": id, "group": group}):
			return false
	return true

func _add_link(builder: Builder, history: History, world: Node3D, id: String, from_s: String, to_s: String, when: String, priority: int, blend: float, value: float = 0.0, opts: Dictionary = {}) -> bool:
	var a := {"op": "link", "id": id, "from": from_s, "to": to_s, "when": when, "priority": priority, "blend": blend, "value": value}
	for k in opts:
		a[k] = opts[k]
	return _g(builder, history, world, a)

func _save_doc(file_name: String, history: History, label_txt: String, color_hex: String) -> bool:
	history.configure({"label": label_txt, "color": color_hex, "seconds": 1.2})
	var target_dir := ProjectSettings.globalize_path(History.DIR)
	DirAccess.make_dir_recursive_absolute(target_dir)
	var out_path := target_dir.path_join(file_name)
	var encoded := JSON.stringify(history.document(), "  ", false, true)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write: " + out_path)
		return false
	f.store_string(encoded)
	f.close()
	# Round-trip validate with MapHistory.read_file
	var h2 := History.new()
	var err := h2.read_file(file_name)
	if err != "":
		push_error("History validation failed for " + file_name + ": " + err)
		return false
	print("SAVED & VALIDATED ", file_name, " steps=", h2.steps.size(), " bytes=", encoded.to_utf8_buffer().size())
	return true

func _build_hero() -> bool:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	for t in [["floor", {}], ["lighting", {}], ["camera", {}], ["character", {"asset": "Hero"}], ["graph", {"op": "clear"}]]:
		if not _do(b, h, w, t[0], t[1]):
			w.free(); return false

	# HAS Hero variables (3rdPersonActionAdventure subset)
	var vars := [
		{"id": "WalkSpeed", "name": "WalkSpeed (m/s)", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0},
		{"id": "WalkDirection", "name": "WalkDirection (deg)", "type": "float", "value": 0.0, "min": -180.0, "max": 180.0},
		{"id": "WeaponDrawn", "name": "WeaponDrawn (UpperLayer)", "type": "bool", "value": false},
		{"id": "WeaponType", "name": "WeaponType (0:None 1:Sword)", "type": "int", "value": 1, "min": 0, "max": 2},
		{"id": "AttackDirection", "name": "AttackDir (0:Fwd 1:R 2:L)", "type": "int", "value": 0, "min": 0, "max": 2},
		{"id": "IsRightFootForward", "name": "IsRightFootForward", "type": "bool", "value": false},
		{"id": "CoverCrouched", "name": "CoverCrouched", "type": "bool", "value": true},
		{"id": "LookYaw", "name": "LookYaw (deg)", "type": "float", "value": 0.0, "min": -60.0, "max": 60.0},
		{"id": "LookPitch", "name": "LookPitch (deg)", "type": "float", "value": 0.0, "min": -35.0, "max": 35.0},
		{"id": "SpeedMode", "name": "SpeedMode", "type": "int", "value": 1, "min": 0, "max": 2},
	]
	for v in vars:
		var va := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): va.min = v.min
		if v.has("max"): va.max = v.max
		if not _g(b, h, w, va): w.free(); return false

	_g(b, h, w, {"op": "sm_config", "start_mode": "default", "return_prev_event": "ReturnPrev"})
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_behavior.gd", "enabled": true})
	_g(b, h, w, {"op": "rig", "left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85, "look_bone": "Head", "aim_x_var": "LookYaw", "aim_y_var": "LookPitch", "aim_weight": 0.9, "aim_max_yaw": 60.0, "aim_max_pitch": 35.0})

	# States across 5 HAS Sub-SM groups: Locomotion, Jump, Parkour, Cover, WeaponLayer
	var states := [
		["Idle", "Idle", "Idle", 80, 180, "Locomotion", true, 0.0, 0.0],
		["IdleToWalk", "Idle to Walk", "IdleToWalk", 290, 80, "Locomotion", false, 1.5, 0.0],
		["Walk", "Walking (1D Blend)", "Walk", 500, 80, "Locomotion", true, -1.0, 0.0],
		["IdleToRun", "Idle to Run", "IdleToRun", 290, 220, "Locomotion", false, 3.8, 0.0],
		["Run", "Running", "Run", 500, 220, "Locomotion", true, -1.0, 0.0],
		["SpeedBlend", "Locomotion Blend (1D)", "Run", 500, 10, "Locomotion", true, 0.0, 0.0],
		["Strafe", "Strafe (2D Blend)", "StrafeForward", 500, 360, "Locomotion", true, -1.0, 0.0],
		["Turn180", "Turn 180", "Turn180", 720, 220, "Locomotion", false, 1.0, 0.0],
		# Auxiliary clip sources for 2D Strafe & Attack selector
		["StrafeForward", "Strafe Fwd Clip", "StrafeForward", 720, 360, "Locomotion", true, -1.0, 0.0],
		["StrafeRight", "Strafe Right Clip", "StrafeRight", 940, 360, "Locomotion", true, -1.0, 0.0],
		["StrafeBack", "Strafe Back Clip", "StrafeBack", 720, 480, "Locomotion", true, -1.0, 0.0],
		["StrafeLeft", "Strafe Left Clip", "StrafeLeft", 940, 480, "Locomotion", true, -1.0, 0.0],
		# Jump SM
		["JumpSpot", "Jump On Spot", "JumpSpot", 80, 520, "Jump", false, 1.8, 4.8],
		["RunJump", "Run Jump", "RunJump", 290, 520, "Jump", false, 4.8, 5.4],
		["Falling", "Falling", "Falling", 500, 520, "Jump", true, -1.0, 0.0],
		["LandStop", "Land Stop", "LandStop", 290, 650, "Jump", false, 0.0, 0.0],
		["LandRun", "Land Run", "LandRun", 500, 650, "Jump", false, 4.5, 0.0],
		# Parkour SM (Vault / Climb / Leap)
		["VaultWall", "Vault Wall", "VaultWall", 960, 80, "Parkour", false, 2.5, 0.0],
		["ClimbJumpUp", "Climb Jump Up", "ClimbJumpUp", 960, 200, "Parkour", false, 0.0, 3.0],
		["ClimbHang", "Hanging Ledge", "ClimbHang", 1180, 200, "Parkour", true, 0.0, 0.0],
		["ClimbUp", "Climb Up", "ClimbUp", 1400, 200, "Parkour", false, 0.0, 0.0],
		["DropDown", "Drop Down", "DropDown", 1180, 320, "Parkour", false, 0.0, 0.0],
		["Leap", "Leap Roll", "Leap", 1400, 80, "Parkour", false, 5.2, 3.2],
		# Cover SM
		["IntoCover", "Into Cover", "IntoCover", 960, 520, "Cover", false, 0.0, 0.0],
		["InCover", "In Cover (Blend)", "InCoverIdle", 1180, 520, "Cover", true, 0.0, 0.0],
		["InCoverWalk", "Cover Walk Clip", "InCoverWalk", 1400, 520, "Cover", true, 1.4, 0.0],
		["OutOfCover", "Out Of Cover", "OutOfCover", 1180, 650, "Cover", false, 0.0, 0.0],
		# WeaponLayer SM
		["IdleSword", "Idle Sword Pose", "IdleSword", 80, 790, "WeaponLayer", true, 0.0, 0.0],
		["SwordDraw", "Draw Sword", "SwordDraw", 290, 790, "WeaponLayer", false, 0.0, 0.0],
		["SwordSheath", "Sheath Sword", "SwordSheath", 500, 790, "WeaponLayer", false, 0.0, 0.0],
		["SwordAttack", "Sword Attack (Sel)", "SwordAttack0", 720, 790, "WeaponLayer", false, 0.5, 0.0],
		["SwordAttack90", "Attack Right Clip", "SwordAttack90", 940, 790, "WeaponLayer", false, 0.5, 0.0],
		["SwordAttack270", "Attack Left Clip", "SwordAttack270", 1160, 790, "WeaponLayer", false, 0.5, 0.0],
	]
	for st in states:
		if not _add_state(b, h, w, st[0], st[1], st[2], st[3], st[4], st[5], st[6], st[7], st[8]):
			w.free(); return false

	# Blends, Selector, Dynamic Upper-Body Weapon Layer, State Actions & Triggers
	_g(b, h, w, {"op": "blend", "id": "SpeedBlend", "mode": "var_1d", "param_x": "WalkSpeed", "min_x": 0.0, "max_x": 6.0, "clips": ["Idle", "Walk", "Run"]})
	_g(b, h, w, {"op": "blend", "id": "Walk", "mode": "speed", "clips": ["Walk", "Run"]})
	_g(b, h, w, {"op": "blend", "id": "Strafe", "mode": "direction", "clips": ["StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]})
	_g(b, h, w, {"op": "blend", "id": "InCover", "mode": "var_1d", "param_x": "WalkSpeed", "min_x": 0.0, "max_x": 2.5, "clips": ["InCover", "InCoverWalk"]})
	_g(b, h, w, {"op": "selector", "id": "SwordAttack", "var_id": "AttackDirection", "clips": ["SwordAttack", "SwordAttack90", "SwordAttack270"]})
	# Dynamic upper-body WeaponLayer driven by WeaponDrawn bool on Spine2!
	for sid in ["Idle", "Walk", "Run", "SpeedBlend"]:
		_g(b, h, w, {"op": "layer", "id": sid, "clip": "IdleSword", "bone": "Spine2", "weight": 0.0, "additive": false, "weight_var": "WeaponDrawn"})
	# State enter/exit actions & notify events + footstep clip triggers
	_g(b, h, w, {"op": "state_actions", "id": "SwordDraw", "on_enter_set": {"WeaponDrawn": true, "WeaponType": 1}})
	_g(b, h, w, {"op": "state_actions", "id": "SwordSheath", "on_enter_set": {"WeaponDrawn": false, "WeaponType": 0}})
	_g(b, h, w, {"op": "state_notify", "id": "SwordDraw", "enter_event": "WeaponToggle", "exit_event": "SwordDrawn"})
	_g(b, h, w, {"op": "state_notify", "id": "SwordSheath", "enter_event": "WeaponToggle", "exit_event": "SwordSheathed"})
	_g(b, h, w, {"op": "state_notify", "id": "IntoCover", "enter_event": "IntoCover"})
	_g(b, h, w, {"op": "state_notify", "id": "OutOfCover", "exit_event": "OutOfCover"})
	_g(b, h, w, {"op": "triggers", "id": "Walk", "items": [{"time": 0.25, "event": "FootDown", "relative_to_end": false, "acyclic": false}, {"time": 0.78, "event": "FootUp", "relative_to_end": false, "acyclic": false}]})
	_g(b, h, w, {"op": "triggers", "id": "Run", "items": [{"time": 0.16, "event": "FootDown", "relative_to_end": false, "acyclic": false}, {"time": 0.48, "event": "FootDown", "relative_to_end": false, "acyclic": false}]})
	_g(b, h, w, {"op": "playback", "id": "VaultWall", "loop": false, "speed": 2.5, "launch": 0.0, "mirror": true})
	# Native GDScript hook bindings (mirroring Hero/Scripts/hero*.lua)
	var hero_hooks := {
		"Idle": {"on_activate": "on_activate_idle", "on_pre_update": "on_update_idle"},
		"Walk": {"on_pre_update": "on_update_locomotion", "on_generate": "on_generate_locomotion"},
		"SpeedBlend": {"on_pre_update": "on_update_locomotion", "on_generate": "on_generate_locomotion"},
		"Run": {"on_pre_update": "on_update_running", "on_generate": "on_generate_locomotion"},
		"Strafe": {"on_pre_update": "on_update_strafing"},
		"IntoCover": {"on_activate": "on_activate_cover"},
		"InCover": {"on_pre_update": "on_update_in_cover", "on_deactivate": "on_deactivate_cover"},
		"OutOfCover": {"on_activate": "on_deactivate_cover"},
		"VaultWall": {"on_activate": "on_activate_vault"},
		"ClimbJumpUp": {"on_activate": "on_activate_climb"},
		"Falling": {"on_activate": "on_activate_falling"},
		"SwordDraw": {"on_activate": "on_activate_weapon_draw", "on_handle_event": "on_handle_weapon_event"},
		"SwordSheath": {"on_activate": "on_activate_weapon_sheath"},
		"SwordAttack": {"on_activate": "on_activate_attack"},
	}
	for sid in hero_hooks:
		var sa := {"op": "state_script", "id": sid}
		for hk in hero_hooks[sid]:
			sa[hk] = hero_hooks[sid][hk]
		_g(b, h, w, sa)

	# Transitions
	var links := [
		["IdleToWalk", "Idle", "Walk", "walking", 12, 0.16, 0.0, {}],
		["IdleStepWalkEv", "Idle", "IdleToWalk", "event", 28, 0.14, 0.0, {"event_name": "StartWalking"}],
		["IdleToWalkDone", "IdleToWalk", "Walk", "finished", 25, 0.14, 0.0, {}],
		["IdleToRun", "Idle", "Run", "running", 14, 0.14, 0.0, {}],
		["IdleStepRunEv", "Idle", "IdleToRun", "event", 29, 0.14, 0.0, {"event_name": "ToRunning"}],
		["IdleToRunDone", "IdleToRun", "Run", "finished", 25, 0.14, 0.0, {}],
		["StartRunningEv", "Idle", "SpeedBlend", "event", 30, 0.15, 0.0, {"event_name": "StartRunning"}],
		["WalkToRun", "Walk", "Run", "running", 14, 0.16, 0.0, {}],
		["RunToWalk", "Run", "Walk", "walking", 12, 0.18, 0.0, {}],
		["WalkToIdle", "Walk", "Idle", "idle", 10, 0.20, 0.0, {}],
		["RunToIdle", "Run", "Idle", "idle", 10, 0.22, 0.0, {}],
		["StopEv", "*", "Idle", "event", 45, 0.18, 0.0, {"event_name": "Stop"}],
		["SpeedRun", "Idle", "SpeedBlend", "var_gt:WalkSpeed", 16, 0.18, 0.25, {}],
		["SpeedStop", "SpeedBlend", "Idle", "var_lte:WalkSpeed", 15, 0.20, 0.15, {}],
		["Turn180Ev", "*", "Turn180", "event", 42, 0.12, 0.0, {"event_name": "Turn180"}],
		["TurnDone", "Turn180", "Run", "finished", 20, 0.15, 0.0, {"abut_end": true}],
		# Jump
		["SpotJump", "Idle", "JumpSpot", "jumping", 50, 0.08, 0.0, {}],
		["SpotJumpEv", "Idle", "JumpSpot", "event", 55, 0.08, 0.0, {"event_name": "Jump"}],
		["MoveJump", "Run", "RunJump", "jumping", 50, 0.08, 0.0, {}],
		["WalkJump", "Walk", "RunJump", "jumping", 50, 0.08, 0.0, {}],
		["SpotToFall", "JumpSpot", "Falling", "airborne", 30, 0.12, 0.0, {}],
		["RunToFall", "RunJump", "Falling", "finished", 30, 0.12, 0.0, {}],
		["FallLandStop", "Falling", "LandStop", "landed", 42, 0.10, 0.0, {}],
		["FallLandRun", "Falling", "LandRun", "grounded", 38, 0.10, 0.0, {}],
		["FallLandEv", "Falling", "LandStop", "event", 45, 0.10, 0.0, {"event_name": "Land"}],
		["LandToIdle", "LandStop", "Idle", "finished", 20, 0.15, 0.0, {}],
		["LandRunToRun", "LandRun", "Run", "finished", 20, 0.15, 0.0, {}],
		# Parkour & Cover
		["VaultEv", "*", "VaultWall", "event", 60, 0.12, 0.0, {"event_name": "Vault", "uninterruptible": true}],
		["VaultDone", "VaultWall", "Idle", "finished", 20, 0.15, 0.0, {}],
		["ClimbEv", "*", "ClimbJumpUp", "event", 60, 0.12, 0.0, {"event_name": "Climb"}],
		["ClimbGrab", "ClimbJumpUp", "ClimbHang", "finished", 25, 0.12, 0.0, {}],
		["ClimbUpEv", "ClimbHang", "ClimbUp", "event", 30, 0.15, 0.0, {"event_name": "Continue"}],
		["ClimbUpDone", "ClimbUp", "Idle", "finished", 20, 0.15, 0.0, {}],
		["DropEv", "ClimbHang", "DropDown", "event", 35, 0.12, 0.0, {"event_name": "DropDown"}],
		["DropDone", "DropDown", "Idle", "finished", 20, 0.15, 0.0, {}],
		["LeapEv", "*", "Leap", "event", 58, 0.12, 0.0, {"event_name": "Leap"}],
		["LeapDone", "Leap", "Idle", "finished", 20, 0.15, 0.0, {}],
		["IntoCoverEv", "*", "IntoCover", "event", 56, 0.15, 0.0, {"event_name": "IntoCover"}],
		["IntoCoverDone", "IntoCover", "InCover", "finished", 25, 0.15, 0.0, {}],
		["OutCoverEv", "InCover", "OutOfCover", "event", 56, 0.15, 0.0, {"event_name": "OutOfCover"}],
		["OutCoverDone", "OutOfCover", "Idle", "finished", 25, 0.15, 0.0, {}],
		# Weapon Layer
		["DrawSwordEv", "Idle", "SwordDraw", "event", 65, 0.12, 0.0, {"event_name": "WeaponToggle"}],
		["DrawDone", "SwordDraw", "IdleSword", "finished", 25, 0.15, 0.0, {}],
		["SheathEv", "IdleSword", "SwordSheath", "event", 65, 0.12, 0.0, {"event_name": "WeaponToggle"}],
		["SheathDone", "SwordSheath", "Idle", "finished", 25, 0.15, 0.0, {}],
		["AttackEv", "*", "SwordAttack", "event", 70, 0.10, 0.0, {"event_name": "Attack", "uninterruptible": true}],
		["AttackDone", "SwordAttack", "IdleSword", "finished", 25, 0.15, 0.0, {"abut_end": true}],
		["PlayStrafeEv", "*", "Strafe", "event", 48, 0.15, 0.0, {"event_name": "Strafe"}],
	]
	for ln in links:
		if not _add_link(b, h, w, ln[0], ln[1], ln[2], ln[3], ln[4], ln[5], ln[6], ln[7]):
			w.free(); return false

	if not _g(b, h, w, {"op": "start", "id": "Idle"}): w.free(); return false
	if not _do(b, h, w, "speed", {"value": 5.5}): w.free(); return false
	var ok := _save_doc("Hero.json", h, "Hero · 3rdPersonActionAdventure", "65ffcf")
	root.remove_child(w)
	w.free()
	return ok

func _build_ninja() -> bool:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	for t in [["floor", {}], ["lighting", {}], ["camera", {}], ["character", {"asset": "Ninja"}], ["graph", {"op": "clear"}]]:
		if not _do(b, h, w, t[0], t[1]):
			w.free(); return false

	var vars := [
		{"id": "isTouchingGround", "name": "isTouchingGround", "type": "bool", "value": true},
		{"id": "currentStateId", "name": "currentStateId", "type": "int", "value": 0, "min": 0, "max": 10},
		{"id": "waitTimeWhileIdle", "name": "waitTimeWhileIdle", "type": "float", "value": 0.0, "min": 0.0, "max": 5.0},
		{"id": "combatStance", "name": "combatStance", "type": "bool", "value": false},
		{"id": "MoveSpeed", "name": "MoveSpeed (m/s)", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0},
		{"id": "LookYaw", "name": "LookYaw (deg)", "type": "float", "value": 0.0, "min": -65.0, "max": 65.0},
		{"id": "LookPitch", "name": "LookPitch (deg)", "type": "float", "value": 0.0, "min": -35.0, "max": 35.0},
	]
	for v in vars:
		var va := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): va.min = v.min
		if v.has("max"): va.max = v.max
		if not _g(b, h, w, va): w.free(); return false

	_g(b, h, w, {"op": "sm_config", "start_mode": "default", "sync_var": "currentStateId", "return_prev_event": "ReturnPrev"})
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/ninja_behavior.gd", "enabled": true})
	_g(b, h, w, {"op": "rig", "left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine2", "height": 0.04, "weight": 0.85, "look_bone": "Bip01 Head", "aim_x_var": "LookYaw", "aim_y_var": "LookPitch", "aim_weight": 0.9, "aim_max_yaw": 65.0, "aim_max_pitch": 35.0})

	var states := [
		["Idle", "idle", "Idle", 80, 140, "Alive", true, 0.0, 0.0],
		["Walk", "walk", "Walk", 300, 60, "Alive", true, -1.0, 0.0],
		["Run", "run", "Run", 520, 140, "Alive", true, -1.0, 0.0],
		["RunBlend", "run (1D Blend)", "Run", 520, 10, "Alive", true, 0.0, 0.0],
		["Jump", "jump", "Jump", 300, 260, "Alive", false, -1.0, 5.2],
		["InAir", "inAir", "InAir", 520, 260, "Alive", true, -1.0, 0.0],
		["FightIdle", "fightIdle", "FightIdle", 80, 420, "Combat", true, 0.0, 0.0],
		["KickLeft", "kick left", "KickLeft", 300, 380, "Combat", false, 0.0, 0.0],
		["KickRight", "kick right", "KickRight", 300, 480, "Combat", false, 0.0, 0.0],
		["Knockdown", "down (Ragdoll)", "Knockdown", 760, 140, "RagdollGetup", false, 0.0, 0.0],
		["GetupFront", "getup front", "GetupFront", 760, 320, "RagdollGetup", false, 0.0, 0.0],
		["GetupBack", "getup back", "GetupBack", 980, 320, "RagdollGetup", false, 0.0, 0.0],
	]
	for st in states:
		if not _add_state(b, h, w, st[0], st[1], st[2], st[3], st[4], st[5], st[6], st[7], st[8]):
			w.free(); return false

	# Physics modes for Jump & Havok Getup.hkb Ragdoll/Recover loop!
	_g(b, h, w, {"op": "physics", "id": "Jump", "mode": "launch", "speed": 4.2, "launch": 5.2, "gravity": 18.0})
	_g(b, h, w, {"op": "physics", "id": "InAir", "mode": "fall", "speed": 4.2, "launch": 0.0, "gravity": 18.0})
	_g(b, h, w, {"op": "physics", "id": "Knockdown", "mode": "ragdoll", "speed": 0.0, "launch": 0.0, "gravity": 9.8, "friction": 0.7, "drive": 1.0, "damping": 2.0, "ccd": true})
	_g(b, h, w, {"op": "physics", "id": "GetupFront", "mode": "recover", "speed": 0.0, "launch": 0.0, "gravity": 9.8})
	_g(b, h, w, {"op": "physics", "id": "GetupBack", "mode": "recover", "speed": 0.0, "launch": 0.0, "gravity": 9.8})

	_g(b, h, w, {"op": "blend", "id": "RunBlend", "mode": "var_1d", "param_x": "MoveSpeed", "min_x": 0.0, "max_x": 6.0, "clips": ["Idle", "Walk", "Run"]})
	_g(b, h, w, {"op": "state_actions", "id": "Jump", "on_enter_set": {"isTouchingGround": false}})
	_g(b, h, w, {"op": "state_actions", "id": "Idle", "on_enter_set": {"isTouchingGround": true, "combatStance": false}})
	_g(b, h, w, {"op": "state_actions", "id": "FightIdle", "on_enter_set": {"combatStance": true}})
	_g(b, h, w, {"op": "triggers", "id": "KickLeft", "items": [{"time": 0.35, "event": "StrikeImpact", "relative_to_end": false, "acyclic": true}]})
	_g(b, h, w, {"op": "triggers", "id": "KickRight", "items": [{"time": 0.35, "event": "StrikeImpact", "relative_to_end": false, "acyclic": true}]})
	var ninja_hooks := {
		"Idle": {"on_activate": "on_activate_idle", "on_pre_update": "on_update_idle", "on_deactivate": "on_deactivate_idle"},
		"Walk": {"on_pre_update": "on_update_alive", "on_generate": "on_generate_locomotion"},
		"Run": {"on_pre_update": "on_update_alive", "on_generate": "on_generate_locomotion"},
		"RunBlend": {"on_pre_update": "on_update_alive", "on_generate": "on_generate_locomotion"},
		"Jump": {"on_pre_update": "on_update_alive"},
		"InAir": {"on_pre_update": "on_update_alive"},
		"FightIdle": {"on_activate": "on_activate_combat", "on_handle_event": "on_handle_combat_event", "on_deactivate": "on_deactivate_combat"},
		"KickLeft": {"on_activate": "on_activate_combat", "on_handle_event": "on_handle_combat_event", "on_deactivate": "on_deactivate_combat"},
		"KickRight": {"on_activate": "on_activate_combat", "on_handle_event": "on_handle_combat_event", "on_deactivate": "on_deactivate_combat"},
		"Knockdown": {"on_activate": "on_activate_knockdown"},
		"GetupFront": {"on_activate": "on_activate_getup"},
		"GetupBack": {"on_activate": "on_activate_getup"},
	}
	for sid in ninja_hooks:
		var sa := {"op": "state_script", "id": sid}
		for hk in ninja_hooks[sid]:
			sa[hk] = ninja_hooks[sid][hk]
		_g(b, h, w, sa)

	var links := [
		["to_walk", "Idle", "Walk", "walking", 10, 0.14, 0.0, {}],
		["to_run_move", "Idle", "Run", "running", 12, 0.14, 0.0, {}],
		["to_run", "Idle", "RunBlend", "event", 30, 0.14, 0.0, {"event_name": "to_run"}],
		["speed_to_run", "Idle", "RunBlend", "var_gt:MoveSpeed", 16, 0.14, 0.25, {}],
		["speed_to_idle", "RunBlend", "Idle", "var_lte:MoveSpeed", 15, 0.18, 0.15, {}],
		["walk_to_run", "Walk", "Run", "running", 12, 0.14, 0.0, {}],
		["to_idle", "*", "Idle", "event", 40, 0.18, 0.0, {"event_name": "to_idle"}],
		["walk_to_idle", "Walk", "Idle", "idle", 10, 0.18, 0.0, {}],
		["run_to_idle", "Run", "Idle", "idle", 10, 0.20, 0.0, {}],
		["to_jump_input", "Idle", "Jump", "jumping", 50, 0.08, 0.0, {}],
		["run_to_jump", "Run", "Jump", "jumping", 50, 0.08, 0.0, {}],
		["to_jump", "*", "Jump", "event", 55, 0.08, 0.0, {"event_name": "to_jump"}],
		["jump_to_inAir", "Jump", "InAir", "sensor:descending", 30, 0.10, 0.0, {}],
		["to_inAir", "*", "InAir", "event", 48, 0.10, 0.0, {"event_name": "to_inAir"}],
		["inAir_to_idle", "InAir", "Idle", "grounded", 40, 0.14, 0.0, {}],
		# Combat Fighting & Kick moves (Ninja/Fighting.hkb & Move.hkb)
		["to_fight", "*", "FightIdle", "event", 52, 0.15, 0.0, {"event_name": "to_fight"}],
		["to_kick_left", "*", "KickLeft", "event", 65, 0.10, 0.0, {"event_name": "to_kick_left", "uninterruptible": true}],
		["to_kick_right", "*", "KickRight", "event", 65, 0.10, 0.0, {"event_name": "to_kick_right", "uninterruptible": true}],
		["kick_l_done", "KickLeft", "FightIdle", "finished", 25, 0.14, 0.0, {"abut_end": true}],
		["kick_r_done", "KickRight", "FightIdle", "finished", 25, 0.14, 0.0, {"abut_end": true}],
		# Ragdoll / Getup (Ninja/Getup.hkb!)
		["alive_to_down_sensor", "*", "Knockdown", "sensor:collapse", 90, 0.05, 0.0, {}],
		["to_knockdown", "*", "Knockdown", "event", 95, 0.05, 0.0, {"event_name": "to_knockdown"}],
		["down_rise_front", "Knockdown", "GetupFront", "sensor:rise_front", 75, 0.18, 0.0, {}],
		["down_rise_back", "Knockdown", "GetupBack", "sensor:rise_back", 75, 0.18, 0.0, {}],
		["to_getup", "Knockdown", "GetupFront", "event", 80, 0.18, 0.0, {"event_name": "to_getup"}],
		["getup_f_done", "GetupFront", "Idle", "finished", 30, 0.20, 0.0, {}],
		["getup_b_done", "GetupBack", "Idle", "finished", 30, 0.20, 0.0, {}],
		["to_alive", "GetupFront", "Idle", "event", 45, 0.18, 0.0, {"event_name": "to_alive"}],
		["getup_to_down", "GetupFront", "Knockdown", "event", 95, 0.05, 0.0, {"event_name": "getup_to_down"}],
	]
	for ln in links:
		if not _add_link(b, h, w, ln[0], ln[1], ln[2], ln[3], ln[4], ln[5], ln[6], ln[7]):
			w.free(); return false

	if not _g(b, h, w, {"op": "start", "id": "Idle"}): w.free(); return false
	if not _do(b, h, w, "speed", {"value": 5.8}): w.free(); return false
	var ok := _save_doc("Ninja.json", h, "Ninja · Getup & Combat", "ff9f43")
	root.remove_child(w)
	w.free()
	return ok

func _build_soldier() -> bool:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	for t in [["floor", {}], ["lighting", {}], ["camera", {}], ["character", {"asset": "Soldier"}], ["graph", {"op": "clear"}]]:
		if not _do(b, h, w, t[0], t[1]):
			w.free(); return false

	var vars := [
		{"id": "LinearSpeed", "name": "LinearSpeed (m/s)", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0},
		{"id": "AngularSpeed", "name": "AngularSpeed", "type": "float", "value": 0.0, "min": -180.0, "max": 180.0},
		{"id": "WeaponMode", "name": "WeaponMode (0:Ready 1:Engaged)", "type": "int", "value": 0, "min": 0, "max": 1},
		{"id": "AimX", "name": "AimX (-1..1)", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
		{"id": "AimY", "name": "AimY (-1..1)", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
		{"id": "AimWeight", "name": "AimWeight (UpperLayer)", "type": "float", "value": 0.0, "min": 0.0, "max": 1.0},
		{"id": "BreatheSpeed", "name": "BreatheSpeed", "type": "float", "value": 1.0, "min": 0.5, "max": 2.0},
		{"id": "IsKneeling", "name": "IsKneeling", "type": "bool", "value": false},
		{"id": "IsPlanted", "name": "IsPlanted", "type": "bool", "value": true},
	]
	for v in vars:
		var va := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): va.min = v.min
		if v.has("max"): va.max = v.max
		if not _g(b, h, w, va): w.free(); return false

	_g(b, h, w, {"op": "sm_config", "start_mode": "default", "return_prev_event": "ReturnPrev"})
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/soldier_behavior.gd", "enabled": true})
	_g(b, h, w, {"op": "rig", "left": "Ankle_L", "right": "Ankle_R", "torso": "Chest_M", "height": 0.04, "weight": 0.85, "look_bone": "Head_M", "aim_x_var": "AimX", "aim_y_var": "AimY", "aim_weight": 1.0, "aim_max_yaw": 50.0, "aim_max_pitch": 30.0})

	var states := [
		# Idle State Machine
		["Breathe", "Breathe (AimLayer)", "Breathe", 80, 160, "IdleSM", true, -1.0, 0.0],
		["LookAround", "Look Around", "LookAround", 290, 60, "IdleSM", true, 0.0, 0.0],
		["InspectWeapon", "Inspect Weapon", "InspectWeapon", 290, 220, "IdleSM", false, 0.0, 0.0],
		["Patrol", "Patrol", "Patrol", 290, 340, "IdleSM", true, -1.0, 0.0],
		# Locomotion SM
		["IdleToMove", "IdleToMove (Sel)", "IdleToWalk", 520, 60, "Locomotion", false, -1.0, 0.0],
		["Move", "Move (Walk/Jog/Run)", "Walk", 520, 190, "Locomotion", true, -1.0, 0.0],
		["Jog", "Jog Clip", "Jog", 740, 110, "Locomotion", true, -1.0, 0.0],
		["Run", "Run Clip", "Run", 740, 230, "Locomotion", true, -1.0, 0.0],
		["IdleToRun", "IdleToRun Clip", "IdleToRun", 740, 350, "Locomotion", false, -1.0, 0.0],
		["Turn180Run", "Turn 180 Run", "Turn180Run", 520, 350, "Locomotion", false, -1.0, 0.0],
		["Vault", "Low Wall Vault", "Vault", 520, 470, "Locomotion", false, 2.4, 0.0],
		# Kneel / Aim SM
		["KneelAndAim", "Kneel & Aim (2D)", "KneelIdle", 980, 160, "KneelSM", true, 0.0, 0.0],
		["AimUp", "Aim Up Clip", "AimUp", 1200, 60, "KneelSM", true, 0.0, 0.0],
		["AimRight", "Aim Right Clip", "AimRight", 1200, 170, "KneelSM", true, 0.0, 0.0],
		["AimDown", "Aim Down Clip", "AimDown", 1200, 280, "KneelSM", true, 0.0, 0.0],
		["AimLeft", "Aim Left Clip", "AimLeft", 1200, 390, "KneelSM", true, 0.0, 0.0],
		["AimForward", "Aim Forward Overlay", "AimForward", 980, 390, "KneelSM", true, 0.0, 0.0],
		# DeadState SM
		["Death", "Death (Shot Chest)", "Death", 980, 520, "DeadState", false, 0.0, 0.0],
		["Ragdoll", "Full Ragdoll (15-Body)", "RagdollPose", 1200, 520, "DeadState", false, 0.0, 0.0],
	]
	for st in states:
		if not _add_state(b, h, w, st[0], st[1], st[2], st[3], st[4], st[5], st[6], st[7], st[8]):
			w.free(); return false

	_g(b, h, w, {"op": "physics", "id": "Vault", "mode": "once", "speed": 2.4, "launch": 0.0, "gravity": 9.8})
	_g(b, h, w, {"op": "physics", "id": "Death", "mode": "once", "speed": 0.0, "launch": 0.0, "gravity": 9.8})
	_g(b, h, w, {"op": "physics", "id": "Ragdoll", "mode": "ragdoll", "speed": 0.0, "launch": 0.0, "gravity": 9.8, "friction": 0.7, "drive": 0.4, "damping": 2.0, "ccd": true})

	_g(b, h, w, {"op": "playback", "id": "Breathe", "loop": true, "speed": -1.0, "launch": 0.0, "clip_speed": 1.0, "speed_var": "BreatheSpeed"})
	_g(b, h, w, {"op": "selector", "id": "IdleToMove", "var_id": "WeaponMode", "clips": ["IdleToMove", "IdleToRun"]})
	_g(b, h, w, {"op": "blend", "id": "Move", "mode": "var_1d", "param_x": "LinearSpeed", "min_x": 0.0, "max_x": 6.0, "clips": ["Breathe", "Move", "Jog", "Run"]})
	_g(b, h, w, {"op": "blend", "id": "KneelAndAim", "mode": "var_2d", "param_x": "AimX", "param_y": "AimY", "min_x": -1.0, "max_x": 1.0, "min_y": -1.0, "max_y": 1.0, "clips": ["AimUp", "AimRight", "AimDown", "AimLeft"]})
	# Dynamic upper-body Aim overlay driven by AimWeight on Chest_M!
	_g(b, h, w, {"op": "layer", "id": "Breathe", "clip": "AimForward", "bone": "Chest_M", "weight": 0.0, "additive": false, "weight_var": "AimWeight"})
	_g(b, h, w, {"op": "layer", "id": "Move", "clip": "AimForward", "bone": "Chest_M", "weight": 0.0, "additive": false, "weight_var": "AimWeight"})

	_g(b, h, w, {"op": "state_actions", "id": "KneelAndAim", "on_enter_set": {"IsKneeling": true, "AimWeight": 1.0}, "on_exit_set": {"IsKneeling": false}})
	_g(b, h, w, {"op": "state_notify", "id": "Death", "enter_event": "Die", "exit_event": "EnterRagdoll"})
	var soldier_hooks := {
		"Breathe": {"on_activate": "on_idle_activate", "on_pre_update": "on_idle_update", "on_generate": "on_locomotion_generate", "on_handle_event": "on_handle_soldier_event"},
		"LookAround": {"on_pre_update": "on_locomotion_update"},
		"Patrol": {"on_pre_update": "on_locomotion_update"},
		"InspectWeapon": {"on_activate": "on_inspect_weapon_activate", "on_deactivate": "on_inspect_weapon_deactivate"},
		"IdleToMove": {"on_activate": "on_idle_to_move_activate"},
		"Move": {"on_pre_update": "on_locomotion_update", "on_generate": "on_locomotion_generate"},
		"Jog": {"on_pre_update": "on_locomotion_update", "on_generate": "on_locomotion_generate"},
		"Run": {"on_pre_update": "on_locomotion_update", "on_generate": "on_locomotion_generate"},
		"Turn180Run": {"on_pre_update": "on_locomotion_update", "on_generate": "on_locomotion_generate"},
		"KneelAndAim": {"on_activate": "on_kneel_aim_activate", "on_pre_update": "on_kneel_aim_update", "on_generate": "on_kneel_aim_generate", "on_deactivate": "on_kneel_aim_deactivate", "on_handle_event": "on_handle_soldier_event"},
		"Death": {"on_activate": "on_activate_death", "on_handle_event": "on_handle_soldier_event"},
		"Ragdoll": {"on_activate": "on_activate_ragdoll", "on_handle_event": "on_handle_soldier_event"},
	}
	for sid in soldier_hooks:
		var sa := {"op": "state_script", "id": sid}
		for hk in soldier_hooks[sid]:
			sa[hk] = soldier_hooks[sid][hk]
		_g(b, h, w, sa)

	var links := [
		["BreatheToMove", "Breathe", "Move", "walking", 12, 0.16, 0.0, {}],
		["BreatheToRun", "Breathe", "Move", "running", 14, 0.14, 0.0, {}],
		["SpeedToMove", "Breathe", "Move", "var_gt:LinearSpeed", 16, 0.16, 0.35, {}],
		["MoveToBreathe", "Move", "Breathe", "var_lte:LinearSpeed", 10, 0.18, 0.1, {}],
		["GoEv", "Breathe", "IdleToMove", "event", 30, 0.14, 0.0, {"event_name": "Go"}],
		["IdleToMoveDone", "IdleToMove", "Move", "finished", 25, 0.14, 0.0, {}],
		["IdleLookEv", "Breathe", "LookAround", "event", 35, 0.18, 0.0, {"event_name": "IdleLookAround"}],
		["InspectEv", "Breathe", "InspectWeapon", "event", 38, 0.15, 0.0, {"event_name": "IdleInspectWeapon"}],
		["InspectDone", "InspectWeapon", "Breathe", "finished", 25, 0.18, 0.0, {}],
		["PatrolEv", "Breathe", "Patrol", "event", 34, 0.18, 0.0, {"event_name": "IdlePatrol"}],
		["StopEv", "*", "Breathe", "event", 50, 0.18, 0.0, {"event_name": "Stop"}],
		["Turn180Ev", "*", "Turn180Run", "event", 52, 0.12, 0.0, {"event_name": "Turn180Run"}],
		["Turn180Done", "Turn180Run", "Move", "finished", 25, 0.14, 0.0, {}],
		["VaultEv", "*", "Vault", "event", 60, 0.12, 0.0, {"event_name": "Vault", "uninterruptible": true}],
		["VaultDone", "Vault", "Move", "finished", 25, 0.14, 0.0, {}],
		["ToggleKneelTo", "Breathe", "KneelAndAim", "event", 65, 0.18, 0.0, {"event_name": "ToggleKneel"}],
		["ToggleKneelMove", "Move", "KneelAndAim", "event", 65, 0.18, 0.0, {"event_name": "ToggleKneel"}],
		["KneelToBreathe", "KneelAndAim", "Breathe", "event", 65, 0.18, 0.0, {"event_name": "ToggleKneel"}],
		# DeadState SM + 15-Body Havok Ragdoll
		["DieEv", "*", "Death", "event", 95, 0.08, 0.0, {"event_name": "Die"}],
		["CollapseSensor", "*", "Ragdoll", "sensor:collapse", 92, 0.05, 0.0, {}],
		["DeathToRagdoll", "Death", "Ragdoll", "finished", 90, 0.08, 0.0, {"abut_end": true}],
		["ReviveEv", "Ragdoll", "Breathe", "event", 96, 0.15, 0.0, {"event_name": "Revive"}],
	]
	for ln in links:
		if not _add_link(b, h, w, ln[0], ln[1], ln[2], ln[3], ln[4], ln[5], ln[6], ln[7]):
			w.free(); return false

	if not _g(b, h, w, {"op": "start", "id": "Breathe"}): w.free(); return false
	if not _do(b, h, w, "speed", {"value": 5.2}): w.free(); return false
	var ok := _save_doc("Soldier.json", h, "Soldier · FireTeamLeader", "5fabe5")
	root.remove_child(w)
	w.free()
	return ok

func _init():
	if not _build_hero() or not _build_ninja() or not _build_soldier():
		quit(1)
		return
	print("ALL_HAVOK_DEMO_BEHAVIORS_BUILT")
	quit(0)
