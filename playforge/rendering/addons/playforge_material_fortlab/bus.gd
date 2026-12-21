extends RefCounted

## One bus per world. Materials remain usable without project-global shader settings.
var _targets: Array[WeakRef] = []


func bind(material: ShaderMaterial) -> void:
	for target in _targets:
		if target.get_ref() == material:
			return
	_targets.append(weakref(material))


func update(seconds: float, sun: Vector3, exposure: float, wind: float) -> void:
	for i in range(_targets.size() - 1, -1, -1):
		var mat := _targets[i].get_ref() as ShaderMaterial
		if not mat:
			_targets.remove_at(i)
			continue
		mat.set_shader_parameter("ml_time", seconds)
		mat.set_shader_parameter("sun", sun.normalized() if not sun.is_zero_approx() else Vector3.UP)
		mat.set_shader_parameter("exposure", maxf(exposure, 0.0))
		mat.set_shader_parameter("wind", wind)
		mat.set_shader_parameter("ml_wind_amp", clampf(wind * 0.24, 0.0, 0.5))
		mat.set_shader_parameter("ml_tod_clamp", clampf(exposure, 0.0, 1.0))
