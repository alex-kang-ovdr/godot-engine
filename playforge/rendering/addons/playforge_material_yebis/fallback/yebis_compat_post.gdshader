shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D lut_strip : filter_linear, repeat_disable;

uniform float grading_enabled = 1.0;
uniform float radial_ca = 0.003;
uniform float lens_distortion = -0.02;
uniform float vignette_intensity = 0.35;
uniform float vignette_roundness = 0.85;
uniform float halation_intensity = 0.25;
uniform float film_grain_intensity = 0.015;
uniform float split_ratio = 0.0;
uniform float time_sec = 0.0;

vec3 sample_strip_lut(vec3 srgb_c) {
	const float N = 32.0;
	vec3 sc = clamp(srgb_c, vec3(0.0), vec3(1.0));
	float b_idx = sc.b * (N - 1.0);
	float b0 = floor(b_idx);
	float b1 = min(b0 + 1.0, N - 1.0);
	float bf = b_idx - b0;
	float r_u = (sc.r * (N - 1.0) + 0.5) / N;
	float v = (sc.g * (N - 1.0) + 0.5) / N;
	vec3 c0 = textureLod(lut_strip, vec2((b0 + r_u) / N, v), 0.0).rgb;
	vec3 c1 = textureLod(lut_strip, vec2((b1 + r_u) / N, v), 0.0).rgb;
	return mix(c0, c1, bf);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 texel = SCREEN_PIXEL_SIZE;

	if (split_ratio > 0.001 && abs(uv.x - split_ratio) < texel.x * 1.6) {
		COLOR = vec4(1.0);
	} else if (split_ratio > 0.001 && uv.x < split_ratio) {
		COLOR = textureLod(screen_tex, uv, 0.0);
	} else {
		vec2 centered = uv - 0.5;
		float r2 = dot(centered, centered);
		vec2 duv = clamp(0.5 + centered * (1.0 + lens_distortion * r2), vec2(0.001), vec2(0.999));

		vec2 ca_off = centered * r2 * radial_ca * 4.0;
		vec3 col;
		col.r = textureLod(screen_tex, clamp(duv + ca_off, vec2(0.001), vec2(0.999)), 0.0).r;
		col.g = textureLod(screen_tex, duv, 0.0).g;
		col.b = textureLod(screen_tex, clamp(duv - ca_off, vec2(0.001), vec2(0.999)), 0.0).b;

		if (halation_intensity > 0.001) {
			vec3 blur = textureLod(screen_tex, duv, 2.5).rgb;
			float br = max(max(blur.r, blur.g), blur.b);
			col += vec3(1.0, 0.28, 0.08) * max(br - 0.72, 0.0) * halation_intensity * 0.65;
		}

		if (grading_enabled > 0.5) {
			col = sample_strip_lut(col);
		}

		if (vignette_intensity > 0.001) {
			float aspect = texel.y / max(texel.x, 1e-6);
			vec2 vuv = centered * vec2(mix(1.0, aspect, 1.0 - clamp(vignette_roundness, 0.0, 1.0)), 1.0);
			float d2 = dot(vuv, vuv) * 2.2;
			float cos_t = 1.0 / sqrt(1.0 + d2 * vignette_intensity * 2.4);
			col *= pow(cos_t, 4.0);
		}

		if (film_grain_intensity > 0.0005) {
			float n = hash12(floor(FRAGCOORD.xy) + vec2(fract(time_sec) * 131.0, fract(time_sec * 0.7) * 97.0)) - 0.5;
			col = clamp(col + n * film_grain_intensity * 2.0, vec3(0.0), vec3(1.0));
		}

		COLOR = vec4(col, 1.0);
	}
}
