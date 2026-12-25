@tool
extends Window

const Graph = preload("res://addons/motion_studio/runtime/motion_graph.gd")
var studio
var actor
var keys := {}
var fields := {}
var bones := {}
var tests := {}
var clips := {}
var flags := {}
var events := {}
var tabs := TabContainer.new()
var live := Label.new()
var status := Label.new()
var transition := Label.new()
var preview := TextureRect.new()
var play := Button.new()
var import_button := Button.new()
var apply := Button.new()
var reset := Button.new()
var started := false
var held := {}
var last_state := ""
var replay_target: Control

func show_edit(args: Dictionary):
	var changed := []
	if args.op=="controls":
		for id in keys:
			if not args["keys"].has(id): continue
			var pair: Array = args["keys"][id]
			for i in 2:
				var index := Graph.KEYS.find(pair[i])+1 if i<pair.size() else 0
				if keys[id][i].selected!=index:
					keys[id][i].select(index)
					changed.append(keys[id][i])
		for id in fields:
			if args.settings.has(id) and not is_equal_approx(field_value(id),args.settings[id]):
				set_field(id,args.settings[id])
				changed.append(fields[id])
	else:
		for id in bones:
			var box: OptionButton = bones[id]
			var name_: String = args.mapping.get(id,id)
			if box.text==name_: continue
			for i in range(1,box.item_count):
				if box.get_item_text(i)==name_:
					box.select(i)
					changed.append(box)
	replay_target = changed[0] if changed else apply
	if replay_target!=apply:
		var scroll: ScrollContainer = replay_target.get_parent().get_parent()
		tabs.current_tab = scroll.get_index()
		scroll.ensure_control_visible.call_deferred(replay_target)
	status.text = "재생 중 · 변경 항목 %d개"%changed.size()

func text(parent: Control, value: String, color := "dce6f5") -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_color_override("font_color",Color(color))
	parent.add_child(label)
	return label

func page(title_: String, columns: int) -> GridContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title_
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation",12)
	grid.add_theme_constant_override("v_separation",6)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(grid)
	return grid

func picker(grid: Control, items: Array, value: String) -> OptionButton:
	var box := OptionButton.new()
	box.fit_to_longest_item = false
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.custom_minimum_size.x = 80
	box.add_item("미지정")
	for item in items: box.add_item(item)
	box.select(maxi(0,items.find(value)+1))
	grid.add_child(box)
	return box

