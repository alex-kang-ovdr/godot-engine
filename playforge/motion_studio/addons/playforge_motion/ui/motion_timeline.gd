@tool
extends Control
## Native key/curve editor. Preview changes are local until one release signal.
const MotionFont = preload("res://addons/playforge_motion/ui/motion_font.gd")

signal frame_selected(frame: float)
signal key_selected(track_id: String, key_id: String)
signal key_moved(track_id: String, key_id: String, frame: int, value: float)
signal gesture_started
signal gesture_ended(cancelled: bool)
signal key_delete_requested(track_id: String, key_id: String)
signal zoom_changed(zoom: float, start_frame: float, end_frame: float)
signal selection_changed(selection: Array)
signal keys_transform_requested(selection: Array, frame_offset: int, value_offset: float, duplicate: bool)
signal keys_delete_requested(selection: Array)
signal copy_requested
signal paste_requested

var mode: String = "curves"
var _clip: Dictionary = {}
var _track_id: String = ""
var _frame: float = 0.0
var _selected_key: String = ""
var _selection: Array = []
var _anchor: Dictionary = {}
var _feedback: String = ""
var _read_only: bool = false
var _drag: Dictionary = {}
var _row_offset: int = 0
var _hit_keys: Array = []
var _graph: Rect2
var _vmin: float = -1.0
var _vmax: float = 1.0
var _label_width: float = 142.0
var _font: Font
var _zoom: float = 1.0
var _view_start: float = 0.0
var _pan: Dictionary = {}
const BG = Color("14242d")
const PANEL = Color("1a2c35")
const GRID = Color("2b4048")
const TEXT = Color("d4dfd7")
const MUTED = Color("80999c")
const GREEN = Color("a6c8ad")
const GOLD = Color("e7bf78")
const MAX_SELECTION = 1024


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	custom_minimum_size = Vector2(360, 128)
	_font = MotionFont.get_ui_font()
	tooltip_text = "클릭: 키 선택 · Ctrl+클릭: 추가/해제 · Shift+클릭: 구간 선택\n선택 키 드래그: 함께 이동 · Esc: 취소 · Delete: 선택 삭제\nCtrl+A: 채널 선택 · Ctrl+C/V: 키 복사/붙여넣기 · Ctrl+D: 선택 복제\n휠: 확대/축소 · Shift+휠 / 중간 버튼: 좌우 이동 · F: 전체 보기\n← →: 프레임 이동 · Alt+←/→: 선택 키 1f 이동\nDope Sheet: 시간만 이동 · Curves: 같은 채널의 값 이동"
	queue_redraw()


func set_content(clip: Dictionary, track_id: String, frame: float) -> void:
	var clip_changed: bool = str(_clip.get("id", "")) != str(clip.get("id", ""))
	var frame_changed: bool = not is_equal_approx(_frame, frame)
	if clip_changed or _track_id != track_id:
		_cancel_drag()
		_selected_key = ""
		_set_selection([])
		_anchor.clear()
		_row_offset = 0
	_clip = clip
	_track_id = track_id
	_frame = frame
	_prune_selection()
	if clip_changed:
		_zoom = 1.0
		_view_start = 0.0
		_pan.clear()
		_emit_view_changed()
	else:
		_clamp_view()
		if frame_changed and _drag.is_empty() and _pan.is_empty():
			_ensure_frame_visible(frame)
	queue_redraw()


func set_read_only(value: bool) -> void:
	_read_only = value
	if value:
		_cancel_drag()
	queue_redraw()


func set_mode(value: String) -> void:
	_cancel_drag()
	mode = "dope" if value == "dope" else "curves"
	queue_redraw()


func set_selected_key(key_id: String) -> void:
	_selected_key = key_id
	if key_id.is_empty():
		_set_selection([])
	elif not _contains(_track_id, key_id) and not _key_for(_track_id, key_id).is_empty():
		_set_selection([{"track_id": _track_id, "key_id": key_id}])
	queue_redraw()


