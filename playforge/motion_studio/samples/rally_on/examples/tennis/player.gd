extends RefCounted

const Court = preload("court.gd")
const HZ = preload("singles.gd").HZ
const REQUIRED_STATES = ["Wait","Ready","Serve","Split","Left","Right","Back","Forward","Forehand","Backhand","ReturnLeft","ReturnRight","Slice","BackSlice","Smash"]
const STEP = 2.4
const RUN = 5.0
const RUSH = 6.0
const STEP_STOP = .30
const RUN_STOP = 1.0
const RUSH_STOP = 2.8
const ACCELERATION = 24.0
const DECELERATION = 36.0
const TURN_ANGLE = deg_to_rad(130.0)
const Graph = preload("res://addons/motion_studio/runtime/motion_graph.gd")
var velocity := Vector3.ZERO
var racket_bone: int
var hand_bone: int
var body
var rig: Skeleton3D
var clock := 1.0
var side: int
var head: Node3D
var ticks_left := 0
var impact_time := 0.0

func create(world: Node3D, sign_z: int) -> String:
	side = sign_z
	var history := preload("res://addons/motion_studio/map_history.gd").new()
	var err := history.read_file("RallyPlayer.json")
	if err: return err
	var builder := preload("res://addons/motion_studio/map_builder.gd").new()
	for step in history.steps.slice(0,history.position):
		var a: Dictionary = step.arguments
		match step.tool:
			"map_character":
				if builder.actor: return "Only one character per tennis rig"
				if not builder.add_actor(world,a.asset): return builder.error
			"map_graph":
				if not builder.actor: return "Add character before editing graph"
				if not builder.edit_graph(a): return builder.error
			"map_bind":
				if not builder.actor or not builder.manifest.get("clips",{}).has(a.clip): return "Missing clip: "+a.clip
				if not builder.bind_motion(a.slot,a.clip): return builder.error
	body = builder.actor
	if not body or not body.ready_to_play(): return "Invalid tennis graph"
	for id in REQUIRED_STATES:
		if not body.graph.nodes.has(id) or not body.graph.edges.has("Play"+id): return "Missing tennis state or event: "+id
	body.set_physics_process(false)
	body.collision_layer = 0
	body.collision_mask = 0
	body.state = body.graph.start
	body.rebuild()
	body.tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	body.tree.advance(0.0)
	rig = body.get_node("Model/Skeleton3D")
	racket_bone = rig.find_bone("Racquet_Bone")
	hand_bone = rig.find_bone("Bip001 L Hand")
	if racket_bone<0 or hand_bone<0: return "Missing hand or racquet bone"
	body.rotation.y = PI if side < 0 else 0.0
	configure_appearance()
	# Register each Rally On player instance with PIE Live Link (no-op in headless unit tests)
	if not body.graph.has("variables"):
		body.graph.variables = {}
	if not body.graph.variables.has("rally_speed"):
		body.graph.variables["rally_speed"] = {"name": "Rally Anim Speed", "type": "float", "value": 1.0}
	if not body.graph.variables.has("serve_power"):
		body.graph.variables["serve_power"] = {"name": "Serve Power", "type": "float", "value": 1.0}
	if not body.graph.variables.has("auto_ai"):
		body.graph.variables["auto_ai"] = {"name": "Auto AI", "type": "bool", "value": side < 0}
	body._init_variables()
	if world.get_tree():
		var link_script := load("res://addons/motion_studio/runtime/pie_live_link.gd")
		if link_script:
			var label_id := "RallyPlayer_YOU" if side > 0 else "RallyPlayer_CPU"
			body.character_debug_name = label_id
			body._live_instance_id = link_script.register_actor(world.get_tree(), body, label_id, builder.bindings, _on_live_event)
	return ""

func _notify_live_event(ev_id: String):
	if not is_instance_valid(body) or body._live_instance_id == "" or not body.get_tree():
		return
	var hub = body.get_tree().root.get_node_or_null("MotionStudioLiveLink")
	if is_instance_valid(hub):
		hub.notify_instance_event(body._live_instance_id, ev_id)

func _on_live_event(ev_id: String):
	# Allow MotionStudio PIE Live Link to raise Play<State> events directly on this live player instance!
	if not is_instance_valid(body):
		return
	var edge := Graph.evaluate(body.graph, body.state, {"event": ev_id})
	if not edge.is_empty():
		body.previous_state = body.state
		body.state = edge.to
		body.state_time = 0.0
		body.playback.travel(edge.to)
		body.tree.advance(0.0)
		clock = 1.0
		ticks_left = 0

func configure_appearance():
	for part in rig.get_node("../OriginalCharacterAssets").get_children():
		for j in part.mesh.get_surface_count():
			var mat: StandardMaterial3D = part.mesh.surface_get_material(j)
			var tex: ImageTexture = mat.albedo_texture
			if tex and not tex.has_mipmaps():
				var img := tex.get_image()
				img.generate_mipmaps()
				tex.set_image(img)
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			if part.name.begins_with("M_CU"):
				mat.albedo_color = Color("ff794e" if side<0 else "57dbff")
	head = Court.racket(rig,"ff6537" if side<0 else Court.LIME)

