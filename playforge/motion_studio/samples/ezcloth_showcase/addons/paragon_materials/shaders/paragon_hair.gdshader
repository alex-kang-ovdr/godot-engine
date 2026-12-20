shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

// Ports UE4 Paragon M_HairSheet_Master2 for Godot 4 (Compatibility & Forward+).
// Features alpha cutout, root-mid-tip gradient + UE4 DyeMask (black->crimson / black->ash tips),
// hair_brightness (matches M_Sparrow_hair_Inst Brightness=0.5), deep inner-mass AO/depth shadowing,
// and Marschner-inspired dual-highlight (white R primary + hair-tinted TRT secondary).

uniform sampler2D tex_alpha : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_roots : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_depth : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_id : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_flow : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_occlusion : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_dye_mask : filter_linear_mipmap, repeat_enable;

uniform bool use_tex_alpha = false;
uniform bool use_tex_roots = false;
uniform bool use_tex_depth = false;
uniform bool use_tex_id = false;
uniform bool use_tex_flow = false;
uniform bool use_tex_occlusion = false;
uniform bool use_tex_dye_mask = false;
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
uniform vec3 specular_tint : source_color = vec3(1.0, 0.72, 0.48);

uniform float alpha_scissor : hint_range(0.05, 0.95) = 0.36;
uniform float primary_shift : hint_range(-0.6, 0.6) = 0.08;
uniform float secondary_shift : hint_range(-0.6, 0.6) = -0.14;
uniform float primary_spec_power : hint_range(8.0, 180.0) = 96.0;
uniform float secondary_spec_power : hint_range(4.0, 96.0) = 24.0;
uniform float spec_strength : hint_range(0.0, 1.8) = 0.36;
uniform float secondary_tint_mix : hint_range(0.0, 1.0) = 0.72;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.36;

varying vec3 v_strand_t;
varying float v_strand_id;
varying float v_occ;
varying vec3 v_hair_col;
varying vec3 v_spec_tint;
varying float v_model_y;

void vertex() {
	v_model_y = VERTEX.y;
}

vec3 _srgb_to_lin(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

vec3 _lin_to_srgb(vec3 c) {
	vec3 x = max(c, vec3(0.0));
	return mix(x * 12.92, 1.055 * pow(x, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), x));
}

float kajiya_kay_lobe(vec3 t, vec3 h, float exp_val) {
	float tdoth = clamp(dot(t, h), -1.0, 1.0);
	float sin_th = sqrt(max(1.0 - tdoth * tdoth, 0.0));
	return pow(max(sin_th, 0.0), exp_val);
}

