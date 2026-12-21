#version 450

layout(location = 0) in vec2 in_uv;
layout(location = 0) out vec4 frag_color;

layout(set = 0, binding = 0) uniform sampler2D src_raw_color;
layout(set = 0, binding = 1) uniform sampler2D src_processed_color;
layout(set = 0, binding = 2) uniform sampler2D src_glare;
layout(set = 0, binding = 3) uniform sampler2D src_local_luma;
layout(set = 0, binding = 4) uniform sampler2D src_lut_strip;
layout(set = 0, binding = 5) uniform sampler2D src_lens_dirt;
layout(std430, set = 0, binding = 6) readonly buffer ExposureStateSSBO {
	vec4 state;
} exp_ssbo;

layout(std140, set = 0, binding = 7) uniform CompositeUBO {
	vec4 glare_bloom_tint;   // rgb = bloom_tint, a = glare_enabled
	vec4 lens_params;        // x = radial_ca, y = distortion, z = vignette_int, w = vignette_round
	vec4 film_params;        // x = halation_int, y = halation_thresh, z = grain_int, w = grain_size
	vec4 local_exp_params;   // x = enabled, y = highlight_contrast, z = shadow_contrast, w = detail_strength
	vec4 misc_params;        // x = tonemap_mode, y = preserve_alpha, z = split_ratio, w = time_sec
	vec4 scalar_params;      // x = luminance_mul, y = glare_dirt_int, z = has_dirt_tex, w = grading_enabled
	vec4 screen_params;      // x = width, y = height, z = middle_grey_bias, w = manual_exposure
	vec4 extra_params;       // x = dof_enabled, y/z/w = reserved
} ubo;

layout(set = 0, binding = 8) uniform sampler2D src_bokeh_half;
layout(set = 0, binding = 9) uniform sampler2D src_coc;

vec3 linear_to_srgb_vec(vec3 c) {
	c = max(c, vec3(0.0));
	vec3 lo = c * 12.92;
	vec3 hi = 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055;
	return mix(hi, lo, lessThan(c, vec3(0.0031308)));
}

vec3 srgb_to_linear_vec(vec3 c) {
	c = max(c, vec3(0.0));
	vec3 lo = c / 12.92;
	vec3 hi = pow((c + 0.055) / 1.055, vec3(2.4));
	return mix(hi, lo, lessThan(c, vec3(0.04045)));
}

vec3 tonemap_agx(vec3 val) {
	const mat3 agx_mat = mat3(
		0.842479062253094, 0.0423282422610123, 0.0423756549057051,
		0.0784335999999992, 0.878468636469772, 0.0784336,
		0.0792237451477643, 0.0791661274605434, 0.879142973793104
	);
	const mat3 agx_mat_inv = mat3(
		1.19687900512017, -0.0528968517574562, -0.0529716355144438,
		-0.0980208811401368, 1.15190312990417, -0.0980434501171241,
		-0.0990297440797205, -0.0989611768448433, 1.15107367264116
	);
	val = max(val, vec3(1e-6));
	val = agx_mat * val;
	val = clamp(log2(val), -12.47393, 4.026069);
	val = (val + 12.47393) / (4.026069 + 12.47393);
	vec3 x2 = val * val;
	vec3 x4 = x2 * x2;
	val = +15.5 * x4 * x2 - 40.14 * x4 * val + 31.96 * x4 - 6.868 * x2 * val + 0.4298 * x2 + 0.1191 * val - 0.00232;
	val = clamp(agx_mat_inv * val, vec3(0.0), vec3(1.0));
	return srgb_to_linear_vec(val);
}

vec3 tonemap_aces_13(vec3 x) {
	const mat3 m1 = mat3(
		0.59719, 0.07600, 0.02840,
		0.35458, 0.90834, 0.13383,
		0.04823, 0.01566, 0.83777
	);
	const mat3 m2 = mat3(
		1.60475, -0.10208, -0.00327,
		-0.53108, 1.10813, -0.07276,
		-0.07367, -0.00605, 1.07602
	);
	vec3 v = m1 * max(x * 1.45, vec3(0.0));
	vec3 a = v * (v + 0.0245786) - 0.000090537;
	vec3 b = v * (0.983729 * v + 0.4329510) + 0.238081;
	return clamp(m2 * (a / b), vec3(0.0), vec3(1.0));
}

vec3 tonemap_aces_20_approx(vec3 x) {
	// Filmic S-curve with solid shadow toe + crisp midtone punch + hue-preserving highlight roll-off
	vec3 v = max(x * 1.18, vec3(0.0));
	v = pow(v, vec3(1.06));
	vec3 aces = (v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14);
	float peak = max(max(v.r, v.g), v.b);
	float mapped_peak = (peak * (2.51 * peak + 0.03)) / (peak * (2.43 * peak + 0.59) + 0.14);
	vec3 hue_pres = v * (mapped_peak / max(peak, 1e-5));
	vec3 col = mix(aces, hue_pres, 0.32);
	float hi_desat = smoothstep(3.8, 12.0, peak) * 0.18;
	vec3 neutral = vec3(dot(col, vec3(0.2126, 0.7152, 0.0722)));
	return clamp(mix(col, neutral, hi_desat), vec3(0.0), vec3(1.0));
}

