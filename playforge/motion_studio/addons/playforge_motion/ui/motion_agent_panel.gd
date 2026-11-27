@tool
extends VBoxContainer
## Human-readable proposal review over the same semantic command array used by MCP.

signal preview_requested(commands: Array)
signal apply_requested(commands: Array)
signal invalid_commands(message: String)

const MAX_COMMAND_CHARACTERS = 65536
const MAX_DETAIL_CHARACTERS = 49152
const MAX_CHANGE_ROWS = 200
const SAGE = Color("a6c8ad")
const AMBER = Color("dfbd81")
const MUTED = Color("91a6aa")
const ERROR_COLOR = Color("e59b92")

var commands: TextEdit
var result_text: TextEdit
var summary_label: Label
var changes_tree: Tree
var preview_button: Button
var apply_button: Button
var tabs: TabContainer
var context_label: Label
var status_label: Label
var _revision: int = 0
var _can_write: bool = true
var _reviewing: bool = false
var _locked: bool = false
var _preview_revision: int = -1
var _preview_valid: bool = false
var _preview_text: String = ""
var _change_count: int = 0
var _state: String = "draft"
var _message: String = "명령 JSON이나 예제 명령을 준비한 뒤 변경안을 검사하세요."


func _init() -> void:
	name = "AgentProposalPanel"
	add_theme_constant_override("separation", 10)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build()


func _label(text: String, size: int = 13) -> Label:
	var item = Label.new()
	item.text = text
	item.add_theme_font_size_override("font_size", size)
	return item


func _build() -> void:
	var flow = HBoxContainer.new()
	flow.add_theme_constant_override("separation", 22)
	add_child(flow)
	for text in ["01  명령 준비", "02  변경안 검토", "03  적용 · 작업 기록"]:
		var item = _label(text, 12)
		item.add_theme_color_override("font_color", MUTED)
		flow.add_child(item)
	var header = HBoxContainer.new()
	add_child(header)
	status_label = _label("DRAFT", 12)
	status_label.name = "ProposalState"
	status_label.custom_minimum_size.x = 130
	header.add_child(status_label)
	summary_label = _label("아직 적용하지 않은 변경안", 16)
	summary_label.name = "ProposalSummary"
	summary_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary_label.clip_text = true
	header.add_child(summary_label)
	context_label = _label("r0", 12)
	context_label.add_theme_color_override("font_color", MUTED)
	header.add_child(context_label)
	var message = RichTextLabel.new()
	message.name = "ProposalGuidance"
	message.custom_minimum_size.y = 42
	message.fit_content = false
	message.scroll_active = false
	message.add_theme_color_override("default_color", MUTED)
	add_child(message)
	tabs = TabContainer.new()
	tabs.name = "ProposalViews"
	tabs.custom_minimum_size.y = 240
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(tabs)
	changes_tree = Tree.new()
	changes_tree.name = "변경안"
	changes_tree.columns = 3
	changes_tree.column_titles_visible = true
	changes_tree.hide_root = true
	changes_tree.select_mode = Tree.SELECT_ROW
	changes_tree.set_column_title(0, "변경 항목")
	changes_tree.set_column_title(1, "현재 값")
	changes_tree.set_column_title(2, "적용 후")
	changes_tree.set_column_expand_ratio(0, 3)
	changes_tree.set_column_expand_ratio(1, 2)
	changes_tree.set_column_expand_ratio(2, 2)
	tabs.add_child(changes_tree)
	commands = TextEdit.new()
	commands.name = "명령 JSON"
	commands.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	commands.add_theme_font_size_override("font_size", 13)
	commands.tooltip_text = "최대 65,536자. 배열 안의 명령은 하나의 원자적 작업으로 검증·적용됩니다."
	tabs.add_child(commands)
	commands.text_changed.connect(_commands_changed)
	result_text = TextEdit.new()
	result_text.name = "결과 상세"
	result_text.editable = false
	result_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	result_text.add_theme_font_size_override("font_size", 12)
	tabs.add_child(result_text)
	var actions = HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	add_child(actions)
	preview_button = Button.new()
	preview_button.name = "PreviewProposal"
	preview_button.text = "변경안 검사"
	preview_button.custom_minimum_size = Vector2(116, 36)
	preview_button.pressed.connect(_submit.bind(false))
	actions.add_child(preview_button)
	apply_button = Button.new()
	apply_button.name = "ApplyProposal"
	apply_button.text = "명령 적용"
	apply_button.custom_minimum_size = Vector2(116, 36)
	apply_button.pressed.connect(_submit.bind(true))
	actions.add_child(apply_button)
	var hint = _label("성공한 변경안만 적용 · Undo 1회 · 전체 과정 기록", 12)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.add_theme_color_override("font_color", MUTED)
	hint.clip_text = true
	actions.add_child(hint)
	_empty_changes()
	_refresh_state()


