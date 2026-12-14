@tool
extends CharacterBody3D

const Graph = preload("motion_graph.gd")
const NO_CONTACTS = {}
const NO_INPUTS = []
@export var graph: Dictionary = Graph.initial()
@export var jump_delay := 0.125
@export var jump_velocity := 5.0
@export var gravity := 19.2
@export var pelvis_compensation := 0.66
var applied_revision := -1
var trace_enabled := false
var break_on_edge := ""
var paused := false
var origin := ""
var trace: Array = []
var trace_head := 0
var tick := 0
var trigger := ""
var pending_keys := {}
var last_result := []
var state_time := 0.0
var last_grounded := false
var playback: AnimationNodeStateMachinePlayback
var tree: AnimationTree
var pairs := {}
var mixers := {}
var weights := {}
var custom_conditions: Callable
var modifier: SkeletonModifier3D
var flags := {}
var fallback := ""

func set_flag(id: String,enabled: bool) -> bool:
	if not running or not flags.has(id): return false
	flags[id] = enabled
	return true

func clip_node(id: String) -> AnimationNodeAnimation:
	var clip := AnimationNodeAnimation.new()
	clip.animation = id
	return clip

func build_motion(id: String) -> AnimationRootNode:
	var data: Dictionary = graph.nodes[id]
	var base: AnimationRootNode = clip_node(id)
	var prefix := "parameters/"+id+"/"
	if data.has("blend"):
		var sources: Array = data.blend.clips
		if data.blend.mode=="speed":
			var speed := AnimationNodeBlendSpace1D.new()
			speed.min_space = 0
			speed.max_space = 1
			speed.add_blend_point(clip_node(sources[0]),0,-1,"Low")
			speed.add_blend_point(clip_node(sources[1]),1,-1,"High")
			speed.sync_mode = AnimationNodeBlendSpace1D.SYNC_MODE_CYCLIC_MUTABLE
			base = speed
		else:
			var direction := AnimationNodeBlendSpace2D.new()
			direction.add_blend_point(clip_node(id),Vector2.ZERO,-1,"Center")
			var points := [Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT]
			for i in 4: direction.add_blend_point(clip_node(sources[i]),points[i],-1,"Axis"+str(i))
			direction.sync_mode = AnimationNodeBlendSpace2D.SYNC_MODE_CYCLIC_MUTABLE
			base = direction
		mixers[id] = prefix+("Base/" if data.has("layer") else "")+"blend_position"
	if not data.has("layer"): return base
	var layer: Dictionary = data.layer
	var rigs := $Model.find_children("*","Skeleton3D",true,false)
	if rigs.is_empty(): return base
	var skeleton: Skeleton3D = rigs[0]
	var bone := skeleton.find_bone(layer.bone)
	if bone<0: return base
	var blend: AnimationNode = AnimationNodeAdd2.new() if layer.additive else AnimationNodeBlend2.new()
	blend.filter_enabled = true
	var bones := [bone]
	while bones.size():
		var i: int = bones.pop_back()
		blend.set_filter_path(NodePath(str(get_path_to(skeleton))+":"+skeleton.get_bone_name(i)),true)
		for child in skeleton.get_bone_children(i): bones.append(child)
	var layers := AnimationNodeBlendTree.new()
	layers.add_node("Base",base)
	layers.add_node("Overlay",clip_node(layer.clip))
	layers.add_node("Mix",blend)
	layers.connect_node("Mix",0,"Base")
	layers.connect_node("Mix",1,"Overlay")
	layers.connect_node("output",0,"Mix")
	return layers

func frames_in_order() -> Array:
	return trace.slice(trace_head)+trace.slice(0,trace_head)

func inspect_frame(frame: Array) -> Dictionary:
	if frame.is_empty(): return {}
	var tests := []
	Graph.evaluate(frame[1],frame[2],frame[3],tests)
	var p: Vector3 = frame[8]
	return {"tick":frame[0],"revision":frame[1].revision,"from":frame[2],
		"state":frame[4],"winner":frame[5],"keys":frame[6],"source":frame[7],"event":frame[3].event,
		"position":[p.x,p.y,p.z],"time":frame[9],"weights":frame[10],"conditions":tests,
		"contacts":frame[11],"travel":frame[12],"fallback":frame[13]}

