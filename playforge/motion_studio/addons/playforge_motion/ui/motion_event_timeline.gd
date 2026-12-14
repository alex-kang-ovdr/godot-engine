@tool
extends Control
## Semantic behaviour ranges. This edits schedules, not a physics solver.
const MotionFont = preload("res://addons/playforge_motion/ui/motion_font.gd")
signal range_changed(event_id: String, start: int, end: int)
signal gesture_started
signal gesture_ended(cancelled: bool)
var events: Array = []
var read_only := false
var _hits: Array = []
var _drag_id := ""
var _mode := ""
var _origin_frame := 0
var _start := 0
var _end := 1
var _preview_start := 0
var _preview_end := 1
const LEFT = 108.0
const TOP = 34.0
const ROW = 42.0
const END_FRAME = 180

func _ready() -> void:
	custom_minimum_size = Vector2(420, 177)
	mouse_filter = MOUSE_FILTER_STOP
	focus_mode = FOCUS_ALL
	accessibility_name = "Behaviour event schedule"
	tooltip_text = "이벤트 몸체: 구간 이동 · 양 끝: 시작/끝 조절 · Esc: 취소\n드래그 한 번을 Undo 한 번으로 기록합니다."

func set_content(data: Array, locked: bool = false) -> void:
	events = data.duplicate(true)
	read_only = locked
	queue_redraw()

func _x(value: float) -> float:
	return LEFT + (size.x - LEFT - 16.0) * value / END_FRAME

func _frame(x: float) -> int:
	return clampi(roundi((x - LEFT) / maxf(1, size.x - LEFT - 16.0) * END_FRAME), 0, END_FRAME)

func _draw() -> void:
	draw_style_box(_box(Color("14232c"), Color("324953")), Rect2(Vector2.ZERO, size))
	var font = MotionFont.get_ui_font()
	for f in range(0, 181, 30):
		var x = _x(f)
		draw_line(Vector2(x, TOP - 10), Vector2(x, size.y - 10), Color("31454f"))
		draw_string(font, Vector2(x - 8, 20), str(f), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("9bb2bb"))
	for row in 3:
		draw_string(font, Vector2(14, TOP + row * ROW + 23), ["Behaviour", "Force", "Action"][row], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("a9bfb5"))
	_hits.clear()
	for event in events:
		var start = _preview_start if event.id == _drag_id else int(event.start)
		var end = _preview_end if event.id == _drag_id else int(event.end)
		var rect = Rect2(_x(start), TOP + int(event.track) * ROW, maxf(8, _x(end) - _x(start)), 30)
		var color = Color(str(event.get("color", "#79baa1")))
		if not event.get("enabled", true): color = color.darkened(0.65)
		draw_style_box(_box(color.darkened(0.52), color), rect)
		draw_line(rect.position + Vector2(4, 7), rect.position + Vector2(4, 23), color, 2)
		draw_line(rect.position + Vector2(rect.size.x - 4, 7), rect.position + Vector2(rect.size.x - 4, 23), color, 2)
		draw_string(font, rect.position + Vector2(11, 20), str(event.label), HORIZONTAL_ALIGNMENT_LEFT, maxf(0, rect.size.x - 18), 12, Color("e5eee4"))
		_hits.append({"id":event.id, "rect":rect})
	if not _drag_id.is_empty():
		draw_string(font, Vector2(LEFT, size.y - 4), "%d → %df · release to commit" % [_preview_start, _preview_end], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("e0bf80"))

func _box(color: Color, border: Color) -> StyleBoxFlat:
	var box = StyleBoxFlat.new()
	box.bg_color = color
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(4)
	return box

func cancel_gesture() -> void:
	if _drag_id.is_empty(): return
	_drag_id = ""
	queue_redraw()
	gesture_ended.emit(true)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel_gesture()
		accept_event()
	if read_only: return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			for hit in _hits:
				if not hit.rect.has_point(event.position): continue
				for data in events:
					if data.id != hit.id: continue
					_drag_id = data.id
					_start = int(data.start)
					_end = int(data.end)
					_preview_start = _start
					_preview_end = _end
					_origin_frame = _frame(event.position.x)
					_mode = "start" if event.position.x - hit.rect.position.x < 8 else "end" if hit.rect.end.x - event.position.x < 8 else "move"
					grab_focus()
					gesture_started.emit()
					accept_event()
					return
		elif not _drag_id.is_empty():
			var id = _drag_id
			_drag_id = ""
			gesture_ended.emit(false)
			if _start != _preview_start or _end != _preview_end: range_changed.emit(id, _preview_start, _preview_end)
			queue_redraw()
			accept_event()
	if event is InputEventMouseMotion and not _drag_id.is_empty():
		var delta = _frame(event.position.x) - _origin_frame
		if _mode == "start": _preview_start = clampi(_start + delta, 0, _end - 1)
		elif _mode == "end": _preview_end = clampi(_end + delta, _start + 1, END_FRAME)
		else:
			_preview_start = clampi(_start + delta, 0, END_FRAME - (_end - _start))
			_preview_end = _preview_start + (_end - _start)
		queue_redraw()
		accept_event()