func set_commands(value: Array) -> void:
	commands.text = JSON.stringify(value, "  ", true, true)
	_commands_changed()


func set_context(revision: int, can_write: bool, reviewing: bool = false) -> void:
	_revision = revision
	_can_write = can_write
	_reviewing = reviewing
	_refresh_state()


func set_locked(value: bool) -> void:
	_locked = value
	_refresh_state()


func expected_revision() -> int:
	return _preview_revision if _preview_valid else _revision


func _commands_changed() -> void:
	_preview_valid = false
	_preview_revision = -1
	_preview_text = ""
	_change_count = 0
	_state = "draft"
	_message = "명령을 수정했습니다. 변경안을 검사하면 현재 값과 적용 후 값을 비교할 수 있습니다."
	result_text.text = ""
	_empty_changes()
	_refresh_state()


func _empty_changes() -> void:
	changes_tree.clear()
	var root = changes_tree.create_item()
	var row = changes_tree.create_item(root)
	row.set_text(0, "변경안 검사를 기다리는 중")
	row.set_text(1, "현재 문서 유지")
	row.set_text(2, "검사 후 확인")
	for index in range(3): row.set_custom_color(index, MUTED)


func _parse_commands():
	if commands.text.length() > MAX_COMMAND_CHARACTERS:
		return {"ok":false, "message":"명령 JSON은 65,536자 이하여야 합니다. 큰 에셋 작업은 MCP 또는 에셋 편집 도구를 사용하세요."}
	var parser = JSON.new()
	if parser.parse(commands.text) != OK or not parser.data is Array or parser.data.is_empty():
		return {"ok":false, "message":"하나 이상의 의미적 명령이 든 JSON 배열을 입력하세요."}
	return {"ok":true, "commands":parser.data}


func _submit(commit: bool) -> void:
	if _locked: return
	# External UI code can replace TextEdit.text without its user-edit signal.
	# Check the reviewed text again at the actual Apply boundary.
	_refresh_state()
	if commit and apply_button.disabled: return
	var parsed = _parse_commands()
	if not parsed.ok:
		present_result({"ok":false, "error":{"code":"INVALID_COMMANDS", "message":parsed.message}})
		invalid_commands.emit(parsed.message)
		return
	if commit: apply_requested.emit(parsed.commands)
	else: preview_requested.emit(parsed.commands)


func _compact(value) -> String:
	if value == null: return "—"
	if value is Dictionary: return str(value.get("name", value.get("id", "객체 · %d개 필드" % value.size())))
	if value is Array: return JSON.stringify(value).left(100) if value.size() <= 4 else "배열 · %d개 항목" % value.size()
	if value is float: return "%.5f" % value
	return str(value).left(120)


