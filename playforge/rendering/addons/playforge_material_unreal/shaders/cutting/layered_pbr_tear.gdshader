shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_schlick_ggx;

// Paragon 8레이어 PBR 셰이더에 Cutting Lab 인터랙션(찢김/원형 구멍/당김/눌림/물 분사)을 통합한 셰이더.
// WebGL2 16-샘플러 한계 여유 확보를 위해 쇼군에서 미사용인 tex_roughness/tex_pbr_mrsa/tex_pbr_custom을 제거하고
// 피부 노출용 skin_diffuse/skin_normal 2종을 추가해 총 10개 샘플러로 유지한다.

uniform sampler2D tex_rgb : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_mask1 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_mask2 : filter_linear_mipmap, repeat_enable;

uniform sampler2D tex_detail_wool_n : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_detail_fabric_n : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_detail_leather_n : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_detail_metal_n : hint_normal, filter_linear_mipmap, repeat_enable;

// 찢김 내부 피부 노출용 텍스처(옵션)
uniform sampler2D skin_diffuse : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D skin_normal : hint_normal, filter_linear_mipmap, repeat_disable;
uniform vec4 skin_patch = vec4(0.5, 0.5, 0.18, 0.18);
uniform bool has_skin = false;
uniform mat3 torso_frame = mat3(1.0);

uniform bool use_tex_rgb = false;
uniform bool use_tex_normal = false;
uniform bool use_tex_mask1 = false;
uniform bool use_tex_mask2 = false;
uniform bool use_tex_detail_wool_n = false;
uniform bool use_tex_detail_fabric_n = false;
uniform bool use_tex_detail_leather_n = false;
uniform bool use_tex_detail_metal_n = false;
uniform int ue5_shading_model = 0;

uniform bool ue_normal_flip_y = true;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float mask1_tile : hint_range(0.5, 32.0) = 1.0;
uniform float mask_harden : hint_range(1.0, 4.0) = 1.0;
uniform float detail_tile : hint_range(2.0, 96.0) = 26.0;
uniform float detail_strength : hint_range(0.0, 1.5) = 0.65;
uniform int debug_view_mode = 0;

uniform int rgb_mode = 0;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.72;
uniform float wear_strength : hint_range(0.0, 1.0) = 0.36;
uniform float grime_strength : hint_range(0.0, 1.0) = 0.25;
uniform float scratch_strength : hint_range(0.0, 1.0) = 0.22;
uniform vec3 grime_color : source_color = vec3(0.06, 0.05, 0.045);
uniform vec3 wear_tint : source_color = vec3(0.88, 0.84, 0.78);
uniform float albedo_gain : hint_range(0.2, 3.0) = 1.0;

// 레이어 0(배경) + 레이어 1..8(MatLayerBlend_TenLayerBlend 슬롯)
uniform vec3 l0_bg_color : source_color = vec3(0.32, 0.36, 0.42);
uniform vec4 l0_bg_pbr = vec4(0.0, 0.82, 0.35, 1.0);
uniform float l0_sheen : hint_range(0.0, 1.5) = 0.20;

uniform vec3 l1_m1r_color : source_color = vec3(0.25, 0.14, 0.07);
uniform vec4 l1_m1r_pbr = vec4(0.0, 0.62, 0.45, 0.0);
uniform bool l1_enabled = false;
uniform int l1_src = 0;

uniform vec3 l2_m1g_color : source_color = vec3(0.55, 0.44, 0.36);
uniform vec4 l2_m1g_pbr = vec4(0.0, 0.58, 0.50, 3.0);
uniform bool l2_enabled = false;
uniform int l2_src = 1;

uniform vec3 l3_m1b_color : source_color = vec3(0.68, 0.56, 0.34);
uniform vec4 l3_m1b_pbr = vec4(0.85, 0.32, 0.70, 4.0);
uniform bool l3_enabled = false;
uniform int l3_src = 2;

uniform vec3 l4_m1a_color : source_color = vec3(0.18, 0.18, 0.20);
uniform vec4 l4_m1a_pbr = vec4(0.0, 0.78, 0.35, 2.0);
uniform bool l4_enabled = false;
uniform int l4_src = 3;

