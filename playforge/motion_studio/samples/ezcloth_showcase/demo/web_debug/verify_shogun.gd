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
	var loin_bend := 0.0
	var loin_root_deg := 0.0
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
			var is_lc := bool(panel.get("is_loincloth", false))
			if panel.kind == "armor" and panel.divisions != maxi(solver.segments, 3 if (panel.all_ids as PackedInt32Array).size() >= 5 else 2):
				return false
			var parent: Transform3D = sample.skin[panel.parent]
			for i in 3:
				if panel.points[i].distance_to(parent * panel.rest[i]) > 0.0001:
					return false
			var previous := parent
			for j in panel.ids.size():
				var xf: Transform3D = sample.skin[panel.ids[j]]
				if not xf.is_finite() or absf(xf.basis.determinant() - 1.0) > 0.001:
					return false
				var angle := rad_to_deg(parent.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion()))
				# 다리 사이 앞/뒤 로인클로스 갑옷은 기존 고정 갑옷(14°)과 분리해 뿌리~수평 자유 굽힘 범위를 검증한다.
				var mkey := "loincloth" if is_lc else str(panel.kind)
				movement[mkey] = maxf(movement[mkey], angle)
				if is_lc:
					if j == 0:
						loin_root_deg = maxf(loin_root_deg, angle)
					else:
						loin_bend = maxf(loin_bend, rad_to_deg(previous.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion())))
				elif panel.kind == "armor" and j > 0:
					bend = maxf(bend, rad_to_deg(previous.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion())))
				previous = xf
	print("SHOGUN segments=", solver.segments, " hinge_deg=", bend, " loin_bend=", loin_bend, " loin_root_deg=", loin_root_deg, " max_deg=", movement, " hair_slots=", tips, " colliders=", actor.active_shapes.size())
	return movement.values().min() > 0.1 and movement.armor <= 14.1 and bend > 0.1 and bend <= 10.1 \
		and movement.loincloth > 25.0 and movement.loincloth <= 145.0 \
		and loin_root_deg > 10.0 and loin_bend > 0.1 and loin_bend <= 35.0
