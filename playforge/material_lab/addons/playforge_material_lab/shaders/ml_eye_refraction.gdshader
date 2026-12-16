shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Stage 4: Eye_System / ML_EyeRefraction PoC
// Cornea parallax iris refraction + radial striations + limbal ring + wet specular
uniform vec4 ml_sclera_color : source_color = vec4(0.93, 0.91, 0.90, 1.0);
uniform vec4 ml_iris_outer : source_color = vec4(0.08, 0.34, 0.62, 1.0);
uniform vec4 ml_iris_inner : source_color = vec4(0.24, 0.76, 0.88, 1.0);
uniform float ml_iris_radius : hint_range(0.15, 0.45) = 0.28;
uniform float ml_pupil_radius : hint_range(0.04, 0.22) = 0.105;
uniform float ml_cornea_ior : hint_range(1.0, 1.55) = 1.376;
uniform float ml_refraction_depth : hint_range(0.0, 0.2) = 0.065;

varying vec3 ml_obj_pos;
varying vec3 ml_view_local;

void vertex() {
	ml_obj_pos = VERTEX;
	vec3 ml_cam_obj = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	ml_view_local = normalize(ml_cam_obj - VERTEX);
}

void fragment() {
	// Project forward pole (+Z) for eyeball iris mapping
	vec2 ml_disc = ml_obj_pos.xy * 1.05;
	float ml_front = smoothstep(-0.1, 0.25, ml_obj_pos.z);

	vec3 ml_vl = normalize(ml_view_local);
	float ml_r_raw = length(ml_disc);
	float ml_cornea_mask = (1.0 - smoothstep(ml_iris_radius - 0.015, ml_iris_radius + 0.015, ml_r_raw)) * ml_front;

	vec3 cornea = normalize(vec3(ml_disc * 1.4, sqrt(max(0.01, 1.0 - dot(ml_disc, ml_disc) * 1.96))));
	vec3 ray = refract(-ml_vl, cornea, 1.0 / ml_cornea_ior);
	vec2 ml_refracted = ml_disc + ray.xy / max(0.35, -ray.z) * ml_refraction_depth * ml_cornea_mask;
	float ml_r = length(ml_refracted);
	float ml_ang = atan(ml_refracted.y, ml_refracted.x);

	// Iris radial fibers & limbal ring
	float ml_fibers = 0.5 + 0.5 * sin(ml_ang * 36.0 + sin(ml_r * 45.0) * 1.4);
	float ml_fibers2 = 0.5 + 0.5 * cos(ml_ang * 64.0 - ml_r * 25.0);
	float ml_iris_t = clamp((ml_r - ml_pupil_radius) / max(ml_iris_radius - ml_pupil_radius, 0.01), 0.0, 1.0);
	vec3 ml_iris_col = mix(ml_iris_inner.rgb, ml_iris_outer.rgb, pow(ml_iris_t, 0.85));
	ml_iris_col *= mix(0.68, 1.25, ml_fibers * 0.6 + ml_fibers2 * 0.4);

	// Limbal dark ring
	float ml_limbus = smoothstep(ml_iris_radius - 0.055, ml_iris_radius - 0.008, ml_r);
	ml_iris_col = mix(ml_iris_col, vec3(0.03, 0.06, 0.12), ml_limbus * 0.85);

	// Pupil
	float ml_pupil = 1.0 - smoothstep(ml_pupil_radius - 0.01, ml_pupil_radius + 0.01, ml_r);
	ml_iris_col = mix(ml_iris_col, vec3(0.01, 0.01, 0.015), ml_pupil);

	// Sclera edge shadow & subtle warm tint
	float ml_edge_tint = smoothstep(0.25, 0.55, length(ml_obj_pos.xy));
	vec3 ml_sclera = mix(ml_sclera_color.rgb, vec3(0.84, 0.68, 0.68), ml_edge_tint * 0.5);

	ALBEDO = mix(ml_sclera, ml_iris_col, ml_cornea_mask);
	ROUGHNESS = mix(0.28, 0.035, ml_cornea_mask);
	METALLIC = 0.0;
	CLEARCOAT = mix(0.35, 1.0, ml_cornea_mask);
	CLEARCOAT_ROUGHNESS = 0.025;
}

void light() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	vec3 ml_l = normalize(LIGHT);
	float ml_ndotl = max(dot(ml_n, ml_l), 0.0);

	// Soft sclera scatter + crisp wet cornea glint
	float ml_wrap = clamp((dot(ml_n, ml_l) + 0.35) / 1.35, 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * (ATTENUATION * ml_wrap / 3.14159265);

	vec3 ml_h = normalize(ml_v + ml_l);
	float ml_glint = pow(max(dot(ml_n, ml_h), 0.0), mix(36.0, 320.0, 1.0 - ROUGHNESS));
	SPECULAR_LIGHT += LIGHT_COLOR * (ATTENUATION * ml_glint * (0.4 + 1.8 * (1.0 - ROUGHNESS)) * ml_ndotl / 3.14159265);
}
