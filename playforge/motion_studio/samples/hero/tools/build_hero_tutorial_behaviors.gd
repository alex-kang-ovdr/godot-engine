@tool
extends SceneTree

# Reconstructs all 11 progressive Havok Animation Tool 2015.1 Hero Tutorial & Feature
# Behavior Graphs from d:\SDK\Havok Animation Tool 2015.1.0.0-r1\ToolAssets\Hero\Behaviors\
# into playable, editable MotionStudio presets in res://Maps/History/:
#   Hero_01_Locomotion.json          (01_Locomotion.hkb)
#   Hero_02_Interactive3rdPerson.json (02_Interactive3rdPerson.hkb / 03_Camera3rdPerson.hkb)
#   Hero_04_Mirroring.json           (04_Mirroring.hkb)
#   Hero_05_TakingCover.json         (05_TakingCover.hkb)
#   Hero_06_Vaulting.json            (06_Vaulting.hkb)
#   Hero_07_Climbing.json            (07_Climbing.hkb)
#   Hero_08_1stPerson.json           (08_1stPerson.hkb)
#   Hero_09_LookAt_FootIK.json       (LookAt.hkb + FootIkControls.hkb)
#   Hero_10_PartialAnimation.json    (PartialAnimation.hkb)
#   Hero_11_TransitionTest.json      (TransitionTest.hkb + GeneratorTransition.hkb)
#   Hero_12_NestedBehaviors.json     (NestedBehaviors.hkb)
#
# Run with:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../playforge/motion_studio -s res://tools/build_hero_tutorial_behaviors.gd

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")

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

func _g(b: Builder, h: History, w: Node3D, a: Dictionary) -> bool:
	return _do(b, h, w, "graph", a)

func _add_state(b: Builder, h: History, w: Node3D, id: String, nm: String, clip: String, x: float, y: float, grp := "", loop := true, spd := -1.0, launch := 0.0, mirror := false, bref := "") -> bool:
	if not _g(b, h, w, {"op": "state", "id": id, "name": nm, "x": x, "y": y}):
		return false
	if is_instance_valid(b.actor) and b.actor.uses_physics():
		if not loop or spd >= 0.0 or launch > 0.0:
			var pmode := "motion" if loop else "once"
			if not _g(b, h, w, {"op": "physics", "id": id, "mode": pmode, "speed": maxf(0.0, spd), "launch": launch, "gravity": 9.8}):
				return false
	else:
		var pb := {"op": "playback", "id": id, "loop": loop, "speed": spd, "launch": launch}
		if mirror:
			pb.mirror = true
		if not _g(b, h, w, pb):
			return false
	if not _do(b, h, w, "bind", {"slot": id, "clip": clip}):
		return false
	if grp != "" or bref != "":
		var sg := {"op": "state_group", "id": id, "group": grp}
		if bref != "":
			sg.behavior_ref = bref
		if not _g(b, h, w, sg):
			return false
	return true

func _link(b: Builder, h: History, w: Node3D, id: String, frm: String, to_s: String, when: String, pri: int, blend: float, val := 0.0, opts := {}) -> bool:
	var a := {"op": "link", "id": id, "from": frm, "to": to_s, "when": when, "priority": pri, "blend": blend, "value": val}
	for k in opts:
		a[k] = opts[k]
	return _g(b, h, w, a)

func _begin(label: String):
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	for t in [["floor", {}], ["lighting", {}], ["camera", {}], ["character", {"asset": "Hero"}], ["graph", {"op": "clear"}]]:
		if not _do(b, h, w, t[0], t[1]):
			w.free()
			return null
	return {"w": w, "b": b, "h": h, "label": label}

