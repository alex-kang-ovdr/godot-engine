shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_disabled;

// Migrated from playforge_material_fortlab/shaders/ml_vrm_mtoon.gdshader
// Extended with albedo_tex sampling and debug_view_mode contract.
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 ml_lit_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 ml_shade_color : source_color = vec4(0.66, 0.58, 0.74, 1.0);
uniform vec4 ml_rim_color : source_color = vec4(0.75, 0.88, 1.0, 1.0);
uniform vec4 ml_matcap_tint : source_color = vec4(0.88, 0.94, 1.0, 1.0);
uniform float ml_shade_shift : hint_range(-1.0, 1.0) = -0.05;
uniform float ml_toony : hint_range(0.0, 1.0) = 0.84;
uniform float ml_matcap_strength : hint_range(0.0, 1.5) = 0.28;
uniform float ml_rim_power : hint_range(1.0, 8.0) = 3.6;
uniform int debug_view_mode : hint_range(0, 3) = 0;

void fragment() {
	vec3 tex_col = texture(albedo_tex, UV).rgb * ml_lit_color.rgb;
	ALBEDO = debug_view_mode == 2 ? vec3(0.5) : tex_col;
	ROUGHNESS = 0.45;
	METALLIC = 0.0;
	if (debug_view_mode == 1) {
		EMISSION = tex_col;
		ALBEDO = vec3(0.0);
	} else if (debug_view_mode == 3) {
		EMISSION = normalize(NORMAL) * 0.5 + 0.5;
		ALBEDO = vec3(0.0);
	}
}

void light() {
	if (debug_view_mode == 1 || debug_view_mode == 3) {
		DIFFUSE_LIGHT += vec3(0.0);
	} else {
		vec3 ml_n = normalize(NORMAL);
		vec3 ml_v = normalize(VIEW);
		vec3 ml_l = normalize(LIGHT);

		float ml_ndotl = dot(ml_n, ml_l);
		float ml_feather = mix(0.45, 0.04, ml_toony);
		float ml_band = smoothstep(ml_shade_shift - ml_feather, ml_shade_shift + ml_feather, ml_ndotl) * ATTENUATION;
		vec3 ml_mtoon_diff = mix(ml_shade_color.rgb, vec3(0.95), ml_band);

		vec2 ml_mc_uv = ml_n.xy * 0.5 + 0.5;
		float ml_mc_spot = exp(-dot(ml_mc_uv - vec2(0.36, 0.72), ml_mc_uv - vec2(0.36, 0.72)) * 22.0);
		float ml_mc_ring = smoothstep(0.68, 0.96, 1.0 - abs(length(ml_mc_uv - vec2(0.5)) - 0.36) * 4.8) * 0.28;
		vec3 ml_matcap = ml_matcap_tint.rgb * (ml_mc_spot * 0.65 + ml_mc_ring) * ml_matcap_strength;

		float ml_rim = pow(1.0 - max(dot(ml_n, ml_v), 0.0), ml_rim_power) * 0.45;
		vec3 ml_lc = min(LIGHT_COLOR, vec3(2.6)) * 0.78;

		DIFFUSE_LIGHT += ml_mtoon_diff * ml_lc / 3.14159265;
		SPECULAR_LIGHT += (ml_matcap + ml_rim_color.rgb * ml_rim) * ml_lc * ATTENUATION / 3.14159265;
	}
}
