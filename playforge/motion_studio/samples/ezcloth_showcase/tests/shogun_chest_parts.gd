extends SceneTree

var lab
var out: String
var failures := 0

func _initialize(): run.call_deferred()

func check(ok: bool, message: String):
	if not ok:
		push_error(message)
		failures += 1

func shot(label: String):
	if DisplayServer.get_name() == "headless": return
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(out.path_join(label+".png")) == OK,"capture")

func profile_shots(plates, cut, prefix: String):
	if DisplayServer.get_name() == "headless": return
	var poses = cut._skin_poses(plates.source.skin)
	var xf: Transform3D = poses[plates.spine]
	var forward := xf.basis.z.normalized()
	var origin := xf * Vector3(0,1.515,0.06)
	print("profile forward=",forward)
	for degrees in [0,45,90]:
		lab.yaw = atan2(forward.x,forward.z)+deg_to_rad(degrees)
		lab.update_camera()
		lab.camera.size = 0.785
		lab.camera.h_offset = 0
		lab.camera.position = origin + lab.camera.basis.z*3
		await shot(prefix+str(degrees))
		if prefix=="free-":
			lab.camera.size = 0.245
			lab.camera.position = xf*Vector3(0,1.438,0.091)+lab.camera.basis.z*3
			await shot("trim-"+str(degrees))

	if prefix == "free-":
		var focus := xf*Vector3(0,1.377,0.121)
		# The helmet shares the body surface. Exclude its triangles only in
		# the inspection mesh so the vertical shot keeps the full collar.
		var complete: ArrayMesh = plates.source.mesh
		var body := complete.surface_get_arrays(0)
		var ids := PackedInt32Array()
		var faces: PackedInt32Array = body[Mesh.ARRAY_INDEX]
		var v: PackedVector3Array = body[Mesh.ARRAY_VERTEX]
		for k in range(0,faces.size(),3):
			if minf(v[faces[k]].y,minf(v[faces[k+1]].y,v[faces[k+2]].y))<1.508:
				ids.append_array(faces.slice(k,k+3))
		body[Mesh.ARRAY_INDEX] = ids
		plates.source.mesh = plates.build_mesh(body)
		var hidden := []
		for mesh in lab.actor.find_children("*","MeshInstance3D",true,false):
			if mesh != plates.source and mesh.visible:
				hidden.append(mesh)
				mesh.visible = false
		for elevation in [90,45,-35]:
			var view := xf.basis.orthonormalized()*Basis(Vector3.RIGHT,-deg_to_rad(elevation))
			lab.camera.size = 0.337
			lab.camera.transform = Transform3D(view,focus+view.z*3)
			await shot("top-"+str(elevation))
			if elevation==90:
				plates.source.mesh = complete
				for mesh in hidden: mesh.visible = true

