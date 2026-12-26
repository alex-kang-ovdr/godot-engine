extends RefCounted
## Ankle contacts drive a short damped response in the suit, never the leg IK.
const LIFT := 0.050
const CONTACT := 0.010
const SETTLE := 0.5
# Each row is strength, damping and period. Order matches the mobile grid.
const DEFAULTS := [0.55,1.0,1.0, 0.45,1.0,1.0, 1.0,1.0,1.0]
const HIP := 1
const THIGH := 2
var parts := HIP | THIGH
const CENTERS := [Vector2(0.094,0.985), Vector2(0.104,0.812)]
const RADII := [0.15, 0.20]
const REGIONS := ["hip", "thigh"]
var _params := [DEFAULTS.duplicate(), DEFAULTS.duplicate()]
var _regions := [Vector4(0,0,0,1), Vector4(0,0,0,1)]
var _region_dirty := true
var forward := Vector4.ZERO
var lateral := Vector4.ZERO
var _armed := [false, false]
var _height := Vector2.ZERO
var _age := Vector2(SETTLE, SETTLE)
var _gain := Vector2.ZERO
var offsets := Vector4.ZERO # left hip/thigh, right hip/thigh

func _valid_values(values: Variant) -> bool:
	if not values is Array or values.size() != DEFAULTS.size(): return false
	for value in values:
		if not (value is float or value is int) or not is_finite(value): return false
	return true

func configure(values: Array) -> void:
	if not _valid_values(values): return
	for region in _params:
		for i in values.size():
			region[i] = clampf(values[i], 0.0 if i % 3 == 0 else 0.5, 2.0)

func parameters(part := 0) -> Array:
	return _params[part].duplicate()

