shader_type spatial;
render_mode cull_disabled, diffuse_lambert;

uniform sampler2D base_map : source_color, filter_linear_mipmap, hint_default_white;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap;
uniform sampler2D orm : hint_default_white, filter_linear_mipmap;
uniform bool has_normal;
uniform bool has_orm;
uniform bool eve;
uniform int part; // 0 skin, 1 cutout hair, 2 eyes, 3 clothing
uniform int debug_view_mode = 0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float metal;
uniform float skin_diffusion : hint_range(0.0, 1.0) = 0.32;

vec3 working_color(vec3 c) {
	return OUTPUT_IS_SRGB ? pow(max(c, vec3(0.0)), vec3(2.2)) : c;
}

void fragment() {
	vec4 tex = texture(base_map, UV);
	if (part == 1 && tex.a < 0.40) {
		discard;
	}
	vec3 c = tex.rgb * tint.rgb;
	vec3 linear_c = working_color(c);
	ROUGHNESS = 0.48;
	SPECULAR = 0.5;
	if (has_normal && debug_view_mode != 2) {
		NORMAL_MAP = texture(normal_map, UV).rgb;
		NORMAL_MAP_DEPTH = 0.94;
	}
	if (part == 0 && debug_view_mode == 0) {
		// Reject UV seams and strong makeup edges before diffusing each channel.
		vec2 d = vec2(0.0014, 0.0);
		vec3 avg = 0.25 * (texture(base_map, UV+d).rgb + texture(base_map, UV-d).rgb
			+ texture(base_map, UV+d.yx).rgb + texture(base_map, UV-d.yx).rgb) * tint.rgb;
		avg = working_color(avg);
		float gate = 1.0 - smoothstep(0.06, 0.24, length(avg - linear_c));
		linear_c = mix(linear_c, avg, vec3(0.55, 0.26, 0.12) * skin_diffusion * gate);
		vec3 trans = vec3(1.0, 0.75, 0.56);
		BACKLIGHT = c * trans * 0.01;
		EMISSION = sqrt(linear_c) * trans * 0.018;
		linear_c *= eve ? 0.959 : 0.977;
	} else if (part == 1) {
		vec3 bounce = 0.24 * sqrt(clamp(linear_c, vec3(0.0), vec3(1.0)));
		vec3 scatter = bounce / (1.0 - bounce);
		float strength = eve ? 0.84 : 0.20;
		EMISSION = scatter * strength * (eve ? 0.50 : 1.5);
		BACKLIGHT = scatter * 0.015;
		linear_c *= 1.18 - strength * (eve ? 0.28 : 0.6);
		ROUGHNESS = 0.535;
		SPECULAR = 0.52;
	} else if (part == 2) {
		ROUGHNESS = 0.175;
		SPECULAR = 0.47;
	} else if (part == 3) {
		vec3 packed_map = texture(orm, UV).rgb;
		EMISSION = vec3(0.025);
		linear_c *= eve ? 0.97 : 0.85;
		ROUGHNESS = has_orm ? mix(0.415, clamp(packed_map.g, 0.22, 0.75), 0.32) : 0.415;
		METALLIC = has_orm ? metal * packed_map.b : metal;
		SPECULAR = eve ? 0.5025 : 0.41;
	}
	ALBEDO = OUTPUT_IS_SRGB ? pow(max(linear_c, vec3(0.0)), vec3(1.0 / 2.2)) : linear_c;
	if (debug_view_mode == 1) {
		ALBEDO = c;
	}
	#include "debug.gdshaderinc"
}
