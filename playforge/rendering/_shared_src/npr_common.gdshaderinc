// Shared Godot 4 spatial shader helpers. Keep arithmetic GLES3-friendly.
float npr_saturate(float x) { return clamp(x, 0.0, 1.0); }
vec3 npr_saturate3(vec3 x) { return clamp(x, vec3(0.0), vec3(1.0)); }
float npr_luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
vec3 npr_safe_normalize(vec3 v) { return v * inversesqrt(max(dot(v, v), 0.000001)); }

float npr_ggx_distribution(float NoH, float p_alpha) {
	float a2 = p_alpha * p_alpha;
	float d = NoH * NoH * (a2 - 1.0) + 1.0;
	return a2 / max(3.14159265 * d * d, 0.00001);
}
float npr_schlick_g1(float NoX, float k) {
	return NoX / max(NoX * (1.0 - k) + k, 0.00001);
}
vec3 npr_fresnel_schlick(float VoH, vec3 f0) {
	return f0 + (vec3(1.0) - f0) * pow(1.0 - npr_saturate(VoH), 5.0);
}
vec3 npr_ggx_brdf(vec3 N, vec3 V, vec3 L, vec3 base, float p_roughness, float p_metallic, float p_energy) {
	vec3 H = npr_safe_normalize(V + L);
	float NoV = max(dot(N, V), 0.001);
	float NoL = max(dot(N, L), 0.0);
	float NoH = max(dot(N, H), 0.0);
	float VoH = max(dot(V, H), 0.0);
	float a = max(p_roughness * p_roughness, 0.045);
	float D = npr_ggx_distribution(NoH, a);
	float k = (a + 1.0) * (a + 1.0) * 0.125;
	float G = npr_schlick_g1(NoV, k) * npr_schlick_g1(max(NoL, 0.001), k);
	vec3 f0 = mix(vec3(0.04), base, p_metallic);
	vec3 F = npr_fresnel_schlick(VoH, f0);
	vec3 spec = D * G * F / max(4.0 * NoV * max(NoL, 0.001), 0.001);
	float compensation = 1.0 + clamp(p_energy, 0.0, 1.0) * p_roughness * p_roughness * smoothstep(0.25,0.65,p_roughness) * 0.35 * npr_luma(f0);
	vec3 diffuse = (vec3(1.0) - F) * (1.0 - p_metallic) * base / 3.14159265;
	return (diffuse + spec * compensation) * NoL;
}
vec3 npr_ggx_specular(vec3 N, vec3 V, vec3 L, vec3 base, float p_roughness, float p_metallic, float p_energy) {
	vec3 H = npr_safe_normalize(V + L);
	float NoV = max(dot(N, V), 0.001);
	float NoL = max(dot(N, L), 0.0);
	float NoH = max(dot(N, H), 0.0);
	float VoH = max(dot(V, H), 0.0);
	float a = max(p_roughness * p_roughness, 0.045);
	float D = npr_ggx_distribution(NoH, a);
	float k = (a + 1.0) * (a + 1.0) * 0.125;
	float G = npr_schlick_g1(NoV, k) * npr_schlick_g1(max(NoL, 0.001), k);
	vec3 f0 = mix(vec3(0.04), base, p_metallic);
	vec3 F = npr_fresnel_schlick(VoH, f0);
	float compensation = 1.0 + clamp(p_energy, 0.0, 1.0) * p_roughness * p_roughness * smoothstep(0.25,0.65,p_roughness) * 0.35 * npr_luma(f0);
	return D * G * F * compensation * NoL / max(4.0 * NoV * max(NoL, 0.001), 0.001);
}
float npr_toon_ramp(float NoL, int p_steps) {
	float s = float(max(p_steps, 2));
	return min(s - 1.0, floor(npr_saturate(NoL) * s)) / (s - 1.0);
}
float npr_rim(vec3 N, vec3 V, float strength) {
	return pow(1.0 - npr_saturate(dot(N, V)), 3.0) * max(strength, 0.0);
}
