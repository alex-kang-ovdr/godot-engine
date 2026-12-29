extends "res://demo/cutting_lab.gd"

var pending := ""
var _first_draw := -1
var _installing := false
var graph_return_mode := -1
var editor_view := 0
const VIEW_CYCLE := [0, 1, 3, 2]
# Only the active character is stepped by CuttingLab. Its scene root also
# owns detached pieces, which are siblings of the actor in stage space.
const ROLE_FIELDS := [
	"actor", "idle", "dynamics", "suit", "tie", "hair_cut", "hair_pull",
	"pull", "pressure", "water", "model_lod", "sim_graphs", "links", "elapsed"
]
var _parked := {}
var _stage: Node3D
var state_time := 0.0
var last_hair_wet := 0.0
var last_wet:=0.0
var last_depth:=0.0
var bridge
var live_input = preload("res://demo/cutting_mobile/live_input.gd").new()
var live_tool := ""
var _cut_draw_held := false
var _blade_fx_ms := 0
var _cut_gpu_wait := false

# Physics may advance several times between WebGL submissions. Only the
# final pose needs CPU frame rotations and a texture upload.
var _surface_pending := false

func _request_surface_pose() -> void:
	_surface_pending = true

func _flush_surface_pose() -> void:
	if not _surface_pending: return
	_surface_pending = false
	if dynamics and dynamics.direct_surface:
		_upload_surface_pose()

func _cut_submitted() -> void:
	bridge.cutSubmitted()
	_cut_gpu_wait = true

# Reuse the last presented frame while the local blade holds the pose.
# Also release the hold if the gesture ends outside the input handler.
func _physics_process(dt: float) -> void:
	if _installing or _first_draw >= 0: return
	super._physics_process(dt)

func _resume_cut_draw() -> void:
	if _cut_gpu_wait:
		bridge.cutPending(true)
		_cut_gpu_wait = false
		RenderingServer.render_loop_enabled = true
	if _cut_draw_held:
		RenderingServer.render_loop_enabled = true
		_cut_draw_held = false

func _exit_tree() -> void:
	if RenderingServer.frame_post_draw.is_connected(_cut_submitted):
		RenderingServer.frame_post_draw.disconnect(_cut_submitted)
	_resume_cut_draw()

func owns_remote(tool: String) -> bool:
	return live_input.owners.has(tool)

func _live_view() -> Array:
	return [get_viewport().get_visible_rect().size.aspect(), yaw, pitch, height, camera.size, turntable.rotation.y]

func _gesture(phase: String, x := 0.0, y := 0.0) -> void:
	if live_tool.is_empty(): return
	bridge.gesture(phase, live_tool, x, y, JSON.stringify(_live_view()))
	if phase in ["up", "cancel"]: live_tool = ""

func cancel() -> void:
	if bridge and _slow_cut: bridge.clearBlade()
	_resume_cut_draw()
	_gesture("cancel")
	super.cancel()
var saved_walk: Variant

func _ready() -> void:
	bridge = JavaScriptBridge.get_interface("CutBridge")
	role = bridge.initialRole
	if bridge.contactMode in ["legacy", "history", "edge1", "edge", "triangle"]:
		contact_mode = bridge.contactMode
	super._ready()
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	hud.hide()
	# Input can resume rendering in the middle of a tick. Track that first
	# submission as well as the frames for which drawing was already enabled.
	RenderingServer.frame_post_draw.connect(_cut_submitted)
	get_viewport().size_changed.connect(_resume_cut_draw)
	set_process_unhandled_input(false)
	Engine.max_fps = 60
	# Bound catch-up after driver stalls without changing the fixed timestep.
	Engine.max_physics_steps_per_frame = 3
	get_viewport().size_changed.connect(_limit_render_pixels)
	_limit_render_pixels()

func _limit_render_pixels() -> void:
	var vp := get_viewport()
	var size := vp.get_visible_rect().size
	# Limit high-DPI shading cost without resizing input or HTML controls.
	vp.scaling_3d_scale = clampf(sqrt(640000.0 / maxf(1.0, size.x * size.y)), 0.5, 1.0)

