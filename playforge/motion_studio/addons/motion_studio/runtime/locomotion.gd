@tool
extends "res://addons/motion_studio/runtime/character_controller.gd"

@export var physics_asset := ""
var advanced := false
var walking := false
var crouched := false
var first_person := false
var face_view := true
var shoulder := 1.0
var since_crouch := 1.0
var camera_hold := 0.0
var physical := preload("physics_rig.gd").new()
var mode := ""
var last_floor := false
var recover_hit := {}
var climb_from := Vector3.ZERO
var climb_to := Vector3.ZERO
var action_dir := Vector3.ZERO
var hud: CanvasLayer
var hud_hints := ""
var _base_model_y := 0.0
var _stair_step_visual_offset := 0.0

func uses_physics(doc: Dictionary = graph) -> bool:
	return physics_asset!="" or doc.nodes.values().any(func(n): return n.has("physics"))

func default_keys() -> Dictionary:
	if physics_asset: return Graph.ADVANCED
	if not uses_physics(): return Graph.BASIC
	var keys := Graph.ADVANCED.duplicate()
	keys.erase("ragdoll")
	return keys

func parameters() -> Dictionary:
	var schema: Dictionary = Graph.SETTINGS if uses_physics() else Graph.VIEW
	var values := {}
	for id in schema: values[id] = schema[id][1]
	values.merge(graph.get("settings",{}),true)
	return values

func motion_sensors() -> Array:
	if not uses_physics(): return []
	var sensors := ["takeoff","descending","low_ledge","high_ledge","roll","sprint","crouch","sneak","walkback","walkleft","walkright","runback","runleft","runright"]
	if physics_asset: sensors.append_array(["collapse","rise_front","rise_back","rise_left","rise_right","rise_ground","release_air","off_balance"])
	return sensors

func controls_hint() -> String:
	if not uses_physics(): return super.controls_hint()
	return "%s%s%s%s 이동   %s 질주   %s 걷기\n%s 앉기 / 구르기   %s 점프"%[action_key("forward"),action_key("left"),action_key("back"),action_key("right"),action_key("sprint"),action_key("walk"),action_key("crouch"),action_key("jump")]

func start():
	if physics_asset and physical.source.is_empty():
		var problem := physical.load_profile(physics_asset)
		if problem:
			push_error(problem)
			return
	advanced = uses_physics()
	if not advanced:
		super.start()
		return
	walking = false
	crouched = false
	first_person = bool(graph.get("first_person", false))
	face_view = true
	shoulder = 1.0
	since_crouch = 1.0
	camera_hold = 0
	mode = ""
	last_floor = false
	floor_max_angle = deg_to_rad(46.0)
	floor_snap_length = 0.26
	var root_id: String = physical.source.get("origin","root")
	var anchor_id: String = physical.source.get("anchor","")
	for id in graph.nodes:
		var clip: Animation = $AnimationPlayer.get_animation(id)
		# 캡슐이 이동량을 담당한다. 루트 이동을 더하면 벽을 통과한다.
		if root_id != "" and root_id != anchor_id:
			for i in clip.get_track_count():
				if str(clip.track_get_path(i)).get_slice(":",1)==root_id and clip.track_get_type(i)==Animation.TYPE_POSITION_3D:
					clip.track_set_enabled(i,false)
		if graph.nodes[id].get("physics",{}).get("mode","motion") in ["roll","climb","recover","once"]:
			clip.loop_mode = Animation.LOOP_NONE
	super.start()
	options = parameters()
	var init_yaw := rotation.y
	if pelvis_compensation != 0.0:
		rotation.y = PI
		$Model.rotation.y = PI
		orbit = PI
	else:
		orbit = init_yaw
	distance = options.distance
	elevation = 0.17
	update_camera(1)
	var rig: Skeleton3D = $Model.find_children("*","Skeleton3D",true,false)[0]
	var anim: AnimationPlayer = $AnimationPlayer
	tree.active = false
	anim.play(graph.start)
	anim.seek(0,true)
	anim.pause()
	$Model.position.y = 0
	if physics_asset:
		physical.prepare(self,rig)
		$Model.position.y = physical.origin_height
	_base_model_y = $Model.position.y
	_stair_step_visual_offset = 0.0
	tree.active = true
	playback.start(graph.start,true)
	hud = CanvasLayer.new()
	hud.visible = not suppress_camera
	add_child(hud)
	var caption := Label.new()
	caption.name = "State"
	caption.position = Vector2(10, 8)
	caption.add_theme_font_size_override("font_size", 12)
	caption.add_theme_color_override("font_color", Color("d8ecff"))
	caption.add_theme_color_override("font_outline_color", Color("0c1724"))
	caption.add_theme_constant_override("outline_size", 4)
	hud.add_child(caption)
	var hints := PackedStringArray()
	var captions := {"crouch":" ×2  구르기","camera":"  시점","ragdoll":"  래그돌"}
	for id in captions:
		var key := action_key(id)
		if key: hints.append(key+captions[id])
	hud_hints = "     ".join(hints)

