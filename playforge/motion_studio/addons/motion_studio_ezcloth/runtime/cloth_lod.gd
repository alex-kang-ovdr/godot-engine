extends RefCounted
## Reusable LOD policy for EzCloth. One instance can be shared by a showcase
## controller or used directly by Cloth; no scene tree dependency is required.

const MAX_LEVEL := 4
const AUTO := -99

## Values are deliberately editable at runtime. Level 0 means native baseline.
var presets: Dictionary = {
	1: {"target_framerate": 60, "sub_steps": 2, "iterations": 3, "enable_standard": true, "enable_stretch": true, "enable_bend": true, "enable_reference_pose": false},
	2: {"target_framerate": 30, "sub_steps": 1, "iterations": 2, "enable_standard": true, "enable_stretch": true, "enable_bend": false, "enable_reference_pose": false},
	3: {"target_framerate": 15, "sub_steps": 1, "iterations": 1, "enable_standard": true, "enable_stretch": false, "enable_bend": false, "enable_reference_pose": false},
}
## Distance cutoffs map monotonically to levels 1..4.
var distance_thresholds := PackedFloat32Array([5.0, 10.0, 20.0, 35.0])
## Character name -> int level, or {"cloth": int, "collision": int}.
var character_mappings: Dictionary = {}
var global_cloth_override := AUTO
var global_collision_override := AUTO
## Part name -> int or {"cloth": int, "collision": int}; takes precedence.
var part_overrides: Dictionary = {}
## An incoming character index can map to different cloth and collision levels.
var character_levels: Dictionary = {}

func resolve_level(level: int, part: String = "") -> Dictionary:
	var mapped = character_levels.get(level, level)
	return _resolve(_mapped_value(mapped, "cloth", level), _mapped_value(mapped, "collision", level), part)

func _override(value: Variant, inherited: int, automatic: int) -> int:
	if (value is String and value == "auto") or (value is int and value == AUTO):
		return automatic
	return int(value) if value is int else inherited


func set_preset(level: int, values: Dictionary) -> bool:
	if level < 1 or level > 3:
		return false
	var clean := {}
	for key in ["target_framerate", "sub_steps", "iterations"]:
		if values.has(key):
			clean[key] = int(values[key])
	for key in ["enable_standard", "enable_stretch", "enable_bend", "enable_reference_pose"]:
		if values.has(key):
			clean[key] = bool(values[key])
	if not clean.has("enable_reference_pose"):
		for alias in ["enableDistanceSpring", "enable_distance_spring", "enableReferencePose", "enable_distance", "enableDistance", "enable_local_range", "enableLocalRange"]:
			if values.has(alias):
				clean.enable_reference_pose = bool(values[alias])
				break
	if clean.has("target_framerate") and (clean.target_framerate < 1 or clean.target_framerate > 240):
		return false
	if clean.has("sub_steps") and (clean.sub_steps < 1 or clean.sub_steps > 16):
		return false
	if clean.has("iterations") and (clean.iterations < 1 or clean.iterations > 64):
		return false
	presets[level] = clean
	return true

func set_distance_thresholds(values: PackedFloat32Array) -> bool:
	if values.size() != 4:
		return false
	var previous := -1.0
	for value in values:
		if not is_finite(value) or value < 0.0 or value <= previous:
			return false
		previous = value
	distance_thresholds = values.duplicate()
	return true

func _valid_level(level: int) -> bool:
	return level >= 0 and level <= MAX_LEVEL

func _mapped_value(value: Variant, kind: String, fallback: int) -> int:
	if value is Dictionary:
		return int(value.get(kind, fallback))
	return int(value) if value is int else fallback

func resolve(character: String, distance: float, part: String = "") -> Dictionary:
	var auto_cloth := 0
	var auto_collision := 0
	if not character.is_empty() and character_mappings.has(character):
		var mapped = character_mappings[character]
		auto_cloth = _mapped_value(mapped, "cloth", 0)
		auto_collision = _mapped_value(mapped, "collision", auto_cloth)
	elif is_finite(distance) and distance >= 0.0:
		for i in distance_thresholds.size():
			if distance >= distance_thresholds[i]:
				auto_cloth = i + 1
				auto_collision = i + 1
	return _resolve(auto_cloth, auto_collision, part)

func _resolve(auto_cloth: int, auto_collision: int, part: String) -> Dictionary:
	var c := _override(global_cloth_override, auto_cloth, auto_cloth)
	var k := _override(global_collision_override, auto_collision, auto_collision)
	var part_value = part_overrides.get(part, {})
	if part_value is Dictionary:
		c = _override(part_value.get("cloth"), c, auto_cloth)
		k = _override(part_value.get("collision"), k, auto_collision)
	elif part_value is int:
		c = _override(part_value, c, auto_cloth)
		k = _override(part_value, k, auto_collision)
	return {"cloth": clampi(c, 0, MAX_LEVEL), "collision": clampi(k, -1, MAX_LEVEL)}

func settings_for(level: int) -> Dictionary:
	if level <= 0 or level >= MAX_LEVEL:
		return {}
	return (presets.get(level, {}) as Dictionary).duplicate(true)

## Apply to an EzCloth wrapper or a native solver. Return false for unsupported APIs.
func apply(target: Object, character: String, distance: float, part: String = "") -> Dictionary:
	var levels := resolve(character, distance, part)
	if target.has_method("apply_lod_settings"):
		if not target.apply_lod_settings(levels.cloth, levels.collision, settings_for(levels.cloth)):
			return {}
		return levels
	var solver: Object = target
	for property in target.get_property_list():
		if property.name == "solver":
			var candidate = target.get("solver")
			if candidate != null:
				solver = candidate
			break
	if solver == null:
		return {}
	if not solver.has_method("set_lod_settings"):
		return {}
	solver.set_lod_settings(settings_for(levels.cloth))
	if solver.has_method("set_collision_lod"):
		solver.set_collision_lod(levels.collision)
	return levels

## Bake bind-space skin samples once at import, using the same driver indices
## that set_driver_poses() receives. A vertex can belong to both sides of a joint.
## Supply only the body surface and bones that should participate in collision.
static func skin_hulls(vertices: PackedVector3Array, joints: PackedInt32Array,
		weights: PackedFloat32Array, inverse_bind: Array[Transform3D],
		selected: PackedInt32Array, min_weight := 0.25) -> Array:
	if vertices.is_empty() or weights.size() != joints.size() or joints.size() % vertices.size() != 0:
		return []
	var stride := int(joints.size() / vertices.size())
	if stride < 1 or stride > 8 or not is_finite(min_weight) or min_weight <= 0 or min_weight > 1:
		return []
	var clouds := {}
	for bone in selected:
		if bone < 0 or bone >= inverse_bind.size() or not inverse_bind[bone].is_finite():
			return []
		clouds[bone] = PackedVector3Array()
	for i in vertices.size():
		if not vertices[i].is_finite():
			return []
		for j in stride:
			var index := i * stride + j
			var bone := joints[index]
			if not clouds.has(bone) or not is_finite(weights[index]) or weights[index] < min_weight:
				continue
			clouds[bone].append(inverse_bind[bone] * vertices[i])
	var result := []
	for bone in clouds:
		if clouds[bone].size() < 4:
			continue
		for level in 3:
			result.append({"type": "hull", "points": clouds[bone], "planes": 64 >> level,
				"source": bone, "lod_mask": 1 << level})
	return result
