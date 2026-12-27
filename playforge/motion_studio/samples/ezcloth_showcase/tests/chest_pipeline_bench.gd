extends "res://tests/reference_render_bench.gd"
## Run rendered, VSync off, -- <output.json> [panel|actor]. Times in microseconds.
const PanelScene = preload("res://demo/chest38_lab.tscn")
const ORDER := [0,1,2,2,1,0,1,0,2]
var stats := {}
var vp_rid: RID

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=2 or args[1] not in ["panel","actor"]:
		push_error("Expected -- output.json panel|actor")
		quit(1)
		return
	var panel := args[1]=="panel"
	var lab = PanelScene.instantiate() if panel else Scene.instantiate()
	if panel: lab.embedded = true
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process(false)
	if panel:
		lab.camera.look_at_from_position(Vector3.BACK*0.6,Vector3.ZERO)
	else:
		lab.hud.hide()
		lab.load_actor("eve")
		lab.idle.set_clip(Idle.ARM_FOLD)
	vp_rid = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid,true)
	var names := ["tip","quad","surface"] if panel else ["D_fast","D_smooth"]
	for id in ORDER:
		if id>=names.size(): continue
		var key: String = names[id]
		if not stats.has(key): stats[key] = {}
		var row: Dictionary = stats[key]
		if panel:
			lab.configure({"mode":4,"mapping":id,"debug":0})
			lab._restart()
			if not lab.ready_to_run:
				quit(1)
				return
		else:
			lab.elapsed = 0.0
			lab.suit.smooth_surface = id==1
			if not lab._replace_chest("D",7,0) or (not lab.suit._surface_frames.is_empty())!=(id==1):
				push_error("Incorrect route "+key)
				quit(1)
				return
		for f in WARM+FRAMES:
			var start := Time.get_ticks_usec()
			var solve := 0
			var coords := 0
			var mapping := 0
			if panel:
				for step in 2:
					lab.time += lab.DT
					lab.frame = lab.rig.motion(lab.time)
					var t := Time.get_ticks_usec()
					var raw: PackedVector3Array = lab.solver.step(lab.frame,lab.DT,false)
					var u := Time.get_ticks_usec()
					lab.points = lab.frame.affine_inverse()*raw
					var v := Time.get_ticks_usec()
					lab.mapped = lab.rig.apply_output(lab.points)
					lab.rig.transform = lab.frame
					mapping += Time.get_ticks_usec()-v
					coords += v-u
					solve += u-t
			else:
				lab._physics_process(1.0/60)
			var end := Time.get_ticks_usec()
			await RenderingServer.frame_post_draw
			var wall := Time.get_ticks_usec()-start
			if f<WARM: continue
			record(row,"frame",wall)
			record(row,"tick",end-start)
			if panel:
				record(row,"solve",solve)
				record(row,"coords",coords)
				record(row,"map",mapping)
			else:
				var live = lab.chest_profile.live
				record(row,"chest",live.times[(live.cursor-1+live.times.size())%live.times.size()] if f>=120 else live.times[-1])
			record(row,"vp_cpu",RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)*1000)
			record(row,"vp_gpu",RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)*1000)
			record(row,"draws",RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		print("BLOCK ",key," draws=",row.draws[-1])
		if row.draws[-1]<=0:
			quit(1)
			return
		if not panel:
			# Isolated transfer replay, outside frame samples.
			if lab.dynamics.render_deltas.is_empty() or lab.elapsed<3.0:
				push_error("No live motion")
				quit(1)
				return
			var target = lab.suit
			for i in 120:
				var t := Time.get_ticks_usec()
				lab.dynamics.update_render_surface(target)
				record(row,"transfer",Time.get_ticks_usec()-t)
			if id==1: replay_surface(lab,row,key)
	var result := {"gpu":RenderingServer.get_video_adapter_name(),"cpu":OS.get_processor_name(),
		"size":str(root.size),"renderer":RenderingServer.get_current_rendering_method(),"us":{}}
	for key in stats:
		result.us[key] = {}
		for field in stats[key]:
			var a: Array = stats[key][field]
			a.sort()
			result.us[key][field] = [a[a.size()/2],a[int(a.size()*0.95)],a.size()]
	var file := FileAccess.open(args[0],FileAccess.WRITE)
	file.store_string(JSON.stringify(result,"  "))
	file.close()
	print(JSON.stringify(result))
	lab.free()
	quit()
