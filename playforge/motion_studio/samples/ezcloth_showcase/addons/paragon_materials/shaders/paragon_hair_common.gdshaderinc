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
uniform vec3 specular_tint : source_color = vec3(1.0, 0.94, 0.90);
uniform float spec_strength : hint_range(0.0, 2.0) = 0.45;
uniform float secondary_tint_mix : hint_range(0.0, 1.0) = 0.35;
uniform float scatter_strength : hint_range(0.0, 1.0) = 0.20;
uniform float anisotropy_shift : hint_range(-0.5, 0.5) = 0.10;
uniform bool invert_dye_mask = false;
uniform bool strand_along_binormal = true;

varying float hair_model_y;
varying vec3 v_hair_col_lin;
varying float v_hair_depth;
varying float v_hair_id;
varying vec3 v_hair_tangent;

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
		float raw_m = clamp(texture(tex_dye_mask, uv).r, 0.0, 1.0);
		if (invert_dye_mask) raw_m = 1.0 - raw_m;
		float mask = pow(raw_m, dye_power);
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

#include "hair_wetness.gdshaderinc"

#include "res://scripts/repair_growth.gdshaderinc"
void fragment() {
	if (growth_clock >= 0.0 && growth_depth > growth_clock) discard;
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
	float wet = lock_wetness((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	color_linear *= 1.0 - 0.46 * wet;
	ALBEDO = hair_lit_albedo(color_linear);
	ROUGHNESS = mix(clamp(roughness_val, 0.0, 1.0), 0.20, wet);
	METALLIC = 0.0;
	SPECULAR = 0.5 + 0.28 * wet;
	AO = mix(0.34, 1.0, clamp(depth_value, 0.0, 1.0)) * clamp(occlusion_value, 0.0, 1.0);
	AO_LIGHT_AFFECT = 0.0;
	BACKLIGHT = ALBEDO * (0.08 + 0.12 * (1.0 - depth_value));
	v_hair_col_lin = color_linear;
	v_hair_depth = clamp(depth_value, 0.0, 1.0);
	v_hair_id = clamp(id_value, 0.0, 1.0);
	vec3 raw_strand_t = strand_along_binormal ? BINORMAL : TANGENT;
	v_hair_tangent = dot(raw_strand_t, raw_strand_t) > 1e-4 ? normalize(raw_strand_t) : vec3(0.0, 1.0, 0.0);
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

void light() {
	if (debug_view_mode == 1) {
		DIFFUSE_LIGHT += vec3(0.0);
	} else {
		vec3 n = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
		vec3 l = dot(LIGHT, LIGHT) > 1e-6 ? normalize(LIGHT) : vec3(0.0, 0.0, 1.0);
		vec3 v = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
		float ndl = dot(n, l);
		vec3 light_e = LIGHT_COLOR * ATTENUATION / PI;
		float lambert = max(ndl, 0.0);
		if (debug_view_mode == 2) {
			DIFFUSE_LIGHT += vec3(lambert) * light_e;
		} else {
			// Wrapped strand diffuse + depth self-shadowing + forward scatter
			float depth_ao = mix(0.42, 1.0, v_hair_depth);
			float wrap_diff = clamp((ndl + 0.35) / 1.35, 0.0, 1.0) * depth_ao;
			float back_scatter = pow(max(dot(v, -l), 0.0), 3.0) * scatter_strength * (0.4 + 0.6 * (1.0 - v_hair_depth));
			DIFFUSE_LIGHT += (debug_view_mode == 3 ? vec3(lambert) : vec3(wrap_diff + back_scatter * 0.65)) * light_e;

			// UE4 Kajiya-Kay / Marschner dual-lobe anisotropic strand highlight
			float t_ok = step(1e-4, dot(v_hair_tangent, v_hair_tangent));
			vec3 t = t_ok > 0.5 ? normalize(v_hair_tangent) : normalize(cross(n, vec3(1.0, 0.0, 0.0)) + vec3(0.0, 1e-4, 0.0));
			vec3 h_raw = l + v;
			vec3 h = dot(h_raw, h_raw) > 1e-6 ? normalize(h_raw) : n;
			float shift_var = (v_hair_id - 0.5) * 0.16;
			vec3 t1 = normalize(t + n * (anisotropy_shift + shift_var));
			vec3 t2 = normalize(t + n * (-anisotropy_shift * 0.85 + shift_var * 0.7));
			float td1 = dot(t1, h);
			float td2 = dot(t2, h);
			float sin1 = sqrt(max(1.0 - td1 * td1, 0.0));
			float sin2 = sqrt(max(1.0 - td2 * td2, 0.0));
			float rough = clamp(roughness_val, 0.12, 0.90);
			float exp1 = mix(110.0, 14.0, rough);
			float exp2 = mix(42.0, 7.0, rough);
			float spec1 = pow(sin1, exp1) * 0.55;
			float spec2 = pow(sin2, exp2) * 0.35;
			vec3 tint1 = OUTPUT_IS_SRGB ? hair_srgb_to_lin(specular_tint) : specular_tint;
			vec3 tint2 = mix(tint1, max(v_hair_col_lin * 2.2, vec3(0.06)), secondary_tint_mix);
			float mask = smoothstep(-0.20, 0.35, ndl) * depth_ao * spec_strength;
			SPECULAR_LIGHT += (tint1 * spec1 + tint2 * spec2) * mask * light_e;
		}
	}
}