# DEV_ONLY_BEGIN
var _experiment: Node2D
var _experiment_host: SubViewportContainer
var _experiment_drag := Vector2.INF

func _chest38(patch: Dictionary) -> void:
	if not patch.get("active",true):
		if _experiment_host:
			_experiment_host.queue_free()
			_experiment_host = null
			_experiment = null
			_experiment_drag = Vector2.INF
			_stage.show()
			set_physics_process(true)
		return
	if role!="eve": return
	if not _experiment:
		cancel()
		_experiment_host = SubViewportContainer.new()
		_experiment_host.stretch = true
		_experiment_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_experiment_host)
		_experiment_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var viewport := SubViewport.new()
		viewport.own_world_3d = true
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_experiment_host.add_child(viewport)
		_experiment = preload("res://demo/chest38_lab.tscn").instantiate()
		_experiment.embedded = true
		viewport.add_child(_experiment)
		if not _experiment.ready_to_run:
			_chest38({"active":false})
			return
		_stage.hide()
		set_physics_process(false)
	_experiment.configure(patch)

func _experiment_input(e: Array) -> void:
	match e[0]:
		"down": _experiment_drag = Vector2(e[1],e[2])
		"move":
			if _experiment_drag != Vector2.INF:
				var p := Vector2(e[1],e[2])
				var delta := p-_experiment_drag
				_experiment.yaw -= delta.x*4.0
				_experiment.pitch = clampf(_experiment.pitch+delta.y*3.0,-1.4,1.4)
				_experiment_drag = p
		"up","cancel": _experiment_drag = Vector2.INF
		"orbit": _experiment.camera.size = clampf(_experiment.camera.size*float(e[3]),0.16,1.0)

var _walk_camera := []
var _walk_region := 0

func _preview_region(part: int, cover: float) -> void:
	if role == "shogun": return
	for mat in [suit._material,suit.lace]:
		if mat: mat.set_shader_parameter("landing_preview",part)
	if part and _walk_camera.is_empty():
		_walk_camera = [yaw,pitch,height,span]
		yaw = turntable.rotation.y + PI
		pitch = 0.0
		span = 0.92
		height = 0.90 - span * clampf(cover,0.0,0.8) * 0.5
		update_camera()
	elif not part and not _walk_camera.is_empty():
		yaw = _walk_camera[0]
		pitch = _walk_camera[1]
		height = _walk_camera[2]
		span = _walk_camera[3]
		_walk_camera.clear()
		update_camera()
	_walk_region = part
# DEV_ONLY_END

func _park_actor() -> void:
	if role == "shogun" and actor and actor.chest_cloth: actor.chest_cloth.set_preview(false)
	_flush_surface_pose()
	# DEV_ONLY_BEGIN
	if _walk_region: _preview_region(0,0.0)
	# DEV_ONLY_END
	landing.reset(suit)
	_stage.hide()
	_stage.process_mode = Node.PROCESS_MODE_DISABLED
	var state := {"stage":_stage, "lod":lod_level, "mode":chest_mode, "mask":soft_mask}
	for field in ROLE_FIELDS:
		state[field] = get(field)
	_parked[role] = state
	chest_debug.hide()
	feedback_time = 0.0

func _resume_actor(id: String) -> void:
	var state: Dictionary = _parked[id]
	_parked.erase(id)
	role = id
	_stage = state.stage
	for field in ROLE_FIELDS:
		set(field, state[field])
	cloth_view.sim_graphs = sim_graphs
	_stage.process_mode = Node.PROCESS_MODE_INHERIT
	_stage.show()
	if role != "shogun": landing.bind_regions(suit)
	chest_profile.reset(chest_mode)
	chest_debug_enabled = false
	actor.basis = Basis(Vector3.UP, turntable.rotation.y)
	if dynamics and (state.lod != lod_level or state.mode != chest_mode or state.mask != soft_mask):
		var target := lod_level
		lod_level = state.lod
		if not _replace_chest(chest_mode, soft_mask, target):
			chest_mode = state.mode
			soft_mask = state.mask
			push_warning("Cached character could not switch LOD")
	set_wind(wind)
	_apply_gravity()
	_apply_cloth_slomo()
	sim_graphs.part_view = editor_view
	sim_graphs.overlay = graph_return_mode >= 0 and editor_view != 0
	_set_view_mode(view_mode)
	update_camera()
	_publish()

