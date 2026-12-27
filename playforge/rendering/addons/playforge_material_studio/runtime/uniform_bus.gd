class_name PlayForgeMaterialBus
extends RefCounted

## World-local uniform bus for all PlayForge Material addons.
## Sets only uniforms actually declared on each Shader.

var _targets: Array[WeakRef] = []
var _uniform_cache := {}


func bind(material: Material) -> void:
	var current := material
	while current is ShaderMaterial:
		var sm := current as ShaderMaterial
		_add_unique(sm)
		current = sm.next_pass


func unbind_all() -> void:
	_targets.clear()


func bound_count() -> int:
	_prune()
	return _targets.size()


func set_debug_view_mode(mode: int) -> void:
	_prune()
	for ref in _targets:
		var mat := ref.get_ref() as ShaderMaterial
		if mat and _has_uniform(mat.shader, "debug_view_mode"):
			mat.set_shader_parameter("debug_view_mode", mode)


func update_environment(seconds: float, sun: Vector3, exposure: float, wind: float) -> void:
	_prune()
	var dir := sun.normalized() if not sun.is_zero_approx() else Vector3.UP
	var safe_exposure := maxf(exposure, 0.0)
	var tod_clamp := clampf(exposure, 0.0, 1.0)
	var wind_amp := clampf(wind * 0.24, 0.0, 0.5)
	for ref in _targets:
		var mat := ref.get_ref() as ShaderMaterial
		if not mat or not mat.shader:
			continue
		var names := _get_uniform_names(mat.shader)
		for key in ["pf_time", "ml_time"]:
			if names.has(key):
				mat.set_shader_parameter(key, seconds)
		for key in ["pf_sun_direction", "sun_direction", "sun"]:
			if names.has(key):
				mat.set_shader_parameter(key, dir)
		for key in ["pf_exposure", "exposure"]:
			if names.has(key):
				mat.set_shader_parameter(key, safe_exposure)
		if names.has("ml_tod_clamp"):
			mat.set_shader_parameter("ml_tod_clamp", tod_clamp)
		for key in ["pf_wind", "wind"]:
			if names.has(key):
				mat.set_shader_parameter(key, wind)
		if names.has("ml_wind_amp"):
			mat.set_shader_parameter("ml_wind_amp", wind_amp)


func _add_unique(material: ShaderMaterial) -> void:
	for ref in _targets:
		if ref.get_ref() == material:
			return
	_targets.append(weakref(material))


func _prune() -> void:
	for i in range(_targets.size() - 1, -1, -1):
		if _targets[i].get_ref() == null:
			_targets.remove_at(i)


func _has_uniform(shader: Shader, name: String) -> bool:
	if shader == null:
		return false
	return _get_uniform_names(shader).has(name)


func _get_uniform_names(shader: Shader) -> Dictionary:
	if shader == null:
		return {}
	var key := shader.get_instance_id()
	if _uniform_cache.has(key):
		return _uniform_cache[key]
	var names := {}
	for entry in shader.get_shader_uniform_list():
		if entry is Dictionary and entry.has("name"):
			names[str(entry["name"])] = true
	_uniform_cache[key] = names
	return names
