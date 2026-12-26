extends SceneTree
const Lab = preload("res://demo/cutting_lab.tscn")
const Patch = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
var lab
var errors := 0
var output := ""
var render := false
var movie := false
var sequence := 0
var peak := 0.0

func _initialize() -> void:
	call_deferred("run")

func check(ok:bool, message:String) -> void:
	if not ok:
		push_error(message)
		errors+=1

func record(tag:String="") -> void:
	if not render or (not movie and tag.is_empty()): return
	await RenderingServer.frame_post_draw
	var image:=root.get_texture().get_image()
	if not tag.is_empty(): check(image.save_png(output.path_join(tag+".png"))==OK,"save "+tag)
	if movie:
		check(image.save_jpg(output.path_join("frames/%04d.jpg"%sequence),0.97)==OK,"save movie")
		sequence+=1

func advance() -> void:
	lab._physics_process(1.0/60)
	peak=maxf(peak,lab.dynamics.offsets[0].length())

func native_patch() -> void:
	var patch:=Patch.new()
	var rest:PackedVector3Array=lab.dynamics.rest.duplicate()
	var original:=rest.duplicate()
	check(patch.configure(rest,Patch.grid_indices(lab.dynamics.columns,lab.dynamics.rows),lab.dynamics.surface_weights,
		{"targetFramerate":120,"subSteps":1,"maxTravelCm":3.9,"damping":0.08,"stiffness":0.01}),"native configure")
	patch.acceleration=Vector3(3,1,0)
	for i in 120: check(patch.step(rest,Transform3D.IDENTITY,[],1.0/120,i==0),"native step")
	var id:int=lab.dynamics.samples[0]
	var d:=patch.points[id].distance_to(rest[id])
	check(rest==original and patch.points[0]==rest[0] and d>0.0001 and d<=0.0391,"native solver drift or alias")
	print("EzCloth patch displacement mm=",d*1000)

func tug_hair() -> void:
	lab.choose_tool(1)
	lab.choose_tool(3)
	for i in 15: advance()
	var hair=lab.actor.hair
	var before:int=hair.link_count()
	var is_eve:bool=lab.role=="eve"
	var saved_yaw:float=lab.yaw
	if is_eve:
		# The selected outer strands sit behind the head. Aim from the back so
		# the normal visibility filter allows the ponytail pick.
		lab.yaw=deg_to_rad(155.0)
		lab.update_camera()
	var point:Vector2=lab.camera.unproject_position(lab.hair_cut.center(lab.actor.hair._tail_strand_ids[0],4) if is_eve else lab.hair_cut.center(1,2))
	lab.begin_press(point)
	check(lab.hair_pull.held,lab.role+" grab hair")
	if not lab.hair_pull.held:
		lab.release_press()
		if is_eve:
			lab.yaw=saved_yaw
			lab.update_camera()
		return
	var strand:Dictionary=hair.strands[lab.hair_pull._strand_id]
	var start:PackedVector3Array=hair.p_pos.duplicate()
	var max_travel:=0.0
	for i in 40:
		lab.move_press(point+Vector2(210,-104)*minf(i/27.0,1.0))
		for j in (2 if i%2==0 else 3): advance()
		for id in strand.left_ids:
			var distance:=start[id].distance_to(hair.p_pos[id])
			if hair.p_inv_mass[id]<=0: check(distance<0.001,"pin drift")
			max_travel=maxf(max_travel,distance)
		await record(lab.role+"-tug" if i==35 else (lab.role+"-before-tug" if i==0 else ""))
	print("HAIR ",lab.role," grab=",point," zone=",strand.zone," mm=",max_travel*1000," links=",hair.link_count())
	check(max_travel>0.012 and max_travel<0.25,"hair travel")
	lab.release_press()
	for i in 25:
		for j in (2 if i%2==0 else 3): advance()
		await record(lab.role+"-released" if i==24 else "")
	check(before==hair.link_count() and lab.hair_cut.cuts==0 and lab.suit.count==0 and lab.hair_pull._strand_id<0,"hair release")
	if is_eve:
		lab.yaw=saved_yaw
		lab.update_camera()
	lab.gizmo("home")

