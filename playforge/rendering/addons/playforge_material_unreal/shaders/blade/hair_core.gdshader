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

uniform bool studio = true;
uniform bool eve;
uniform int debug_view_mode = 0;
void fragment() {
	float u = fract(UV.x);
	if (is_wisp_only > 0.5 || u >= wisp_u_cutoff) {
		discard;
	}
	vec4 tex = texture(albedo_tex, UV);
	ALBEDO = tex.rgb * tint.rgb;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = core_cutoff;
	ROUGHNESS = roughness_val;
	METALLIC = 0.0;
	SPECULAR = specular_val;
	BACKLIGHT = backlight_col * backlight_strength;
	if (studio && debug_view_mode == 0) {
		vec3 bounce = 0.24 * pow(clamp(ALBEDO, vec3(0.0), vec3(1.0)), vec3(1.1));
		vec3 scatter = bounce / (1.0 - bounce);
		EMISSION += scatter * (eve ? 0.42 : 0.30);
		BACKLIGHT += scatter * 0.015;
		ALBEDO *= eve ? 0.975 : 1.027;
	}
	#include "debug.gdshaderinc"
}
