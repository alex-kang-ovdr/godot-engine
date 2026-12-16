extends SceneTree

# Standalone Godot Project Verification: samples/ninja
# Verifies Ninja sample runs independently with MotionStudio addon (16 behaviors, ragdolls, scripts, graph.behavior.json).

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const Builder := preload("res://addons/motion_studio/map_builder.gd")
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
		"samples/ninja Content/graph.behavior.json invalid"):
		return
	print("PASS: Ninja project graph.behavior.json valid")

	# 2. All 16 Ninja behaviors present and isolated
	var cdir := ProjectSettings.globalize_path("res://Content/Characters")
	var chars := Array(DirAccess.get_files_at(cdir)).filter(func(f): return str(f).ends_with(".character.json"))
	if not check(chars.size() == 16, "Expected 16 Ninja characters, got %d" % chars.size()):
		return
	for cf in chars:
		if not check(str(cf).begins_with("Ninja"), "Unexpected non-Ninja character in samples/ninja: " + str(cf)):
			return
	print("PASS: All 16 Ninja behaviors isolated cleanly in samples/ninja")

	# 3. Studio loads with generic Behaviors tree & steps Ninja live
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()
	if not check(studio.open_preset("Ninja.character.json") and is_instance_valid(studio.builder.actor),
		"Failed to open Ninja.character.json: " + studio.failure):
		studio.queue_free(); return
	var unreach := Graph.unreachable(studio.builder.actor.graph)
	if not check(unreach.is_empty(), "Ninja graph has unreachable states: " + str(unreach)):
		studio.queue_free(); return
	studio.action("play")
	for _i in 6:
		await physics_frame
	var st_now := str(studio.builder.actor.state)
	studio.action("stop")
	if studio.lease_role == "WRITER":
		studio.release_file_lock("ninja_test_cleanup")
	studio.queue_free()
	await process_frame
	if not check(st_now != "", "Ninja actor failed to enter active state"):
		return
	print("PASS: Ninja standalone project plays live via MotionStudio addon (state=%s)" % st_now)

	# 4. Cook Ninja project independently
	var ck := Cooker.cook_changed(false)
	if not check(bool(ck.get("ok", false)) and int(ck.get("character_count", 0)) == 16 and int(ck.get("ragdoll_count", 0)) == 2,
		"Ninja cook failed: " + str(ck)):
		return
	print("PASS: Ninja standalone project cooked cleanly (16 chars, 2 ragdolls)")
	quit(0)