func frame_fabric(close:bool) -> void:
	for i in range(1,19):
		var t:=smoothstep(0.0,18.0,i)
		if not close: t=1.0-t
		lab.span=lerpf(0.96,0.24,t)
		lab.height=lerpf(1.355,1.135,t)
		lab.update_camera()
		await record()

func run() -> void:
	output=ProjectSettings.globalize_path("res://../../test-results/tearing/studio")
	DirAccess.make_dir_recursive_absolute(output.path_join("frames"))
	render=DisplayServer.get_name()!="headless"
	movie="movie" in OS.get_cmdline_user_args()
	if not render: root.size=Vector2i(1440,900)
	lab=Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	check(lab.role=="tachy" and lab.idle.clip_name=="tachy/P_Eve_Tachy_Idle","initial clip")
	check(lab.set_chest_mode("C"), "surface mode")
	native_patch()
	check(lab.set_chest_mode("B"), "bone mode")
	if render:
		for i in 8: await RenderingServer.frame_post_draw
	await process_frame
	for i in 36:
		for j in (2 if i%2==0 else 3): advance()
		await record("tachy" if i==24 else "")
	var a:Vector2=lab.camera.unproject_position(Vector3(-0.12,1.19,0.12))
	var b:Vector2=lab.camera.unproject_position(Vector3(0.12,1.10,0.12))
	lab.begin_press(a)
	for i in range(1,17):
		lab.move_press(a.lerp(b,i/16.0))
		await record()
	lab.dragging=false
	check(lab.finish_stroke(),"cut missed")
	lab.release_press()
	lab.hud.queue_redraw()
	var step:=0
	for i in 98:
		while step<roundi(i*60.0/24):
			advance()
			step+=1
		check(lab.suit.count==(1 if step<210 else 0),"repair at tick "+str(step))
		if i==48: check(lab.suit._closure[0]==0,"early close")
		if i==66: check(absf(lab.suit._closure[0]-.5)<0.0001,"half close")
		await record({0:"cut",48:"hold",66:"closing",84:"restored"}.get(i,""))
	lab.choose_tool(3)
	await frame_fabric(true)
	var grab:Vector2=lab.camera.unproject_position(Vector3(0.018,1.115,0.13))
	for hard in [false,true]:
		lab.begin_press(grab)
		check(lab.pull.held,"missing grab")
		for i in 36:
			lab.move_press(grab+(Vector2(171,-37.5) if hard else Vector2(56,-18))*(0.96/lab.span)*minf(i/31.0,1.0))
			for j in (2 if i%2==0 else 3): advance()
			if hard and i==26:
				check(lab.pull.held and lab.pull.offsets[0].length()>0.060 and lab.suit.count==0,"long stretch before puncture")
				print("STRETCH mm=",lab.pull.offsets[0].length()*1000)
			await record("stretched" if hard and i==26 else ("pull" if i==34 and not hard else ""))
		print("PULL hard=",hard," held=",lab.pull.held," center_mm=",1000*lab.pull.offsets[0].length()," rim_mm=",1000*lab.pull.offsets[8].length())
		check(lab.pull.offsets[8].is_zero_approx(),"fixed rim")
		if hard:
			check(not lab.pull.held and lab.suit.count==1 and lab.suit._paths[0].w<0,"round puncture")
		else:
			check(lab.pull.held and lab.pull.offsets[0].length()>0.006 and lab.suit.count==0,"weak pull")
		lab.release_press()
		check(lab.suit.count==int(hard),"one puncture only")
		for i in (92 if hard else 16):
			for j in (2 if i%2==0 else 3): advance()
			await record("pull-round" if hard and i==12 else "")
		check(not lab.pull.active and lab.suit.count==0,"release or mend")
	lab.choose_tool(5)
	lab.begin_press(grab)
	for i in 48:
		var amount:=smoothstep(12,39,i)
		lab.move_press(grab+Vector2(-245,64)*amount)
		for j in (2 if i%2==0 else 3): advance()
		if i==12: check(absf(lab.pressure.depth-0.0384)<0.001,"press depth")
		await record({12:"press",42:"press-drag"}.get(i,""))
	lab.release_press()
	var rebound:=0.0
	for i in 26:
		for j in (2 if i%2==0 else 3): advance()
		rebound=minf(rebound,lab.pressure.depth)
		await record("press-return" if i==23 else "")
	check(rebound<0.0 and lab.pressure.depth==0 and lab.suit.count==0,"press release")
	print("PRESS rebound_mm=",1000*rebound)
	await frame_fabric(false)
	lab.choose_tool(4)
	grab=lab.camera.unproject_position(Vector3(0.005,1.135,0.13))
	lab.begin_press(grab)
	check(lab.water.held,"spray missed")
	for i in 172:
		if i==5:
			check(lab.water.wet==0 and lab.water.mesh.visible_instance_count>0,"jet flight")
			lab.move_press(grab+Vector2(-300,120))
		if i==34: lab.release_press()
		for j in (2 if i%2==0 else 3): advance()
		if i==22:
			var mm:MultiMesh=lab.water.mesh
			check(mm.visible_instance_count>=24 and lab.water.node.is_visible_in_tree(),"jet continuity")
			print("JET instances=",mm.visible_instance_count," wet=",lab.water.wet)
		if i==60: check(lab.water.wet==1.0 and lab.water._spot_active.count(1)==1,"pinned saturation")
		if i==122: check(lab.water.wet>0.2 and lab.water.wet<0.8,"drying")
		await record({22:"spray",58:"wet",122:"drying",168:"dry"}.get(i,""))
	check(lab.water.wet==0 and lab.water.mesh.visible_instance_count==0,"water cleanup")
	await tug_hair()
	lab.gizmo("full")
	lab.gizmo("strength",2.1)
	lab.gizmo("azimuth",88)
	lab.gizmo("spin",45)
	for i in 96:
		for j in (2 if i%2==0 else 3): advance()
		await record("turn" if i==31 else "")
	check(absf(lab.turntable.rotation_degrees.y)>175,"turntable rotation")
	check(lab.actor.hair.last_wind_vec.length()>1 and lab.actor.hair.last_wind_vec.z>0,"world wind")
	check(peak>0.00001 and peak<0.04,"idle response")
	print("DYNAMICS peak_mm=",peak*1000.0," angle=",lab.turntable.rotation_degrees.y," wind=",lab.actor.hair.last_wind_vec)
	lab.gizmo("home")
	lab.gizmo("fly",1)
	var from:Vector3=lab.camera.position
	lab.fly_keys.W=true
	for i in 8: advance()
	check(lab.camera.position.distance_to(from)>0.1,"fly translation")
	lab.gizmo("home")
	check(not lab.fly and lab.spin==0 and lab.gizmo_value("turn")==0,"home")
	lab.load_actor("eve")
	await tug_hair()
	lab.choose_tool(2)
	lab.choose_tool(3)
	var grip:Vector2=lab.camera.unproject_position(lab.tie.center_world(.75))
	lab.begin_press(grip)
	check(lab.tie.grab_row>=0,"tie grip")
	var prior:Vector3=lab.tie.center_world(.75)
	for i in 38:
		lab.move_press(grip+Vector2(-259,-138)*minf(i/25.0,1.0))
		for j in (2 if i%2==0 else 3): advance()
		await record("tie-tug" if i==31 else "")
	check(prior.distance_to(lab.tie.center_world(.75))>0.04 and lab.tie.count==0,"tie tug")
	lab.release_press()
	for i in 26:
		for j in (2 if i%2==0 else 3): advance()
		await record()
	lab.choose_tool(2)
	lab.gizmo("azimuth",-40)
	lab.gizmo("strength",1.8)
	for i in 12: advance()
	check(lab.tie.wind==lab.actor.hair.last_wind_vec,"tie wind")
	var p:Vector2=lab.camera.unproject_position(lab.tie.center_world(.54))
	check(lab.tie.stroke(lab.camera,p-Vector2(100,0),p+Vector2(100,0)),"tie")
	for i in 91:
		for j in (2 if i%2==0 else 3): advance()
		if i==83: lab.hud.queue_redraw()
		await record("tie" if i==5 else "")
	check(lab.tie.count==0,"tie repair")
	print("CUTTING LAB frames=",sequence," errors=",errors)
	quit(1 if errors else 0)