func get_selected_keys() -> Array:
	return _selection.duplicate(true)


func set_selected_keys(selection: Array) -> void:
	if selection.size() > MAX_SELECTION:
		_feedback = "MAX 1,024 KEYS"
		queue_redraw()
		return
	var valid: Array = []
	for item in selection:
		if not item is Dictionary or not item.get("track_id") is String or not item.get("key_id") is String:
			continue
		var pair = {"track_id": item.track_id, "key_id": item.key_id}
		if not valid.has(pair) and not _key_for(item.track_id, item.key_id).is_empty():
			valid.append(pair)
	if not valid.is_empty():
		if not valid.has({"track_id": _track_id, "key_id": _selected_key}):
			_track_id = valid[0].track_id
			_selected_key = valid[0].key_id
	else:
		_selected_key = ""
	_set_selection(valid)
	_feedback = ""
	queue_redraw()


func _contains(track_id: String, key_id: String) -> bool:
	return _selection.has({"track_id": track_id, "key_id": key_id})


func _set_selection(selection: Array) -> void:
	if _selection == selection:
		return
	_selection = selection.duplicate(true)
	selection_changed.emit(get_selected_keys())


func _prune_selection() -> void:
	var valid: Array = []
	for item in _selection:
		if not _key_for(item.track_id, item.key_id).is_empty():
			valid.append(item)
	_set_selection(valid)


func select_all_keys() -> bool:
	var tracks: Dictionary = _clip.get("tracks", {})
	var ids: Array = [_track_id]
	if mode == "dope":
		var rows = maxi(1, int(_graph.size.y / 30.0))
		ids = tracks.keys().slice(_row_offset, _row_offset + rows)
	var selected: Array = []
	for id in ids:
		for key in tracks.get(id, {}).get("keys", []):
			selected.append({"track_id": str(id), "key_id": str(key.id)})
	if selected.size() > MAX_SELECTION:
		_feedback = "MAX 1,024 KEYS"
		queue_redraw()
		return false
	var active_changed = false
	if not selected.is_empty():
		if not selected.has({"track_id": _track_id, "key_id": _selected_key}):
			_track_id = selected[0].track_id
			_selected_key = selected[0].key_id
			active_changed = true
	else:
		_selected_key = ""
	_set_selection(selected)
	_feedback = ""
	if active_changed:
		key_selected.emit(_track_id, _selected_key)
	queue_redraw()
	return true


func _range_selection(hit: Dictionary, additive: bool) -> void:
	var anchor_key = _key_for(str(_anchor.get("track_id", "")), str(_anchor.get("key_id", "")))
	var target_key = _key_for(hit.track_id, hit.key_id)
	if anchor_key.is_empty() or target_key.is_empty():
		_set_selection([{"track_id": hit.track_id, "key_id": hit.key_id}])
		_anchor = {"track_id": hit.track_id, "key_id": hit.key_id}
		return
	var ids: Array = _clip.get("tracks", {}).keys()
	var first_row = ids.find(_anchor.track_id)
	var last_row = ids.find(hit.track_id)
	var start = mini(int(anchor_key.frame), int(target_key.frame))
	var end = maxi(int(anchor_key.frame), int(target_key.frame))
	var selected = get_selected_keys() if additive else []
	for index in range(mini(first_row, last_row), maxi(first_row, last_row) + 1):
		if mode == "curves" and ids[index] != hit.track_id:
			continue
		for key in _clip.tracks[ids[index]]["keys"]:
			var pair = {"track_id": str(ids[index]), "key_id": str(key.id)}
			if int(key.frame) >= start and int(key.frame) <= end and not selected.has(pair):
				selected.append(pair)
	if selected.size() > MAX_SELECTION:
		_feedback = "MAX 1,024 KEYS"
		return
	_set_selection(selected)


func _single_channel_selection() -> bool:
	for item in _selection:
		if item.track_id != _track_id:
			return false
	return true


