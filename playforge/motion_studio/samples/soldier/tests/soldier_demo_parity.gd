extends SceneTree

# Standalone Godot Project Verification: samples/soldier
# Verifies Soldier sample runs independently with MotionStudio addon (2 behaviors, ragdoll, data-driven bundles, script).

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
const Cooker := preload("res://addons/motion_studio/cook/motion_cooker.gd")

func _initialize() -> void:
	run.call_deferred()

func check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("FAIL: ", msg)
		quit(1)
		return false
	return true

func run() -> void:
	# 1. Unified graph.behavior.json root
	var br := Codec.load_behavior_root("res://")
	if not check(not br.has("error") and int(br.get("version", 0)) == 6 and str(br.get("kind", "")) == "Behavior",
		"samples/soldier Content/graph.behavior.json invalid"):
		return
	print("PASS: Soldier project graph.behavior.json valid")

	# 2. Both Soldier behaviors isolated
	var cdir := ProjectSettings.globalize_path("res://Content/Characters")
	var chars := Array(DirAccess.get_files_at(cdir)).filter(func(f): return str(f).ends_with(".character.json"))
	if not check(chars.size() == 2, "Expected 2 Soldier characters, got %d" % chars.size()):
		return
	for cf in chars:
		if not check(str(cf).begins_with("Soldier"), "Unexpected non-Soldier character in samples/soldier: " + str(cf)):
			return
	print("PASS: Both Soldier behaviors isolated cleanly in samples/soldier")

	# 3. Studio loads Soldier & Soldier_FireTeamLeader_Layers and steps live
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()
	for cf in chars:
		if not check(studio.open_preset(str(cf)) and is_instance_valid(studio.builder.actor),
			"Failed to open %s: %s" % [str(cf), studio.failure]):
			studio.queue_free(); return
		var unreach := Graph.unreachable(studio.builder.actor.graph)
		if not check(unreach.is_empty(), "%s has unreachable states: %s" % [str(cf), str(unreach)]):
			studio.queue_free(); return
	studio.action("play")
	for _i in 6:
		await physics_frame
	var st_now := str(studio.builder.actor.state)
	studio.action("stop")
	if studio.lease_role == "WRITER":
		studio.release_file_lock("soldier_test_cleanup")
	studio.queue_free()
	await process_frame
	if not check(st_now != "", "Soldier actor failed to enter active state"):
		return
	print("PASS: Soldier standalone project plays live via MotionStudio addon (state=%s)" % st_now)

	# 4. Data-driven clip bundle cook (Soldier.bundles.json -> base/engaged/signals without hardcoding in MotionCooker!)
	var ck := Cooker.cook_changed(false)
	if not check(bool(ck.get("ok", false)) and int(ck.get("character_count", 0)) == 2 and int(ck.get("ragdoll_count", 0)) == 1,
		"Soldier cook failed: " + str(ck)):
		return
	if not check(FileAccess.file_exists(ProjectSettings.globalize_path("res://.cooked/Anims/Soldier/engaged.anim.res")),
		"Expected data-driven Soldier engaged.anim.res bundle"):
		return
	print("PASS: Soldier standalone project cooked cleanly with data-driven bundles (2 chars, 1 ragdoll)")
	quit(0)
