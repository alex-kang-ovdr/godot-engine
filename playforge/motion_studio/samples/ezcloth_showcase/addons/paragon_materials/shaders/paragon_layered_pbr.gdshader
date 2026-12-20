shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Ports UE4 Paragon MatLayerBlend_TenLayerBlend (8 overlay slots + background)
// + MLC_ScratchAndGrime + MF_ClothShading / MF_Fuzz_Layer + ClearCoat + Gem Emission
// + Real UE4 Global MaterialLayer tiled detail normals (BlendAngleCorrectedNormals)
// for Godot 4 (OpenGL 3.3 Compatibility & Forward+).

// Samplers (9 total, safely within GLES3 16-texture limit)
uniform sampler2D tex_rgb : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_mask1 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_mask2 : filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_roughness : filter_linear_mipmap, repeat_enable;

uniform sampler2D tex_detail_wool_n : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_detail_fabric_n : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_detail_leather_n : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_detail_metal_n : hint_normal, filter_linear_mipmap, repeat_enable;

uniform bool use_tex_rgb = false;
uniform bool use_tex_normal = false;
uniform bool use_tex_mask1 = false;
uniform bool use_tex_mask2 = false;
uniform bool use_tex_roughness = false;
uniform bool use_tex_detail_wool_n = false;
uniform bool use_tex_detail_fabric_n = false;
uniform bool use_tex_detail_leather_n = false;
uniform bool use_tex_detail_metal_n = false;

uniform bool ue_normal_flip_y = true;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float mask1_tile : hint_range(0.5, 32.0) = 1.0;
uniform float detail_tile : hint_range(2.0, 96.0) = 26.0;
uniform float detail_strength : hint_range(0.0, 1.5) = 0.65;
uniform int debug_view_mode = 0;

// Texture RGB role: 0 = Paragon MLC_ScratchAndGrime RGBA mask (R=Grime/Dirt, G=Edge/Wear, B=Scratch, A=AO),
// 1 = direct baked albedo fallback
uniform int rgb_mode = 0;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.72;
uniform float wear_strength : hint_range(0.0, 1.0) = 0.36;
uniform float grime_strength : hint_range(0.0, 1.0) = 0.25;
uniform float scratch_strength : hint_range(0.0, 1.0) = 0.22;
uniform vec3 grime_color : source_color = vec3(0.06, 0.05, 0.045);
uniform vec3 wear_tint : source_color = vec3(0.88, 0.84, 0.78);
uniform float albedo_gain : hint_range(0.2, 3.0) = 1.0;

// Layer 0 (Background) + Layers 1..8 (MatLayerBlend_TenLayerBlend slots)
// *_pbr = vec4(metallic, roughness, specular, material_class)
//   material_class: 0=leather, 1=wool, 2=fabric, 3=silk, 4=metal, 5=clearcoat/latex, 6=gem
uniform vec3 l0_bg_color : source_color = vec3(0.32, 0.36, 0.42);
uniform vec4 l0_bg_pbr = vec4(0.0, 0.82, 0.35, 1.0);
uniform float l0_sheen : hint_range(0.0, 1.5) = 0.20;

uniform vec3 l1_m1r_color : source_color = vec3(0.25, 0.14, 0.07);
uniform vec4 l1_m1r_pbr = vec4(0.0, 0.62, 0.45, 0.0);
uniform bool l1_enabled = false;
uniform int l1_src = 0; // 0..3=M1.RGBA, 4..7=M2.RGBA, 8..10=RGB.RGB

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

// Cloth silk / fuzz grazing scatter (UE4 MF_ClothShading / MF_Fuzz_Layer)
uniform vec3 silk_sheen_color : source_color = vec3(0.72, 0.56, 0.46);
uniform float silk_sheen_strength : hint_range(0.0, 1.5) = 0.28;
uniform float fuzz_core_darkness : hint_range(0.0, 0.6) = 0.08;
uniform float fuzz_power : hint_range(1.0, 6.0) = 2.2;
uniform float weave_scale : hint_range(8.0, 256.0) = 96.0;
uniform float weave_bump_strength : hint_range(0.0, 0.5) = 0.14;

