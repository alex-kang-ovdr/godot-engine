extends SceneTree
## Deterministic input clock. CPU cost excludes rendering, scheduling and camera animation.
const Scene = preload("res://demo/cutting_lab.tscn")
var failures := 0

# Profile the real synchronous path without adding clocks to the shipping code.
class TimedCut extends "res://scripts/hair_cut.gd":
	var plan_us := 0
	var skin_us := 0
	var split_us := 0
	var mesh_us := 0

	func _skin(s: Dictionary, selected: Dictionary = {}) -> PackedVector3Array:
		var at := Time.get_ticks_usec()
		var out := await super._skin(s,selected)
		skin_us += Time.get_ticks_usec()-at
		return out

	func _plan(selected: Dictionary, cam: Camera3D, a: Vector2, blade: Vector2, skins: Array = [], screens: Array = []) -> Array:
		var at := Time.get_ticks_usec()
		var out := await super._plan(selected,cam,a,blade,skins,screens)
		plan_us += Time.get_ticks_usec()-at
		return out

	func _split_surface(job: Dictionary, cam: Camera3D, a: Vector2, blade: Vector2, selected: Dictionary, broken: Dictionary) -> bool:
		var at := Time.get_ticks_usec()
		var out := await super._split_surface(job,cam,a,blade,selected,broken)
		split_us += Time.get_ticks_usec()-at
		return out

	func _rebuild_hair(node: MeshInstance3D, original: ArrayMesh) -> void:
		var at := Time.get_ticks_usec()
		await super._rebuild_hair(node,original)
		mesh_us += Time.get_ticks_usec()-at


func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)