uniform vec3 l5_m2r_color : source_color = vec3(0.15, 0.14, 0.14);
uniform vec4 l5_m2r_pbr = vec4(0.0, 0.68, 0.42, 0.0);
uniform bool l5_enabled = false;
uniform int l5_src = 4;

uniform vec3 l6_m2g_color : source_color = vec3(0.45, 0.36, 0.26);
uniform vec4 l6_m2g_pbr = vec4(0.65, 0.38, 0.62, 4.0);
uniform bool l6_enabled = false;
uniform int l6_src = 5;

uniform vec3 l7_extra_color : source_color = vec3(0.05, 0.05, 0.06);
uniform vec4 l7_extra_pbr = vec4(0.05, 0.16, 0.72, 5.0);
uniform bool l7_enabled = false;
uniform int l7_src = 7;

uniform vec3 l8_extra_color : source_color = vec3(0.50, 0.04, 0.06);
uniform vec4 l8_extra_pbr = vec4(0.05, 0.08, 0.90, 6.0);
uniform bool l8_enabled = false;
uniform int l8_src = 6;

uniform vec3 silk_sheen_color : source_color = vec3(0.72, 0.56, 0.46);
uniform float silk_sheen_strength : hint_range(0.0, 1.5) = 0.28;
uniform float fuzz_core_darkness : hint_range(0.0, 0.6) = 0.08;
uniform float fuzz_power : hint_range(1.0, 6.0) = 2.2;
uniform float weave_scale : hint_range(8.0, 256.0) = 96.0;
uniform float weave_bump_strength : hint_range(0.0, 0.5) = 0.14;

uniform float clearcoat_strength : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_roughness : hint_range(0.02, 1.0) = 0.12;
uniform float cloth_fuzz_strength : hint_range(0.0, 2.0) = 0.55;
uniform float metal_iridescence : hint_range(0.0, 0.25) = 0.0;
uniform float cavity_ao_direct : hint_range(0.0, 0.6) = 0.0;

uniform vec3 gem_emissive_color : source_color = vec3(0.55, 0.02, 0.03);
uniform float gem_emissive_strength : hint_range(0.0, 4.0) = 0.0;
uniform vec3 accent_emissive : source_color = vec3(0.0, 0.0, 0.0);
uniform float accent_emissive_strength : hint_range(0.0, 4.0) = 0.0;

uniform vec3 rim_color : source_color = vec3(0.62, 0.78, 0.96);
uniform float rim_strength : hint_range(0.0, 1.5) = 0.0;
uniform float rim_power : hint_range(1.0, 8.0) = 3.6;

#include "res://addons/playforge_material_deform/shaders/interaction.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/damage.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/wetness.gdshaderinc"

varying vec3 rest;
varying float strain;
varying vec3 v_base_lin;
varying vec4 v_pbr_mrsa;
varying vec4 v_pbr_custom;
varying float v_cc_w;
varying float v_cloth_w;

vec3 _srgb_to_lin(vec3 c) {
	return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
}

