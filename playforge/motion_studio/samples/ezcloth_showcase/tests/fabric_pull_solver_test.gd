extends SceneTree

const Pull = preload("res://scripts/fabric_pull.gd")
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

class FakeSuit extends RefCounted:
	var materials: Array = []
	var _material: ShaderMaterial
	var lace: ShaderMaterial
	var punctures := 0
	func impact(_camera: Camera3D, _screen: Vector2, _front := false) -> Dictionary:
		return {}
	func puncture(_center: Vector3, _radius: float) -> void:
		punctures += 1

func _initialize() -> void:
	call_deferred("_run_test")

func _run_test() -> void:
	if not Cloth.available() or not _run():
		push_error("Fabric pull EzCloth strip, direction, release, pin or rupture behavior mismatch")
		quit(1)
		return
	print("PASS fabric pull EzCloth strip, direction, release, pin and rupture behavior")
	quit(0)

func _run() -> bool:
	var suit := FakeSuit.new()
	var pull := Pull.new()
	pull.setup(suit)
	if not pull._cloth or not pull._cloth.solver:
		return false
	if pull._rest_points.size() != Pull.NODE_COUNT * 2 or pull._cloth.triangles.size() != (Pull.NODE_COUNT - 1) * 6:
		return false
	var camera := Camera3D.new()
	root.add_child(camera)
	var hit := {"world": Vector3(0, 0, -2), "rest": Vector3.ZERO,
		"pins": [[4, 0, 0.65], [6, 1, 0.35]]}
	if not pull.press(camera, Vector2.ZERO, hit):
		return false
	var result := _simulate_and_release(pull) and _rupture(pull, suit)
	camera.queue_free()
	return result

func _simulate_and_release(pull) -> bool:
	pull._axis = Vector3(0.6, 0.0, 0.8).normalized()
	pull._target_distance = 0.060
	for _frame in 36:
		pull.advance(Pull.SUBSTEP)
	if pull.offsets.size() != Pull.NODE_COUNT or pull.contact_pins.size() != 2:
		return false
	var peak := 0.0
	for delta in pull.offsets:
		if not delta.is_finite() or delta.dot(pull._axis) < -0.00001:
			return false
		peak = maxf(peak, delta.length())
	if peak < 0.008 or peak > Pull.MAX_PULL + 0.00001:
		return false
	if pull.offsets[-1].length() > 0.00001:
		return false
	pull.release()
	for _frame in 180:
		pull.advance(Pull.SUBSTEP)
	return not pull.active and pull._pull_distance < Pull.SETTLE_DISTANCE and pull._pull_distance >= 0.0 and pull.offsets[-1].is_zero_approx()

func _rupture(pull, suit: FakeSuit) -> bool:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(640, 480)
	root.add_child(viewport)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var hit := {"world": Vector3(0, 0, -2), "rest": Vector3(0, 0, 0.1), "pins": [[2, 0, 1.0]]}
	if not pull.press(camera, Vector2(320, 240), hit):
		return false
	pull.move(Vector2(400, 240))
	var broken: bool = suit.punctures == 1 and not pull.held
	viewport.queue_free()
	return broken