func ready_to_play() -> bool:
	if graph.nodes.is_empty() or not graph.nodes.has(graph.start): return false
	for id in graph.nodes:
		if not $AnimationPlayer.has_animation(id): return false
	return true

func rebuild():
	if not tree:
		tree = AnimationTree.new()
		add_child(tree)
		tree.anim_player = tree.get_path_to($AnimationPlayer)
		tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS
	tree.active = false
	for key in $AnimationPlayer.get_animation_list():
		if not graph.nodes.has(str(key)) and not "/" in key:
			$AnimationPlayer.get_animation_library("").remove_animation(key)
	var machine := AnimationNodeStateMachine.new()
	mixers.clear()
	for id in graph.nodes:
		machine.add_node(id,build_motion(id),Vector2(graph.nodes[id].x,graph.nodes[id].y))
	pairs.clear()
	for e in graph.edges.values():
		var sources: Array = graph.nodes.keys() if e.from=="*" else [e.from]
		for src in sources:
			if src==e.to: continue
			var pair: String = src+":"+e.to
			if pairs.has(pair): continue
			var link := AnimationNodeStateMachineTransition.new()
			link.xfade_time = e.blend
			link.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_ENABLED
			machine.add_transition(src,e.to,link)
			pairs[pair] = link
	tree.tree_root = machine
	for id in graph.nodes:
		if graph.nodes[id].has("layer"):
			var layer = graph.nodes[id].layer
			tree.set("parameters/"+id+"/Mix/"+("add_amount" if layer.additive else "blend_amount"),layer.weight)
	tree.active = true
	playback = tree.get("parameters/playback")
	if not graph.nodes.has(state):
		fallback = state
		state = graph.start
	playback.start(state,true)
	applied_revision = graph.revision
	state_time = 0

func stop():
	running = false
	if modifier:
		modifier.active = false
		modifier.capture = false
	paused = false
	if graph.revision!=applied_revision: rebuild()
	inputs.clear()
	actions.clear()
	signals_now = {}
	if tree: tree.active = false
	$AnimationPlayer.play(graph.start)
	$AnimationPlayer.seek(0,true)
	$AnimationPlayer.pause()

@export var walk_speed := 2.0
@export var run_speed := 6.0
var running := false
var state := ""
var orbit := 0.0
var elevation := 0.18
var distance := 4.25
var inputs := {}
var actions := {}
var pushed := {}
var lifted := {}
var signals_now := {}
var options := {}

func default_keys() -> Dictionary:
	return Graph.BASIC

func keymap() -> Dictionary:
	return graph.controls if graph.has("controls") else default_keys()

func action_key(id: String) -> String:
	var keys: Array = keymap().get(id,[])
	return keys[0] if keys else ""

func controls_hint() -> String:
	var movement := ""
	for id in ["forward","left","back","right"]: movement += action_key(id)
	return "%s 이동   %s 걷기\n%s 점프   우클릭 시점"%[movement,action_key("walk"),action_key("jump")]

func accepts_key(key: String) -> bool:
	for pair in keymap().values():
		if key in pair: return true
	for edge in graph.edges.values():
		if edge.get("key")==key: return true
	return false

func set_key(key: String,down: bool):
	if down:
		if not inputs.has(key): pending_keys["key:"+key] = true
		if not inputs.has(key) and key in keymap().get("jump",[]): jump_requested = true
		inputs[key] = true
	else: inputs.erase(key)

func read_actions() -> Vector2:
	var previous := actions
	actions = {}
	pushed.clear()
	lifted.clear()
	var keys := keymap()
	for id in keys:
		for key in keys[id]:
			if inputs.has(key):
				actions[id] = true
				break
		if actions.has(id) and not previous.has(id): pushed[id] = true
		if previous.has(id) and not actions.has(id): lifted[id] = true
	if pushed.has("jump"): jump_requested = true
	return Vector2(float(actions.has("right"))-float(actions.has("left")),float(actions.has("back"))-float(actions.has("forward")))

func input_conditions(facts: Dictionary):
	facts.merge(pending_keys)
	pending_keys.clear()
	for id in actions: facts["held:"+id] = true
	for id in pushed: facts["pressed:"+id] = true
	for id in lifted: facts["released:"+id] = true
	signals_now = facts

