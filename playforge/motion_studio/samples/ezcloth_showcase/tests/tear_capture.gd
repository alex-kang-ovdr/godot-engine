extends SceneTree

const SCENE_PATH := "res://demo/paragon_ten.tscn"
const OUTPUT_DIR := "res://../../test-results/tearing"

var scene: Node
var output_path := ""

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	output_path = ProjectSettings.globalize_path(OUTPUT_DIR)
	if DirAccess.make_dir_recursive_absolute(output_path) != OK:
		push_error("Could not create tearing evidence directory: " + output_path)
		quit(1)
		return

	var packed := load(SCENE_PATH) as PackedScene
	if packed == null:
		push_error("Could not load " + SCENE_PATH)
		quit(1)
		return
	scene = packed.instantiate()
	root.add_child(scene)
	for _i in 8:
		await process_frame

	# Hold a fixed rest pose and frame the cape from its rear three-quarter side.
	scene._playing = false
	scene._pending_reset = false
	scene._pose_neutral_standing("sparrow_rogue")
	scene._yaw = 2.48
	scene._pitch = -0.10
	scene._dist = 3.45
	scene._cam_height = 1.04
	scene._update_camera()
	scene._draw_all()
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var initial_path := output_path.path_join("initial.png")
	if image.is_empty() or image.save_png(initial_path) != OK:
		push_error("Could not save initial capture: " + initial_path)
		quit(1)
		return

	var point_count := 0
	if _has_property(scene, "tear"):
		var tear: Variant = scene.get("tear")
		if tear != null and _has_property(tear, "points"):
			point_count = tear.points.size()
	print("TEAR_CAPTURE_INITIAL path=%s points=%d camera=%s" % [initial_path, point_count, str(scene.camera.position)])
	if point_count == 0:
		push_error("Tear surface was not bound during the initial draw")
		quit(1)
		return

	# Orbit a little with a synthetic right drag so the opening is readable in
	# depth while the initial capture retains the original back three-quarter view.
	_right_orbit(Vector2(930, 610), Vector2(958, 618), 4)
	scene._dist = 2.55
	scene._cam_height = 1.04
	scene._update_camera()
	scene._draw_all()
	await RenderingServer.frame_post_draw
	if not _save_image("orbit.png"):
		quit(1)
		return

	var tear: Variant = scene.get("tear")
	var candidates := _lower_mid_candidates(tear.points)
	if candidates.is_empty():
		push_error("No visible lower-mid cape vertex was projected into the capture")
		quit(1)
		return
	var start := Vector2.ZERO
	var grabbed := false
	for candidate in candidates:
		start = candidate.screen
		_send_mouse_button(MOUSE_BUTTON_LEFT, start, true)
		if int(tear.grip) >= 0:
			grabbed = true
			print("TEAR_CAPTURE_GRAB index=%d screen=%s point=%s" % [candidate.index, str(start), str(tear.points[candidate.index])])
			break
		_send_mouse_button(MOUSE_BUTTON_LEFT, start, false)
	if not grabbed:
		push_error("The synthetic click did not grip a free cape vertex")
		quit(1)
		return

	var base_vertices: int = tear.points.size()
	var current := start + Vector2(18, 19)
	_send_mouse_motion(current, current - start, MOUSE_BUTTON_MASK_LEFT)
	_advance_tear_ticks(2)
	await RenderingServer.frame_post_draw
	if not _save_image("held.png"):
		quit(1)
		return
	print("TEAR_CAPTURE_HELD grip=%d pull_pixels=%s points=%d tears=%d" % [tear.grip, str(current-start), tear.points.size(), tear.tear_count])

	var previous := current
	for pixels in [Vector2(72, 64), Vector2(92, 82), Vector2(112, 98)]:
		current = start + pixels
		_send_mouse_motion(current, current - previous, MOUSE_BUTTON_MASK_LEFT)
		previous = current
		var depth: float = tear.get("_depth")
		var world_pull: Vector3 = scene.camera.project_position(current, depth) - scene.camera.project_position(start, depth)
		var requested_pull_m: float = world_pull.length() * sqrt(1.0 + 0.32*0.32)
		print("TEAR_CAPTURE_DRAG pixels=%s requested_pull_m=%.3f" % [str(pixels), requested_pull_m])
		_advance_tear_ticks(3)
		if int(tear.tear_count) > 0:
			break
	if int(tear.grip) >= 0:
		_send_mouse_button(MOUSE_BUTTON_LEFT, current, false)
		_advance_tear_ticks(1)
	for _i in 24:
		_advance_tear_ticks(1)
		if int(tear.tear_count) > 0 and not tear.moving():
			break
	await RenderingServer.frame_post_draw
	if not _save_image("torn.png"):
		quit(1)
		return
	var new_vertices: int = tear.points.size() - base_vertices
	print("TEAR_CAPTURE_RESULT tears=%d base_vertices=%d vertices=%d new_vertices=%d indices=%d grip=%d" % [tear.tear_count, base_vertices, tear.points.size(), new_vertices, tear.indices.size(), tear.grip])
	if int(tear.tear_count) < 1 or new_vertices < 1:
		push_error("The synthetic pull did not create split vertices")
		quit(1)
		return
	for name in ["initial", "held", "torn"]:
		var source := output_path.path_join(name + ".png")
		var alias := output_path.path_join("frame_%02d.png" % (["initial", "held", "torn"].find(name) + 1))
		DirAccess.copy_absolute(source, alias)
	var concat_path := output_path.path_join("tearing.ffconcat")
	var concat := FileAccess.open(concat_path, FileAccess.WRITE)
	if concat == null:
		push_error("Could not write ffmpeg concat list")
		quit(1)
		return
	concat.store_string("ffconcat version 1.0\nfile 'frame_01.png'\nduration 1.25\nfile 'frame_02.png'\nduration 1.25\nfile 'frame_03.png'\nduration 1.25\nfile 'frame_03.png'\n")
	concat.close()
	quit(0)

