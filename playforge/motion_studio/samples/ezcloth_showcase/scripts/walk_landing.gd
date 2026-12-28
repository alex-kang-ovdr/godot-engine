extends RefCounted
const Profile = preload("res://scripts/ezcloth_profiles/interaction.gd")
## Footfall impulses are integrated and returned by persistent native cloth patches.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const STEP = Profile.STEP
const LIFT = Profile.LANDING_LIFT
const CONTACT = Profile.LANDING_CONTACT
const DEFAULTS = Profile.LANDING_DEFAULTS
const CENTERS = Profile.LANDING_CENTERS
const RADII = Profile.LANDING_RADII
const REGIONS := ["hip", "thigh"]
var _rest := PackedVector3Array(Profile.REST)
var _indices := PackedInt32Array([0,1,2])
var _weights := PackedFloat32Array([1,1,1])

var parts := 3
var forward := Vector4.ZERO
var lateral := Vector4.ZERO
var offsets := Vector4.ZERO
var _params := [DEFAULTS.duplicate(), DEFAULTS.duplicate()]
var _regions := [Vector4(0,0,0,1), Vector4(0,0,0,1)]
var _patches: Array[Cloth] = []
var _armed := [false, false]
var _height := Vector2.ZERO
var _clock := 0.0
var _suit
var _at_rest := false

func _ready_patches() -> bool:
	if not _patches.is_empty(): return true
	for _i in 4:
		var patch := Cloth.new()
		if not patch.configure(_rest, _indices, _weights, Profile.LANDING_SOLVER):
			_patches.clear()
			return false
		for particle in 3:
			if not patch.solver.set_dynamic_attachment(particle, _rest[particle], Profile.REST_GAIN):
				_patches.clear()
				return false
		if not patch.step(_rest, Transform3D.IDENTITY, [], 0.0, true):
			_patches.clear()
			return false
		_patches.append(patch)
	_update_solver_settings()
	return true

func configure(values: Array) -> void:
	if not _valid_values(values): return
	for region in _params:
		for i in values.size():
			region[i] = clampf(values[i], 0.0 if i % 3 == 0 else 0.5, 2.0)
	_update_solver_settings()

func parameters(part := 0) -> Array:
	return _params[part].duplicate()

func _valid_values(values: Variant) -> bool:
	if not values is Array or values.size() != DEFAULTS.size(): return false
	for value in values:
		if not (value is float or value is int) or not is_finite(value): return false
	return true

func apply_profile(profile: Dictionary) -> bool:
	if profile.has("values"):
		if not _valid_values(profile.values): return false
		configure(profile.values)
		parts = int(profile.get("parts", 3)) if profile.get("enabled", false) else 0
		_regions.fill(Vector4(0,0,0,1))
		return true
	var mask: Variant = profile.get("parts")
	if typeof(mask) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(mask) or mask < 0 or mask > 3 or mask != floorf(mask): return false
	for j in 2:
		var key: String = REGIONS[j]
		var cfg: Variant = profile.get(key)
		if not cfg is Dictionary or not _valid_values(cfg.get("values")): return false
		if not cfg.get("offset") is Array or cfg.offset.size() != 3: return false
		for value in cfg.offset:
			if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(value) or absf(value) > 10: return false
		if typeof(cfg.get("range")) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(cfg.range) or cfg.range < 0.5 or cfg.range > 1.5: return false
		for i in DEFAULTS.size():
			_params[j][i] = clampf(cfg.values[i], 0.0 if i % 3 == 0 else 0.5, 2.0)
		_regions[j] = Vector4(cfg.offset[0] * 0.01, cfg.offset[1] * 0.01, 0.0, cfg.range)
	parts = int(mask)
	_update_solver_settings()
	return true

func _update_solver_settings() -> void:
	for patch_index in _patches.size():
		var region: int = patch_index % 2
		var values: Array = _params[region]
		var damping := Profile.LANDING_DAMPING * (float(values[1]) + float(values[4]) + float(values[7])) / 3.0
		var config := Profile.LANDING_SOLVER.duplicate(true)
		config.damping = damping
		_patches[patch_index].update_settings(config)
		for channel in 3:
			var period: float = float(values[channel * 3 + 2])
			_patches[patch_index].solver.set_dynamic_attachment(channel, _rest[channel], Profile.REST_GAIN / period)

func bind_regions(suit) -> void:
	if _suit != suit: _at_rest = false
	_suit = suit
	if not suit or not suit._material: return
	for j in 2:
		var offset: Vector4 = _regions[j]
		var center: Vector2 = CENTERS[j] + Vector2(offset.x, offset.y)
		center.x = maxf(0.004, center.x)
		var mat: ShaderMaterial = suit._material
		var key: String = "landing_" + REGIONS[j] + "_region"
		if mat.get_meta(key, Vector2.INF) != center:
			mat.set_meta(key, center)
			mat.set_meta(key + "_point", _back_surface(suit, center))
		var point: Vector3 = mat.get_meta(key + "_point")
		var region := Vector4(point.x, point.y, point.z, offset.w * RADII[j])
		suit._material.set_shader_parameter(key, region)
		if suit.lace: suit.lace.set_shader_parameter(key, region)

