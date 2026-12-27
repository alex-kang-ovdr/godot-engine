extends SceneTree

const Live = preload("live_solver.gd")

func _initialize() -> void:
	var input := OS.get_cmdline_user_args()
	if input.is_empty():
		push_error("Pass the live data directory")
		quit(1)
		return
	for count in [2, 4]:
		var solver := Live.new()
		solver.segments = count
		solver.bone_mode = true
		if not solver.configure("countess_shogun", input[0]) or not _verify(solver):
			push_error("Shogun regression for %d segments" % count)
			quit(1)
			return
	quit()

func _verify(solver: Live) -> bool:
	var actor: RefCounted = solver.model
	var armor := solver.armor
	if armor.panels.size() != 15 or solver.bone_count != 32:
		print("SHOGUN_FAIL panels=", armor.panels.size(), " bones=", solver.bone_count)
		return false
	var data := {"bone_count": actor.bone_names.size(), "sections": actor.sections.duplicate(true)}
	armor.bind_hair(data)
	var tips := 0
	for section in data.sections:
		for i in section.vertices.size():
			for k in 4:
				var slot: int = i * 4 + k
				if section.bones[slot] < armor.hair_base or section.weights[slot] <= 0:
					continue
				if section.vertices[i].y >= armor.HAIR_TOP or "Hair" not in section.name:
					return false
				tips += 1
	if tips == 0:
		return false
	var movement := {"armor":0.0, "loincloth":0.0, "hair":0.0, "tassel":0.0}
	var bend := 0.0
	var waist := {}
	for joint in solver.bone_indices:
		if joint >= data.bone_count:
			waist[joint] = true
	if waist.size() != 32:
		print("SHOGUN_FAIL waist_used=", waist.size())
		return false
	for f in 74:
		var sample := solver.step(1, f, f == 0)
		if sample.is_empty() or sample.skin.size() != data.bone_count + 32 or actor.active_shapes.is_empty():
			return false
		for panel in armor.panels:
			if panel.kind == "armor" and panel.divisions != maxi(solver.segments, 3 if (panel.all_ids as PackedInt32Array).size() >= 5 else 2):
				return false
			var parent: Transform3D = sample.skin[panel.parent]
			for i in 3:
				if panel.points[i].distance_to(parent * panel.rest[i]) > 0.0001:
					return false
			for j in panel.ids.size():
				var xf: Transform3D = sample.skin[panel.ids[j]]
				if not xf.is_finite() or absf(xf.basis.determinant() - 1.0) > 0.001:
					return false
				var angle := rad_to_deg(parent.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion()))
				var pid := str(panel.get("panel_id", ""))
				var mkey := "loincloth" if pid.begins_with("loincloth_") else str(panel.kind)
				movement[mkey] = maxf(movement.get(mkey, 0.0), angle)
				if panel.kind == "armor" and j > 0:
					bend = maxf(bend, angle)
	print("SHOGUN segments=", solver.segments, " hinge_deg=", bend, " max_deg=", movement, " hair_slots=", tips, " colliders=", actor.active_shapes.size())
	return movement.values().min() > 0.1 and bend > 0.1
