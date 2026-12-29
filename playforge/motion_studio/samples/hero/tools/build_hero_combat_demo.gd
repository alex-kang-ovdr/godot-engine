@tool
extends SceneTree

# Builds the upgraded Hero Combat Demo on top of the existing exact-HKC-parity Hero.json:
#   - Preserves ALL 34 original Hero states, 41-bone SwordLayer mask, Broadsword SheathBack<->RightArmPalm,
#     Scabbard, and 4-dir SwordAttack selector (including SwordAttack180).
#   - Adds Ground Attacks (MeleeKick 4-dir, SwordExtend 3-clip, AirLauncher),
#     Hit Physics (hit_springs, NMStagger w/ NM.ActiveBalance, Ragdoll w/ NM.PoweredDrive+NM.Protect),
#     Aerial Combat (AirChase, AirAttack multi-hit juggle, AirSlam downward spike, LandHard),
#     and 4-Direction Fallen Pose-Matched Recovery (Front / Back / Left / Right dedicated clips).
#   - Exports Authoring v6 SSOT for Hero & HeroPartner + runs MotionCooker.

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const ModCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const Cooker := preload("res://addons/motion_studio/cook/motion_cooker.gd")

const EXTRA_CLIPS := [
	"Hero_GetUp_Front",
	"Hero_GetUp_Back",
	"Hero_GetUp_Left",
	"Hero_GetUp_Right",
	"Hero_AirLauncher",
	"Hero_AirAttack",
	"Hero_AirSlam",
	"Hero_Guard",
	"Hero_HitReact",
	"Hero_AirRecoil",
	"MeleeKick0",
	"MeleeKick90",
	"MeleeKick180",
	"MeleeKick270",
	"SwordExtend",
	"SwordExtend01",
	"SwordExtend02",
	"InAirToLandHard",
	"InAirFromBigJump",
]

const UPPER_7_BONES := [
	"Spine2", "Ribcage", "Head",
	"LeftArmUpperarm", "LeftArmForearm",
	"RightArmUpperarm", "RightArmForearm",
]
const LOWER_6_BONES := [
	"LeftLegThigh1", "LeftLegCalf", "LeftLegFoot",
	"RightLegThigh1", "RightLegCalf", "RightLegFoot",
]

func _write_utf8(res_path: String, text: String) -> void:
	var abs_p := ProjectSettings.globalize_path(res_path)
	DirAccess.make_dir_recursive_absolute(abs_p.get_base_dir())
	var f := FileAccess.open(abs_p, FileAccess.WRITE)
	if f:
		f.store_buffer(text.to_utf8_buffer())
		f.close()

func _do(b: Builder, h: History, w: Node3D, tool_id: String, args: Dictionary) -> bool:
	h.append(tool_id, args, "MCP", 0.0)
	var ok := true
	match tool_id:
		"floor": b.add_floor(w)
		"lighting": b.add_light(w)
		"camera": b.add_camera(w)
		"section": ok = b.add_section(w, str(args.id))
		"character": ok = b.add_actor(w, str(args.asset))
		"rig": ok = b.attach_rig(str(args.get("ragdoll", args.get("sha256", ""))))
		"graph": ok = b.edit_graph(args)
		"bind": ok = b.bind_motion(str(args.slot), str(args.clip))
		"speed":
			if is_instance_valid(b.actor):
				b.actor.run_speed = float(args.value)
		_: ok = false
	if not ok:
		push_error("FAIL [%s] %s -> %s" % [tool_id, JSON.stringify(args), b.error])
		return false
	return true

func _g(b: Builder, h: History, w: Node3D, args: Dictionary) -> bool:
	return _do(b, h, w, "graph", args)

func _add_state(b: Builder, h: History, w: Node3D, id: String, nm: String, clip: String, x: float, y: float, grp: String, loop: bool, mode: String, speed: float, launch: float, extra_pb := {}, extra_phys := {}, tags: Array = []) -> bool:
	if not _g(b, h, w, {"op": "state", "id": id, "name": nm, "x": x, "y": y}):
		return false
	var pb := {"op": "playback", "id": id, "loop": loop, "speed": -1.0, "launch": 0.0}
	for k in extra_pb:
		pb[k] = extra_pb[k]
	if not _g(b, h, w, pb):
		return false
	var phys := {"op": "physics", "id": id, "mode": mode, "gravity": float(extra_phys.get("gravity", 9.8)), "speed": maxf(0.0, speed), "launch": launch}
	for k in ["ccd", "friction", "drive", "damping", "keep_attachments", "physics_root", "ragdoll_controls"]:
		if extra_phys.has(k):
			phys[k] = extra_phys[k]
	if not _g(b, h, w, phys):
		return false
	if not _do(b, h, w, "bind", {"slot": id, "clip": clip}):
		return false
	if grp != "":
		if not _g(b, h, w, {"op": "state_group", "id": id, "group": grp}):
			return false
	if not tags.is_empty():
		if not _g(b, h, w, {"op": "state_tags", "id": id, "tags": tags}):
			return false
	return true