func _notification(what):
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT and not controlled:
		inputs.clear()
		pending_keys.clear()
		jump_requested = false
var controlled := false
var jump_requested := false
var jumping := false
var jump_time := 0.0
var launch_speed := 0.0
var jump_duration := 0.0
var heading := 0.0

func _ready():
	if not Engine.is_editor_hint() and not controlled and has_node("AnimationPlayer") and get_parent().has_node("FollowCamera") and ready_to_play():
		start.call_deferred()

func start():
	running = true
	flags.clear()
	for id in graph.get("variables",{}): flags[id] = graph.variables[id].value
	fallback = ""
	orbit = 0
	elevation = 0.18
	pending_keys.clear()
	inputs.clear()
	actions.clear()
	signals_now = {}
	options = graph.get("settings",{})
	if options.has("yaw"):
		orbit = deg_to_rad(options.yaw)
		elevation = deg_to_rad(options.pitch)
		distance = options.range
		frame_camera()
	jumping = false
	jump_requested = false
	velocity = Vector3.ZERO
	state = graph.start
	tick = 0
	trace.clear()
	trace_head = 0
	trigger = ""
	last_result = []
	paused = false
	last_grounded = false
	$AnimationPlayer.stop()
	if graph.has("rig"):
		var rig: Skeleton3D = $Model.find_children("*","Skeleton3D",true,false)[0]
		if not modifier:
			modifier = preload("pose_modifier.gd").new()
			rig.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
			rig.add_child(modifier)
		modifier.configure(self,graph.rig)
	rebuild()
	update_camera(1.0)

func _unhandled_input(event):
	if not running or controlled: return
	if event is InputEventKey and not event.echo:
		var key := OS.get_keycode_string(event.physical_keycode if event.physical_keycode else event.keycode)
		if accepts_key(key): set_key(key,event.pressed)
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_RIGHT and accepts_key("RMB"):
		set_key("RMB",event.pressed)
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		orbit -= event.relative.x*0.006
		elevation = clampf(elevation+event.relative.y*0.005,-0.1,1.15)
	if event is InputEventMouseButton and event.pressed:
		if event.button_index==MOUSE_BUTTON_WHEEL_UP: distance = maxf(1.7,distance-0.35)
		if event.button_index==MOUSE_BUTTON_WHEEL_DOWN: distance = minf(9,distance+0.35)

