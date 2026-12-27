shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Ports UE4 Paragon ML_Skin + MF_SkinPores + M_Countess_Skin3 makeup mask
// Energy-conserving Burley wrap diffuse + shadow-terminator SSS + dual-lobe GGX specular.

// Samplers (8 total, safely within GLES3 16-texture limit)
uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_spec : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_rgba : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_pore_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_pore_spec : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_makeup_mask : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_pbr_mrsa : filter_linear_mipmap, repeat_enable;

uniform bool use_tex_albedo = false;
uniform bool use_tex_normal = false;
uniform bool use_tex_spec = false;
uniform bool use_tex_rgba = false;
uniform bool use_tex_pore_normal = false;
uniform bool use_tex_pore_spec = false;
uniform bool use_tex_makeup_mask = false;
uniform bool use_tex_pbr_mrsa = false;
uniform bool apply_makeup_albedo = true;
uniform bool use_albedo_a_rough = false;
uniform bool ue_normal_flip_y = true;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.85;
uniform int debug_view_mode = 0;

uniform vec3 base_tint : source_color = vec3(1.0, 0.96, 0.94);
uniform float colour_scale : hint_range(0.2, 2.0) = 1.0;
uniform bool ao_from_rgba_alpha = false;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.52;
uniform vec3 fallback_skin_color : source_color = vec3(0.76, 0.56, 0.45);
uniform vec3 sss_color : source_color = vec3(0.84, 0.22, 0.14);
uniform float sss_strength : hint_range(0.0, 1.2) = 0.34;
uniform float wrap_amount : hint_range(0.0, 0.7) = 0.28;
uniform float roughness_base : hint_range(0.15, 0.95) = 0.46;
uniform float roughness_scale : hint_range(0.3, 1.6) = 1.0;
uniform float spec_intensity : hint_range(0.0, 1.5) = 0.58;
uniform float pore_tile : hint_range(4.0, 64.0) = 22.0;
uniform float pore_strength : hint_range(0.0, 1.2) = 0.42;

// M_Countess_Skin3 makeup controls (R=unused/brow, G=lipstick, B=eyeshadow, A=pore mask)
uniform vec3 lipstick_color : source_color = vec3(0.48, 0.01, 0.02);
uniform float lip_roughness : hint_range(0.08, 0.8) = 0.22;
uniform vec3 eyeshadow_color : source_color = vec3(0.38, 0.01, 0.02);
uniform float eyeshadow_power : hint_range(0.0, 1.5) = 0.75;
uniform float diffuse_exposure : hint_range(0.4, 1.4) = 0.88;

uniform vec3 rim_color : source_color = vec3(0.86, 0.80, 0.76);
uniform float rim_strength : hint_range(0.0, 1.2) = 0.0;

varying float v_sss_mask;
varying float v_lip_mask;
varying vec3 v_sss_col;
varying vec3 v_base_lin;
varying vec4 v_pbr_mrsa;