// Gem / optional cosmic emissive accent
uniform vec3 gem_emissive_color : source_color = vec3(0.55, 0.02, 0.03);
uniform float gem_emissive_strength : hint_range(0.0, 4.0) = 0.0;
uniform vec3 accent_emissive : source_color = vec3(0.0, 0.0, 0.0);
uniform float accent_emissive_strength : hint_range(0.0, 4.0) = 0.0;

// Subtle UE4 MF_OrionRimlight (top-weighted grazing Fresnel; HDRI IBL handles main rim)
uniform vec3 rim_color : source_color = vec3(0.62, 0.78, 0.96);
uniform float rim_strength : hint_range(0.0, 1.5) = 0.0;
uniform float rim_power : hint_range(1.0, 8.0) = 3.6;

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

// BlendAngleCorrectedNormals (Reoriented Normal Mapping)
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

// Fallback procedural woven fabric / twill micro-normal when shared detail maps are absent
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
		float w = clamp(select_channel(m1, m2, rgba, l1_src), 0.0, 1.0);
		col = mix(col, l1_m1r_color, w);
		pbr = mix(pbr, l1_m1r_pbr, w);
	}
	if (l2_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l2_src), 0.0, 1.0);
		col = mix(col, l2_m1g_color, w);
		pbr = mix(pbr, l2_m1g_pbr, w);
	}
	if (l3_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l3_src), 0.0, 1.0);
		col = mix(col, l3_m1b_color, w);
		pbr = mix(pbr, l3_m1b_pbr, w);
	}
	if (l4_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l4_src), 0.0, 1.0);
		col = mix(col, l4_m1a_color, w);
		pbr = mix(pbr, l4_m1a_pbr, w);
	}
	if (l5_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l5_src), 0.0, 1.0);
		col = mix(col, l5_m2r_color, w);
		pbr = mix(pbr, l5_m2r_pbr, w);
	}
	if (l6_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l6_src), 0.0, 1.0);
		col = mix(col, l6_m2g_color, w);
		pbr = mix(pbr, l6_m2g_pbr, w);
	}
	if (l7_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l7_src), 0.0, 1.0);
		col = mix(col, l7_extra_color, w);
		pbr = mix(pbr, l7_extra_pbr, w);
	}
	if (l8_enabled) {
		float w = clamp(select_channel(m1, m2, rgba, l8_src), 0.0, 1.0);
		col = mix(col, l8_extra_color, w);
		pbr = mix(pbr, l8_extra_pbr, w);
	}

	// Material class weights (0=leather, 1=wool, 2=fabric, 3=silk, 4=metal, 5=clearcoat/latex, 6=gem)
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
			// Verified UE4 Paragon *_RGB packing (after BGRA->RGBA swap): R=Grime/Dirt, G=EdgeWear, B=Scratch, A=AO
			ao = mix(1.0, clamp(rgba.a, 0.14, 1.0), ao_strength);
			grime = clamp(rgba.r, 0.0, 1.0) * grime_strength;
			wear = smoothstep(0.08, 0.95, clamp(rgba.g, 0.0, 1.0)) * wear_strength;
			scratch = clamp(rgba.b, 0.0, 1.0) * scratch_strength;
			// Suppress bright neutral wear_tint on cloth so olive wool & crimson silk never turn grey/pink
			float wear_tint_gate = clamp(max(metal_w, leather_w * 0.35), 0.0, 1.0);
			vec3 sc_col = mix(col * 1.10, mix(col * 1.25 + vec3(0.02), wear_tint, 0.30), wear_tint_gate);
			vec3 wr_col = mix(col * 1.12, mix(col * 1.28, wear_tint, 0.38), wear_tint_gate);
			col = mix(col, sc_col, scratch * (0.28 + 0.45 * metal_w));
			col = mix(col, wr_col, wear * (0.30 + 0.45 * metal_w));
			col = mix(col, grime_color, grime * 0.68);
		}
	}

	// Normal mapping with UE DirectX Y-flip + real UE4 Global MaterialLayer detail normals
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

	// UE4 FuzzyShading (MF_ClothShading / MF_Fuzz_Layer): core darkening + grazing velvet scatter
	vec3 n_view = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
	vec3 v_view = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
	float ndv = clamp(dot(n_view, v_view), 0.0, 1.0);
	float core_dark = rgb_mode == 1 ? 0.0 : fuzz_core_darkness;
	col *= mix(1.0, 1.0 - core_dark * ndv, cloth_w);
	float fuzz_fres = pow(max(1.0 - ndv, 0.0), fuzz_power);
	float fuzz = fuzz_fres * (silk_w * silk_sheen_strength + (wool_w + fabric_w * 0.7) * l0_sheen);
	vec3 sheen_tint = mix(col * 1.32 + vec3(0.015), silk_sheen_color, clamp(silk_w + fabric_w * 0.45, 0.0, 1.0));
	col = mix(col, sheen_tint, clamp(fuzz, 0.0, 0.72));

	// UE4 MLC_ScratchAndGrime roughness / metallic physics + optional ClothRoughnessRGB modulation
	float rough = pbr.y;
	if (use_tex_roughness) {
		float tr = texture(tex_roughness, uv).r;
		rough *= mix(0.80, 1.20, tr);
	}
	rough = clamp(rough + grime * 0.20 - wear * 0.14 - scratch * 0.08, 0.06, 0.98);
	float metal = clamp(pbr.x * (1.0 - grime * 0.65) + wear * metal_w * 0.12, 0.0, 1.0);

	// ClearCoat for UE4 ML_Shogun_LatexClearCoat, Countess latex bodysuit & ruby gems
	float cc_amt = clamp(cc_w * 1.05 + gem_w, 0.0, 1.0) * mix(0.75, 1.0, ao) * (1.0 - grime * 0.42);
	float cc_rough = mix(0.055, 0.020, gem_w);

	// Subtle top-weighted grazing rim (real HDRI IBL + directional rim carry the main silhouette)
	float up_mask = smoothstep(-0.1, 0.55, n_view.y);
	float rim = pow(max(1.0 - ndv, 0.0), rim_power) * rim_strength * ao * up_mask;
	vec3 em = rim_color * rim;
	em += gem_emissive_color * (gem_emissive_strength * gem_w);
	em += accent_emissive * accent_emissive_strength;

	ALBEDO = clamp(col * albedo_gain, vec3(0.0), vec3(1.2));
	METALLIC = metal;
	ROUGHNESS = mix(rough, min(rough, 0.12), cc_w);
	// Keep wool/fabric low-specular so dielectric IBL never washes dark warm cloth to cool grey
	float spec_base = pbr.z * mix(1.0, 0.52, clamp(wool_w + fabric_w * 0.85, 0.0, 1.0));
	SPECULAR = clamp(spec_base * mix(0.45, 1.0, ao) + cc_w * 0.16, 0.0, 1.0);
	CLEARCOAT = cc_amt;
	CLEARCOAT_ROUGHNESS = clamp(cc_rough + grime * 0.06, 0.01, 0.40);
	AO = ao;
	AO_LIGHT_AFFECT = 0.65;
	EMISSION = em;

	if (debug_view_mode == 1) {
		EMISSION = clamp(ALBEDO, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		CLEARCOAT = 0.0;
		AO = 0.0;
	} else if (debug_view_mode == 2) {
		ALBEDO = vec3(0.461);
		METALLIC = 0.0;
		ROUGHNESS = 0.95;
		SPECULAR = 0.0;
		CLEARCOAT = 0.0;
		AO = 1.0;
		EMISSION = vec3(0.0);
	} else if (debug_view_mode == 3) {
		ALBEDO = vec3(0.461);
		METALLIC = 0.0;
		ROUGHNESS = clamp(rough, 0.20, 0.96);
		SPECULAR = 0.50;
		CLEARCOAT = 0.0;
		AO = 1.0;
		EMISSION = vec3(0.0);
	}
}
