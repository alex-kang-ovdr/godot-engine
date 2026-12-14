@tool
extends EditorDock

var studio
var play_after := false
var applied := 0

signal dock_toggle_requested(tab)
signal play_main_requested

func setup(file: String, slot_index := 1):
	title = "Motion - " + file
	layout_key = "MotionStudio_%d_%s" % [slot_index, file.sha256_text().left(12)]
	if ClassDB.class_has_integer_constant("EditorDock", "DOCK_LAYOUT_MAIN_SCREEN"):
		available_layouts = ClassDB.class_get_integer_constant("EditorDock", "DOCK_LAYOUT_MAIN_SCREEN") | DOCK_LAYOUT_FLOATING
	else:
		available_layouts = DOCK_LAYOUT_VERTICAL | DOCK_LAYOUT_HORIZONTAL | DOCK_LAYOUT_FLOATING
	default_slot = EditorDock.DOCK_SLOT_NONE
	closable = true
	transient = true
	global = false
	icon_name = "AnimationPlayer"

	var host := SubViewportContainer.new()
	host.stretch = true
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(host)
	var viewport := SubViewport.new()
	viewport.gui_embed_subwindows = true
	viewport.own_world_3d = true
	host.add_child(viewport)
	studio = preload("res://addons/motion_studio/map_studio.gd").new()
	viewport.add_child(studio)
	studio.action_applied.connect(count_action)
	studio.document_changed.connect(update_title)
	studio.replay_finished.connect(finished)
	if studio.has_signal("editor_dock_toggle_requested"):
		studio.editor_dock_toggle_requested.connect(func(): dock_toggle_requested.emit(self))
	if studio.has_signal("editor_play_main_requested"):
		studio.editor_play_main_requested.connect(func(): play_main_requested.emit())

func update_title():
	if not is_instance_valid(studio):
		return
	var fname: String = str(studio.history.file_name)
	title = "Motion - " + (fname if fname != "" else "Untitled")
	sync_window()

func is_floating() -> bool:
	if not is_inside_tree():
		return false
	var window := get_window()
	var base := EditorInterface.get_base_control()
	var base_window := base.get_window() if is_instance_valid(base) else null
	return is_instance_valid(window) and is_instance_valid(base_window) and window != base_window

func configure_floating_window(win_size := Vector2i(1440, 860)):
	if not is_inside_tree():
		return
	var window := get_window()
	var base := EditorInterface.get_base_control()
	var base_window := base.get_window() if is_instance_valid(base) else null
	if not is_instance_valid(window) or window == base_window:
		return
	window.title = title
	var target_size := win_size
	var scr := DisplayServer.window_get_current_screen(window.get_window_id())
	var usable := DisplayServer.screen_get_usable_rect(scr)
	if usable.size.x > 0 and usable.size.y > 0:
		target_size = Vector2i(mini(win_size.x, usable.size.x - 40), mini(win_size.y, usable.size.y - 60))
		window.size = target_size
		window.position = usable.position + (usable.size - target_size) / 2
	else:
		window.size = target_size

func sync_window():
	if not is_inside_tree(): return
	var window := get_window()
	if window and window != EditorInterface.get_base_control().get_window():
		window.title = title

func _update_layout(_layout: DockLayout):
	sync_window.call_deferred()

func count_action(_id):
	applied += 1
	if applied % 10 == 0: print("MotionStudio ", applied, " / ", studio.events.size())

func replay():
	if studio.replaying: return
	make_visible()
	applied = 0
	studio.failure = ""
	studio.begin_replay()
	if not studio.replaying:
		play_after = false
		push_error(studio.failure)
		return
	print("MotionStudio replay ", studio.events.size(), " steps")

func finished():
	var complete: bool = not studio.failure and applied == studio.events.size()
	print("MotionStudio applied ", applied, " / ", studio.events.size(), " ", studio.failure)
	if complete and play_after: play.call_deferred()
	play_after = false

func play():
	play_main_requested.emit()
