shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_lambert, specular_schlick_ggx;

// Ports UE 5.6.1 Paragon M_HairSheet_Master2 + verbatim HairBsdf.ush / EvaluateEnvHair
// for Godot 4 (OpenGL 3.3 Compatibility & Forward+).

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

// Exact UE 5.6.1 Hair BSDF parameters
uniform bool use_ue5_hair_bsdf = true;
uniform float hair_scatter : hint_range(0.0, 1.0) = 0.03;
uniform float hair_specular : hint_range(0.0, 1.0) = 0.5991;
uniform float dye_scatter : hint_range(0.0, 1.0) = 0.0;
uniform float dye_roughness : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_strand_t;
varying float v_strand_id;
varying float v_occ;
varying vec3 v_hair_col;
varying vec3 v_spec_tint;
varying vec3 v_hair_params; // (scatter, roughness, specular)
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

float ue5_pow5(float x) {
	float x2 = x * x;
	return x2 * x2 * x;
}

// --- Verbatim UE 5.6.1 HairBsdf.ush & HairStrandsEnvironmentLightingCommon.ush ---
float hair_g(float b, float theta) {
	float denom_b = max(b, 0.01);
	float safe_b = max(b, 1e-4);
	return exp(-0.5 * theta * theta / (safe_b * safe_b)) / (sqrt(2.0 * PI) * denom_b);
}

float hair_f(float cos_theta) {
	// IOR n = 1.55 -> F0 = ((1 - 1.55)/(1 + 1.55))^2 = 0.0465206
	const float f0 = 0.0465206;
	return f0 + (1.0 - f0) * ue5_pow5(1.0 - clamp(cos_theta, 0.0, 1.0));
}

vec3 hair_kajiya_diffuse(vec3 base_col, float scatter, vec3 l, vec3 v, vec3 t, float shadow) {
	float kajiya_diff = 1.0 - abs(dot(t, l));
	vec3 fn_raw = v - t * dot(v, t);
	vec3 fake_n = dot(fn_raw, fn_raw) > 1e-6 ? normalize(fn_raw) : vec3(0.0, 0.0, 1.0);
	float nol = clamp((dot(fake_n, l) + 1.0) * 0.25, 0.0, 1.0);
	float diff_scatter = (1.0 / PI) * mix(nol, kajiya_diff, 0.33) * scatter;
	float luma = dot(base_col, vec3(0.2126, 0.7152, 0.0722));
	vec3 base_over_luma = abs(base_col / max(luma, 0.0001));
	vec3 scatter_tint = shadow < 1.0 ? pow(max(base_over_luma, vec3(1e-4)), vec3(1.0 - shadow)) : vec3(1.0);
	return sqrt(max(abs(base_col), vec3(0.0))) * diff_scatter * scatter_tint;
}

vec3 hair_shading_ue5(vec3 base_col, float scatter, float rough, float spec, vec3 l, vec3 v, vec3 t, float shadow, float backlit, float area) {
	float cr = clamp(rough, 1.0 / 255.0, 1.0);
	float vol = dot(v, l);
	float sin_tl = clamp(dot(t, l), -1.0, 1.0);
	float sin_tv = clamp(dot(t, v), -1.0, 1.0);
	float cos_td = max(cos(0.5 * abs(asin(sin_tv) - asin(sin_tl))), 0.01);

	vec3 lp = l - sin_tl * t;
	vec3 vp = v - sin_tv * t;
	float cos_phi = dot(lp, vp) * inversesqrt(max(dot(lp, lp) * dot(vp, vp), 1e-4));
	float cos_half_phi = sqrt(clamp(0.5 + 0.5 * cos_phi, 0.0, 1.0));

	float n_prime = 1.19 / cos_td + 0.36 * cos_td;
	float shift = 0.035;
	float b0 = area + cr * cr;
	float b1 = area + (cr * cr) * 0.5;
	float b2 = area + (cr * cr) * 2.0;

	vec3 safe_bc = max(abs(base_col), vec3(0.0001));
	vec3 s = vec3(0.0);

	// R lobe
	{
		float a0 = -shift * 2.0;
		float sa = sin(a0);
		float ca = cos(a0);
		float shift_r = 2.0 * sa * (ca * cos_half_phi * sqrt(max(1.0 - sin_tv * sin_tv, 0.0)) + sa * sin_tv);
		float mp = hair_g(b0 * sqrt(2.0) * cos_half_phi, sin_tl + sin_tv - shift_r);
		float np = 0.25 * cos_half_phi;
		float fp = hair_f(sqrt(clamp(0.5 + 0.5 * vol, 0.0, 1.0)));
		s += vec3(mp * np * fp * (spec * 2.0) * mix(1.0, backlit, clamp(-vol, 0.0, 1.0)));
	}
	// TT lobe (legacy absorption matching InitHairTransmittanceData(true))
	{
		float mp = hair_g(b1, sin_tl + sin_tv - shift);
		float a = 1.0 / max(n_prime, 0.01);
		float h = cos_half_phi * (1.0 + a * (0.6 - 0.8 * cos_phi));
		float f = hair_f(cos_td * sqrt(clamp(1.0 - h * h, 0.0, 1.0)));
		float fp = (1.0 - f) * (1.0 - f);
		vec3 tp = pow(safe_bc, vec3(0.5 * sqrt(max(1.0 - (h * a) * (h * a), 0.0)) / cos_td));
		float np = exp(-3.65 * cos_phi - 3.98);
		s += mp * np * fp * tp * backlit;
	}
	// TRT lobe
	{
		float mp = hair_g(b2, sin_tl + sin_tv - shift * 4.0);
		float f = hair_f(cos_td * 0.5);
		float fp = (1.0 - f) * (1.0 - f) * f;
		vec3 tp = pow(safe_bc, vec3(0.8 / cos_td));
		float np = exp(17.0 * cos_phi - 16.78);
		s += mp * np * fp * tp;
	}

	// Multiple scattering (OpaqueVisibility=1, GlobalScattering=1, LocalScattering=0) + KajiyaKayDiffuseAttenuation
	s += hair_kajiya_diffuse(base_col, scatter, l, v, t, shadow);
	return max(s, vec3(0.0));
}