func present_result(result: Dictionary, committed: bool = false) -> void:
	var ok = result.get("ok", false)
	var changes = result.get("changes", [])
	if not changes is Array: changes = []
	_change_count = changes.size()
	changes_tree.clear()
	var root = changes_tree.create_item()
	for change in changes.slice(0, MAX_CHANGE_ROWS):
		if not change is Dictionary: continue
		var row = changes_tree.create_item(root)
		var path = str(change.get("path", change.get("target", "")))
		row.set_text(0, path.replace("animationLibrary.clips.", "").replace("defaultParameters.", "Control / "))
		row.set_tooltip_text(0, path)
		row.set_text(1, _compact(change.get("before")))
		row.set_text(2, _compact(change.get("after")))
		row.set_custom_color(1, AMBER)
		row.set_custom_color(2, SAGE)
	if changes.size() > MAX_CHANGE_ROWS:
		changes_tree.create_item(root).set_text(0, "+ %d개 변경 · 적용 후 작업 기록에서 확인" % (changes.size() - MAX_CHANGE_ROWS))
	if changes.is_empty(): changes_tree.create_item(root).set_text(0, "변경 없음" if ok else "검증에 실패했습니다. 문서는 변경하지 않았습니다.")
	# Never place the full preview document or dense bake payload in a TextEdit.
	var detail = {}
	for key in ["ok", "error", "commit_id", "revision", "duplicate", "unchanged", "clip_id", "report", "changes"]:
		if result.has(key): detail[key] = result[key]
	var encoded = JSON.stringify(detail, "  ", true, true)
	result_text.text = encoded.left(MAX_DETAIL_CHARACTERS)
	if encoded.length() > MAX_DETAIL_CHARACTERS:
		result_text.text += "\n… 상세 미리보기는 49,152자까지 표시합니다. 표시 범위를 넘는 변경은 적용 후 작업 기록에서 확인하세요."
	result_text.scroll_vertical = 0
	if not ok:
		_preview_valid = false
		_state = "error"
		_message = str(result.get("error", {}).get("message", "명령과 현재 문서를 확인하세요."))
	elif committed:
		_preview_valid = false
		_state = "applied"
		_message = "%s · 작업 기록에서 검토하거나 Undo로 되돌릴 수 있습니다." % result.get("commit_id", "적용 완료")
	else:
		_preview_valid = true
		_preview_revision = _revision
		_preview_text = commands.text
		_state = "preview"
		_message = "아직 적용하지 않았습니다. 변경 항목을 검토한 뒤 명령 적용을 누르세요." if _change_count > 0 else "현재 문서와 같은 값입니다. 적용할 변경이 없습니다."
	tabs.current_tab = 0
	_refresh_state()


func _refresh_state() -> void:
	if not is_instance_valid(apply_button): return
	var stale = _preview_valid and (_preview_revision != _revision or _preview_text != commands.text)
	var label = {"draft":"DRAFT", "preview":"READY TO APPLY", "applied":"APPLIED", "error":"NEEDS ATTENTION"}.get(_state, "DRAFT")
	var color = SAGE if _state in ["preview", "applied"] else ERROR_COLOR if _state == "error" else MUTED
	var reason = _message
	if stale:
		label = "STALE PREVIEW"
		color = AMBER
		reason = "문서 revision이 바뀌었습니다. 같은 명령을 다시 검사해 최신 변경안을 확인하세요."
	if not _can_write or _reviewing:
		label = "READ ONLY"
		color = AMBER
		reason = "과거 검토 중입니다. Live 또는 Fork 후 적용하세요." if _reviewing else "Agent 쓰기가 꺼져 있습니다. 변경안 검사는 계속 사용할 수 있습니다."
	if _locked:
		label = "EDITOR BUSY"
		color = AMBER
		reason = "사용자의 편집 동작이 끝나면 변경안을 검사하고 적용할 수 있습니다."
	status_label.text = label
	status_label.add_theme_color_override("font_color", color)
	summary_label.text = "%d개 변경 · %s" % [_change_count, "적용 완료" if _state == "applied" else "현재 문서와 비교"] if _state in ["preview", "applied"] else "명령 배열을 하나의 작업으로 검토합니다."
	context_label.text = "r%d" % _revision if not _preview_valid else "기준 r%d  /  현재 r%d" % [_preview_revision, _revision]
	var guidance: RichTextLabel = get_node("ProposalGuidance")
	guidance.text = reason
	preview_button.disabled = _locked
	apply_button.disabled = _locked or not _can_write or _reviewing or not _preview_valid or stale or _change_count == 0
	commands.editable = not _locked
