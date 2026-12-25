extends Control

const GOLD := Color("f1bd7a")
const LIGHT := Color("f2f4f3")
const MUTED := Color("a1b1be")
const INK := Color("111922")
const GIZMO_NAMES := ["turn", "light", "yaw", "azimuth", "backlight", "strength"]
const GIZMO_COLORS := [Color("39d0a8"), Color("f5b951"), Color("6aa9ff"), Color("56efda"), Color("f5b951"), Color("56efda")]
const GIZMO_RANGES := [[-180.0, 180.0], [-180.0, 180.0], [-180.0, 180.0], [-180.0, 180.0], [0.0, 3.0], [0.0, 3.0]]
const GIZMO_STEPS := [1.0, 1.0, 1.0, 1.0, 0.1, 0.1]

var lab
var scale_ui := 1.0
var boxes: Array[Rect2] = []
var sliding := -1
var drag_start_x := 0.0
var drag_start_value := 0.0
var drag_start_point := Vector2.ZERO
var gizmo_hitboxes: Array[Rect2] = []
var mode_box := Rect2()
var reset_box := Rect2()

func _lab_value(cmd: String) -> float:
	return lab.gizmo_value(cmd)

func _set_gizmo(cmd: String, value: float) -> void:
	lab.gizmo(cmd, value)
	queue_redraw()

func slide(p: Vector2) -> void:
	if sliding < 0 or sliding >= GIZMO_NAMES.size(): return
	var cmd: String = GIZMO_NAMES[sliding]
	var limits: Array = GIZMO_RANGES[sliding]
	var value := drag_start_value + (p.x / scale_ui - drag_start_x) * ((0.65 if sliding==0 else 1.2) if sliding < 4 else 0.02)
	if sliding < 4:
		value = wrapf(value, limits[0], limits[1])
	else:
		value = clampf(value, limits[0], limits[1])
	_set_gizmo(cmd, snappedf(value, GIZMO_STEPS[sliding]))

func end_slide(p: Vector2) -> void:
	if sliding >= 0:
		if drag_start_point.distance_to(p) <= 4.0 * scale_ui:
			_tap_gizmo(sliding)
		else:
			slide(p)
	sliding = -1
	queue_redraw()

func _tap_gizmo(index: int) -> void:
	if index == 0:
		var spin := _lab_value("spin")
		_set_gizmo("spin", 30.0 if absf(spin) < 0.1 else 0.0)
	elif index == 4:
		_set_gizmo("backlight",0.0 if _lab_value("backlight")>0 else 1.0)
	elif index == 2:
		lab.gizmo("full", 0.0)
		queue_redraw()
	else:
		_change_gizmo(index, 1.0)

func _change_gizmo(index: int, direction: float) -> void:
	var limits: Array = GIZMO_RANGES[index]
	var cmd: String = GIZMO_NAMES[index]
	var value := _lab_value(cmd) + direction * (15.0 if index < 4 else 0.1)
	if index < 4: value = wrapf(value, limits[0], limits[1])
	else: value = clampf(value, limits[0], limits[1])
	_set_gizmo(cmd, snappedf(value, GIZMO_STEPS[index]))

func wheel(p: Vector2, direction: float) -> bool:
	var point := p / scale_ui
	for i in gizmo_hitboxes.size():
		if gizmo_hitboxes[i].has_point(point):
			_change_gizmo(i, direction)
			return true
	return false

func double_click(p: Vector2) -> bool:
	var point := p / scale_ui
	if mode_box.has_point(point):
		_set_gizmo("fly", 1.0 if point.x >= mode_box.get_center().x else 0.0)
		return true
	if reset_box.has_point(point):
		sliding = -1
		lab.gizmo("home", 0.0)
		queue_redraw()
		return true
	for i in gizmo_hitboxes.size():
		if gizmo_hitboxes[i].has_point(point):
			if i == 0: _set_gizmo("spin",0.0)
			_set_gizmo(GIZMO_NAMES[i], 1.0 if i >= 4 else 0.0)
			queue_redraw()
			return true
	return false