func _ready():
	actor = studio.builder.actor
	title = "MotionStudio   /   매핑 · 테스트"
	exclusive = true
	transient = true
	min_size = Vector2i(710,430)
	if not studio.replaying: close_requested.connect(finish)
	focus_exited.connect(release_keys)
	var margin := MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["top","left","right","bottom"]: margin.add_theme_constant_override("margin_"+side,14)
	var column := VBoxContainer.new()
	margin.add_child(column)
	var top := HBoxContainer.new()
	column.add_child(top)
	var heading := text(top,"캐릭터   /   "+studio.builder.folder.get_file(),"79e6cf")
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.clip_text = true
	heading.add_theme_font_size_override("font_size",19)
	import_button.tooltip_text = "적용하지 않은 매핑은 리그 교체 시 초기화됩니다."
	for pair in [[import_button,"리그 가져오기",choose_rig],[reset,"기본값",defaults],[apply,"적용",save],[play,"테스트 시작",toggle],[Button.new(),"닫기",finish]]:
		pair[0].text = pair[1]
		pair[0].pressed.connect(pair[2])
		pair[0].focus_mode = Control.FOCUS_NONE
		top.add_child(pair[0])
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation",16)
	column.add_child(split)
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_stretch_ratio = 1.15
	split.add_child(tabs)
	var grid := page("입력",4)
	for title_ in ["동작","기본 키","보조 키","테스트"]: text(grid,title_,"8ca8c8")
	var bindings: Dictionary = actor.keymap()
	for id in bindings:
		var label := text(grid,Graph.ACTIONS[id])
		label.tooltip_text = id
		keys[id] = []
		for i in 2:
			keys[id].append(picker(grid,Graph.KEYS,bindings[id][i] if i<bindings[id].size() else ""))
		var test := Button.new()
		test.text = "누르기"
		test.focus_mode = Control.FOCUS_NONE
		test.button_down.connect(send.bind(id,true))
		test.button_up.connect(send.bind(id,false))
		tests[id] = test
		grid.add_child(test)
	var params: Dictionary = actor.parameters()
	grid = page("상태 · 클립",2)
	text(grid,"그래프 상태","8ca8c8")
	text(grid,"애니메이션 클립","8ca8c8")
	var names_: Array = studio.builder.manifest.clips.keys()
	names_.sort()
	for id in actor.graph.nodes:
		text(grid,actor.graph.nodes[id].name).tooltip_text = id
		clips[id] = picker(grid,names_,studio.builder.bindings.get(id,""))
	var triggers: Array = actor.graph.edges.keys().filter(func(id): return actor.graph.edges[id].when=="event")
	if triggers or actor.graph.get("variables",{}):
		grid = page("이벤트 · 변수",2)
		for id in triggers:
			var edge: Dictionary = actor.graph.edges[id]
			text(grid,id+("  ["+edge.key+"]" if edge.has("key") else "")).tooltip_text = edge.from+" → "+edge.to
			var button := Button.new()
			button.text = "이벤트 전송"
			button.focus_mode = Control.FOCUS_NONE
			button.pressed.connect(studio.perform.bind("event",{"id":id},"UI"))
			grid.add_child(button)
			events[id] = button
		for id in actor.graph.get("variables",{}):
			text(grid,actor.graph.variables[id].name).tooltip_text = id
			var flag := CheckButton.new()
			flag.focus_mode = Control.FOCUS_NONE
			flag.toggled.connect(update_variable.bind(id))
			grid.add_child(flag)
			flags[id] = flag
	if params:
		grid = page("센서 · 카메라" if actor.uses_physics() else "카메라",2)
		for id in params:
			var spec: Array = Graph.SETTINGS[id] if actor.uses_physics() else Graph.VIEW[id]
			text(grid,spec[0]).tooltip_text = id
			if id=="fixed":
				var fixed := CheckButton.new()
				fixed.button_pressed = bool(params[id])
				fixed.text = "시작 위치 유지"
				grid.add_child(fixed)
				fields[id] = fixed
				continue
			var spin := SpinBox.new()
			spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			spin.min_value = spec[2]
			spin.max_value = spec[3]
			spin.step = 0.0001 if id in ["yaw","pitch","range"] else 0.01
			spin.value = params[id]
			grid.add_child(spin)
			fields[id] = spin
	var slots: Array = studio.builder.rig_slots()
	if slots:
		grid = page("물리 본",2)
		text(grid,"물리 리그","8ca8c8")
		text(grid,"캐릭터 스켈레톤","8ca8c8")
		var rig: Skeleton3D = actor.get_node(studio.builder.skeleton_path)
		var names := range(rig.get_bone_count()).map(func(i): return str(rig.get_bone_name(i)))
		for slot in slots:
			text(grid,slot)
			bones[slot] = picker(grid,names,actor.graph.get("bones",{}).get(slot,slot))
		grid = page("리그 원본",2)
		var profile: Dictionary = actor.physical.source
		text(grid,"강체 · 관절 · 충돌 제외","8ca8c8")
		text(grid,"%d  /  %d  /  %d"%[profile.bodies.size(),profile.joints.size(),profile.exclusions.size()])
		text(grid,"기준 본 · 원점","8ca8c8")
		text(grid,profile.anchor+"  /  "+profile.origin)
		text(grid,"본 선택","8ca8c8")
		var selector := OptionButton.new()
		for id in profile.bodies: selector.add_item(id)
		grid.add_child(selector)
		var labels := {}
		for title_ in ["시뮬레이션","질량 (kg)","마찰 · 반발","선형 · 회전 감쇠","연속 충돌 감지","충돌 형상","상위 강체","각도 제한 (X / Y / Z)","충돌 제외 대상"]:
			text(grid,title_,"8ca8c8")
			var value := text(grid,"")
			value.custom_minimum_size.x = 185
			value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			labels[title_] = value
		var inspect := func(index: int):
			var id := selector.get_item_text(index)
			var body: Dictionary = profile.bodies[id]
			labels["시뮬레이션"].text = "사용" if body.simulated else "사용 안 함"
			labels["질량 (kg)"].text = "%.4f"%body.mass
			labels["마찰 · 반발"].text = "%.3f  /  %.3f"%[body.friction,body.restitution]
			labels["선형 · 회전 감쇠"].text = "%.3f  /  %.3f"%[body.linear_damping,body.angular_damping]
			labels["연속 충돌 감지"].text = "사용" if body.ccd else "사용 안 함"
			labels["충돌 형상"].text = ", ".join(body.shapes.map(func(s): return s.type))
			labels["상위 강체"].text = "—"
			labels["각도 제한 (X / Y / Z)"].text = "—"
			for joint in profile.joints:
				if joint.child!=id: continue
				labels["상위 강체"].text = joint.parent
				labels["각도 제한 (X / Y / Z)"].text = " / ".join(joint.angular.map(func(a): return "잠금" if a.motion=="locked" else "자유" if a.motion=="free" else "±%g°"%a.degrees))
			var ignored := []
			for pair in profile.exclusions:
				if id in pair: ignored.append(pair[1] if pair[0]==id else pair[0])
			labels["충돌 제외 대상"].text = ", ".join(ignored) if ignored else "—"
		selector.item_selected.connect(inspect)
		selector.select(profile.bodies.keys().find(profile.anchor))
		inspect.call(selector.selected)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(side)
	text(side,"실시간 미리보기","79e6cf")
	preview.texture = studio.viewport.get_texture()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_child(preview)
	transition.add_theme_color_override("font_color",Color("79e6cf"))
	transition.clip_text = true
	side.add_child(transition)
	live.custom_minimum_size.y = 106
	live.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side.add_child(live)
	status.clip_text = true
	status.add_theme_color_override("font_color",Color("ffc779"))
	column.add_child(status)
	update_mode()

