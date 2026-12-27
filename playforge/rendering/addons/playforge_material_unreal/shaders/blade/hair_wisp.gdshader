shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, depth_test_default, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float core_cutoff : hint_range(0.1, 0.95) = 0.52;
uniform float wisp_u_cutoff : hint_range(0.0, 1.0) = 0.50;
uniform float is_wisp_only : hint_range(0.0, 1.0) = 0.0;
uniform float wisp_opacity : hint_range(0.10, 1.00) = 1.0;
uniform float wisp_softness : hint_range(0.50, 2.20) = 1.0;
uniform float core_fringe_opacity : hint_range(0.00, 1.00) = 1.0;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.36;
uniform float specular_val : hint_range(0.0, 1.0) = 0.54;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.58;
uniform float rim_translucency : hint_range(0.0, 1.0) = 0.24;

uniform bool studio = true;
uniform bool eve;
uniform int debug_view_mode = 0;
void fragment() {
	float u = fract(UV.x);
	vec4 tex = texture(albedo_tex, UV);
	bool is_wisp = (is_wisp_only > 0.5) || (u >= wisp_u_cutoff);
	if (is_wisp) {
		// Falloff is baked into both atlas halves.
		float a = pow(clamp(tex.a, 0.0, 1.0), wisp_softness) * wisp_opacity;
		if (a <= 0.0) {
			discard;
		}
		ALPHA = a;
	} else {
		if (core_fringe_opacity <= 0.001 || tex.a >= core_cutoff || tex.a <= 0.0) {
			discard;
		}
		ALPHA = tex.a * core_fringe_opacity;
	}
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.4);
	ALBEDO = tex.rgb * tint.rgb;
	ROUGHNESS = roughness_val;
	METALLIC = 0.0;
	SPECULAR = specular_val;
	BACKLIGHT = backlight_col * backlight_strength;
	EMISSION = (tex.rgb * 0.45 + backlight_col * 0.55) * fresnel * rim_translucency;
	if (studio && debug_view_mode == 0) {
		vec3 bounce = 0.24 * pow(clamp(ALBEDO, vec3(0.0), vec3(1.0)), vec3(1.1));
		vec3 scatter = bounce / (1.0 - bounce);
		EMISSION += scatter * (eve ? 0.42 : 0.30);
		BACKLIGHT += scatter * 0.015;
		ALBEDO *= eve ? 0.975 : 1.027;
	}
	#include "debug.gdshaderinc"
}
