extends RefCounted

const ROOT := "res://demo/npr/private/house/"
const MESH_FILE := ROOT + "SM_CH_Exterior_House.glb"
const TEXTURES := {
	"MI_CH_Roof": "T_CH_Roof_D.png",
	"MI_CH_Glass_dark": "T_CH_Wood2_D.png",
}
const NORMALS := {"MI_CH_Roof": "T_CH_Roof_N.png"}

func available() -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return false
	if not FileAccess.file_exists(MESH_FILE):
		return false
	for texture in TEXTURES.values() + NORMALS.values() + ["T_CH_Wood6_R.png"]:
		if not FileAccess.file_exists(ROOT + texture):
			return false
	return true

func spawn(lab) -> void:
	var source: Mesh = lab.local.static_mesh(MESH_FILE)
	if not source:
		push_error("Could not load Cartoon House static mesh")
		return
	var instance := MeshInstance3D.new()
	instance.mesh = source
	for surface in instance.mesh.get_surface_count():
		var original := source.surface_get_material(surface) as BaseMaterial3D
		var slot := original.resource_name if original else ""
		var color := original.albedo_color if original else Color.WHITE
		if slot == "WorldGridMaterial":
			color = Color("457985")
		elif slot == "MI_Wall_white":
			color = Color("ffebc4")
		elif slot == "MI_CH_Glass_dark":
			color = Color("6696b3")
		elif slot == "M_Simple":
			color = Color("ead7b5")
		var roughness := original.roughness if original else 0.82
		var material: Material = lab._material(1, color, roughness, 0.0)
		var texture_name: String = TEXTURES.get(slot, "")
		if not texture_name.is_empty():
			var tex: Texture2D = lab.local._tex(ProjectSettings.globalize_path(ROOT + texture_name))
			if material is StandardMaterial3D:
				material.albedo_texture = tex
				var normal_name: String = NORMALS.get(slot, "")
				if not normal_name.is_empty():
					material.normal_enabled = true
					material.normal_texture = lab.local._tex(ProjectSettings.globalize_path(ROOT + normal_name))
				if slot == "MI_CH_Glass_dark":
					material.roughness_texture = lab.local._tex(ProjectSettings.globalize_path(ROOT + "T_CH_Wood6_R.png"))
			else:
				material.set_shader_parameter("albedo_tex", tex)
		instance.set_surface_override_material(surface, material)

	# The source mesh is authored around its own center. Fit the building to 3.2 m,
	# put its footprint on y=0, and keep the visual center at y=1.6.
	var box := source.get_aabb()
	var scale := 3.2 / box.size.y
	instance.scale = Vector3.ONE * scale
	instance.rotation.y = deg_to_rad(27.0)
	instance.position = -(instance.basis * Vector3(box.get_center().x, box.position.y, box.get_center().z))
	lab.subject.add_child(instance)
