@tool
extends SceneTree

# Reconstructs all remaining Havok Animation Tool 2015.1 ToolAssets behaviors
# across all 10 official projects into Maps/History/*.json without overwriting any
# of the 15 existing regression presets (Hero.json, Hero_01..12, Ninja.json,
# Soldier.json, RallyPlayer.json).
#
# Run with:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../playforge/motion_studio -s res://tools/build_all_havok_behaviors.gd

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")

var _built := 0
var _failed := 0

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
		push_error("FAIL [%s] %s -> %s" % [tool_id, JSON.stringify(args), builder.error])
		return false
	return true

func _g(b: Builder, h: History, w: Node3D, args: Dictionary) -> bool:
	return _do(b, h, w, "graph", args)

func _add_state(b: Builder, h: History, w: Node3D, id: String, clip: String, x: float, y: float, loop := true, speed := -1.0, group := "", opts := {}) -> bool:
	if not _g(b, h, w, {"op": "state", "id": id, "name": id, "x": x, "y": y}):
		return false
	var launch_v: float = float(opts.get("launch", 0.0))
	if is_instance_valid(b.actor) and b.actor.uses_physics():
		var pmode: String = str(opts.get("phys_mode", "launch" if launch_v > 0.0 else ("motion" if loop else "once")))
		var p_args := {"op": "physics", "id": id, "mode": pmode, "speed": maxf(speed, 0.0), "launch": launch_v, "gravity": 9.8}
		if pmode == "ragdoll":
			p_args["friction"] = float(opts.get("friction", 0.7))
			p_args["drive"] = float(opts.get("drive", 0.0))
			p_args["damping"] = float(opts.get("damping", 2.0))
			p_args["ccd"] = bool(opts.get("ccd", true))
		if not _g(b, h, w, p_args):
			return false
	else:
		if not _g(b, h, w, {"op": "playback", "id": id, "loop": loop, "speed": speed, "launch": launch_v}):
			return false
	if not _do(b, h, w, "bind", {"slot": id, "clip": clip}):
		return false
	if group != "":
		if not _g(b, h, w, {"op": "state_group", "id": id, "group": group}):
			return false
	return true

func _link(b: Builder, h: History, w: Node3D, id: String, from_s: String, to_s: String, when: String, prio: int, blend: float, value: float = 0.0, opts: Dictionary = {}) -> bool:
	var a := {"op": "link", "id": id, "from": from_s, "to": to_s, "when": when, "priority": prio, "blend": blend, "value": value}
	for k in opts:
		a[k] = opts[k]
	return _g(b, h, w, a)

func _save_and_verify(file_name: String, b: Builder, h: History, label_txt: String, color_hex: String, test_step_frames := 8) -> bool:
	h.configure({"label": label_txt, "color": color_hex, "seconds": 1.2})
	if not is_instance_valid(b.actor):
		push_error(file_name + ": missing actor")
		return false
	var unreach: Array = Graph.unreachable(b.actor.graph)
	if not unreach.is_empty():
		push_error(file_name + ": unreachable states " + str(unreach))
		return false
	if not b.actor.ready_to_play():
		push_error(file_name + ": actor not ready_to_play")
		return false
	b.actor.start()
	for _i in test_step_frames:
		b.actor._physics_process(1.0 / 60.0)
	b.actor.stop()
	var target_dir := ProjectSettings.globalize_path(History.DIR)
	DirAccess.make_dir_recursive_absolute(target_dir)
	var out_path := target_dir.path_join(file_name)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot open for write: " + out_path)
		return false
	f.store_string(JSON.stringify(h.document(), "  ", false, true))
	f.close()
	var h2 := History.new()
	var err := h2.read_file(file_name)
	if err != "":
		push_error("Read validation failed for %s: %s" % [file_name, err])
		return false
	print("OK %-42s states=%2d links=%2d steps=%2d" % [file_name, b.actor.graph.nodes.size(), b.actor.graph.edges.size(), h2.steps.size()])
	_built += 1
	return true

func _begin(asset: String, title_txt: String, color_hex: String, spec: Dictionary) -> bool:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	var ok := true
	for base_step in [["floor", {}], ["lighting", {}], ["camera", {}], ["character", {"asset": asset}], ["graph", {"op": "clear"}]]:
		if not _do(b, h, w, base_step[0], base_step[1]):
			ok = false
			break
	if ok and spec.has("rig"):
		var ra: Dictionary = spec.rig.duplicate()
		ra["op"] = "rig"
		if not ra.has("height"): ra["height"] = 0.08
		if not ra.has("weight"): ra["weight"] = 0.85
		ok = _g(b, h, w, ra)
	if ok and spec.has("script"):
		ok = _g(b, h, w, {"op": "script_config", "path": spec.script, "enabled": true})
	if ok:
		for v in spec.get("vars", []):
			var va: Dictionary = v.duplicate()
			va["op"] = "variable"
			if not va.has("name"): va["name"] = str(va.get("id", "Var"))
			if not _g(b, h, w, va):
				ok = false; break
	if ok:
		for s in spec.get("states", []):
			var st_loop: bool = s[4] if s.size() > 4 else true
			var st_spd: float = s[5] if s.size() > 5 else -1.0
			var st_grp: String = s[6] if s.size() > 6 else ""
			var st_opts: Dictionary = s[7] if s.size() > 7 else {}
			if not _add_state(b, h, w, s[0], s[1], s[2], s[3], st_loop, st_spd, st_grp, st_opts):
				ok = false; break
	if ok and spec.has("start"):
		ok = _g(b, h, w, {"op": "start", "id": spec.start})
	if ok:
		for lk in spec.get("links", []):
			if not _link(b, h, w, lk[0], lk[1], lk[2], lk[3], lk[4], lk[5], lk[6] if lk.size() > 6 else 0.0, lk[7] if lk.size() > 7 else {}):
				ok = false; break
	if ok:
		for gen in spec.get("generators", []):
			var ga: Dictionary = gen.duplicate()
			ga["op"] = "generator"
			if not _g(b, h, w, ga):
				ok = false; break
	if ok:
		for lay in spec.get("layers", []):
			var la: Dictionary = lay.duplicate()
			la["op"] = "layers"
			if not _g(b, h, w, la):
				ok = false; break
	if ok:
		for att in spec.get("attachments", []):
			var aa: Dictionary = att.duplicate()
			aa["op"] = "attachment"
			if not _g(b, h, w, aa):
				ok = false; break
	if ok and spec.has("anim_set"):
		var asa: Dictionary = spec.anim_set.duplicate()
		asa["op"] = "anim_set"
		ok = _g(b, h, w, asa)
	if ok and spec.has("anim_bundle"):
		var aba: Dictionary = spec.anim_bundle.duplicate()
		aba["op"] = "anim_bundle"
		ok = _g(b, h, w, aba)
	if ok:
		for sm in spec.get("state_modifiers", []):
			var sma: Dictionary = sm.duplicate()
			sma["op"] = "state_modifiers"
			if not _g(b, h, w, sma):
				ok = false; break
	if ok:
		for ep in spec.get("event_payloads", []):
			var epa: Dictionary = ep.duplicate()
			epa["op"] = "event_payload"
			if not _g(b, h, w, epa):
				ok = false; break
	if ok:
		for cv in spec.get("curves", []):
			var cva: Dictionary = cv.duplicate()
			cva["op"] = "curve"
			if not _g(b, h, w, cva):
				ok = false; break
	if ok:
		for sh in spec.get("state_scripts", []):
			var sha: Dictionary = sh[1].duplicate()
			sha["op"] = "state_script"
			sha["id"] = sh[0]
			if not _g(b, h, w, sha):
				ok = false; break
	if ok and spec.has("viewers"):
		ok = _g(b, h, w, {"op": "viewers", "enabled": spec.viewers})
	if ok:
		ok = _save_and_verify(spec.file, b, h, title_txt, color_hex)
	if not ok:
		_failed += 1
	w.free()
	return ok

