shader_type spatial;

#include "res://addons/playforge_material_deform/shaders/interaction.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/damage.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/regions.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/surface.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/wetness.gdshaderinc"

varying vec3 bind_pos;

void vertex() {
	bind_pos = VERTEX;
	float tension;
	msd_contact_vertex(bind_pos, bind_pos - press_center, 0.0, mat3(1.0), VERTEX, tension);
	if (deform_damage_enabled && cut_count > 0) {
		VERTEX += msd_dent(bind_pos, NORMAL);
	}
	if (deform_surface_enabled && surface_lod >= 0) {
		VERTEX += msd_surface_delta(0, 3);
	}
	if (deform_regions_enabled) {
		msd_regions(bind_pos, vec4(1.0), vec4(1.0), vec3(0.01), vec3(0.0), 0.05,
			VERTEX, NORMAL, TANGENT, BINORMAL);
	}
}

void fragment() {
	vec3 base = vec3(0.5);
	METALLIC = 0.0;
	ROUGHNESS = 0.5;
	SPECULAR = 0.5;
	if (deform_damage_enabled && cut_count > 0) {
		vec3 face = normalize(cross(dFdx(bind_pos), dFdy(bind_pos)));
		msd_armor_damage(bind_pos, face, VERTEX, NORMAL, base, METALLIC, ROUGHNESS, SPECULAR);
	}
	if (deform_wetness_enabled && wet_count > 0) {
		float mask = msd_wet_mask(bind_pos, bind_pos.xy);
		base += msd_droplets(bind_pos.xy, mask, 0.001).z * vec3(0.01);
	}
	ALBEDO = base;
}
