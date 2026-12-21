// Shared Paragon hair sheet inputs and color preparation for opaque core and alpha fringe.
uniform sampler2D tex_alpha : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_roots : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_depth : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_id : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_dye_mask : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_occlusion : filter_linear_mipmap, repeat_enable;

uniform bool use_tex_alpha = false;
uniform bool use_tex_roots = false;
uniform bool use_tex_depth = false;
uniform bool use_tex_id = false;
uniform bool use_tex_dye_mask = false;
uniform bool use_tex_occlusion = false;
uniform bool invert_roots = false;
uniform bool use_height_dye = false;
uniform float dye_y_low : hint_range(0.0, 2.5) = 1.32;
uniform float dye_y_high : hint_range(0.0, 2.5) = 1.54;
uniform int debug_view_mode = 0;

uniform vec3 root_color : source_color = vec3(0.34, 0.111, 0.0);
uniform vec3 mid_color : source_color = vec3(0.695, 0.097, 0.0);
uniform vec3 tip_color : source_color = vec3(0.925, 0.377, 0.148);
uniform float tip_curve_power : hint_range(0.5, 6.0) = 1.0;
uniform float dye_power : hint_range(0.2, 4.0) = 1.0;
uniform vec3 dye_color : source_color = vec3(0.65, 0.08, 0.04);
uniform float dye_strength : hint_range(0.0, 2.0) = 0.0;
uniform float hair_brightness : hint_range(0.1, 2.0) = 0.55;
uniform float alpha_scissor : hint_range(0.05, 0.95) = 0.36;
uniform float core_cutoff : hint_range(0.05, 0.95) = 0.52;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.5;
uniform float hair_lit_desat : hint_range(0.0, 1.0) = 0.25;
uniform float lit_albedo_gamma : hint_range(0.1, 3.0) = 1.0;
uniform float lit_albedo_gain : hint_range(0.0, 2.0) = 0.44;

varying float hair_model_y;

vec3 hair_srgb_to_lin(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

vec3 hair_lin_to_srgb(vec3 c) {
	vec3 x = max(c, vec3(0.0));
	return mix(x * 12.92, 1.055 * pow(x, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), x));
}

void hair_get_surface(vec2 uv, out float alpha_value, out vec3 color_linear, out float depth_value, out float id_value, out float occlusion_value) {
	alpha_value = use_tex_alpha ? texture(tex_alpha, uv).r : 1.0;
	float roots = use_tex_roots ? texture(tex_roots, uv).r : uv.y;
	if (invert_roots) roots = 1.0 - roots;
	float gradient = pow(clamp(roots, 0.0, 1.0), tip_curve_power);
	vec3 rc = OUTPUT_IS_SRGB ? hair_srgb_to_lin(root_color) : root_color;
	vec3 mc = OUTPUT_IS_SRGB ? hair_srgb_to_lin(mid_color) : mid_color;
	vec3 tc = OUTPUT_IS_SRGB ? hair_srgb_to_lin(tip_color) : tip_color;
	vec3 dc = OUTPUT_IS_SRGB ? hair_srgb_to_lin(dye_color) : dye_color;
	color_linear = gradient < 0.5 ? mix(rc, mc, gradient * 2.0) : mix(mc, tc, (gradient - 0.5) * 2.0);
	color_linear *= hair_brightness;
	if (use_tex_dye_mask && dye_strength > 0.001) {
		float mask = pow(clamp(texture(tex_dye_mask, uv).r, 0.0, 1.0), dye_power);
		color_linear = mix(color_linear, dc, clamp(mask * dye_strength, 0.0, 1.0));
	}
	if (use_height_dye) {
		float height_mask = pow(1.0 - smoothstep(dye_y_low, max(dye_y_high, dye_y_low + 0.01), hair_model_y), dye_power);
		color_linear = mix(color_linear, tc * hair_brightness, clamp(height_mask, 0.0, 1.0));
	}
	depth_value = use_tex_depth ? texture(tex_depth, uv).r : 0.65;
	id_value = use_tex_id ? texture(tex_id, uv).r : 0.5;
	occlusion_value = use_tex_occlusion ? texture(tex_occlusion, uv).r : 1.0;
	color_linear *= mix(0.86, 1.14, id_value);
}

vec3 hair_lit_albedo(vec3 color_linear) {
	float luma = dot(color_linear, vec3(0.2126, 0.7152, 0.0722));
	vec3 desaturated = mix(color_linear, vec3(luma), clamp(hair_lit_desat, 0.0, 1.0));
	vec3 adjusted = pow(max(desaturated, vec3(0.0)), vec3(max(lit_albedo_gamma, 0.001))) * lit_albedo_gain;
	return OUTPUT_IS_SRGB ? hair_lin_to_srgb(adjusted) : adjusted;
}

void fragment() {
	float alpha_value;
	float depth_value;
	float id_value;
	float occlusion_value;
	vec3 color_linear;
	hair_get_surface(UV, alpha_value, color_linear, depth_value, id_value, occlusion_value);
	float cutoff = max(alpha_scissor, core_cutoff);
#ifdef HAIR_FRINGE
	if (alpha_value <= 0.0 || alpha_value >= cutoff) discard;
	ALPHA = alpha_value;
#else
	if (alpha_value < cutoff) discard;
#endif
	ALBEDO = hair_lit_albedo(color_linear);
	ROUGHNESS = clamp(roughness_val, 0.0, 1.0);
	METALLIC = 0.0;
	SPECULAR = 0.5;
	AO = mix(0.34, 1.0, clamp(depth_value, 0.0, 1.0)) * clamp(occlusion_value, 0.0, 1.0);
	AO_LIGHT_AFFECT = 0.0;
	BACKLIGHT = ALBEDO * (0.08 + 0.12 * (1.0 - depth_value));
	if (debug_view_mode == 1) {
		EMISSION = clamp(OUTPUT_IS_SRGB ? hair_lin_to_srgb(color_linear) : color_linear, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0); ROUGHNESS = 1.0; SPECULAR = 0.0; AO = 0.0;
	} else if (debug_view_mode == 2) {
		ALBEDO = vec3(0.461); ROUGHNESS = 0.95; SPECULAR = 0.0; AO = 1.0; EMISSION = vec3(0.0);
	} else if (debug_view_mode == 3) {
		ALBEDO = vec3(0.461); AO = 1.0; EMISSION = vec3(0.0);
	}
	if (debug_view_mode >= 1 && debug_view_mode <= 3) BACKLIGHT = vec3(0.0);
}