func set_frame(frame: float) -> void:
	_frame = frame
	if _drag.is_empty() and _pan.is_empty():
		_ensure_frame_visible(frame)
	queue_redraw()


func get_zoom() -> float:
	return _zoom


func get_visible_range() -> Vector2:
	return Vector2(_view_start, _view_start + _view_span())


func _view_span() -> float:
	return maxf(1.0, _duration() / _zoom)


func _clamp_view() -> void:
	_zoom = clampf(_zoom, 1.0, minf(64.0, _duration()))
	_view_start = clampf(_view_start, 0.0, maxf(0.0, _duration() - _view_span()))


func _emit_view_changed() -> void:
	zoom_changed.emit(_zoom, _view_start, _view_start + _view_span())


func set_zoom(value: float, anchor_frame: float = -1.0) -> void:
	# Changing coordinates in the middle of a key drag would move the key twice.
	if not _drag.is_empty():
		return
	var anchor: float = _frame if anchor_frame < 0.0 else anchor_frame
	anchor = clampf(anchor, _view_start, _view_start + _view_span())
	var fraction: float = (anchor - _view_start) / _view_span()
	_zoom = clampf(value, 1.0, minf(64.0, _duration()))
	_view_start = anchor - fraction * _view_span()
	_clamp_view()
	_emit_view_changed()
	queue_redraw()


func zoom_to_fit() -> void:
	if not _drag.is_empty():
		return
	_zoom = 1.0
	_view_start = 0.0
	_pan.clear()
	_emit_view_changed()
	queue_redraw()


func set_view_start(frame: float) -> void:
	if not _drag.is_empty():
		return
	_view_start = frame
	_clamp_view()
	_emit_view_changed()
	queue_redraw()


func _ensure_frame_visible(frame: float) -> void:
	if frame >= _view_start and frame <= _view_start + _view_span():
		return
	_view_start = frame - _view_span() * 0.5
	_clamp_view()
	_emit_view_changed()


func _visible_frame(frame: float) -> bool:
	return frame >= _view_start - 0.0001 and frame <= _view_start + _view_span() + 0.0001


func _duration() -> float:
	return maxf(1.0, float(_clip.get("durationFrames", 60)))


func _track() -> Dictionary:
	return _clip.get("tracks", {}).get(_track_id, {})


func _key_for(track_id: String, key_id: String) -> Dictionary:
	for key in _clip.get("tracks", {}).get(track_id, {}).get("keys", []):
		if str(key.get("id", "")) == key_id:
			return key
	return {}


func _sample(track: Dictionary, frame: float) -> float:
	var keys: Array = track.get("keys", [])
	if keys.is_empty():
		return 0.0
	if frame <= float(keys[0].frame):
		return float(keys[0].value)
	if frame >= float(keys[-1].frame):
		return float(keys[-1].value)
	for index in range(1, keys.size()):
		var b: Dictionary = keys[index]
		if frame > float(b.frame):
			continue
		if frame == float(b.frame):
			return float(b.value)
		var a: Dictionary = keys[index - 1]
		var span: float = float(b.frame) - float(a.frame)
		var t: float = (frame - float(a.frame)) / span
		if a.get("interpolation", "linear") == "step":
			return float(a.value)
		if a.get("interpolation", "linear") == "cubic":
			var t2: float = t * t
			var t3: float = t2 * t
			return (2.0 * t3 - 3.0 * t2 + 1.0) * float(a.value) + (t3 - 2.0 * t2 + t) * span * float(a.get("outTangent", 0.0)) + (-2.0 * t3 + 3.0 * t2) * float(b.value) + (t3 - t2) * span * float(b.get("inTangent", 0.0))
		return lerpf(float(a.value), float(b.value), t)
	return 0.0


func _to_x(frame: float) -> float:
	return _graph.position.x + (frame - _view_start) / _view_span() * _graph.size.x


func _to_frame(x: float) -> int:
	return int(clampf(roundf(_frame_at_x(x)), 0.0, _duration()))