func stop():
	if not advanced:
		super.stop()
		return
	physical.release()
	if is_instance_valid(hud): hud.free()
	$Model.visible = true
	$Model.position.y = 0
	$Model.rotation.y = 0
	_stair_step_visual_offset = 0.0
	super.stop()

func _unhandled_input(event):
	if not running or controlled: return
	super._unhandled_input(event)
	if advanced and event is InputEventMouseMotion and not event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		orbit -= event.relative.x*0.006
		elevation = clampf(elevation+event.relative.y*0.005,-0.5,1.15)

func nm_context() -> Dictionary:
	var ctx := super.nm_context()
	ctx.bodies = physical.bodies
	ctx.rig = physical
	ctx.simulating = not physical.bodies.is_empty()
	return ctx

func try_climb(dir: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var point := global_position+dir*float(options.reach)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(point+Vector3.UP*float(options.high),point+Vector3.UP*float(options.low),1,[get_rid()]))
	if not hit or hit.normal.y<options.slope: return false
	var goal: Vector3 = hit.position+Vector3.UP*0.02
	var move := goal-global_position
	var up := Vector3.UP*move.y
	var raised := global_transform.translated(up)
	if test_move(global_transform,up) or test_move(raised,move-up): return false
	climb_from = global_position
	climb_to = goal
	return true

func _try_stair_step(prev_xf: Transform3D, desired_horiz: Vector3) -> bool:
	var dlen := desired_horiz.length()
	if dlen < 0.0005:
		return false
	var step_h := 0.24
	var up_vec := Vector3.UP * step_h
	if test_move(prev_xf, up_vec):
		return false
	var probe_horiz := desired_horiz.normalized() * maxf(dlen, 0.08)
	var raised_xf := prev_xf.translated(up_vec)
	if test_move(raised_xf, probe_horiz):
		return false
	var fwd_xf := raised_xf.translated(probe_horiz)
	var col := KinematicCollision3D.new()
	if not test_move(fwd_xf, Vector3.DOWN * (step_h + 0.06), col):
		return false
	if col.get_normal().y < 0.7:
		return false
	var land_y := fwd_xf.origin.y + col.get_travel().y
	var rise := land_y - prev_xf.origin.y
	if rise <= 0.01 or rise > step_h + 0.01:
		return false
	var adv_horiz := desired_horiz.normalized() * maxf(dlen, 0.04)
	global_position = Vector3(prev_xf.origin.x + adv_horiz.x, land_y + 0.005, prev_xf.origin.z + adv_horiz.z)
	_stair_step_visual_offset = clampf(_stair_step_visual_offset - rise, -0.32, 0.0)
	return true

