shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Ports UE4 Paragon M_EyeRefractive:
// Exact Iris UV Radius (~0.16), iris-local UV remapping, corneal refraction parallax,
// concave opposite-side iris caustics, upper-eyelid ambient shadow, crisp limbus ring,
// optional fiery vampire eye glow, and realistic procedural eye fallback (Gideon).

uniform sampler2D tex_eye_albedo : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D tex_iris_override : source_color, filter_linear_mipmap, repeat_disable;
uniform bool use_tex_eye_albedo = false;
uniform bool use_tex_iris_override = false;

uniform vec3 iris_tint : source_color = vec3(0.45, 0.78, 0.52);
uniform vec3 sclera_tint : source_color = vec3(0.88, 0.86, 0.84);
uniform float iris_brightness : hint_range(0.2, 3.0) = 0.85;
uniform float parallax_depth : hint_range(0.0, 0.08) = 0.026;
uniform float cornea_roughness : hint_range(0.015, 0.4) = 0.032;
uniform float limbus_darkening : hint_range(0.0, 1.0) = 0.58;
uniform float eyelid_ao_min : hint_range(0.3, 1.0) = 0.82;
uniform float iris_radius : hint_range(0.08, 0.45) = 0.16;
uniform float pupil_scale : hint_range(0.15, 0.75) = 0.36;
uniform vec3 eye_glow_color : source_color = vec3(0.0, 0.0, 0.0);
uniform float eye_glow_strength : hint_range(0.0, 3.0) = 0.0;
uniform int debug_view_mode = 0;

varying float v_iris_mask;
varying vec3 v_iris_normal_view;

float ggx_d_eye(float ndh, float r) {
	float a = r * r;
	float a2 = a * a;
	float denom = ndh * ndh * (a2 - 1.0) + 1.0;
	return a2 / max(PI * denom * denom, 1e-4);
}

void fragment() {
	vec2 centered = UV - vec2(0.5);
	float dist = length(centered);

	vec3 v_ts = vec3(dot(VIEW, TANGENT), dot(VIEW, BINORMAL), max(dot(VIEW, NORMAL), 0.25));
	float iris_mask = 1.0 - smoothstep(iris_radius * 0.84, iris_radius, dist);
	vec2 refracted_uv = clamp(UV - (v_ts.xy / v_ts.z) * parallax_depth * iris_mask, vec2(0.002), vec2(0.998));
	vec2 ref_c = refracted_uv - vec2(0.5);
	float ref_d = length(ref_c);

	// Remap eye UV to iris-local [0,1] square centered on the iris (exact UE4 Iris UV Radius)
	vec2 iris_uv = clamp(ref_c / max(2.0 * iris_radius, 0.05) + vec2(0.5), vec2(0.002), vec2(0.998));

	// Procedural fibrous iris + crisp pupil for fallback or blending
	float angle = atan(ref_c.y, ref_c.x);
	float fiber = 0.5 + 0.5 * sin(angle * 28.0 + sin(angle * 7.0) * 1.6);
	float radial_t = clamp(ref_d / max(iris_radius, 0.02), 0.0, 1.0);
	vec3 proc_iris = iris_tint * mix(1.22, 0.62, radial_t) * mix(0.78, 1.18, fiber) * iris_brightness;
	float pupil_r = iris_radius * pupil_scale;
	float pupil_mask = 1.0 - smoothstep(pupil_r * 0.72, pupil_r, ref_d);
	proc_iris = mix(proc_iris, vec3(0.012, 0.012, 0.016), pupil_mask);

	vec3 col = sclera_tint;
	if (use_tex_eye_albedo) {
		col = texture(tex_eye_albedo, refracted_uv).rgb * sclera_tint;
	}
	if (use_tex_iris_override && iris_mask > 0.01) {
		vec3 tex_ir = texture(tex_iris_override, iris_uv).rgb;
		float lum = dot(tex_ir, vec3(0.333));
		vec3 blended_ir = mix(tex_ir * iris_tint, proc_iris, smoothstep(0.02, 0.14, 1.0 - lum) * 0.25) * iris_brightness;
		blended_ir = mix(blended_ir, vec3(0.012, 0.012, 0.016), pupil_mask * 0.90);
		col = mix(col, blended_ir, iris_mask);
	} else {
		col = mix(col, proc_iris, iris_mask);
	}

	// Crisp dark limbus ring around iris border
	float limbus = smoothstep(iris_radius * 0.76, iris_radius * 0.96, ref_d) * (1.0 - smoothstep(iris_radius * 0.96, iris_radius * 1.14, ref_d));
	col *= 1.0 - limbus * limbus_darkening;

	// Upper-eyelid ambient socket shadow so sclera is never flat glowing white
	float eyelid_ao = mix(eyelid_ao_min, 1.0, smoothstep(0.06, 0.44, UV.y));
	col *= eyelid_ao;

	// Concave iris bowl normal (illuminates far side of iris opposite key light)
	vec3 concave_n = NORMAL - (TANGENT * centered.x + BINORMAL * centered.y) * 2.2;
	v_iris_normal_view = dot(concave_n, concave_n) > 1e-6 ? normalize(concave_n) : NORMAL;
	v_iris_mask = iris_mask;

	// Optional fiery vampire iris glow (Countess Default)
	float glow_mask = iris_mask * (1.0 - pupil_mask) * (1.0 - limbus * 0.85);

	ALBEDO = clamp(col, vec3(0.0), vec3(0.92));
	ROUGHNESS = cornea_roughness;
	METALLIC = 0.0;
	SPECULAR = sqrt(0.5);
	CLEARCOAT = 0.32;
	CLEARCOAT_ROUGHNESS = cornea_roughness;
	AO = eyelid_ao;
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = eye_glow_color * (eye_glow_strength * glow_mask);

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
		CLEARCOAT = 0.0;
		AO = 1.0;
		EMISSION = vec3(0.0);
	}
}