func _frame_at_x(x: float) -> float:
	return _view_start + (x - _graph.position.x) / maxf(1.0, _graph.size.x) * _view_span()


func _to_y(value: float) -> float:
	return _graph.end.y - (value - _vmin) / maxf(0.0001, _vmax - _vmin) * _graph.size.y


func _to_value(y: float) -> float:
	return _vmin + (_graph.end.y - y) / maxf(1.0, _graph.size.y) * (_vmax - _vmin)


func _label(pos: Vector2, text: String, color: Color = TEXT, font_size: int = 12, width: float = -1.0) -> void:
	draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, width, font_size, color)


func _diamond(pos: Vector2, color: Color, radius: float = 5.0) -> void:
	var points = PackedVector2Array([pos + Vector2(0, -radius), pos + Vector2(radius, 0), pos + Vector2(0, radius), pos + Vector2(-radius, 0)])
	draw_colored_polygon(points, color)


func _tick_step() -> float:
	var target: float = _view_span() / maxf(2.0, _graph.size.x / 75.0)
	var magnitude: float = pow(10.0, floor(log(maxf(1.0, target)) / log(10.0)))
	for factor in [1.0, 2.0, 5.0, 10.0]:
		if magnitude * factor >= target:
			return maxf(1.0, magnitude * factor)
	return maxf(1.0, magnitude)


func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	_hit_keys.clear()
	_label_width = clampf(size.x * 0.19, 112.0, 162.0)
	_graph = Rect2(Vector2(_label_width, 33.0), Vector2(maxf(30.0, size.x - _label_width - 44.0), maxf(40.0, size.y - 65.0)))
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	draw_rect(Rect2(0, 0, _label_width - 9.0, size.y), PANEL)
	draw_line(Vector2(_label_width - 9.0, 0), Vector2(_label_width - 9.0, size.y), GRID)
	_label(Vector2(12, 20), "DOPE SHEET" if mode == "dope" else "CURVE EDITOR", GREEN, 10)
	var fps: int = int(_clip.get("fps", 30))
	_label(Vector2(_graph.position.x, size.y - 13), "%.1f — %.1ff   /   %df" % [_view_start, _view_start + _view_span(), int(_duration())], MUTED, 9)
	_label(Vector2(size.x - 138, size.y - 13), "%.1f×  ·  %d FPS" % [_zoom, fps], TEXT, 9)
	var step: float = _tick_step()
	var tick: float = ceil(_view_start / step) * step
	while tick <= _view_start + _view_span() + 0.001:
		var tick_x: float = _to_x(tick)
		draw_line(Vector2(tick_x, _graph.position.y), Vector2(tick_x, _graph.end.y), GRID.darkened(0.25))
		_label(Vector2(tick_x - 5, 21), str(int(tick)), MUTED, 10)
		tick += step
	var start: float = clampf(_to_x(float(_clip.get("rangeStart", 0))), _graph.position.x, _graph.end.x)
	var end: float = clampf(_to_x(float(_clip.get("rangeEnd", _duration()))), _graph.position.x, _graph.end.x)
	draw_line(Vector2(start, 28), Vector2(end, 28), GREEN.darkened(0.40), 2.0)
	if mode == "dope":
		_draw_dope()
	else:
		_draw_curve()
	var x: float = _to_x(_frame)
	if _visible_frame(_frame):
		draw_line(Vector2(x, 25), Vector2(x, _graph.end.y), Color(GOLD, 0.65), 1.0)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 5, 25), Vector2(x + 5, 25), Vector2(x, 31)]), GOLD)
	var feedback = get_drag_diagnostic()
	_label(Vector2(12, size.y - 13), feedback if not feedback.is_empty() else "REVIEW · READ ONLY" if _read_only else "EDITABLE · LOCAL", GOLD if _read_only or not feedback.is_empty() else MUTED, 9, _label_width - 18)
	var rail: Rect2 = Rect2(_graph.position.x, size.y - 6.0, _graph.size.x, 3.0)
	draw_rect(rail, GRID)
	draw_rect(Rect2(rail.position.x + _view_start / _duration() * rail.size.x, rail.position.y, _view_span() / _duration() * rail.size.x, 3.0), GREEN.darkened(0.2))
	if has_focus():
		draw_rect(Rect2(Vector2.ONE, size - Vector2.ONE * 2), GREEN.darkened(0.4), false, 1.0)


