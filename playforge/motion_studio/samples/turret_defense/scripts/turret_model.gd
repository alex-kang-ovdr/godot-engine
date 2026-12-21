extends Resource
## One turret kind, Kepler3D asset contract:
##   * one mesh, mount origin at (0,0,0), 1 tile = 1 unit, -Z = forward
##   * COLOR.r = yaw weight, COLOR.gba = barrel 0/1/2 masks
##   * every surface uses shaders/kepler_module_mask_instanced.gdshader
## Motion values default to Kepler Flight / PartTuning defaults (see kepler_specs.gd).

const SHADER := preload("res://shaders/kepler_module_mask_instanced.gdshader")

enum RecoilMode { BARREL_ONLY, WEAPON_PIECE, NONE }

@export var id: StringName = &"turret"
@export var mesh: ArrayMesh
@export var source_path := ""

@export_group("Weapon")
@export var turret_slew := 2.6 # rad/s
@export var reload := 1.3
@export var burst_interval := 0.0 # 0 = all muzzles fire together
@export var aim_tolerance := 0.13 # rad, Flight fires when |heading - target| < this
@export var muzzles := PackedVector3Array() # pivot space, Muzzle0..n

@export_group("Recoil")
@export var recoil_mode := RecoilMode.BARREL_ONLY
@export var recoil_distance := 0.2
@export var recoil_time := 0.315
@export var recoil_kick := 0.055

@export_group("LOD")
## > 1: mesh carries authored LODs (load_lod_chain); build_lods() must not replace them.
@export var authored_lods := 0
@export var lod_screen_sizes := PackedFloat32Array()
@export var lod_triangles := PackedInt32Array()

@export_group("Gameplay")
@export var max_hp := 100.0
@export var damage := 12.0 # per barrel shot
@export var weapon_range := 23.0 # scene units


## Damage of one salvo (every barrel; turrets without recoil barrels count as one shot).
func salvo_damage() -> float:
	return damage * float(maxi(barrel_count(), 1))


func barrel_count() -> int:
	return mini(muzzles.size(), 3)


## Column k: unit direction RecoilPivot - Muzzle (RecoilPivot = (m.x, m.y, 0)), Kepler _add_muzzles.
func recoil_axes() -> Basis:
	var cols: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	for k in barrel_count():
		var m := muzzles[k]
		cols[k] = (Vector3(m.x, m.y, 0.0) - m).normalized()
	return Basis(cols[0], cols[1], cols[2])


## ModuleVisual.recoil_vector clamp: max(0, |RecoilPivot - Muzzle| - 0.005).
func recoil_max() -> Vector3:
	var out := Vector3.ZERO
	for k in barrel_count():
		out[k] = maxf(0.0, absf(muzzles[k].z) - 0.005)
	return out


## ModuleVisual._pose with default tuning: barrel_origin = RecoilPivot base, translation = 0,
## barrel_yaw = atan2(axis.x, -axis.z) = 0. Kepler always sets these; Godot's unset mat3 is identity.
func barrel_origins() -> Basis:
	var cols: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	for k in barrel_count():
		cols[k] = Vector3(muzzles[k].x, muzzles[k].y, 0.0)
	return Basis(cols[0], cols[1], cols[2])


func barrel_angles() -> Vector3:
	var out := Vector3.ZERO
	for k in barrel_count():
		var axis := muzzles[k] - Vector3(muzzles[k].x, muzzles[k].y, 0.0)
		out[k] = atan2(axis.x, -axis.z) if Vector2(axis.x, axis.z).length_squared() > 0.000001 else 0.0
	return out


func barrel_fire_delay() -> Vector3:
	return Vector3(0.0, burst_interval, 2.0 * burst_interval)


## Time from the first shot until the last barrel has returned.
func salvo_duration() -> float:
	return recoil_time + burst_interval * float(maxi(barrel_count() - 1, 0))


func materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	if mesh:
		for s in mesh.get_surface_count():
			var m := mesh.surface_get_material(s) as ShaderMaterial
			if m:
				out.append(m)
	return out


## Push the per-kind motion uniforms into every surface material.
func apply_motion_uniforms() -> void:
	for m in materials():
		m.set_shader_parameter(&"turret_slew", turret_slew)
		m.set_shader_parameter(&"recoil_axes", recoil_axes())
		m.set_shader_parameter(&"recoil_max", recoil_max())
		m.set_shader_parameter(&"recoil_distance", recoil_distance)
		m.set_shader_parameter(&"recoil_time", recoil_time)
		m.set_shader_parameter(&"recoil_kick", recoil_kick)
		m.set_shader_parameter(&"barrel_fire_delay", barrel_fire_delay())
		m.set_shader_parameter(&"recoil_mode", int(recoil_mode))
		m.set_shader_parameter(&"barrel_origins", barrel_origins())
		m.set_shader_parameter(&"barrel_translations", Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO))
		m.set_shader_parameter(&"barrel_angles", barrel_angles())


## Rebuilds mesh with automatic LODs (meshoptimizer index simplification via ImporterMesh).
## Vertices, and so the COLOR motion mask and UVs, are kept; only index buffers shrink.
## Returns the number of LOD levels of the first surface.
func build_lods(normal_merge_angle := 25.0) -> int:
	if mesh == null:
		return 0
	if authored_lods > 1:
		return authored_lods - 1
	var im := ImporterMesh.new()
	for s in mesh.get_surface_count():
		im.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(s), [], {},
			mesh.surface_get_material(s), mesh.surface_get_name(s))
	im.generate_lods(normal_merge_angle, 60.0, [])
	var lods := im.get_surface_lod_count(0) if im.get_surface_count() > 0 else 0
	mesh = im.get_mesh()
	return lods
