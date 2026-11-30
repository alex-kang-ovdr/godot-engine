@tool
class_name ClothAssetData
extends Resource

## Unified StaticMesh + SkeletalMesh Cloth Asset Resource (EzCloth422 UClothMeshData parity).
## Holds per-surface section configs, shared ClothSolverProfile, and LOD/Motion metadata.

@export var sections: Array[ClothSectionConfig] = []
@export var solver_profile: ClothSolverProfile = null
@export var reference_bone_name: String = "" # Optional SkeletalMesh bone (e.g. Pelvis/Hips) for Motion Transfer.
@export var lod_bypass_distance: float = 35.0


func ensure_profile() -> ClothSolverProfile:
	if solver_profile == null:
		solver_profile = ClothSolverProfile.create_preset("Cotton")
	return solver_profile


func scan_from_mesh(
		p_mesh: Mesh,
		p_default_role: ClothSectionConfig.SectionRole = ClothSectionConfig.SectionRole.SIM_AND_RENDER) -> void:
	if p_mesh == null:
		return
	ensure_profile()
	var scount: int = p_mesh.get_surface_count()
	var existing_by_idx: Dictionary = {}
	for sec in sections:
		if sec != null:
			existing_by_idx[sec.surface_index] = sec

	var rebuilt: Array[ClothSectionConfig] = []
	for s in range(scount):
		var cfg: ClothSectionConfig = existing_by_idx.get(s, null)
		if cfg == null:
			cfg = ClothSectionConfig.new()
			cfg.surface_index = s
			cfg.role = p_default_role
			var arrays: Array = p_mesh.surface_get_arrays(s)
			if arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
				var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
				if not cols.is_empty():
					cfg.use_vertex_color_import = true
		if cfg.surface_name.is_empty():
			var mat: Material = p_mesh.surface_get_material(s)
			cfg.surface_name = mat.resource_name if (mat != null and not mat.resource_name.is_empty()) else ("Surface_%d" % s)
		rebuilt.append(cfg)
	sections = rebuilt
	emit_changed()


func get_section_config(p_surface_index: int) -> ClothSectionConfig:
	for sec in sections:
		if sec != null and sec.surface_index == p_surface_index:
			return sec
	return null


func ensure_section_mask(p_mesh: Mesh, p_surface_index: int) -> ClothData:
	var sec := get_section_config(p_surface_index)
	if sec == null:
		return null
	if sec.mask_data == null:
		sec.mask_data = ClothData.new()
		if sec.use_vertex_color_import and sec.mask_data.import_from_vertex_colors(p_mesh, p_surface_index, sec.build_vertex_color_options(solver_profile)):
			return sec.mask_data
		sec.mask_data.initialize_for_mesh(
			p_mesh, p_surface_index,
			ClothData.VertexState.MOVE,
			solver_profile.max_distance if solver_profile != null else 0.0,
			solver_profile.backstop_distance if solver_profile != null else 0.015,
			1.0, 1.0
		)
	return sec.mask_data