func run():
	var args = OS.get_cmdline_user_args()
	if not ProjectSettings.load_resource_pack(args[0],false): quit(1);return
	out = args[1]
	if DisplayServer.get_name() == "headless": root.size = Vector2i(920,900)
	lab = load("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	await process_frame
	lab.load_actor("shogun")
	await process_frame
	lab.hud.hide()
	lab.height = 1.51
	lab.span = .72
	lab.yaw = -0.47
	lab.pitch = 0
	lab.update_camera()
	lab.camera.position += lab.camera.global_basis.x * 0.045
	lab.choose_tool(1)
	var cut = lab.hair_cut
	var plates = cut.chest_panels
	if not plates: push_error("No panels"); quit(1); return
	for side in 2:
		var fixed := 0
		for i in 56:
			var row := i/7
			var col := i%7
			var point := preload("res://scripts/chest_dynamics.gd").surface_point("eve",row,col)
			if side: point.x = -point.x
			check(plates.grid[side*56+i].is_equal_approx(point+Vector3(0,1.396,0.0294)),"Eve grid")
			var pin := row in [0,7] or col in [0,6]
			if pin: fixed += 1
			check((plates.depths[side*56+i]==0.0)==pin,"Eve perimeter pins")
		check(fixed==26,"Eve fixed count")
		check(plates.gussets[side].size()>=42,"side lining sewn")
	var tri: PackedVector3Array = plates.layer_ref
	var used := {}
	var valid_refs := true
	for k in range(0,plates.layer_links.size(),12):
		var panel: int = plates.layer_owner[int(plates.layer_links[k])]
		var face := PackedVector3Array()
		for corner in range(k+1,k+4):
			var j := int(plates.layer_links[corner])
			var source: int = plates.ref_vertex_ids[j]
			var key := Vector2i(panel,source)
			valid_refs = valid_refs and plates.ref_panels[j]==panel and used.get(key,j)==j
			valid_refs = valid_refs and tri[j]==plates.arrays[Mesh.ARRAY_VERTEX][source]
			used[key] = j
			face.append(tri[j])
		var n := (face[1]-face[0]).cross(face[2]-face[0])
		check(n.dot(Vector3.FORWARD)*plates.layer_links[k+7]>=0,"Min Normal into lining")
	print("layer_reference_count=",tri.size()," used=",used.size())
	check(valid_refs and tri.size()==used.size() and tri.size()<=180,"compact stable panel references")
	check(plates.set_layer_sleep(false) and plates.active_count()==60,"press only keeps all mobile")
	for tick in 8: check(lab.actor.step_sim(1.0/60,Vector3.ZERO,tick==0),"press only step")
	for side in 2:
		check(plates.patches[side].read_spring_counts().layered==30,"live Min Normal links")
	check(plates.deltas[30].length()>0.00001,"pressed particle simulates")
	plates.set_preview(true,1)
	check(plates.patches[0].read_spring_counts().layered==30-plates.layer_counts[0] and plates.active_count()==60,"press only unlink")
	check(plates.set_layer_sleep(true) and plates.active_count()==plates.layer_counts[0],"wake only unlinked particles")
	check(plates.held_count+plates.active_count()==60,"unbroken links remain asleep")
	check(plates.set_layer_sleep(false),"press only after partial release")
	check(plates.tune_layered(4.0,0.35) and plates.rebuild_layered(110.0,true),"press only retune and rebuild")
	check(plates.patches[1].read_spring_counts().layered==30,"opposite pressure retained")
	check(plates.tune_layered(3.0,0.18) and plates.rebuild_layered(100.0,true),"restore layer settings")
	check(plates.set_layer_sleep(true),"restore default sleep")
	plates.set_preview(false)
	for tick in 90:
		if not plates.dressing or not plates.step_dressing(1.0/60): break
	var source_id: int = plates.ref_vertex_ids[int(plates.layer_links[1])]
	var lost := PackedInt32Array([source_id])
	plates.remove_layer_vertices(lost)
	var wake_count: int = plates.active_count()
	check(wake_count>0 and wake_count<30 and plates.missing==0,"vertex removal wakes affected particles")
	check(wake_count+plates.held_count==60 and plates.mobile_count[1]==0,"surviving links keep sleeping")
	for k in range(0,plates.layer_links.size(),12):
		var hit := false
		for j in range(k+1,k+4):
			if plates.ref_vertex_ids[int(plates.layer_links[j])]==source_id: hit = true
		var particle := int(plates.layer_links[k])
		check(plates.held(particle/56,particle%56)!=hit,"source vertex dependency")
	plates.remove_layer_vertices(lost)
	check(plates.rebuild_layered(100.0,true) and plates.active_count()==wake_count,"rebuild preserves broken links")
	check(plates.set_layer_sleep(false) and plates.patches[0].read_spring_counts().layered==30-wake_count,"lost links stay unpressed")
	plates.restore()
	check(plates.set_layer_sleep(true) and plates.active_count()==0 and plates.held_count==60,"restore vertex links")
	print("vertex_loss_wake=",wake_count)
	var first_hit := Vector2.ZERO
	var points = plates.pose(cut._skin_poses(plates.source.skin))
	check(plates.awake == [false,false] and plates.advance_ns()==0,"both asleep")
	var dense_base: Array = plates.original.surface_get_arrays(0)
	var dense_ids: PackedInt32Array = plates.arrays[Mesh.ARRAY_INDEX]
	var dense_verts: PackedVector3Array = plates.arrays[Mesh.ARRAY_VERTEX]
	var dense_weights: PackedFloat32Array = plates.arrays[Mesh.ARRAY_WEIGHTS]
	var dense_spans: Array = plates.INNER_FACES.duplicate()
	dense_spans.append([dense_base[Mesh.ARRAY_INDEX].size()/3,dense_ids.size()/3-1])
	var dense_faces := 0
	for dense_span in dense_spans:
		for k in range(dense_span[0]*3,(dense_span[1]+1)*3,3):
			var dense_c := (dense_verts[dense_ids[k]]+dense_verts[dense_ids[k+1]]+dense_verts[dense_ids[k+2]])/3.0
			if absf(dense_c.x)<=0.12 and dense_c.y>=1.32 and dense_c.y<=1.46 and dense_c.z>0.05: dense_faces += 1
	print("front_faces=",dense_faces," vertices=",dense_verts.size())
	check(abs(dense_faces-4144)<208,"front density within 5% of Eve sample")
	for k in range(dense_base[Mesh.ARRAY_VERTEX].size()*4,dense_weights.size(),4):
		check(is_equal_approx(dense_weights[k]+dense_weights[k+1]+dense_weights[k+2]+dense_weights[k+3],1.0),"fabric skin dense_weights")
	var shell_peak := 0.0
	for panel in plates.panels:
		for id in panel:
			var v: Vector3 = plates.arrays[Mesh.ARRAY_VERTEX][id]
			shell_peak = maxf(shell_peak,v.z)
	check(absf(shell_peak-0.16411)<0.0005,"armor crown height")
	print("shell_peak_mm=",shell_peak*1000)
	# Sample both halves of the fitted garment across its central arc.
	var previous_slope := 0.0
	for n in range(-12,13):
		var probe := Vector3(n*0.005,1.38,0.124)
		var fitted_point: Vector3 = plates.inner_profile(probe)
		var shell: Vector3 = plates.shell_vertex(Vector3(probe.x,probe.y,0.139))
		check(absf(shell.z-fitted_point.z-0.014)<0.001,"uniform panel inset")
		var mirror: Vector3 = plates.inner_profile(Vector3(-probe.x,probe.y,probe.z))
		check(absf(fitted_point.z-mirror.z)<0.00001,"symmetric under both plates")
		var next: Vector3 = plates.inner_profile(probe+Vector3.RIGHT*0.005)
		var slope := (next.z-fitted_point.z)/0.005
		if n>-12: check(absf(slope-previous_slope)<0.03,"continuous panel curvature")
		previous_slope = slope
	await shot("before")
	for side in 2:
		for i in [1,0,2,3,4,5]:
			var index: int = i + 6*side
			if plates.missing & (1<<index): continue
			var ids = plates.panels[index]
			var best := 0.0
			var center := Vector2.ZERO
			for j in range(0,ids.size(),3):
				var a: Vector2 = lab.camera.unproject_position(points[ids[j]])
				var b: Vector2 = lab.camera.unproject_position(points[ids[j+1]])
				var c: Vector2 = lab.camera.unproject_position(points[ids[j+2]])
				var area := absf((a-b).cross(c-b))
				if area > best:
					best = area
					center = (a+b+c)/3
			var start := center-Vector2(4,0)
			var end := center+Vector2(4,0)
			if index == 1: first_hit = center
			check(lab.stroke_at("hair",lab.camera,start,end),"stroke %d" % index)
			check(plates.missing & (1<<index) != 0,"plate %d" % index)
			if index == 1:
				check(cut.debris.size()==1,"single small panel")
				check(not lab.stroke_at("hair",lab.camera,start,end),"duplicate stroke")
				if cut.debris.is_empty(): quit(1); return
				var y: float = cut.debris[0].node.global_position.y
				for frame in 8: cut.advance(1.0/60)
				var drop: float = y-cut.debris[0].node.global_position.y
				print("drop_m=",drop)
				check(drop>0.01,"no fall")
				await shot("fall")
		check(lab.actor.step_sim(1.0/60,Vector3.ZERO,false),"wake")
		check(plates.drivers[0] != null and (plates.drivers[1] != null)==(side==1),"released side drivers")
		check(plates.awake == [true,side == 1],"independent sleep")
		var arr = plates.source.mesh.surface_get_arrays(0)
		var base = plates.original.surface_get_arrays(0)
		for half in 2:
			var bound := 0
			for part in plates.render_ranges[half]:
				for k in range(part[0]*4,part[1]*4+4):
					if arr[Mesh.ARRAY_BONES][k] == plates.chest_skin.bind_ids[half] and arr[Mesh.ARRAY_WEIGHTS][k]>0.001: bound += 1
			check(bound>100 if half<=side else bound==0,"independent bone weights")
			var peak = 0.0
			var max_delta = 0.0
			var at = 0
			for span in plates.INNER_RANGES[half]:
				for id in range(span[0],span[1]+1):
					if arr[0][id].z > peak:
						peak = arr[0][id].z
						at = id
					max_delta = maxf(max_delta,arr[0][id].distance_to(base[0][id]))
			print("half=",half," peak=",peak," max_delta=",max_delta," at=",at," base=",base[0][at]," actual=",arr[0][at])
			if half <= side:
				check(absf(peak-0.1678)<0.001,"released silhouette")
			else:
				check(max_delta<0.00001 and absf(peak-0.15025)<0.001,"covered half retains fitted profile")
		if side == 1:
			var worst_dot := 0.0
			for side_ranges in plates.render_ranges:
				for segment in side_ranges:
					for j in range(segment[0],segment[1]+1):
						var normal: Vector3 = arr[Mesh.ARRAY_NORMAL][j]
						var tangent := Vector3(arr[Mesh.ARRAY_TANGENT][4*j],arr[Mesh.ARRAY_TANGENT][4*j+1],arr[Mesh.ARRAY_TANGENT][4*j+2])
						check(normal.is_finite() and tangent.is_finite(),"finite fabric tangent frame")
						if arr[Mesh.ARRAY_CUSTOM1][j*4]>0.0:
							worst_dot = maxf(worst_dot,absf(normal.dot(tangent)))
			check(worst_dot < 0.002,"orthogonal tangent frame")
			print("normal_tangent_max_dot=",worst_dot)
			var center_z := 0.0
			for span in plates.INNER_RANGES[0]:
				for id in range(span[0],span[1]+1):
					var vertex: Vector3 = arr[Mesh.ARRAY_VERTEX][id]
					if absf(vertex.x)<0.0001: center_z = maxf(center_z,vertex.z)
			check(center_z > 0.159 and center_z < 0.165,"continuous central fabric")
			print("center_mm=",center_z*1000)
			# Compare the crown to its two shoulders, 20 mm above and below.
			var contour := PackedFloat32Array([0,0,0])
			var changed_weights := 0
			for region in plates.render_ranges[0]:
				for j in range(region[0],region[1]+1):
					var v: Vector3 = dense_verts[j]
					if v.z<0.05: continue
					var total := 0.0
					for h in range(j*4,j*4+4):
						var weight: float = arr[Mesh.ARRAY_WEIGHTS][h]
						total += weight
						if absf(weight-dense_weights[h])>0.001: changed_weights += 1
					check(absf(total-1.0)<0.0002,"normalized released skin")
					if v.x<0.030 or v.x>0.065: continue
					for section in 3:
						if absf(v.y-(1.355+0.020*section))<0.003:
							contour[section] = maxf(contour[section],arr[0][j].z)
			print("contour_mm=",contour[0]*1000,",",contour[1]*1000,",",contour[2]*1000," adjusted_weights=",changed_weights)
			check(changed_weights>100,"skin transitions softened")
			for edge in [0,2]:
				var drop := contour[1]-contour[edge]
				check(drop>0.002 and drop<0.005,"rounded crown at 20 mm")
		print("mask=",plates.missing," pieces=",cut.debris.size())
		check(plates.missing == (63 if side==0 else 4095),"side isolation")
		check(lab.actor.cut_strips.is_empty(),"unrelated strips")
		for frame in 24: cut.advance(1.0/60)
		await shot("one-side" if side==0 else "off")
	if DisplayServer.get_name() != "headless":
		var last_camera: Transform3D = lab.camera.transform
		lab.camera.size = 0.235
		lab.camera.position += lab.camera.basis.y * 0.105 + lab.camera.basis.x * 0.039
		await shot("face")
		lab.camera.transform = last_camera
		lab.camera.size = lab.span
	# Sample the released fabric closest to the crown, using the vertex shader's weights.
	var surface: Array = plates.source.mesh.surface_get_arrays(0)
	var links: PackedFloat32Array = surface[Mesh.ARRAY_CUSTOM1]
	var best := INF
	var link := 0
	for k in range(0,links.size(),4):
		if links[k]<1.0: continue
		var point: Vector3 = surface[Mesh.ARRAY_VERTEX][k/4]
		var distance := point.distance_squared_to(plates.grid[30])
		if distance<best:
			best = distance
			link = k
	check(best<0.0001,"fabric vertex near crown")
	var sample_id := int(links[link])-1
	var skin: Skin = plates.source.skin
	var rig: Skeleton3D = lab.actor.rig
	var bind: int = plates.chest_skin.bind_ids[0]
	var joint := skin.get_bind_bone(bind)
	var influence := 0.0
	for slot in range(link,link+4):
		if surface[Mesh.ARRAY_BONES][slot] == bind: influence += surface[Mesh.ARRAY_WEIGHTS][slot]
	print("crown_bone_weight=",influence)
	check(influence>0.5 and influence<=1.0,"crown weighted to released joint")
	var sample: Vector3 = surface[Mesh.ARRAY_VERTEX][link/4]
	var max_motion := 0.0
	var timings := PackedInt64Array()
	for clip in 3:
		lab.actor.set_clip(clip)
		var fabric_low := INF
		var fabric_high := -INF
		var low := INF
		var high := -INF
		for tick in 60:
			check(lab.actor.step_sim(1.0/60,Vector3.ZERO,tick == 0),"motion")
			if clip == 1 and args.has("--motion") and DisplayServer.get_name() != "headless":
				var torso: Transform3D = cut._skin_poses(plates.source.skin)[plates.spine]
				lab.yaw = atan2(torso.basis.z.x,torso.basis.z.z)+PI/4
				lab.update_camera()
				lab.camera.size = 0.70
				lab.camera.h_offset = 0
				lab.camera.position = torso*Vector3(0,1.47,0.06)+lab.camera.basis.z*3
				await RenderingServer.frame_post_draw
				check(root.get_texture().get_image().save_png(out.path_join("sprint-%03d.png"%tick))==OK,"sprint frame")
			if tick > 0: timings.append(plates.advance_ns())
			var delta: PackedVector3Array = plates.original.surface_get_material(0).get_shader_parameter("chest_motion")
			if tick > 4:
				var top := lerpf(delta[sample_id].y,delta[sample_id+1].y,links[link+1])
				var bottom := lerpf(delta[sample_id+7].y,delta[sample_id+8].y,links[link+1])
				var y := lerpf(top,bottom,links[link+2])*links[link+3]
				var posed := rig.get_bone_global_pose(joint)*skin.get_bind_pose(bind)
				var neutral := rig.get_bone_global_pose(plates.spine)
				y += ((posed*sample)-(neutral*sample)).y*influence
				fabric_low = minf(fabric_low,y)
				fabric_high = maxf(fabric_high,y)
				low = minf(low,plates.deltas[30].y)
				high = maxf(high,plates.deltas[30].y)
			if clip == 0 and tick == 30 and DisplayServer.get_name() != "headless":
				await check_motion_pixels(plates,delta,"motion")
			for d in plates.deltas:
				check(d.is_finite(),"finite motion")
				max_motion = maxf(max_motion,d.length())
		print("fabric_swing_mm clip=",clip," range=",(fabric_high-fabric_low)*1000.0)
		if clip == 1: check(fabric_high-fabric_low > 0.018 and fabric_high-fabric_low < 0.090,"visible sprint excursion")
		if clip == 1: check(high-low > 0.020 and high-low < 0.090,"sprint excursion")
		print("swing_mm clip=",clip," range=",(high-low)*1000.0)
	timings.sort()
	print("chest advance median_us=",timings[timings.size()/2]/1000.0," p95_us=",timings[ceili(timings.size()*0.95)-1]/1000.0)
	print("peak_motion_m=",max_motion)
	# Eve's 44 mm virtual tip and 12 mm independent surface travel combine.
	var envelope: float = plates.Profile.PROFILES.eve.travel+plates.Profile.SOLVER.maxTravelCm*0.01
	check(max_motion > 0.04 and max_motion <= envelope,"Eve bone plus surface motion range")
	lab.actor.set_clip(0)
	lab.actor.reset_sim()
	lab.yaw = 0.28
	lab.update_camera()
	await shot("angle")
	await profile_shots(plates,cut,"free-")
	lab.yaw = -0.47
	lab.update_camera()
	lab.camera.position += lab.camera.global_basis.x * 0.045
	var before_drag: Transform3D = lab.camera.transform
	var prior_time: float = lab.actor.anim_time
	var prior_age: float = cut._cut_age
	var turn: float = lab.turntable.rotation.y
	var camera_yaw: float = lab.yaw
	lab.gizmo("speed",0.0)
	var turn_peak := 0.0
	for frame in 16:
		lab.turn_drag(Vector2(0.005,0))
		lab._physics_process(1.0/60)
		turn_peak = maxf(turn_peak,plates.deltas[30].length())
	print("paused turn peak_mm=",turn_peak*1000)
	check(is_equal_approx(prior_time,lab.actor.anim_time) and is_equal_approx(prior_age,cut._cut_age),"animation and repair clocks stopped")
	check(turn_peak>0.001 and lab.yaw==camera_yaw and absf(lab.actor.rotation.y-turn)>0.35,"right drag rotates stage with live cloth")
	lab.set_turn(rad_to_deg(turn))
	lab.gizmo("speed",0.5)
	for frame in 6: lab._physics_process(1.0/60)
	check(absf(cut._cut_age-prior_age-0.05)<0.0001,"repair tracks half speed")
	lab.gizmo("speed",1.0)
	lab.camera.transform = before_drag
	lab.actor.reset_sim()
	check(lab.sim_graphs.tune_bones(lab,{"enabled":false,"alpha":0.55}),"Shogun bone controls")
	check(not plates.bone_options.enabled and plates.bone_options.alpha==0.55,"live bone settings")
	check(lab.sim_graphs.tune_bones(lab,{}) and plates.bone_options.alpha==1.0,"Eve bone defaults")
	for frame in 460: cut.advance(1.0/60)
	check(plates.dressing,"automatic full repair fits the garment")
	for tick in 90:
		if not plates.dressing: break
		check(lab.actor.step_sim(1.0/60,Vector3.ZERO,false),"repair settles")
	check(plates.drivers == [null,null],"drivers cleared on restore")
	check(plates.missing==0 and plates.source.mesh==plates.original and cut.debris.is_empty(),"restore")
	cut.enqueue_stroke(lab.camera,first_hit-Vector2(4,0),first_hit+Vector2(4,0))
	for frame in 30:
		if not cut._running: break
		await process_frame
	check(not cut._running and plates.missing == 2,"queued stroke")
	check(plates.active_count()==60-plates.held_count,"destroyed panel releases only its links")
	for tick in 12: lab._physics_process(1.0/60)
	check(plates.active_count()>0 and plates.awake == [true,false],"queued cut wakes cloth")
	var partial_peak := 0.0
	for d in plates.deltas: partial_peak = maxf(partial_peak,d.length())
	print("queued active=",plates.active_count()," peak_mm=",partial_peak*1000)
	check(partial_peak > 0.0001,"queued stroke drives particle motion")
	if DisplayServer.get_name() != "headless": await check_motion_pixels(plates,plates.deltas,"partial")
	lab.reset()
	check(plates.active_count()==0,"restore pressure")
	check(plates.missing == 0 and cut.debris.is_empty(),"manual reset")
	plates.set_preview(true)
	check(plates.missing==0 and plates.source.mesh!=plates.original,"preview")
	plates.set_preview(false)
	check(plates.dressing,"layer fit started")
	check(plates.layer_fit.read_spring_counts().layered==60,"all plate links attached")
	await shot("dressing-start")
	for tick in 90:
		check(lab.actor.step_sim(1.0/60,Vector3.ZERO,false),"dressing")
		if tick in [5,10,20,30]: await shot("dressing-%d"%tick)
		if tick in [0,2,5,10,30,89]: print("fit tick=",tick," delta=",plates.deltas[30]," active=",plates.dressing)
		if not plates.dressing: break
	check(not plates.dressing and plates.source.mesh==plates.original,"preview restore")
	for panel in 12:
		plates.remove(1<<panel)
		check(plates.layer_fit.read_spring_counts().layered==60-plates.active_count(),"only detached links removed")
		check(plates.active_count()>0 and plates.active_count()==plates.layer_owner.count(panel),"layer owner %d"%panel)
		plates.restore()
	# Layered hold rebuilds must preserve the current cut mask and commit atomically.
	plates.remove(1)
	var layered_mask: int = plates.missing
	var layered_owner: PackedInt32Array = plates.layer_owner.duplicate()
	var layered_revision: int = plates.layer_revision
	check(plates.rebuild_layered(100.0,true),"valid layered rebuild")
	check(plates.missing==layered_mask,"layered rebuild preserves cut mask")
	check(plates.layer_owner==layered_owner and plates.layer_revision==layered_revision+1,"layered rebuild replaces binding")
	var rollback_owner: PackedInt32Array = plates.layer_owner.duplicate()
	var rollback_links: PackedFloat32Array = plates.layer_links.duplicate()
	var rollback_fit = plates.layer_fit
	var rollback_revision: int = plates.layer_revision
	var rollback_held: int = plates.held_count
	check(not plates.rebuild_layered(1.0,false),"invalid layered rebuild rejected")
	check(plates.layer_owner==rollback_owner and plates.layer_links==rollback_links and plates.layer_fit==rollback_fit,"failed layered rebuild rolls back data")
	check(plates.layer_revision==rollback_revision and plates.held_count==rollback_held and plates.missing==layered_mask,"failed layered rebuild rolls back state")
	var tune_owner: PackedInt32Array = plates.layer_owner.duplicate()
	var tune_revision: int = plates.layer_revision
	var tune_mask: int = plates.missing
	check(plates.tune_layered(4.0,0.35),"layered tuning accepted")
	check(plates.layer_owner==tune_owner and plates.layer_revision==tune_revision and plates.missing==tune_mask,"layered tuning preserves binding")
	for k in range(0,plates.layer_links.size(),12):
		check(is_equal_approx(plates.layer_links[k+8],0.4) and is_equal_approx(plates.layer_links[k+10],0.35),"tuned packed link parameters")
	check(plates.tune_layered(3.0,0.18),"layered tuning defaults restored")
	for k in range(0,plates.layer_links.size(),12):
		check(is_equal_approx(plates.layer_links[k+8],0.3) and is_equal_approx(plates.layer_links[k+10],0.18),"default packed link parameters")
	plates.restore()
	plates.set_preview(true,2)
	check(plates.held_count==60-plates.layer_owner.count(1) and plates.missing==0,"isolated link preview")
	plates.set_preview(false)
	lab.gizmo("speed",0.0)
	var frozen: PackedVector3Array = plates.deltas.duplicate()
	for tick in 5: lab._physics_process(1.0/60)
	check(plates.dressing and plates.deltas==frozen,"dressing shares stopped clock")
	lab.gizmo("speed",1.0)
	for tick in 100:
		if not plates.dressing: break
		lab._physics_process(1.0/60)
	check(not plates.dressing,"dressing resumes")
	for setting in [[8.0,1.0],[0.0,0.0]]:
		check(plates.tune_layered(setting[0],setting[1]),"layer limits accepted")
		plates.start_dressing()
		for tick in 120:
			if not plates.dressing: break
			check(plates.step_dressing(1.0/60),"fit with adjusted controls")
		check(not plates.dressing,"layer limits settle "+str(setting))
	plates.tune_layered(3.0,0.18)
	for panel in 12:
		plates.remove(1 << panel)
		check(plates.active_count()>0 and plates.active_count()<30,"single panel releases a subset")
		for tick in 6: check(lab.actor.step_sim(1.0/60,Vector3.ZERO,false),"partial step")
		var moving := 0
		for i in 112:
			if plates.deltas[i].length() < 0.00001: continue
			moving += 1
			check(i/56 == panel/6 and plates.layer_owner[i] == panel,"covered particle moved")
		check(moving > 0,"partial motion %d" % panel)
		plates.restore()
	plates.remove(1)
	var same = plates.patches[0]
	var other = plates.patches[1]
	var first := int(plates.active_count())
	plates.remove(2)
	check(plates.patches[0] == same and plates.patches[1] == other and plates.active_count()==first+plates.layer_counts[1],"overlap release and solver reuse")
	plates.restore()
	plates.remove(63 << 6)
	var solo := PackedInt64Array()
	for tick in 60:
		check(lab.actor.step_sim(1.0/60,Vector3.ZERO,false),"solo step")
		check(plates.awake == [false,true],"opposite side wake")
		if tick > 0: solo.append(plates.advance_ns())
	solo.sort()
	print("solo median_us=",solo[solo.size()/2]/1000.0)
	plates.set_preview(true)
	check(lab.actor.step_sim(1.0/60,Vector3.ZERO,false) and plates.awake == [true,true],"preview wake")
	plates.set_preview(false)
	check(plates.awake == [false,true],"restore prior side")
	plates.restore()
	for d in plates.deltas: check(d == Vector3.ZERO,"stale displacement")
	lab.yaw = 0.28
	lab.update_camera()
	await shot("armored-angle")
	lab.actor.reset_sim()
	await profile_shots(plates,cut,"shell-")
	check_clearance(plates,cut)
	check(plates.awake == [false,false] and plates.advance_ns()==0,"sleep after restore")
	print("chest failures=",failures)
	quit(1 if failures else 0)

func check_motion_pixels(plates,delta,label):
	var mat = plates.source.get_active_material(0)
	await shot(label+"-on")
	var live := root.get_texture().get_image()
	var zero := PackedVector3Array()
	zero.resize(112)
	mat.set_shader_parameter("chest_motion",zero)
	await shot(label+"-off")
	var still := root.get_texture().get_image()
	mat.set_shader_parameter("chest_motion",delta)
	var changed := 0
	for y in range(430,750,2):
		for x in range(240,690,2):
			if live.get_pixel(x,y) != still.get_pixel(x,y): changed += 1
	print(label," pixels=",changed)
	check(changed>20,"rendered cloth motion "+label)

func check_clearance(plates, cut):
	var minimum := INF
	var checked := 0
	for clip in 3:
		lab.actor.set_clip(clip)
		for tick in 60:
			check(lab.actor.step_sim(1.0/60,Vector3.ZERO,tick == 0),"armored pose")
			if tick%5: continue
			var xf = cut._skin_poses(plates.source.skin)
			var inv: Transform3D = xf[plates.spine].affine_inverse()
			for j in xf.size(): xf[j] = inv*xf[j]
			var projected = plates.pose(xf)
			# Millimetres keep the small bevel triangles above the ray test tolerance.
			var surface := PackedVector3Array()
			for part in plates.panels:
				for id in part: surface.append(projected[id]*1000.0)
			var shell := TriangleMesh.new()
			shell.create_from_faces(surface)
			var joints: PackedInt32Array = plates.arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = plates.arrays[Mesh.ARRAY_WEIGHTS]
			for side in plates.INNER_RANGES:
				for span in side:
					for id in range(span[0],span[1]+1):
						var p: Vector3 = plates.fitted[id]
						if p.z < 0.05 or p.y < 1.31 or p.y > 1.47: continue
						var pos := Vector3.ZERO
						for j in range(id*4,id*4+4):
							if weights[j] > 0: pos += (xf[joints[j]]*p)*weights[j]
						var hit := shell.intersect_ray(Vector3(pos.x,pos.y,0.35)*1000.0,Vector3.FORWARD)
						if hit.is_empty(): continue
						checked += 1
						minimum = minf(minimum,hit.position.z*0.001-pos.z)
	print("armor samples=",checked," min_gap_mm=",minimum*1000)
	check(checked>8000 and minimum>0,"armor clearance")
