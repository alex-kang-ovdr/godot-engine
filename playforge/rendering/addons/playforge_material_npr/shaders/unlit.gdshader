shader_type spatial;
render_mode unshaded, fog_disabled;

uniform int mode : hint_enum("Lambert", "Toon", "GGX", "Skin", "Face", "Hair", "Eyes", "Hybrid") = 2;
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
uniform sampler2D face_tex : filter_linear, repeat_disable;
uniform sampler2D matcap_tex : source_color, filter_linear, repeat_disable;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform samplerCube environment_map : source_color, filter_linear_mipmap;
uniform float ibl_strength : hint_range(0.0, 2.0) = 0.0;
uniform float secondary_specular_weight : hint_range(0.0, 1.0) = 0.35;
uniform float secondary_specular_roughness : hint_range(0.02, 1.0) = 0.28;

#include "common.gdshaderinc"

void fragment() {
	vec4 base_sample = texture(albedo_tex, UV) * tint;
	vec3 N = npr_safe_normalize(NORMAL);
	vec3 V = npr_safe_normalize(VIEW);
	// Built-in NORMAL and VIEW are view-space in fragment().
	vec3 L = npr_safe_normalize(mat3(VIEW_MATRIX) * sun_direction);
	float NoL = max(dot(N, L), 0.0);
	vec3 direct = npr_ggx_brdf(N, V, L, base_sample.rgb, roughness_value, metallic_value, energy_compensation);
	if (mode == 0) direct = base_sample.rgb * NoL;
	else if (mode == 1) direct = base_sample.rgb * texture(ramp_tex, vec2(npr_toon_ramp(NoL, steps), 0.5)).r;
	else if (mode == 3) {
		direct = base_sample.rgb * (NoL / 3.14159265 + texture(skin_tex, vec2(0.5 + dot(N,L)*0.5, thickness)).rgb * skin_strength * (1.0 - NoL) * thickness / 3.14159265);
		direct += npr_ggx_specular(N, V, L, base_sample.rgb, roughness_value, 0.0, energy_compensation);
	}
	else if (mode == 4) direct *= mix(0.35, 1.0, step(0.0, texture(face_tex, UV).r + (0.5 - UV.x) * dot(L, vec3(1.0, 0.0, 0.0))));
	else if (mode == 5) {
		float band = step(0.55, pow(max(dot(reflect(-L, N), V), 0.0), mix(8.0, 96.0, 1.0 - roughness_value)));
		direct = base_sample.rgb * NoL / 3.14159265;
		direct += npr_ggx_specular(N, V, L, base_sample.rgb, roughness_value, metallic_value, energy_compensation);
		direct += npr_ggx_specular(N, V, L, base_sample.rgb, secondary_specular_roughness, metallic_value, 0.0) * secondary_specular_weight + vec3(band);
	}
	else if (mode == 6) {
		direct = base_sample.rgb * NoL / 3.14159265 + npr_ggx_specular(N, V, L, base_sample.rgb, roughness_value, metallic_value, energy_compensation);
		direct += vec3(pow(max(dot(reflect(-L, N), V), 0.0), 48.0));
	}
	else if (mode == 7) direct = mix(base_sample.rgb * npr_toon_ramp(NoL, steps), direct, 0.5);
	vec3 view_reflection = reflect(-V, N);
	vec3 world_reflection = npr_safe_normalize(mat3(INV_VIEW_MATRIX) * view_reflection);
	vec3 ibl = textureLod(environment_map, world_reflection, roughness_value * 5.0).rgb * ibl_strength * mix(vec3(0.16),base_sample.rgb,metallic_value);
	vec3 view_n = N;
	vec3 matcap = texture(matcap_tex, view_n.xy * 0.5 + 0.5).rgb * matcap_strength;
	ALBEDO = direct + ibl + matcap + base_sample.rgb * npr_rim(N, V, rim_strength);
}
