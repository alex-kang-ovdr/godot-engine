extends SceneTree
## Check cancellation and completion over multiple rendered frames.
const Scene = preload("res://demo/cutting_lab.tscn")
var errors := 0
func _initialize(): run.call_deferred()
func run():
	root.size=Vector2i(1440,900)
	var lab=Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["tachy","eve"]:
		if lab.role!=role: lab.load_actor(role)
		lab.choose_tool(1)
		lab.yaw=lab.turntable.rotation.y+(2.53 if role=="eve" else 0.24)
		lab.pitch=0.0
		lab.height=1.08 if role=="eve" else 1.49
		lab.span=1.48 if role=="eve" else 0.64
		lab.update_camera()
		for i in 40:lab._physics_process(1.0/60)
		for trial in 2:
			var cut=lab.hair_cut
			var id=lab.actor.hair._tail_strand_ids[0] if role=="eve" else 2
			var row=4 if role=="eve" else 1
			var p=lab.camera.unproject_position(cut.center(id,row).lerp(cut.center(id,row+1),0.35 if role=="eve" else 0.05))
			var w=900/lab.span
			var first=Vector2(518,p.y+0.012*w)
			var last=Vector2(1210,p.y-0.012*w)
			var at=Time.get_ticks_usec()
			cut.enqueue_stroke(lab.camera,first,last)
			var peak=Time.get_ticks_usec()-at
			var steps=1
			if not cut._running: errors+=1
			if trial==0:
				cut.reset()
			while cut._running and steps<300:
				at=Time.get_ticks_usec()
				await process_frame
				peak=maxi(peak,Time.get_ticks_usec()-at)
				steps+=1
			print("SLICE ",role," trial=",trial," frames=",steps," peak_interval_us=",peak," faces=",cut.detached_triangles)
			if cut._running or cut.cuts!=trial or (trial==1 and cut.detached_triangles<=0): errors+=1
			if trial==1:
				if cut._limits.is_empty() or cut._limits.size()>cut.Profile.STROKE_LIMITS.hair: errors+=1
				if cut.detached_triangles>cut.Profile.FACE_TARGET and cut._limits.size()!=1: errors+=1
				var starts := []
				cut.repair_revealed.connect(func(): starts.append(true))
				var prepared := 0
				var revealed := 0
				for i in 460:
					cut.advance(1.0/60)
					if i not in [150,210,315,420]: continue
					for surface in cut._surfaces:
						if not surface.has("fold"): continue
						if i == 150:
							prepared += 1
							if surface.fold.node.visible: errors += 1
						elif surface.fold.node.visible:
							revealed += 1
							var mat = surface.fold.mat
							var src = surface.original.surface_get_material(surface.slot)
							while mat:
								var clock = mat.get_shader_parameter("growth_clock")
								if mat == src or clock == null or absf(clock - (i + 1 - 180) / 270.0) > 0.001:
									print("Growth pass mismatch ", role, " ", clock)
									errors += 1
								mat = mat.next_pass
								src = src.next_pass
				if prepared == 0 or revealed != 3 * prepared or starts.size() != 1: errors += 1
				print("REPAIR ",role," hidden=",prepared," revealed=",revealed)
				if cut.cuts!=0 or not cut.removed.is_empty(): errors+=1
			cut.reset()
	print("SLICED_CUT errors=",errors)
	quit(1 if errors else 0)
