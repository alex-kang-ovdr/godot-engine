@tool
class_name ClothSectionConfig
extends Resource

## Per-surface role and topology configuration (EzCloth422 UClothSectionSetup + UClothDeformationSetup parity).
## Identical for StaticMesh and SkeletalMesh surfaces.

enum SectionRole {
	RIGID = 0,           # Non-cloth (flagpole, rod, character body/armor): stays on GPU at 0 CPU cost
	SIM_AND_RENDER = 1,  # Simulated directly and rendered with dynamic vertex upload
	SIM_ONLY = 2,        # Low-poly simulation proxy surface driving DEFORMED_BY_SIM display surfaces
	DEFORMED_BY_SIM = 3, # High-res / thick / lined display surface deformed by sim_surface_index
}

@export var surface_index: int = 0
@export var surface_name: String = ""
@export var role: SectionRole = SectionRole.RIGID

@export_group("Simulation Topology")
@export var reduction_cell_size: float = 0.0
@export var seam_weld_epsilon: float = 0.0005
@export var auto_bind_floating_islands: bool = true

@export_group("Sim -> Display Deformation")
@export var sim_surface_index: int = 0
@export_range(1, 4) var max_triangles_per_vertex: int = 4
@export var deform_influence_radius: float = 0.25
@export var allow_skin_fallback: bool = true
@export_range(0.0, 0.3) var explode_preview_offset: float = 0.0

@export_group("Authoring / Mask")
@export var use_vertex_color_import: bool = false
@export_range(0.0, 1.0) var fixed_alpha_threshold: float = 0.05
@export var max_distance_color_channel: ClothData.VertexColorChannel = ClothData.VertexColorChannel.CONSTANT
@export var max_distance_color_range: Vector2 = Vector2(0.0, 0.5)
@export var stiffness_color_channel: ClothData.VertexColorChannel = ClothData.VertexColorChannel.CONSTANT
@export var stiffness_color_range: Vector2 = Vector2(0.2, 1.0)
@export var mask_data: ClothData = null


func build_vertex_color_options(p_profile: ClothSolverProfile = null) -> Dictionary:
	return {
		"fixed_alpha_threshold": fixed_alpha_threshold,
		"max_distance_channel": int(max_distance_color_channel),
		"max_distance_range": max_distance_color_range,
		"max_distance_const": p_profile.max_distance if p_profile != null else 0.0,
		"backstop_const": p_profile.backstop_distance if p_profile != null else 0.015,
		"stiffness_channel": int(stiffness_color_channel),
		"stiffness_range": stiffness_color_range,
		"stiffness_const": 1.0,
	}
