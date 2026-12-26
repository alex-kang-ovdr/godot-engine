extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
var errors := 0

func _initialize() -> void:
	var pack := OS.get_environment("SHOGUN_PCK")
	if not pack.is_empty() and not ProjectSettings.load_resource_pack(pack, false):
		quit(1)
		return
	call_deferred("run")

func check(ok: bool, why: String) -> void:
	if not ok:
		errors += 1
		push_error(why)

func run() -> void:
	root.size = Vector2i(1440, 900)
	var lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	await process_frame
	for role in ["tachy", "eve", "shogun", "tachy", "eve"]:
		if lab.role != role: lab.load_actor(role)
		if role != "shogun": check(lab.actor.hair.ten != null,role+" TEN setup")
		lab.choose_tool(1)
		lab.yaw = 0.24 if role == "tachy" else 2.65
		lab.height = 1.08 if role == "eve" else 1.52
		lab.span = 1.48 if role == "eve" else 0.72
		lab.update_camera()
		for i in 12: lab._physics_process(1.0 / 60)
		var cut = lab.hair_cut
		var id: int = lab.actor.hair._tail_strand_ids[0] if role == "eve" else 2
		var row := 4 if role == "eve" else 1
		if role == "shogun":
			id = lab.water.hair_wet.lanes[0]
			row = 0
		var mid: Vector3 = cut.center(id, row).lerp(cut.center(id, row + 1), 0.5)
		var p: Vector2 = lab.camera.unproject_position(mid)
		for direction in [-1, 1]:
			# 한쪽에서 들어와 가닥 중심에서 멈추는 짧은 칼질.
			var hit: bool = cut.stroke(lab.camera, p + Vector2(58 * direction, 0), p)
			print(role, " dir=", direction, " hit=", hit, " debris=", cut.debris.size(), " hanging=", cut.hanging_flaps.size(), " partial=", cut.partial_cuts)
			check(hit and not cut.debris.is_empty(), role + " no falling hair")
			check(cut.hanging_flaps.is_empty() and cut.partial_cuts == 0, role + " hair left hanging")
			if not cut.debris.is_empty():
				var piece: Dictionary = cut.debris[0]
				var y: float = piece.node.global_position.y
				for i in 12: cut.advance(1.0 / 60)
				check(piece.node.global_position.y < y - 0.05, role + " did not drop")
			if role != "shogun":
				lab._physics_process(1.0/60)
				check(lab.actor.hair.ten != null and lab.actor.hair.ten.quad_count == lab.actor.hair.sim_quads.size(),role+" cut graph")
			cut.reset()
			check(cut.debris.is_empty() and cut.hanging_flaps.is_empty(), role + " reset")
	print("HAIR FALL errors=", errors)
	quit(1 if errors else 0)