vec3 tonemap_yebis_filmic(vec3 x) {
	vec3 v = max(x * 1.35, vec3(0.0));
	const float A = 0.22;
	const float B = 0.30;
	const float C = 0.10;
	const float D = 0.20;
	const float E = 0.01;
	const float F = 0.30;
	vec3 num = ((v * (A * v + C * B) + D * E) / (v * (A * v + B) + D * F)) - E / F;
	float w = 11.2;
	float white_scale = 1.0 / (((w * (A * w + C * B) + D * E) / (w * (A * w + B) + D * F)) - E / F);
	return clamp(num * white_scale, vec3(0.0), vec3(1.0));
}

vec3 sample_strip_lut(vec3 srgb_c) {
	const float N = 32.0;
	vec3 sc = clamp(srgb_c, vec3(0.0), vec3(1.0));
	float b_idx = sc.b * (N - 1.0);
	float b0 = floor(b_idx);
	float b1 = min(b0 + 1.0, N - 1.0);
	float bf = b_idx - b0;
	float r_u = (sc.r * (N - 1.0) + 0.5) / N;
	float v = (sc.g * (N - 1.0) + 0.5) / N;
	vec3 c0 = textureLod(src_lut_strip, vec2((b0 + r_u) / N, v), 0.0).rgb;
	vec3 c1 = textureLod(src_lut_strip, vec2((b1 + r_u) / N, v), 0.0).rgb;
	return mix(c0, c1, bf);
}