func _link(b: Builder, h: History, w: Node3D, id: String, frm: String, to_s: String, when: String, pri: int, blend: float, val := 0.0, opts := {}) -> bool:
	var a := {"op": "link", "id": id, "from": frm, "to": to_s, "when": when, "priority": pri, "blend": blend, "value": val}
	for k in opts:
		a[k] = opts[k]
	return _g(b, h, w, a)

func _load_base_hero_steps() -> Array:
	var raw_txt := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://Maps/History/Hero.json"))
	var parsed = JSON.parse_string(raw_txt)
	if not (parsed is Dictionary) or not parsed.has("steps"):
		push_error("Failed to read base Hero.json")
		return []
	var base_steps: Array = []
	for s in parsed.steps:
		var t_nm := str(s.get("tool", ""))
		if t_nm == "map_rig":
			continue
		base_steps.append(s)
		# Stop at the original final map_speed step so re-running this script stays 100% idempotent
		if t_nm == "map_speed":
			break
	return base_steps

func _replay_step(b: Builder, h: History, w: Node3D, s: Dictionary) -> bool:
	var t_full := str(s.get("tool", ""))
	var t_short := t_full.trim_prefix("map_")
	var args: Dictionary = (s.get("arguments", {}) as Dictionary).duplicate(true)
	if t_short == "graph" and str(args.get("op", "")) == "playback":
		var spd := float(args.get("speed", -1.0))
		var lnch := float(args.get("launch", 0.0))
		if spd != -1.0 or lnch != 0.0:
			var sid := str(args.get("id", ""))
			var loop_v := bool(args.get("loop", true))
			var pb := {"op": "playback", "id": sid, "loop": loop_v, "speed": -1.0, "launch": 0.0}
			for extra_k in ["clip_speed", "speed_var", "mirror"]:
				if args.has(extra_k):
					pb[extra_k] = args[extra_k]
			if not _do(b, h, w, "graph", pb):
				return false
			return _do(b, h, w, "graph", {
				"op": "physics",
				"id": sid,
				"mode": ("motion" if loop_v else "once"),
				"gravity": 9.8,
				"speed": maxf(0.0, spd),
				"launch": lnch,
			})
	var ok := _do(b, h, w, t_short, args)
	if ok and t_short == "character":
		ok = _do(b, h, w, "rig", {"ragdoll": "Hero"})
	return ok

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var base_steps := _load_base_hero_steps()
	if base_steps.is_empty():
		quit(1); return
	print("Loaded %d base Hero.json steps" % base_steps.size())

	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()

	var ok := true
	for s in base_steps:
		ok = ok and _replay_step(b, h, w, s)
		if not ok:
			w.free(); quit(1); return

	# Verify physics.json loaded on Hero
	if b.actor.physics_asset == "" or b.actor.physical.source.is_empty():
		push_error("Hero physics.json did not load! asset=%s" % b.actor.physics_asset)
		w.free(); quit(1); return
	print("Verified Hero physics_asset=%s" % b.actor.physics_asset)

	# 1. Extra Combat / Aerial / 4-Dir Hit-Physics Blackboard Variables
	var new_vars := [
		{"id": "HP", "name": "HP (0..100)", "type": "float", "value": 100.0, "min": 0.0, "max": 100.0},
		{"id": "HitReactionDir", "name": "HitReactionDir (deg)", "type": "float", "value": 0.0, "min": -180.0, "max": 180.0},
		{"id": "Airborne", "name": "Airborne", "type": "bool", "value": false},
		{"id": "LaunchChainReady", "name": "LaunchChainReady", "type": "bool", "value": false},
		{"id": "AirComboCount", "name": "AirComboCount", "type": "int", "value": 0, "min": 0, "max": 32},
		{"id": "JuggleCount", "name": "JuggleCount", "type": "int", "value": 0, "min": 0, "max": 32},
		{"id": "FallenDir", "name": "FallenDir (0F 1B 2L 3R)", "type": "int", "value": 0, "min": 0, "max": 3},
		{"id": "LastGetUpDir", "name": "LastGetUpDir (0F 1B 2L 3R)", "type": "int", "value": -1, "min": -1, "max": 3},
		{"id": "RagdollSettleTime", "name": "RagdollSettleTime (s)", "type": "float", "value": 0.0, "min": 0.0, "max": 10.0},
		{"id": "AutoRecover", "name": "AutoRecover", "type": "bool", "value": false},
		{"id": "HandIkOn", "name": "HandIkOn", "type": "bool", "value": false},
		{"id": "HandIkWeight", "name": "HandIkWeight", "type": "float", "value": 0.0, "min": 0.0, "max": 1.0},
		{"id": "ComboStage", "name": "ComboStage (0..3)", "type": "int", "value": 0, "min": 0, "max": 3},
		{"id": "ComboExpiry", "name": "ComboExpiry (s)", "type": "float", "value": 0.0, "min": 0.0, "max": 10.0},
		{"id": "Hit3Profile", "name": "Hit3Profile (0=Launch 1..6=Spin)", "type": "int", "value": 0, "min": 0, "max": 6},
	]
	for v in new_vars:
		var va := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): va["min"] = v.min
		if v.has("max"): va["max"] = v.max
		ok = ok and _g(b, h, w, va)

	# 2. Tag existing Hero states cleanly for guarded AnyState transitions
	var ground_vuln := [
		"Idle", "IdleSword", "IdleToRun", "IdleToWalk", "Walk", "Run", "SpeedBlend",
		"Strafe", "StrafeBack", "StrafeForward", "StrafeLeft", "StrafeRight",
		"Turn180", "LandRun", "LandStop", "SwordDraw", "SwordSheath",
	]
	for sid in ground_vuln:
		if b.actor.graph.nodes.has(sid):
			ok = ok and _g(b, h, w, {"op": "state_tags", "id": sid, "tags": ["ground_action", "vulnerable"]})
	for sid in ["InCover", "InCoverWalk", "IntoCover", "OutOfCover", "VaultWall", "Leap", "DropDown", "ClimbHang", "ClimbJumpUp", "ClimbUp"]:
		if b.actor.graph.nodes.has(sid):
			ok = ok and _g(b, h, w, {"op": "state_tags", "id": sid, "tags": ["vulnerable"]})
	for sid in ["JumpSpot", "RunJump", "Falling"]:
		if b.actor.graph.nodes.has(sid):
			ok = ok and _g(b, h, w, {"op": "state_tags", "id": sid, "tags": ["airborne", "vulnerable"]})
	if b.actor.graph.nodes.has("SwordAttack"):
		ok = ok and _g(b, h, w, {"op": "state_tags", "id": "SwordAttack", "tags": ["melee_host", "vulnerable"]})
		ok = ok and _g(b, h, w, {"op": "physics", "id": "SwordAttack", "mode": "once", "gravity": 9.8, "speed": 0.6, "launch": 0.0})
		var sa_scr: Dictionary = (b.actor.graph.nodes["SwordAttack"].get("script", {}) as Dictionary).duplicate(true)
		sa_scr["op"] = "state_script"; sa_scr["id"] = "SwordAttack"
		if not sa_scr.has("on_activate"): sa_scr["on_activate"] = "on_activate_attack"
		sa_scr["on_pre_update"] = "on_pre_update"
		ok = ok and _g(b, h, w, sa_scr)

	# Ensure existing jump/fall states have explicit physics modes so airborne attacks & landings work properly
	for jp in [["JumpSpot", "launch", 0.0, 5.6], ["RunJump", "launch", 4.6, 5.8], ["Falling", "fall", 2.2, 0.0], ["LandStop", "once", 0.0, 0.0], ["LandRun", "once", 3.6, 0.0]]:
		if b.actor.graph.nodes.has(jp[0]):
			ok = ok and _g(b, h, w, {"op": "physics", "id": jp[0], "mode": jp[1], "gravity": 9.8, "speed": jp[2], "launch": jp[3]})

	# 3. Add Combat States (Ground MeleeKick 4-dir, SwordExtend 3-clip, AirLauncher)
	ok = ok and _add_state(b, h, w, "MeleeKick", "Melee Kick (Sel)", "MeleeKick0", 860, 120, "Combat", false, "once", 1.1, 0.0, {"clip_speed": 1.0}, {}, ["melee_host", "vulnerable"])
	ok = ok and _add_state(b, h, w, "MeleeKick0", "Kick 0", "MeleeKick0", 860, 220, "Combat", false, "once", 1.1, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick90", "Kick 90", "MeleeKick90", 1040, 220, "Combat", false, "once", 1.1, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick180", "Kick 180", "MeleeKick180", 1220, 220, "Combat", false, "once", 1.1, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick270", "Kick 270", "MeleeKick270", 1400, 220, "Combat", false, "once", 1.1, 0.0)
	ok = ok and _g(b, h, w, {"op": "selector", "id": "MeleeKick", "var_id": "AttackDirection", "clips": ["MeleeKick0", "MeleeKick90", "MeleeKick180", "MeleeKick270"]})

	ok = ok and _add_state(b, h, w, "SwordExtend", "Sword Extend (Sel)", "SwordExtend", 860, 340, "Combat", false, "once", 0.9, 0.0, {"clip_speed": 1.0}, {}, ["melee_host", "vulnerable"])
	ok = ok and _add_state(b, h, w, "SwordExtend0", "Extend 0", "SwordExtend", 860, 440, "Combat", false, "once", 0.9, 0.0)
	ok = ok and _add_state(b, h, w, "SwordExtend01", "Extend 01", "SwordExtend01", 1040, 440, "Combat", false, "once", 0.9, 0.0)
	ok = ok and _add_state(b, h, w, "SwordExtend02", "Extend 02", "SwordExtend02", 1220, 440, "Combat", false, "once", 0.9, 0.0)
	ok = ok and _g(b, h, w, {"op": "selector", "id": "SwordExtend", "var_id": "AttackDirection", "clips": ["SwordExtend0", "SwordExtend01", "SwordExtend02"]})

	ok = ok and _add_state(b, h, w, "AirLauncher", "Air Launcher", "Hero_AirLauncher", 860, 560, "Combat", false, "once", 0.4, 0.0, {"clip_speed": 1.0}, {}, ["melee_host", "vulnerable"])

	# 4. Add Aerial Combat States
	ok = ok and _add_state(b, h, w, "AirChase", "Air Chase Launch", "JumpSpot", 1080, 560, "AerialCombat", false, "launch", 2.0, 6.4, {"clip_speed": 1.15}, {"gravity": 9.8}, ["airborne", "vulnerable"])
	ok = ok and _add_state(b, h, w, "AirAttack", "Air Attack Slash", "Hero_AirAttack", 1300, 560, "AerialCombat", false, "once", 1.8, 0.0, {"clip_speed": 1.05}, {"gravity": 2.4}, ["airborne", "vulnerable"])
	ok = ok and _add_state(b, h, w, "AirSlam", "Air Slam Cleave", "Hero_AirSlam", 1520, 560, "AerialCombat", false, "once", 1.2, 0.0, {"clip_speed": 1.0}, {"gravity": 16.5}, ["airborne", "vulnerable"])
	ok = ok and _add_state(b, h, w, "LandHard", "Land Hard", "InAirToLandHard", 1520, 690, "AerialCombat", false, "once", 0.0, 0.0, {"clip_speed": 1.15}, {"gravity": 9.8}, ["ground_action", "vulnerable"])

	# 5. Add Hit Physics & 4-Way Pose-Matched Recovery States (incl. OVDR Combat v2 Guard + Partial/Full Powered)
	ok = ok and _add_state(b, h, w, "GuardIdle", "Guard Idle", "Hero_Guard", 860, 640, "Combat", true, "motion", 0.0, 0.0, {"clip_speed": 1.0}, {"gravity": 9.8}, ["ground_action", "vulnerable", "guarding"])
	ok = ok and _add_state(b, h, w, "NMGuardPush", "NMGuardPush", "Hero_Guard", 1080, 640, "HitPhysics", true, "ragdoll", 0.0, 0.0, {}, {
		"gravity": 9.8, "damping": 2.4, "friction": 0.92, "drive": 1.0,
		"physics_root": "Spine2",
		"ragdoll_controls": [{
			"type": "Powered",
			"bones": UPPER_7_BONES.duplicate(),
			"maxForce": 88.0,
			"tau": 0.52,
			"damping": 0.82,
			"proportionalRecoveryVelocity": 18.0,
			"constantRecoveryVelocity": 5.0,
		}],
	})
	ok = ok and _add_state(b, h, w, "NMHitReact", "NMHitReact", "Hero_HitReact", 1300, 640, "HitPhysics", false, "ragdoll", 0.0, 0.0, {"clip_speed": 1.25}, {
		"gravity": 9.8, "damping": 1.8, "friction": 0.90, "drive": 1.0,
		"physics_root": "Spine2",
		"ragdoll_controls": [{
			"type": "Powered",
			"bones": UPPER_7_BONES.duplicate(),
			"maxForce": 34.0,
			"tau": 0.24,
			"damping": 0.50,
			"proportionalRecoveryVelocity": 10.0,
			"constantRecoveryVelocity": 2.5,
		}],
	})
	ok = ok and _add_state(b, h, w, "NMAirHitReact", "NMAirHitReact", "Hero_AirRecoil", 1520, 640, "HitPhysics", false, "ragdoll", 0.0, 0.0, {"clip_speed": 1.0}, {
		"gravity": 9.2, "damping": 0.65, "friction": 0.55, "drive": 1.0,
		"physics_root": "",
		"ragdoll_controls": [
			{
				"type": "Powered",
				"bones": UPPER_7_BONES.duplicate(),
				"maxForce": 28.0,
				"tau": 0.24,
				"damping": 0.42,
				"proportionalRecoveryVelocity": 9.0,
				"constantRecoveryVelocity": 2.0,
			},
			{
				"type": "Powered",
				"bones": LOWER_6_BONES.duplicate(),
				"maxForce": 20.0,
				"tau": 0.18,
				"damping": 0.36,
				"proportionalRecoveryVelocity": 7.0,
				"constantRecoveryVelocity": 1.5,
			},
		],
	})
	ok = ok and _add_state(b, h, w, "HitStaggerLight", "Hit Stagger Light", "LandStop", 860, 740, "HitPhysics", false, "once", 0.0, 0.0, {"clip_speed": 1.45}, {"gravity": 9.8}, ["vulnerable"])
	ok = ok and _add_state(b, h, w, "NMStagger", "NMStagger", "Idle", 1080, 740, "HitPhysics", true, "ragdoll", 0.0, 0.0, {}, {"gravity": 9.8, "damping": 2.4, "friction": 0.92, "drive": 0.85})
	ok = ok and _add_state(b, h, w, "AirJuggled", "AirJuggled", "Falling", 1080, 870, "HitPhysics", true, "ragdoll", 0.0, 0.0, {}, {"gravity": 9.2, "damping": 0.65, "friction": 0.55, "drive": 0.35})
	ok = ok and _add_state(b, h, w, "Ragdoll", "Ragdoll", "Falling", 1300, 870, "HitPhysics", true, "ragdoll", 0.0, 0.0, {}, {"gravity": 9.8, "damping": 2.8, "friction": 0.86, "drive": 0.45})
	ok = ok and _add_state(b, h, w, "Recover", "4-Way PoseMatch Recover", "Hero_GetUp_Front", 1520, 870, "HitPhysics", false, "recover", 0.0, 0.0, {}, {"gravity": 9.8})
	ok = ok and _g(b, h, w, {
		"op": "generator",
		"id": "Recover",
		"kind": "pose_matching",
		"clips": ["Hero_GetUp_Front", "Hero_GetUp_Back", "Hero_GetUp_Left", "Hero_GetUp_Right"],
		"params": {"blend_sec": 0.28, "angle_match": true},
	})

	# Attach script hooks on combat / physics / recovery states, preserving any existing hooks
	for sid in ["MeleeKick", "SwordExtend", "AirLauncher", "AirChase", "AirAttack", "AirSlam", "LandHard", "GuardIdle", "NMGuardPush", "NMHitReact", "NMAirHitReact", "HitStaggerLight", "NMStagger", "AirJuggled", "Ragdoll", "Recover", "Idle", "IdleSword", "LandStop", "LandRun"]:
		if b.actor.graph.nodes.has(sid):
			var scr: Dictionary = (b.actor.graph.nodes[sid].get("script", {}) as Dictionary).duplicate(true)
			scr["op"] = "state_script"; scr["id"] = sid
			if not scr.has("on_activate"): scr["on_activate"] = "on_activate"
			if not scr.has("on_pre_update"): scr["on_pre_update"] = "on_pre_update"
			ok = ok and _g(b, h, w, scr)

	# 6. Wire Guarded AnyState & Combat/Aerial/4-Way Recovery Transitions
	ok = ok and _link(b, h, w, "Any_MeleeKick", "*", "MeleeKick", "event", 72, 0.10, 0.0, {"event_name": "MeleeAttack", "key": "Q", "guard": "tag('ground_action')"})
	ok = ok and _link(b, h, w, "Any_SwordAtk", "*", "SwordAttack", "event", 76, 0.10, 0.0, {"event_name": "SwordAttack", "key": "E", "guard": "tag('ground_action')"})
	ok = ok and _link(b, h, w, "SwordToExtend", "SwordAttack", "SwordExtend", "event", 80, 0.10, 0.0, {"event_name": "SwordAttack", "trigger_enter": 0.25, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "Any_AirLaunch", "*", "AirLauncher", "event", 78, 0.10, 0.0, {"event_name": "AirLaunch", "key": "F", "guard": "tag('ground_action')"})

	ok = ok and _link(b, h, w, "MeleeKickDone", "MeleeKick", "Idle", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "SwordExtendDone", "SwordExtend", "IdleSword", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "AirLaunchDone", "AirLauncher", "IdleSword", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "AirLaunchToChase", "AirLauncher", "AirChase", "event", 82, 0.08, 0.0, {"event_name": "AirChase", "trigger_enter": 0.28, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "AirLaunchToAirAtk", "AirLauncher", "AirAttack", "event", 84, 0.08, 0.0, {"event_name": "AirAttack", "trigger_enter": 0.28, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "AirChaseToFall", "AirChase", "Falling", "sensor:descending", 35, 0.12)

	ok = ok and _link(b, h, w, "Any_AirAttack", "*", "AirAttack", "event", 83, 0.08, 0.0, {"event_name": "AirAttack", "key": "R", "guard": "tag('airborne') || LaunchChainReady"})
	ok = ok and _link(b, h, w, "AirAttackCombo", "AirAttack", "AirAttack", "event", 85, 0.06, 0.0, {"event_name": "AirAttack", "allow_self": true, "self_mode": "reset", "trigger_enter": 0.40, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "AirAttackLand", "AirAttack", "LandStop", "grounded", 45, 0.12, 0.0, {"trigger_enter": 0.28, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "AirAttackFall", "AirAttack", "Falling", "finished", 25, 0.14)

	ok = ok and _link(b, h, w, "Any_AirSlam", "*", "AirSlam", "event", 86, 0.08, 0.0, {"event_name": "AirSlam", "key": "T", "guard": "tag('airborne') || state == 'AirAttack'"})
	ok = ok and _link(b, h, w, "AirSlamLand", "AirSlam", "LandHard", "grounded", 50, 0.10, 0.0, {"trigger_enter": 0.18, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "AirSlamFall", "AirSlam", "Falling", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "LandHardDone", "LandHard", "IdleSword", "finished", 25, 0.16)

	ok = ok and _link(b, h, w, "Any_GuardIdle", "*", "GuardIdle", "event", 74, 0.14, 0.0, {"event_name": "PlayGuardIdle", "key": "G", "guard": "tag('ground_action')"})
	ok = ok and _link(b, h, w, "GuardToIdle", "GuardIdle", "Idle", "event", 30, 0.14, 0.0, {"event_name": "PlayIdle"})
	ok = ok and _link(b, h, w, "GuardToIdleSword", "GuardIdle", "IdleSword", "event", 30, 0.14, 0.0, {"event_name": "PlayIdleSword"})
	ok = ok and _link(b, h, w, "Any_NMGuardPush", "*", "NMGuardPush", "event", 88, 0.05, 0.0, {"event_name": "PlayNMGuardPush", "guard": "tag('vulnerable')"})
	ok = ok and _link(b, h, w, "Any_NMHitReact", "*", "NMHitReact", "event", 90, 0.04, 0.0, {"event_name": "PlayNMHitReact", "guard": "tag('vulnerable') || state == 'NMGuardPush'"})
	ok = ok and _link(b, h, w, "Any_NMAirHitReact", "*", "NMAirHitReact", "event", 92, 0.05, 0.0, {"event_name": "PlayNMAirHitReact", "guard": "tag('vulnerable') || state == 'NMGuardPush' || state == 'NMHitReact' || state == 'NMStagger' || state == 'Ragdoll'"})
	ok = ok and _link(b, h, w, "NMGuardPushToGuard", "NMGuardPush", "GuardIdle", "event", 42, 0.12, 0.0, {"event_name": "PlayGuardIdle"})
	ok = ok and _link(b, h, w, "NMGuardPushToIdle", "NMGuardPush", "Idle", "event", 40, 0.14, 0.0, {"event_name": "PlayIdle"})
	ok = ok and _link(b, h, w, "NMGuardPushToRagdoll", "NMGuardPush", "Ragdoll", "event", 95, 0.04, 0.0, {"event_name": "ImpactRagdoll"})
	ok = ok and _link(b, h, w, "NMHitReactToGuard", "NMHitReact", "GuardIdle", "event", 42, 0.12, 0.0, {"event_name": "PlayGuardIdle"})
	ok = ok and _link(b, h, w, "NMHitReactToIdle", "NMHitReact", "Idle", "event", 40, 0.14, 0.0, {"event_name": "PlayIdle"})
	ok = ok and _link(b, h, w, "NMHitReactToRagdoll", "NMHitReact", "Ragdoll", "event", 95, 0.04, 0.0, {"event_name": "ImpactRagdoll"})
	ok = ok and _link(b, h, w, "NMAirHitToRagdoll", "NMAirHitReact", "Ragdoll", "event", 92, 0.06, 0.0, {"event_name": "TouchDown"})
	ok = ok and _link(b, h, w, "NMAirHitSlamRagdoll", "NMAirHitReact", "Ragdoll", "event", 93, 0.06, 0.0, {"event_name": "SlamDown"})
	ok = ok and _link(b, h, w, "NMAirHitToGuard", "NMAirHitReact", "GuardIdle", "event", 38, 0.14, 0.0, {"event_name": "PlayGuardIdle"})
	ok = ok and _link(b, h, w, "NMAirHitToIdle", "NMAirHitReact", "Idle", "event", 36, 0.14, 0.0, {"event_name": "PlayIdle"})

	ok = ok and _link(b, h, w, "Any_HitLight", "*", "HitStaggerLight", "event", 87, 0.06, 0.0, {"event_name": "HitLight", "guard": "tag('vulnerable')"})
	ok = ok and _link(b, h, w, "Any_HitNMPush", "*", "NMStagger", "event", 89, 0.06, 0.0, {"event_name": "HitNMPush", "guard": "tag('vulnerable')"})
	ok = ok and _link(b, h, w, "Any_LaunchAir", "*", "AirJuggled", "event", 91, 0.06, 0.0, {"event_name": "LaunchAir", "guard": "tag('vulnerable') || state == 'NMStagger' || state == 'HitStaggerLight'"})
	ok = ok and _link(b, h, w, "HitLightDone", "HitStaggerLight", "Idle", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "NMRecoverSword", "NMStagger", "IdleSword", "event", 40, 0.20, 0.0, {"event_name": "NMRecoverSword"})
	ok = ok and _link(b, h, w, "NMRecoverIdle", "NMStagger", "Idle", "event", 38, 0.20, 0.0, {"event_name": "NMRecoverIdle"})

	ok = ok and _link(b, h, w, "AirJuggleTouchDown", "AirJuggled", "Ragdoll", "event", 92, 0.08, 0.0, {"event_name": "TouchDown"})
	ok = ok and _link(b, h, w, "AirJuggleSlamDown", "AirJuggled", "Ragdoll", "event", 93, 0.06, 0.0, {"event_name": "SlamDown"})

	ok = ok and _link(b, h, w, "CollapseSensor", "*", "Ragdoll", "sensor:collapse", 95, 0.08)
	ok = ok and _link(b, h, w, "ImpactRagdollEv", "*", "Ragdoll", "event", 95, 0.08, 0.0, {"event_name": "ImpactRagdoll"})
	ok = ok and _link(b, h, w, "RiseGround", "Ragdoll", "Recover", "sensor:rise_ground", 90, 0.12)
	ok = ok and _link(b, h, w, "RecoverEv", "Ragdoll", "Recover", "event", 90, 0.12, 0.0, {"event_name": "Recover"})
	ok = ok and _link(b, h, w, "ReleaseAir", "Ragdoll", "Falling", "sensor:release_air", 90, 0.12)
	ok = ok and _link(b, h, w, "RecoverDone", "Recover", "Idle", "finished", 25, 0.16)

	if not ok:
		push_error("Failed during Hero combat graph construction")
		w.free(); quit(1); return

	var unreach := Graph.unreachable(b.actor.graph)
	if not unreach.is_empty():
		push_error("Unreachable states in Hero: " + str(unreach))
		w.free(); quit(1); return

	if h.steps.size() > History.LIMIT:
		push_error("Hero History step limit exceeded: %d > %d" % [h.steps.size(), History.LIMIT])
		w.free(); quit(1); return

	var guard_issues: Array = []
	for eid in b.actor.graph.edges:
		var e: Dictionary = b.actor.graph.edges[eid]
		var g_expr := str(e.get("guard", "")).strip_edges()
		if g_expr != "":
			var g_err := Graph.validate_guard_expr(g_expr)
			if g_err != "":
				guard_issues.append("%s: %s" % [str(e.get("id", "")), g_err])
	if not guard_issues.is_empty():
		push_error("Guard parse errors in Hero: " + str(guard_issues))
		w.free(); quit(1); return

	# Save Hero.json History
	h.configure({"label": "Hero · Combat & 4-Dir Recovery", "color": "65ffcf", "seconds": 1.2})
	var hist_dir := ProjectSettings.globalize_path(History.DIR)
	DirAccess.make_dir_recursive_absolute(hist_dir)
	var f := FileAccess.open(hist_dir.path_join("Hero.json"), FileAccess.WRITE)
	if f == null:
		push_error("Failed to open Hero.json for write")
		w.free(); quit(1); return
	f.store_string(JSON.stringify(h.document(), "  ", false, true))
	f.close()

	var h_check := History.new()
	var h_err := h_check.read_file("Hero.json")
	if h_err != "":
		push_error("Hero.json failed History.read_file: " + h_err)
		w.free(); quit(1); return

	# Export v6 SSOT for Hero & HeroPartner
	var g: Dictionary = b.actor.graph.duplicate(true)
	var v6 := Codec.graph_to_v6_st_and_layout(g, "st_hero", "Hero")
	var st_doc: Dictionary = v6.st
	var layout_doc: Dictionary = v6.layout
	var clips_map := {}
	for slot in b.bindings:
		var cname := str(b.bindings[slot])
		clips_map[cname] = cname
	for c_extra in EXTRA_CLIPS:
		clips_map[c_extra] = c_extra

	var char_doc := {
		"format": Codec.FORMAT_ID,
		"kind": "Character",
		"version": Codec.SCHEMA_VERSION,
		"id": "char_hero",
		"name": "Hero",
		"asset": "Hero",
		"skeleton": "sk_hero",
		"st": "st_hero",
		"bt": null,
		"ragdoll": "ragdoll_hero",
		"script": "res://scripts/hero_behavior.gd",
		"runSpeed": 5.5,
		"rig": g.get("rig", {}).duplicate(true),
		"attachments": g.get("attachments", {}).duplicate(true),
		"bindings": b.bindings.duplicate(true),
		"clips": clips_map,
	}

	var pv6 := Codec.graph_to_v6_st_and_layout(g, "st_hero_partner", "Hero Partner")
	var pst_doc: Dictionary = pv6.st
	var playout_doc: Dictionary = pv6.layout
	var partner_doc: Dictionary = char_doc.duplicate(true)
	partner_doc["id"] = "char_hero_partner"
	partner_doc["name"] = "Hero Partner"
	partner_doc["st"] = "st_hero_partner"

	_write_utf8("res://Content/StateMachines/Hero.st.json", Codec.stringify_canonical(st_doc))
	_write_utf8("res://Content/Layouts/Hero.layout.json", Codec.stringify_canonical(layout_doc))
	_write_utf8("res://Content/Characters/Hero.character.json", Codec.stringify_canonical(char_doc))
	_write_utf8("res://Content/StateMachines/HeroPartner.st.json", Codec.stringify_canonical(pst_doc))
	_write_utf8("res://Content/Layouts/HeroPartner.layout.json", Codec.stringify_canonical(playout_doc))
	_write_utf8("res://Content/Characters/HeroPartner.character.json", Codec.stringify_canonical(partner_doc))

	var mod_bytes := FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Modifiers/Hero.modifiers.json"))
	var mod_res := Codec.validate_raw_bytes(mod_bytes)
	var vmod := ModCodec.parse_document(mod_res.data, ModCodec.known_states_from_st(st_doc)) if mod_res.ok else {"ok": false, "error": "raw bytes failed"}
	var vst := Codec.validate_st(st_doc)
	var vlay := Codec.validate_layout(layout_doc)
	var vpst := Codec.validate_st(pst_doc)
	var vplay := Codec.validate_layout(playout_doc)
	var vch := Codec.validate_character(char_doc, {"st_hero": true}, {"ragdoll_hero": true})
	var vpch := Codec.validate_character(partner_doc, {"st_hero_partner": true}, {"ragdoll_hero": true})

	var state_cnt: int = g.nodes.size()
	var edge_cnt: int = g.edges.size()
	var step_cnt: int = h.steps.size()
	w.free()

	if not vst.ok or not vlay.ok or not vpst.ok or not vplay.ok or not vch.ok or not vpch.ok or not vmod.ok:
		push_error("Hero v6 validation failed: st=%s lay=%s pst=%s play=%s ch=%s pch=%s mod=%s" % [str(vst), str(vlay), str(vpst), str(vplay), str(vch), str(vpch), str(vmod)])
		quit(1); return

	print("BUILT Hero.json steps=%d/%d states=%d edges=%d unreach=0 guard_errors=0" % [step_cnt, History.LIMIT, state_cnt, edge_cnt])

	var ck := Cooker.cook_changed(false)
	if not bool(ck.get("ok", false)):
		push_error("MotionCooker failed: " + str(ck))
		quit(1); return
	print("COOK OK: chars=%d ragdolls=%d" % [int(ck.get("character_count", 0)), int(ck.get("ragdoll_count", 0))])
	quit(0)
