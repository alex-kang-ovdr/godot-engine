shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform int mode : hint_enum("Lambert", "Toon", "GGX", "Skin", "Face", "Hair", "Eyes", "Hybrid") = 1;
uniform vec4 tint : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float roughness_value : hint_range(0.02, 1.0) = 0.5;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;
uniform float rim_strength : hint_range(0.0, 2.0) = 0.0;
uniform float matcap_strength : hint_range(0.0, 1.0) = 0.0;
uniform float skin_strength : hint_range(0.0, 2.0) = 0.6;
uniform float thickness : hint_range(0.0, 1.0) = 0.5;
uniform float energy_compensation : hint_range(0.0, 1.0) = 0.0;
uniform int steps : hint_range(2, 8) = 3;
uniform sampler2D ramp_tex : filter_linear, repeat_disable;
uniform sampler2D skin_tex : filter_linear, repeat_disable;
uniform bool use_face_uv = false;
uniform sampler2D shadow_tex : source_color, hint_default_white;
uniform float shadow_mix = 0.0;
uniform sampler2D face_tex : filter_linear, repeat_disable;
uniform sampler2D matcap_tex : source_color, filter_linear, repeat_disable;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float secondary_specular_weight : hint_range(0.0, 1.0) = 0.35;
uniform float secondary_specular_roughness : hint_range(0.02, 1.0) = 0.28;


varying vec3 local_normal;
varying vec2 mesh_uv;
varying vec3 local_light_dir;

#include "common.gdshaderinc"

void vertex() {

	local_normal = NORMAL;
	mesh_uv = UV;
	local_light_dir = vec3(dot(sun_direction,npr_safe_normalize(MODEL_MATRIX[0].xyz)),dot(sun_direction,npr_safe_normalize(MODEL_MATRIX[1].xyz)),dot(sun_direction,npr_safe_normalize(MODEL_MATRIX[2].xyz)));
}

void fragment() {
	vec4 albedo = texture(albedo_tex, UV) * tint;
	ALBEDO = albedo.rgb;
	ROUGHNESS = roughness_value;
	METALLIC = metallic_value;
}

void light() {
	vec3 N = npr_safe_normalize(NORMAL);
	vec3 V = npr_safe_normalize(VIEW);
	vec3 L = npr_safe_normalize(LIGHT);
	float NoL = max(dot(N, L), 0.0);
	float toon = npr_toon_ramp(NoL, steps);
	vec3 base = ALBEDO;
	// Godot applies ALBEDO and (1 - METALLIC) to DIFFUSE_LIGHT. LIGHT_COLOR
	// contains PI, so diffuse coefficients divide it back out here.
	vec3 diffuse = LIGHT_COLOR * (ATTENUATION * NoL / 3.14159265);
	vec3 stylized = diffuse;
	vec3 specular = vec3(0.0);
	if (mode == 1) {
		vec3 ramp = texture(ramp_tex, vec2(toon, 0.5)).rgb;
		stylized = LIGHT_COLOR * (ATTENUATION * ramp / 3.14159265);
	} else if (mode == 2 || mode == 7) {
		specular = npr_ggx_specular(N, V, L, base, roughness_value, metallic_value, energy_compensation) * LIGHT_COLOR * (ATTENUATION / 3.14159265);
		stylized *= vec3(1.0) - npr_fresnel_schlick(max(dot(V,npr_safe_normalize(V+L)),0.0), mix(vec3(0.04),base,metallic_value));
		if (mode == 7) stylized = mix(stylized * toon, stylized, 0.5);
	} else if (mode == 3) {
		vec3 lut = texture(skin_tex, vec2(0.5 + 0.5 * dot(N,L), thickness)).rgb;
		stylized = mix(diffuse, lut * LIGHT_COLOR * ATTENUATION / 3.14159265, clamp(skin_strength,0.0,1.0));
		specular = npr_ggx_specular(N, V, L, base, roughness_value, 0.0, energy_compensation) * LIGHT_COLOR * (ATTENUATION / 3.14159265);
		specular = mix(specular, npr_ggx_specular(N,V,L,base,secondary_specular_roughness,0.0,0.0) * LIGHT_COLOR * ATTENUATION / 3.14159265, secondary_specular_weight);
	} else if (mode == 4) {
		// Face SDF/mask is authored in head-local UVs. Mirror U on the lit side,
		// then compare the sampled boundary against the head-local light azimuth.
		float mirror_u = 0.5 + 0.5 * local_normal.x * sign(local_light_dir.x);
		vec2 suv = use_face_uv ? vec2(local_light_dir.x < 0.0 ? 1.0 - mesh_uv.x : mesh_uv.x,mesh_uv.y) : vec2(mirror_u,0.5 - 0.5 * local_normal.y);
		float face_mask = texture(face_tex,suv).r;
		float local_azimuth = 0.5 - 0.5 * local_light_dir.z / max(length(local_light_dir.xz), 0.001);
		float face_light = smoothstep(local_azimuth - 0.025, local_azimuth + 0.025, face_mask);
		stylized = LIGHT_COLOR * (ATTENUATION / 3.14159265) * mix(0.22, 0.85, face_light);
	} else if (mode == 5) {
		float band = step(0.55, pow(max(dot(reflect(-L, N), V), 0.0), mix(8.0, 96.0, 1.0 - roughness_value)));
		stylized = diffuse * toon;
		specular = (npr_ggx_specular(N, V, L, base, roughness_value, metallic_value, energy_compensation) + npr_ggx_specular(N, V, L, base, secondary_specular_roughness, metallic_value, 0.0) * secondary_specular_weight) * LIGHT_COLOR * (ATTENUATION / 3.14159265);
		specular += LIGHT_COLOR * (ATTENUATION * band * NoL / 3.14159265);
	} else if (mode == 6) {
		float highlight = pow(max(dot(reflect(-L, N), V), 0.0), 48.0);
		stylized = diffuse;
		specular = npr_ggx_specular(N, V, L, base, roughness_value, metallic_value, energy_compensation) * LIGHT_COLOR * (ATTENUATION / 3.14159265);
		specular += LIGHT_COLOR * (ATTENUATION * highlight * NoL / 3.14159265);
	}
	if (shadow_mix > 0.0) {
		vec3 shadow_tint = texture(shadow_tex,mesh_uv).rgb;
		stylized *= mix(vec3(1.0), shadow_tint, (1.0-smoothstep(0.05,0.55,NoL))*shadow_mix);
	}
	float rim = npr_rim(N, V, rim_strength);
	vec3 view_n = N;
	vec2 cap_uv = view_n.xy * 0.5 + 0.5;
	vec3 cap = texture(matcap_tex, cap_uv).rgb * matcap_strength;
	DIFFUSE_LIGHT += stylized + (vec3(rim) + cap) * ATTENUATION * LIGHT_COLOR / 3.14159265;
	SPECULAR_LIGHT += specular;
}