func update_variable(value: bool, id: String):
	studio.perform("graph",{"op":"set_flag","id":id,"value":value},"UI")
	if studio.failure: status.text = studio.failure

func choose_rig():
	studio.choose_rig(self)

func update_mode():
	var locked: bool = studio.running or studio.read_only
	import_button.disabled = locked or studio.replaying
	for pair in keys.values():
		for box in pair: box.disabled = locked
	for spin in fields.values():
		if spin is CheckButton: spin.disabled = locked
		else: spin.editable = not locked
	for box in bones.values(): box.disabled = locked
	for box in clips.values(): box.disabled = locked
	for button in events.values()+flags.values(): button.disabled = not studio.running or studio.read_only
	for id in flags: flags[id].set_pressed_no_signal(actor.flags[id] if studio.running else actor.graph.variables[id].value)
	for id in tests: tests[id].disabled = not studio.running or not actor.action_key(id) or studio.read_only
	play.text = "테스트 중지" if studio.running else "테스트 시작"
	play.disabled = studio.read_only or (not studio.running and (not studio.world.has_node("Ground") or not studio.world.has_node("FollowCamera") or not clips))
	apply.disabled = locked
	reset.disabled = locked
	reset.tooltip_text = "입력과 센서, 카메라, 본 연결을 초기화합니다. 클립 선택은 유지합니다."
	status.text = "테스트 중 · 키보드 또는 누르기 버튼으로 조작하세요." if studio.running else "테스트 시작 시 변경 사항이 적용됩니다."
	if play.disabled: status.text = "읽기 전용입니다." if studio.read_only else "바닥과 카메라를 추가하고 모든 상태에 클립을 연결하세요."

func field_value(id: String) -> float:
	return float(fields[id].button_pressed) if id=="fixed" else fields[id].value

func set_field(id: String,value: float):
	if id=="fixed": fields[id].button_pressed = bool(value)
	else: fields[id].value = value

func defaults():
	var initial: Dictionary = actor.default_keys()
	for id in keys:
		for i in 2: keys[id][i].select(Graph.KEYS.find(initial[id][i])+1 if i<initial[id].size() else 0)
	for id in fields: set_field(id,Graph.SETTINGS[id][1] if actor.uses_physics() else Graph.VIEW[id][1])
	for id in bones:
		var box: OptionButton = bones[id]
		box.select(0)
		for i in range(1,box.item_count):
			if box.get_item_text(i)==id: box.select(i)
	status.text = "기본값을 불러왔습니다. 적용하면 이력에 저장됩니다."