func _physics_process(dt):
	if not advanced:
		super._physics_process(dt)
		return
	if not running or paused: return
	if applied_revision!=graph.revision:
		rebuild()
		if not physical.bodies.is_empty(): tree.active = false
	tick += 1
	state_time += dt
	emitted_events.clear()
	var axis := read_actions()
	since_crouch += dt
	if physics_asset:
		if pushed.has("walk"): walking = not walking
	else:
		walking = actions.has("walk")
	if pushed.has("face_view"): face_view = true
	if pushed.has("face_move"): face_view = false
	if actions.has("camera"):
		camera_hold += dt
		if camera_hold>=options.hold and camera_hold-dt<options.hold: first_person = not first_person
	elif camera_hold>0:
		if camera_hold<options.hold and not first_person: shoulder *= -1
		camera_hold = 0
	$Model.visible = not first_person
	var dir := Vector3(axis.x,0,axis.y).normalized().rotated(Vector3.UP,orbit)
	var moving := dir.length_squared()>0.01
	var forward := dir if moving else -global_basis.z
	var aiming := actions.has("aim")
	var sprint := moving and actions.has("sprint") and not aiming and not crouched and axis.y<0
	var strafe := (face_view or first_person or aiming) and not sprint
	var grounded := is_on_floor()
	var rag := not physical.bodies.is_empty()
	var rag_partial := rag and physical.is_partial()
	var rag_full := rag and not rag_partial
	var length_sec: float = $AnimationPlayer.get_animation(state).length
	_evaluate_clip_triggers(length_sec, dt)
	var finished := state_time>=length_sec
	var locked: bool = mode in ["roll","climb","recover","once"] and not finished and not (mode=="once" and (moving or jump_requested or pushed.has("crouch")))
	var toggle := pushed.has("ragdoll")
	var roll := false
	if pushed.has("crouch") and not locked and not rag and grounded:
		roll = since_crouch<=options.double_tap
		crouched = false if roll else not crouched
		since_crouch = 0
	var can_move := not rag and not locked and not (mode in ["hang", "custom"])
	var jump: bool = can_move and jump_requested and grounded and not crouched
	if jump_requested and crouched: crouched = false
	var ledge := jump and try_climb(forward)
	var free := can_move and grounded
	var slow := walking and not sprint
	var directional := strafe and (axis.y>0 or axis.x!=0)
	var basic := free and not crouched and (not physics_asset or (not directional and not sprint))
	var facts := {"always":true,"idle":free and not moving and not crouched,
		"walking":basic and moving and slow,"running":basic and moving and not slow,
		"jumping":jump,"grounded":grounded,"airborne":can_move and not grounded and tick>1 and (mode!="launch" or velocity.y<=0),
		"landed":free and not last_floor and tick>2 and not moving,
		"finished":finished,"event":trigger,"speed_above":velocity.length(),"__state_time":state_time,
		"__norm_time":clampf(state_time/maxf(0.001,length_sec),0.0,1.0),
		"sensor:takeoff":jump,"sensor:descending":velocity.y<=0,
		"sensor:collapse":toggle and not rag,"sensor:roll":roll,
		"sensor:sprint":free and sprint,"sensor:sneak":free and moving and crouched,
		"sensor:crouch":free and not moving and crouched,
		"sensor:low_ledge":ledge and climb_to.y-climb_from.y<options.split,
		"sensor:high_ledge":ledge and climb_to.y-climb_from.y>=options.split}
	if free and directional and moving and not crouched:
		facts["sensor:"+("walk" if slow else "run")+("back" if axis.y>0 else "left" if axis.x<0 else "right")] = true
	if rag_full:
		var pivot := physical.anchor.global_position
		global_position = pivot - Vector3.UP*float(physical.source.offset)
		physical.sync()
		var bal_err: Vector3 = physical.compute_com_and_balance_error()
		facts["sensor:off_balance"] = bal_err.length() > 0.12
		if variables.has("BalanceError"):
			set_variable("BalanceError", bal_err.length())
		if toggle or jump_requested:
			recover_hit = get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(pivot,pivot-Vector3.UP*float(options.recovery),1))
			var face_y := (physical.anchor.global_basis * physical.face_axis).y
			var right_y := (physical.anchor.global_basis * physical.right_axis).y
			var face_up := face_y > 0.0
			facts["sensor:rise_back"] = not recover_hit.is_empty() and face_up
			facts["sensor:rise_front"] = not recover_hit.is_empty() and not face_up
			facts["sensor:rise_left"] = not recover_hit.is_empty() and absf(right_y) > absf(face_y) and right_y > 0.0
			facts["sensor:rise_right"] = not recover_hit.is_empty() and absf(right_y) > absf(face_y) and right_y <= 0.0
			facts["sensor:rise_ground"] = not recover_hit.is_empty()
			facts["sensor:release_air"] = recover_hit.is_empty()
	for id in flags: facts["flag:"+id] = flags[id]
	for id in variables: facts["var:"+id] = variables[id]
	input_conditions(facts)
	_evaluate_curves()
	_evaluate_modifiers(dt)
	_update_attachments(dt)
	var before := state
	var choice := _step_has_state_machine(length_sec, dt, facts)
	if grounded or tick > 2:
		jump_requested = false
	last_floor = grounded
	_clear_trigger()
	var props: Dictionary = graph.nodes[state].get("physics",{})
	var next_mode: String = props.get("mode","motion")
	var entering := before!=state or mode!=next_mode
	mode = next_mode
	var accel: float = props.get("gravity",gravity)
	var next_root := str(props.get("physics_root", "")).strip_edges()
	if next_root == "None": next_root = ""
	if rag and mode!="ragdoll":
		if rag_partial:
			if is_instance_valid(modifier) and modifier.has_method("begin_pose_blend") and is_instance_valid(physical.skeleton):
				var p_blend_sec := float(choice.get("blend", 0.12)) if choice is Dictionary else 0.12
				modifier.begin_pose_blend(physical.skeleton, maxf(0.05, p_blend_sec))
			physical.release(false)
			tree.active = true
			playback.start(state,true)
			recover_hit.clear()
		else:
			velocity = physical.anchor.linear_velocity
			var rec_yaw: float = last_pose_match_yaw if is_finite(last_pose_match_yaw) else physical.compute_recovery_yaw()
			if is_finite(rec_yaw):
				rotation.y = rec_yaw
				heading = rec_yaw
			if recover_hit:
				global_position = recover_hit.position+Vector3.UP*0.001
				velocity = Vector3.ZERO
			elif mode != "fall" and is_instance_valid(physical.anchor):
				var down_len := float(physical.source.get("offset", 0.95)) + 0.35
				var ghit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(physical.anchor.global_position, physical.anchor.global_position - Vector3.UP * down_len, 1))
				if not ghit.is_empty():
					global_position = Vector3(global_position.x, float(ghit.position.y) + 0.001, global_position.z)
				if mode in ["motion", "once"]:
					velocity = Vector3.ZERO
			if is_instance_valid(physical.skeleton):
				physical.sync()
			if is_instance_valid(modifier) and modifier.has_method("begin_pose_blend") and is_instance_valid(physical.skeleton):
				var blend_sec := float(graph.nodes[state].get("generator", {}).get("params", {}).get("blend_sec", 0.30))
				modifier.begin_pose_blend(physical.skeleton, blend_sec)
			physical.release()
			tree.active = true
			playback.start(state,true)
			recover_hit.clear()
		rag = false
		rag_partial = false
		rag_full = false
	if entering:
		var h_vel_e := Vector3(velocity.x, 0.0, velocity.z)
		action_dir = h_vel_e.normalized() if (mode == "roll" and not moving and h_vel_e.length() > 1.0) else forward
		if mode=="launch": velocity.y = props.launch
		elif jump and not physics_asset and not props: velocity.y = jump_velocity
		if mode=="ragdoll":
			if rag and next_root != physical.physics_root:
				if rag_partial:
					physical.sync_partial()
				else:
					physical.sync()
				physical.release(false)
				rag = false
			if not rag:
				tree.active = (next_root != "")
				physical.start(velocity,props)
				rag = not physical.bodies.is_empty()
				rag_partial = rag and physical.is_partial()
				rag_full = rag and not rag_partial
				if rag_full:
					# NM spec 7.2: full-ragdoll entry adds the state's EntrySpeed (UE cm/s, actor +Y) to every body.
					NmStack.apply_entry_speed(physical.bodies,float(graph.nodes[state].get("entry_speed",0.0)),global_basis)
			else:
				physical.apply_state_settings(props)
	_update_graph_parameters(dt, axis)
	if mode=="ragdoll":
		physical.step_combat_forces(dt)
		var r_ctrls = props.get("ragdoll_controls", [])
		var has_ctrls: bool = (r_ctrls is Array and not r_ctrls.is_empty())
		if rag_partial:
			if has_ctrls:
				var p_targets: Dictionary = physical.anim_targets if not physical.anim_targets.is_empty() else physical.capture_animated_targets_from_skeleton()
				var p_blend := float(choice.get("blend", 0.05)) if choice is Dictionary else 0.05
				physical.apply_ragdoll_controls(dt, p_targets, r_ctrls, state_time, maxf(0.02, p_blend))
			# Per OVDR MotionRuntime.cpp:1168: full-body NM modifiers do not execute on partial-body states.
		else:
			velocity = physical.anchor.linear_velocity
			var ctrl_ran := 0
			if has_ctrls:
				var clip_anim: Animation = $AnimationPlayer.get_animation(state) if $AnimationPlayer.has_animation(state) else null
				var f_targets: Dictionary = physical.capture_clip_target_poses(clip_anim, state_time, physical.anchor.global_transform) if clip_anim != null else physical.capture_rest_target_poses(global_transform)
				var f_blend := float(choice.get("blend", 0.05)) if choice is Dictionary else 0.05
				ctrl_ran = physical.apply_ragdoll_controls(dt, f_targets, r_ctrls, state_time, maxf(0.02, f_blend))
			# NM spec 7.3: torques go in before the physics step that follows this callback.
			var nm_ran := 0
			if not nm_stack.is_empty(): nm_ran = nm_stack.before_physics(dt,nm_context())
			if physical.drive_enabled and nm_ran == 0 and ctrl_ran == 0:
				physical.apply_powered_drive(dt, physical.capture_rest_target_poses(global_transform), float(props.get("drive", 1.0)), true)
	elif _dock_active and has_dock_target:
		_step_docking_warp(length_sec)
		orbit = rotation.y
		heading = rotation.y
		velocity = Vector3.ZERO
	elif mode=="hang":
		velocity = Vector3.ZERO
	elif mode=="custom":
		pass
	elif mode=="climb":
		var duration: float = $AnimationPlayer.get_animation(state).length
		var t := minf(1.0,(state_time+dt)/duration)
		var next := climb_from.lerp(climb_to,smoothstep(0.55,1,t))
		next.y = lerpf(climb_from.y,climb_to.y,smoothstep(0.05,0.55,t))
		move_and_collide(next-global_position)
		velocity = Vector3.ZERO
	else:
		if mode=="roll": heading = atan2(-action_dir.x,-action_dir.z)
		elif mode=="recover": heading = rotation.y
		elif strafe: heading = orbit
		elif moving: heading = atan2(-dir.x,-dir.z)
		else: heading = rotation.y
		rotation.y = lerp_angle(rotation.y,heading,1.0-exp(-dt*15))
		if mode not in ["launch","fall"]:
			var speed: float = props.get("speed",(walk_speed if slow else run_speed) if moving else 0.0)
			var target := (action_dir if mode=="roll" else dir)*speed
			velocity.x = move_toward(velocity.x,target.x,dt*float(options.accel))
			velocity.z = move_toward(velocity.z,target.z,dt*float(options.accel))
		# UE PhysFalling은 틱의 시작과 끝 속도 평균으로 변위를 적분한다.
		var prev_xf: Transform3D = global_transform
		var was_floor: bool = is_on_floor()
		var pre_vel: Vector3 = velocity
		var final_y: float = velocity.y-accel*dt
		velocity.y = (velocity.y+final_y)*0.5
		move_and_slide()
		if was_floor and mode not in ["launch","fall"]:
			var desired_horiz: Vector3 = Vector3(pre_vel.x, 0.0, pre_vel.z) * dt
			var actual_horiz: Vector3 = Vector3(global_position.x - prev_xf.origin.x, 0.0, global_position.z - prev_xf.origin.z)
			if desired_horiz.length() > 0.005 and actual_horiz.length() < desired_horiz.length() * 0.65:
				if _try_stair_step(prev_xf, desired_horiz):
					velocity.x = pre_vel.x
					velocity.z = pre_vel.z
					velocity.y = 0.0
		if not is_on_floor() and not is_on_ceiling(): velocity.y = final_y
	if mode in ["ragdoll", "climb", "recover", "hang", "custom"] or _dock_active or not advanced:
		_stair_step_visual_offset = 0.0
	else:
		_stair_step_visual_offset = lerpf(_stair_step_visual_offset, 0.0, 1.0 - exp(-dt * 16.0))
		if absf(_stair_step_visual_offset) < 0.001:
			_stair_step_visual_offset = 0.0
	$Model.position.y = _base_model_y + _stair_step_visual_offset
	if trace_enabled:
		last_result = [tick,graph,before,facts,state,choice.get("id",""),inputs.keys(),origin,position,state_time,weights,modifier.contacts if modifier else NO_CONTACTS,get_position_delta().length(),fallback]
		if trace.size()<600: trace.append(last_result)
		else:
			trace[trace_head] = last_result
			trace_head = (trace_head+1)%600
	origin = ""
	if active_camera_shake > 0.0:
		active_camera_shake = maxf(0.0, active_camera_shake - dt * 2.8)
	if float(active_particle_burst.get("ttl", 0.0)) > 0.0:
		active_particle_burst.ttl = maxf(0.0, float(active_particle_burst.ttl) - dt)
	update_camera(dt)
	if is_instance_valid(hud) and hud.visible:
		hud.get_node("State").text = "%s     %.1f m/s    ·    %s\n%s"%[graph.nodes[state].name,Vector2(velocity.x,velocity.z).length(),"조준" if aiming else "시점" if face_view else "이동",hud_hints]

