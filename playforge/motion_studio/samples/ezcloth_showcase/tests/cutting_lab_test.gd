extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
var lab
var output := ""
var movie := false
var render := false
var sequence := 0
var errors := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok:bool, why:String) -> void:
	if not ok:
		errors += 1
		push_error(why)

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../test-results/tearing/cutting")
	movie = "movie" in OS.get_cmdline_user_args()
	render = DisplayServer.get_name() != "headless"
	if not render: root.size = Vector2i(1440,900)
	DirAccess.make_dir_recursive_absolute(output.path_join("frames"))
	lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	if render:
		for i in 12: await RenderingServer.frame_post_draw
	for role in ["eve","tachy"]:
		if role != lab.role:
			var cam_before := [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly]
			lab.load_actor(role)
			check(cam_before == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], role+" camera moved on actor switch")
		check(lab.actor.hair.ten != null, role + " hair default")
		lab.framing(false)
		var c0 := [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly]
		lab.choose_tool(0)
		check(c0 == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], role+" camera moved on choose_tool(0)")
		await process_frame
		await process_frame
		await record("before",16)
		var start: Vector2 = lab.camera.unproject_position(Vector3(-0.098,1.186,0.13))
		var end: Vector2 = lab.camera.unproject_position(Vector3(0.098,1.094,0.10))
		var before := root.get_texture().get_image() if render else null
		await drag(start,end,"suit")
		check(lab.suit.count==1 and not lab.suit.last_hit_armor,role+" suit missed or misclassified as armor")
		await record("torn",18)
		if role == "eve":
			# 통합 커팅(id=1)으로 이브 넥타이 부분 절단(매달림) -> 완전 절단 검증
			var c_tie := [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly]
			lab.choose_tool(1)
			check(c_tie == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], "eve camera moved on choose_tool(1)")
			var row := 6
			var w: Vector2 = lab.tie._widths[row]
			var strip = lab.tie._pieces[0]
			var l: Vector2 = lab.camera.unproject_position(strip.pos[row] + strip.basis.x*w.x)
			var r: Vector2 = lab.camera.unproject_position(strip.pos[row] + strip.basis.x*w.y)
			for reverse in [false, true]:
				var first := r if reverse else l
				var last := l if reverse else r
				var outside := first + last.direction_to(first)*10
				for portion in [0.25, 0.5, 0.5, 0.75]:
					check(lab.tie.stroke(lab.camera, outside, first.lerp(last, portion)), "tie precision stroke missed")
					check(absf(lab.tie.partial_fraction-portion) < 0.001 and lab.tie._pieces.size() == 1, "tie width mismatch at %s" % portion)
				check(lab.tie.count == 3, "tie repeat counted twice")
				check(lab.tie.stroke(lab.camera, last + first.direction_to(last)*10, first.lerp(last, 0.7)) and lab.tie._pieces.size() == 2, "opposite tie stroke did not release")
				lab.tie.reset()
			var tc: Vector2 = lab.camera.unproject_position(lab.tie.center_world(0.5))
			check(lab.tie.stroke(lab.camera, tc - Vector2(60, 0), tc), "eve partial tie cut missed")
			check(lab.tie.partial_row > 0, "eve tie did not enter partial hanging state")
			print("TIE fraction=", lab.tie.partial_fraction)
			check(absf(lab.tie.partial_fraction-0.5) < 0.08, "tie half cut coverage")
			var saved: float = lab.tie.partial_fraction
			check(lab.tie.ten != null and lab.tie.ten.settings.targetFramerate == 60, "tie EzCloth default")
			var tail: Vector3 = lab.tie.center_world(1.0)
			for _k in 24: lab._physics_process(1.0/60)
			check(lab.tie._pieces.size() == 1 and tail.distance_to(lab.tie.center_world(1.0)) > 0.0001, "eve partial tie did not swing")
			check(lab.tie.ten != null and lab.tie.ten.points.size() > 39, "EzCloth cut topology")
			check(lab.tie.partial_fraction == saved, "tie seam changed during simulation")
			await record("tie_partial", 8)
			var tc2: Vector2 = lab.camera.unproject_position(lab.tie.center_world(0.5))
			check(lab.tie.stroke(lab.camera, tc2 - Vector2(90, 0), tc2 + Vector2(90, 0)), "eve full tie cut missed")
			check(lab.tie.partial_row == -1, "eve tie stayed partial after full swipe")
			for k in 315: lab.tie.advance(1.0/60)
			check(lab.tie._fold_mat != null and lab.tie._fold_mat.get_shader_parameter("repair_clock") > 6.0,"tie fold shader")
			for k in 145: lab.tie.advance(1.0/60)
			check(lab.tie._fold_mat == null and lab.tie._cloth.get_node("Necktie").mesh == lab.tie._intact,"tie original mesh")
			check(lab.tie.ten != null and lab.tie.ten.points.size() == 39 and lab.tie.count == 0, "EzCloth tie repair")
			lab.tie.reset()
		if render:
			var after := root.get_texture().get_image()
			var skin_pixels := 0
			var samples := 0
			for i in range(2,19):
				var center := Vector2i(start.lerp(end,i/20.0))
				for j in range(-12,13):
					var point := center+Vector2i(0,j)
					var original := before.get_pixelv(point)
					var color := after.get_pixelv(point)
					if color.r>0.32 and color.r>color.g+0.045 and color.g>color.b and absf(original.r-color.r)+absf(original.g-color.g)+absf(original.b-color.b)>0.16:
						skin_pixels += 1
					samples += 1
			print(role," changed warm samples in waist tear ",skin_pixels,"/",samples)
			check(skin_pixels>samples*0.25,role+" missing skin in waist tear")
		for i in 45:
			lab._physics_process(1.0/60)
			var t := smoothstep(0,44,i)
			lab.span = lerpf(0.96,0.42,t)
			lab.height = lerpf(1.355,1.14,t)
			lab.yaw = lerpf(0,0.19,t)
			lab.update_camera()
			if movie: await record("")
		await record("motion",13)
		# 메뉴 선택은 카메라를 변경하지 않으므로 테스트에서 직접 후면 시점으로 이동해 헤어를 검증한다.
		var pre_cut_cam := [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly]
		lab.choose_tool(1)
		check(pre_cut_cam == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], role+" camera moved on cut tool")
		lab.yaw = lab.turntable.rotation.y + (2.53 if role == "eve" else 0.24)
		lab.pitch = 0.0
		lab.height = 1.08 if role == "eve" else 1.49
		lab.span = 1.48 if role == "eve" else 0.64
		lab.update_camera()
		await record("long",16)
		var id: int = lab.actor.hair._tail_strand_ids[0] if role=="eve" else 2
		var row := 4 if role=="eve" else 1
		var pivot:Vector3 = lab.hair_cut.center(id,row).lerp(lab.hair_cut.center(id,row+1),0.35 if role=="eve" else 0.05)
		var p:Vector2 = lab.camera.unproject_position(pivot)
		var w:float = root.size.y/lab.span
		var first:Vector2 = Vector2(root.size.x*0.36,p.y+0.012*w)
		var last:Vector2 = Vector2(root.size.x*0.84,p.y-0.012*w)
		print(role," hair pick ",p," blade ",first," -> ",last)
		await drag(first,last,"hair")
		var cut = lab.hair_cut
		var hair = lab.actor.hair
		print(role," links ",lab.links," -> ",hair.link_count()," particles removed ",cut.removed.size()," separated faces ",cut.detached_triangles," pieces ",cut.debris.size())
		check(cut.cuts>=1 and hair.link_count()<lab.links and not cut.debris.is_empty() and cut.hanging_flaps.is_empty(),role+" hair missed")
		var faces := 0
		for s in cut._surfaces:
			faces += (s.arr[Mesh.ARRAY_INDEX].size()-s.ids.size())/3
			check(s.node.mesh.surface_get_arrays(s.slot)[Mesh.ARRAY_INDEX].size()==s.ids.size(),"render indices unchanged")
		# 삼각형 클리핑 1회마다 원본 1삼각형이 3삼각형(유지+절단)으로 분해되므로
		# (원본 - 유지) + 2 * split_triangles == detached_triangles 불변식이 성립한다.
		check(cut.split_triangles >= 0 and faces + 2 * cut.split_triangles == cut.detached_triangles, "lost hair triangles (faces=%d split=%d detached=%d)" % [faces, cut.split_triangles, cut.detached_triangles])
		check(lab.suit.count==1,"lost suit marks")
		for link in hair.standard_links+hair.bend_links:
			check(not (link.a in cut.removed or link.b in cut.removed),"cross-cut spring")
		for link in hair.stretch_links: check(not link.idx in cut.removed,"root tether")
		if not cut.debris.is_empty():
			var initial:float = cut.debris[0].node.global_position.y
			for i in 72:
				lab._physics_process(1.0/60)
				if i==10:
					check(cut.debris.size()>0 and cut.debris[0].node.global_position.y<initial-0.05,"no gravity")
					await record("fall")
				elif movie and i<52: await record("")
			check(cut.debris.is_empty(),"debris retained")
		else:
			for i in 24:
				lab._physics_process(1.0/60)
			await record("fall")
		for point in hair.p_pos: check(point.is_finite(),"unstable hair")
		await record("trim",20)
		check(not cut.stroke(lab.camera,Vector2(5,5),Vector2(42,9)),"background stroke")
		if role=="eve":
			var mid:Vector2 = lab.camera.unproject_position(cut.center(id,2))
			var n:int = hair.link_count()
			check(cut.stroke(lab.camera,mid-Vector2(200,1),mid+Vector2(200,1)) and hair.link_count()<n,"repeat cut")
		var remaining := 0
		for s in cut._surfaces: remaining += s.ids.size()
		for frame in (170 if role == 'eve' else 98): cut.advance(1.0/60)
		var waiting := 0
		for s in cut._surfaces: waiting += s.ids.size()
		check(waiting == remaining and cut.cuts > 0, role+" early repair")
		for frame in 130: cut.advance(1.0/60)
		var folding := false
		for s in cut._surfaces:
			if not s.has("fold"): continue
			folding = true
			check(s.fold.node.mesh.surface_get_material(0) == s.fold.mat and s.fold.node.get_node(s.fold.node.skeleton) == s.node.get_node(s.node.skeleton) and s.grow and s.fold.mat.get_shader_parameter("growth_clock") > 0.0 and s.fold.mat.shader == s.original.surface_get_material(s.slot).shader, role+" active fold shader")
		check(folding, role+" missing fold mesh")
		var during := 0
		for s in cut._surfaces: during += s.ids.size()
		check(during > remaining and cut.cuts > 0, role+" progressive repair")
		for frame in 156: cut.advance(1.0/60)
		check(cut.cuts == 0 and hair.link_count()==lab.links and cut.removed.is_empty(), role+" automatic repair")
		for s in cut._surfaces: check(s.node.mesh==s.original, role+" original mesh")
		lab.reset()
		check(hair.link_count()==lab.links and lab.suit.count==0 and cut.removed.is_empty(),"reset")
		for s in cut._surfaces: check(s.node.mesh==s.original,"reset mesh")
		await record("reset",9)
		if role=="eve":
			lab.toggle_fringe()
			await record("fringe",15)
			var fringe:Vector2 = lab.camera.unproject_position(cut.center(1,2))
			await drag(fringe-Vector2(100,1),fringe+Vector2(145,1),"bangs")
			check(cut.cuts==1 and not cut._limits.has(hair._tail_strand_ids[0]),"fringe cut through to ponytail")
			for i in 22:
				lab._physics_process(1.0/60)
				if movie: await record("")
			await record("bangs",14)
			lab.reset()
	print("CUTTING LAB frames=",sequence," errors=",errors)
	quit(0 if errors==0 else 1)

func button(pos:Vector2,down:bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = pos
	e.pressed = down
	lab._unhandled_input(e)

func drag(a:Vector2,b:Vector2,tag:String) -> void:
	button(a,true)
	print("drag ",tag," from ",a," to ",b," active=",lab.dragging," paused=",lab.paused)
	for i in range(1,17):
		var e := InputEventMouseMotion.new()
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
		e.position = a.lerp(b,i/16.0)
		lab._unhandled_input(e)
		if i==12: await record(tag+"_drag")
		elif movie: await record("")
	print("release ",tag," active=",lab.dragging," preview=",lab.last_preview)
	button(b,false)

func record(tag:String,hold:=1) -> void:
	if not render: return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if tag!="": check(image.save_png(output.path_join(lab.role+"_"+tag+".png"))==OK,"PNG")
	if movie:
		for j in hold:
			check(image.save_jpg(output.path_join("frames/%04d.jpg"%sequence),0.97)==OK,"JPG")
			sequence+=1