func load_actor(id:String) -> void:
	if not pending.is_empty() or (actor and id == role): return
	if actor:
		live_input.clear(self)
		cancel()
	if _parked.has(id):
		_park_actor()
		_resume_actor(id)
		return
	pending = id
	if actor: _publish(true)
	if id == "shogun" and ShogunActor.is_pck_mounted():
		_install(PackedByteArray())
	else:
		bridge.request(id)

func _install(data:PackedByteArray) -> void:
	_installing = true
	if actor:
		_park_actor()
		model_lod = preload("res://scripts/model_lod.gd").new()
		sim_graphs = preload("res://scripts/sim_graphs.gd").new()
	_stage = Node3D.new()
	add_child(_stage)
	role = pending
	pending = ""
	_stage.hide()
	# Yield between transfer, unpacking and setup. Never step a half-bound rig.
	await get_tree().process_frame
	if role == "shogun":
		bridge.preparing()
		if not ShogunActor.mount_pck(data):
			bridge.fail("쇼군 캐릭터 파일을 열 수 없습니다.")
			return
		data = PackedByteArray()
		await get_tree().process_frame
		actor = ShogunActor.new()
		_stage.add_child(actor)
		if not actor.load_shogun():
			bridge.fail("쇼군 캐릭터 파일을 열 수 없습니다.")
			return
	else:
		saved_walk = JSON.parse_string(bridge.loadWalk())
		if bridge.locked and saved_walk is Dictionary:
			if landing.apply_profile(saved_walk): walk_secondary_enabled = landing.parts != 0
		actor = Avatar.new()
		actor.numbered_tail = true
		_stage.add_child(actor)
		if not actor.load_skin_from_buffer(role,data) or not actor.hair:
			bridge.fail("캐릭터 파일을 열 수 없습니다.")
			return
		data = PackedByteArray()
	await get_tree().process_frame
	_first_draw = Engine.get_frames_drawn()
	_stage.show()
	_finish_actor()
	# Warm the damage shader and waist overlay together. Zero-radius bounds
	# skip every hit without committing a stroke or changing the visible pose.
	if suit.count == 0: suit._upload(suit._paths,suit._bounds,1)
	sim_graphs.restore(self, bridge.loadGraphs(role))
	# DEV_ONLY_BEGIN
	if graph_return_mode >= 0 and editor_view != 0:
		sim_graphs.part_view = editor_view
		sim_graphs.overlay = true
		_set_view_mode(1)
	# DEV_ONLY_END
	_installing = false

func _segment_feedback(a: Vector2, b: Vector2, final: bool) -> void:
	var size := get_viewport().get_visible_rect().size
	var from := a / size
	var to := b / size
	bridge.slowSegment(from.x,from.y,to.x,to.y,final)
	if not final and not live_tool.is_empty():
		var active_tool := live_tool
		_gesture("up",to.x,to.y)
		live_tool = active_tool
		_gesture("down",to.x,to.y)

func stroke_at(tool: String, cam: Camera3D, first: Vector2, last: Vector2, gesture := {}) -> bool:
	if tool != "hair": return super.stroke_at(tool,cam,first,last,gesture)
	if tie.available: tie.stroke(cam,first,last)
	if not hair_cut.stroke_finished.is_connected(_on_cut_finished):
		hair_cut.stroke_finished.connect(_on_cut_finished)
	hair_cut.enqueue_stroke(cam,first,last,_blade_fx_ms,gesture)
	return true

