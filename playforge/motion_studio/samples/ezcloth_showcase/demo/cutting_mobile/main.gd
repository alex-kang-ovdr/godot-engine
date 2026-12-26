extends "res://demo/cutting_lab.gd"

var pending := ""
var _cached_install_wait := 0
var state_time := 0.0
var last_hair_wet := 0.0
var last_wet:=0.0
var last_depth:=0.0
var bridge

func _ready() -> void:
	bridge = JavaScriptBridge.get_interface("CutBridge")
	role = bridge.initialRole
	if bridge.contactMode in ["legacy", "history", "edge1", "edge", "triangle"]:
		contact_mode = bridge.contactMode
	super._ready()
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED
	hud.hide()
	set_process_unhandled_input(false)
	Engine.max_fps = 45

func load_actor(id:String) -> void:
	if not pending.is_empty(): return
	if id == "shogun" and ShogunActor.is_pck_mounted():
		# 이미 마운트된 쇼군으로 재전환할 때도 로딩 창이 화면에 그려지도록 2프레임 대기 후 설치한다.
		pending = id
		if actor:
			cancel()
			_publish(true)
		_cached_install_wait = 2
		return
	pending = id
	if actor:
		cancel()
		_publish(true)
	bridge.request(id)

func _install(data:PackedByteArray) -> void:
	if actor:
		if hair_cut: hair_cut.reset()
		actor.free()
	role = pending
	pending = ""
	if role == "shogun":
		# 쇼군 PCK 마운트 후 LayeredSpring + 가죽 로인클로스 액터를 초기화한다.
		actor = ShogunActor.new()
		add_child(actor)
		if not actor.load_shogun(data):
			bridge.fail("쇼군 캐릭터 파일을 열 수 없습니다.")
			set_process(false)
			return
		_finish_actor()
		sim_graphs.restore(self, bridge.loadGraphs(role))
		_publish()
		return
	actor = Avatar.new()
	actor.numbered_tail = true
	add_child(actor)
	if not actor.load_skin_from_buffer(role,data) or not actor.hair:
		bridge.fail("캐릭터 파일을 열 수 없습니다.")
		set_process(false)
		return
	_finish_actor()
	sim_graphs.restore(self, bridge.loadGraphs(role))
	_publish()

func update_camera() -> void:
	super.update_camera()
	camera.h_offset = 0.0
	var aspect := get_viewport().get_visible_rect().size.aspect()
	if aspect < 1.0: camera.size = maxf(span,0.128/aspect)

func _damage_changed() -> void:
	if pending.is_empty(): _publish()

func _publish(busy: bool = false) -> void:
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
	if view_mode in [1,4] and not busy:
		payload.merge({"ez_graphs":sim_graphs.data, "graph_labels":sim_graphs.labels, "graph_dirty":sim_graphs.dirty,
			"graph_revision":sim_graphs.revision, "active_graph":sim_graphs.active, "graph_part":sim_graphs.part})
	payload["constraint_mode"] = constraint_mode
	payload["graph_overlay"] = sim_graphs.active if sim_graphs.overlay else ""
	payload["range_count"] = cloth_view.range_count
	payload["lod"] = lod_level
	payload["model_triangles"] = model_lod.triangles if role != "shogun" else 0
	payload["chest_particles"] = dynamics.surface_rest.size() if dynamics else 0
	payload["contact_mode"] = contact_mode
	payload["gravity_dir"] = gravity_dir
	payload["gravity_scale"] = gravity_scale
	payload["speed"] = playback_rate
	payload["cloth_slomo"] = cloth_slomo
	payload["chest_mode"] = chest_mode
	if dynamics and role in ["eve", "tachy"] and chest_mode == "C":
		var stats: Dictionary = dynamics.soft_stats()
		payload["soft_stats"] = stats
		payload["soft_mask"] = stats.get("mask", 0)
		payload["chest_step_us"] = dynamics.last_step_us
		payload["chest_frame"] = chest_profile.live.report()
	# 이브·타키·쇼군 모두 현재 모션 라벨과 인덱스를 웹 UI로 동기화한다.
	payload["tieEz"] = role == "eve" and tie.ten != null
	payload["hairEz"] = role != "shogun" and actor.hair.ten != null
	payload["motion"] = actor.clip_label() if is_shogun else (idle.clip_label() if idle else "대기")
	payload["clip"] = actor.clip_index if is_shogun else (idle.clip_index if idle else 0)
	if is_shogun:
		payload["collider"] = actor.show_colliders
		payload["col_stats"] = actor.last_col_stats
		payload["layered_inv"] = actor.last_layered_inv()
	bridge.state(JSON.stringify(payload))

