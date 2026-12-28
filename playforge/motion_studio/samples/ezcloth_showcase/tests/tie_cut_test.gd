extends SceneTree
const Avatar = preload("res://demo/web_debug/nm/avatar.gd")
const TieCut = preload("res://scripts/tie_cut.gd")
const Drive = preload("res://scripts/chest_motion.gd")
const Suit = preload("res://scripts/suit_tear.gd")

var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1

func _run() -> void:
	root.size = Vector2i(1280,720)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(0, 1.265, 3)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.52
	camera.h_offset = -0.16 * camera.size
	var actor := Avatar.new()
	root.add_child(actor)
	if not actor.load_skin("eve"):
		quit(1)
		return
	var body := actor.find_child("CH_P_EVE_09", true, false) as MeshInstance3D
	var original := body.mesh
	var skin := body.skin
	var original_bones := actor.rig.get_bone_count()
	var head: int = actor.hair.head_bone
	var tie := TieCut.new()
	var at := Time.get_ticks_usec()
	tie.setup(actor)
	_check(tie.set_solver(preload("res://scripts/tie_ten.gd").new()), "EzCloth tie setup")
	print("SETUP usec=",Time.get_ticks_usec()-at)
	_check(tie.available, "EVE tie unavailable")
	if not tie.available:
		quit(1)
		return
	var panel := actor.find_child("Necktie", true, false) as MeshInstance3D
	_check(body.mesh != original and body.skin == skin, "only replace local mesh")
	_check(actor.rig.get_bone_count() == original_bones and actor.hair.head_bone == head, "preserve rig and hair")
	_check(panel.mesh.surface_get_material(0) == original.surface_get_material(0), "use source atlas")
	_check(panel.skin.get_bind_count() == tie._cloth.get_bone_count(), "private skin bindings")
	for s in original.get_surface_count():
		_check(body.mesh.surface_get_material(s) == original.surface_get_material(s), "preserve materials")
		_check(body.mesh.surface_get_format(s) == original.surface_get_format(s), "preserve flags")
		var before := original.surface_get_arrays(s)
		var after := body.mesh.surface_get_arrays(s)
		for ch in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_INDEX]:
			if s == 0 and ch == Mesh.ARRAY_INDEX:
				_check(before[ch].size() - after[ch].size() == 8385, "front and back tie islands only")
			else:
				_check(before[ch] == after[ch], "preserve surface %d channel %d" % [s,ch])
	print("PANELS vertices=",panel.mesh.surface_get_array_len(0)," indices=",panel.mesh.surface_get_array_index_len(0)," bones=",tie._cloth.get_bone_count())
	print("removed ",original.surface_get_array_index_len(0) - body.mesh.surface_get_array_index_len(0))
	var suit := Suit.new()
	suit.setup(actor)
	await process_frame
	var lag := 0.0
	var cost := 0
	var pin_error := 0.0
	var worst_stretch := 0.0
	for i in 120:
		Drive.sample(actor, null, "sway", i/60.0)
		at = Time.get_ticks_usec()
		tie.advance(1.0/60)
		cost += Time.get_ticks_usec() - at
		lag = maxf(lag, tie.center_world(1.0).distance_to(tie._frame()*tie._rest[-1]))
		pin_error = maxf(pin_error, tie.center_world(0).distance_to(tie._frame()*tie._rest[0]))
		var p := tie._pieces[0].pos
		for j in range(1,p.size()):
			worst_stretch = maxf(worst_stretch, p[j].distance_to(p[j-1]) / tie._rest[j].distance_to(tie._rest[j-1]))
	print("STEP mean_usec=",cost/120.0," lag=",lag, " pin_error=",pin_error, " max_stretch=",worst_stretch)
	_check(pin_error < 0.00001 and lag > 0.01 and lag < 0.11, "pinned knot with dynamic tip")
	_check(worst_stretch < 1.13, "bounded tension")
	var pick := camera.unproject_position(tie.center_world(0.5))
	_check(tie.grab(camera,pick), "grab the native tie")
	var grabbed := tie.grab_row
	if grabbed >= 0:
		var neighbor: Vector3 = tie._pieces[0].pos[grabbed+1]
		tie.drag_grab(camera,pick+Vector2(52,0))
		for i in 12: tie.advance(1.0/60)
		_check(tie._pieces[0].pos[grabbed].distance_to(tie._grab_point)<0.0001, "native grab pin")
		_check(tie._pieces[0].pos[grabbed+1].distance_to(neighbor)>0.002, "grab moves neighboring rows")
		tie.grab_row = -1
		for i in 24: tie.advance(1.0/60)
	var hit := camera.unproject_position(tie.center_world(0.5))
	var begin := hit - Vector2(80,0)
	var end := hit + Vector2(80,0)
	var tip := tie.center_world(1)
	_check(not tie.stroke(camera, hit, hit), "zero stroke")
	_check(not tie.stroke(camera, Vector2.ZERO, Vector2(40,0)), "off-target stroke")
	camera.rotation.y = PI
	_check(not tie.stroke(camera, begin, end), "occluded tie")
	camera.rotation.y = 0
	_check(tie.stroke(camera,begin,end), "crossing projected stroke")
	_check(tie.count == 1 and tie._pieces[0].pos.size() == 7, "split at nearest row")
	for i in 20:
		tie.advance(1.0/60)
	print("CUT projected=",hit," count=",tie.count," drop=",tip.y-tie.center_world(1).y)
	_check(tip.y-tie.center_world(1).y > 0.30, "isolated tip must fall")
	var seam := tie._cloth.get_bone_pose(11) * tie._rest[6]
	var fall := tie._cloth.get_bone_pose(12) * tie._rest[6]
	_check(seam.y-fall.y > 0.25, "rendered seam separated")
	for i in 159: tie.advance(1.0/60)
	_check(tie._pieces.size() == 2 and tie._pieces[0].pos.size() == 7, "no repair before 3 seconds")
	for i in 136: tie.advance(1.0/60)
	print("REPAIR t=5.25s front=",tie._front," count=",tie.count)
	_check(tie._pieces.size() == 1 and is_equal_approx(tie._front,9.0) and tie.count == 1, "progressive repair")
	for i in 135: tie.advance(1.0/60)
	_check(tie.count == 0 and tie._pieces[0].pos.size() == 13, "fully repaired at 7.5s")
	_check(tie._cloth.get_bone_pose(11).is_equal_approx(tie._cloth.get_bone_pose(12)), "rendered seam rejoined")
	for fraction in [0.7, 0.3]:
		hit = camera.unproject_position(tie.center_world(fraction))
		_check(tie.stroke(camera, hit-Vector2(60,0), hit+Vector2(60,0)), "recut remaining tie")
		for i in 80: tie.advance(1.0/60)
	_check(tie.count == 2 and tie._pieces.size() == 3, "repair delay restarts after latest cut")
	tie.reset()
	_check(tie.count == 0 and tie._pieces.size() == 1 and tie._pieces[0].pos.size() == 13, "immediate reset")
	actor.free()
	var tachy := Avatar.new()
	root.add_child(tachy)
	_check(tachy.load_skin("tachy"), "load Tachy")
	var other := TieCut.new()
	other.setup(tachy)
	other.advance(1.0/60)
	_check(not other.available and not other.stroke(camera,begin,end), "Tachy has no tie")
	tachy.free()
	print("TIE_TEST failures=",failures)
	quit(0 if failures == 0 else 1)