func apply_profile(profile: Dictionary) -> bool:
	if profile.has("values"):
		if not _valid_values(profile["values"]): return false
		configure(profile["values"])
		parts = int(profile.get("parts",3)) if profile.get("enabled",false) else 0
		_regions.fill(Vector4(0,0,0,1))
	else:
		# JSON numbers arrive as floats. Validate before converting the bit mask.
		var mask: Variant = profile.get("parts")
		if typeof(mask) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(mask): return false
		if mask < 0 or mask > 3 or mask != floorf(mask): return false
		for key in REGIONS:
			var cfg: Variant = profile.get(key)
			if not cfg is Dictionary or not _valid_values(cfg.get("values")): return false
			if not cfg.get("offset") is Array or cfg.offset.size() != 3: return false
			for v in cfg.offset:
				if typeof(v) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(v) or absf(v)>10: return false
			if typeof(cfg.get("range")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(cfg.range) or cfg.range < 0.5 or cfg.range > 1.5: return false
		parts = int(profile.parts)
		for j in 2:
			var cfg: Dictionary = profile[REGIONS[j]]
			for i in DEFAULTS.size():
				_params[j][i] = clampf(cfg["values"][i], 0.0 if i % 3 == 0 else 0.5, 2.0)
			_regions[j] = Vector4(cfg.offset[0]*0.01,cfg.offset[1]*0.01,0.0,cfg.range)
	_region_dirty = true
	return true

# Index the rear garment once per material. Slider changes only query the
# matching horizontal band, never the per-frame solver or a skinned mesh.
func _back_surface(suit, xy: Vector2) -> Vector3:
	var mat: ShaderMaterial = suit._material
	var bands: Dictionary = mat.get_meta("landing_bands", {})
	var vertices: PackedVector3Array = suit._rest
	if bands.is_empty():
		var indices: PackedInt32Array = suit._indices
		for k in range(0,indices.size(),3):
			var a := indices[k]
			var b := indices[k+1]
			var c := indices[k+2]
			if maxi(a,maxi(b,c)) >= vertices.size(): continue
			var va := vertices[a]
			var vb := vertices[b]
			var vc := vertices[c]
			if maxf(va.x,maxf(vb.x,vc.x)) < 0.0 or minf(va.z,minf(vb.z,vc.z)) > 0.04: continue
			var low := maxi(35,floori(minf(va.y,minf(vb.y,vc.y))*50))
			var high := mini(55,floori(maxf(va.y,maxf(vb.y,vc.y))*50))
			for band in range(low,high+1):
				if not bands.has(band): bands[band] = []
				bands[band].append(Vector3i(a,b,c))
		mat.set_meta("landing_bands", bands)
	var ray := Vector3(xy.x,xy.y,-0.36)
	var best := Vector3(xy.x,xy.y,0.24)
	var nearest := best
	var distance := INF
	for tri in bands.get(floori(xy.y*50),[]):
		var hit: Variant = Geometry3D.segment_intersects_triangle(ray,Vector3(xy.x,xy.y,0.24),vertices[tri.x],vertices[tri.y],vertices[tri.z])
		if hit != null:
			if hit.z < best.z: best = hit
		elif best.z >= 0.24:
			for id in [tri.x,tri.y,tri.z]:
				var v := vertices[id]
				var d := xy.distance_squared_to(Vector2(v.x,v.y))
				if v.z < 0.04 and d < distance:
					distance = d
					nearest = v
	return best if best.z < 0.24 else nearest

func bind_regions(suit) -> void:
	if not suit._material: return
	for j in 2:
		var offset: Vector4 = _regions[j]
		var xy: Vector2 = CENTERS[j] + Vector2(offset.x,offset.y)
		xy.x = maxf(0.004,xy.x)
		var key := "landing_" + str(REGIONS[j]) + "_region"
		var mat: ShaderMaterial = suit._material
		if mat.get_meta(key,Vector2.INF) != xy:
			mat.set_meta(key,xy)
			mat.set_meta(key+"_point",_back_surface(suit,xy))
		var center: Vector3 = mat.get_meta(key+"_point")
		var region := Vector4(center.x,center.y,center.z,offset.w * RADII[j])
		mat.set_shader_parameter(key,region)
		if suit.lace: suit.lace.set_shader_parameter(key,region)
	_region_dirty = false

func reset(suit) -> void:
	_armed.fill(false)
	_height = Vector2.ZERO
	_age = Vector2(SETTLE, SETTLE)
	_upload(suit, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO)

func advance(actor, suit, dt: float) -> void:
	if _region_dirty: bind_regions(suit)
	var x := Vector4.ZERO
	var y := Vector4.ZERO
	var z := Vector4.ZERO
	for i in 2:
		var foot: int = actor.bones.LeftFoot if i == 0 else actor.bones.RightFoot
		var h: float = actor.rig.get_bone_global_pose(foot).origin.y * actor.unit - actor.ankle_height()
		if h > LIFT:
			_armed[i] = true
		elif _armed[i] and h <= CONTACT and h < _height[i]:
			_armed[i] = false
			_gain[i] = clampf((_height[i] - h) / dt / 0.28, 0.72, 1.15)
			_age[i] = 0.0
		_height[i] = h
		if _age[i] >= SETTLE: continue
		_age[i] += dt
		var t := _age[i]
		# Thigh reacts first. The softer hip follows, then rebounds more slowly.
		var lag := maxf(0.0, t - 0.018)
		# Fade the tail even at low damping so the next footfall starts cleanly.
		var gain := _gain[i] * (1.0 - smoothstep(0.42, SETTLE, t))
		for j in 2:
			if (parts & (1 << j)) == 0: continue
			var time := lag if j == 0 else t
			var amplitude := gain * (-0.031 if j == 0 else -0.023)
			var decay := time * (-8.5 if j == 0 else -10.0)
			var phase := time * (27.0 if j == 0 else 34.0)
			z[2*i+j] = _wave(_params[j], 0, amplitude, decay, phase)
			x[2*i+j] = _wave(_params[j], 3, amplitude, decay, phase)
			y[2*i+j] = _wave(_params[j], 6, amplitude, decay, phase)
	_upload(suit, z, x, y)

func _wave(values: Array, row: int, gain: float, decay: float, phase: float) -> float:
	if values[row] == 0.0: return 0.0
	return gain * values[row] * exp(decay * values[row+1]) * sin(phase / values[row+2])

func _upload(suit, z: Vector4, x: Vector4, y: Vector4) -> void:
	if forward == z and lateral == x and offsets == y: return
	forward = z
	lateral = x
	offsets = y
	for mat in [suit._material, suit.lace]:
		if not mat: continue
		mat.set_shader_parameter("landing_forward", z)
		mat.set_shader_parameter("landing_lateral", x)
		mat.set_shader_parameter("landing_offsets", y)
