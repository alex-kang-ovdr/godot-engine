extends SceneTree

# Exercise the import contract with a known rigid transform, independently
# of the UE installation and of any particular AnimSequence selection.
const Actor = preload("res://scripts/paragon_ten.gd")
const Motion = preload("res://scripts/paragon_motion.gd")
const CATALOG := "res://local/paragon_characters/catalog.json"

func _initialize() -> void:
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if not catalog is Dictionary:
		quit(1)
		return
	var folder := "user://paragon-motion-test-" + str(OS.get_process_id())
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		quit(1)
		return
	var ok := true
	for entry in catalog.characters:
		var path := folder.path_join("test.motion.json")
		var binary := path.get_basename() + ".bin"
		if not _verify(entry, path, binary):
			push_error("Paragon motion import failed for " + entry.id)
			ok = false
		for file in [path, binary]:
			DirAccess.remove_absolute(file)
	DirAccess.remove_absolute(folder)
	quit(0 if ok else 1)

func _verify(entry: Dictionary, path: String, binary: String) -> bool:
	var rig: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(entry.manifest))
	var hero: String = entry.id.get_slice("_", 0)
	var bones: Array = rig.bones.filter(func(b): return not b.name.begins_with("cloak_"))
	# Reverse track order so an implementation that indexes by skeleton order fails.
	bones.reverse()
	var data := {"version":1, "hero":hero, "bones":bones.map(func(b): return b.name), "clips":[]}
	var stream := FileAccess.open(binary, FileAccess.WRITE)
	if not stream:
		return false
	for i in 3:
		var key := "track_" + str(i)
		data.clips.append({"key":key,"label":key,"frames":3 + i})
		for f in 3 + i:
			var q := Quaternion(Vector3.UP, 0.12 * f)
			for bone in bones:
				var rest: Array = bone.rest
				var p := q * Vector3(rest[0], rest[1], rest[2]) + Vector3(i * 0.1, f * 0.02, 0)
				stream.store_buffer(PackedFloat32Array([p.x,p.y,p.z,q.x,q.y,q.z,q.w]).to_byte_array())
	stream.close()
	stream = FileAccess.open(path, FileAccess.WRITE)
	if not stream:
		return false
	stream.store_string(JSON.stringify(data))
	stream.close()
	var actor := Actor.new()
	if not actor.load_character(entry.manifest, path) or actor.motion.names.size() != 3:
		push_error(actor.last_error)
		return false
	for i in 3:
		var clip: String = actor.motion.names[i]
		if not actor.step(clip, 1.0/60.0, 1.0/60.0, true, true, Actor.MODE_SURFACE):
			return false
		for j in actor.bone_names.size():
			var expected := Quaternion(Vector3.UP, 0.12) * actor.bone_rest[j] + Vector3(i * 0.1, 0.02, 0)
			if actor.world_pos[j].distance_to(expected) > 0.00001:
				push_error("Unexpected component position " + actor.bone_names[j])
				return false
	if Motion.new().setup("different_hero", path):
		return false
	stream = FileAccess.open(binary, FileAccess.WRITE)
	stream.close()
	if Motion.new().setup(entry.id, path):
		return false
	print("PASS ",entry.id," native track order, inherited transforms, clip offsets, invalid input")
	return true
