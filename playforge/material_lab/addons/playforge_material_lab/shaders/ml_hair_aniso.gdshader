shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Stage 5: M_Hair_2021_HairLightingModel / M_Character_Hair_MASTER PoC
// Dual-lobe Kajiya-Kay anisotropic hair highlight + strand tangent jitter
uniform vec4 ml_hair_base : source_color = vec4(0.18, 0.11, 0.09, 1.0);
uniform vec4 ml_hair_tip : source_color = vec4(0.34, 0.19, 0.14, 1.0);
uniform vec4 ml_spec_primary : source_color = vec4(1.0, 0.96, 0.92, 1.0);
uniform vec4 ml_spec_secondary : source_color = vec4(0.86, 0.48, 0.28, 1.0);
uniform float ml_shift_1 : hint_range(-0.6, 0.6) = -0.10;
uniform float ml_shift_2 : hint_range(-0.6, 0.6) = 0.18;
uniform float ml_exp_1 : hint_range(8.0, 160.0) = 68.0;
uniform float ml_exp_2 : hint_range(4.0, 80.0) = 24.0;

varying vec3 ml_strand_view;

float ml_kajiya_kay(vec3 ml_t, vec3 ml_h, float ml_exp) {
	float ml_tdoth = dot(ml_t, ml_h);
	float ml_sin_th = sqrt(max(1.0 - ml_tdoth * ml_tdoth, 0.0));
	float ml_atten = smoothstep(-1.0, 0.0, ml_tdoth);
	return pow(ml_sin_th, ml_exp) * ml_atten;
}

void vertex() {
	vec3 ml_up_ref = abs(NORMAL.y) < 0.98 ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0);
	vec3 ml_tangent_obj = normalize(cross(ml_up_ref, NORMAL));
	vec3 ml_strand_obj = normalize(cross(NORMAL, ml_tangent_obj));
	// Strand cards carry the growth direction along the UV bitangent.
	if (length(BINORMAL) > 0.5) {
		ml_strand_obj = normalize(mix(ml_strand_obj, BINORMAL * (dot(BINORMAL,ml_strand_obj) < 0.0 ? -1.0 : 1.0), 0.65));
	}
	ml_strand_view = normalize((MODELVIEW_MATRIX * vec4(ml_strand_obj, 0.0)).xyz);
}

void fragment() {
	float ml_strands = 0.5 + 0.5 * sin(UV.x * 160.0 + sin(UV.y * 12.0) * 1.5);
	float ml_root_tip = smoothstep(0.0, 1.0, UV.y);
	ALBEDO = mix(ml_hair_base.rgb, ml_hair_tip.rgb, ml_root_tip * 0.7) * mix(0.82, 1.15, ml_strands);
	ROUGHNESS = 0.34;
	METALLIC = 0.0;
}

void light() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	vec3 ml_l = normalize(LIGHT);
	vec3 ml_h = normalize(ml_v + ml_l);

	vec3 ml_strand_dir = normalize(ml_strand_view);
	float ml_jitter = (sin(UV.x * 130.0) * 0.5 + cos(UV.x * 210.0) * 0.5) * 0.11;

	vec3 ml_t1 = normalize(ml_strand_dir + ml_n * (ml_shift_1 + ml_jitter));
	vec3 ml_t2 = normalize(ml_strand_dir + ml_n * (ml_shift_2 + ml_jitter * 1.4));

	float ml_k1 = ml_kajiya_kay(ml_t1, ml_h, ml_exp_1);
	float ml_k2 = ml_kajiya_kay(ml_t2, ml_h, ml_exp_2);

	float ml_wrap = clamp((dot(ml_n, ml_l) + 0.4) / 1.4, 0.0, 1.0);
	float ml_rim = pow(1.0 - max(dot(ml_n, ml_v), 0.0), 3.6) * 0.25;
	DIFFUSE_LIGHT += (vec3(ml_wrap) + vec3(ml_rim) * ml_hair_tip.rgb) * LIGHT_COLOR * ATTENUATION / 3.14159265;

	float ml_mask = smoothstep(-0.2, 0.35, dot(ml_n, ml_l));
	SPECULAR_LIGHT += (ml_spec_primary.rgb * ml_k1 * (0.26 + 0.20 * smoothstep(0.0,0.55,UV.y)) + ml_spec_secondary.rgb * ml_k2 * 0.28) * ml_mask * LIGHT_COLOR * ATTENUATION / 3.14159265;
}