// 정점 단계: 바인드 좌표(CUSTOM0)를 보존하고 눌림/당김 변형을 월드→모델 공간으로 투영한다.
void vertex() {
	rest = CUSTOM0.xyz;
	strain = 0.0;
	if (deform_interaction_enabled) {
		msd_contact_vertex(rest, rest - press_center, 0.0,
			transpose(mat3(MODEL_MATRIX)), VERTEX, strain);
	}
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

float ue5_d_inv_ggx(float a2, float noh) {
	float d = (noh - a2 * noh) * noh + a2;
	return (1.0 / (PI * (1.0 + 4.0 * a2))) * (1.0 + 4.0 * a2 * a2 / max(d * d, 1e-6));
}

float ue5_vis_cloth(float nov, float nol) {
	return 1.0 / max(4.0 * (nol + nov - nol * nov), 1e-4);
}

vec3 ue5_clearcoat_transmittance(float nol, float nov, float metallic, vec3 base_lin) {
	vec3 trans = vec3(1.0);
	if (metallic > 0.0) {
		float thin_dist = (1.0 / max(nov, 1e-3)) + (1.0 / max(nol, 1e-3));
		vec3 trans_col = base_lin * (1.0 / PI);
		vec3 ext = -log(max(trans_col, vec3(0.0001))) * 0.5;
		vec3 opt_depth = ext * max(thin_dist - 2.0, 0.0);
		trans = mix(vec3(1.0), exp(-opt_depth), metallic);
	}
	return trans;
}

float select_channel(vec4 m1, vec4 m2, vec4 rgb_tex, int src) {
	if (src == 0) return m1.r;
	if (src == 1) return m1.g;
	if (src == 2) return m1.b;
	if (src == 3) return m1.a;
	if (src == 4) return m2.r;
	if (src == 5) return m2.g;
	if (src == 6) return m2.b;
	if (src == 7) return m2.a;
	if (src == 8) return rgb_tex.r;
	if (src == 9) return rgb_tex.g;
	return rgb_tex.b;
}

float harden_mask(float w) {
	return mask_harden > 1.001 ? clamp((w - 0.5) * mask_harden + 0.5, 0.0, 1.0) : clamp(w, 0.0, 1.0);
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

vec3 decode_detail_n(vec3 raw_n, float strength) {
	if (ue_normal_flip_y) {
		raw_n.g = 1.0 - raw_n.g;
	}
	vec2 xy = (raw_n.xy * 2.0 - 1.0) * strength;
	float nz = max(0.10, raw_n.z * 2.0 - 1.0);
	vec3 n = vec3(xy, nz);
	float lsq = dot(n, n);
	return (lsq > 1e-6 ? normalize(n) : vec3(0.0, 0.0, 1.0)) * 0.5 + 0.5;
}

vec3 fabric_micro_normal(vec2 uv, float mode, float scale, float strength) {
	if (mode < 0.5 || mode > 3.5 || strength <= 0.001) {
		return vec3(0.5, 0.5, 1.0);
	}
	vec2 p = uv * scale * 6.2831853;
	float dx = 0.0;
	float dy = 0.0;
	if (mode < 1.5) {
		float wx = cos(p.x) * sin(p.y * 0.5);
		float wy = sin(p.x * 0.5) * cos(p.y);
		dx = wx * 0.65 + sin(p.x * 2.0 + p.y) * 0.2;
		dy = wy * 0.65 + cos(p.y * 2.0 - p.x) * 0.2;
	} else if (mode < 2.5) {
		dx = cos(p.x + p.y) * 0.7;
		dy = cos(p.x - p.y * 0.5) * 0.5;
	} else {
		dx = cos(p.x * 1.4) * 0.35;
		dy = cos(p.y * 2.2) * 0.25;
	}
	vec3 n = vec3(dx * strength, dy * strength, 1.0);
	float lsq = dot(n, n);
	return (lsq > 1e-6 ? normalize(n) : vec3(0.0, 0.0, 1.0)) * 0.5 + 0.5;
}

void fragment() {
	vec2 uv = UV;
	vec4 m1 = use_tex_mask1 ? texture(tex_mask1, uv * mask1_tile) : vec4(0.0);
	vec4 m2 = use_tex_mask2 ? texture(tex_mask2, uv) : vec4(0.0);
	vec4 rgba = use_tex_rgb ? texture(tex_rgb, uv) : vec4(0.0, 0.0, 0.0, 1.0);

	vec3 col = l0_bg_color;
	vec4 pbr = l0_bg_pbr;

	if (l1_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l1_src));
		col = mix(col, l1_m1r_color, w);
		pbr = mix(pbr, l1_m1r_pbr, w);
	}
	if (l2_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l2_src));
		col = mix(col, l2_m1g_color, w);
		pbr = mix(pbr, l2_m1g_pbr, w);
	}
	if (l3_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l3_src));
		col = mix(col, l3_m1b_color, w);
		pbr = mix(pbr, l3_m1b_pbr, w);
	}
	if (l4_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l4_src));
		col = mix(col, l4_m1a_color, w);
		pbr = mix(pbr, l4_m1a_pbr, w);
	}
	if (l5_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l5_src));
		col = mix(col, l5_m2r_color, w);
		pbr = mix(pbr, l5_m2r_pbr, w);
	}
	if (l6_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l6_src));
		col = mix(col, l6_m2g_color, w);
		pbr = mix(pbr, l6_m2g_pbr, w);
	}
	if (l7_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l7_src));
		col = mix(col, l7_extra_color, w);
		pbr = mix(pbr, l7_extra_pbr, w);
	}
	if (l8_enabled) {
		float w = harden_mask(select_channel(m1, m2, rgba, l8_src));
		col = mix(col, l8_extra_color, w);
		pbr = mix(pbr, l8_extra_pbr, w);
	}

	float cls = pbr.w;
	float leather_w = 1.0 - smoothstep(0.35, 0.85, cls);
	float wool_w = smoothstep(0.55, 1.0, cls) * (1.0 - smoothstep(1.3, 1.85, cls));
	float fabric_w = smoothstep(1.45, 1.95, cls) * (1.0 - smoothstep(2.3, 2.85, cls));
	float silk_w = smoothstep(2.45, 2.95, cls) * (1.0 - smoothstep(3.3, 3.85, cls));
	float metal_w = smoothstep(3.45, 3.95, cls) * (1.0 - smoothstep(4.3, 4.85, cls));
	float cc_w = smoothstep(4.45, 4.95, cls) * (1.0 - smoothstep(5.3, 5.85, cls));
	float gem_w = smoothstep(5.45, 5.95, cls);
	float cloth_w = clamp(wool_w + fabric_w + silk_w, 0.0, 1.0);

	float ao = 1.0;
	float wear = 0.0;
	float grime = 0.0;
	float scratch = 0.0;
	if (use_tex_rgb) {
		if (rgb_mode == 1) {
			col = rgba.rgb;
			ao = mix(1.0, clamp(rgba.a, 0.14, 1.0), ao_strength);
		} else {
			ao = mix(1.0, clamp(rgba.a, 0.14, 1.0), ao_strength);
			grime = clamp(rgba.r, 0.0, 1.0) * grime_strength;
			wear = smoothstep(0.08, 0.95, clamp(rgba.g, 0.0, 1.0)) * wear_strength;
			scratch = clamp(rgba.b, 0.0, 1.0) * scratch_strength;
			float wear_tint_gate = clamp(max(metal_w, leather_w * 0.35), 0.0, 1.0);
			vec3 sc_col = mix(col * 1.10, mix(col * 1.25 + vec3(0.02), wear_tint, 0.30), wear_tint_gate);
			vec3 wr_col = mix(col * 1.12, mix(col * 1.28, wear_tint, 0.38), wear_tint_gate);
			col = mix(col, sc_col, scratch * (0.28 + 0.45 * metal_w));
			col = mix(col, wr_col, wear * (0.30 + 0.45 * metal_w));
			col = mix(col, grime_color, grime * 0.68);
		}
	}

	vec3 base_n = vec3(0.5, 0.5, 1.0);
	if (use_tex_normal) {
		vec3 tn = texture(tex_normal, uv).rgb;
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
		base_n = (dot(bn, bn) > 1e-6 ? normalize(bn) : vec3(0.0, 0.0, 1.0)) * 0.5 + 0.5;
	}

	bool has_any_detail = use_tex_detail_wool_n || use_tex_detail_fabric_n || use_tex_detail_leather_n || use_tex_detail_metal_n;
	vec3 detail_n = vec3(0.5, 0.5, 1.0);
	if (has_any_detail && detail_strength > 0.001) {
		vec3 n_accum = vec3(0.5, 0.5, 1.0);
		float w_sum = 0.0;
		if (leather_w > 0.01 && use_tex_detail_leather_n) {
			vec3 dn = decode_detail_n(texture(tex_detail_leather_n, uv * detail_tile).rgb, detail_strength * 0.55);
			n_accum = mix(n_accum, dn, leather_w);
			w_sum += leather_w;
		}
		if (wool_w > 0.01 && use_tex_detail_wool_n) {
			vec3 dn = decode_detail_n(texture(tex_detail_wool_n, uv * (detail_tile * 1.15)).rgb, detail_strength * 0.75);
			n_accum = w_sum > 0.001 ? mix(n_accum, dn, wool_w / (w_sum + wool_w)) : dn;
			w_sum += wool_w;
		}
		if ((fabric_w + silk_w) > 0.01 && use_tex_detail_fabric_n) {
			float fs_w = fabric_w + silk_w;
			float fs_tile = mix(detail_tile * 1.35, detail_tile * 1.60, silk_w / max(fs_w, 0.001));
			float fs_str = detail_strength * mix(0.65, 0.45, silk_w / max(fs_w, 0.001));
			vec3 dn = decode_detail_n(texture(tex_detail_fabric_n, uv * fs_tile).rgb, fs_str);
			n_accum = w_sum > 0.001 ? mix(n_accum, dn, fs_w / (w_sum + fs_w)) : dn;
			w_sum += fs_w;
		}
		if (metal_w > 0.01 && use_tex_detail_metal_n) {
			vec3 dn = decode_detail_n(texture(tex_detail_metal_n, uv * (detail_tile * 0.85)).rgb, detail_strength * 0.40);
			n_accum = w_sum > 0.001 ? mix(n_accum, dn, metal_w / (w_sum + metal_w)) : dn;
			w_sum += metal_w;
		}
		if (cc_w > 0.01 && use_tex_detail_leather_n) {
			vec3 dn = decode_detail_n(texture(tex_detail_leather_n, uv * (detail_tile * 1.20)).rgb, detail_strength * 0.22);
			n_accum = w_sum > 0.001 ? mix(n_accum, dn, cc_w / (w_sum + cc_w)) : dn;
		}
		detail_n = n_accum;
	} else {
		detail_n = fabric_micro_normal(uv, cls, weave_scale, weave_bump_strength);
	}
	float valid_tb = step(1e-4, dot(TANGENT, TANGENT)) * step(1e-4, dot(BINORMAL, BINORMAL));
	NORMAL_MAP = blend_angle_corrected_normals(base_n, detail_n);
	NORMAL_MAP_DEPTH = valid_tb;

	vec3 raw_col = clamp(col * albedo_gain, vec3(0.0), vec3(1.2));
	vec3 n_view = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
	vec3 v_view = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
	float ndv = clamp(dot(n_view, v_view), 0.0, 1.0);
	float core_dark = rgb_mode == 1 ? 0.0 : fuzz_core_darkness;
	vec3 pcol = raw_col * mix(1.0, 1.0 - core_dark * ndv, cloth_w);
	float fuzz_fres = pow(max(1.0 - ndv, 0.0), fuzz_power);
	float fuzz = fuzz_fres * (silk_w * silk_sheen_strength + (wool_w + fabric_w * 0.7) * l0_sheen);
	vec3 sheen_tint = mix(pcol * 1.32 + vec3(0.015), silk_sheen_color, clamp(silk_w + fabric_w * 0.45, 0.0, 1.0));
	pcol = mix(pcol, sheen_tint, clamp(fuzz, 0.0, 0.72));
	if (metal_iridescence > 0.001 && metal_w > 0.01) {
		float iri = pow(max(1.0 - ndv, 0.0), 2.4) * metal_iridescence * metal_w;
		pcol += mix(vec3(0.32, 0.42, 0.78), vec3(0.62, 0.48, 0.86), 0.5 + 0.5 * sin(ndv * 8.0)) * iri;
	}

	vec3 base = clamp(pcol, vec3(0.0), vec3(1.2));
	float rough = clamp(pbr.y + grime * 0.20 - wear * 0.14 - scratch * 0.08, 0.04, 0.98);
	float metal = clamp(pbr.x * (1.0 - grime * 0.65) + wear * metal_w * 0.12, 0.0, 1.0);
	float ue_spec = clamp(pbr.z * mix(1.0, 0.52, clamp(wool_w + fabric_w * 0.85, 0.0, 1.0)), 0.0, 1.0);
	float out_cc_w = clamp(cc_w * clearcoat_strength, 0.0, 1.0);
	float out_cc_rough = clamp(clearcoat_roughness + grime * 0.28, 0.02, 1.0);
	float out_cloth_w = clamp(cloth_w * cloth_fuzz_strength, 0.0, 1.0);
	float up_mask = smoothstep(-0.1, 0.55, n_view.y);
	vec3 em = accent_emissive * accent_emissive_strength;
	em += rim_color * (pow(max(1.0 - ndv, 0.0), rim_power) * rim_strength * ao * up_mask);
	em += gem_emissive_color * (gem_emissive_strength * gem_w);

	// --- Cutting Lab 인터랙션 합성(눌림 -> 당김 -> 찢김/복구 -> 물기) ---
	vec3 dx = dFdx(rest);
	vec3 dy = dFdy(rest);
	vec3 face = normalize(cross(dx, dy) + vec3(0.0, 0.0, 1e-8));
	float pixel = max(0.00015, min(length(dx), length(dy)));

	// 1) 누르기 기울기 및 음영 보강
	if (deform_interaction_enabled) {
		msd_contact_fragment(rest, rest - press_center, dx, dy, VERTEX,
			mat3(VIEW_MATRIX), strain, 1e-8, NORMAL, NORMAL_MAP, base);
	}

	// 3) 찢김 및 원형 구멍(pull 파단 포함) + 올 풀림 + 안감/피부 노출
	float edge = 1.0;
	float along = 0.0;
	float offset = 0.0;
	float half_width = 0.0;
	float overlap = 0.0;
	if (deform_damage_enabled && cut_count > 0) {
		for (int cut = 0; cut < cut_count; cut++) {
			if (bounds[cut].w <= 0.0) { continue; }
			float repair = closure[cut];
			vec3 delta = rest - bounds[cut].xyz;
			if (dot(delta, delta) > bounds[cut].w * bounds[cut].w) {
				continue;
			}
			int first = cut * MSD_PATH_SAMPLES;
			if (paths[first].w < 0.0) {
				vec3 rel = rest - bounds[cut].xyz;
				msd_round_cut(rel, cut, repair, overlap, edge, along, offset, half_width);
				continue;
			}
			float total = paths[first + MSD_PATH_SAMPLES - 1].w;
			float nearest = 0.0049;
			float arc = 0.0;
			float side = 0.0;
			for (int i = 0; i < MSD_PATH_SAMPLES - 1; i++) {
				vec4 a = paths[first + i];
				vec4 b = paths[first + i + 1];
				msd_nearest_segment(rest, face, a, b, nearest, arc, side);
			}
			if (nearest >= 0.0049) {
				continue;
			}
			msd_stroke_cut(nearest, arc, side, max(total, 1e-4), cut, repair, overlap, edge, along, offset, half_width);
		}

		float merged = smoothstep(1.0, 1.8, overlap);
		edge -= 0.006 * merged;
		if (edge < 0.018) {
			float roll = 1.0 - smoothstep(0.0, 0.007, abs(edge - 0.003));
			float h_lip = 0.0019 * roll - 0.0022 * (1.0 - smoothstep(-0.004, 0.001, edge));
			NORMAL = msd_relief_normal(VERTEX, NORMAL, h_lip);

			float aa = min(0.0035, pixel * 0.75);
			float inside = 1.0 - smoothstep(-aa, aa, edge);
			float shade = smoothstep(0.0, 0.017, -edge);
			vec2 weave = vec2(rest.x + rest.z * 0.43, rest.y - rest.z * 0.17);
			float twill = sin(dot(weave, vec2(1260.0, -1740.0))) * cos(dot(weave, vec2(1770.0, 1280.0)));
			float folds = msd_fiber_noise(along * 47.0 + offset * 16.0);
			vec3 lining = mix(vec3(0.008, 0.005, 0.006), vec3(0.06, 0.032, 0.035), shade);
			lining *= 0.91 + 0.38 * folds + 0.10 * cos(offset * 274.0 + folds * 3.2);
			lining *= 1.0 + 0.41 * twill * (1.0 - smoothstep(0.0006, 0.002, pixel));

			// 쇼군 상체(가슴/허리/어깨/팔)와 다리 높이 기준 피부 노출 영역
			float torso_y = smoothstep(1.02, 1.04, rest.y) * (1.0 - smoothstep(1.56, 1.60, rest.y));
			float leg_y = smoothstep(0.18, 0.22, rest.y) * (1.0 - smoothstep(0.95, 0.98, rest.y));
			float exposed = has_skin ? max(torso_y * 0.92, leg_y * 0.55) : 0.0;
			vec2 st = vec2(rest.x + 0.57 * rest.z, rest.y + 0.29 * rest.z);
			vec2 uv_skin = skin_patch.xy + skin_patch.zw * (abs(fract(st * vec2(8.7, 6.9) + 0.13) * 2.0 - 1.0) * 2.0 - 1.0);
			vec3 dermis = texture(skin_diffuse, uv_skin).rgb;
			vec3 detail = texture(skin_normal, uv_skin).rgb;
			float pore = (msd_hash(dot(floor(st * 1150.0), vec2(1.0, 327.0))) - 0.5) * (1.0 - smoothstep(0.0004, 0.0014, pixel));
			float occlusion = smoothstep(0.0, 0.005, -edge);
			dermis *= mix(vec3(0.29, 0.19, 0.16), vec3(0.96, 0.91, 0.88), occlusion) * (1.0 + 0.062 * pore);
			lining = mix(lining, dermis, exposed);

			float rolled = 1.0 - smoothstep(0.0, 0.009, abs(edge - 0.003));
			float ridge = 1.0 - smoothstep(0.0005, 0.002 + aa, abs(edge - 0.0018));
			float grain = msd_hash(floor(along * 607.0) + sign(offset) * 12.0);
			float lip_light = offset > 0.0 ? 0.53 : 0.29;
			vec3 yarn = mix(vec3(0.36, 0.30, 0.24), vec3(0.86, 0.79, 0.69), grain);
			base *= 1.0 - 0.50 * rolled;
			base = mix(base, yarn, ridge * lip_light * (0.53 + 0.47 * grain));
			base = mix(base, lining, inside);

			float r, fiber, fuzz;
			msd_cut_threads(along, offset, half_width, aa, edge, inside, merged, r, fiber, fuzz);
			base = mix(base, yarn * (0.37 + 0.63 * r), max(fiber, 0.63 * fuzz));

			rough = mix(rough, mix(0.79, 0.57 + pore * 0.045, exposed * inside), max(inside, ridge));
			ue_spec = mix(ue_spec, 0.32, inside * exposed);
			metal *= 1.0 - max(inside, ridge);
			out_cc_w *= 1.0 - max(inside, ridge);
			out_cloth_w *= 1.0 - max(inside, ridge);
			NORMAL_MAP = mix(NORMAL_MAP, detail, inside * exposed);
			NORMAL_MAP_DEPTH = mix(NORMAL_MAP_DEPTH, 0.31 * exposed, inside);
			em *= 1.0 - inside;
		}
	}

	// 4) 물 분사 젖음 및 흘러내리는 물방울 반짝임
	if (deform_wetness_enabled && wet_count > 0) {
		vec2 sheet = rest.xy + rest.z * vec2(0.67, -0.23);
		float wet = msd_wet_mask(rest, sheet);
		vec4 droplets = msd_droplets(sheet, wet, pixel);
		float drop = droplets.z;
		float glint = droplets.w;
		base *= mix(vec3(1.0), vec3(0.29, 0.38, 0.46), wet);
		base += wet * vec3(0.006, 0.014, 0.022) + drop * (0.06 + glint * 1.6) * vec3(0.65, 0.89, 1.0);
		rough = mix(rough, 0.18 - 0.11 * drop, wet);
		ue_spec = mix(ue_spec, 0.92, wet);
		metal *= 1.0 - 0.61 * wet;
		out_cc_w = max(out_cc_w, wet * 0.85);
		out_cc_rough = mix(out_cc_rough, 0.06, wet);
		NORMAL_MAP.xy += droplets.xy;
	}

	vec3 base_lin = OUTPUT_IS_SRGB ? _srgb_to_lin(base) : base;
	vec3 fuzz_lin = OUTPUT_IS_SRGB ? _srgb_to_lin(silk_sheen_color) : silk_sheen_color;
	v_base_lin = base_lin;
	v_pbr_mrsa = vec4(metal, rough, ue_spec, ao);
	v_pbr_custom = out_cc_w > 0.001 ? vec4(out_cc_w, out_cc_rough, 0.0, 0.0) : vec4(fuzz_lin, out_cloth_w);
	v_cc_w = out_cc_w;
	v_cloth_w = out_cloth_w;

	ALBEDO = base;
	METALLIC = metal;
	ROUGHNESS = rough;
	SPECULAR = sqrt(clamp(ue_spec * 0.5, 0.0, 1.0));
	CLEARCOAT = out_cc_w;
	CLEARCOAT_ROUGHNESS = out_cc_rough;
	AO = ao;
	AO_LIGHT_AFFECT = cavity_ao_direct;
	EMISSION = em;

	if (debug_view_mode == 1) {
		EMISSION = clamp(raw_col, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		CLEARCOAT = 0.0;
		AO = 0.0;
		AO_LIGHT_AFFECT = 0.0;
	}
}

