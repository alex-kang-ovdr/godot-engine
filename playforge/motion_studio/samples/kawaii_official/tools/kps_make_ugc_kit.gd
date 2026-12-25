extends SceneTree

## Build a MotionStudio UGC creator kit from the reconstructed official sample:
##   .local-assets/ugc_kit/<case>/<character>.glb        skinned mesh + one AnimationPlayer (MotionStudio import format,
##                                                       embedded textures, skin weights repaired, no external URIs)
##   .local-assets/ugc_kit/<case>/kawaii_modifiers.json  KawaiiPhysics v6 modifier document for that character
##   .local-assets/ugc_kit/kit.json                      case index (example, character key, chains, notes)
## Needs a rendering driver so baked textures can be read back (kps_pipeline.py runs it off-screen, unfocused).

const OUT := "res://.local-assets/ugc_kit"

## case id -> [example id, character key substring, clip name in the kit glb, short purpose]
const CASES := [
	["01_basic_hair", "1-1", "ThirdPersonRun", "Run", "Basic hair/ponytail chains on a running character"],
	["02_collision_source", "2-3", "", "Run", "Collision limits (sphere/capsule/planar) placed on the body"],
	["03_skirt_bone_constraint", "4-5", "", "CheckSkirt", "Skirt ring held together with Bone Constraints"],
	["04_sync_bone", "4-8", "test_kano1", "Run", "Sync Bone: skirt follows the legs"],
	["05_full_setup_kano", "9-1", "", "Run", "Full production setup (hair, accessories, skirt) by TA inc."],
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	var world := KpsWorld.new()
	root.add_child(world)
	if not world.load_data() or not KpsWorld.has_ue_export() or not world.build(false):
		printerr("KPS_UGC_KIT_FAIL missing data or UE export")
		quit(1)
		return
	var out_abs := ProjectSettings.globalize_path(OUT)
	DirAccess.make_dir_recursive_absolute(out_abs)
	var index := []
	for c in CASES:
		var entry := _make_case(world, c, out_abs)
		if entry.is_empty():
			printerr("KPS_UGC_KIT_FAIL case ", c[0])
			continue
		index.append(entry)
		print("KPS_UGC_CASE %s char=%s chains=%d glb=%s" % [entry.case, entry.character, entry.chains, entry.glb])
	var f := FileAccess.open(out_abs + "/kit.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"source": "KawaiiPhysics official sample v1.21.0 (reconstructed)", "cases": index}, "  "))
	f.close()
	print("KPS_UGC_KIT_DONE cases=%d" % index.size())
	quit(0)


func _pick_character(world: KpsWorld, example_id: String, hint: String) -> Dictionary:
	var best: Dictionary = {}
	for ch in world.data.characters:
		if str(ch.example) != example_id or str(ch.glb) == "" or ch.modifiers.modifiers.is_empty():
			continue
		if hint != "" and str(ch.key).find(hint) < 0 and str(ch.glb) != hint and str(ch.base_anim) != hint:
			continue
		# Prefer the character with the most modifiers (the most instructive setup).
		if best.is_empty() or ch.modifiers.modifiers.size() > best.modifiers.modifiers.size():
			best = ch
	return best


func _make_case(world: KpsWorld, c: Array, out_abs: String) -> Dictionary:
	var case_id: String = c[0]
	var ch := _pick_character(world, c[1], c[2])
	if ch.is_empty():
		return {}
	var rt := world.build_character(ch)
	if rt.root == null or rt.skeleton == null:
		return {}
	var dir := out_abs + "/" + case_id
	DirAccess.make_dir_recursive_absolute(dir)

	# Export scene: <Name>(Node3D) -> model (glb instance, skin-repaired) + AnimationPlayer "Anim".
	var name := str(ch.glb)
	var export_root := Node3D.new()
	export_root.name = name
	var model: Node3D = world._instantiate("characters/%s.glb" % ch.glb)
	model.name = "Model"
	export_root.add_child(model)
	var skel := model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var player := AnimationPlayer.new()
	player.name = "Anim"
	export_root.add_child(player)
	player.root_node = player.get_path_to(export_root)
	var lib := AnimationLibrary.new()
	var anim: Animation = null
	if rt.player != null:
		var src: Animation = rt.player.get_animation(rt.anim)
		anim = world._retarget_animation(src, export_root, skel)
	if anim == null or anim.get_track_count() == 0:
		anim = _rest_clip(export_root, skel)
	lib.add_animation(StringName(c[3]), anim)
	player.add_animation_library("", lib)
	root.add_child(export_root)

	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var glb_path := dir + "/" + name + ".glb"
	var err := doc.append_from_scene(export_root, state)
	if err == OK:
		err = doc.write_to_filesystem(state, glb_path)
	export_root.queue_free()
	if err != OK:
		printerr("glb export failed ", err)
		return {}

	var mods: Dictionary = ch.modifiers
	var jf := FileAccess.open(dir + "/kawaii_modifiers.json", FileAccess.WRITE)
	jf.store_string(JSON.stringify(mods, "  "))
	jf.close()
	return {
		"case": case_id, "example": c[1], "purpose": c[4], "character": str(ch.key), "mesh": name,
		"clip": c[3], "glb": glb_path.get_file(), "modifiers": "kawaii_modifiers.json",
		"modifier_count": mods.modifiers.size(), "chains": int(rt.chains), "notes": ch.notes,
		"scale_in_ue": ch.get("scale", [1, 1, 1]),
	}


## One-second hold of the rest pose for meshes the sample drives without an animation (MotionStudio's
## importer needs exactly one AnimationPlayer with at least one clip).
func _rest_clip(export_root: Node, skel: Skeleton3D) -> Animation:
	var anim := Animation.new()
	anim.length = 1.0
	anim.loop_mode = Animation.LOOP_LINEAR
	var path := str(export_root.get_path_to(skel))
	var t := anim.add_track(Animation.TYPE_ROTATION_3D)
	anim.track_set_path(t, NodePath(path + ":" + skel.get_bone_name(0)))
	anim.rotation_track_insert_key(t, 0.0, skel.get_bone_rest(0).basis.get_rotation_quaternion())
	anim.rotation_track_insert_key(t, 1.0, skel.get_bone_rest(0).basis.get_rotation_quaternion())
	return anim
