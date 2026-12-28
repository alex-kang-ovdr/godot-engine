shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, depth_test_default, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float core_cutoff : hint_range(0.1, 0.95) = 0.52;
uniform float wisp_u_cutoff : hint_range(0.0, 1.0) = 0.50;
uniform float is_wisp_only : hint_range(0.0, 1.0) = 0.0;
uniform float wisp_opacity : hint_range(0.10, 1.00) = 0.64;
uniform float wisp_softness : hint_range(0.50, 2.20) = 1.28;
uniform float core_fringe_opacity : hint_range(0.00, 1.00) = 0.72;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.36;
uniform float specular_val : hint_range(0.0, 1.0) = 0.54;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.58;
uniform float rim_translucency : hint_range(0.0, 1.0) = 0.24;

#include "res://addons/paragon_materials/shaders/hair_wetness.gdshaderinc"

#include "res://scripts/repair_growth.gdshaderinc"

void vertex() {
	growth_depth = CUSTOM2.x;
}

void fragment() {
	if (growth_clock >= 0.0 && growth_depth > growth_clock) discard;
	float wet = lock_wetness((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	float u = fract(UV.x);
	vec4 tex = texture(albedo_tex, UV);
	bool is_wisp = (is_wisp_only > 0.5) || (u >= wisp_u_cutoff);
	if (is_wisp) {
		float u_fade = (is_wisp_only > 0.5) ? 0.85 : mix(1.0, 0.72, smoothstep(wisp_u_cutoff, 0.96, u));
		float a = pow(clamp(tex.a, 0.0, 1.0), wisp_softness) * wisp_opacity * u_fade;
		if (a < 0.015) {
			discard;
		}
		ALPHA = a;
	} else {
		if (core_fringe_opacity <= 0.001 || tex.a >= core_cutoff || tex.a < 0.02) {
			discard;
		}
		float fringe = smoothstep(0.02, core_cutoff, tex.a);
		ALPHA = pow(fringe, wisp_softness) * core_fringe_opacity;
	}
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.4);
	ALBEDO = tex.rgb * tint.rgb * (1.0 - 0.42 * wet);
	ROUGHNESS = mix(roughness_val, 0.21, wet);
	METALLIC = 0.0;
	SPECULAR = mix(specular_val, 0.78, wet);
	BACKLIGHT = backlight_col * backlight_strength;
	EMISSION = (tex.rgb * 0.45 + backlight_col * 0.55) * fresnel * (1.0 - 0.5 * wet) * rim_translucency;
}
