extends "cloth.gd"

const SHEET_LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth_sheet.gdextension"

static func links_available() -> bool:
	if not ClassDB.class_exists("EzClothTen") and FileAccess.file_exists(SHEET_LIBRARY):
		GDExtensionManager.load_extension(SHEET_LIBRARY)
	return ClassDB.class_exists("EzClothTen")

func configure(vertices: PackedVector3Array, indices: PackedInt32Array,
		weights: PackedFloat32Array, cloth: Dictionary) -> bool:
	if not links_available():
		return false
	var next: RefCounted = ClassDB.instantiate("EzClothTen")
	if not next.configure(vertices, indices, weights, cloth):
		return false
	solver = next
	settings = cloth.duplicate(true)
	points = vertices
	triangles = indices
	acceleration = _vector(settings.get("gravity", {"z": -350.0}))
	acceleration += _vector(settings.get("simpleExternalForce", {})) * settings.get("targetFramerate", 60)
	_elapsed = 0.0
	_pending_reset = true
	return true