func _preview_track(original: Dictionary) -> Dictionary:
	if _drag.is_empty():
		return original
	var result: Dictionary = original.duplicate(true)
	var touched = false
	for key in result.get("keys", []):
		if _drag.selection.has({"track_id": str(original.get("id", "")), "key_id": str(key.id)}):
			key.frame = int(key.frame) + int(_drag.frame_offset)
			key.value = float(key.value) + float(_drag.value_offset)
			touched = true
	if not touched:
		return original
	result.keys.sort_custom(func(a, b): return float(a.frame) < float(b.frame))
	# The original curve remains valid while an occupied destination is previewed.
	for i in range(1, result.keys.size()):
		if result.keys[i].frame == result.keys[i - 1].frame:
			return original
	return result


func _draw_curve() -> void:
	var original: Dictionary = _track()
	var track: Dictionary = _preview_track(original)
	var keys: Array = track.get("keys", [])
	_label(Vector2(12, 54), str(track.get("boneId", "No channel")), GREEN, 12, _label_width - 20)
	_label(Vector2(12, 75), "%s.%s" % [track.get("property", ""), track.get("axis", "")], MUTED, 11)
	var diagnostic: String = get_drag_diagnostic()
	var key_caption = "%d KEYS" % keys.size()
	if not _selection.is_empty(): key_caption = "%d / %d SELECTED" % [_selection.size(), keys.size()]
	if not diagnostic.is_empty(): key_caption = diagnostic
	_label(Vector2(12, 96), key_caption, GOLD if diagnostic != "" else MUTED, 9, _label_width - 20)
	if keys.is_empty():
		_label(_graph.position + Vector2(20, 60), "키를 추가하거나 본·채널을 선택하세요.", MUTED, 13)
		return
	_vmin = _sample(original, _view_start)
	_vmax = _vmin
	for i in range(97):
		var value: float = _sample(original, _view_start + _view_span() * float(i) / 96.0)
		_vmin = minf(_vmin, value)
		_vmax = maxf(_vmax, value)
	for key in original.get("keys", []):
		if _visible_frame(float(key.frame)):
			_vmin = minf(_vmin, float(key.value))
			_vmax = maxf(_vmax, float(key.value))
	if not _drag.is_empty():
		# Hold scale fixed through a drag to prevent the pointer chasing its own bounds.
		_vmin = float(_drag.min_value)
		_vmax = float(_drag.max_value)
	else:
		var padding: float = maxf((_vmax - _vmin) * 0.25, 1.0)
		_vmin -= padding
		_vmax += padding
	var value_lines: int = 4 if _graph.size.y > 110 else 2
	for i in range(value_lines + 1):
		var value: float = lerpf(_vmin, _vmax, float(i) / float(value_lines))
		var y: float = _to_y(value)
		draw_line(Vector2(_graph.position.x, y), Vector2(_graph.end.x, y), GRID, 1.0)
		_label(Vector2(_graph.end.x + 5, y + 4), "%.1f" % value, MUTED, 9)
	var points = PackedVector2Array()
	var samples: int = clampi(int(_graph.size.x), 60, 1400)
	for i in range(samples + 1):
		var frame: float = _view_start + _view_span() * float(i) / float(samples)
		points.append(Vector2(_to_x(frame), _to_y(_sample(track, frame))))
	draw_polyline(points, GREEN, 2.0, true)
	if not _drag.is_empty() and _drag.moved:
		for original_key in original.get("keys", []):
			if _contains(str(original.get("id", _track_id)), str(original_key.id)) and _visible_frame(original_key.frame):
				_diamond(Vector2(_to_x(original_key.frame), _to_y(original_key.value)), Color(GOLD, 0.22), 4.0)
	for key in keys:
		if not _visible_frame(float(key.frame)):
			continue
		var position = Vector2(_to_x(float(key.frame)), _to_y(float(key.value)))
		var selected: bool = _contains(str(track.get("id", _track_id)), str(key.id))
		if selected:
			draw_circle(position, 10.0, Color(GOLD, 0.11))
		_diamond(position, GOLD if selected else GREEN, 6.0 if selected else 4.0)
		_hit_keys.append({"position": position, "track_id": str(track.get("id", _track_id)), "key_id": str(key.id)})
		if selected and (_selection.size() <= 3 or str(key.id) == _selected_key):
			var tag: Vector2 = position + Vector2(10, -10)
			tag.x = clampf(tag.x, _graph.position.x + 4, maxf(_graph.position.x + 4, _graph.end.x - 108))
			tag.y = maxf(_graph.position.y + 13, tag.y)
			_label(tag, "%df  /  %.2f" % [int(key.frame), float(key.value)], GOLD, 10)