float procedural_lens_dirt(vec2 uv) {
	vec2 p = uv * vec2(12.0, 7.0);
	float n1 = fract(sin(dot(floor(p), vec2(127.1, 311.7))) * 43758.5453);
	float n2 = fract(sin(dot(floor(p * 2.3 + 4.1), vec2(269.5, 183.3))) * 43758.5453);
	float speck = smoothstep(0.62, 0.98, n1) * 0.65 + smoothstep(0.75, 0.99, n2) * 0.55;
	float radial = smoothstep(0.18, 0.85, length(uv - 0.5));
	return clamp(0.18 + speck * (0.55 + radial * 0.9), 0.0, 1.5);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void main() {
	vec2 uv = in_uv;
	vec2 texel = 1.0 / max(ubo.screen_params.xy, vec2(1.0));
	float lum_mul = ubo.scalar_params.x;

	// A/B Split-Screen: Left side shows unmodified Vanilla scene
	float split = ubo.misc_params.z;
	if (split > 0.001) {
		if (abs(uv.x - split) < texel.x * 1.6) {
			frag_color = vec4(1.0, 1.0, 1.0, 1.0);
			return;
		}
		if (uv.x < split) {
			vec4 raw = textureLod(src_raw_color, uv, 0.0);
			frag_color = raw;
			return;
		}
	}

	// Barrel / Pincushion lens distortion
	vec2 centered = uv - 0.5;
	float r2 = dot(centered, centered);
	vec2 duv = 0.5 + centered * (1.0 + ubo.lens_params.y * r2);
	duv = clamp(duv, vec2(0.001), vec2(0.999));

	// Radial Chromatic Aberration (src_processed_color is already true Linear HDR in work_a/work_b)
	float ca = ubo.lens_params.x;
	vec4 base_sample = textureLod(src_processed_color, duv, 0.0);
	vec3 col;
	if (ca > 0.0001) {
		vec2 ca_off = centered * r2 * ca * 2.4;
		col.r = textureLod(src_processed_color, clamp(duv + ca_off, vec2(0.001), vec2(0.999)), 0.0).r;
		col.g = base_sample.g;
		col.b = textureLod(src_processed_color, clamp(duv - ca_off, vec2(0.001), vec2(0.999)), 0.0).b;
	} else {
		col = base_sample.rgb;
	}

	// Half-Res Bokeh composite with Full-Res CoC silhouette protection
	if (ubo.extra_params.x > 0.5) {
		vec4 bk = textureLod(src_bokeh_half, duv, 0.0);
		float full_coc = textureLod(src_coc, duv, 0.0).r;
		float far_w = smoothstep(0.85, 3.2, max(full_coc, 0.0));
		float near_w = max(smoothstep(0.85, 3.2, max(-full_coc, 0.0)), bk.a);
		float dof_w = max(far_w, near_w);
		col = mix(col, bk.rgb, dof_w);
	}

	// Auto Exposure (from 64-bin Histogram SSBO)
	float adapted_exp = max(exp_ssbo.state.x, 0.05);
	col *= adapted_exp;

	// Local Exposure (5-tap bilinear cross sampling for -44% texture fetches + deep black protection)
	if (ubo.local_exp_params.x > 0.5) {
		vec2 lt = texel * 15.0;
		float local_ev = textureLod(src_local_luma, clamp(duv, vec2(0.005), vec2(0.995)), 0.0).r * 0.36;
		local_ev += textureLod(src_local_luma, clamp(duv + vec2(-lt.x, -lt.y), vec2(0.005), vec2(0.995)), 0.0).r * 0.16;
		local_ev += textureLod(src_local_luma, clamp(duv + vec2( lt.x, -lt.y), vec2(0.005), vec2(0.995)), 0.0).r * 0.16;
		local_ev += textureLod(src_local_luma, clamp(duv + vec2(-lt.x,  lt.y), vec2(0.005), vec2(0.995)), 0.0).r * 0.16;
		local_ev += textureLod(src_local_luma, clamp(duv + vec2( lt.x,  lt.y), vec2(0.005), vec2(0.995)), 0.0).r * 0.16;
		float avg_ev = exp_ssbo.state.y;
		float delta_ev = clamp((local_ev - avg_ev) + ubo.screen_params.z, -3.2, 3.2);
		float factor = (delta_ev > 0.0) ? ubo.local_exp_params.y : ubo.local_exp_params.z;
		float local_scale = exp2(-delta_ev * (1.0 - clamp(factor, 0.20, 1.25)) * 0.32);
		float pix_luma = max(dot(col, vec3(0.2126, 0.7152, 0.0722)), 1e-4);
		float black_protect = smoothstep(0.004, 0.045, pix_luma);
		local_scale = mix(1.0, local_scale, black_protect);
		float detail_boost = 1.0 + clamp(log2(pix_luma) - local_ev, -1.8, 1.8) * 0.06 * (ubo.local_exp_params.w - 1.0);
		col *= clamp(local_scale * detail_boost, 0.45, 1.80);
	}

	// HDR Glare + Lens Dirt
	if (ubo.glare_bloom_tint.a > 0.5) {
		vec3 glare = textureLod(src_glare, duv, 0.0).rgb * ubo.glare_bloom_tint.rgb * adapted_exp;
		float dirt = (ubo.scalar_params.z > 0.5) ? textureLod(src_lens_dirt, duv, 0.0).r : procedural_lens_dirt(duv);
		glare *= (0.45 + dirt * ubo.scalar_params.y * 0.40);
		col += glare;
	}

	// Red-orange Film Halation restricted strictly to intense highlight edges
	if (ubo.film_params.x > 0.001 && ubo.glare_bloom_tint.a > 0.5) {
		vec3 g_blur = textureLod(src_glare, duv, 0.0).rgb * adapted_exp;
		float gb = max(max(g_blur.r, g_blur.g), g_blur.b);
		float hal = max(gb - ubo.film_params.y * 1.35, 0.0);
		col += vec3(1.0, 0.22, 0.05) * hal * ubo.film_params.x * 0.22;
	}

	int tm = int(ubo.misc_params.x + 0.5);
	if (tm == 0) {
		// ENGINE_PASSTHROUGH: keep Linear HDR for Godot's native ToneMapper
		float out_alpha = (ubo.misc_params.y > 0.5) ? base_sample.a : 1.0;
		frag_color = vec4(col / max(lum_mul, 1.0), out_alpha);
		return;
	}

	// Tone Mapping in Linear space
	if (tm == 1) {
		col = tonemap_agx(col);
	} else if (tm == 2) {
		col = tonemap_aces_13(col);
	} else if (tm == 3) {
		col = tonemap_aces_20_approx(col);
	} else {
		col = tonemap_yebis_filmic(col);
	}

	// Convert to perceptual sRGB for LUT Color Grading, Physical Vignette, and Film Grain
	vec3 srgb = linear_to_srgb_vec(col);
	if (ubo.scalar_params.w > 0.5) {
		srgb = sample_strip_lut(srgb);
	}

	// Physical cos^4(theta) optical vignetting
	if (ubo.lens_params.z > 0.001) {
		vec2 vuv = (uv - 0.5) * vec2(mix(1.0, ubo.screen_params.x / max(ubo.screen_params.y, 1.0), 1.0 - clamp(ubo.lens_params.w, 0.0, 1.0)), 1.0);
		float d2 = dot(vuv, vuv) * 2.2;
		float cos_t = 1.0 / sqrt(1.0 + d2 * ubo.lens_params.z * 2.4);
		float vig = pow(cos_t, 4.0);
		srgb *= vig;
	}

	// Temporal Film Grain
	if (ubo.film_params.z > 0.0005) {
		vec2 grain_px = floor((gl_FragCoord.xy / max(ubo.film_params.w, 0.5)));
		float n = hash12(grain_px + vec2(fract(ubo.misc_params.w) * 131.0, fract(ubo.misc_params.w * 0.7) * 97.0)) - 0.5;
		float lum_mask = 1.0 - smoothstep(0.55, 1.0, dot(srgb, vec3(0.299, 0.587, 0.114))) * 0.5;
		srgb = clamp(srgb + n * ubo.film_params.z * 1.15 * lum_mask, vec3(0.0), vec3(1.0));
	}

	// Convert back to Linear/lum_mul so Godot's final LINEAR ToneMapper encodes sRGB cleanly once
	vec3 out_linear = srgb_to_linear_vec(srgb) / max(lum_mul, 1.0);
	float out_alpha = (ubo.misc_params.y > 0.5) ? base_sample.a : 1.0;
	frag_color = vec4(out_linear, out_alpha);
}