func _on_cut_finished(hit: bool) -> void:
	if hit:
		_damage_changed()

func update_camera() -> void:
	super.update_camera()
	camera.h_offset = 0.0
	var aspect := get_viewport().get_visible_rect().size.aspect()
	if aspect < 1.0: camera.size = maxf(span,0.128/aspect)

func _damage_changed() -> void:
	if pending.is_empty(): _publish()

# DEV_ONLY_BEGIN
# Sum the latest solver step times only for the selected part.
func _graph_metrics() -> Dictionary:
	var parts := []
	var selected: String = sim_graphs.part
	var metrics := {}
	if role == "shogun":
		for panel in actor.armor.panels:
			if selected in ["all",panel.kind]: parts.append(panel.cloth)
		if selected in ["all", "chest"] and actor.chest_cloth:
			if selected == "chest":
				metrics["active_particles"] = actor.chest_cloth.active_count()
				metrics["fitting"] = actor.chest_cloth.dressing
				metrics["held_links"] = actor.chest_cloth.held_count
				if actor.chest_cloth.dressing: parts.append(actor.chest_cloth.layer_fit)
				var peak_delta := 0.0
				for delta in actor.chest_cloth.deltas:
					peak_delta = maxf(peak_delta, delta.length())
				metrics["peak_mm"] = peak_delta * 1000.0
			for side in 2:
				if actor.chest_cloth.awake[side]: parts.append(actor.chest_cloth.patches[side])
	else:
		if selected in ["all","hair","fringe"]:
			for ribbon in actor.hair.ten.ribbons:
				if sim_graphs.hair_part(ribbon.zone,actor.hair.Zone.FRONT_BANG,selected):
					parts.append(ribbon.cloth)
		if selected in ["all","tie"] and tie.available and tie.ten: parts.append(tie.ten)
		if selected in ["all","chest"] and dynamics and dynamics.surface_active: parts.append_array(dynamics.patches)
	var elapsed_ns := 0
	for cloth in parts:
		if cloth and cloth.solver:
			elapsed_ns += int(cloth.solver.read_last_advance_ns())
	metrics["ns"] = elapsed_ns
	return metrics
# DEV_ONLY_END

