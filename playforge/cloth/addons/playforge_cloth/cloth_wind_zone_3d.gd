@tool
class_name ClothWindZone3D
extends Node3D

@export var wind_direction: Vector3 = Vector3(1.0, 0.0, 0.0)
@export var wind_speed: float = 0.0
@export var turbulence: float = 0.25
@export var frequency: float = 1.5
@export var moving_wind_factor: float = 0.35


func apply_to_world(cloth_world: Object) -> void:
	if cloth_world == null:
		return
	var world_dir: Vector3 = (global_transform.basis * wind_direction).normalized()
	if world_dir.length_squared() < 0.25:
		world_dir = Vector3(1.0, 0.0, 0.0)
	cloth_world.call("set_wind", world_dir, wind_speed, turbulence, frequency, moving_wind_factor)
