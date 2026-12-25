extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
const CENTER := Vector3(0.0, 1.14, 0.08)

var lab
var output := ""
var errors := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, why: String) -> void:
	if not ok:
		errors += 1
		push_error(why)

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../test-results/tearing/waist")
	if DisplayServer.get_name() == "headless":
		push_error("waist_view requires a GPU rendering display")
		quit(1)
		return
	root.size = Vector2i(1440, 900)
	check(DirAccess.make_dir_recursive_absolute(output) == OK, "could not create waist output directory")
	lab = Scene.instantiate()
	root.add_child(lab)
	await process_frame
	check(is_instance_valid(lab.actor) and is_instance_valid(lab.suit), "cutting lab actor or suit unavailable")
	if not is_instance_valid(lab.actor) or not is_instance_valid(lab.suit):
		quit(1)
		return
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	lab.hud.visible = false
	lab.choose_tool(0)
	for role in ["eve", "tachy"]:
		if role != lab.role:
			lab.load_actor(role)
			await process_frame
		check(is_instance_valid(lab.actor) and is_instance_valid(lab.suit), role + " actor or suit unavailable")
		if not is_instance_valid(lab.actor) or not is_instance_valid(lab.suit):
			continue
		lab.hud.visible = false
		lab.gizmo("light",0.0)
		lab.elapsed = 0.0
		lab.pose()
		lab.camera.position = Vector3(0.0, 1.14, 3.08)
		lab.camera.rotation = Vector3.ZERO
		lab.camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		lab.camera.size = 0.96
		lab.camera.h_offset = 0.0
		await settle_gpu()
		await check_pull(role)
		var a: Vector2 = lab.camera.unproject_position(Vector3(-0.094, 1.16, 0.10))
		var b: Vector2 = lab.camera.unproject_position(Vector3(0.094, 1.12, 0.10))
		check(lab.suit.stroke(lab.camera, a, b), role + " waist stroke missed")
		check(lab.suit.count == 1, role + " waist stroke was not recorded")
		for shot in ["detail", "angle", "context", "wide", "raking"]:
			if shot=="wide":
				for row in range(-4,4):
					var y:=1.126+row*0.014
					var start:Vector2=lab.camera.unproject_position(Vector3(-0.122,y,0.1))
					var end:Vector2=lab.camera.unproject_position(Vector3(0.122,y+0.009,0.1))
					check(lab.suit.stroke(lab.camera,start,end),role+" broad cut")
			if shot=="raking": lab.gizmo("light",52.0)
			configure_camera(shot)
			await settle_gpu()
			var image: Image = root.get_texture().get_image()
			var path := output.path_join(role + "_" + shot + ".png")
			check(image != null and not image.is_empty(), role + " " + shot + " capture is empty")
			if image != null and not image.is_empty():
				check(image.save_png(path) == OK, "failed to write " + path)
			print("waist capture ", role, "_", shot, " ", path)
	print("WAIST VIEW errors=", errors)
	quit(0 if errors == 0 else 1)

func check_pull(role:String) -> void:
	lab.choose_tool(3)
	configure_camera("detail")
	var point:Vector2=lab.camera.unproject_position(Vector3(-0.008,1.143,0.1) if role=="eve" else Vector3(0.018,1.115,0.1))
	var ppm:float=root.size.y/lab.camera.size
	for shot in ["rest","pinch","stretched","returned","round"]:
		match shot:
			"pinch","stretched","round":
				if shot!="stretched": lab.begin_press(point)
				check(lab.pull.held,role+" grab suit")
				var distance:float={"pinch":0.05,"stretched":0.1545,"round":0.1725}[shot]
				lab.move_press(point+Vector2.RIGHT*distance*ppm)
				for i in 30: lab.pull.advance(1.0/60.0)
			"returned":
				lab.release_press()
				for i in 30: lab.pull.advance(1.0/60.0)
				check(not lab.pull.active,role+" weak pull recoil")
		check(lab.suit.count==int(shot=="round"),role+" damage "+shot)
		await settle_gpu()
		var img:=root.get_texture().get_image()
		check(img.save_png(output.path_join(role+"_"+shot+".png"))==OK,"save "+shot)
	lab.release_press()
	lab.suit.reset()
	lab.choose_tool(0)
	lab.camera.h_offset=0.0

func configure_camera(shot: String) -> void:
	var yaw := 0.0
	var size := 0.155
	if shot == "angle":
		yaw = deg_to_rad(-30.0)
	elif shot=="raking":
		yaw=deg_to_rad(26.0)
		size=0.205
	elif shot=="wide":
		size=0.205
	elif shot == "context":
		size = 0.34
	lab.camera.position = CENTER + Vector3(sin(yaw) * 3.0, 0.0, cos(yaw) * 3.0)
	lab.camera.rotation = Vector3(0.0, yaw, 0.0)
	lab.camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	lab.camera.size = size
	lab.camera.h_offset = 0.0

func settle_gpu() -> void:
	for i in 3:
		await RenderingServer.frame_post_draw
