shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Stage 6: Character_SubsurfaceProfile / MF_CharacterParent_2023_Skin PoC
// Pre-Integrated Skin SSS approximation vs Standard PBR
uniform vec4 ml_skin_base : source_color = vec4(0.86, 0.60, 0.48, 1.0);
uniform vec4 ml_sss_scatter : source_color = vec4(0.92, 0.18, 0.10, 1.0);
uniform int ml_mode = 0; // 0 = Pre-Integrated SSS, 1 = Standard PBR/Lambert
uniform float ml_sss_width : hint_range(0.1, 1.5) = 0.72;
uniform float ml_pore_roughness : hint_range(0.15, 0.85) = 0.44;

void fragment() {
	float ml_pore = sin(UV.x * 180.0) * sin(UV.y * 180.0) * 0.018;
	ALBEDO = ml_skin_base.rgb * (1.0 + ml_pore);
	ROUGHNESS = clamp(ml_pore_roughness + ml_pore * 1.5, 0.15, 0.9);
	METALLIC = 0.0;
}

void light() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	vec3 ml_l = normalize(LIGHT);
	float ml_ndotl = dot(ml_n, ml_l);
	vec3 ml_lc = min(LIGHT_COLOR, vec3(3.0)) * 0.85;

	if (ml_mode == 0) {
		float ml_wrap = clamp((ml_ndotl + ml_sss_width) / (1.0 + ml_sss_width), 0.0, 1.0);
		float terminator = (ml_ndotl + 0.06) * 2.8;
		float ml_term = exp(-terminator * terminator);
		float thickness = mix(0.42, 1.0, smoothstep(0.18, 0.74, 1.0 - clamp(dot(ml_n,ml_v),0.0,1.0)));
		float ml_back = pow(max(dot(-ml_l, ml_v), 0.0), 2.5) * pow(1.0 - max(dot(ml_n, ml_v), 0.0), 1.6) * 0.62;
		vec3 ml_diff = mix(vec3(max(ml_ndotl,0.0)), vec3(ml_wrap), vec3(.95,.67,.48)) * 0.85 + ml_sss_scatter.rgb * (ml_term * 0.52 + ml_back * thickness);
		DIFFUSE_LIGHT += ml_diff * ml_lc * ATTENUATION / 3.14159265;

		vec3 ml_h = normalize(ml_v + ml_l);
		float ml_s1 = pow(max(dot(ml_n, ml_h), 0.0), 18.0) * 0.22;
		float ml_s2 = pow(max(dot(ml_n, ml_h), 0.0), 82.0) * 0.42;
		SPECULAR_LIGHT += (ml_s1 + ml_s2) * max(ml_ndotl, 0.0) * ml_lc * ATTENUATION / 3.14159265;
	} else {
		float ml_diff = max(ml_ndotl, 0.0);
		DIFFUSE_LIGHT += ml_lc * (ATTENUATION * ml_diff / 3.14159265);
		vec3 ml_h = normalize(ml_v + ml_l);
		float ml_s = pow(max(dot(ml_n, ml_h), 0.0), 28.0) * 0.25;
		SPECULAR_LIGHT += ml_s * ml_diff * ml_lc * ATTENUATION / 3.14159265;
	}
}