func _process(_dt:float) -> void:
	if not pending.is_empty():
		if _cached_install_wait > 0:
			_cached_install_wait -= 1
			if _cached_install_wait == 0:
				_install(PackedByteArray())
			return
		if bridge.ready:
			var data:PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(bridge.take())
			_install(data)
		return
	if not actor or not suit: return
	state_time+=_dt
	if state_time>=0.14 and (role != "shogun" or last_depth!=pressure.depth or last_wet!=water.wet or last_hair_wet!=water.hair_wet.wet or (spin!=0 and not paused)):
		last_depth=pressure.depth
		last_hair_wet=water.hair_wet.wet
		last_wet=water.wet
		state_time=0.0
		_publish()
	if not bridge.events: return
	var events: Array = JSON.parse_string(bridge.drain())
	for e in events:
		if not pending.is_empty(): break
		match e[0]:
			"view_mode", "constraint_mode", "lod":
				gizmo(e[0])
				_publish()
			"ez_curve_save":
				if view_mode in [1,4] and sim_graphs.dirty:
					if bridge.saveGraphs(role, JSON.stringify(sim_graphs.overrides)):
						sim_graphs.mark_saved()
					_publish()
			"ez_curve_select", "ez_curve_set", "ez_curve_reset", "ez_standard_set", "ez_stretch_set":
				if view_mode in [1,4] and e.size() == 2 and e[1] is Dictionary:
					if sim_graphs.change(self, e[0], e[1]):
						constraint_mode = 0
						sim_graphs.overlay = true
						cloth_view.refresh(actor, tie, view_mode, role == "shogun", dynamics, constraint_mode, hair_cut)
					_publish()
			"wind_params":
				set_wind(e[1])
				_publish()
			"speed", "cloth_slomo", "gravity_dir", "gravity_scale":
				gizmo(e[0], float(e[1]))
				_publish()
			"soft_mask", "soft_toggle":
				var mask := int(e[1])
				if e[0] == "soft_toggle":
					mask = soft_mask ^ mask
				if not set_soft_mask(mask):
					push_warning("EzCloth soft body settings rejected")
				_publish()
			"eve","tachy","shogun":
				if role!=e[0]: load_actor(e[0])
			"down","move","up":
				var p := Vector2(e[1],e[2])*get_viewport().get_visible_rect().size
				if e[0]=="down":
					begin_press(p)
					if tool_id in [3,5]: _publish()
				elif e[0]=="move":
					move_press(p)
				else:
					if pull.held: pull.move(p)
					release_press()
					if dragging:
						dragging=false
						tip=p
						finish_stroke()
					_publish()
			"rotate": orbit(Vector2(e[1],e[2]))
			"orbit":
				cancel()
				_orbit(Vector2(e[1],e[2])*get_viewport().get_visible_rect().size,float(e[3]))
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
					"home","full","collider": gizmo(e[0])
					"motion": gizmo("motion")
					"turn","light","backlight","yaw","azimuth","strength","spin": gizmo(e[0],e[1])
				_publish()

func _orbit(delta:Vector2,zoom:float) -> void:
	var size := get_viewport().get_visible_rect().size
	set_turn(turntable.rotation_degrees.y+delta.x/size.x*360.0)
	height = clampf(height+delta.y*camera.size/size.y,0.12,1.87)
	span = clampf(span*zoom,0.16,2.6)
	update_camera()
