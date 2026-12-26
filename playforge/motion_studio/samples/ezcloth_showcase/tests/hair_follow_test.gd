extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0

var lab
var errors := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func run_role(role: String, zone_id: int, row: int) -> void:
	if role == "eve":
		lab.load_actor("eve")
		zone_id = lab.actor.hair._tail_strand_ids[0]
		# Ponytail picking is intentionally disabled from the front.
		lab.yaw = deg_to_rad(155.0)
		lab.update_camera()
	elif role == "tachy_back":
		lab.yaw = deg_to_rad(155.0)
		lab.update_camera()
	lab.choose_tool(1)
	var hair = lab.actor.hair
	var target:Vector3 = lab.hair_cut.center(zone_id, row)
	var point: Vector2 = lab.camera.unproject_position(target)
	if not lab.hair_pull.press(lab.camera, point):
		check(false, role + " press")
		return
	var selected:int=lab.hair_pull._strand_id
	if selected < 0 or selected >= hair.strands.size():
		check(false, role + " invalid strand")
		lab.hair_pull.release()
		return
	check(hair.strands[selected].zone == hair.strands[zone_id].zone, role + " target strand")
	if role.begins_with("tachy"):
		check(selected == zone_id, role + " picks the clicked visible strand")
	var selected_st: Dictionary = hair.strands[selected]
	var zone: int = selected_st.zone
	var neighbor := -1
	var root: Vector3 = (hair.p_pos[selected_st.left_ids[0]] + hair.p_pos[selected_st.right_ids[0]]) * 0.5
	var neighbor_distance := INF
	for id in hair.strands.size():
		if id == selected or hair.strands[id].zone != zone: continue
		var st: Dictionary = hair.strands[id]
		var candidate: Vector3 = (hair.p_pos[st.left_ids[0]] + hair.p_pos[st.right_ids[0]]) * 0.5
		var d := root.distance_to(candidate)
		if d < neighbor_distance:
			neighbor_distance = d
			neighbor = id
	check(neighbor >= 0, role + " same-zone neighbor exists")
	if neighbor<0: return
	var other_zone := -1
	for id in hair.strands.size():
		if hair.strands[id].zone != zone:
			other_zone = id
			break
	if role=="eve": check(other_zone >= 0, role + " other zone exists")
	var initial: PackedVector3Array = hair.p_pos.duplicate()
	var links:int = hair.link_count()
	var destination := point + Vector2(150, -72)
	for i in 30:
		lab.hair_pull.move(point.lerp(destination, float(i + 1) / 30.0))
		lab.hair_pull.advance(DT)
		hair.tick(lab.actor.rig.global_transform * lab.actor.rig.get_bone_global_pose(hair.head_bone), DT)
	check(lab.hair_pull.held, role + " remains held")
	var selected_delta := average_delta(hair, selected, initial)
	var neighbor_delta := average_delta(hair, neighbor, initial)
	var other_delta := average_delta(hair, other_zone, initial) if other_zone>=0 else Vector3.ZERO
	print("FOLLOW ",role," strand=",selected," neighbor=",neighbor," primary_mm=",selected_delta.length()*1000," neighbor_mm=",neighbor_delta.length()*1000," dot=",neighbor_delta.normalized().dot(selected_delta.normalized()))
	check(selected_delta.length() > 0.01, role + " selected strand moved")
	var ratio:=neighbor_delta.length()/maxf(selected_delta.length(),0.0001)
	check(ratio>0.25 and ratio<1.25,role+" neighboring lock follows through its softer attachment")
	check(neighbor_delta.normalized().dot(selected_delta.normalized())>0.90,role+" neighboring lock direction")
	if role.begins_with("tachy"):
		var far_attached := false
		for lock in lab.hair_pull._neighbors:
			if int(lock.id) == 9:
				far_attached = true
				check(float(lock.gain) < 0.15, role+" far-side attachment remains weak")
	else:
		check(hair._tail_strand_ids.size()==10,"all outer ponytail chains active")
		check(hair.ponytail_root_drift_mm() < 0.1, "mapped roots follow the head under pull")
		for sid in hair._tail_strand_ids:
			var strand: Dictionary = hair.strands[sid]
			for root_row in range(1, hair.TAIL_ROOT_RANGE.size()):
				var radius: float = hair.TAIL_ROOT_RANGE[root_row] * hair.params.local_range_scale
				for id in [strand.left_ids[root_row], strand.right_ids[root_row]]:
					check(hair.p_pos[id].distance_to(hair.p_rest[id]) <= radius + 0.0001, "pull respects root distance graph")
	var other_attached := false
	for lock in lab.hair_pull._neighbors:
		if int(lock.id) == other_zone: other_attached = true
	check(not other_attached, role + " other zone stays unattached")
	for id in hair.p_pos.size():
		if hair.p_inv_mass[id] <= 0.0:
			check(hair.p_pos[id].distance_to(initial[id]) < 0.0001, role + " pinned root preserved")
	check(links == hair.link_count(), role + " links preserved during pull")
	lab.hair_pull.release()
	for i in 30:
		lab.hair_pull.advance(DT)
		hair.tick(lab.actor.rig.global_transform * lab.actor.rig.get_bone_global_pose(hair.head_bone), DT)
	check(not lab.hair_pull.held and lab.hair_pull._strand_id==-1, role + " release clears held state")
	# Resume the normal hair physics after the deterministic pull-only interval.
	hair.tick(lab.actor.rig.global_transform * lab.actor.rig.get_bone_global_pose(hair.head_bone), DT)
	check(not lab.hair_pull.held and links == hair.link_count(), role + " physics resumes after release")

func average_delta(hair, strand_id: int, before: PackedVector3Array) -> Vector3:
	var st: Dictionary = hair.strands[strand_id]
	var sum := Vector3.ZERO
	var count := 0
	for id in st.left_ids:
		sum += hair.p_pos[id] - before[id]
		count += 1
	for id in st.right_ids:
		sum += hair.p_pos[id] - before[id]
		count += 1
	return sum / maxf(1.0, float(count))

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	root.size = Vector2i(1440, 900)
	lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	await process_frame
	run_role("tachy", 1, 2)
	run_role("tachy_back", 1, 2)
	run_role("eve", -1, 4)
	print("HAIR FOLLOW errors=", errors)
	quit(1 if errors else 0)
