extends SceneTree
func _initialize():
	call_deferred("run")
func run():
	var lab=preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	for i in 30: lab._physics_process(1.0/60)
	var rig:Skeleton3D=lab.actor.rig
	var peak:=0.0
	for side in ["L","R"]:
		var idx:=rig.find_bone("Ab-"+side+"-Deltoid")
		if idx<0:
			quit(1)
			return
		var rest:=rig.get_bone_rest(idx).basis.get_rotation_quaternion()
		for frame in 121:
			lab.idle.sample(frame/30.0)
			peak=maxf(peak,rad_to_deg(rest.angle_to(rig.get_bone_pose_rotation(idx))))
	print("EVE deltoid peak deviation (degrees) ",peak)
	if peak>5:
		quit(1)
		return
	if DisplayServer.get_name()=="headless":
		quit()
		return
	lab.idle.sample(0.5)
	lab.hud.hide()
	lab.span=0.42
	lab.height=1.43
	for a in [0,-30,165]:
		lab.yaw=deg_to_rad(a)
		lab.update_camera()
		lab.camera.h_offset=0
		for i in 4: await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(ProjectSettings.globalize_path("res://../../test-results/tearing/studio/shoulder"+str(a)+".png"))
	quit()