func click(p: Vector2) -> bool:
	var point := p / scale_ui
	for i in boxes.size():
		if boxes[i].has_point(point):
			match i:
				0, 1, 2: lab.request_actor(["eve", "tachy", "shogun"][i])
				3, 4: lab.choose_tool(i - 3)
				5: lab.choose_tool(3)
				6: lab.choose_tool(4)
				7: lab.choose_tool(5)
				8:
					lab.gizmo("motion")
				9:
					if lab.role == "shogun": lab.gizmo("collider")
			queue_redraw()
			return true
	if mode_box.has_point(point):
		_set_gizmo("fly", 1.0 if point.x >= mode_box.get_center().x else 0.0)
		return true
	if reset_box.has_point(point):
		lab.gizmo("home", 0.0)
		queue_redraw()
		return true
	for i in gizmo_hitboxes.size():
		if gizmo_hitboxes[i].has_point(point):
			sliding = i
			drag_start_x = point.x
			drag_start_point = p
			drag_start_value = _lab_value(GIZMO_NAMES[i])
			return true
	return false

func _register_button(box: Rect2) -> void:
	boxes.append(box)

func button(pos: Vector2, width: float, text: String, selected: bool, key: String, compact := false) -> void:
	var box := Rect2(pos, Vector2(width, 39))
	_register_button(box)
	var shape := StyleBoxFlat.new()
	shape.bg_color = GOLD if selected else Color(0.28, 0.36, 0.42, 0.36)
	shape.set_corner_radius_all(5)
	draw_style_box(shape, box)
	# 3열 캐릭터 버튼 등 좁은 버튼은 텍스트와 단축키 배지가 겹치지 않도록 좌우 여백과 폰트 크기를 줄인다.
	if compact:
		label(pos + Vector2(8, 25), text, 13, INK if selected else LIGHT)
		label(pos + Vector2(width - 14, 24), key, 10, Color("855121") if selected else MUTED)
	else:
		label(pos + Vector2(13, 25), text, 15, INK if selected else LIGHT)
		label(pos + Vector2(width - 24, 25), key, 12, Color("855121") if selected else MUTED)

func label(at: Vector2, text: String, px: int, color: Color = LIGHT) -> void:
	draw_string(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)

func _draw_top_gizmos(right: float) -> void:
	var button_size := 38.0
	var gap := 6.0
	var mode_w := 78.0
	var reset_w := 34.0
	var total := mode_w + gap + button_size * GIZMO_NAMES.size() + gap * (GIZMO_NAMES.size() - 1) + gap + reset_w
	var x := (right - total) * 0.5
	var y := 16.0
	var bar := StyleBoxFlat.new()
	bar.bg_color = Color(0.025, 0.04, 0.055, 0.87)
	bar.set_corner_radius_all(24)
	bar.set_border_width_all(1)
	bar.border_color=Color("465467")
	draw_style_box(bar, Rect2(x - 8, y - 6, total + 16, 48))
	mode_box = Rect2(x, y, mode_w, 34)
	var flying := _lab_value("fly") >= 0.5
	var mode_shape := StyleBoxFlat.new()
	mode_shape.bg_color = Color("263642")
	mode_shape.set_corner_radius_all(17)
	draw_style_box(mode_shape, mode_box)
	var active_box := Rect2(x + (mode_w * 0.5 if flying else 0.0), y, mode_w * 0.5, 34)
	var active_style := StyleBoxFlat.new()
	active_style.bg_color = Color("42e0cd")
	active_style.set_corner_radius_all(16)
	draw_style_box(active_style, active_box)
	label(Vector2(x + 8, y + 22), "Orbit", 12, INK if not flying else LIGHT)
	label(Vector2(x + 47, y + 22), "Fly", 12, INK if flying else LIGHT)
	x += mode_w + gap
	gizmo_hitboxes.clear()
	for i in GIZMO_NAMES.size():
		var box := Rect2(x, y - 2, button_size, button_size)
		gizmo_hitboxes.append(box)
		var face := StyleBoxFlat.new()
		face.bg_color = Color(0.12, 0.17, 0.21, 0.94)
		face.set_corner_radius_all(19)
		draw_style_box(face, box)
		draw_circle(box.get_center(), 15.5, Color(0.19, 0.25, 0.29, 0.8))
		if i>=4 and _lab_value(GIZMO_NAMES[i])>0:
			draw_arc(box.get_center(),18,0,TAU,48,Color("a78348"),1.1,true)
		_draw_icon(i, box.get_center(), GIZMO_COLORS[i] if i>=3 else MUTED)
		if i < 4:
			var angle: float = _lab_value(GIZMO_NAMES[i])
			var dot_angle := deg_to_rad(angle) - PI * 0.5
			draw_circle(box.get_center() + Vector2.RIGHT.rotated(dot_angle) * 13.0, 2.2, GIZMO_COLORS[i])
		if sliding==i:
			var value:=_lab_value(GIZMO_NAMES[i])
			label(Vector2(x,y+54),("%0.1f×"%value) if i>=4 else ("%d°"%roundi(value)),13,LIGHT)
		x += button_size + gap
	reset_box = Rect2(x, y + 2, reset_w, reset_w)
	draw_circle(reset_box.get_center(), 16.0, Color(0.12, 0.17, 0.21, 0.94))
	draw_arc(reset_box.get_center(), 8.5, -0.7, TAU - 0.7, 24, GOLD, 1.7, true)
	draw_line(reset_box.get_center() + Vector2(-8, -6), reset_box.get_center() + Vector2(-8, 1), GOLD, 1.6, true)
	draw_line(reset_box.get_center() + Vector2(-8, 1), reset_box.get_center() + Vector2(-2, 1), GOLD, 1.6, true)

