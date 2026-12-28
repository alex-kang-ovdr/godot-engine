shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, depth_test_default, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float wisp_u_cutoff : hint_range(0.0, 1.0) = 0.50;
uniform float bangs_opacity : hint_range(0.25, 1.00) = 0.80;
uniform float bangs_softness : hint_range(0.60, 2.00) = 1.12;
uniform float tip_softness : hint_range(0.0, 0.60) = 0.22;
uniform float show_stiff_map : hint_range(0.0, 1.0) = 0.0;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.38;
uniform float specular_val : hint_range(0.0, 1.0) = 0.52;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.45;
uniform float rim_translucency : hint_range(0.0, 1.0) = 0.22;

#include "res://addons/paragon_materials/shaders/hair_wetness.gdshaderinc"

#include "res://scripts/repair_growth.gdshaderinc"

void vertex() {
	growth_depth = CUSTOM2.x;
}

void fragment() {
	if (growth_clock >= 0.0 && growth_depth > growth_clock) discard;
	float wet = lock_wetness((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	float u = fract(UV.x);
	if (u >= wisp_u_cutoff) {
		discard;
	}
	vec4 tex = texture(albedo_tex, UV);
	float root_stiff = clamp(COLOR.a, 0.0, 1.0);
	float tip_fac = 1.0 - root_stiff;
	float eff_soft = bangs_softness + tip_fac * tip_softness * 0.85;
	float eff_op = bangs_opacity * mix(1.0, 1.0 - tip_softness * 0.32, tip_fac);
	float a = pow(clamp(tex.a, 0.0, 1.0), eff_soft) * eff_op;
	if (a < 0.015) {
		discard;
	}
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.4);
	if (show_stiff_map > 0.5) {
		vec3 heat = mix(vec3(0.10, 0.62, 1.0), mix(vec3(0.18, 0.92, 0.62), vec3(1.0, 0.24, 0.20), smoothstep(0.45, 1.0, root_stiff)), smoothstep(0.0, 0.55, root_stiff));
		ALBEDO = heat;
		ALPHA = clamp(a * 1.15, 0.0, 1.0);
		ROUGHNESS = 0.6;
		METALLIC = 0.0;
		SPECULAR = 0.1;
		EMISSION = heat * 0.55;
	} else {
		ALBEDO = tex.rgb * tint.rgb * (1.0 - 0.42 * wet);
		ALPHA = a;
		ROUGHNESS = mix(roughness_val, 0.21, wet);
		METALLIC = 0.0;
		SPECULAR = mix(specular_val, 0.78, wet);
		BACKLIGHT = backlight_col * backlight_strength;
		EMISSION = (tex.rgb * 0.45 + backlight_col * 0.55) * fresnel * (1.0 - 0.5 * wet) * rim_translucency * mix(1.0, 1.35, tip_fac);
	}
}