func _back_surface(suit, xy: Vector2) -> Vector3:
	var mat: ShaderMaterial = suit._material
	var bands: Dictionary = mat.get_meta("landing_bands", {})
	var vertices: PackedVector3Array = suit._rest
	if bands.is_empty():
		var indices: PackedInt32Array = suit._indices
		for k in range(0, indices.size(), 3):
			var a := indices[k]
			var b := indices[k + 1]
			var c := indices[k + 2]
			if maxi(a, maxi(b, c)) >= vertices.size(): continue
			var va := vertices[a]
			var vb := vertices[b]
			var vc := vertices[c]
			if maxf(va.x, maxf(vb.x, vc.x)) < 0.0 or minf(va.z, minf(vb.z, vc.z)) > 0.04: continue
			var low := maxi(35, floori(minf(va.y, minf(vb.y, vc.y)) * 50))
			var high := mini(55, floori(maxf(va.y, maxf(vb.y, vc.y)) * 50))
			for band in range(low, high + 1):
				if not bands.has(band): bands[band] = []
				bands[band].append(Vector3i(a, b, c))
		mat.set_meta("landing_bands", bands)
	var ray := Vector3(xy.x, xy.y, -0.36)
	var best := Vector3(xy.x, xy.y, 0.24)
	var nearest := best
	var distance := INF
	for tri in bands.get(floori(xy.y * 50), []):
		var hit: Variant = Geometry3D.segment_intersects_triangle(ray, Vector3(xy.x, xy.y, 0.24), vertices[tri.x], vertices[tri.y], vertices[tri.z])
		if hit != null:
			if hit.z < best.z: best = hit
		elif best.z >= 0.24:
			for id in [tri.x, tri.y, tri.z]:
				var vertex := vertices[id]
				var d := xy.distance_squared_to(Vector2(vertex.x, vertex.y))
				if vertex.z < 0.04 and d < distance:
					distance = d
					nearest = vertex
	return best if best.z < 0.24 else nearest

func reset(suit) -> void:
	if _at_rest and _suit == suit: return
	_at_rest = true
	_suit = suit
	_armed.fill(false)
	_height = Vector2.ZERO
	_clock = 0.0
	forward = Vector4.ZERO
	lateral = Vector4.ZERO
	offsets = Vector4.ZERO
	for patch in _patches:
		patch.step(_rest, Transform3D.IDENTITY, [], 0.0, true)
	_upload(suit)

func advance(actor, suit, dt: float) -> void:
	_at_rest = false
	_suit = suit
	if not _ready_patches():
		push_error("EzCloth landing patch initialization failed")
		return
	bind_regions(suit)
	if dt <= 0.0: return
	_clock = minf(_clock + dt, Profile.FRAME_CAP)
	while _clock >= STEP:
		_clock -= STEP
		for side in 2:
			var foot: int = actor.bones.LeftFoot if side == 0 else actor.bones.RightFoot
			var height: float = actor.rig.get_bone_global_pose(foot).origin.y * actor.unit - actor.ankle_height()
			var landed: bool = _armed[side] and height <= CONTACT and height < _height[side]
			if height > LIFT: _armed[side] = true
			elif landed: _armed[side] = false
			_height[side] = height
			if landed:
				for region in 2:
					if (parts & (1 << region)) == 0: continue
					var patch: Cloth = _patches[side * 2 + region]
					var values: Array = _params[region]
					for channel in 3:
						var amount: float = float(values[channel * 3])
						var axis := Vector3.RIGHT if channel == 0 else (Vector3.FORWARD if channel == 1 else Vector3.UP)
						patch.solver.apply_local_force(channel, -axis * (Profile.IMPULSE / STEP) * amount)
		for patch_index in _patches.size():
			var region: int = patch_index % 2
			if (parts & (1 << region)) == 0:
				_patches[patch_index].step(_rest, Transform3D.IDENTITY, [], 0.0, true)
			else:
				_patches[patch_index].step(_rest, Transform3D.IDENTITY, [], STEP, false)
		_update_outputs()
	_upload(suit)

func _update_outputs() -> void:
	forward = Vector4.ZERO
	lateral = Vector4.ZERO
	offsets = Vector4.ZERO
	for side in 2:
		for region in 2:
			var patch_index := side * 2 + region
			if (parts & (1 << region)) == 0: continue
			var patch: Cloth = _patches[patch_index]
			var slot := side * 2 + region
			lateral[slot] = patch.points[0].x - _rest[0].x
			offsets[slot] = patch.points[2].y - _rest[2].y
			forward[slot] = patch.points[1].z - _rest[1].z

func _upload(suit) -> void:
	if not suit: return
	for mat in [suit._material, suit.lace]:
		if not mat: continue
		mat.set_shader_parameter("landing_forward", forward)
		mat.set_shader_parameter("landing_lateral", lateral)
		mat.set_shader_parameter("landing_offsets", offsets)