func _draw_icon(kind: int, center: Vector2, color: Color) -> void:
	match kind:
		0:
			draw_arc(center, 10, -0.4, TAU - 0.4, 24, color, 1.5, true)
			draw_circle(center + Vector2(0, -2.5), 3, color)
			draw_arc(center + Vector2(0, 4), 6, PI, TAU, 16, color, 1.5, true)
		1:
			draw_circle(center, 4, color)
			for a in 8:
				var v := Vector2.RIGHT.rotated(TAU * float(a) / 8.0)
				draw_line(center + v * 7, center + v * 11, color, 1.5, true)
		2:
			var body := Rect2(center + Vector2(-7, -4), Vector2(11, 9))
			draw_rect(body, color, false, 1.5)
			draw_colored_polygon(PackedVector2Array([center + Vector2(4, -2), center + Vector2(9, -5), center + Vector2(9, 6), center + Vector2(4, 3)]), color)
		3:
			draw_arc(center, 10, -0.8, 0.8, 14, color, 1.4, true)
			draw_arc(center + Vector2(0, 2), 8, 2.2, 3.8, 14, color, 1.4, true)
			draw_line(center + Vector2(-7, -7), center + Vector2(7, -7), color, 1.3, true)
		4:
			draw_circle(center, 4, Color("19232b"))
			draw_arc(center, 7, 0, TAU, 24, color, 1.5, true)
			for a in 6:
				var v := Vector2.RIGHT.rotated(TAU * float(a) / 6.0)
				draw_line(center + v * 9, center + v * 11, color, 1.2, true)
		5:
			draw_arc(center + Vector2(0, 1), 8, PI, TAU, 18, color, 1.5, true)
			draw_line(center + Vector2(-8, 1), center + Vector2(8, 1), color, 1.5, true)
			draw_line(center + Vector2(-5, 5), center + Vector2(5, 5), color, 1.5, true)