func _finish(ctx: Dictionary, file_name: String, color_hex: String) -> bool:
	var w: Node3D = ctx.w
	var b: Builder = ctx.b
	var h: History = ctx.h
	var unreach := Graph.unreachable(b.actor.graph)
	if not unreach.is_empty():
		push_error("Unreachable states in " + file_name + ": " + str(unreach))
		root.remove_child(w)
		w.free()
		return false
	h.configure({"label": ctx.label, "color": color_hex, "seconds": 1.2})
	var target_dir := ProjectSettings.globalize_path(History.DIR)
	DirAccess.make_dir_recursive_absolute(target_dir)
	var f := FileAccess.open(target_dir.path_join(file_name), FileAccess.WRITE)
	if f == null:
		root.remove_child(w)
		w.free()
		return false
	f.store_string(JSON.stringify(h.document(), "  ", false, true))
	f.close()
	var state_cnt: int = b.actor.graph.nodes.size()
	var edge_cnt: int = b.actor.graph.edges.size()
	var h2 := History.new()
	var err := h2.read_file(file_name)
	root.remove_child(w)
	w.free()
	if err != "":
		push_error("Validation error for " + file_name + ": " + err)
		return false
	print("BUILT ", file_name, " states=", state_cnt, " edges=", edge_cnt, " unreach=0")
	return true

func _build_01() -> bool:
	var c = _begin("Hero 01 쨌 Locomotion")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_add_state(b, h, w, "Idle", "Idle 0", "Idle", 80, 140, "Locomotion", true, 0.0)
	_add_state(b, h, w, "IdleToRun", "Idle to Run", "IdleToRun", 320, 60, "Locomotion", false, 3.6)
	_add_state(b, h, w, "Run", "Run 0", "Run", 560, 140, "Locomotion", true, -1.0)
	_link(b, h, w, "Go", "Idle", "IdleToRun", "event", 30, 0.14, 0.0, {"event_name": "Go"})
	_link(b, h, w, "WalkOrRun", "Idle", "Run", "running", 14, 0.14)
	_link(b, h, w, "Continue", "IdleToRun", "Run", "finished", 25, 0.15)
	_link(b, h, w, "StopEv", "Run", "Idle", "event", 35, 0.18, 0.0, {"event_name": "Stop"})
	_link(b, h, w, "RunToIdle", "Run", "Idle", "idle", 12, 0.20)
	_g(b, h, w, {"op": "start", "id": "Idle"})
	return _finish(c, "Hero_01_Locomotion.json", "65ffcf")

