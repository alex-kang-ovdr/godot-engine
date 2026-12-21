shader_type spatial;
#include "npr_common.gdshaderinc"
render_mode diffuse_burley, specular_schlick_ggx, cull_disabled;

// Migrated from playforge_material_fortlab/shaders/ml_anime_shading.gdshader
// Extended with albedo_tex sampling and debug_view_mode contract.
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 ml_base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 ml_shadow_1 : source_color = vec4(0.76, 0.62, 0.68, 1.0);
uniform vec4 ml_shadow_2 : source_color = vec4(0.46, 0.36, 0.54, 1.0);
uniform vec4 ml_rim_tint : source_color = vec4(0.95, 0.90, 0.72, 1.0);
uniform vec4 ml_aniso_tint : source_color = vec4(1.0, 0.96, 0.90, 1.0);
uniform float ml_aniso_shift : hint_range(-0.5, 0.5) = 0.12;
uniform float ml_rim_strength : hint_range(0.0, 2.0) = 0.45;
uniform float ml_tod_clamp : hint_range(0.0, 1.0) = 0.72;
uniform int ml_tones : hint_range(2, 4) = 4;
uniform int debug_view_mode : hint_range(0, 3) = 0;

void fragment() {
	vec3 tex_col = texture(albedo_tex, UV).rgb * ml_base_color.rgb;
	ALBEDO = debug_view_mode == 2 ? vec3(0.5) : tex_col;
	ROUGHNESS = 0.35;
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
		float ml_ndotl = dot(ml_n, ml_l) * 0.5 + 0.5;

		float ml_lit = npr_saturate(ml_ndotl * ATTENUATION);
		vec3 ml_ramp;
		if (ml_tones <= 2) {
			float ml_step = smoothstep(0.47, 0.51, ml_lit);
			ml_ramp = mix(ml_shadow_2.rgb, vec3(0.95), ml_step);
		} else {
			float ml_t1 = smoothstep(0.28, 0.32, ml_lit);
			float ml_t2 = smoothstep(0.50, 0.54, ml_lit);
			float ml_t3 = smoothstep(0.76, 0.80, ml_lit);
			ml_ramp = mix(ml_shadow_2.rgb, ml_shadow_1.rgb, ml_t1);
			ml_ramp = mix(ml_ramp, vec3(0.84, 0.84, 0.88), ml_t2);
			ml_ramp = mix(ml_ramp, vec3(0.98, 0.97, 0.96), ml_t3);
		}

		vec3 ml_h = normalize(ml_v + ml_l);
		vec3 ml_t = normalize(cross(ml_n, vec3(0.0, 1.0, 0.0) + vec3(0.001, 0.0, 0.0)));
		float ml_tdoth = dot(ml_t, ml_h) + ml_aniso_shift;
		float ml_aniso = smoothstep(0.92, 0.95, sqrt(max(1.0 - ml_tdoth * ml_tdoth, 0.0))) * smoothstep(0.46, 0.56, ml_lit);
		float ml_rim = smoothstep(0.72, 0.77, 1.0 - max(dot(ml_n, ml_v), 0.0)) * ml_rim_strength * smoothstep(0.2, 0.5, ml_lit);

		vec3 ml_norm_light = min(LIGHT_COLOR, vec3(2.8)) * ml_tod_clamp;
		DIFFUSE_LIGHT += ml_ramp * ml_norm_light / 3.14159265;
		DIFFUSE_LIGHT += ml_rim_tint.rgb * (ml_rim + npr_rim(ml_n, ml_v, 0.12)) * ml_norm_light / 3.14159265;
		SPECULAR_LIGHT += ml_aniso_tint.rgb * ml_aniso * 0.35 * ml_norm_light / 3.14159265;
	}
}