func hand_position() -> Vector3:
	return (rig.global_transform*rig.get_bone_global_pose(hand_bone)).origin

func play(id: String):
	if id == body.state: return
	var edge := Graph.evaluate(body.graph,body.state,{"event":"Play"+id})
	if edge.is_empty(): return
	body.previous_state = body.state
	body.state = edge.to
	body.state_time = 0.0
	body.playback.travel(edge.to)
	body.tree.advance(0.0)
	_notify_live_event("Play" + id)
	clock = 1.0
	ticks_left = 0

func swing_at(id: String, ticks: int, sample: float):
	play(id)
	ticks_left = ticks
	impact_time = sample/HZ

func racket_center() -> Vector3:
	return (rig.global_transform*rig.get_bone_global_pose(racket_bone))*head.position

func advance():
	var speed_scale: float = clampf(float(body.get_variable("rally_speed", 1.0)), 0.1, 3.0)
	if ticks_left>0:
		# 전이 첫 틱이 블렌딩에 소비되어도 타점에서 원본 자세에 도달하도록 보정한다.
		var elapsed: float = body.playback.get_current_play_position() if body.playback.get_current_node()==body.state else 0.0
		body.tree.advance(maxf(0,impact_time-elapsed)/ticks_left)
		ticks_left -= 1
	else: body.tree.advance((clock * speed_scale)/HZ)
	body.tick += 1
	body.velocity = velocity
	body.state_time = body.playback.get_current_play_position() if body.playback.get_current_node() == body.state else body.state_time + (1.0 / HZ)
	var end: bool = body.playback.get_current_play_position() >= body.playback.get_current_length()-0.001
	if end:
		var edge := Graph.evaluate(body.graph,body.state,{"finished":true})
		if not edge.is_empty():
			body.previous_state = body.state
			body.state = edge.to
			body.state_time = 0.0
			body.playback.travel(edge.to)
			clock = 1.0

# 자동 이동은 타점까지 남은 시간으로 보폭을 고른다. 수동 이동은 달리기를 사용한다.
func move_to(goal: Vector3, limit: float, animate: bool, ticks := -1):
	var offset: Vector3 = goal-body.position
	var distance := offset.length()
	var direction := offset.normalized()
	var speed := minf(limit,RUN)
	var braking: float = RUN_STOP
	if ticks>=0:
		var required := distance*HZ/maxi(1,ticks)
		if (required>RUN and distance>RUSH_STOP) or velocity.length()>RUN+.01:
			speed = minf(limit,RUSH)
			braking = RUSH_STOP
		elif (required<=STEP or distance<=RUN_STOP) and velocity.length()<=STEP+.01:
			speed = minf(limit,STEP)
			braking = STEP_STOP
		# 공격 동작으로 이어질 때는 정지 거리를 짧게 잡는다.
		braking *= .3
	elif limit<=STEP:
		braking = STEP_STOP
	speed *= sqrt(minf(1.0,distance/braking))
	# 큰 방향 전환은 감속 후 반대로 출발한다. 작은 전환은 현재 진행 방향에서 보간한다.
	var current := velocity.length()
	if current>.01 and distance>.01:
		var angle := velocity.signed_angle_to(direction,Vector3.UP)
		if absf(angle)>TURN_ANGLE:
			speed = 0.0
			direction = velocity.normalized()
		else:
			var turn := 12.0 if braking<=STEP_STOP and speed<=STEP else 8.0
			direction = velocity.normalized().rotated(Vector3.UP,angle*turn/HZ)
	velocity = direction*move_toward(current,speed,(DECELERATION if speed<current else ACCELERATION)/HZ)
	if distance<=velocity.length()/HZ or distance<.001:
		body.position = goal
		velocity = Vector3.ZERO
	else:
		body.position += velocity/HZ
	if animate: update_stride()

func manual_move(input: Vector3, animate: bool):
	if input.is_zero_approx():
		velocity = velocity.move_toward(Vector3.ZERO,DECELERATION/HZ)
		body.position += velocity/HZ
		if animate: update_stride()
	else:
		move_to(body.position+input.normalized(),RUN,animate)
	body.position = body.position.clamp(Vector3(-6.8,0,1),Vector3(6.8,0,16))

func update_stride():
	var local := velocity*side
	var speed := local.length()
	var state := "Ready"
	if speed>.12:
		if absf(local.x)>absf(local.z): state = "Right" if local.x>0 else "Left"
		else: state = "Back" if local.z>0 else "Forward"
	play(state)
	clock = clampf(speed/RUN,.7,1.2) if state!="Ready" else 1.0