func _build_02() -> bool:
	var c = _begin("Hero 02 쨌 Interactive 3rd Person")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	for v in [
		{"id": "LeftStickX", "name": "LeftStickX (-1..1)", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
		{"id": "LeftStickY", "name": "LeftStickY (-1..1)", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0},
		{"id": "DirectionAnimation", "name": "DirectionAnimation (0..7)", "type": "int", "value": 0, "min": 0, "max": 7},
		{"id": "IsRightFootForward", "name": "IsRightFootForward", "type": "bool", "value": false},
	]:
		var a := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): a.min = v.min
		if v.has("max"): a.max = v.max
		_g(b, h, w, a)
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_tutorial_locomotion.gd", "enabled": true})
	_g(b, h, w, {"op": "rig", "left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85, "look_bone": "Head", "aim_x_var": "LeftStickX", "aim_y_var": "LeftStickY", "aim_weight": 0.7, "aim_max_yaw": 45.0, "aim_max_pitch": 25.0})
	_add_state(b, h, w, "Idle", "Idle 0", "Idle", 80, 160, "Locomotion", true, 0.0)
	_add_state(b, h, w, "IdleToRun", "Idle to Run", "IdleToRun", 310, 80, "Locomotion", false, 3.6)
	_add_state(b, h, w, "Run", "Run Forward", "Run", 550, 160, "Locomotion", true, -1.0)
	_add_state(b, h, w, "Turn180", "Run Turn 180", "Turn180", 310, 260, "Locomotion", false, 1.2)
	_g(b, h, w, {"op": "state_script", "id": "Idle", "on_activate": "on_activate_idle", "on_pre_update": "on_idle_update"})
	_g(b, h, w, {"op": "state_script", "id": "IdleToRun", "on_pre_update": "on_idle_to_run_update"})
	_g(b, h, w, {"op": "state_script", "id": "Run", "on_pre_update": "on_run_update", "on_generate": "on_run_generate"})
	_link(b, h, w, "Go", "Idle", "IdleToRun", "event", 30, 0.14, 0.0, {"event_name": "Go"})
	_link(b, h, w, "MoveRun", "Idle", "Run", "running", 14, 0.14)
	_link(b, h, w, "Continue", "IdleToRun", "Run", "finished", 25, 0.14)
	_link(b, h, w, "StopEv", "*", "Idle", "event", 45, 0.18, 0.0, {"event_name": "Stop"})
	_link(b, h, w, "RunIdle", "Run", "Idle", "idle", 12, 0.18)
	_link(b, h, w, "Turn180", "Run", "Turn180", "event", 42, 0.12, 0.0, {"event_name": "Turn180"})
	_link(b, h, w, "TurnDone", "Turn180", "Run", "finished", 25, 0.14, 0.0, {"abut_end": true})
	_g(b, h, w, {"op": "start", "id": "Idle"})
	return _finish(c, "Hero_02_Interactive3rdPerson.json", "65ffcf")

func _build_04() -> bool:
	var c = _begin("Hero 04 쨌 Pose Mirroring")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_g(b, h, w, {"op": "variable", "id": "MirrorEnabled", "name": "MirrorEnabled", "type": "bool", "value": false})
	_g(b, h, w, {"op": "variable", "id": "IsRightFootForward", "name": "IsRightFootForward", "type": "bool", "value": false})
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_tutorial_locomotion.gd", "enabled": true})
	_g(b, h, w, {"op": "rig", "left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.85})
	_add_state(b, h, w, "Idle", "Idle 0", "Idle", 80, 160, "Locomotion", true, 0.0)
	_add_state(b, h, w, "Run", "Run Forward", "Run", 320, 80, "Locomotion", true, -1.0)
	_add_state(b, h, w, "RunMirrored", "Run (Mirrored)", "Run", 320, 220, "Mirror", true, -1.0, 0.0, true)
	_add_state(b, h, w, "Turn180Mirrored", "Turn180 (Mirrored)", "Turn180", 560, 220, "Mirror", false, 1.0, 0.0, true)
	_g(b, h, w, {"op": "playback", "id": "RunMirrored", "loop": true, "speed": -1.0, "launch": 0.0, "mirror": true})
	_g(b, h, w, {"op": "playback", "id": "Turn180Mirrored", "loop": false, "speed": 1.0, "launch": 0.0, "mirror": true})
	_g(b, h, w, {"op": "triggers", "id": "Run", "items": [{"time": 0.16, "event": "LeftFoot", "relative_to_end": false, "acyclic": false}, {"time": 0.48, "event": "RightFoot", "relative_to_end": false, "acyclic": false}]})
	_g(b, h, w, {"op": "state_script", "id": "RunMirrored", "on_activate": "on_activate_mirror", "on_pre_update": "on_run_generate", "on_deactivate": "on_deactivate_mirror"})
	_g(b, h, w, {"op": "state_script", "id": "Turn180Mirrored", "on_activate": "on_activate_mirror"})
	_link(b, h, w, "Go", "Idle", "Run", "event", 30, 0.14, 0.0, {"event_name": "Go"})
	_link(b, h, w, "EnableMirrorEv", "Idle", "RunMirrored", "event", 40, 0.14, 0.0, {"event_name": "Mirror"})
	_link(b, h, w, "MirrorFlagOn", "Run", "RunMirrored", "flag:MirrorEnabled", 35, 0.14)
	_link(b, h, w, "MirrorTurnEv", "RunMirrored", "Turn180Mirrored", "event", 45, 0.12, 0.0, {"event_name": "Turn180"})
	_link(b, h, w, "TurnMirDone", "Turn180Mirrored", "RunMirrored", "finished", 25, 0.14)
	_link(b, h, w, "StopEv", "*", "Idle", "event", 50, 0.18, 0.0, {"event_name": "Stop"})
	_g(b, h, w, {"op": "start", "id": "Idle"})
	return _finish(c, "Hero_04_Mirroring.json", "4bd7af")

func _build_05() -> bool:
	var c = _begin("Hero 05 쨌 Taking Cover")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	for v in [
		{"id": "ShortTallSelector", "name": "ShortTall (0:Short 1:Tall)", "type": "int", "value": 0, "min": 0, "max": 1},
		{"id": "SlowFastSelector", "name": "SlowFast (0:Slow 1:Fast)", "type": "int", "value": 0, "min": 0, "max": 1},
		{"id": "LeftRightSelector", "name": "LeftRight (0:L 1:R)", "type": "int", "value": 0, "min": 0, "max": 1},
		{"id": "MovementSpeed", "name": "MovementSpeed", "type": "float", "value": 0.0, "min": -2.5, "max": 2.5},
	]:
		var a := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		a.min = v.min; a.max = v.max
		_g(b, h, w, a)
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_tutorial_cover.gd", "enabled": true})
	_add_state(b, h, w, "Undocked", "Undocked (Idle)", "Idle", 80, 160, "Main", true, 0.0)
	_add_state(b, h, w, "Docking", "Docking Entry", "IntoCover", 300, 160, "Docked", false, 0.0)
	_add_state(b, h, w, "DockedLeft", "Docked Left (Idle)", "InCoverIdle", 530, 90, "Docked", true, 0.0)
	_add_state(b, h, w, "DockedRight", "Docked Right (Mirror)", "InCoverWalk", 530, 230, "Docked", true, 0.0, 0.0, true)
	_add_state(b, h, w, "Undocking", "Out of Cover", "OutOfCover", 760, 160, "Main", false, 0.0)
	_g(b, h, w, {"op": "playback", "id": "DockedRight", "loop": true, "speed": 0.0, "launch": 0.0, "mirror": true})
	_g(b, h, w, {"op": "state_script", "id": "Undocked", "on_activate": "on_activate_undocked", "on_handle_event": "on_handle_undocked_event"})
	_g(b, h, w, {"op": "state_script", "id": "Docking", "on_activate": "on_activate_docking"})
	_g(b, h, w, {"op": "state_script", "id": "DockedLeft", "on_activate": "on_activate_docked", "on_pre_update": "on_update_docked", "on_deactivate": "on_deactivate_docked"})
	_g(b, h, w, {"op": "state_script", "id": "DockedRight", "on_activate": "on_activate_docked", "on_pre_update": "on_update_docked", "on_deactivate": "on_deactivate_docked"})
	_link(b, h, w, "DockEv", "Undocked", "Docking", "event", 40, 0.14, 0.0, {"event_name": "Dock"})
	_link(b, h, w, "CommitDock", "Docking", "DockedLeft", "finished", 25, 0.15)
	_link(b, h, w, "MoveRight", "DockedLeft", "DockedRight", "event", 30, 0.14, 0.0, {"event_name": "MoveRight"})
	_link(b, h, w, "MoveLeft", "DockedRight", "DockedLeft", "event", 30, 0.14, 0.0, {"event_name": "MoveLeft"})
	_link(b, h, w, "UndockL", "DockedLeft", "Undocking", "event", 50, 0.14, 0.0, {"event_name": "Undock"})
	_link(b, h, w, "UndockR", "DockedRight", "Undocking", "event", 50, 0.14, 0.0, {"event_name": "Undock"})
	_link(b, h, w, "UndockDone", "Undocking", "Undocked", "finished", 25, 0.15)
	_g(b, h, w, {"op": "start", "id": "Undocked"})
	return _finish(c, "Hero_05_TakingCover.json", "ff9f43")

func _build_06() -> bool:
	var c = _begin("Hero 06 쨌 Vaulting")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_g(b, h, w, {"op": "variable", "id": "SlowFastSelector", "name": "SlowFast (0:Slow 1:Fast)", "type": "int", "value": 0, "min": 0, "max": 1})
	_g(b, h, w, {"op": "variable", "id": "LeftRightSelector", "name": "Mirror Side (0:L 1:R)", "type": "int", "value": 0, "min": 0, "max": 1})
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_tutorial_parkour.gd", "enabled": true})
	_add_state(b, h, w, "Undocked", "Undocked", "Idle", 80, 160, "Main", true, 0.0)
	_add_state(b, h, w, "IntoVault", "Into Vault", "IdleToRun", 300, 160, "Vault", false, 3.0)
	_add_state(b, h, w, "VaultSlow", "Vault Slow (Left)", "VaultWall", 520, 80, "Vault", false, 2.2)
	_add_state(b, h, w, "VaultFast", "Vault Fast (Mirrored)", "VaultWall", 520, 230, "Vault", false, 3.6, 0.0, true)
	_add_state(b, h, w, "OutOfVault", "Out of Vault", "LandRun", 760, 160, "Vault", false, 2.5)
	_g(b, h, w, {"op": "playback", "id": "VaultFast", "loop": false, "speed": 3.6, "launch": 0.0, "mirror": true})
	for sid in ["VaultSlow", "VaultFast"]:
		_g(b, h, w, {"op": "state_script", "id": sid, "on_activate": "on_activate_vault"})
	_link(b, h, w, "DockVaultEv", "Undocked", "IntoVault", "event", 40, 0.12, 0.0, {"event_name": "Dock"})
	_link(b, h, w, "ToSlowVault", "IntoVault", "VaultSlow", "finished", 25, 0.10)
	_link(b, h, w, "VaultFastEv", "Undocked", "VaultFast", "event", 45, 0.12, 0.0, {"event_name": "VaultFast"})
	_link(b, h, w, "SlowOut", "VaultSlow", "OutOfVault", "finished", 25, 0.12, 0.0, {"uninterruptible": true})
	_link(b, h, w, "FastOut", "VaultFast", "OutOfVault", "finished", 25, 0.12, 0.0, {"uninterruptible": true})
	_link(b, h, w, "VaultDone", "OutOfVault", "Undocked", "finished", 25, 0.15)
	_g(b, h, w, {"op": "start", "id": "Undocked"})
	return _finish(c, "Hero_06_Vaulting.json", "78dec7")

func _build_07() -> bool:
	var c = _begin("Hero 07 쨌 Climbing")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_tutorial_parkour.gd", "enabled": true})
	_add_state(b, h, w, "Undocked", "Undocked", "Idle", 80, 160, "Main", true, 0.0)
	_add_state(b, h, w, "DockingJumpUp", "Docking Jump Up", "ClimbJumpUp", 290, 160, "Climb", false, 0.0, 2.8)
	_add_state(b, h, w, "HangIdle", "Hanging Ledge", "ClimbHang", 510, 160, "Climb", true, 0.0)
	_add_state(b, h, w, "HangShuffleRight", "Hang Shuffle (Mirror)", "ClimbHang", 510, 290, "Climb", true, 0.0, 0.0, true)
	_add_state(b, h, w, "ClimbUp", "Climb Up To Idle", "ClimbUp", 740, 100, "Climb", false, 0.0)
	_add_state(b, h, w, "DropDown", "Undocking Drop", "DropDown", 740, 240, "Climb", false, 0.0)
	_g(b, h, w, {"op": "playback", "id": "HangShuffleRight", "loop": true, "speed": 0.0, "launch": 0.0, "mirror": true})
	_g(b, h, w, {"op": "state_script", "id": "DockingJumpUp", "on_activate": "on_activate_climb_dock"})
	_g(b, h, w, {"op": "state_script", "id": "HangIdle", "on_activate": "on_activate_hang"})
	_g(b, h, w, {"op": "state_script", "id": "HangShuffleRight", "on_activate": "on_activate_hang"})
	_g(b, h, w, {"op": "state_script", "id": "ClimbUp", "on_activate": "on_activate_climb_exit"})
	_link(b, h, w, "StartDock", "Undocked", "DockingJumpUp", "event", 45, 0.12, 0.0, {"event_name": "StartDock"})
	_link(b, h, w, "FinishDock", "DockingJumpUp", "HangIdle", "finished", 25, 0.12)
	_link(b, h, w, "ShuffleR", "HangIdle", "HangShuffleRight", "event", 30, 0.12, 0.0, {"event_name": "MoveRight"})
	_link(b, h, w, "ShuffleL", "HangShuffleRight", "HangIdle", "event", 30, 0.12, 0.0, {"event_name": "MoveLeft"})
	_link(b, h, w, "ClimbUpEv", "HangIdle", "ClimbUp", "event", 40, 0.14, 0.0, {"event_name": "Continue"})
	_link(b, h, w, "DropEv", "HangIdle", "DropDown", "event", 40, 0.14, 0.0, {"event_name": "Undock"})
	_link(b, h, w, "ClimbDone", "ClimbUp", "Undocked", "finished", 25, 0.15)
	_link(b, h, w, "DropDone", "DropDown", "Undocked", "finished", 25, 0.15)
	_g(b, h, w, {"op": "start", "id": "Undocked"})
	return _finish(c, "Hero_07_Climbing.json", "78dec7")

func _build_08() -> bool:
	var c = _begin("Hero 08 쨌 1st Person Strafe")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_g(b, h, w, {"op": "variable", "id": "Direction", "name": "Direction (X)", "type": "float", "value": 0.0, "min": -1.0, "max": 1.0})
	_g(b, h, w, {"op": "variable", "id": "Speed", "name": "Speed (Y)", "type": "float", "value": 0.6, "min": -1.0, "max": 1.0})
	_g(b, h, w, {"op": "variable", "id": "FirstPerson", "name": "FirstPerson Eye Cam", "type": "bool", "value": true})
	_g(b, h, w, {"op": "sm_config", "start_mode": "default", "first_person": true})
	_add_state(b, h, w, "Strafe", "1stPerson Strafe (2D)", "StrafeForward", 120, 140, "FirstPerson", true, -1.0)
	_add_state(b, h, w, "StrafeFwd", "Walk Strafe Fwd", "StrafeForward", 380, 60, "FirstPerson", true, -1.0)
	_add_state(b, h, w, "StrafeRight", "Walk Strafe Right", "StrafeRight", 600, 60, "FirstPerson", true, -1.0)
	_add_state(b, h, w, "StrafeBack", "Walk Strafe Back", "StrafeBack", 380, 220, "FirstPerson", true, -1.0)
	_add_state(b, h, w, "StrafeLeft", "Walk Strafe Left", "StrafeLeft", 600, 220, "FirstPerson", true, -1.0)
	_g(b, h, w, {"op": "blend", "id": "Strafe", "mode": "var_2d", "param_x": "Direction", "param_y": "Speed", "min_x": -1.0, "max_x": 1.0, "min_y": -1.0, "max_y": 1.0, "clips": ["StrafeFwd", "StrafeRight", "StrafeBack", "StrafeLeft"]})
	_g(b, h, w, {"op": "triggers", "id": "Strafe", "items": [{"time": 0.25, "event": "RightDown", "relative_to_end": false, "acyclic": false}, {"time": 0.72, "event": "LeftDown", "relative_to_end": false, "acyclic": false}]})
	_g(b, h, w, {"op": "start", "id": "Strafe"})
	return _finish(c, "Hero_08_1stPerson.json", "5fabe5")

func _build_09() -> bool:
	var c = _begin("Hero 09 쨌 LookAt & FootIK Controls")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	for v in [
		{"id": "LookAtOn", "name": "LookAtOn", "type": "bool", "value": true},
		{"id": "FootIkOn", "name": "FootIkOn", "type": "bool", "value": true},
		{"id": "LookYaw", "name": "LookYaw (deg)", "type": "float", "value": 30.0, "min": -90.0, "max": 90.0},
		{"id": "LookPitch", "name": "LookPitch (deg)", "type": "float", "value": 10.0, "min": -45.0, "max": 45.0},
		{"id": "LookAtIsInLimitCone", "name": "LookAtIsInLimitCone", "type": "bool", "value": true},
	]:
		var a := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): a.min = v.min
		if v.has("max"): a.max = v.max
		_g(b, h, w, a)
	_g(b, h, w, {"op": "script_config", "path": "res://scripts/hero_tutorial_parkour.gd", "enabled": true})
	_g(b, h, w, {"op": "rig", "left": "LeftLegFoot", "right": "RightLegFoot", "torso": "Ribcage", "height": 0.05, "weight": 0.9, "look_bone": "Head", "aim_x_var": "LookYaw", "aim_y_var": "LookPitch", "aim_weight": 1.0, "aim_max_yaw": 60.0, "aim_max_pitch": 35.0})
	_add_state(b, h, w, "Idle", "Idle + LookAt/FootIK", "Idle", 100, 140, "IK", true, 0.0)
	_add_state(b, h, w, "Run", "Run + LookAt/FootIK", "Run", 380, 140, "IK", true, -1.0)
	_g(b, h, w, {"op": "state_script", "id": "Idle", "on_pre_update": "on_update_lookat"})
	_g(b, h, w, {"op": "state_script", "id": "Run", "on_pre_update": "on_update_lookat"})
	_link(b, h, w, "ToRun", "Idle", "Run", "event", 30, 0.16, 0.0, {"event_name": "ToRun"})
	_link(b, h, w, "ToIdle", "Run", "Idle", "event", 30, 0.16, 0.0, {"event_name": "ToIdle"})
	_g(b, h, w, {"op": "start", "id": "Idle"})
	return _finish(c, "Hero_09_LookAt_FootIK.json", "eec18f")

func _build_10() -> bool:
	var c = _begin("Hero 10 쨌 Partial Animation Layer")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_g(b, h, w, {"op": "variable", "id": "UpperBodyWeight", "name": "UpperBodyWeight (Spine2)", "type": "float", "value": 1.0, "min": 0.0, "max": 1.0})
	_add_state(b, h, w, "Idle", "Idle", "Idle", 80, 160, "Partial", true, 0.0)
	_add_state(b, h, w, "UpperAndLowerBlend", "UpperAndLowerBlend", "Run", 340, 80, "Partial", true, 0.0)
	_add_state(b, h, w, "UpperOnly", "UpperOnly (Spine2)", "Idle", 340, 220, "Partial", true, 0.0)
	_add_state(b, h, w, "LowerOnly", "LowerOnly (Legs)", "Run", 600, 160, "Partial", true, 0.0)
	_add_state(b, h, w, "IdleSword", "Sword Pose Ref", "IdleSword", 600, 290, "Partial", true, 0.0)
	_g(b, h, w, {"op": "layer", "id": "UpperAndLowerBlend", "clip": "IdleSword", "bone": "Ribcage", "exclude_bones": ["Neck1"], "weight": 1.0, "additive": false, "weight_var": "UpperBodyWeight"})
	_g(b, h, w, {"op": "layer", "id": "UpperOnly", "clip": "IdleSword", "bone": "Ribcage", "exclude_bones": ["Neck1"], "weight": 1.0, "additive": false, "weight_var": "UpperBodyWeight"})
	_link(b, h, w, "ToBlend", "*", "UpperAndLowerBlend", "event", 40, 0.16, 0.0, {"event_name": "ToUpperLowerBlend"})
	_link(b, h, w, "ToUpper", "*", "UpperOnly", "event", 40, 0.16, 0.0, {"event_name": "ToUpperBody"})
	_link(b, h, w, "ToLower", "*", "LowerOnly", "event", 40, 0.16, 0.0, {"event_name": "ToLowerBody"})
	_link(b, h, w, "ToIdle", "*", "Idle", "event", 45, 0.16, 0.0, {"event_name": "ToIdle"})
	_g(b, h, w, {"op": "start", "id": "Idle"})
	return _finish(c, "Hero_10_PartialAnimation.json", "5fabe5")

func _build_11() -> bool:
	var c = _begin("Hero 11 쨌 Transition Flags & Intervals")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_add_state(b, h, w, "Frozen", "Frozen (Start)", "Idle", 80, 160, "Transitions", true, 0.0)
	_add_state(b, h, w, "StateA", "State A (Walk/Run)", "Walk", 340, 80, "Transitions", true, 0.0)
	_add_state(b, h, w, "StateB", "State B (Sprint)", "RunSprint", 340, 240, "Transitions", true, 0.0)
	_link(b, h, w, "StartA", "Frozen", "StateA", "event", 40, 0.25, 0.0, {"event_name": "SwapStates", "delay_state_change": true})
	_link(b, h, w, "AtoB_Sync", "StateA", "StateB", "event", 45, 0.35, 0.0, {"event_name": "SwapStatesSync", "uninterruptible": true, "trigger_enter": 0.1, "trigger_exit": 2.0})
	_link(b, h, w, "BtoA_Abut", "StateB", "StateA", "event", 45, 0.20, 0.0, {"event_name": "SwapStates", "abut_end": true})
	_link(b, h, w, "ResetSelfA", "StateA", "StateA", "event", 50, 0.15, 0.0, {"event_name": "TriggerStart", "allow_self": true, "self_mode": "reset"})
	_g(b, h, w, {"op": "start", "id": "Frozen"})
	return _finish(c, "Hero_11_TransitionTest.json", "f0f0f0")

func _build_12() -> bool:
	var c = _begin("Hero 12 쨌 Nested Behaviors & Refs")
	var b: Builder = c.b; var h: History = c.h; var w: Node3D = c.w
	_g(b, h, w, {"op": "variable", "id": "PlaybackSpeed", "name": "PlaybackSpeed", "type": "float", "value": 1.0, "min": 0.2, "max": 3.0})
	_add_state(b, h, w, "SubBehavior", "SubBehavior", "Idle", 80, 160, "SubSM", true, 0.0)
	_add_state(b, h, w, "ReferenceBehavior", "Ref: SlowWalk", "Walk", 340, 80, "BehaviorRefs", true, 0.0, 0.0, false, "NestedBehaviorsReferenceBehavior")
	_add_state(b, h, w, "SubBehaviorReferenceBehavior", "Ref: SubRun", "Run", 340, 240, "BehaviorRefs", true, 0.0, 0.0, false, "NestedBehaviorsReferenceSubBehavior")
	_g(b, h, w, {"op": "playback", "id": "ReferenceBehavior", "loop": true, "speed": 0.0, "launch": 0.0, "clip_speed": 1.0, "speed_var": "PlaybackSpeed"})
	_g(b, h, w, {"op": "playback", "id": "SubBehaviorReferenceBehavior", "loop": true, "speed": 0.0, "launch": 0.0, "clip_speed": 1.0, "speed_var": "PlaybackSpeed"})
	_link(b, h, w, "ToRef", "*", "ReferenceBehavior", "event", 40, 0.16, 0.0, {"event_name": "ToReferenceBehavior"})
	_link(b, h, w, "ToSubRef", "*", "SubBehaviorReferenceBehavior", "event", 40, 0.16, 0.0, {"event_name": "ToSubBehaviorReferenceBehavior"})
	_link(b, h, w, "ToSub", "*", "SubBehavior", "event", 45, 0.16, 0.0, {"event_name": "ToSubBehavior"})
	_g(b, h, w, {"op": "start", "id": "SubBehavior"})
	return _finish(c, "Hero_12_NestedBehaviors.json", "4bd7af")

func _init():
	var ok := _build_01() and _build_02() and _build_04() and _build_05() and _build_06() and _build_07() and _build_08() and _build_09() and _build_10() and _build_11() and _build_12()
	if not ok:
		quit(1)
		return
	print("ALL_11_HERO_TUTORIAL_BEHAVIORS_BUILT")
	quit(0)
