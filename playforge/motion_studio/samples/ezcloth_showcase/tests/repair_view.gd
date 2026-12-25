extends SceneTree
## Fixed-pose visual regression. 60 Hz physics sampled at 24 frames per second.
const Lab = preload("res://demo/cutting_lab.tscn")
var lab
var sequence := 0
var errors := 0
var output: String
var clock := Label.new()
var movie := false
var before: Image
var opened := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok:bool,message:String) -> void:
	if not ok:
		push_error(message)
		errors+=1

func _run() -> void:
	output=ProjectSettings.globalize_path("res://../../test-results/tearing/repair")
	DirAccess.make_dir_recursive_absolute(output.path_join("frames"))
	movie="movie" in OS.get_cmdline_user_args()
	lab=Lab.instantiate()
	root.add_child(lab)
	lab.load_actor("eve")
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	lab.hud.add_child(clock)
	clock.position=Vector2(46,632)
	clock.add_theme_color_override("font_color",Color("f1bd7a"))
	clock.add_theme_font_size_override("font_size",18)
	for i in 8: await RenderingServer.frame_post_draw
	for name in ["eve_waist","eve_tie","tachy_shoulder","tachy_waist"]:
		if name.begins_with("tachy") and lab.role!="tachy":lab.load_actor("tachy")
		lab.elapsed=0.0
		lab.reset()
		lab.choose_tool(2 if name=="eve_tie" else 0)
		var a := Vector3(-0.093,1.157,0.105)
		var b := Vector3(0.093,1.113,0.105)
		if name.ends_with("waist"):
			lab.waist_view()
		elif name=="eve_tie":
			var c: Vector3 = lab.tie.center_world(0.52)
			a=c-Vector3(0.079,0.01,0)
			b=c+Vector3(0.079,0.01,0)
		else:
			lab.height=1.395
			lab.span=0.61
			lab.update_camera()
			a=Vector3(-0.17,1.383,0.12)
			b=Vector3(-0.035,1.404,0.12)
		var start:Vector2=lab.camera.unproject_position(a)
		var end:Vector2=lab.camera.unproject_position(b)
		clock.text=""
		for i in 3:await RenderingServer.frame_post_draw
		await record(name+"_before",9)
		lab.start=start
		lab.dragging=true
		for i in range(1,13):
			lab.tip=start.lerp(end,float(i)/12)
			if lab.tool_id==0: lab.suit.preview(lab.camera,start,lab.tip)
			lab.hud.queue_redraw()
			if movie:await record("")
		lab.dragging=false
		check(lab.finish_stroke(),name+" miss")
		lab.hud.queue_redraw()
		var step := 0
		for i in range(97):
			var target:=roundi(i*60.0/24.0)
			while step<target:
				# Compare the same pose and lighting throughout. Advancing idle,
				# hair or a wind-blown tie changes pixels in the waist crop.
				lab.suit.advance(1.0/60)
				if name=="eve_tie": lab.tie.advance(1.0/60)
				lab.hud.queue_redraw()
				step+=1
			var count:int=lab.tie.count+lab.suit.count
			check(count==(1 if step<210 else 0),name+" wrong active count at "+str(step))
			clock.text="%0.2f s     %s"%[step/60.0,"OPEN" if step<120 else ("MENDING" if step<210 else "RESTORED")]
			var tag:String={0:"open",6:"fall",48:"hold",66:"half",84:"restored"}.get(i,"")
			if tag!="":
				print(name," ",tag," step ",step," active ",count," closure ",lab.suit._closure[0])
			if tag!="" or movie: await record(name+"_"+tag if tag!="" else "")
	print("CUTTING LAB frames=",sequence," errors=",errors)
	quit(0 if errors==0 else 1)

func record(tag:String,hold:=1)->void:
	await RenderingServer.frame_post_draw
	var img:=root.get_texture().get_image()
	if tag!="": check(img.save_png(output.path_join(tag+".png"))==OK,"save PNG")
	if tag.ends_with("_before"): before=img
	elif "_waist_" in tag:
		# Count only the front waist, away from moving hair and interface text.
		var changed:=0
		for y in range(320,580,3):
			for x in range(635,1090,3):
				var a:=before.get_pixel(x,y)
				var b:=img.get_pixel(x,y)
				if absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b)>0.18: changed+=1
		print(tag," changed samples=",changed)
		if tag.ends_with("_open"):
			opened=changed
			check(changed>600,"no waist opening")
		elif tag.ends_with("_hold"): check(changed>=opened*0.95,"early closing")
		elif tag.ends_with("_half"): check(changed>opened*0.08 and changed<opened*0.8,"repair not gradual")
		elif tag.ends_with("_restored"): check(changed<opened*0.04,"visible tear after repair")
	if movie:
		for j in hold:
			check(img.save_jpg(output.path_join("frames/%04d.jpg"%sequence),0.97)==OK,"save JPG")
			sequence+=1