void light() {
	vec3 n = dot(NORMAL, NORMAL) > 1e-6 ? normalize(NORMAL) : vec3(0.0, 0.0, 1.0);
	vec3 n_iris = dot(v_iris_normal_view, v_iris_normal_view) > 1e-6 ? normalize(v_iris_normal_view) : n;
	vec3 l = dot(LIGHT, LIGHT) > 1e-6 ? normalize(LIGHT) : vec3(0.0, 0.0, 1.0);
	vec3 v = dot(VIEW, VIEW) > 1e-6 ? normalize(VIEW) : vec3(0.0, 0.0, 1.0);
	float ndl = dot(n, l);

	if (debug_view_mode != 1) {
		vec3 light_e = LIGHT_COLOR * ATTENUATION / PI;
		if (debug_view_mode == 2) {
			DIFFUSE_LIGHT += vec3(max(ndl, 0.0)) * light_e;
		} else {
			if (debug_view_mode == 3) {
				DIFFUSE_LIGHT += vec3(max(ndl, 0.0)) * light_e;
			} else {
				// Clean neutral spherical sclera shading (zero pink/red tint)
				float sclera_diff = clamp((ndl + 0.22) / 1.22, 0.0, 1.0);
				float sclera_term = exp(-pow((ndl + 0.05) * 4.0, 2.0)) * 0.012;
				vec3 sclera_l = vec3(sclera_diff) + vec3(0.85, 0.72, 0.68) * sclera_term;

				// Concave iris caustics: far side opposite key light catches luminous refraction
				float iris_ndl = clamp((dot(n_iris, l) + 0.35) / 1.35, 0.0, 1.0);
				float caustic = pow(max(dot(n_iris, l), 0.0), 1.6) * 0.45;
				vec3 iris_l = vec3(mix(0.28, 1.18, iris_ndl) + caustic);

				DIFFUSE_LIGHT += mix(sclera_l, iris_l, v_iris_mask) * light_e;
			}

			// Crisp wet cornea GGX catchlight
			vec3 h = l + v;
			h = dot(h, h) > 1e-6 ? normalize(h) : n;
			float ndh = max(dot(n, h), 0.0);
			float vdh = max(dot(v, h), 0.0);
			float r = clamp(cornea_roughness, 0.025, 0.20);
			float D = ggx_d_eye(ndh, r);
			float fres = 0.04 + 0.96 * pow(max(1.0 - vdh, 0.0), 5.0);
			float spec = clamp(D * fres * max(ndl, 0.0) * 0.46, 0.0, 2.6);
			SPECULAR_LIGHT += light_e * spec;
		}
	}
}
