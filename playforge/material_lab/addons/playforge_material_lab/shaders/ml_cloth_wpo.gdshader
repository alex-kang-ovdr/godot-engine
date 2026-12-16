shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Stage 9: MF_ClothSimWPO_v2 / MF_WindAnimationWPO + MF_ClothFuzz_TechArt PoC
// Weight-masked vertex flutter + analytical normal rebuild + velvet cloth fuzz
uniform vec4 ml_cloth_color : source_color = vec4(0.64, 0.14, 0.22, 1.0);
uniform vec4 ml_trim_color : source_color = vec4(0.92, 0.72, 0.28, 1.0);
uniform vec4 ml_fuzz_color : source_color = vec4(0.98, 0.56, 0.62, 1.0);
uniform float ml_wind_amp : hint_range(0.0, 0.5) = 0.16;
uniform float ml_wind_freq : hint_range(0.5, 10.0) = 3.2;
uniform float ml_fuzz_strength : hint_range(0.0, 2.0) = 0.95;
uniform float ml_time = 0.0;

float ml_wave(float ml_u, float ml_v, float ml_w) {
	float ml_w1 = sin(ml_v * 5.2 - ml_time * ml_wind_freq + ml_u * 2.4) * 0.65;
	float ml_w2 = cos(ml_u * 6.5 - ml_time * (ml_wind_freq * 1.4) + ml_v * 3.1) * 0.35;
	float gust = 0.82 + 0.18 * sin(ml_time * 1.7 - ml_v * 2.1);
	float fold = 0.22 * sin(ml_u * 25.13 + ml_v * 1.35 + ml_time * 0.85);
	return (gust * (ml_w1 + ml_w2) + fold) * ml_w * ml_wind_amp;
}

void vertex() {
	// UV.y == 0 is pinned shoulder line, UV.y == 1 is free cape hem
	float ml_weight = pow(clamp(UV.y, 0.0, 1.0), 1.45);
	float ml_dz = ml_wave(UV.x, UV.y, ml_weight);
	float ml_dx = sin(UV.y * 3.6 - ml_time * (ml_wind_freq * 0.8)) * ml_weight * ml_wind_amp * 0.31;

	float ml_eps = 0.02;
	float ml_dz_du = (ml_wave(UV.x + ml_eps, UV.y, ml_weight) - ml_dz) / ml_eps;
	float ml_dz_dv = (ml_wave(UV.x, UV.y + ml_eps, pow(min(1.0, UV.y + ml_eps), 1.45)) - ml_dz) / ml_eps;

	VERTEX.z += ml_dz;
	VERTEX.x += ml_dx;
	NORMAL = normalize(NORMAL + vec3(-ml_dz_du * 0.18, -ml_dz_dv * 0.18, 0.0));
}

void fragment() {
	float ml_border = smoothstep(0.86, 0.90, UV.y) + smoothstep(0.88, 0.92, abs(UV.x - 0.5) * 2.0);
	float ml_weave = 0.5 + 0.5 * sin(UV.x * 140.0) * sin(UV.y * 140.0);
	vec3 ml_col = mix(ml_cloth_color.rgb * mix(0.9, 1.08, ml_weave), ml_trim_color.rgb, clamp(ml_border, 0.0, 1.0));
	ALBEDO = ml_col;
	ROUGHNESS = clamp(0.78 - clamp(ml_border, 0.0, 1.0) * 0.45, 0.2, 0.95);
	METALLIC = clamp(ml_border, 0.0, 1.0) * 0.65;
}

void light() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	vec3 ml_l = normalize(LIGHT);
	float ml_ndotl = max(dot(ml_n, ml_l), 0.0);

	// Velvet / Cloth Fuzz (MF_ClothFuzz_TechArt sheen)
	float ml_fuzz = pow(1.0 - max(dot(ml_n, ml_v), 0.0), 2.2) * ml_fuzz_strength;
	float ml_wrap = clamp((dot(ml_n, ml_l) + 0.35) / 1.35, 0.0, 1.0);
	DIFFUSE_LIGHT += (vec3(ml_wrap) + ml_fuzz_color.rgb * ml_fuzz * (0.4 + 0.6 * ml_ndotl)) * LIGHT_COLOR * ATTENUATION / 3.14159265;
}
