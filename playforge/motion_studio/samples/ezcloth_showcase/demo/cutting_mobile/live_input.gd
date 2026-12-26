extends RefCounted
## Remote pointers share the simulation, never the local camera or pointer state.

var owners: Dictionary = {} # continuous tool -> peer id
var _starts: Dictionary = {} # peer + stroke tool -> offset in viewport heights
var _cameras: Dictionary = {}

func _camera(lab, tool: String, view: Array) -> Camera3D:
	var cam: Camera3D = _cameras.get(tool)
	if not is_instance_valid(cam):
		cam = Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.current = false
		lab.add_child(cam)
		_cameras[tool] = cam
	# Reconstruct the sender's view relative to the receiver's actor rotation.
	cam.rotation = Vector3(-view[2], view[1] + lab.turntable.rotation.y - view[5], 0)
	cam.position = Vector3(0, view[3], 0) + cam.basis.z * 3.0
	cam.size = view[4]
	return cam

func receive(lab, e: Array) -> void:
	if e.size() != 7 or e[0] != "peer" or not lab.suit: return
	var id: String = e[1]
	var phase: String = e[2]
	var tool: String = e[3]
	if phase not in ["down", "move", "up", "cancel"]: return
	if tool not in ["suit", "hair", "press", "pull", "water"]: return
	var stroke := tool == "suit" or tool == "hair"
	var key := id + ":" + tool
	if phase == "cancel":
		if stroke:
			_starts.erase(key)
		elif owners.get(tool) == id:
			lab.release_hold(tool)
			owners.erase(tool)
			lab._damage_changed()
		return
	if not e[6] is Array or e[6].size() != 6: return
	var view: Array = e[6]
	var viewport: Vector2 = lab.get_viewport().get_visible_rect().size
	var origin := Vector2(viewport.x * 0.5, 0.0)
	var offset := Vector2((e[4] - 0.5) * view[0], e[5])
	var p := origin + offset * viewport.y
	if stroke:
		if phase == "down":
			_starts[key] = offset
		elif phase == "up" and _starts.has(key):
			var first: Vector2 = _starts[key]
			_starts.erase(key)
			lab.stroke_at(tool, _camera(lab, tool, view), origin + first * viewport.y, p)
			lab._damage_changed()
		return
	if phase == "down":
		if owners.has(tool): return
		# The relay may grant a peer the tool before a local rejection arrives.
		lab.release_hold(tool)
		owners[tool] = id
		lab.begin_hold(tool, _camera(lab, tool, view), p)
		lab._damage_changed()
	elif owners.get(tool) == id:
		if phase == "move":
			if tool == "pull": lab.move_pull(_camera(lab, tool, view), p)
			elif tool == "press": lab.pressure.move(_camera(lab, tool, view), p)
			# The water jet keeps firing at the point picked on down.
		elif phase == "up":
			if tool == "pull" and lab.pull.held:
				_camera(lab, tool, view)
				lab.pull.move(p)
			lab.release_hold(tool)
			owners.erase(tool)
			lab._damage_changed()

func clear(lab) -> void:
	for tool in owners:
		lab.release_hold(tool)
	owners.clear()
	_starts.clear()
	# Reuse these cameras. In-flight water shots still reference their camera.