func _physics_process(delta):
	if not running or paused: return
	if applied_revision!=graph.revision: rebuild()
	tick += 1
	state_time += delta
	var input := read_actions()
	var slow := actions.has("walk")
	orbit += (float(actions.has("turn_left"))-float(actions.has("turn_right")))*1.75*delta
	var direction := Vector3(input.x,0,input.y).normalized().rotated(Vector3.UP,orbit)
	var moving := direction.length_squared()>0.01
	var requested_jump: bool = jump_requested and is_on_floor() and not jumping and graph.nodes[state].get("playback",{}).get("speed",-1)!=0
	if requested_jump:
		jumping = true
		jump_time = 0.0
	jump_requested = false
	var facts := {"always":true,"idle":not moving and not jumping,"walking":moving and slow and not jumping,
		"running":moving and not slow and not jumping,"jumping":jumping,"grounded":is_on_floor(),
		"airborne":not is_on_floor(),"landed":is_on_floor() and not last_grounded and tick>2,
		"speed_above":Vector2(velocity.x,velocity.z).length(),"event":trigger,
		"finished":state_time>=$AnimationPlayer.get_animation(state).length}
	last_grounded = is_on_floor()
	for id in flags: facts["flag:"+id] = flags[id]
	if custom_conditions.is_valid():
		var extra = custom_conditions.call(facts.duplicate())
		if extra is Dictionary:
			for k in extra:
				if k in Graph.CONDITIONS and extra[k] is bool and facts.get(k) is bool: facts[k] = extra[k]
	input_conditions(facts)
	var choice := Graph.evaluate(graph,state,facts)
	var before := state
	if not choice.is_empty() and choice.to!=state:
		state = choice.to
		state_time = 0.0
		pairs[before+":"+state].xfade_time = choice.blend
		playback.travel(state)
	var motion: Dictionary = graph.nodes[state].get("playback",{})
	var speed_override: float = motion.get("speed",-1)
	if moving and speed_override!=0:
		heading = atan2(-direction.x,-direction.z)
		rotation.y = lerp_angle(rotation.y,heading,1.0-exp(-delta*13))
	var target := direction*(walk_speed if slow else run_speed)
	if speed_override>=0: target = (direction if moving else -global_basis.z)*speed_override
	velocity.x = move_toward(velocity.x,target.x,delta*24)
	velocity.z = move_toward(velocity.z,target.z,delta*24)
	if requested_jump or (before!=state and motion.get("launch",0)>0 and is_on_floor()):
		jumping = true
		jump_time = 0
		launch_speed = motion.launch if motion.get("launch",0)>0 else jump_velocity
		jump_duration = $AnimationPlayer.get_animation(state).length if before!=state else 0.0
	for id in mixers:
		var mode: String = graph.nodes[id].blend.mode
		var speed := Vector2(velocity.x,velocity.z).length()
		if mode=="speed":
			var w := clampf((speed-walk_speed)/maxf(0.01,run_speed-walk_speed),0,1)
			tree.set(mixers[id],w)
			if id==state: weights = {"low":1.0-w,"high":w}
		else:
			var axis := input/maxf(1,absf(input.x)+absf(input.y))
			tree.set(mixers[id],axis)
			if id==state: weights = {"center":1-absf(axis.x)-absf(axis.y),"forward":maxf(0,-axis.y),"right":maxf(0,axis.x),"back":maxf(0,axis.y),"left":maxf(0,-axis.x)}
	if not mixers.has(state): weights = {}
	trigger = ""
	if jumping:
		var previous := jump_time
		jump_time += delta
		if previous<=jump_delay and jump_time>jump_delay: velocity.y = launch_speed
		if jump_time>jump_delay+delta and is_on_floor() and jump_time>=jump_duration: jumping = false
	velocity.y -= gravity*delta
	move_and_slide()
	if jumping and not is_on_floor():
		$Model.position.y = -minf(pelvis_compensation,maxf(0.0,(jump_time-jump_delay)*(launch_speed-0.5*gravity*(jump_time-jump_delay))))
	else:
		$Model.position.y = move_toward($Model.position.y,0.0,delta*4)
	update_camera(delta)
	if trace_enabled:
		# 그래프는 변경 시 교체된다. 상세 조건 목록은 해당 틱을 열 때만 만든다.
		last_result = [tick,graph,before,facts,state,choice.get("id",""),inputs.keys() if inputs else NO_INPUTS,origin,position,state_time,weights,
			modifier.contacts if modifier else NO_CONTACTS,get_position_delta().length(),fallback]
		if trace.size()<600:
			trace.append(last_result)
		else:
			trace[trace_head] = last_result
			trace_head = (trace_head+1)%600
		if break_on_edge and inspect_frame(last_result).conditions.any(func(c): return c.id==break_on_edge and not c.passed):
			paused = true
			tree.active = false
	origin = ""
	fallback = ""

func frame_camera():
	var camera: Camera3D = get_parent().get_node("FollowCamera")
	var view: Dictionary = graph.settings
	camera.set_perspective(view.angle,view.near,view.far)
	var aim := global_position+Vector3.UP*float(view.height)
	var pitch := deg_to_rad(float(view.pitch))
	camera.global_position = aim+Vector3(0,sin(pitch),cos(pitch)).rotated(Vector3.UP,deg_to_rad(view.yaw))*float(view.range)
	camera.look_at(aim,Vector3.UP)

func update_camera(delta: float):
	if options.get("fixed",0): return
	var camera: Camera3D = get_parent().get_node("FollowCamera")
	var aim: Vector3 = global_position+Vector3.UP*(options.get("height",1.16)+$Model.position.y*0.75)
	var desired := aim + Vector3(0,sin(elevation),cos(elevation)).rotated(Vector3.UP,orbit)*distance
	var query := PhysicsRayQueryParameters3D.create(aim,desired,1,[get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit: desired = hit.position + hit.normal*0.12
	camera.global_position = camera.global_position.lerp(desired,1.0-exp(-delta*14))
	if camera.global_position.distance_to(aim)>0.001: camera.look_at(aim,Vector3.UP)