void light() {
	if (debug_view_mode == 1) {
		DIFFUSE_LIGHT += vec3(0.0);
	} else {
		vec3 n = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
		vec3 l = dot(LIGHT, LIGHT) > 1e-6 ? normalize(LIGHT) : vec3(0.0, 0.0, 1.0);
		vec3 v = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
		float nol = max(dot(n, l), 0.0);
		if (nol > 0.0) {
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
			float direct_ao = cavity_ao_direct > 0.001 ? mix(1.0, v_pbr_mrsa.a, cavity_ao_direct) : 1.0;

			if (v_cc_w > 0.001) {
				float cc = clamp(v_cc_w, 0.0, 1.0);
				float cc_r = max(v_pbr_custom.y, 0.02);
				float cc_a2 = cc_r * cc_r * cc_r * cc_r;
				float f_coat = 0.04 + 0.96 * ue5_pow5(1.0 - voh);
				vec3 spec_top = vec3(cc * ue5_d_ggx(cc_a2, noh) * ue5_vis_smith_joint_approx(cc_a2, nov, nol) * f_coat);
				float fres_coeff = (1.0 - f_coat) * (1.0 - f_coat);
				float eta = 1.0 / 1.5;
				float ref_blend = (0.63 - 0.22 * voh) * voh - 0.745;
				float ref_proj = ref_blend * noh;
				float b_nov = clamp(eta * nov - ref_proj, 0.001, 1.0);
				float b_nol = clamp(eta * nol - ref_proj, 0.001, 1.0);
				float b_voh = clamp(eta * voh - ref_blend, 0.0, 1.0);
				vec3 trans = ue5_clearcoat_transmittance(b_nol, b_nov, metal, v_base_lin);
				vec3 def_diff = diff_col * (1.0 / PI);
				vec3 diff_bot = mix(def_diff, fres_coeff * trans * def_diff, cc);
				vec3 f_bot = ue5_f_schlick(spec_col, b_voh);
				vec3 f_def = ue5_f_schlick(spec_col, voh);
				vec3 spec_bot = (ue5_d_ggx(a2, noh) * ue5_vis_smith_joint_approx(a2, b_nov, nol)) * mix(f_def, fres_coeff * trans * f_bot, cc);
				SPECULAR_LIGHT += LIGHT_COLOR * (ATTENUATION * nol * direct_ao) * (diff_bot + spec_top + spec_bot);
			} else if (v_cloth_w > 0.001) {
				float cloth = clamp(v_cloth_w, 0.0, 1.0);
				vec3 spec1 = ue5_d_ggx(a2, noh) * ue5_vis_smith_joint_approx(a2, nov, nol) * ue5_f_schlick(spec_col, voh);
				vec3 spec2 = ue5_d_inv_ggx(a2, noh) * ue5_vis_cloth(nov, nol) * ue5_f_schlick(v_pbr_custom.rgb, voh);
				SPECULAR_LIGHT += LIGHT_COLOR * (ATTENUATION * nol * direct_ao) * (diff_col * (1.0 / PI) + mix(spec1, spec2, cloth));
			} else {
				vec3 spec = ue5_d_ggx(a2, noh) * ue5_vis_smith_joint_approx(a2, nov, nol) * ue5_f_schlick(spec_col, voh);
				SPECULAR_LIGHT += LIGHT_COLOR * (ATTENUATION * nol * direct_ao) * (diff_col * (1.0 / PI) + spec);
			}
		}
	}
}