void fragment() {
	float alpha_m = use_tex_alpha ? texture(tex_alpha, UV).r : 1.0;
	if (alpha_m < alpha_scissor) {
		discard;
	}

	float root_raw = use_tex_roots ? texture(tex_roots, UV).r : UV.y;
	if (invert_roots) {
		root_raw = 1.0 - root_raw;
	}
	float root_t = pow(clamp(root_raw, 0.0, 1.0), tip_curve_power);
	float depth_m = use_tex_depth ? texture(tex_depth, UV).r : 0.65;
	float id_m = use_tex_id ? texture(tex_id, UV).r : 0.5;
	float occ_m = use_tex_occlusion ? texture(tex_occlusion, UV).r : 1.0;

	vec3 rc = OUTPUT_IS_SRGB ? _srgb_to_lin(root_color) : root_color;
	vec3 mc = OUTPUT_IS_SRGB ? _srgb_to_lin(mid_color) : mid_color;
	vec3 tc = OUTPUT_IS_SRGB ? _srgb_to_lin(tip_color) : tip_color;
	vec3 dc = OUTPUT_IS_SRGB ? _srgb_to_lin(dye_color) : dye_color;

	vec3 hair_col_lin = root_t < 0.5
		? mix(rc, mc, root_t * 2.0)
		: mix(mc, tc, (root_t - 0.5) * 2.0);
	hair_col_lin *= hair_brightness;

	// UE4 DyeMask blend or model-space height tip dye (Countess jet-black -> crimson / ash-silver tips)
	if (use_tex_dye_mask && dye_strength > 0.001) {
		float dm = pow(clamp(texture(tex_dye_mask, UV).r, 0.0, 1.0), dye_power);
		hair_col_lin = mix(hair_col_lin, dc, clamp(dm * dye_strength, 0.0, 1.0));
	}
	if (use_height_dye) {
		float ht = pow(clamp(1.0 - smoothstep(dye_y_low, max(dye_y_high, dye_y_low + 0.01), v_model_y), 0.0, 1.0), dye_power);
		hair_col_lin = mix(hair_col_lin, tc * hair_brightness, clamp(ht, 0.0, 1.0));
	}

	float occ_shade = mix(0.34, 1.0, clamp(occ_m, 0.0, 1.0));
	hair_col_lin *= mix(0.86, 1.14, id_m);
	vec3 hair_col_out = OUTPUT_IS_SRGB ? _lin_to_srgb(clamp(hair_col_lin, 0.0, 1.0)) : clamp(hair_col_lin, 0.0, 1.0);
	vec3 lit_hair_lin = pow(clamp(hair_col_lin, 0.0, 1.0), vec3(1.30)) * 0.65;
	vec3 lit_hair_out = OUTPUT_IS_SRGB ? _lin_to_srgb(lit_hair_lin) : lit_hair_lin;

	vec3 flow_ts = vec3(0.0, -1.0, 0.0);
	if (use_tex_flow) {
		vec3 f = texture(tex_flow, UV).rgb * 2.0 - 1.0;
		f.y = -f.y;
		if (dot(f, f) > 1e-4) {
			flow_ts = normalize(f);
		}
	}
	vec3 st = TANGENT * flow_ts.x + BINORMAL * flow_ts.y + NORMAL * 0.02;
	v_strand_t = dot(st, st) > 1e-6 ? normalize(st) : vec3(0.0, 1.0, 0.0);
	v_strand_id = id_m;
	v_occ = clamp(occ_shade * mix(0.52, 1.0, depth_m), 0.16, 1.0);
	v_hair_col = max(lit_hair_lin, vec3(0.002));
	v_spec_tint = OUTPUT_IS_SRGB ? _srgb_to_lin(specular_tint) : specular_tint;

	ALBEDO = lit_hair_out;
	ALPHA = alpha_m;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;
	ROUGHNESS = roughness_val;
	METALLIC = 0.0;
	SPECULAR = 0.40;
	AO = occ_shade;
	AO_LIGHT_AFFECT = 0.58;

	if (debug_view_mode == 1) {
		EMISSION = clamp(hair_col_out, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 0.0;
	} else if (debug_view_mode == 2) {
		ALBEDO = vec3(0.30);
		METALLIC = 0.0;
		ROUGHNESS = 0.95;
		SPECULAR = 0.0;
		AO = v_occ;
		EMISSION = vec3(0.0);
	} else if (debug_view_mode == 3) {
		ALBEDO = vec3(0.30);
		METALLIC = 0.0;
		AO = v_occ;
		EMISSION = vec3(0.0);
	}
}

void light() {
	vec3 n = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
	vec3 l = dot(LIGHT, LIGHT) > 1e-6 ? normalize(LIGHT) : vec3(0.0, 0.0, 1.0);
	vec3 v = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
	vec3 h = l + v;
	h = dot(h, h) > 1e-6 ? normalize(h) : n;
	float ndl = dot(n, l);

	if (debug_view_mode != 1) {
		vec3 light_e = LIGHT_COLOR * ATTENUATION / PI;
		if (debug_view_mode == 2) {
			DIFFUSE_LIGHT += vec3(max(ndl, 0.0) * mix(0.55, 1.0, v_occ)) * light_e;
		} else {
			// Soft wrapped hair diffuse + translucent backlit scatter (Marschner TT-inspired)
			if (debug_view_mode == 3) {
				DIFFUSE_LIGHT += vec3(max(ndl, 0.0)) * light_e;
			} else {
				float wrap_diff = clamp((ndl + 0.40) / 1.40, 0.0, 1.0);
				float back_scatter = pow(max(dot(v, -l), 0.0), 4.2) * 0.22 * v_occ;
				DIFFUSE_LIGHT += (vec3(wrap_diff) + v_hair_col * back_scatter * 1.2) * light_e;
			}

			// Strand tangent in view space passed from fragment()
			vec3 t = dot(v_strand_t, v_strand_t) > 1e-6 ? normalize(v_strand_t) : vec3(0.0, 1.0, 0.0);
			float jitter = (v_strand_id - 0.5) * 0.14;
			vec3 t1_raw = t + n * (primary_shift + jitter);
			vec3 t2_raw = t + n * (secondary_shift + jitter);
			vec3 t1 = dot(t1_raw, t1_raw) > 1e-6 ? normalize(t1_raw) : t;
			vec3 t2 = dot(t2_raw, t2_raw) > 1e-6 ? normalize(t2_raw) : t;

			float dir_atten = smoothstep(-0.35, 0.35, ndl) * v_occ;
			// R primary: crisp neutral white cuticle sheen (keeps jet-black hair genuinely black!)
			float spec1 = kajiya_kay_lobe(t1, h, primary_spec_power) * 0.88;
			vec3 col1 = debug_view_mode == 3 ? vec3(0.42) : mix(vec3(1.0), v_spec_tint, 0.12);
			// TRT secondary: broader highlight tinted by local hair albedo (black stays subtle, crimson glows red!)
			float spec2 = kajiya_kay_lobe(t2, h, secondary_spec_power) * 0.58;
			vec3 col2 = debug_view_mode == 3 ? vec3(0.18) : clamp(v_hair_col * mix(vec3(1.0), v_spec_tint, secondary_tint_mix) * 1.75, vec3(0.01), vec3(1.2));
			SPECULAR_LIGHT += light_e * dir_atten * spec_strength * (col1 * spec1 + col2 * spec2);
		}
	}
}