func _publish(busy: bool = false) -> void:
	if _first_draw >= 0: return
	var is_shogun := role == "shogun"
	var link_val: int = actor.link_count() if is_shogun else actor.hair.link_count()
	var idle_name: String = actor.current_clip_name() if is_shogun else idle.clip_name
	var hanging_val: int = hair_cut.hanging_flaps.size() + (1 if (tie != null and tie.partial_row > 0) else 0)
	var payload := {"role":role,"tool":"camera" if camera_mode else TOOLS[tool_id],
		"fringe":tool_id==1 and role=="eve" and cos(yaw-turntable.rotation.y)>0.8,
		"pressing":pressure.held,"depth":pressure.depth,"hair_wet":water.hair_wet.wet,"wet":water.wet,"pulling":not pull_target().is_empty(),"grab":pull_target(),"cuts":suit.count+tie.count,"links":link_val,
		"hanging":hanging_val,"armor_hit":suit.last_hit_armor,
		"idle":idle_name,"wind":wind,"turn":turntable.rotation_degrees.y,"spin":spin,"yaw":gizmo_value("yaw"),"pitch":rad_to_deg(pitch),"height":height,"span":span,"light":light_yaw,"backlight":backlight,
		"total":links,"paused":paused,"busy":busy}
	payload["view_mode"] = view_mode
	payload["model_id"] = str(actor.get_instance_id())
	# DEV_ONLY_BEGIN
	if role != "shogun" and (graph_return_mode >= 0 or view_mode in [1,2]) and dynamics and sim_graphs.labels.has("chest"):
		payload["bone_options"] = dynamics.bone_options
	payload["graph_editing"] = graph_return_mode >= 0
	if role == "shogun" and actor.chest_cloth: payload["armor_preview"] = actor.chest_cloth.preview
	payload["part_view"] = editor_view
	if graph_return_mode >= 0 and not busy:
		if role == "shogun" and sim_graphs.part == "chest" and actor.chest_cloth:
			payload["layered"] = actor.chest_cloth.layer_status()
			payload["bone_options"] = actor.chest_cloth.bone_options
		payload["contact_graph"] = sim_graphs.contact_graph(self,sim_graphs.part)
		payload["contact_bone"] = contact_bone
		if role != "shogun": payload["contact_ids"] = chest_debug._selected
	if graph_return_mode >= 0 and not busy:
		payload.merge({"graph_metrics":_graph_metrics(), "ez_graphs":sim_graphs.editor_graphs(self), "graph_labels":sim_graphs.labels, "graph_dirty":sim_graphs.dirty,
			"graph_revision":sim_graphs.revision, "active_graph":sim_graphs.active, "graph_part":sim_graphs.part})
		var virtual_modes := {}
		for id in sim_graphs.labels: virtual_modes[id] = sim_graphs.effective_virtual_collision_mode(self,id)
		payload.virtual_collision_effective = virtual_modes
	payload["constraint_mode"] = constraint_mode
	payload["graph_overlay"] = sim_graphs.active if sim_graphs.overlay else ""
	payload["range_count"] = cloth_view.range_count
	# DEV_ONLY_END
	payload["lod"] = lod_level if supports_lod() else -1
	payload["model_triangles"] = model_lod.triangles if role != "shogun" else 0
	payload["chest_particles"] = dynamics.surface_rest.size() if dynamics else 0
	payload["contact_mode"] = contact_mode
	payload["gravity_dir"] = gravity_dir
	payload["gravity_scale"] = gravity_scale
	payload["speed"] = playback_rate
	payload["cloth_slomo"] = cloth_slomo
	payload["chest_mode"] = chest_mode
	# DEV_ONLY_BEGIN
	payload["chest38"] = _experiment.settings() if _experiment else {"active":false}
	# DEV_ONLY_END
	# DEV_ONLY_BEGIN
	if dynamics and role in ["eve", "tachy"] and chest_mode == "D":
		var stats: Dictionary = dynamics.soft_stats()
		payload["soft_stats"] = stats
		payload["soft_mask"] = stats.get("mask", 0)
		payload["chest_step_us"] = dynamics.last_step_us
		payload["chest_frame"] = chest_profile.live.report()
	# DEV_ONLY_END
	# 이브·타키·쇼군 모두 현재 모션 라벨과 인덱스를 웹 UI로 동기화한다.
	payload["tieEz"] = role == "eve" and tie.ten != null
	payload["hairEz"] = role != "shogun" and actor.hair.ten != null
	payload["motion"] = actor.clip_label() if is_shogun else (idle.clip_label() if idle else "대기")
	# DEV_ONLY_BEGIN
	payload["walk_secondary_enabled"] = walk_secondary_enabled
	payload["walk_region_view"] = _walk_region
	payload["walk_params"] = landing.parameters()
	payload["walk_thigh_params"] = landing.parameters(1)
	payload["walk_parts"] = landing.parts if walk_secondary_enabled else 0
	if not bridge.locked and saved_walk is Dictionary: payload["saved_walk"] = saved_walk
	# DEV_ONLY_END
	payload["clip"] = actor.clip_index if is_shogun else (idle.clip_index if idle else 0)
	if is_shogun:
		payload["collider"] = actor.show_colliders
		payload["col_stats"] = actor.last_col_stats
		payload["layered_inv"] = actor.last_layered_inv()
	if bridge.locked: payload["live_view"] = _live_view()
	bridge.state(JSON.stringify(payload))

func _process(_dt:float) -> void:
	# A fast release can reuse the last pose for just the release tick.
	# Never wait on the cut job to restore rendering.
	if _cut_draw_held and not dragging: _resume_cut_draw()
	_process_input(_dt)
	if RenderingServer.render_loop_enabled and not _installing:
		_flush_surface_pose()

