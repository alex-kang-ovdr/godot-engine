extends SceneTree
## Run with --rendering-method forward_plus --disable-vsync --resolution 1280x720.
## One actual D upload per frame. Separate replay below measures the inner calls
## without adding submissions to the measured viewport frames.
const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
const FRAMES := 120
const WARM := 72
const REPLAY := 200

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	var vp := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp,true)
	print("DEVICE ",RenderingServer.get_video_adapter_name()," size=",root.size," CPU ",OS.get_processor_name())
	for role in ["eve","tachy"]:
		lab.load_actor(role)
		lab.suit.smooth_surface = true
		lab.idle.set_clip(Idle.ARM_FOLD)
		var samples := {"rest":{},"skinned":{}}
		for mode in ["rest","skinned","skinned","rest","skinned","rest","rest","skinned"]:
			lab.dynamics.restore()
			lab.elapsed=0.0
			var opts := {"reference_mode":mode,"ref_enabled":true,"min_normal":true,"min_cm":0.3}
			if not lab._replace_chest("D",7,0,opts) or lab.suit._surface_frames.is_empty():
				push_error("Missing D surface")
				quit(1)
				return
			var d = lab.dynamics
			var row: Dictionary = samples[mode]
			for frame in WARM+FRAMES:
				var solve := 0
				for step in 2:
					d.restore()
					lab.idle.sample((2*frame+step+1)/120.0)
					if not d.step(frame==0 and step==0):
						quit(1)
						return
					solve+=d.last_step_us
				var t := Time.get_ticks_usec()
				d.update_render_surface(lab.suit)
				var upload := Time.get_ticks_usec()-t
				await RenderingServer.frame_post_draw
				if frame<WARM: continue
				record(row,"solve",solve)
				record(row,"surface",upload)
				record(row,"combined",solve+upload)
				record(row,"viewport_cpu",RenderingServer.viewport_get_measured_render_time_cpu(vp)*1000)
				record(row,"viewport_gpu",RenderingServer.viewport_get_measured_render_time_gpu(vp)*1000)
				record(row,"draws",RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
			print("BLOCK ",role," ",mode," GPU_us=",row.viewport_gpu[-1]," calls=",row.draws[-1])
			if row.draws[-1]<=0 or row.viewport_gpu[-1]<=0:
				push_error("No viewport GPU timing")
				quit(1)
				return
			replay(lab,row,mode)
		for mode in samples:
			for key in samples[mode]:
				var a: Array = samples[mode][key]
				a.sort()
				print("RESULT ",role," ",mode," ",key," n=",a.size()," median=",a[a.size()/2]," p95=",a[int(a.size()*0.95)])
	lab.free()
	quit()

func record(row: Dictionary,key: String,v) -> void:
	if not row.has(key): row[key]=[]
	row[key].append(v)

func replay(lab,row: Dictionary,mode: String) -> void:
	var d = lab.dynamics
	var solver = d.patches[0].solver
	var use_skin := mode=="skinned"
	var palette: Array = d._palette
	# Amortize GDScript clock resolution over 100 calls. No readback getters.
	for batch in 20:
		var start := Time.get_ticks_usec()
		for i in 100:
			if not solver.update_reference_pose(palette,use_skin):
				push_error("Reference update failed")
				return
		record(row,"ref_2_calls",(Time.get_ticks_usec()-start)/50.0)
	# Separately time building the palette and calling the native skin update.
	var solved: Array = [d._surface_drivers[0],d._surface_drivers[1]]
	var world: Transform3D = d.rig.global_transform
	for batch in 20:
		var start := Time.get_ticks_usec()
		for i in 100:
			palette[0]=world*d.rig.get_bone_global_pose(d.spine)*d._spine_inverse
			if use_skin:
				for side in 2: palette[side+1]=solved[side]*d._tip_inverse[side]
			if not solver.update_reference_pose(palette,use_skin):
				push_error("Palette replay failed")
				return
		record(row,"ref_with_palette_2_calls",(Time.get_ticks_usec()-start)/50.0)
	replay_surface(lab,row,mode)

func replay_surface(lab,row: Dictionary,mode: String) -> void:
	var d = lab.dynamics
	var suit = lab.suit
	var size := 0
	var joints := 0
	for section in suit._surface_frames:
		size+=section.image.get_data_size()
		joints+=section.bones.size()
	print("PAYLOAD ",lab.role," ",mode," sections=",suit._surface_frames.size()," joints=",joints," mapped=",suit.mapped_vertices," texture_B=",size," uniforms=",1+int(suit.lace!=null)," vectors=",d.render_deltas.size())
	for rep in REPLAY:
		var t := Time.get_ticks_usec()
		Deform.surface_motion(suit._material,d.render_deltas)
		if suit.lace: Deform.surface_motion(suit.lace,d.render_deltas)
		var t1 := Time.get_ticks_usec()
		var local: PackedVector3Array = Transform3D(suit._body.global_basis.transposed(),Vector3.ZERO)*d.render_deltas
		var t2 := Time.get_ticks_usec()
		var bones_us := 0
		var rotations_us := 0
		var image_us := 0
		var texture_us := 0
		for section in suit._surface_frames:
			var p: Array = section.palette
			var bones: PackedInt32Array = section.bones
			var rests: Array = section.rests
			var t3 := Time.get_ticks_usec()
			for i in bones.size(): p[i]=suit._rig.get_bone_global_pose(bones[i])*rests[i]
			var t4 := Time.get_ticks_usec()
			var bytes: PackedByteArray = section.frame.rotations(p,local)
			var t5 := Time.get_ticks_usec()
			section.image.set_data(256,bytes.size()/4096,false,Image.FORMAT_RGBAF,bytes)
			var t6 := Time.get_ticks_usec()
			section.texture.update(section.image)
			var t7 := Time.get_ticks_usec()
			bones_us+=t4-t3
			rotations_us+=t5-t4
			image_us+=t6-t5
			texture_us+=t7-t6
		record(row,"uniform",t1-t)
		record(row,"local_copy",t2-t1)
		record(row,"palette",bones_us)
		record(row,"skin_normals_pack",rotations_us)
		record(row,"image_set",image_us)
		record(row,"texture_submit",texture_us)
