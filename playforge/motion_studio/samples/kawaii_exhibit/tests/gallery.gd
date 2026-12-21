extends SceneTree

const Map := preload("res://addons/motion_studio_kawaii/web/main.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _fail(message: String) -> void:
	printerr("FAIL: ", message)
	quit(1)

func _all_bones_finite(subject: Node) -> bool:
	if not subject.skeleton:
		return false
	for bone_index in subject.skeleton.get_bone_count():
		var pose: Transform3D = subject.skeleton.get_bone_global_pose(bone_index)
		if not pose.origin.is_finite() or not pose.basis.is_finite():
			return false
	for chain in subject.modifier._chains:
		for bone in chain.bones:
			if not Vector3(bone.location).is_finite():
				return false
	return true

func _profile_order(item: Dictionary) -> Array:
	var profile: Dictionary = item.get("profile", {})
	var order = profile.get("order", []) if profile is Dictionary else []
	return order if order is Array else []

func _run() -> void:
	var map := Map.instantiate()
	root.add_child(map)
	map.set_process(false)
	map.playing = false
	await process_frame
	var entries: Array = map.gallery.entries
	if entries.size() != 63 or map.gallery.menu.size() != 64:
		_fail("Expected 63 exhibits and 64 gallery options; got %d/%d" % [entries.size(), map.gallery.menu.size()])
		return
	var ids := {}
	var total_rigs := 0
	var total_parts := 0
	var empty_physics_items := 0
	for entry_index in entries.size():
		var entry: Dictionary = entries[entry_index]
		var entry_id := str(entry.get("id", ""))
		if entry_id.is_empty() or ids.has(entry_id):
			_fail("Missing or duplicate gallery id at entry %d: %s" % [entry_index, entry_id])
			return
		ids[entry_id] = entry_index + 1
		var menu_item: Dictionary = map.gallery.menu[entry_index + 1]
		if menu_item.get("title") != entry.get("title") or menu_item.get("group") != entry.get("group"):
			_fail("Menu data order differs from gallery.json at %s" % entry_id)
			return
		total_rigs += entry.items.size()
		total_parts += entry.parts.size()
	if total_rigs != 129 or total_parts != 195:
		_fail("Expected 129 rigs / 195 parts; got %d / %d" % [total_rigs, total_parts])
		return
	for special_id in ["KPS_03_03", "KPS_05_05", "KPS_06_08", "KPS_07_01"]:
		if not ids.has(special_id):
			_fail("Missing required exhibit id " + special_id)
			return

	for stage_index in range(1, entries.size() + 1):
		var entry: Dictionary = entries[stage_index - 1]
		var entry_id := str(entry.id)
		if int(ids.get(entry_id, -1)) != stage_index:
			_fail("Gallery id lookup order mismatch: " + entry_id)
			return
		map._gallery(stage_index)
		if map.stage_index != stage_index or map.subjects.size() != entry.items.size():
			_fail("Stage selection/rig count mismatch: %s" % entry_id)
			return
		if not map.gallery.stages[stage_index - 1].visible:
			_fail("Selected stage is not visible: " + entry_id)
			return
		for rig_index in map.subjects.size():
			var subject: Node = map.subjects[rig_index]
			var item: Dictionary = entry.items[rig_index]
			if subject.slot.label != str(item.label):
				_fail("Target order/label mismatch in %s at rig %d: %s != %s" % [entry_id, rig_index, subject.slot.label, item.label])
				return
			if not subject.modifier:
				_fail("Missing modifier object in %s / %s" % [entry_id, item.label])
				return
			if item.model == "SkirtFinal":
				var skel := subject.skeleton as Skeleton3D
				if not skel or skel.find_bone("pelvis") < 0 or skel.find_bone("foot_l") < 0:
					_fail("Missing skirt reference bones: " + entry_id)
					return
				var pelvis := skel.to_global(skel.get_bone_global_pose(skel.find_bone("pelvis")).origin)
				var foot := skel.to_global(skel.get_bone_global_pose(skel.find_bone("foot_l")).origin)
				if pelvis.y - foot.y < 0.5 or subject.modifier.get_total_simulated_bones() != 80:
					_fail("Expected upright 80-bone skirt: " + entry_id)
					return
			var order := _profile_order(item)
			if order.is_empty():
				empty_physics_items += 1
				if not subject.modifier.modifier_specs.is_empty():
					_fail("No-physics reference unexpectedly has modifier specs: %s / %s" % [entry_id, item.label])
					return
			elif subject.modifier.modifier_specs.size() != order.size():
				_fail("Modifier profile order mismatch: %s / %s" % [entry_id, item.label])
				return
			map._target(rig_index)
			if map.actor != subject:
				_fail("Target selection failed: %s / %s" % [entry_id, item.label])
				return
		for frame_index in 60:
			map._advance()
			for subject in map.subjects:
				if not _all_bones_finite(subject):
					_fail("Non-finite bone/solver state: %s frame %d" % [entry_id, frame_index])
					return
		map._target(map.subjects.size() - 1)
		map._compare(false)
		if map.actor != map.subjects[-1] or not map.actor.is_visible_in_tree():
			_fail("Single-target selection failed: " + entry_id)
			return
		if map.subjects.size() > 1 and map.subjects[0].is_visible_in_tree():
			_fail("Unselected target stayed visible: " + entry_id)
			return
		map._compare(true)
		for subject in map.subjects:
			if not subject.is_visible_in_tree():
				_fail("Compare mode failed to restore a target: " + entry_id)
				return
		if entry_id in ["KPS_03_03", "KPS_05_05", "KPS_06_08", "KPS_07_01"]:
			print("PASS exhibit ", entry_id, " ", entry.title, " labels=", entry.items.map(func(item): return item.label))
		else:
			print("PASS exhibit ", entry_id, " rigs=", map.subjects.size())

	if empty_physics_items != 6:
		_fail("Expected six no-physics reference rigs, got %d" % empty_physics_items)
		return
	map._gallery(0)
	if map.stage_index != 0 or not map.subjects.is_empty() or not map.actors[0].visible or not map.actors[1].visible:
		_fail("Home return did not clear exhibit and restore base actors")
		return
	print("PASS gallery exhibits=", ids.size(), " rigs=", total_rigs, " parts=", total_parts, " no_physics=", empty_physics_items, " home=ok")
	quit(0)