func _draw() -> void:
	if not lab or not lab.actor or not lab.hair_cut: return
	boxes.clear()
	scale_ui = clampf(minf(size.x / 1280.0, size.y / 760.0), 0.65, 1.65)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE * scale_ui)
	var right := size.x / scale_ui
	var bottom := size.y / scale_ui
	var inset := Color(0.024, 0.039, 0.06, 0.88)
	var fade := Color(inset, 0.0)
	draw_rect(Rect2(0, 0, 245, bottom), inset)
	draw_polygon(PackedVector2Array([Vector2(245, 0), Vector2(406, 0), Vector2(406, bottom), Vector2(245, bottom)]), PackedColorArray([inset, fade, fade, inset]))
	label(Vector2(40, 50), "EZCLOTH     /     STUDIO", 14, GOLD)
	label(Vector2(38, 94), "Cutting lab", 33)
	draw_line(Vector2(40, 117), Vector2(266, 117), Color("52616a"))
	label(Vector2(40, 153), "CHARACTER", 12, MUTED)
	button(Vector2(40, 169), 64, "Eve", lab.role == "eve", "1", true)
	button(Vector2(109, 169), 74, "Tachy", lab.role == "tachy", "2", true)
	button(Vector2(188, 169), 78, "Shogun", lab.role == "shogun", "3", true)
	label(Vector2(40, 249), "TOOL", 12, MUTED)
	button(Vector2(40, 265), 226, "Tear fabric", lab.tool_id == 0 and not lab.camera_mode, "F")
	# 넥타이/헤어/허리천/갑옷 장식을 단일 커팅(Cut) 버튼으로 통합한다.
	button(Vector2(40, 312), 226, "Cut", lab.tool_id == 1 and not lab.camera_mode, "H")
	button(Vector2(40, 359), 226, "Pull fabric", lab.tool_id == 3 and not lab.camera_mode, "P")
	button(Vector2(40, 406), 226, "Water spray", lab.tool_id == 4 and not lab.camera_mode, "W")
	button(Vector2(40, 453), 226, "Press", lab.tool_id == 5 and not lab.camera_mode, "B")
	# 전 캐릭터 공통 대기/질주/공격 모션 순환 버튼과 쇼군 전용 충돌체 버튼을 표시한다.
	var m_label: String = lab.actor.clip_label() if lab.role == "shogun" else (lab.idle.clip_label() if lab.idle else "대기")
	button(Vector2(40, 500), 226, "Motion: " + m_label, false, "M")
	if lab.role == "shogun":
		button(Vector2(40, 547), 226, "Colliders", lab.actor.show_colliders, "K")
	elif lab.role == "eve":
		if lab.tie.available:
			label(Vector2(48, 571), "Tie · EzCloth 60Hz", 13, MUTED)
		label(Vector2(48, 618), "Hair · EzCloth 60Hz", 13, MUTED)
	elif lab.role == "tachy":
		label(Vector2(48, 571), "Hair · EzCloth 60Hz", 13, MUTED)
	_draw_top_gizmos(right)
	var state := "PAUSED" if lab.paused else "LIVE"
	draw_circle(Vector2(right - 105, 44), 4, GOLD if lab.paused else Color("8fe3c0"))
	label(Vector2(right - 91, 49), state, 13)
	if lab.dragging:
		var a: Vector2 = lab.start / scale_ui
		var b: Vector2 = lab.tip / scale_ui
		draw_line(a, b, Color(1, 0.85, 0.65, 0.8), 1.5, true)
		draw_circle(a, 3, GOLD)
		draw_arc(b, 9, 0, TAU, 32, LIGHT, 1.5, true)
		draw_circle(b, 2, LIGHT)
	# 데스크톱 캐릭터 전환 중 반투명 로딩 창을 중앙에 표시한다.
	if not lab.loading_role.is_empty():
		draw_rect(Rect2(0, 0, right, bottom), Color(0.03, 0.05, 0.08, 0.68))
		var panel := Rect2((right - 280.0) * 0.5, (bottom - 88.0) * 0.5, 280.0, 88.0)
		var card := StyleBoxFlat.new()
		card.bg_color = Color(0.07, 0.11, 0.16, 0.96)
		card.set_corner_radius_all(12)
		card.set_border_width_all(1)
		card.border_color = Color("465467")
		draw_style_box(card, panel)
		var names := {"eve": "Eve", "tachy": "Tachy", "shogun": "Shogun"}
		var display := str(names.get(lab.loading_role, lab.loading_role))
		label(panel.position + Vector2(36, 51), "Loading " + display + "...", 18, GOLD)