func _has_property(object: Object, property_name: String) -> bool:
	for property in object.get_property_list():
		if str(property.name) == property_name:
			return true
	return false

func _send_mouse_button(button: int, position: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = position
	event.global_position = position
	event.pressed = pressed
	scene._unhandled_input(event)

func _send_mouse_motion(position: Vector2, relative: Vector2, buttons: int) -> void:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.global_position = position
	event.relative = relative
	event.button_mask = buttons
	scene._unhandled_input(event)

func _left_drag(start: Vector2, finish: Vector2, steps: int) -> void:
	_send_mouse_button(MOUSE_BUTTON_LEFT, start, true)
	var previous := start
	for i in steps:
		var position := start.lerp(finish, float(i + 1) / float(steps))
		_send_mouse_motion(position, position - previous, MOUSE_BUTTON_MASK_LEFT)
		previous = position
	_send_mouse_button(MOUSE_BUTTON_LEFT, finish, false)

func _right_orbit(start: Vector2, finish: Vector2, steps: int) -> void:
	_send_mouse_button(MOUSE_BUTTON_RIGHT, start, true)
	var previous := start
	for i in steps:
		var position := start.lerp(finish, float(i + 1) / float(steps))
		_send_mouse_motion(position, position - previous, MOUSE_BUTTON_MASK_RIGHT)
		previous = position
	_send_mouse_button(MOUSE_BUTTON_RIGHT, finish, false)

func _lower_mid_candidates(points: PackedVector3Array) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	var target := Vector2(560.0, 565.0)
	for i in points.size():
		var world_point: Vector3 = points[i] + scene.rig_primary.position
		if scene.camera.is_position_behind(world_point):
			continue
		var screen: Vector2 = scene.camera.unproject_position(world_point)
		if screen.x < 440 or screen.x > 700 or screen.y < 440 or screen.y > 690:
			continue
		candidates.append({"index": i, "screen": screen, "score": screen.distance_squared_to(target)})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.score) < float(b.score))
	if candidates.size() > 24:
		candidates.resize(24)
	return candidates

func _advance_tear_ticks(count: int) -> void:
	for _i in count:
		scene._physics_process(1.0 / 60.0)

func _save_image(name: String) -> bool:
	var image := root.get_texture().get_image()
	var path := output_path.path_join(name)
	if image.is_empty() or image.save_png(path) != OK:
		push_error("Could not save screenshot " + path)
		return false
	print("TEAR_CAPTURE_SAVED path=%s size=%dx%d" % [path, image.get_width(), image.get_height()])
	return true
