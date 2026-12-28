shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float core_cutoff : hint_range(0.1, 0.95) = 0.52;
uniform float wisp_u_cutoff : hint_range(0.0, 1.0) = 0.50;
uniform float is_wisp_only : hint_range(0.0, 1.0) = 0.0;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.42;
uniform float specular_val : hint_range(0.0, 1.0) = 0.48;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.30;

#include "res://addons/paragon_materials/shaders/hair_wetness.gdshaderinc"

#include "res://scripts/repair_growth.gdshaderinc"

void vertex() {
	growth_depth = CUSTOM2.x;
}

void fragment() {
	if (growth_clock >= 0.0 && growth_depth > growth_clock) discard;
	float wet = lock_wetness((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	float u = fract(UV.x);
	if (is_wisp_only > 0.5 || u >= wisp_u_cutoff) {
		discard;
	}
	vec4 tex = texture(albedo_tex, UV);
	ALBEDO = tex.rgb * tint.rgb * (1.0 - 0.42 * wet);
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = core_cutoff;
	ROUGHNESS = mix(roughness_val, 0.21, wet);
	METALLIC = 0.0;
	SPECULAR = mix(specular_val, 0.78, wet);
	BACKLIGHT = backlight_col * backlight_strength;
}
