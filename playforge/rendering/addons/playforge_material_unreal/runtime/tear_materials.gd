class_name UnrealTearMaterials
extends RefCounted
## Converts layered PBR or glTF StandardMaterial3D suit materials to Cutting Lab
## tear/press/pull/wetness interaction shaders and bakes rest positions to CUSTOM0.

const LAYERED_PBR_TEAR_SHADER := preload("../shaders/cutting/layered_pbr_tear.gdshader")
const SUIT_TEAR_SHADER := preload("../shaders/cutting/suit_tear.gdshader")

const MAX_CUTS := 8
const SAMPLES_PER_CUT := 9
const MAX_WET_SPOTS := 16
const PULL_RING_COUNT := 9

const LAYERED_PBR_COPY_KEYS := [
	"tex_rgb", "tex_normal", "tex_mask1", "tex_mask2",
	"tex_detail_wool_n", "tex_detail_fabric_n", "tex_detail_leather_n", "tex_detail_metal_n",
	"use_tex_rgb", "use_tex_normal", "use_tex_mask1", "use_tex_mask2",
	"use_tex_detail_wool_n", "use_tex_detail_fabric_n", "use_tex_detail_leather_n", "use_tex_detail_metal_n",
	"ue5_shading_model", "ue_normal_flip_y", "normal_strength", "mask1_tile", "mask_harden", "detail_tile", "detail_strength",
	"rgb_mode", "ao_strength", "wear_strength", "grime_strength", "scratch_strength",
	"grime_color", "wear_tint", "albedo_gain",
	"clearcoat_strength", "clearcoat_roughness", "cloth_fuzz_strength", "metal_iridescence", "cavity_ao_direct",
	"l0_bg_color", "l0_bg_pbr", "l0_sheen",
	"l1_m1r_color", "l1_m1r_pbr", "l1_enabled", "l1_src",
	"l2_m1g_color", "l2_m1g_pbr", "l2_enabled", "l2_src",
	"l3_m1b_color", "l3_m1b_pbr", "l3_enabled", "l3_src",
	"l4_m1a_color", "l4_m1a_pbr", "l4_enabled", "l4_src",
	"l5_m2r_color", "l5_m2r_pbr", "l5_enabled", "l5_src",
	"l6_m2g_color", "l6_m2g_pbr", "l6_enabled", "l6_src",
	"l7_extra_color", "l7_extra_pbr", "l7_enabled", "l7_src",
	"l8_extra_color", "l8_extra_pbr", "l8_enabled", "l8_src",
	"silk_sheen_color", "silk_sheen_strength", "fuzz_core_darkness", "fuzz_power",
	"weave_scale", "weave_bump_strength", "gem_emissive_color", "gem_emissive_strength",
	"accent_emissive", "accent_emissive_strength", "rim_color", "rim_strength", "rim_power",
	"debug_view_mode",
]


static func reset_interactions(material: ShaderMaterial) -> void:
	if material == null:
		return
	var closure := PackedFloat32Array()
	closure.resize(MAX_CUTS)
	closure.fill(0.0)
	var bounds := PackedVector4Array()
	bounds.resize(MAX_CUTS)
	bounds.fill(Vector4.ZERO)
	var paths := PackedVector4Array()
	paths.resize(MAX_CUTS * SAMPLES_PER_CUT)
	paths.fill(Vector4.ZERO)
	var wet_spots := PackedVector4Array()
	wet_spots.resize(MAX_WET_SPOTS)
	wet_spots.fill(Vector4.ZERO)
	var pull_offsets := PackedVector3Array()
	pull_offsets.resize(PULL_RING_COUNT)
	pull_offsets.fill(Vector3.ZERO)

	material.set_shader_parameter("cut_count", 0)
	material.set_shader_parameter("closure", closure)
	material.set_shader_parameter("bounds", bounds)
	material.set_shader_parameter("paths", paths)
	material.set_shader_parameter("wet_count", 0)
	material.set_shader_parameter("wet_spots", wet_spots)
	material.set_shader_parameter("wet_time", 0.0)
	material.set_shader_parameter("press_center", Vector3.ZERO)
	material.set_shader_parameter("press_offset", Vector3.ZERO)
	material.set_shader_parameter("pull_active", false)
	material.set_shader_parameter("pull_center", Vector3.ZERO)
	material.set_shader_parameter("pull_offsets", pull_offsets)
	material.set_shader_parameter("torso_frame", Basis.IDENTITY)


static func convert_layered_pbr(
	source: ShaderMaterial,
	skin_diffuse: Texture2D = null,
	skin_normal: Texture2D = null,
	skin_patch := Vector4(0.5, 0.5, 0.18, 0.18)
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = LAYERED_PBR_TEAR_SHADER
	if source != null:
		mat.resource_name = source.resource_name
		for key in LAYERED_PBR_COPY_KEYS:
			var val: Variant = source.get_shader_parameter(key)
			if val != null:
				mat.set_shader_parameter(key, val)
	if skin_diffuse != null and skin_normal != null:
		mat.set_shader_parameter("skin_diffuse", skin_diffuse)
		mat.set_shader_parameter("skin_normal", skin_normal)
		mat.set_shader_parameter("skin_patch", skin_patch)
		mat.set_shader_parameter("has_skin", true)
	reset_interactions(mat)
	return mat


static func create_suit_tear(
	source: BaseMaterial3D,
	skin_diffuse: Texture2D = null,
	skin_normal: Texture2D = null,
	skin_patch := Vector4(0.5, 0.5, 0.18, 0.18)
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SUIT_TEAR_SHADER
	if source != null:
		mat.resource_name = source.resource_name
		mat.set_shader_parameter("diffuse_map", source.albedo_texture)
		mat.set_shader_parameter("normal_map", source.normal_texture)
		mat.set_shader_parameter("normal_depth", source.normal_scale)
		mat.set_shader_parameter("orm_map", source.roughness_texture)
		mat.set_shader_parameter("use_color", source.vertex_color_use_as_albedo)
	if skin_diffuse != null and skin_normal != null:
		mat.set_shader_parameter("skin_diffuse", skin_diffuse)
		mat.set_shader_parameter("skin_normal", skin_normal)
		mat.set_shader_parameter("skin_patch", skin_patch)
		mat.set_shader_parameter("has_skin", true)
	reset_interactions(mat)
	return mat


static func bake_rest_positions_to_custom0(
	mesh: ArrayMesh,
	surface_indices: PackedInt32Array = PackedInt32Array()
) -> ArrayMesh:
	if mesh == null:
		return null
	var bake_all := surface_indices.is_empty()
	var copy := ArrayMesh.new()
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		var flags := mesh.surface_get_format(surface)
		if bake_all or surface in surface_indices:
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			arrays[Mesh.ARRAY_CUSTOM0] = verts.to_byte_array().to_float32_array()
			flags &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			flags |= Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		copy.add_surface_from_arrays(mesh.surface_get_primitive_type(surface), arrays, [], {}, flags)
		copy.surface_set_material(surface, mesh.surface_get_material(surface))
		copy.surface_set_name(surface, mesh.surface_get_name(surface))
	return copy