func update_camera(delta: float):
	if suppress_camera or external_camera_override:
		return
	if not advanced or options.is_empty():
		super.update_camera(delta)
		return
	var camera: Camera3D = get_parent().get_node("FollowCamera")
	var pivot := global_position+Vector3.UP*(1.07 if crouched else 1.62 if first_person else 1.32)
	if not physical.bodies.is_empty() and not physical.is_partial(): pivot = physical.anchor.global_position+Vector3.UP*0.45
	camera.fov = options.first_fov if first_person else options.fov
	var back := Vector3(0,sin(elevation),cos(elevation)).rotated(Vector3.UP,orbit)
	var offset := Vector3.RIGHT.rotated(Vector3.UP,orbit)*shoulder*float(options.shoulder)
	var desired := pivot if first_person else pivot+offset+back*(float(options.zoom) if actions.has("aim") else distance)
	if not first_person:
		var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(pivot,desired,1,[get_rid()]))
		if hit: desired = hit.position+hit.normal*0.12
	camera.global_position = camera.global_position.lerp(desired,1.0-exp(-delta*18))
	if active_camera_shake > 0.005:
		camera.global_position += Vector3(sin(float(tick) * 1.6), cos(float(tick) * 2.0), 0.0) * minf(active_camera_shake, 1.0) * 0.06
	camera.look_at(camera.global_position-back,Vector3.UP)