func run() -> void:
	root.size = Vector2i(1440,900)
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("tachy")
	lab.choose_tool(1)
	lab.yaw = lab.turntable.rotation.y + 0.24
	lab.pitch = 0
	lab.height = 1.49
	lab.span = 0.64
	lab.update_camera()
	for i in 40: lab._physics_process(1.0/60)
	var cut := TimedCut.new()
	cut.setup(lab.actor)
	lab.hair_cut = cut
	var p: Vector2 = lab.camera.unproject_position(cut.center(2,1).lerp(cut.center(2,2),0.05))
	var a := Vector2(518,p.y+16)
	var b := Vector2(1210,p.y-16)
	for trial in 4:
		for slow in [false,true]:
			cut.reset()
			cut.plan_us = 0
			cut.skin_us = 0
			cut.split_us = 0
			cut.mesh_us = 0
			var before: int = lab.actor.hair.link_count()
			lab.begin_press(a)
			var times := []
			for i in range(1,7):
				var at := Time.get_ticks_usec()
				var point := a.lerp(b,i/6.0)
				lab.move_press(point,i*(300 if slow else 25))
				if slow:
					lab._slow_tick(lab._drag_started+i*300-1)
					check(lab.start.is_equal_approx(a.lerp(b,(i-1)/6.0)),"early or skipped chord")
					lab._slow_tick(lab._drag_started+i*300)
					check(lab.start.is_equal_approx(point),"wrong endpoint")
				times.append(Time.get_ticks_usec()-at)
			check(lab._slow_cut==slow,"speed classification")
			var changed: int = lab.actor.hair.link_count()
			check((changed<before)==slow,"unexpected cut before release")
			var at := Time.get_ticks_usec()
			lab.dragging=false
			check(lab.finish_stroke(),"release failed")
			times.append(Time.get_ticks_usec()-at)
			if slow:
				check(changed==lab.actor.hair.link_count(),"release replayed entire path")
				check(lab._stroke_budget.lanes.size()<=cut.Profile.STROKE_LIMITS.hair,"exceeded stroke cap")
			print("CPU trial=",trial," slow=",slow," links=",lab.actor.hair.link_count()," steps_us=",times," skin/plan_excl_skin/split/rebuild_us=",[cut.skin_us,cut.plan_us-cut.skin_us,cut.split_us,cut.mesh_us])
	cut.reset()
	lab.begin_press(a)
	lab.move_press(a+Vector2(35,20),210)
	lab._slow_tick(lab._drag_started+300)
	var saved: Vector2 = lab.start
	var prev: int = cut.cuts
	lab._slow_tick(lab._drag_started+600)
	check(cut.cuts==prev and lab.start==saved,"stationary repeat")
	lab.move_press(saved+Vector2(0,50),870)
	lab._slow_tick(lab._drag_started+900)
	check(lab.start==saved+Vector2(0,50),"corner skipped")
	lab.cancel()
	check(not lab.dragging and not lab._slow_cut,"cancel left active gesture")
	lab.reset()
	lab.framing(false)
	lab.choose_tool(0)
	a = lab.camera.unproject_position(Vector3(-0.098,1.186,0.13))
	b = lab.camera.unproject_position(Vector3(0.098,1.094,0.10))
	# Same four chords with the original per-chord snapshot policy.
	var cold := []
	for i in range(1,5):
		var at := Time.get_ticks_usec()
		var first := a.lerp(b,(i-1)/4.0)
		var last := a.lerp(b,i/4.0)
		lab.suit.preview(lab.camera, first, last, true)
		lab.suit.stroke(lab.camera, first, last, true)
		lab.suit.cancel_preview()
		cold.append(Time.get_ticks_usec()-at)
	print("SUIT rebuild per chord us ",cold)
	lab.suit.reset()
	var batch_time := Time.get_ticks_usec()
	lab.begin_press(a)
	print("PICK down us ",Time.get_ticks_usec()-batch_time," blocks ",lab.suit._chunks.size()-lab.suit._chunks.count(null),"/",lab.suit._chunks.size())
	check(lab.suit._chunks.has(null),"picked entire suit on down")
	check(lab.suit.count==0,"touch alone tore suit")
	var first_move := a.lerp(b,0.06)
	lab.move_press(first_move,50)
	check(lab.suit.count==1 and lab.start==first_move,"first move did not tear immediately")
	# Compare against a single unculled mesh in the exact same frozen pose.
	var suit = lab.suit
	for block in suit._chunks.size():
		if not suit._chunks[block]: suit._pick_batch(block)
	var faces := PackedVector3Array()
	for idx in suit._indices: faces.append(suit._posed[idx])
	var full := TriangleMesh.new()
	full.create_from_faces(faces)
	var inv: Transform3D = suit._body.global_transform.affine_inverse()
	for j in 21:
		var screen := a.lerp(b,j/20.0)
		var origin: Vector3 = inv * lab.camera.project_ray_origin(screen)
		var direction: Vector3 = (inv.basis * lab.camera.project_ray_normal(screen)).normalized()
		var ref := full.intersect_ray(origin,direction)
		var hit: Dictionary = suit._ray(origin,direction)
		check(not ref.is_empty() and hit.get("face_index",-1)==ref.get("face_index",-1),"wrong frontmost triangle")
	var deadline: int = lab._next_cut
	var sample := []
	var prefix := PackedVector4Array()
	for i in range(1,5):
		var at := Time.get_ticks_usec()
		lab._preview_at = 0
		var point := a.lerp(b,i/4.0)
		lab.move_press(point,i*100)
		var mid := Time.get_ticks_usec()
		lab._slow_tick(deadline+100*(i-1)-1)
		check(lab.start.is_equal_approx(first_move if i==1 else a.lerp(b,(i-1)/4.0)), "tear applied early")
		lab._slow_tick(deadline+100*(i-1))
		check(lab.start.is_equal_approx(point), "missed 100 ms tear")
		check(lab.suit.count==1, "continuous tear consumed extra slots")
		if i == 1: prefix = lab.suit._paths.slice(0,2)
		check(lab.suit._paths.slice(0,2)==prefix,"committed tear moved")
		sample.append([mid-at,Time.get_ticks_usec()-mid])
	print("SUIT preview/commit us ",sample," cuts=",lab.suit.count)
	var last_index: int = lab.suit.SAMPLES-1
	var length: float = lab.suit._paths[last_index].w
	check(length>0.15,"continuous tear lost earlier path")
	lab.move_press(b+Vector2(-35,10),450)
	lab.dragging = false
	lab.finish_stroke()
	check(lab.suit.count==1 and lab.suit._paths[last_index].w>length and lab.suit._picker.is_empty(),"final short chord or picker cleanup")
	lab.cancel()
	lab.suit.reset()
	lab.begin_press(a)
	var sealed := PackedVector4Array()
	for i in range(1,19):
		var point := a.lerp(b,i/18.0)
		check(lab.suit.stroke(lab.camera,a.lerp(b,(i-1)/18.0),point,true),"failed chord")
		if i == 8: sealed = lab.suit._paths.slice(0,9)
		if i > 8: check(sealed == lab.suit._paths.slice(0,9),"rewrote sealed path")
	check(lab.suit.count>=3 and lab.suit._paths[8]==lab.suit._paths[9],"missing continuation")
	lab.cancel()
	print("SLOW_CUT failures=",failures)
	quit(1 if failures else 0)