vec3 evaluate_env_hair(vec3 base_col, float scatter, float rough, float spec, vec3 v, vec3 t) {
	vec3 ol_raw = v - t * dot(v, t);
	vec3 out_l = dot(ol_raw, ol_raw) > 1e-6 ? normalize(ol_raw) : vec3(0.0, 0.0, 1.0);
	return min(vec3(1.0), 2.0 * PI * hair_shading_ue5(base_col, scatter, rough, spec, out_l, v, t, 1.0, 0.0, 0.2));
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

	float dye_w = 0.0;
	if (use_tex_dye_mask && dye_strength > 0.001) {
		float dm = pow(clamp(texture(tex_dye_mask, UV).r, 0.0, 1.0), dye_power);
		dye_w = max(dye_w, clamp(dm * dye_strength, 0.0, 1.0));
		hair_col_lin = mix(hair_col_lin, dc, clamp(dm * dye_strength, 0.0, 1.0));
	}
	if (use_height_dye) {
		float ht = pow(clamp(1.0 - smoothstep(dye_y_low, max(dye_y_high, dye_y_low + 0.01), v_model_y), 0.0, 1.0), dye_power);
		dye_w = max(dye_w, clamp(ht, 0.0, 1.0));
		hair_col_lin = mix(hair_col_lin, tc * hair_brightness, clamp(ht, 0.0, 1.0));
	}

	float occ_shade = mix(0.34, 1.0, clamp(occ_m, 0.0, 1.0));
	hair_col_lin *= mix(0.86, 1.14, id_m);
	vec3 hair_col_out = OUTPUT_IS_SRGB ? _lin_to_srgb(clamp(hair_col_lin, 0.0, 1.0)) : clamp(hair_col_lin, 0.0, 1.0);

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
	v_spec_tint = OUTPUT_IS_SRGB ? _srgb_to_lin(specular_tint) : specular_tint;

	float eff_scatter = dye_scatter > 0.001 ? mix(hair_scatter, dye_scatter, dye_w) : hair_scatter;
	float eff_rough = dye_roughness > 0.001 ? mix(roughness_val, dye_roughness, dye_w) : roughness_val;

	if (use_ue5_hair_bsdf) {
		v_hair_col = clamp(hair_col_lin, vec3(0.0005), vec3(1.0));
		v_hair_params = vec3(eff_scatter, clamp(eff_rough, 0.04, 1.0), hair_specular);
		vec3 v_view = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
		vec3 env_lin = evaluate_env_hair(v_hair_col, v_hair_params.x, v_hair_params.y, v_hair_params.z, v_view, v_strand_t);
		ALBEDO = OUTPUT_IS_SRGB ? _lin_to_srgb(env_lin) : env_lin;
		METALLIC = 0.0;
		SPECULAR = 0.0;
		ROUGHNESS = v_hair_params.y;
		AO = occ_shade;
		AO_LIGHT_AFFECT = 0.0;
	} else {
		vec3 lit_hair_lin = pow(clamp(hair_col_lin, 0.0, 1.0), vec3(1.30)) * 0.65;
		vec3 lit_hair_out = OUTPUT_IS_SRGB ? _lin_to_srgb(lit_hair_lin) : lit_hair_lin;
		v_hair_col = max(lit_hair_lin, vec3(0.002));
		v_hair_params = vec3(hair_scatter, roughness_val, hair_specular);
		ALBEDO = lit_hair_out;
		ROUGHNESS = roughness_val;
		METALLIC = 0.0;
		SPECULAR = 0.40;
		AO = occ_shade;
		AO_LIGHT_AFFECT = 0.0;
	}

	ALPHA = alpha_m;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;

	if (debug_view_mode == 1) {
		EMISSION = clamp(hair_col_out, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 0.0;
	} else if (debug_view_mode == 2) {
		ALBEDO = vec3(0.461);
		METALLIC = 0.0;
		ROUGHNESS = 0.95;
		SPECULAR = 0.0;
		AO = 1.0;
		EMISSION = vec3(0.0);
	} else if (debug_view_mode == 3) {
		ALBEDO = vec3(0.461);
		METALLIC = 0.0;
		AO = 1.0;
		EMISSION = vec3(0.0);
	}
}

void light() {
	vec3 n = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
	vec3 l = dot(LIGHT, LIGHT) > 1e-6 ? normalize(LIGHT) : vec3(0.0, 0.0, 1.0);
	vec3 v = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
	vec3 h_raw = l + v;
	vec3 h = dot(h_raw, h_raw) > 1e-6 ? normalize(h_raw) : n;
	float ndl = dot(n, l);

	if (debug_view_mode != 1) {
		vec3 light_e = LIGHT_COLOR * ATTENUATION / PI;
		vec3 t = dot(v_strand_t, v_strand_t) > 1e-6 ? normalize(v_strand_t) : vec3(0.0, 1.0, 0.0);
		if (debug_view_mode == 2) {
			DIFFUSE_LIGHT += vec3(max(ndl, 0.0)) * light_e;
		} else if (debug_view_mode == 3) {
			DIFFUSE_LIGHT += vec3(max(ndl, 0.0)) * light_e;
			float jitter = (v_strand_id - 0.5) * 0.14;
			vec3 t1_raw = t + n * (primary_shift + jitter);
			vec3 t2_raw = t + n * (secondary_shift + jitter);
			vec3 t1 = dot(t1_raw, t1_raw) > 1e-6 ? normalize(t1_raw) : t;
			vec3 t2 = dot(t2_raw, t2_raw) > 1e-6 ? normalize(t2_raw) : t;
			float dir_atten = smoothstep(-0.35, 0.35, ndl) * v_occ;
			float spec1 = kajiya_kay_lobe(t1, h, primary_spec_power) * 0.88;
			float spec2 = kajiya_kay_lobe(t2, h, secondary_spec_power) * 0.58;
			SPECULAR_LIGHT += light_e * dir_atten * spec_strength * (vec3(0.42) * spec1 + vec3(0.18) * spec2);
		} else if (use_ue5_hair_bsdf) {
			DIFFUSE_LIGHT += vec3(0.0);
			SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * hair_shading_ue5(v_hair_col, v_hair_params.x, v_hair_params.y, v_hair_params.z, l, v, t, ATTENUATION, 1.0, 0.0);
		} else {
			float wrap_diff = clamp((ndl + 0.40) / 1.40, 0.0, 1.0);
			float back_scatter = pow(max(dot(v, -l), 0.0), 4.2) * 0.22 * v_occ;
			DIFFUSE_LIGHT += (vec3(wrap_diff) + v_hair_col * back_scatter * 1.2) * light_e;
			float jitter = (v_strand_id - 0.5) * 0.14;
			vec3 t1_raw = t + n * (primary_shift + jitter);
			vec3 t2_raw = t + n * (secondary_shift + jitter);
			vec3 t1 = dot(t1_raw, t1_raw) > 1e-6 ? normalize(t1_raw) : t;
			vec3 t2 = dot(t2_raw, t2_raw) > 1e-6 ? normalize(t2_raw) : t;
			float dir_atten = smoothstep(-0.35, 0.35, ndl) * v_occ;
			float spec1 = kajiya_kay_lobe(t1, h, primary_spec_power) * 0.88;
			vec3 col1 = mix(vec3(1.0), v_spec_tint, 0.12);
			float spec2 = kajiya_kay_lobe(t2, h, secondary_spec_power) * 0.58;
			vec3 col2 = clamp(v_hair_col * mix(vec3(1.0), v_spec_tint, secondary_tint_mix) * 1.75, vec3(0.01), vec3(1.2));
			SPECULAR_LIGHT += light_e * dir_atten * spec_strength * (col1 * spec1 + col2 * spec2);
		}
	}
}