vec3 _srgb_to_lin(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

float ue5_pow5(float x) {
	float x2 = x * x;
	return x2 * x2 * x;
}

float ue5_d_ggx(float a2, float noh) {
	float d = (noh * a2 - noh) * noh + 1.0;
	return a2 / max(PI * d * d, 1e-6);
}

float ue5_vis_smith_joint_approx(float a2, float nov, float nol) {
	float a = sqrt(max(a2, 1e-8));
	float vis_v = nol * (nov * (1.0 - a) + a);
	float vis_l = nov * (nol * (1.0 - a) + a);
	return 0.5 / max(vis_v + vis_l, 1e-5);
}

vec3 ue5_f_schlick(vec3 f0, float voh) {
	float fc = ue5_pow5(1.0 - clamp(voh, 0.0, 1.0));
	return clamp(50.0 * f0.g, 0.0, 1.0) * fc + (1.0 - fc) * f0;
}

vec3 ue5_diffuse_burley(vec3 diff_col, float rough, float nov, float nol, float voh) {
	float fd90 = 0.5 + 2.0 * voh * voh * rough;
	float fdv = 1.0 + (fd90 - 1.0) * ue5_pow5(1.0 - nov);
	float fdl = 1.0 + (fd90 - 1.0) * ue5_pow5(1.0 - nol);
	return diff_col * ((1.0 / PI) * fdv * fdl);
}

vec3 blend_angle_corrected_normals(vec3 base_n, vec3 detail_n) {
	vec3 t = base_n * vec3(2.0, 2.0, 2.0) + vec3(-1.0, -1.0, 0.0);
	vec3 u = detail_n * vec3(-2.0, -2.0, 2.0) + vec3(1.0, 1.0, -1.0);
	float d = dot(t, u);
	vec3 r = t * d - u * t.z;
	float len_sq = dot(r, r);
	if (len_sq > 1e-6) {
		return normalize(r) * 0.5 + 0.5;
	}
	return base_n;
}

float ggx_d(float ndh, float r) {
	float a = r * r;
	float a2 = a * a;
	float denom = ndh * ndh * (a2 - 1.0) + 1.0;
	return a2 / max(PI * denom * denom, 1e-4);
}

void fragment() {
	vec4 alb_tex = use_tex_albedo ? texture(tex_albedo, UV) : vec4(fallback_skin_color, 0.55);
	vec3 alb = alb_tex.rgb * base_tint * colour_scale;

	float spec_m = 0.45;
	if (use_tex_spec) {
		spec_m = texture(tex_spec, UV).r;
	} else if (use_albedo_a_rough) {
		spec_m = clamp(alb_tex.a, 0.12, 0.92);
	}
	if (use_tex_pore_spec) {
		float ps = texture(tex_pore_spec, UV * pore_tile).r;
		spec_m *= mix(0.84, 1.16, ps);
	}
	spec_m = clamp(spec_m, 0.08, 0.98);

	float rough = clamp(roughness_base * roughness_scale * mix(1.22, 0.76, spec_m), 0.20, 0.88);
	float ao = 1.0;
	float sss_m = 0.78;
	if (use_tex_rgba) {
		vec4 rgba = texture(tex_rgba, UV);
		float ao_raw = ao_from_rgba_alpha ? rgba.a : rgba.r;
		ao = mix(1.0, clamp(ao_raw, 0.22, 1.0), ao_strength);
		sss_m = ao_from_rgba_alpha ? 0.78 : clamp(mix(0.45, 1.0, rgba.g), 0.25, 1.0);
	}

	float pore_mask = 1.0;
	float lip_w = 0.0;
	if (use_tex_makeup_mask) {
		vec4 mk = texture(tex_makeup_mask, UV);
		lip_w = clamp(mk.g, 0.0, 1.0);
		// Verified on T_Countess_Head_shoulders_Mask.png: R = eye-band mask, G = lipstick, B = scalp
		float eye_w = clamp(mk.r, 0.0, 1.0);
		pore_mask = mix(0.35, 1.0, clamp(mk.a, 0.0, 1.0));
		if (apply_makeup_albedo) {
			alb = mix(alb, eyeshadow_color * 0.78 + alb * eyeshadow_color * 0.45, clamp(eye_w * eyeshadow_power, 0.0, 0.94));
			alb = mix(alb, alb * lipstick_color * 1.65, lip_w);
		}
		rough = mix(rough, lip_roughness, lip_w);
		spec_m = mix(spec_m, min(spec_m * 1.45, 0.95), lip_w);
		sss_m = mix(sss_m, 0.95, lip_w);
	}
	v_sss_mask = sss_m;
	v_lip_mask = lip_w;
	v_sss_col = OUTPUT_IS_SRGB ? _srgb_to_lin(sss_color) : sss_color;

	vec3 n_out = vec3(0.5, 0.5, 1.0);
	if (use_tex_normal) {
		vec3 tn = texture(tex_normal, UV).rgb;
		if (ue_normal_flip_y) {
			tn.g = 1.0 - tn.g;
		}
		vec2 xy = (tn.xy * 2.0 - 1.0) * normal_strength;
		float xy_len = length(xy);
		if (xy_len > 0.94) {
			xy *= 0.94 / xy_len;
		}
		float nz = max(0.34, tn.z * 2.0 - 1.0);
		vec3 bn = vec3(xy, nz);
		n_out = (dot(bn, bn) > 1e-6 ? normalize(bn) : vec3(0.0, 0.0, 1.0)) * 0.5 + 0.5;
	}
	if (use_tex_pore_normal && pore_strength > 0.001) {
		vec3 pn_raw = texture(tex_pore_normal, UV * pore_tile).rgb;
		if (ue_normal_flip_y) {
			pn_raw.g = 1.0 - pn_raw.g;
		}
		vec2 pxy = (pn_raw.xy * 2.0 - 1.0) * (pore_strength * pore_mask * (1.0 - lip_w * 0.65));
		float pnz = max(0.10, pn_raw.z * 2.0 - 1.0);
		vec3 pn = vec3(pxy, pnz);
		vec3 pore_n = (dot(pn, pn) > 1e-6 ? normalize(pn) : vec3(0.0, 0.0, 1.0)) * 0.5 + 0.5;
		n_out = blend_angle_corrected_normals(n_out, pore_n);
	}

	vec3 n_view = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
	vec3 v_view = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
	float ndv = clamp(dot(n_view, v_view), 0.0, 1.0);
	float up_mask = smoothstep(-0.1, 0.55, n_view.y);
	float rim = pow(max(1.0 - ndv, 0.0), 3.8) * rim_strength * ao * up_mask;

	float valid_tb = step(1e-4, dot(TANGENT, TANGENT)) * step(1e-4, dot(BINORMAL, BINORMAL));
	vec3 final_alb = clamp(alb, vec3(0.0), vec3(1.0));
	float out_metal = 0.0;
	float out_rough = rough;
	float out_ue_spec = clamp(spec_m * spec_intensity * mix(0.55, 1.0, ao), 0.10, 0.85) * 0.5;
	float out_ao = ao;
	if (use_tex_pbr_mrsa) {
		vec4 mrsa = texture(tex_pbr_mrsa, UV);
		out_metal = clamp(mrsa.r, 0.0, 1.0);
		out_rough = clamp(mrsa.g, 0.04, 1.0);
		out_ue_spec = clamp(mrsa.b, 0.0, 1.0);
		out_ao = clamp(mrsa.a, 0.0, 1.0);
	}
	v_base_lin = OUTPUT_IS_SRGB ? _srgb_to_lin(final_alb) : final_alb;
	v_pbr_mrsa = vec4(out_metal, out_rough, out_ue_spec, out_ao);

	ALBEDO = final_alb;
	NORMAL_MAP = n_out;
	NORMAL_MAP_DEPTH = valid_tb;
	ROUGHNESS = out_rough;
	METALLIC = out_metal;
	SPECULAR = use_tex_pbr_mrsa ? sqrt(clamp(out_ue_spec * 0.5, 0.0, 1.0)) : clamp(spec_m * spec_intensity * mix(0.55, 1.0, ao), 0.10, 0.85);
	AO = out_ao;
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = rim_color * rim;

	if (debug_view_mode == 1) {
		EMISSION = clamp(ALBEDO, vec3(0.0), vec3(1.0));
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
	float ndl = dot(n, l);
	float ndv = max(dot(n, v), 0.001);

	if (debug_view_mode != 1) {
		vec3 light_e = LIGHT_COLOR * ATTENUATION / PI;
		float lambert = max(ndl, 0.0);
		if (debug_view_mode == 2) {
			DIFFUSE_LIGHT += vec3(lambert) * light_e;
		} else if (debug_view_mode == 0 && use_tex_pbr_mrsa) {
			// Verbatim UE 5.6.1 SubsurfaceProfileBxDF (ShadingModels.ush:671-686)
			if (lambert > 0.0) {
				float nov = clamp(abs(dot(n, v)) + 1e-5, 1e-5, 1.0);
				vec3 h_raw = l + v;
				vec3 h = dot(h_raw, h_raw) > 1e-6 ? normalize(h_raw) : n;
				float noh = clamp(dot(n, h), 0.0, 1.0);
				float voh = clamp(dot(v, h), 0.0, 1.0);
				float metal = v_pbr_mrsa.x;
				float r = clamp(v_pbr_mrsa.y, 0.04, 1.0);
				float ue_spec = v_pbr_mrsa.z;
				float a2 = r * r * r * r;
				vec3 diff_col = v_base_lin * (1.0 - metal);
				vec3 spec_col = mix(vec3(0.08 * ue_spec), v_base_lin, metal);
				vec3 diff = ue5_diffuse_burley(diff_col, r, nov, lambert, voh);
				vec3 spec = ue5_d_ggx(a2, noh) * ue5_vis_smith_joint_approx(a2, nov, lambert) * ue5_f_schlick(spec_col, voh);
				SPECULAR_LIGHT += LIGHT_COLOR * (ATTENUATION * lambert) * (diff + spec);
			}
		} else {
			// Energy-conserving wrapped diffuse (Godot multiplies DIFFUSE_LIGHT by ALBEDO)
			if (debug_view_mode == 3) {
				DIFFUSE_LIGHT += vec3(lambert) * light_e;
			} else {
				float wrap_ndl = clamp((ndl + wrap_amount) / (1.0 + wrap_amount), 0.0, 1.0);
				float diff_val = mix(lambert, wrap_ndl, 0.70) * (1.0 - wrap_amount * 0.24) * diffuse_exposure;

				// Pre-integrated-style subdermal SSS band strictly along shadow terminator
				float terminator = exp(-pow((ndl + 0.05) * 3.8, 2.0)) * sss_strength * v_sss_mask;
				float back = pow(max(dot(v, -l), 0.0), 3.4) * (1.0 - lambert) * sss_strength * 0.28 * v_sss_mask;

				DIFFUSE_LIGHT += (vec3(diff_val) + v_sss_col * (terminator * 0.62 + back)) * light_e;
			}

			// UE4 Dual-Lobe Skin GGX Specular (sharp oil lobe + broad soft satin skin lobe)
			vec3 h = l + v;
			h = dot(h, h) > 1e-6 ? normalize(h) : n;
			float ndh = max(dot(n, h), 0.0);
			float vdh = max(dot(v, h), 0.0);
			float r_base = max(ROUGHNESS, 0.18);
			float r1 = clamp(r_base * 0.52, 0.14, 0.42);
			float r2 = clamp(r_base * 1.12, 0.36, 0.88);
			float D = ggx_d(ndh, r1) * 0.32 + ggx_d(ndh, r2) * 0.68;
			float f0 = mix(0.028, 0.048, v_lip_mask);
			float fres = f0 + (1.0 - f0) * pow(max(1.0 - vdh, 0.0), 5.0);
			float spec = clamp(D * fres * lambert * (0.30 + 0.55 * SPECULAR_AMOUNT) / max(ndv * 1.5 + 0.35, 0.35), 0.0, 2.2);
			SPECULAR_LIGHT += light_e * spec;
		}
	}
}