func _build_all() -> void:
	var hero_rig := {"left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85}
	var imp_rig := {"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine1", "height": 0.05, "weight": 0.80}
	var ninja_rig := {"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine1", "height": 0.05, "weight": 0.85}
	var retarget_rig := {"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine1", "height": 0.05, "weight": 0.85}

	# === 1. AnimatedAttachments (2 HKBs, m_duration=0.5s) ===
	_begin("HivequeenDischarger", "AA 쨌 Animated Gun", "f59e0b", {
		"file": "AA_AnimatedGun.json",
		"script": "res://scripts/animated_attachments_behavior.gd",
		"vars": [{"id": "ShotsFired", "type": "int", "value": 0, "min": 0, "max": 999}],
		"states": [
			["RefPose", "Idle", -240, 0, true, 0.0],
			["Idle", "Idle", 0, 0, true, 0.0],
			["FireGun", "Shoot", 260, 0, false, 0.0],
		],
		"start": "Idle",
		"links": [
			["ToRefPose", "Idle", "RefPose", "event", 10, 0.5, 0.0, {"key": "R"}],
			["RefDone", "RefPose", "Idle", "event", 10, 0.5, 0.0, {"key": "F"}],
			["FireGun", "Idle", "FireGun", "event", 20, 0.15, 0.0, {"key": "F"}],
			["FireDone", "FireGun", "Idle", "finished", 15, 0.5],
		],
		"generators": [{"id": "RefPose", "kind": "reference_pose", "clips": ["Idle"], "params": {}}],
	})

	var imp_att_rig := imp_rig.duplicate()
	imp_att_rig["hand_left"] = "Bip01 L Hand"
	imp_att_rig["hand_right"] = "Bip01 R Hand"
	imp_att_rig["hand_weight"] = 0.65
	_begin("FlyingImp", "AA 쨌 Simple Gun Attachment", "fb923c", {
		"file": "AA_SimpleGunAttachment.json",
		"rig": imp_att_rig,
		"script": "res://scripts/animated_attachments_behavior.gd",
		"vars": [
			{"id": "GunAttached", "type": "bool", "value": true},
			{"id": "HandleValid", "type": "bool", "value": true},
			{"id": "ShotsFired", "type": "int", "value": 0, "min": 0, "max": 999},
		],
		"states": [
			["Detached", "Idle", -260, 0, true, 0.0],
			["GunAttached", "NeutralGun", 0, 0, true, 0.0],
			["Shoot", "ShootShort", 280, -80, false, 0.0],
			["FlyGun", "FastForwardGun", 280, 100, true, 2.2],
		],
		"start": "GunAttached",
		"links": [
			["AttachGun", "Detached", "GunAttached", "event", 20, 0.5, 0.0, {"key": "E"}],
			["DetachGun", "GunAttached", "Detached", "event", 20, 0.5, 0.0, {"key": "Q"}],
			["FireGun", "GunAttached", "Shoot", "event", 30, 0.12, 0.0, {"key": "F"}],
			["ShootDone", "Shoot", "GunAttached", "finished", 15, 0.25],
			["FlyMove", "GunAttached", "FlyGun", "running", 10, 0.3],
			["FlyMoveWalk", "GunAttached", "FlyGun", "walking", 9, 0.3],
			["FlyStop", "FlyGun", "GunAttached", "idle", 10, 0.3],
		],
		"attachments": [
			{"id": "HiveGun", "bone": "Bip01 R Hand", "asset": "HivequeenDischarger", "shape": "glb", "offset": [0.05, 0.02, -0.10], "rotation": [0, 0, 0], "scale": 0.25, "ragdoll_detach": false, "enabled_var": "GunAttached", "anim_clip": "Shoot"},
		],
	})

	# === 2. AnimationBundles (2 HKBs, m_duration=0.16..0.25s) ===
	_begin("Hero", "AB 쨌 3rdPerson Action Adventure", "38bdf8", {
		"file": "AB_3rdPersonActionAdventure.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [
			{"id": "WalkSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0},
			{"id": "WeaponDrawn", "type": "bool", "value": false},
			{"id": "WeaponType", "type": "int", "value": 0, "min": 0, "max": 2},
			{"id": "RadialSlice", "type": "int", "value": 0, "min": 0, "max": 7},
		],
		"states": [
			["Idle", "Idle", -220, 0, true, 0.0, "Locomotion"],
			["Run", "Run", 60, 0, true, 4.5, "Locomotion"],
			["SwordDraw", "SwordDraw", -80, 170, false, 0.0, "Combat"],
			["IdleSword", "IdleSword", 160, 170, true, 0.0, "Combat"],
			["SwordAttack0", "SwordAttack0", 400, 170, false, 0.0, "Combat"],
			["VaultWall", "VaultWall", 60, -170, false, 2.5, "Parkour"],
		],
		"start": "Idle",
		"links": [
			["RunStart", "Idle", "Run", "running", 10, 0.17],
			["WalkStart", "Idle", "Run", "walking", 9, 0.17],
			["RunStop", "Run", "Idle", "idle", 10, 0.20],
			["WeaponToggle", "Idle", "SwordDraw", "event", 25, 0.13, 0.0, {"key": "Q"}],
			["DrawDone", "SwordDraw", "IdleSword", "finished", 20, 0.13],
			["Sheath", "IdleSword", "Idle", "event", 25, 0.17, 0.0, {"key": "Q"}],
			["Attack", "IdleSword", "SwordAttack0", "event", 30, 0.08, 0.0, {"key": "F"}],
			["AttackDone", "SwordAttack0", "IdleSword", "finished", 20, 0.17],
			["Vault", "Run", "VaultWall", "event", 25, 0.10, 0.0, {"key": "V"}],
			["VaultDone", "VaultWall", "Run", "finished", 20, 0.17],
		],
		"anim_bundle": {"active_bundle": "BaseExploration", "bundles": {
			"BaseExploration": {"Idle": "Idle", "Run": "Run", "VaultWall": "VaultWall"},
			"CombatSword": {"Idle": "IdleSword", "Run": "SwordRun", "SwordDraw": "SwordDraw", "SwordAttack0": "SwordAttack0"},
		}},
		"state_scripts": [["Idle", {"on_pre_update": "on_demand_bundles_update", "on_handle_event": "on_root_event_raised"}]],
	})

	_begin("Hero", "AB 쨌 3rdPerson BFR Selector", "0ea5e9", {
		"file": "AB_3rdPersonActionAdventureTestBFR.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "BundleIndex", "type": "int", "value": 0, "min": 0, "max": 2}],
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["Walk", "Walk", 40, -100, true, 1.8],
			["Run", "Run", 40, 100, true, 4.4],
			["Sprint", "RunSprint", 280, 0, true, 5.8],
		],
		"start": "Idle",
		"links": [
			["ToWalk", "Idle", "Walk", "walking", 12, 0.17],
			["ToRunDirect", "Idle", "Run", "running", 14, 0.17],
			["WalkToRun", "Walk", "Run", "running", 12, 0.17],
			["RunToWalk", "Run", "Walk", "walking", 12, 0.17],
			["WalkStop", "Walk", "Idle", "idle", 12, 0.20],
			["RunToIdle", "Run", "Idle", "idle", 15, 0.20],
			["ToSprint", "Run", "Sprint", "event", 20, 0.15, 0.0, {"key": "F"}],
			["SprintEnd", "Sprint", "Idle", "idle", 15, 0.20],
		],
		"anim_bundle": {"active_bundle": "LocoBFR", "bundles": {"LocoBFR": ["Idle", "Walk", "Run", "RunSprint"], "SprintOnly": ["RunSprint"]}},
	})

	# === 3. AnimationSets (2 HKBs, m_duration=0.5s) ===
	_begin("FlyingImp", "AS 쨌 Attack Animation Sets", "ec4899", {
		"file": "AS_Attack.json",
		"rig": imp_rig,
		"script": "res://scripts/animated_attachments_behavior.gd",
		"vars": [{"id": "WeaponSet", "type": "int", "value": 0, "min": 0, "max": 1}],
		"states": [
			["Idle", "Idle", -220, 0, true, 0.0],
			["Move", "FlyForward", 60, -110, true, 2.2],
			["Attack", "AttackSword", 60, 110, false, 0.0],
			["MoveFast", "FastForwardSword", 300, 0, true, 3.6],
		],
		"start": "Idle",
		"links": [
			["Fly", "Idle", "Move", "running", 12, 0.5],
			["FlyWalk", "Idle", "Move", "walking", 10, 0.5],
			["Stop", "Move", "Idle", "idle", 12, 0.5],
			["Strike", "Idle", "Attack", "event", 25, 0.2, 0.0, {"key": "F"}],
			["AttackDone", "Attack", "Idle", "finished", 15, 0.5],
			["Dash", "Move", "MoveFast", "event", 20, 0.3, 0.0, {"key": "V"}],
			["DashStop", "MoveFast", "Move", "event", 20, 0.3, 0.0, {"key": "V"}],
			["DashIdle", "MoveFast", "Idle", "idle", 12, 0.5],
		],
		"anim_set": {"active_set": "SwordSet", "sets": {
			"SwordSet": {"Idle": "Idle", "Move": "ForwardSword", "Attack": "AttackSword", "MoveFast": "FastForwardSword"},
			"GunSet": {"Idle": "NeutralGun", "Move": "FlyForward", "Attack": "ShootShort", "MoveFast": "FastForwardGun"},
		}},
	})

	_begin("Hero", "AS 쨌 Shared Behavior Graph", "d946ef", {
		"file": "AS_SharedBehaviorGraph.json",
		"rig": hero_rig,
		"script": "res://scripts/retargeting_behavior.gd",
		"vars": [{"id": "RetargetActive", "type": "bool", "value": true}],
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["Walk", "Walk", 60, -90, true, 1.8],
			["Run", "Run", 60, 90, true, 4.4],
			["Jump", "RunJump", 280, 0, false, 2.0, "", {"launch": 4.8}],
		],
		"start": "Idle",
		"links": [
			["GoWalk", "Idle", "Walk", "walking", 12, 0.25],
			["GoRun", "Idle", "Run", "running", 14, 0.25],
			["WalkToRun", "Walk", "Run", "running", 12, 0.25],
			["RunToWalk", "Run", "Walk", "walking", 12, 0.25],
			["StopWalk", "Walk", "Idle", "idle", 12, 0.3],
			["StopRun", "Run", "Idle", "idle", 12, 0.3],
			["JumpFromIdle", "Idle", "Jump", "jumping", 25, 0.12],
			["JumpFromRun", "Run", "Jump", "jumping", 25, 0.12],
			["JumpLand", "Jump", "Idle", "finished", 15, 0.25],
		],
		"anim_set": {"active_set": "HeroSet", "sets": {
			"HeroSet": {"Idle": "Idle", "Walk": "Walk", "Run": "Run", "Jump": "RunJump"},
			"Retarget_Boy": {"Idle": "WalkSlow", "Walk": "Walk", "Run": "CapeWalk", "Jump": "RunJump"},
			"Retarget_Female_Ponytail": {"Idle": "WalkSlow", "Walk": "WalkBack", "Run": "Walk", "Jump": "Dive"},
		}},
		"state_modifiers": [{"id": "Walk", "items": [{"kind": "rotate_character", "params": {"angle_deg": 0.0}}]}],
	})

	# === 4. Hero Remaining 11 HKBs ===
	_begin("Hero", "Hero 03 쨌 Camera 3rd Person", "fde047", {
		"file": "Hero_03_Camera3rdPerson.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_tutorial_camera.gd",
		"vars": [
			{"id": "WalkSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0},
			{"id": "CameraOrbitYaw", "type": "float", "value": 0.0, "min": -180.0, "max": 180.0},
			{"id": "TurnDelta", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
		],
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["IdleToRun", "IdleToRun", 20, -100, false, 2.2],
			["Run", "Run", 240, 0, true, 4.5],
		],
		"start": "Idle",
		"links": [
			["StartMove", "Idle", "IdleToRun", "running", 15, 0.13],
			["StartWalk", "Idle", "IdleToRun", "walking", 12, 0.13],
			["ToRun", "IdleToRun", "Run", "finished", 15, 0.13],
			["StopRun", "Run", "Idle", "idle", 15, 0.20],
		],
		"state_scripts": [["Run", {"on_pre_update": "on_run_update", "on_generate": "on_run_generate"}]],
	})

	_begin("Hero", "Hero 쨌 All Viewers Overlays", "a3e635", {
		"file": "Hero_AllViewers.json",
		"rig": {"left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85, "look_bone": "Head", "aim_x_var": "LookAtTargetX", "aim_y_var": "LookAtTargetY", "aim_weight": 0.9},
		"script": "res://scripts/hero_behavior.gd",
		"vars": [
			{"id": "LookAtOn", "type": "bool", "value": true},
			{"id": "LookAtTargetX", "type": "float", "value": 0.6, "min": -4.0, "max": 4.0},
			{"id": "LookAtTargetY", "type": "float", "value": 1.7, "min": 0.0, "max": 3.0},
			{"id": "LookAtTargetZ", "type": "float", "value": -2.4, "min": -5.0, "max": 5.0},
		],
		"states": [
			["Idle", "Idle", -160, 0, true, 0.0],
			["LookAround", "LookAround", 120, 0, true, 0.0],
			["Walk", "Walk", 120, 150, true, 1.8],
		],
		"start": "Idle",
		"links": [
			["Scan", "Idle", "LookAround", "event", 20, 0.2, 0.0, {"key": "L"}],
			["Back", "LookAround", "Idle", "event", 20, 0.2, 0.0, {"key": "L"}],
			["WalkGo", "Idle", "Walk", "running", 12, 0.16],
			["WalkSlow", "Idle", "Walk", "walking", 10, 0.16],
			["WalkStop", "Walk", "Idle", "idle", 12, 0.20],
		],
		"viewers": ["display_mesh", "render_skeleton", "bone_names", "local_frames", "extracted_motion", "world_from_model", "bounding_box"],
	})

	_begin("Hero", "Hero 쨌 Character With Attachments", "fbbf24", {
		"file": "Hero_CharacterWithAttachments.json",
		"rig": {"left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85, "hand_left": "LeftArmHand", "hand_right": "RightArmHand"},
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "WeaponDrawn", "type": "bool", "value": true}],
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["IdleSword", "IdleSword", 40, 0, true, 0.0],
			["SwordAttack0", "SwordAttack0", 280, 0, false, 0.0],
		],
		"start": "IdleSword",
		"links": [
			["Sheath", "IdleSword", "Idle", "event", 20, 0.17, 0.0, {"key": "Q"}],
			["Draw", "Idle", "IdleSword", "event", 20, 0.17, 0.0, {"key": "Q"}],
			["Slash", "IdleSword", "SwordAttack0", "event", 25, 0.08, 0.0, {"key": "F"}],
			["SlashDone", "SwordAttack0", "IdleSword", "finished", 15, 0.16],
		],
		"attachments": [
			{"id": "HeroSword", "bone": "RightArmHand", "asset": "", "shape": "sword", "offset": [0.02, 0.0, -0.22], "rotation": [15, 0, 0], "scale": 1.0, "ragdoll_detach": false, "enabled_var": "WeaponDrawn"},
			{"id": "Scabbard", "bone": "Pelvis", "asset": "", "shape": "box", "offset": [-0.18, -0.05, 0.06], "rotation": [0, 0, 25], "scale": 0.45, "ragdoll_detach": false, "enabled_var": ""},
		],
	})

	_begin("Hero", "Hero 쨌 Determinism Test", "818cf8", {
		"file": "Hero_DeterminismTest.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [
			{"id": "SelectorIndex", "type": "int", "value": 0, "min": 0, "max": 3},
			{"id": "DeterminismTick", "type": "float", "value": 0.0, "min": 0.0, "max": 999.0},
		],
		"states": [
			["RefPose", "Idle", -220, 0, true, 0.0],
			["Walk", "Walk", 40, -90, true, 1.8],
			["Run", "Run", 40, 90, true, 4.4],
		],
		"start": "RefPose",
		"links": [
			["Step1", "RefPose", "Walk", "event", 15, 0.13, 0.0, {"key": "7"}],
			["Step2", "Walk", "Run", "event", 15, 0.13, 0.0, {"key": "8"}],
			["Reset", "Run", "RefPose", "event", 15, 0.13, 0.0, {"key": "9"}],
		],
		"generators": [{"id": "RefPose", "kind": "reference_pose", "clips": ["Idle"], "params": {}}],
		"event_payloads": [
			{"event": "Step1", "kind": "int", "value": 1, "intensity": 0.0, "duration": 0.0},
			{"event": "Step2", "kind": "real", "value": 2.5, "intensity": 0.0, "duration": 0.0},
		],
		"state_scripts": [["RefPose", {"on_pre_update": "on_determinism_select_new_index"}]],
	})

	var hero_fik := hero_rig.duplicate()
	hero_fik["weight"] = 1.0
	hero_fik["slope_align"] = true
	_begin("Hero", "Hero 쨌 Foot IK Controls", "4ade80", {
		"file": "Hero_FootIkControls.json",
		"rig": hero_fik,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [
			{"id": "FootIkOn", "type": "bool", "value": true},
			{"id": "SlopePitch", "type": "float", "value": 0.0, "min": -30.0, "max": 30.0},
		],
		"states": [["Idle", "Idle", -140, 0, true, 0.0], ["Walk", "Walk", 140, 0, true, 1.8]],
		"start": "Idle",
		"links": [
			["Go", "Idle", "Walk", "running", 12, 0.16],
			["GoSlow", "Idle", "Walk", "walking", 10, 0.16],
			["Stop", "Walk", "Idle", "idle", 12, 0.20],
		],
	})

	_begin("Hero", "Hero 쨌 Generator Transition", "2dd4bf", {
		"file": "Hero_GeneratorTransition.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "Mirror", "type": "bool", "value": false}],
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["Walk", "Walk", 60, 0, true, 1.8],
			["Run", "Run", 300, 0, true, 4.4],
		],
		"start": "Idle",
		"links": [
			["GenTrans", "Idle", "Walk", "walking", 15, 0.25, 0.0, {"transition_clip": "IdleToWalk"}],
			["GenTransRun", "Idle", "Run", "running", 16, 0.25, 0.0, {"transition_clip": "IdleToRun"}],
			["GenRun", "Walk", "Run", "running", 20, 0.22, 0.0, {"transition_clip": "IdleToRun"}],
			["RunWalk", "Run", "Walk", "walking", 15, 0.20],
			["BackIdleW", "Walk", "Idle", "idle", 12, 0.20],
			["BackIdle", "Run", "Idle", "idle", 15, 0.20],
		],
	})

	_begin("Hero", "Hero 쨌 LookAt Controls", "60a5fa", {
		"file": "Hero_LookAt.json",
		"rig": {"left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85, "look_bone": "Head", "aim_x_var": "LookAtTargetX", "aim_y_var": "LookAtTargetY", "aim_weight": 0.9},
		"script": "res://scripts/hero_behavior.gd",
		"vars": [
			{"id": "LookAtOn", "type": "bool", "value": true},
			{"id": "LookAtGain", "type": "float", "value": 0.85, "min": 0.0, "max": 1.0},
			{"id": "LookAtTargetX", "type": "float", "value": 1.2, "min": -4.0, "max": 4.0},
			{"id": "LookAtTargetY", "type": "float", "value": 1.65, "min": 0.0, "max": 3.0},
			{"id": "LookAtTargetZ", "type": "float", "value": -2.2, "min": -5.0, "max": 5.0},
		],
		"states": [["Idle", "Idle", -120, 0, true, 0.0], ["LookAround", "LookAround", 140, 0, true, 0.0]],
		"start": "Idle",
		"links": [
			["Track", "Idle", "LookAround", "event", 15, 0.2, 0.0, {"key": "L"}],
			["Untrack", "LookAround", "Idle", "event", 15, 0.2, 0.0, {"key": "L"}],
		],
	})

	_begin("Hero", "Hero 쨌 Nested Ref Behavior", "c084fc", {
		"file": "Hero_NestedRefBehavior.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "NestedMode", "type": "int", "value": 0, "min": 0, "max": 1}],
		"states": [["SubRoot", "Idle", -160, 0, true, 0.0, "NestedRef"], ["CombatSub", "IdleSword", 140, 0, true, 0.0, "NestedRef"]],
		"start": "SubRoot",
		"links": [
			["EnterSub", "SubRoot", "CombatSub", "event", 20, 0.17, 0.0, {"key": "N"}],
			["ExitSub", "CombatSub", "SubRoot", "event", 20, 0.17, 0.0, {"key": "N"}],
		],
	})

	_begin("Hero", "Hero 쨌 Nested Ref SubBehavior", "e879f9", {
		"file": "Hero_NestedRefSubBehavior.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "SubAttributeGain", "type": "float", "value": 1.0, "min": 0.0, "max": 1.0}],
		"states": [["SubIdle", "IdleSword", -160, 0, true, 0.0], ["SubAttack", "SwordAttack90", 140, 0, false, 0.0]],
		"start": "SubIdle",
		"links": [
			["SubStrike", "SubIdle", "SubAttack", "event", 25, 0.1, 0.0, {"key": "F"}],
			["SubReturn", "SubAttack", "SubIdle", "finished", 15, 0.16],
		],
	})

	_begin("Hero", "Hero 쨌 Proxy Controls", "94a3b8", {
		"file": "Hero_ProxyControls.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "WalkSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0}],
		"states": [["Idle", "Idle", -200, 0, true, 0.0], ["Walk", "Walk", 20, -80, true, 1.8], ["Run", "Run", 240, 0, true, 4.4]],
		"start": "Idle",
		"links": [
			["MoveWalk", "Idle", "Walk", "walking", 12, 0.16],
			["MoveRun", "Idle", "Run", "running", 14, 0.16],
			["HaltW", "Walk", "Idle", "idle", 12, 0.20],
			["HaltR", "Run", "Idle", "idle", 12, 0.20],
			["Sprint", "Walk", "Run", "running", 20, 0.14],
			["Slow", "Run", "Walk", "walking", 20, 0.17],
		],
	})

	_begin("Hero", "Hero 쨌 Proxy Controls With Jump", "64748b", {
		"file": "Hero_ProxyControlsWithJump.json",
		"rig": hero_rig,
		"script": "res://scripts/hero_behavior.gd",
		"vars": [{"id": "Airborne", "type": "bool", "value": false}],
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["Run", "Run", 40, -80, true, 4.4],
			["JumpSpot", "JumpSpot", 40, 120, false, 1.5, "", {"launch": 5.0}],
			["Falling", "Falling", 260, 120, true, -1.0],
			["LandStop", "LandStop", 260, -80, false, 0.0],
		],
		"start": "Idle",
		"links": [
			["RunGo", "Idle", "Run", "running", 12, 0.16],
			["WalkGo", "Idle", "Run", "walking", 10, 0.16],
			["RunStop", "Run", "Idle", "idle", 12, 0.20],
			["Jump", "Idle", "JumpSpot", "jumping", 25, 0.10],
			["RunJump", "Run", "JumpSpot", "jumping", 26, 0.10],
			["JumpEv", "Idle", "JumpSpot", "event", 24, 0.10, 0.0, {"key": "J"}],
			["Fall", "JumpSpot", "Falling", "finished", 20, 0.12],
			["Land", "Falling", "LandStop", "landed", 25, 0.10],
			["LandGnd", "Falling", "LandStop", "event", 20, 0.10, 0.0, {"key": "F"}],
			["Recover", "LandStop", "Idle", "finished", 15, 0.16],
		],
	})

	# === 5. Layering (1 HKB, m_duration=0.5s) ===
	_begin("Layering_Singer", "Layering 쨌 Singer Upper/Lower", "f43f5e", {
		"file": "Layering_Behavior.json",
		"rig": {"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine1", "height": 0.05, "weight": 0.80},
		"script": "res://scripts/layering_behavior.gd",
		"vars": [
			{"id": "SingEnabled", "type": "bool", "value": true},
			{"id": "ArmsEnabled", "type": "bool", "value": true},
			{"id": "SingWeight", "type": "float", "value": 1.0, "min": 0.0, "max": 1.0},
			{"id": "ArmsWeight", "type": "float", "value": 1.0, "min": 0.0, "max": 1.0},
		],
		"states": [
			["Walk", "Walk", -180, 0, true, 1.3],
			["SingWalk", "Walk", 120, 0, true, 1.3],
			["Sing", "Sing", 120, -140, true, 0.0],
			["SingArms", "SingArms", 120, 140, true, 0.0],
		],
		"start": "SingWalk",
		"links": [
			["ToggleSing", "SingWalk", "Walk", "event", 20, 0.5, 0.0, {"key": "K"}],
			["ResumeSing", "Walk", "SingWalk", "event", 20, 0.5, 0.0, {"key": "K"}],
			["PreviewSing", "SingWalk", "Sing", "event", 10, 0.35, 0.0, {"key": "7"}],
			["BackFromSing", "Sing", "SingWalk", "event", 10, 0.35, 0.0, {"key": "7"}],
			["PreviewArms", "SingWalk", "SingArms", "event", 10, 0.35, 0.0, {"key": "8"}],
			["BackFromArms", "SingArms", "SingWalk", "event", 10, 0.35, 0.0, {"key": "8"}],
		],
		"layers": [{
			"id": "SingWalk",
			"items": [
				{"clip": "Sing", "bone": "Bip01 Spine1", "weight": 1.0, "weight_var": "SingWeight", "additive": false, "partition": "upper_body"},
				{"clip": "SingArms", "bone": "Bip01 L Clavicle", "weight": 1.0, "weight_var": "ArmsWeight", "additive": false, "partition": "left_arm"},
				{"clip": "SingArms", "bone": "Bip01 R Clavicle", "weight": 1.0, "weight_var": "ArmsWeight", "additive": false, "partition": "right_arm"},
			],
		}],
	})

	# === 6. Ninja (All 15 Official HKBs, m_duration=0.2..0.5s) ===
	_begin("Ninja", "Ninja 00 쨌 Character Proxy", "34d399", {
		"file": "Ninja_00_CharacterProxy.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "MoveSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0}],
		"states": [["Idle", "Idle", -160, 0, true, 0.0], ["Walk", "Walk", 60, -80, true, 1.8], ["Run", "Run", 260, 0, true, 4.2]],
		"start": "Idle",
		"links": [
			["WalkGo", "Idle", "Walk", "walking", 12, 0.2],
			["RunGo", "Idle", "Run", "running", 14, 0.2],
			["WalkStop", "Walk", "Idle", "idle", 12, 0.25],
			["Sprint", "Walk", "Run", "running", 20, 0.2],
			["WalkFromRun", "Run", "Walk", "walking", 18, 0.2],
			["DropRun", "Run", "Idle", "idle", 15, 0.25],
		],
	})

	_begin("Ninja", "Ninja 03 쨌 LookAt IK", "2dd4bf", {
		"file": "Ninja_03_LookAtIk.json",
		"rig": {"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine1", "height": 0.05, "weight": 0.85, "look_bone": "Bip01 Head", "aim_x_var": "LookAtTargetX", "aim_y_var": "LookAtTargetY", "aim_weight": 0.9},
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [
			{"id": "LookAtOn", "type": "bool", "value": true},
			{"id": "LookAtTargetX", "type": "float", "value": 0.8, "min": -3.0, "max": 3.0},
			{"id": "LookAtTargetY", "type": "float", "value": 1.5, "min": 0.0, "max": 3.0},
			{"id": "LookAtTargetZ", "type": "float", "value": -2.5, "min": -5.0, "max": 5.0},
		],
		"states": [["Idle", "Idle", -140, 0, true, 0.0], ["Scan", "Scan", 140, 0, true, 0.0]],
		"start": "Scan",
		"links": [
			["ToIdle", "Scan", "Idle", "event", 15, 0.3, 0.0, {"key": "L"}],
			["ToScan", "Idle", "Scan", "event", 15, 0.3, 0.0, {"key": "L"}],
		],
		"state_scripts": [["Scan", {"on_pre_update": "on_update_look_at"}]],
	})

	var ninja_att_rig := ninja_rig.duplicate()
	ninja_att_rig["hand_right"] = "Bip01 R Hand"
	_begin("Ninja", "Ninja 04 쨌 Attachments", "10b981", {
		"file": "Ninja_04_Attachments.json",
		"rig": ninja_att_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "StaffAttached", "type": "bool", "value": true}],
		"states": [["Idle", "Idle", -160, 0, true, 0.0], ["FightIdle", "FightIdle", 80, 0, true, 0.0], ["KickRight", "KickRight", 300, 0, false, 0.0]],
		"start": "FightIdle",
		"links": [
			["ToggleAttach", "FightIdle", "Idle", "event", 20, 0.25, 0.0, {"key": "Q"}],
			["ReAttach", "Idle", "FightIdle", "event", 20, 0.25, 0.0, {"key": "Q"}],
			["Strike", "FightIdle", "KickRight", "event", 25, 0.15, 0.0, {"key": "F"}],
			["Recover", "KickRight", "FightIdle", "finished", 15, 0.2],
		],
		"attachments": [{"id": "NinjaStaff", "bone": "Bip01 R Hand", "asset": "", "shape": "staff", "offset": [0.0, 0.0, 0.0], "rotation": [0, 0, 90], "scale": 1.15, "ragdoll_detach": false, "enabled_var": "StaffAttached"}],
		"state_scripts": [["FightIdle", {"on_activate": "on_activate_attachment"}]],
	})

	_begin("Ninja", "Ninja 05 쨌 Ragdoll Attachments", "059669", {
		"file": "Ninja_05_RagdollAttachments.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "StaffAttached", "type": "bool", "value": true}, {"id": "isTouchingGround", "type": "bool", "value": true}],
		"states": [
			["FightIdle", "FightIdle", -180, 0, true, 0.0],
			["Knockdown", "Knockdown", 60, 0, false, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.0, "damping": 0.6, "friction": 0.5}],
			["GetupFront", "GetupFront", 280, 0, false, 0.0, "", {"phys_mode": "recover"}],
		],
		"start": "FightIdle",
		"links": [
			["DropRagdoll", "FightIdle", "Knockdown", "event", 30, 0.20, 0.0, {"key": "Z"}],
			["CollapseX", "FightIdle", "Knockdown", "sensor:collapse", 28, 0.20],
			["StandUp", "Knockdown", "GetupFront", "event", 20, 0.25, 0.0, {"key": "G"}],
			["StandUpFront", "Knockdown", "GetupFront", "sensor:rise_front", 22, 0.25],
			["DoneGetup", "GetupFront", "FightIdle", "finished", 15, 0.25],
		],
		"attachments": [{"id": "DetachStaff", "bone": "Bip01 R Hand", "asset": "", "shape": "staff", "offset": [0, 0, 0], "rotation": [0, 0, 90], "scale": 1.15, "ragdoll_detach": true, "enabled_var": "StaffAttached"}],
		"state_scripts": [["Knockdown", {"on_activate": "on_activate_knockdown"}], ["GetupFront", {"on_activate": "on_activate_getup"}]],
	})

	_begin("Ninja", "Ninja 07 쨌 Multiple Controllers", "14b8a6", {
		"file": "Ninja_07_MultipleControllers.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "PoweredRagdoll", "type": "bool", "value": true}, {"id": "RagdollGain", "type": "float", "value": 0.85, "min": 0.0, "max": 1.0}],
		"states": [
			["Keyframe", "Walk", -220, 0, true, 1.8],
			["PoweredRagdoll", "FightIdle", 40, -90, true, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.85, "damping": 2.0, "friction": 0.7}],
			["RigidRagdoll", "Knockdown", 40, 100, false, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.0, "damping": 0.6, "friction": 0.5}],
		],
		"start": "Keyframe",
		"links": [
			["ToPowered", "Keyframe", "PoweredRagdoll", "event", 20, 0.2, 0.0, {"key": "7"}],
			["ToRigid", "PoweredRagdoll", "RigidRagdoll", "event", 20, 0.2, 0.0, {"key": "8"}],
			["ToKeyframe", "RigidRagdoll", "Keyframe", "event", 20, 0.3, 0.0, {"key": "9"}],
		],
		"state_scripts": [["PoweredRagdoll", {"on_activate": "on_activate_powered_ragdoll"}]],
	})

	_begin("Ninja", "Ninja 08 쨌 Control Palettes", "0d9488", {
		"file": "Ninja_08_ControlPalettes.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "PaletteIndex", "type": "int", "value": 0, "min": 0, "max": 2}, {"id": "combatStance", "type": "bool", "value": false}],
		"states": [
			["Idle", "Idle", -160, 0, true, 0.0],
			["Wave", "Wave", 100, -80, false, 0.0],
			["Knockdown", "Knockdown", 100, 100, false, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.25, "damping": 1.0}],
		],
		"start": "Idle",
		"links": [
			["DoWave", "Idle", "Wave", "event", 20, 0.2, 0.0, {"key": "H"}],
			["WaveDone", "Wave", "Idle", "finished", 15, 0.2],
			["Ragdoll", "Idle", "Knockdown", "event", 25, 0.2, 0.0, {"key": "Z"}],
			["CollapseX", "Idle", "Knockdown", "sensor:collapse", 24, 0.2],
			["Reset", "Knockdown", "Idle", "event", 20, 0.3, 0.0, {"key": "G"}],
		],
	})

	_begin("Ninja", "Ninja 09 쨌 Manual Selector Test", "06b6d4", {
		"file": "Ninja_09_ManualSelectorTest.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "SelectorIndex", "type": "int", "value": 0, "min": 0, "max": 2}],
		"states": [
			["SelectorIdle", "Idle", -160, 0, true, 0.0],
			["IdleImpatient", "IdleImpatient", -160, -140, true, 0.0],
			["Scan", "Scan", -160, 140, true, 0.0],
			["KickLeft", "KickLeft", 140, 0, false, 0.0],
		],
		"start": "SelectorIdle",
		"links": [
			["Trigger", "SelectorIdle", "KickLeft", "event", 20, 0.2, 0.0, {"key": "F"}],
			["Done", "KickLeft", "SelectorIdle", "finished", 15, 0.2],
			["Alt1", "SelectorIdle", "IdleImpatient", "event", 10, 0.2, 0.0, {"key": "7"}],
			["Alt1B", "IdleImpatient", "SelectorIdle", "event", 10, 0.2, 0.0, {"key": "7"}],
			["Alt2", "SelectorIdle", "Scan", "event", 10, 0.2, 0.0, {"key": "8"}],
			["Alt2B", "Scan", "SelectorIdle", "event", 10, 0.2, 0.0, {"key": "8"}],
		],
		"generators": [{"id": "SelectorIdle", "kind": "selector", "clips": ["SelectorIdle", "IdleImpatient", "Scan"], "params": {"var": "SelectorIndex"}}],
	})

	_begin("Ninja", "Ninja 쨌 Fighting Moveset", "22c55e", {
		"file": "Ninja_Fighting.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "combatStance", "type": "bool", "value": true}],
		"states": [
			["FightIdle", "FightIdle", -160, 0, true, 0.0],
			["KickLeft", "KickLeft", 120, -100, false, 0.0],
			["KickRight", "KickRight", 120, 0, false, 0.0],
			["KickSoccer", "KickSoccer", 120, 100, false, 0.0],
		],
		"start": "FightIdle",
		"links": [
			["K1", "FightIdle", "KickLeft", "event", 20, 0.15, 0.0, {"key": "7"}],
			["K2", "FightIdle", "KickRight", "event", 20, 0.15, 0.0, {"key": "8"}],
			["K3", "FightIdle", "KickSoccer", "event", 20, 0.15, 0.0, {"key": "9"}],
			["R1", "KickLeft", "FightIdle", "finished", 15, 0.2],
			["R2", "KickRight", "FightIdle", "finished", 15, 0.2],
			["R3", "KickSoccer", "FightIdle", "finished", 15, 0.2],
		],
	})

	var ninja_fik := ninja_rig.duplicate()
	ninja_fik["slope_align"] = true
	ninja_fik["weight"] = 1.0
	_begin("Ninja", "Ninja 쨌 Foot IK Controls", "84cc16", {
		"file": "Ninja_FootIkControls.json",
		"rig": ninja_fik,
		"script": "res://scripts/ninja_behavior.gd",
		"states": [["Idle", "Idle", -120, 0, true, 0.0], ["Walk", "Walk", 140, 0, true, 1.8]],
		"start": "Idle",
		"links": [
			["Go", "Idle", "Walk", "running", 12, 0.2],
			["GoSlow", "Idle", "Walk", "walking", 10, 0.2],
			["Stop", "Walk", "Idle", "idle", 12, 0.25],
		],
	})

	_begin("Ninja", "Ninja 쨌 PoseMatching Getup", "16a34a", {
		"file": "Ninja_Getup.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "RagdollActive", "type": "bool", "value": false}, {"id": "isTouchingGround", "type": "bool", "value": true}],
		"states": [
			["Idle", "Idle", -240, 0, true, 0.0],
			["Knockdown", "Knockdown", 0, 0, false, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.0, "damping": 0.6}],
			["GetupMatch", "GetupFront", 240, 0, false, 0.0, "", {"phys_mode": "recover"}],
		],
		"start": "Idle",
		"links": [
			["Fall", "Idle", "Knockdown", "event", 25, 0.2, 0.0, {"key": "Z"}],
			["CollapseX", "Idle", "Knockdown", "sensor:collapse", 24, 0.2],
			["Getup", "Knockdown", "GetupMatch", "event", 25, 0.25, 0.0, {"key": "G"}],
			["Recovered", "GetupMatch", "Idle", "finished", 15, 0.25],
		],
		"generators": [{"id": "GetupMatch", "kind": "pose_matching", "clips": ["GetupFront", "GetupBack"], "params": {"auto_select": true}}],
		"state_scripts": [["Knockdown", {"on_activate": "on_activate_knockdown"}], ["GetupMatch", {"on_activate": "on_activate_getup"}]],
	})

	_begin("Ninja", "Ninja 쨌 Global Transition Test", "0f766e", {
		"file": "Ninja_GlobalTransitionTest.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["Walk", "Walk", 40, -90, true, 1.8],
			["Wave", "Wave", 40, 90, false, 0.0],
		],
		"start": "Idle",
		"links": [
			["Go", "Idle", "Walk", "running", 12, 0.2],
			["GoSlow", "Idle", "Walk", "walking", 10, 0.2],
			["Stop", "Walk", "Idle", "idle", 12, 0.25],
			["GlobalWave", "*", "Wave", "event", 50, 0.2, 0.0, {"key": "H"}],
			["WaveEnd", "Wave", "Idle", "finished", 15, 0.25],
		],
	})

	var ninja_hand := ninja_rig.duplicate()
	ninja_hand["hand_left"] = "Bip01 L Hand"
	ninja_hand["hand_right"] = "Bip01 R Hand"
	ninja_hand["hand_weight"] = 1.0
	_begin("Ninja", "Ninja 쨌 Hand IK Controls", "22d3ee", {
		"file": "Ninja_HandIkControls.json",
		"rig": ninja_hand,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [
			{"id": "HandIkOn", "type": "bool", "value": true},
			{"id": "HandIkWeight", "type": "float", "value": 1.0, "min": 0.0, "max": 1.0},
			{"id": "LeftHandTargetX", "type": "float", "value": 0.25, "min": -1.5, "max": 1.5},
			{"id": "LeftHandTargetY", "type": "float", "value": 1.25, "min": 0.0, "max": 2.5},
			{"id": "RightHandTargetX", "type": "float", "value": -0.25, "min": -1.5, "max": 1.5},
			{"id": "RightHandTargetY", "type": "float", "value": 1.25, "min": 0.0, "max": 2.5},
		],
		"states": [["HandIkIdle", "FightIdle", -120, 0, true, 0.0], ["Walk", "Walk", 140, 0, true, 1.6]],
		"start": "HandIkIdle",
		"links": [
			["Walk", "HandIkIdle", "Walk", "running", 12, 0.2],
			["WalkSlow", "HandIkIdle", "Walk", "walking", 10, 0.2],
			["Stop", "Walk", "HandIkIdle", "idle", 12, 0.25],
		],
		"state_scripts": [["HandIkIdle", {"on_pre_update": "on_update_hand_ik"}]],
	})

	_begin("Ninja", "Ninja 쨌 Directional Move", "10b981", {
		"file": "Ninja_Move.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"states": [
			["Idle", "Idle", -200, 0, true, 0.0],
			["WalkFwd", "Walk", 40, -100, true, 1.8],
			["WalkBack", "WalkBackward", 40, 100, true, 1.4],
			["StrafeL", "StrafeLeft", 260, -100, true, 1.5],
			["StrafeR", "StrafeRight", 260, 100, true, 1.5],
		],
		"start": "Idle",
		"links": [
			["Fwd", "Idle", "WalkFwd", "held:forward", 15, 0.2],
			["FwdStop", "WalkFwd", "Idle", "released:forward", 15, 0.2],
			["Back", "Idle", "WalkBack", "held:back", 15, 0.2],
			["BackStop", "WalkBack", "Idle", "released:back", 15, 0.2],
			["Left", "Idle", "StrafeL", "held:left", 15, 0.2],
			["LeftStop", "StrafeL", "Idle", "released:left", 15, 0.2],
			["Right", "Idle", "StrafeR", "held:right", 15, 0.2],
			["RightStop", "StrafeR", "Idle", "released:right", 15, 0.2],
		],
	})

	_begin("Ninja", "Ninja 쨌 Proxy Controls", "059669", {
		"file": "Ninja_ProxyControls.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"states": [["Idle", "Idle", -160, 0, true, 0.0], ["Run", "Run", 140, 0, true, 4.2]],
		"start": "Idle",
		"links": [
			["Go", "Idle", "Run", "running", 12, 0.2],
			["GoSlow", "Idle", "Run", "walking", 10, 0.2],
			["Stop", "Run", "Idle", "idle", 12, 0.25],
		],
	})

	_begin("Ninja", "Ninja 쨌 Random Selector", "34d399", {
		"file": "Ninja_Random.json",
		"rig": ninja_rig,
		"script": "res://scripts/ninja_behavior.gd",
		"vars": [{"id": "RandomIndex", "type": "int", "value": 0, "min": 0, "max": 2}],
		"states": [
			["IdleRandom", "Idle", -140, 0, true, 0.0],
			["IdleImpatient", "IdleImpatient", -140, -140, true, 0.0],
			["IdleInterrupt", "IdleInterrupt", -140, 140, false, 0.0],
			["Action", "Scan", 140, 0, false, 0.0],
		],
		"start": "IdleRandom",
		"links": [
			["PickRandom", "IdleRandom", "Action", "event", 20, 0.2, 0.0, {"key": "F"}],
			["Return", "Action", "IdleRandom", "finished", 15, 0.25],
			["Imp1", "IdleRandom", "IdleImpatient", "event", 10, 0.2, 0.0, {"key": "7"}],
			["Imp1B", "IdleImpatient", "IdleRandom", "event", 10, 0.2, 0.0, {"key": "7"}],
			["Int2", "IdleRandom", "IdleInterrupt", "event", 10, 0.2, 0.0, {"key": "8"}],
			["Int2B", "IdleInterrupt", "IdleRandom", "finished", 15, 0.2],
		],
		"generators": [{"id": "IdleRandom", "kind": "selector", "clips": ["IdleRandom", "IdleImpatient", "IdleInterrupt"], "params": {"var": "RandomIndex"}}],
		"state_scripts": [["IdleRandom", {"on_activate": "on_activate_random_select"}]],
	})

	# === 7. Orcs (3 HKBs, m_duration=0.2..0.4s) ===
	_begin("Orc_Captain", "Orcs 쨌 Captain Twist & Sword", "f97316", {
		"file": "Orcs_Captain.json",
		"rig": {"left": "Orc_Bip01 L Foot", "right": "Orc_Bip01 R Foot", "torso": "Orc_Bip01 Spine1", "height": 0.05, "weight": 0.85, "twist_bone": "Orc_Bip01 Spine1", "twist_axis": "Y"},
		"script": "res://scripts/orcs_behavior.gd",
		"vars": [
			{"id": "HasWeapon", "type": "bool", "value": true},
			{"id": "WeaponSensed", "type": "bool", "value": false},
			{"id": "TwistAngle", "type": "float", "value": 12.0, "min": -45.0, "max": 45.0},
			{"id": "IsRagdoll", "type": "bool", "value": false},
		],
		"states": [
			["Idle", "Idle", -240, 0, true, 0.0],
			["Jog", "Jog", 0, -100, true, 3.2],
			["Slash", "SlashIdle", 0, 100, false, 0.0],
			["Taunt", "Taunt", 240, -100, false, 0.0],
			["Ragdoll", "GetupQuick", 240, 220, false, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.75, "damping": 2.0}],
			["Getup", "GetupQuick", 240, 100, false, 0.0, "", {"phys_mode": "recover"}],
		],
		"start": "Idle",
		"links": [
			["Move", "Idle", "Jog", "running", 12, 0.25],
			["MoveSlow", "Idle", "Jog", "walking", 10, 0.25],
			["Stop", "Jog", "Idle", "idle", 12, 0.3],
			["SlashGo", "Idle", "Slash", "event", 25, 0.2, 0.0, {"key": "F"}],
			["SlashEnd", "Slash", "Idle", "finished", 15, 0.25],
			["Roar", "Idle", "Taunt", "event", 20, 0.2, 0.0, {"key": "T"}],
			["RoarEnd", "Taunt", "Idle", "finished", 15, 0.25],
			["FallRag", "Idle", "Ragdoll", "sensor:collapse", 24, 0.2],
			["FallEv", "Idle", "Ragdoll", "event", 22, 0.2, 0.0, {"key": "Z"}],
			["RecoverFromRag", "Ragdoll", "Getup", "event", 25, 0.25, 0.0, {"key": "G"}],
			["FallRecover", "Idle", "Getup", "event", 20, 0.2, 0.0, {"key": "G"}],
			["Recovered", "Getup", "Idle", "finished", 15, 0.25],
		],
		"attachments": [{"id": "CaptainSword", "bone": "Orc_Bip01 R Hand", "asset": "", "shape": "sword", "offset": [0, 0, -0.25], "rotation": [12, 0, 0], "scale": 1.35, "ragdoll_detach": true, "enabled_var": "HasWeapon"}],
		"state_scripts": [["Idle", {"on_pre_update": "on_captain_weapon_sense"}], ["Ragdoll", {"on_activate": "on_activate_ragdoll"}]],
	})

	_begin("Orc_Grunt", "Orcs 쨌 Grunt Timers & Getup", "ef4444", {
		"file": "Orcs_Grunt.json",
		"rig": {"left": "Orc_Bip01 L Foot", "right": "Orc_Bip01 R Foot", "torso": "Orc_Bip01 Spine1", "height": 0.05, "weight": 0.85},
		"script": "res://scripts/orcs_behavior.gd",
		"vars": [
			{"id": "StaggerTimer", "type": "float", "value": 0.0, "min": 0.0, "max": 10.0},
			{"id": "Health", "type": "float", "value": 100.0, "min": 0.0, "max": 100.0},
			{"id": "LowHealth", "type": "bool", "value": false},
			{"id": "IsRagdoll", "type": "bool", "value": false},
		],
		"states": [
			["Idle", "Idle", -240, 0, true, 0.0],
			["Jog", "Jog", 0, -110, true, 3.0],
			["HitBack", "HitBack", 0, 110, false, 0.0],
			["GetupMatch", "GetupFront", 240, 110, false, 0.0],
		],
		"start": "Idle",
		"links": [
			["Move", "Idle", "Jog", "running", 12, 0.2],
			["MoveSlow", "Idle", "Jog", "walking", 10, 0.2],
			["Stop", "Jog", "Idle", "idle", 12, 0.3],
			["Stagger", "Idle", "HitBack", "event", 25, 0.2, 0.0, {"key": "H"}],
			["ToGetup", "HitBack", "GetupMatch", "event", 22, 0.25],
			["HitDone", "HitBack", "GetupMatch", "finished", 18, 0.25],
			["Recover", "GetupMatch", "Idle", "finished", 15, 0.3],
		],
		"generators": [{"id": "GetupMatch", "kind": "pose_matching", "clips": ["GetupFront", "GetupBack"], "params": {"auto_select": true}}],
		"state_modifiers": [
			{"id": "HitBack", "items": [{"kind": "timer", "params": {"seconds": 0.85, "event": "ToGetup"}}, {"kind": "delayed", "params": {"delay": 0.25}}]},
			{"id": "Idle", "items": [{"kind": "expression", "params": {"expr": "Health < 30 -> LowHealth"}}]},
		],
		"state_scripts": [["Idle", {"on_pre_update": "on_grunt_stagger_update"}], ["GetupMatch", {"on_activate": "on_grunt_getup_activate"}]],
	})

	_begin("Orc_Troll", "Orcs 쨌 Troll Shake & Particle", "dc2626", {
		"file": "Orcs_Troll.json",
		"rig": {"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine1", "height": 0.05, "weight": 0.85, "look_bone": "Bip01 Head"},
		"script": "res://scripts/orcs_behavior.gd",
		"vars": [
			{"id": "LookAtOn", "type": "bool", "value": true},
			{"id": "SlamCount", "type": "int", "value": 0, "min": 0, "max": 999},
			{"id": "IsRagdoll", "type": "bool", "value": false},
		],
		"states": [
			["Idle", "Idle", -220, 0, true, 0.0],
			["Walk", "Walk", 40, -100, true, 1.5],
			["SlamTwo", "SlamTwo", 40, 100, false, 0.0],
			["Roar", "Roar", 280, 0, false, 0.0],
			["Ragdoll", "KnockedDown", 280, 160, false, 0.0, "", {"phys_mode": "ragdoll", "drive": 0.0, "damping": 0.8}],
		],
		"start": "Idle",
		"links": [
			["Stomp", "Idle", "Walk", "running", 12, 0.3],
			["StompWalk", "Idle", "Walk", "walking", 10, 0.3],
			["Halt", "Walk", "Idle", "idle", 12, 0.3],
			["HammerSlam", "Idle", "SlamTwo", "event", 30, 0.2, 0.0, {"key": "F"}],
			["SlamDone", "SlamTwo", "Idle", "finished", 15, 0.3],
			["RoarGo", "Idle", "Roar", "event", 25, 0.2, 0.0, {"key": "R"}],
			["RoarDone", "Roar", "Idle", "finished", 15, 0.3],
			["Collapse", "Idle", "Ragdoll", "sensor:collapse", 24, 0.2],
			["StandUp", "Ragdoll", "Idle", "event", 20, 0.4, 0.0, {"key": "G"}],
		],
		"event_payloads": [
			{"event": "HammerSlam", "kind": "camera_shake", "value": 1.0, "intensity": 0.45, "duration": 0.55},
			{"event": "RoarGo", "kind": "particle", "value": 1.0, "intensity": 0.80, "duration": 0.70},
		],
		"state_scripts": [["SlamTwo", {"on_activate": "on_troll_slam_activate"}], ["Ragdoll", {"on_activate": "on_activate_ragdoll"}]],
	})

	# === 8. Retargeting (3 HKBs) ===
	_begin("Retarget_Boy", "Retarget 쨌 Different Size Rigs", "a855f7", {
		"file": "Retargeting_DifferentSize.json",
		"rig": retarget_rig,
		"script": "res://scripts/retargeting_behavior.gd",
		"vars": [{"id": "RetargetActive", "type": "bool", "value": true}],
		"states": [
			["Walk", "Walk", -160, 0, true, 1.6],
			["WalkSlow", "WalkSlow", 80, -90, true, 0.9],
			["RunJump", "RunJump", 80, 90, false, 2.2, "", {"launch": 4.8}],
		],
		"start": "Walk",
		"links": [
			["SlowDown", "Walk", "WalkSlow", "event", 15, 0.2, 0.0, {"key": "Q"}],
			["SpeedUp", "WalkSlow", "Walk", "event", 15, 0.2, 0.0, {"key": "Q"}],
			["JumpSpace", "Walk", "RunJump", "jumping", 24, 0.12],
			["Jump", "Walk", "RunJump", "event", 20, 0.12, 0.0, {"key": "F"}],
			["Land", "RunJump", "Walk", "finished", 15, 0.2],
		],
		"anim_set": {"active_set": "Retarget_Boy", "sets": {
			"Retarget_Boy": {"Walk": "Walk", "WalkSlow": "WalkSlow", "RunJump": "RunJump"},
			"Retarget_Girl": {"Walk": "Walk", "WalkSlow": "WalkSlow", "RunJump": "Dive"},
			"Retarget_Male_Nocape": {"Walk": "Walk", "WalkSlow": "WalkSlow", "RunJump": "RunJump"},
		}},
	})

	var retarget_pony := retarget_rig.duplicate()
	retarget_pony["jiggler_bones"] = ["Ponytail 1", "Ponytail 2", "Ponytail 3"]
	_begin("Retarget_Female_Ponytail", "Retarget 쨌 Same Trunk Different Leaf", "ec4899", {
		"file": "Retargeting_SameTrunkDifferentLeaf.json",
		"rig": retarget_pony,
		"script": "res://scripts/retargeting_behavior.gd",
		"vars": [{"id": "RetargetActive", "type": "bool", "value": true}],
		"states": [["Walk", "Walk", -140, 0, true, 1.6], ["WalkBack", "WalkBack", 140, 0, true, 1.2], ["Dive", "Dive", 0, 140, false, 2.5, "", {"launch": 3.5}]],
		"start": "Walk",
		"links": [
			["Reverse", "Walk", "WalkBack", "held:back", 15, 0.2],
			["Forward", "WalkBack", "Walk", "released:back", 15, 0.2],
			["DiveJump", "Walk", "Dive", "jumping", 26, 0.12],
			["DiveGo", "Walk", "Dive", "event", 25, 0.12, 0.0, {"key": "F"}],
			["DiveDone", "Dive", "Walk", "finished", 15, 0.2],
		],
	})

	var retarget_cape := retarget_rig.duplicate()
	retarget_cape["jiggler_bones"] = ["Cape L 0", "Cape L 1", "Cape L 2"]
	_begin("Retarget_Male_Cape", "Retarget 쨌 Superset/Subset Bones", "8b5cf6", {
		"file": "Retargeting_SupersetSubset.json",
		"rig": retarget_cape,
		"script": "res://scripts/retargeting_behavior.gd",
		"vars": [{"id": "RetargetActive", "type": "bool", "value": true}],
		"states": [["CapeWalk", "CapeWalk", -140, 0, true, 1.7], ["NinjaWalk", "NinjaWalk", 140, 0, true, 1.9]],
		"start": "CapeWalk",
		"links": [
			["SwitchClip", "CapeWalk", "NinjaWalk", "event", 20, 0.25, 0.0, {"key": "N"}],
			["SwitchBack", "NinjaWalk", "CapeWalk", "event", 20, 0.25, 0.0, {"key": "N"}],
		],
	})

	# === 9. SiegeFiend (2 HKBs, m_duration=0.2..0.3s, directional Move+Turn) ===
	_begin("SiegeFiend", "SiegeFiend 쨌 Quadruped Foot IK", "b45309", {
		"file": "SiegeFiend_Quadruped.json",
		"rig": {
			"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine", "height": 0.12, "weight": 0.90,
			"front_left": "Bip01 L Hand", "front_right": "Bip01 R Hand",
			"back_left": "Bip01 L Foot", "back_right": "Bip01 R Foot",
			"world_gain": 1.0, "slope_align": true,
		},
		"script": "res://scripts/siege_fiend_behavior.gd",
		"vars": [
			{"id": "FootIkEnabled", "type": "bool", "value": true},
			{"id": "WalkSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 5.0},
			{"id": "SlopePitchDeg", "type": "float", "value": 0.0, "min": -30.0, "max": 30.0},
		],
		"states": [
			["Neutral", "Neutral", -200, 0, true, 0.0],
			["MoveForward", "MoveForward", 60, 0, true, 2.6],
			["TurnLeft", "TurnLeft", 60, -130, true, 0.0],
			["TurnRight", "TurnRight", 60, 130, true, 0.0],
		],
		"start": "Neutral",
		"links": [
			["Forward", "Neutral", "MoveForward", "held:forward", 12, 0.25],
			["Halt", "MoveForward", "Neutral", "released:forward", 12, 0.25],
			["TurnL", "Neutral", "TurnLeft", "held:left", 14, 0.2],
			["TurnLDone", "TurnLeft", "Neutral", "released:left", 14, 0.2],
			["TurnR", "Neutral", "TurnRight", "held:right", 14, 0.2],
			["TurnRDone", "TurnRight", "Neutral", "released:right", 14, 0.2],
		],
		"state_modifiers": [
			{"id": "TurnLeft", "items": [{"kind": "rotate_character", "params": {"speed_deg": 65.0}}]},
			{"id": "TurnRight", "items": [{"kind": "rotate_character", "params": {"speed_deg": -65.0}}]},
		],
	})

	_begin("SiegeFiend", "SiegeFiend 쨌 Less World Gain", "d97706", {
		"file": "SiegeFiend_QuadrupedLessWorldGain.json",
		"rig": {
			"left": "Bip01 L Foot", "right": "Bip01 R Foot", "torso": "Bip01 Spine", "height": 0.12, "weight": 0.90,
			"front_left": "Bip01 L Hand", "front_right": "Bip01 R Hand",
			"back_left": "Bip01 L Foot", "back_right": "Bip01 R Foot",
			"world_gain": 0.35, "slope_align": true,
		},
		"script": "res://scripts/siege_fiend_behavior.gd",
		"vars": [
			{"id": "FootIkEnabled", "type": "bool", "value": true},
			{"id": "WalkSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 5.0},
		],
		"states": [["Neutral", "Neutral", -160, 0, true, 0.0], ["MoveForward", "MoveForward", 140, 0, true, 2.4]],
		"start": "Neutral",
		"links": [
			["Forward", "Neutral", "MoveForward", "running", 12, 0.25],
			["ForwardWalk", "Neutral", "MoveForward", "walking", 10, 0.25],
			["Halt", "MoveForward", "Neutral", "idle", 12, 0.3],
		],
	})

	# === 10. Soldier Remaining 1 HKB (m_duration=0.23..0.4s) ===
	_begin("Soldier", "Soldier 쨌 FireTeamLeader Layers", "3b82f6", {
		"file": "Soldier_FireTeamLeader_Layers.json",
		"rig": {"left": "Ankle_L", "right": "Ankle_R", "torso": "Chest_M", "height": 0.05, "weight": 0.85, "hand_left": "Wrist_L", "hand_right": "Wrist_R", "hand_weight": 0.85, "jiggler_bones": ["Head_M"]},
		"script": "res://scripts/soldier_behavior.gd",
		"vars": [
			{"id": "WeaponMode", "type": "int", "value": 1, "min": 0, "max": 1},
			{"id": "UpperBodyLayerWeight", "type": "float", "value": 1.0, "min": 0.0, "max": 1.0},
			{"id": "LinearSpeed", "type": "float", "value": 0.0, "min": 0.0, "max": 6.0},
			{"id": "AimWeight", "type": "float", "value": 0.8, "min": 0.0, "max": 1.0},
			{"id": "AimX", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
			{"id": "AimY", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
		],
		"states": [
			["Breathe", "Breathe", -240, 0, true, 0.0],
			["EngagedWalk", "EngagedWalk", 20, -100, true, 1.8],
			["EngagedUpperBody", "EngagedUpperBody", 20, -240, true, 0.0],
			["HandSignalFreeze", "HandSignalFreeze", 20, 100, false, 0.0],
			["HandSignalMoveUp", "HandSignalMoveUp", 260, 100, false, 0.0],
			["HandSignalStop", "HandSignalStop", 260, -100, false, 0.0],
		],
		"start": "Breathe",
		"links": [
			["Move", "Breathe", "EngagedWalk", "running", 12, 0.233],
			["MoveWalk", "Breathe", "EngagedWalk", "walking", 10, 0.233],
			["Stop", "EngagedWalk", "Breathe", "idle", 12, 0.4],
			["EngagedPose", "Breathe", "EngagedUpperBody", "event", 12, 0.23, 0.0, {"key": "E"}],
			["EngagedPoseBack", "EngagedUpperBody", "Breathe", "event", 12, 0.23, 0.0, {"key": "E"}],
			["SignalFreeze", "Breathe", "HandSignalFreeze", "event", 25, 0.23, 0.0, {"key": "7"}],
			["SignalMoveUp", "Breathe", "HandSignalMoveUp", "event", 25, 0.23, 0.0, {"key": "8"}],
			["SignalStop", "Breathe", "HandSignalStop", "event", 25, 0.23, 0.0, {"key": "9"}],
			["FreezeDone", "HandSignalFreeze", "Breathe", "finished", 15, 0.3],
			["MoveUpDone", "HandSignalMoveUp", "Breathe", "finished", 15, 0.3],
			["StopDone", "HandSignalStop", "Breathe", "finished", 15, 0.3],
		],
		"layers": [{
			"id": "EngagedWalk",
			"items": [
				{"clip": "EngagedUpperBody", "bone": "Chest_M", "weight": 1.0, "weight_var": "UpperBodyLayerWeight", "additive": false, "partition": "upper_body"},
			],
		}],
		"state_scripts": [["Breathe", {"on_pre_update": "on_layers_update"}], ["EngagedWalk", {"on_pre_update": "on_layers_update", "on_generate": "on_locomotion_generate"}]],
	})

func _initialize() -> void:
	_build_all()
	print("BUILD_ALL_HAVOK_BEHAVIORS_DONE built=%d failed=%d" % [_built, _failed])
	quit(0 if _failed == 0 else 1)