func _process_input(_dt:float) -> void:
	if _cut_gpu_wait:
		_cut_gpu_wait = bridge.cutPending(false)
		RenderingServer.render_loop_enabled = not _cut_gpu_wait
	if _installing: return
	if not pending.is_empty():
		if bridge.ready:
			var data:PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(bridge.take())
			_install(data)
		return
	if not actor or not suit: return
	# Do not unlock input until the first character draw and a subsequent engine tick.
	if _first_draw >= 0:
		if _cut_gpu_wait or Engine.get_frames_drawn() <= _first_draw: return
		_first_draw = -1
		if suit.count == 0: suit._upload(suit._paths,suit._bounds,0)
		_publish()
	state_time+=_dt
	if state_time>=0.14 and (sim_graphs.overlay or (role == "shogun" and graph_return_mode >= 0) or role != "shogun" or last_depth!=pressure.depth or last_wet!=water.wet or last_hair_wet!=water.hair_wet.wet or (spin!=0 and not paused)):
		last_depth=pressure.depth
		last_hair_wet=water.hair_wet.wet
		last_wet=water.wet
		state_time=0.0
		_publish()
	if not bridge.events: return
	var events: Array = JSON.parse_string(bridge.drain())
	for e in events:
		if not pending.is_empty(): break
		if e[0] not in ["move","up"]: _resume_cut_draw()
		# DEV_ONLY_BEGIN
		if e[0]=="chest38" and e.size()==2 and e[1] is Dictionary:
			_chest38(e[1])
			_publish()
			continue
		if _experiment:
			_experiment_input(e)
			continue
		# DEV_ONLY_END
		match e[0]:
			"view_mode":
				editor_view = 0
				sim_graphs.overlay = false
				var next_view := int(VIEW_CYCLE[(VIEW_CYCLE.find(view_mode)+1) % VIEW_CYCLE.size()])
				if graph_return_mode >= 0: graph_return_mode = next_view
				_set_view_mode(next_view)
				_publish()
			# DEV_ONLY_BEGIN
			"layer_build","layer_tune","layer_preview","layer_reset","layer_mode":
				if graph_return_mode < 0 or role != "shogun" or not actor.chest_cloth or sim_graphs.part != "chest": continue
				if e.size()!=2 or not e[1] is Dictionary: continue
				var ctl = actor.chest_cloth
				var data: Dictionary = e[1]
				match e[0]:
					"layer_build":
						if typeof(data.get("distance")) in [TYPE_INT,TYPE_FLOAT] and data.get("fallback") is bool:
							ctl.rebuild_layered(data.distance,data.fallback)
					"layer_tune":
						if typeof(data.get("gap")) in [TYPE_INT,TYPE_FLOAT] and typeof(data.get("strength")) in [TYPE_INT,TYPE_FLOAT]:
							ctl.tune_layered(data.gap,data.strength)
					"layer_reset":
						if ctl.rebuild_layered(100.0,true):
							ctl.set_layer_sleep(true)
							ctl.tune_layered(3.0,0.18)
					"layer_preview":
						var mask := int(data.get("mask",-1))
						if mask>=0 and mask<=4095: ctl.set_preview(mask!=0,mask)
					"layer_mode":
						if data.get("sleep") is bool: ctl.set_layer_sleep(data.sleep)
				_publish()
			"layer_fit":
				if graph_return_mode >= 0 and role == "shogun" and actor.chest_cloth and sim_graphs.part == "chest":
					var panels = actor.chest_cloth
					if not panels.missing and not panels.dressing:
						if panels.preview: panels.set_preview(false)
						else: panels.start_dressing()
					_publish()
			"armor_preview":
				if graph_return_mode >= 0 and role == "shogun" and actor.chest_cloth and sim_graphs.part == "chest":
					actor.chest_cloth.set_preview(not actor.chest_cloth.preview)
					_publish()
			"graph_view":
				if graph_return_mode < 0: continue
				var cycle := [1,3,0] if role == "shogun" else [1,3,2,0]
				editor_view = cycle[(cycle.find(editor_view)+1) % cycle.size()]
				sim_graphs.part_view = editor_view
				sim_graphs.overlay = editor_view != 0
				_set_view_mode(1 if sim_graphs.overlay else graph_return_mode)
				_publish()
			"graph_open", "graph_close":
				if e[0] == "graph_open":
					if graph_return_mode >= 0: continue
					graph_return_mode = view_mode
					editor_view = 0
				else:
					if sim_graphs.overlay and graph_return_mode >= 0:
						sim_graphs.overlay = false
						_set_view_mode(graph_return_mode)
					if role == "shogun" and actor.chest_cloth: actor.chest_cloth.set_preview(false)
					graph_return_mode = -1
					editor_view = 0
					contact_bone = false
				_publish()
			# DEV_ONLY_END
			"lod":
				gizmo(e[0])
				_publish()
			# DEV_ONLY_BEGIN
			"contact_tab":
				if graph_return_mode >= 0:
					contact_bone = e[1] == "bone" and sim_graphs.part == "chest"
					if editor_view == 3: _focus_contacts(true)
					_publish()
			"contact_toggle":
				if graph_return_mode >= 0 and editor_view == 3 and e.size() == 3:
					toggle_contact(Vector2(e[1],e[2])*get_viewport().get_visible_rect().size)
					_publish()
			"contact_graph":
				if graph_return_mode >= 0 and e[1] is Dictionary and e[1].get("part") == sim_graphs.part:
					var msg: Dictionary = e[1].duplicate()
					var target = msg.get("part")
					msg.erase("part")
					if sim_graphs.change(self,"contact_graph",{"part":target,"contact":msg}) and editor_view == 3:
						_focus_contacts(true)
					_publish()
			"bone_tune":
				if (graph_return_mode >= 0 or view_mode in [1,2]) and e.size() == 2 and e[1] is Dictionary:
					var values: Dictionary = sim_graphs.bone_overrides.duplicate() if not e[1].is_empty() else {}
					values.merge(e[1],true)
					if not sim_graphs.tune_bones(self,values): push_warning("Invalid bone settings")
					if editor_view == 3: _focus_contacts(true)
					_publish()
			"ez_curve_save":
				if graph_return_mode >= 0 or (view_mode == 2 and sim_graphs.labels.has("chest")):
					bridge.saveGraphs(role, sim_graphs.profile_json(), sim_graphs.revision)
			"graph_saved":
				if e[1] == role and int(e[2]) == sim_graphs.revision:
					sim_graphs.mark_saved()
					_publish()
			"ez_standard_iterations_set", "ez_volume_iterations_set", "ez_stretch_iterations_set", "ez_bend_iterations_set", "ez_ref_iterations_set", "ez_curve_select", "ez_curve_set", "ez_curve_reset", "ez_wind_scale_set", "ez_fixed_pct_set", "ez_fixed_cm_set", "ez_standard_set", "ez_stretch_set", "ez_min_normal_set", "ez_min_cm_set", "ez_bend_angle_set","ez_virtual_collision_mode_set","ez_ref_enabled_set","ez_use_rest_pos_set","ez_standard_enabled_set","ez_stretch_enabled_set","ez_bend_enabled_set","ez_volume_enabled_set","ez_volume_set":
				if graph_return_mode >= 0 and e.size() == 2 and e[1] is Dictionary:
					if role == "shogun" and actor.chest_cloth and e[1].get("part") != "chest":
						actor.chest_cloth.set_preview(false)
					if sim_graphs.change(self, e[0], e[1]) and sim_graphs.overlay:
						_set_view_mode(view_mode)
					_publish()
			# DEV_ONLY_END
			"wind_params":
				set_wind(e[1])
				_publish()
			"speed", "cloth_slomo", "gravity_dir", "gravity_scale":
				gizmo(e[0], float(e[1]))
				_publish()
			# DEV_ONLY_BEGIN
			"soft_mask", "soft_toggle":
				var mask := int(e[1])
				if e[0] == "soft_toggle":
					mask = soft_mask ^ mask
				if not set_soft_mask(mask):
					push_warning("EzCloth soft body settings rejected")
				_publish()
			"walk_region_view":
				_preview_region(int(e[1]),float(e[2]))
				_publish()
			"walk_settings":
				if role in ["eve","tachy"] and e.size() == 2 and e[1] is Dictionary and landing.apply_profile(e[1]):
					landing.bind_regions(suit)
					if walk_secondary_enabled != (landing.parts != 0):
						walk_secondary_enabled = landing.parts != 0
					_publish()
			"walk_preview":
				if role in ["eve", "tachy"] and landing.parts != 0:
					walk_secondary_enabled = true
					paused = false
					if idle.clip_index != Idle.WALK:
						cancel()
						chest_profile.reset(chest_mode)
						idle.set_clip(Idle.WALK)
						elapsed = 0.0
						pose()
					_publish()
			# DEV_ONLY_END
			"eve","tachy","shogun":
				if role!=e[0]: load_actor(e[0])
			"peer":
				live_input.receive(self,e)
				if e[2] != "move": _publish()
			"down","move","up":
				var p := Vector2(e[1],e[2])*get_viewport().get_visible_rect().size
				if e[0]=="down":
					if owns_remote(TOOLS[tool_id]): continue
					begin_press(p)
					if dragging and tool_id in [0,1] and not hair_cut._running and live_input.owners.is_empty() \
							and water.wet == 0.0 and water.mesh.visible_instance_count == 0 and not pull.active:
						if RenderingServer.render_loop_enabled:
							RenderingServer.render_loop_enabled = false
							_cut_draw_held = true
					if bridge.locked and not camera_mode and not turntable.pointer_claimed:
						live_tool = "hair" if tool_id == 2 else TOOLS[tool_id]
						_gesture("down",e[1],e[2])
					if tool_id in [3,5]: _publish()
				elif e[0]=="move":
					_gesture("move",e[1],e[2])
					if tool_id == 0 and _cut_draw_held: _resume_cut_draw()
					move_press(p, int(e[3]) if e.size() > 3 else -1)
					if dragging and _slow_cut and start != p:
						if _cut_draw_held: _resume_cut_draw()
						var origin := start / get_viewport().get_visible_rect().size
						bridge.bladeGuide(origin.x,origin.y,e[1],e[2])
				else:
					_gesture("up",e[1],e[2])
					if not owns_remote("pull") and pull.held: pull.move(p)
					release_press()
					if _slow_cut: bridge.clearBlade()
					if dragging and not _slow_cut and tool_id == 1 and e.size() > 3 and not hair_cut._running:
						var origin := start / get_viewport().get_visible_rect().size
						_blade_fx_ms = int(bridge.bladeRelease(origin.x,origin.y,e[1],e[2],e[3]))
					if _cut_draw_held and _blade_fx_ms == 0: _resume_cut_draw()
					if dragging:
						dragging=false
						tip=p
						finish_stroke()
					_blade_fx_ms = 0
					_publish()
			"orbit":
				cancel()
				turn_drag(Vector2(e[1],e[2]),float(e[3]))
			"cancel":
				cancel()
				_publish()
			_:
				cancel()
				match e[0]:
					"suit","hair","pull","water","press":
						camera_mode=false
						choose_tool(TOOLS.find(e[0]))
					"cut","tie":
						camera_mode=false
						choose_tool(1)
					"camera": camera_mode=true
					"fringe":
						camera_mode=false
						toggle_fringe()
					"home","full": gizmo(e[0])
					"motion": gizmo("motion")
					"turn","light","backlight","yaw","azimuth","strength","spin": gizmo(e[0],e[1])
				_publish()