func save() -> bool:
	if studio.running or studio.read_only: return false
	var bindings := {}
	var used := {}
	for id in keys:
		bindings[id] = []
		for box in keys[id]:
			if box.selected<=0: continue
			var key: String = box.text
			if used.has(key):
				status.text = "중복 키 %s · %s / %s"%[key,Graph.ACTIONS[used[key]],Graph.ACTIONS[id]]
				return false
			used[key] = id
			bindings[id].append(key)
	var values: Dictionary = actor.parameters()
	for id in fields:
		if fields[id] is SpinBox and fields[id].get_line_edit().has_focus(): fields[id].apply()
		if not is_equal_approx(values[id],field_value(id)): values[id] = field_value(id)
	if values.has("low") and not (values.low<values.split and values.split<values.high):
		status.text = "장애물 높이는 최소, 경계, 최대 순으로 커져야 합니다."
		return false
	var mapping := {}
	for slot in bones:
		if bones[slot].selected<=0:
			status.text = "본을 연결하세요 · "+slot
			return false
		var name_: String = bones[slot].text
		if name_!=slot: mapping[slot] = name_
	if bones:
		status.text = studio.builder.bone_error(mapping)
		if status.text: return false
	var edits := []
	if bindings!=actor.keymap() or values!=actor.parameters(): edits.append({"op":"controls","keys":bindings,"settings":values})
	if mapping!=actor.graph.get("bones",{}): edits.append({"op":"bones","mapping":mapping})
	var changed := []
	for id in clips:
		if clips[id].selected<=0:
			if not studio.builder.bindings.has(id): continue
			status.text = "클립을 선택하세요 · "+id
			return false
		if clips[id].text!=studio.builder.bindings.get(id,""): changed.append(id)
	if studio.history.position+edits.size()+changed.size()>studio.history.LIMIT:
		status.text = "작업 이력 한도에 도달했습니다."
		return false
	for args in edits:
		studio.perform("graph",args,"UI")
		if studio.failure:
			status.text = studio.failure
			return false
	for id in changed:
		studio.perform("bind",{"slot":id,"clip":clips[id].text},"UI")
		if studio.failure:
			status.text = studio.failure
			return false
	status.text = "매핑을 적용했습니다." if edits or changed else "현재 설정과 같습니다."
	return true

func toggle():
	if studio.running:
		release_keys()
		studio.perform("stop",{},"UI")
		started = false
	else:
		for id in clips:
			if clips[id].selected<=0:
				status.text = "클립을 선택하세요 · "+id
				return
		if not save(): return
		studio.perform("play",{},"UI")
		started = studio.running
		last_state = ""
	update_mode()
	if studio.failure: status.text = studio.failure

func send(id: String, down: bool):
	key_input(actor.action_key(id),down)

func key_input(key: String, down: bool):
	if not studio.running or not key or not actor.accepts_key(key) or actor.inputs.has(key)==down: return
	studio.perform("input",{"key":key,"down":down},"UI")
	if studio.failure:
		status.text = studio.failure
		return
	if down: held[key] = true
	else: held.erase(key)

func _input(event):
	if not visible or not studio.running or studio.read_only: return
	if event is InputEventKey and not event.echo:
		var key := OS.get_keycode_string(event.physical_keycode if event.physical_keycode else event.keycode)
		if actor.accepts_key(key):
			key_input(key,event.pressed)
			set_input_as_handled()
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_RIGHT:
		if not event.pressed or preview.get_global_rect().has_point(event.position): key_input("RMB",event.pressed)

func release_keys():
	if not is_instance_valid(actor): return
	for key in held.keys(): key_input(key,false)

func finish():
	release_keys()
	if started and studio.running: toggle()
	hide()
	queue_free()

func _process(_dt):
	if not visible: return
	if not is_instance_valid(actor) or studio.builder.actor!=actor:
		queue_free()
		return
	if not studio.running:
		transition.text = "편집 중"
		live.text = "상태에 클립을 연결하고 입력 키를 선택하세요.\n그래프의 전이 조건에서 누름, 유지, 뗌을 선택할 수 있습니다."
		return
	for id in flags: flags[id].set_pressed_no_signal(actor.flags[id])
	var signals_ := []
	for id in actor.signals_now:
		if id.begins_with("sensor:") and actor.signals_now[id]: signals_.append(id.trim_prefix("sensor:"))
	if actor.state!=last_state:
		transition.text = ("시작" if not last_state else last_state)+"  →  "+actor.state+"    ·    %d틱"%actor.tick
		last_state = actor.state
	var active := []
	for id in tests:
		var on: bool = actor.actions.has(id)
		tests[id].text = "입력 중" if on else "누르기"
		if on: active.append(Graph.ACTIONS[id])
	live.text = "속도  %.2f m/s     %s\n입력   %s\n동작   %s\n센서   %s"%[actor.velocity.length(),"접지" if actor.is_on_floor() else "공중",", ".join(actor.inputs.keys()),", ".join(active),", ".join(signals_)]
