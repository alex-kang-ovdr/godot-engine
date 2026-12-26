extends SceneTree
## Send viewport-local events through the entire input pipeline, including GUI hit tests.
const Lab = preload("res://demo/cutting_lab.tscn")
var errors := 0

func _initialize() -> void:
	call_deferred("run")

func click(pos:Vector2, down:bool) -> void:
	var e := InputEventMouseButton.new()
	e.position = pos
	e.global_position = pos
	e.button_index = MOUSE_BUTTON_LEFT
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	e.pressed = down
	root.push_input(e,true)

func key(code:Key) -> void:
	for pressed in [true,false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.pressed = pressed
		root.push_input(e,true)

func drag(a:Vector2,b:Vector2) -> void:
	click(a,true)
	var move := InputEventMouseMotion.new()
	move.position = b
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	move.relative = b-a
	root.push_input(move,true)
	click(b,false)

func run() -> void:
	if DisplayServer.get_name()=="headless": root.size = Vector2i(1440,900)
	var scene = Lab.instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	if scene.role!="tachy" or scene.hud.gizmo_hitboxes.size()!=6:
		push_error("Missing Tachy or dial controls")
		quit(1)
		return
	for i in 6:
		var center:Vector2=scene.hud.gizmo_hitboxes[i].get_center()*scene.hud.scale_ui
		var command:String=scene.hud.GIZMO_NAMES[i]
		var before:float=scene.gizmo_value(command)
		drag(center,center+Vector2(37,0))
		if is_equal_approx(scene.gizmo_value(command),before) or scene.spin!=0 or scene.dragging:
			push_error("Dial did not drag independently "+command)
			errors+=1
	var actor_dial:Vector2=scene.hud.gizmo_hitboxes[0].get_center()*scene.hud.scale_ui
	click(actor_dial,true)
	click(actor_dial,false)
	if scene.spin!=30: errors+=1
	var home:Vector2=scene.hud.reset_box.get_center()*scene.hud.scale_ui
	click(home,true)
	click(home,false)
	if scene.spin!=0 or scene.gizmo_value("strength")!=1 or scene.gizmo_value("turn")!=0: errors+=1
	key(KEY_SPACE)
	if not scene.paused: errors+=1
	for role in ["eve","tachy"]:
		key(KEY_1 if role=="eve" else KEY_2)
		for frame in 4:
			if scene.loading_role.is_empty(): break
			await process_frame
		assert(scene.role == role)
		key(KEY_F)
		await process_frame
		for index in [5,6,7,3]:
			var point:Vector2=scene.hud.boxes[index].get_center()*scene.hud.scale_ui
			click(point,true)
			click(point,false)
			if scene.dragging or scene.role!=role or scene.tool_id!={5:3,6:4,7:5,3:0}[index]: errors+=1
		var waist:Vector2=scene.camera.unproject_position(Vector3(0.061,1.115,0.12))
		key(KEY_B)
		click(waist,true)
		click(waist,false)
		for i in 4: scene.pressure.advance(1.0/60)
		if scene.pressure.depth<0.01 or scene.suit.count!=0: errors+=1
		for i in 60: scene.pressure.advance(1.0/60)
		if scene.pressure.depth!=0: errors+=1
		scene.gizmo("yaw",180)
		var rear:Vector2=scene.camera.unproject_position(Vector3(0.078,0.955,-0.12))
		click(rear,true)
		for i in 24: scene.pressure.advance(1.0/60)
		var first:Vector3=scene.pressure.center
		var held_depth:float=scene.pressure.depth
		scene.move_press(rear+Vector2(35,10))
		for i in 20: scene.pressure.advance(1.0/60)
		var moved:=first.distance_to(scene.pressure.center)
		print("PRESS ",role," back depth_mm=",held_depth*1000," drag_mm=",moved*1000)
		if absf(held_depth-0.0384)>0.0001 or moved<0.015 or scene.suit.count!=0: errors+=1
		click(rear,false)
		var rebound:float=scene.pressure.depth
		for i in 14:
			scene.pressure.advance(1.0/60)
			rebound=minf(rebound,scene.pressure.depth)
		if rebound>=-0.012 or rebound < -0.017: errors+=1
		for i in 60: scene.pressure.advance(1.0/60)
		if scene.pressure.depth!=0 or scene.pressure._active: errors+=1
		print("PRESS rebound_mm=",rebound*1000)
		key(KEY_R)
		if scene.pressure.depth!=0 or scene.pressure.held: errors+=1
		scene.gizmo("yaw",0)
		# 금속 버클을 피해서 각 의상의 복부 직물을 잡는다.
		waist = scene.camera.unproject_position(Vector3(-0.012 if role == "eve" else 0.04,1.144,0.12))
		key(KEY_P)
		click(waist,true)
		if scene.pull_target()!="suit": errors+=1
		var pixels_per_meter:float=root.size.y/scene.camera.size
		click(waist+Vector2(-0.164*pixels_per_meter,0),false)
		if scene.suit.count or scene.tie.count or scene.hair_cut.cuts or scene.pull.held: errors+=1
		drag(waist,waist+Vector2(0.066*pixels_per_meter,0))
		if scene.suit.count!=0: errors+=1
		drag(waist,waist+Vector2(0.166*pixels_per_meter,0))
		if scene.suit.count!=1 or not is_equal_approx(scene.suit._paths[0].w,-0.0155): errors+=1
		key(KEY_R)
		key(KEY_W)
		click(waist,true)
		click(waist,false)
		for i in 20: scene.water.advance(1.0/60,false)
		if scene.water.wet!=0: errors+=1
		scene.water.advance(1.0/60,false)
		if scene.water.wet!=1: errors+=1
		for i in 120: scene.water.advance(1.0/60,false)
		if not is_equal_approx(scene.water.wet,1.0): errors+=1
		for i in 90: scene.water.advance(1.0/60,false)
		if not is_equal_approx(scene.water.wet,0.5): errors+=1
		for i in 91: scene.water.advance(1.0/60,false)
		if scene.water.wet!=0 or scene.water.mesh.visible_instance_count!=0: errors+=1
		key(KEY_F)
		drag(scene.camera.unproject_position(Vector3(-0.11,1.31,0.13)),scene.camera.unproject_position(Vector3(0.11,1.11,0.10)))
		if scene.suit.count!=1: errors+=1
		if scene.hud.boxes.size()!=9:
			push_error("HUD controls missing")
			quit(1)
			return
		var button:Vector2 = scene.hud.boxes[4].get_center()*scene.hud.scale_ui
		click(button,true)
		click(button,false)
		if scene.tool_id!=1: errors+=1
		if role == "eve": scene.gizmo("yaw",145)
		var center:Vector3 = scene.hair_cut.center(scene.actor.hair._tail_strand_ids[0],4) if role=="eve" else scene.hair_cut.center(1,2)
		var p:Vector2 = scene.camera.unproject_position(center)
		key(KEY_P)
		click(p,true)
		if scene.pull_target()!="hair": errors+=1
		click(p+Vector2(315,-50),false)
		if scene.hair_cut.cuts or scene.actor.hair.link_count()!=scene.links: errors+=1
		key(KEY_H)
		drag(p-Vector2(230,3),p+Vector2(230,3))
		print("INPUT ",role," suit=",scene.suit.count," hair=",scene.hair_cut.cuts," links=",scene.actor.hair.link_count())
		if scene.hair_cut.cuts!=1: errors+=1
		click(home,true)
		click(home,false)
		if scene.actor.hair.link_count()!=scene.links or scene.suit.count!=0 or scene.paused or scene.role!=role: errors+=1
		key(KEY_SPACE)
		key(KEY_H)
		if role=="eve":
			# V는 후면에서 눌러야 앞머리 시점으로 전환된다.
			scene.gizmo("yaw",145)
			key(KEY_V)
			var fringe:Vector2 = scene.camera.unproject_position(scene.hair_cut.center(1,2))
			drag(fringe-Vector2(100,1),fringe+Vector2(140,1))
			print("FRINGE links=",scene.actor.hair.link_count()," detached triangles=",scene.hair_cut.detached_triangles)
			if scene.hair_cut.cuts!=1 or scene.hair_cut._limits.has(scene.actor.hair._tail_strand_ids[0]): errors+=1
			key(KEY_R)
			scene.framing(false)
			key(KEY_T)
			var tie:Vector2 = scene.camera.unproject_position(scene.tie.center_world(0.5))
			drag(tie-Vector2(92,0),tie+Vector2(92,0))
			if scene.tie.count!=1: errors+=1
			key(KEY_R)
	print("INPUT errors=",errors)
	quit(1 if errors else 0)