func get_drag_diagnostic() -> String:
	if _drag.is_empty():
		return _feedback
	for item in _drag.selection:
		var source = _key_for(item.track_id, item.key_id)
		if source.is_empty():
			return "SELECTION CHANGED"
		var frame_value = int(source.frame) + int(_drag.frame_offset)
		var value = float(source.value) + float(_drag.value_offset)
		var property = str(_clip.tracks[item.track_id].property)
		if frame_value < 0 or frame_value > int(_duration()):
			return "OUTSIDE CLIP"
		var lower = 0.000001 if property == "scale" else -360000.0 if property == "rotation" else -100000.0
		var upper = 100.0 if property == "scale" else 360000.0 if property == "rotation" else 100000.0
		if not is_finite(value) or value < lower or value > upper:
			return "VALUE OUT OF RANGE"
		for key in _clip.tracks[item.track_id]["keys"]:
			if int(key.frame) == frame_value and not _drag.selection.has({"track_id": item.track_id, "key_id": str(key.id)}):
				return "FRAME OCCUPIED"
	return "RELEASE TO APPLY" if _drag.get("moved", false) else ""


func _draw_dope() -> void:
	var tracks: Dictionary = _clip.get("tracks", {})
	var ids: Array = tracks.keys()
	var row_height: float = 30.0
	var visible_rows: int = maxi(1, int(_graph.size.y / row_height))
	_row_offset = clampi(_row_offset, 0, maxi(0, ids.size() - visible_rows))
	for row in range(mini(visible_rows, ids.size() - _row_offset)):
		var track_id: String = str(ids[row + _row_offset])
		var track: Dictionary = _preview_track(tracks[track_id])
		var y: float = _graph.position.y + row_height * (float(row) + 0.5)
		if track_id == _track_id:
			draw_rect(Rect2(0, y - 14, size.x, 28), Color(0.55, 0.7, 0.56, 0.08))
		_label(Vector2(12, y + 4), "%s %s.%s" % [track.boneId, str(track.property).substr(0, 1), track.axis], GREEN if track_id == _track_id else MUTED, 10, _label_width - 21)
		draw_line(Vector2(_graph.position.x, y + 15), Vector2(_graph.end.x, y + 15), GRID)
		for key in track.get("keys", []):
			if not _visible_frame(float(key.frame)):
				continue
			var position = Vector2(_to_x(float(key.frame)), y)
			var selected = _contains(track_id, str(key.id))
			if selected: draw_circle(position, 9.0, Color(GOLD, 0.11))
			_diamond(position, GOLD if selected else GREEN, 6.0 if selected else 4.0)
			_hit_keys.append({"position": position, "track_id": track_id, "key_id": str(key.id)})
	if ids.is_empty():
		_label(_graph.position + Vector2(20, 60), "이 클립에는 아직 키가 없습니다.", MUTED, 13)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if event.pressed and _drag.is_empty():
				var direction: float = -1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
				if event.shift_pressed:
					set_view_start(_view_start + direction * _view_span() * 0.16)
				elif mode == "dope" and event.position.x < _graph.position.x:
					_row_offset += int(direction)
					queue_redraw()
				else:
					set_zoom(_zoom * (1.25 if direction < 0 else 0.8), _frame_at_x(event.position.x))
				accept_event()
			return
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			if event.pressed and _drag.is_empty():
				_pan = {"origin": event.position, "start": _view_start}
				grab_focus()
			elif not event.pressed:
				_pan.clear()
			accept_event()
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		if event.pressed and _pan.is_empty():
			grab_focus()
			var nearest: Dictionary = {}
			var distance: float = 12.0
			for hit in _hit_keys:
				var d: float = event.position.distance_to(hit.position)
				if d < distance:
					distance = d
					nearest = hit
			_feedback = ""
			if not nearest.is_empty():
				var pair = {"track_id": nearest.track_id, "key_id": nearest.key_id}
				if event.shift_pressed:
					_range_selection(nearest, event.ctrl_pressed)
					if not _feedback.is_empty():
						queue_redraw()
						accept_event()
						return
				elif event.ctrl_pressed:
					var next_selection = get_selected_keys()
					if next_selection.has(pair):
						next_selection.erase(pair)
					elif next_selection.size() < MAX_SELECTION:
						next_selection.append(pair)
					else:
						_feedback = "MAX 1,024 KEYS"
					_set_selection(next_selection)
					_anchor = pair.duplicate()
				else:
					if not _contains(nearest.track_id, nearest.key_id):
						_set_selection([pair])
					_anchor = pair.duplicate()
				if not _selection.has(pair):
					if _selection.is_empty():
						_selected_key = ""
						key_selected.emit(_track_id, "")
						queue_redraw()
						accept_event()
						return
					pair = _selection[-1]
				_selected_key = pair.key_id
				var chosen: Dictionary = _key_for(pair.track_id, pair.key_id)
				_track_id = pair.track_id
				_frame = float(chosen.get("frame", _frame))
				key_selected.emit(_track_id, _selected_key)
				if not _read_only and not event.ctrl_pressed and not event.shift_pressed:
					var minimum_frame = int(chosen.frame)
					var maximum_frame = int(chosen.frame)
					for selected in _selection:
						var selected_frame = int(_key_for(selected.track_id, selected.key_id).frame)
						minimum_frame = mini(minimum_frame, selected_frame)
						maximum_frame = maxi(maximum_frame, selected_frame)
					_drag = {"track_id": _track_id, "key_id": _selected_key, "selection": get_selected_keys(), "frame": int(chosen.frame), "value": float(chosen.value), "frame_offset": 0, "value_offset": 0.0, "minimum_offset": -minimum_frame, "maximum_offset": int(_duration()) - maximum_frame, "allow_value": mode == "curves" and _single_channel_selection(), "old_frame": int(chosen.frame), "old_value": float(chosen.value), "min_value": _vmin, "max_value": _vmax, "origin": event.position, "moved": false}
					gesture_started.emit()
			elif event.position.x >= _graph.position.x and event.position.x <= _graph.end.x:
				_selected_key = ""
				_set_selection([])
				_anchor.clear()
				_frame = _to_frame(event.position.x)
				frame_selected.emit(_frame)
			queue_redraw()
		else:
			_finish_drag()
		accept_event()
	elif event is InputEventMouseMotion and not _pan.is_empty():
		set_view_start(float(_pan.start) - (event.position.x - _pan.origin.x) / maxf(1.0, _graph.size.x) * _view_span())
		accept_event()
	elif event is InputEventMouseMotion and not _drag.is_empty():
		if event.position.distance_to(_drag.origin) >= 3.0:
			_drag.moved = true
		if bool(_drag.moved):
			var offset = 0 if event.ctrl_pressed else roundi(_frame_at_x(event.position.x)) - int(_drag.old_frame)
			_drag.frame_offset = clampi(offset, int(_drag.minimum_offset), int(_drag.maximum_offset))
			_drag.frame = int(_drag.old_frame) + int(_drag.frame_offset)
			if _drag.allow_value and not event.shift_pressed:
				_drag.value_offset = snappedf(_to_value(clampf(event.position.y, _graph.position.y, _graph.end.y)) - float(_drag.old_value), 0.01)
			else:
				_drag.value_offset = 0.0
			_drag.value = float(_drag.old_value) + float(_drag.value_offset)
			_frame = float(_drag.frame)
			# Caller-owned clips and all selected key IDs stay unchanged until release.
			queue_redraw()
		accept_event()
	elif event is InputEventKey and event.pressed:
		if event.keycode == KEY_ESCAPE:
			_cancel_drag()
			if not _pan.is_empty():
				var original_start: float = float(_pan.start)
				_pan.clear()
				set_view_start(original_start)
			accept_event()
		elif event.keycode == KEY_F:
			zoom_to_fit()
			accept_event()
		elif not _drag.is_empty() or not _pan.is_empty():
			# Other edit shortcuts must not commit while a pointer gesture is pending.
			accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_A:
			select_all_keys()
			accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_C:
			if not _selection.is_empty(): copy_requested.emit()
			accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_V:
			if not _read_only: paste_requested.emit()
			accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_D:
			if not _read_only and not _selection.is_empty():
				var first = int(_duration())
				var last = 0
				for selected in _selection:
					var at = int(_key_for(selected.track_id, selected.key_id).frame)
					first = mini(first, at)
					last = maxi(last, at)
				keys_transform_requested.emit(get_selected_keys(), last - first + 1, 0.0, true)
			accept_event()
		elif event.keycode == KEY_LEFT or event.keycode == KEY_RIGHT:
			var amount: int = -1 if event.keycode == KEY_LEFT else 1
			var selected: Dictionary = _key_for(_track_id, _selected_key)
			if event.alt_pressed and not _read_only and not _selection.is_empty():
				if _selection.size() > 1:
					keys_transform_requested.emit(get_selected_keys(), amount, 0.0, false)
				elif not selected.is_empty():
					key_moved.emit(_track_id, _selected_key, clampi(int(selected.frame) + amount, 0, int(_duration())), float(selected.value))
			else:
				_frame = clampf(_frame + amount, 0.0, _duration())
				_ensure_frame_visible(_frame)
				frame_selected.emit(_frame)
			queue_redraw()
			accept_event()
		elif event.keycode == KEY_DELETE and not _read_only and not _selection.is_empty():
			if _selection.size() > 1:
				keys_delete_requested.emit(get_selected_keys())
			else:
				key_delete_requested.emit(_selection[0].track_id, _selection[0].key_id)
			accept_event()


func _finish_drag() -> void:
	if _drag.is_empty():
		return
	var completed: Dictionary = _drag.duplicate(true)
	var diagnostic = get_drag_diagnostic()
	var invalid = diagnostic not in ["", "RELEASE TO APPLY"]
	_drag.clear()
	gesture_ended.emit(invalid)
	if invalid:
		_feedback = diagnostic
		_frame = float(completed.old_frame)
	elif bool(completed.moved) and (completed.frame_offset != 0 or not is_zero_approx(completed.value_offset)):
		if completed.selection.size() > 1:
			keys_transform_requested.emit(completed.selection, int(completed.frame_offset), float(completed.value_offset), false)
		else:
			key_moved.emit(str(completed.track_id), str(completed.key_id), int(completed.frame), float(completed.value))
	_ensure_frame_visible(_frame)
	queue_redraw()


func _cancel_drag() -> void:
	if _drag.is_empty():
		return
	_frame = float(_drag.old_frame)
	_drag.clear()
	gesture_ended.emit(true)
	queue_redraw()


func cancel_gesture() -> void:
	_cancel_drag()
	_pan.clear()


func _exit_tree() -> void:
	_drag.clear()
	_pan.clear()
