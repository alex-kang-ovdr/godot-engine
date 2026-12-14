@tool
extends EditorDock

var studio
var play_after := false
var applied := 0
var run_button: Button
var replay_button: Button

func setup(file: String):
	title = "Motion - "+file
	layout_key = "MotionStudio_"+file.sha256_text().left(16)
	available_layouts = DOCK_LAYOUT_MAIN_SCREEN | DOCK_LAYOUT_FLOATING
	icon_name = "AnimationPlayer"
	default_slot = EditorDock.DOCK_SLOT_MAIN_SCREEN
	var column := VBoxContainer.new()
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(column)
	var bar := HBoxContainer.new()
	column.add_child(bar)
	replay_button = Button.new()
	replay_button.text = "제작 과정 다시 보기"
	replay_button.pressed.connect(replay)
	bar.add_child(replay_button)
	run_button = Button.new()
	run_button.text = "메인 씬 실행 · F5"
	run_button.pressed.connect(play)
	bar.add_child(run_button)
	var host := SubViewportContainer.new()
	host.stretch = true
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(host)
	var viewport := SubViewport.new()
	viewport.gui_embed_subwindows = true
	viewport.own_world_3d = true
	host.add_child(viewport)
	studio = preload("res://addons/motion_studio/map_studio.gd").new()
	viewport.add_child(studio)
	studio.action_applied.connect(count_action)
	studio.document_changed.connect(update_title)
	studio.replay_finished.connect(finished)

func update_title():
	title = "Motion - "+studio.history.file_name
	sync_window()

func sync_window():
	if not is_inside_tree(): return
	var window := get_window()
	if window and window!=EditorInterface.get_base_control().get_window():
		window.title = title

func _update_layout(_layout: DockLayout):
	sync_window.call_deferred()

func count_action(_id):
	applied += 1
	if applied%10==0: print("MotionStudio ",applied," / ",studio.events.size())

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
	run_button.disabled = true
	replay_button.disabled = true
	print("MotionStudio replay ",studio.events.size()," steps")

func finished():
	replay_button.disabled = false
	run_button.disabled = false
	var complete: bool = not studio.failure and applied==studio.events.size()
	print("MotionStudio applied ",applied," / ",studio.events.size()," ",studio.failure)
	if complete and play_after: play.call_deferred()
	play_after = false

func play():
	if not EditorInterface.is_playing_scene():
		print("MotionStudio play ",ProjectSettings.get_setting("application/run/main_scene"))
		EditorInterface.play_main_scene()
