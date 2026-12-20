class_name ClothHistory
extends RefCounted

const MAX_ENTRIES := 64

var _undo_stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []
var _current := {}
var _has_current := false

func reset(state: Dictionary) -> void:
	_undo_stack.clear()
	_redo_stack.clear()
	_current = state.duplicate(true)
	_has_current = true

func push(label: String, state: Dictionary) -> void:
	var next := state.duplicate(true)
	if not _has_current:
		_current = next
		_has_current = true
		return
	if next == _current:
		return
	_undo_stack.append({"label": label, "state": _current.duplicate(true)})
	if _undo_stack.size() > MAX_ENTRIES:
		_undo_stack.remove_at(0)
	_redo_stack.clear()
	_current = next

func can_undo() -> bool:
	return not _undo_stack.is_empty()

func can_redo() -> bool:
	return not _redo_stack.is_empty()

func undo_count() -> int:
	return _undo_stack.size()

func redo_count() -> int:
	return _redo_stack.size()

func peek_undo_label() -> String:
	return str(_undo_stack[-1].label) if not _undo_stack.is_empty() else ""

func peek_redo_label() -> String:
	return str(_redo_stack[-1].label) if not _redo_stack.is_empty() else ""

func undo() -> Dictionary:
	if _undo_stack.is_empty():
		return {}
	var entry: Dictionary = _undo_stack.pop_back()
	_redo_stack.append({"label": str(entry.label), "state": _current.duplicate(true)})
	_current = entry.state.duplicate(true)
	return _current.duplicate(true)

func redo() -> Dictionary:
	if _redo_stack.is_empty():
		return {}
	var entry: Dictionary = _redo_stack.pop_back()
	_undo_stack.append({"label": str(entry.label), "state": _current.duplicate(true)})
	_current = entry.state.duplicate(true)
	return _current.duplicate(true)
