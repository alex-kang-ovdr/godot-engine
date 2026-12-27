shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Stage 0: M_CharacterParent_2023 / M_Character_Legacy_MASTER PoC
// Multi-layer S-map (Specular/Metallic/Roughness) + M-map (Skin/Rim/Emissive/Fuzz)
uniform vec4 ml_base_color : source_color = vec4(0.16, 0.24, 0.42, 1.0);
uniform vec4 ml_accent_color : source_color = vec4(0.86, 0.42, 0.22, 1.0);
uniform vec4 ml_skin_color : source_color = vec4(0.92, 0.68, 0.56, 1.0);
uniform vec4 ml_rim_color : source_color = vec4(0.32, 0.85, 1.0, 1.0);
uniform vec4 ml_emissive_color : source_color = vec4(0.12, 0.88, 0.96, 1.0);
uniform float ml_rim_power : hint_range(1.0, 8.0) = 3.2;
uniform float ml_rim_strength : hint_range(0.0, 3.0) = 1.15;
uniform float ml_clearcoat : hint_range(0.0, 1.0) = 0.45;
uniform float ml_time = 0.0;
uniform bool ml_use_maps = false;
uniform sampler2D ml_s_map : hint_default_white;
uniform sampler2D ml_m_map : hint_default_black;
uniform int ml_role = 0; // 0 = Main bust, 1 = Armor plate, 2 = Skin zone

varying vec3 ml_local_pos;

void vertex() {
	ml_local_pos = VERTEX;
}

void fragment() {
	// Procedural S-map & M-map channel synthesis by UV/role
	float ml_stripe = smoothstep(0.46, 0.54, sin(UV.y * 24.0 + UV.x * 6.0) * 0.5 + 0.5);
	float ml_panel = smoothstep(0.75, 0.82, abs(sin(UV.x * 12.0) * cos(UV.y * 10.0)));
	float ml_emissive_mask = smoothstep(0.92, 0.98, sin(UV.y * 18.0 - ml_time * 1.8) * 0.5 + 0.5) * step(0.35, UV.y) * step(UV.y, 0.65);

	vec3 ml_albedo = mix(ml_base_color.rgb, ml_accent_color.rgb, ml_stripe * 0.35);
	float ml_rough = mix(0.42, 0.18, ml_panel);
	float ml_metal = mix(0.15, 0.82, ml_panel);

	if (ml_role == 2) {
		// Skin zone (M-map skin bit active)
		ml_albedo = ml_skin_color.rgb;
		ml_rough = 0.48;
		ml_metal = 0.0;
		ml_emissive_mask = 0.0;
	} else if (ml_role == 1) {
		// Tech tactical trim
		ml_albedo = mix(ml_accent_color.rgb, vec3(0.08, 0.11, 0.16), ml_stripe * 0.55);
		ml_rough = 0.24;
		ml_metal = 0.72;
	}

	if (ml_use_maps) {
		vec3 s = texture(ml_s_map, UV).rgb;
		vec4 m = texture(ml_m_map, UV);
		SPECULAR = s.r;
		ml_metal = s.g;
		ml_rough = s.b;
		ml_albedo = mix(ml_albedo, ml_skin_color.rgb, m.r);
		ml_emissive_mask = m.b;
		float edge = pow(1.0-clamp(dot(NORMAL,VIEW),0.0,1.0),2.0);
		ml_albedo += edge*(m.g*ml_rim_color.rgb + m.a*ml_accent_color.rgb);
	} else {
		SPECULAR = .5;
	}
	ALBEDO = ml_albedo;
	ROUGHNESS = ml_rough;
	METALLIC = ml_metal;
	CLEARCOAT = ml_role == 2 ? 0.08 : ml_clearcoat;
	CLEARCOAT_ROUGHNESS = 0.18;
	EMISSION = ml_emissive_color.rgb * ml_emissive_mask * 1.4;
}

void light() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	vec3 ml_l = normalize(LIGHT);
	float ml_ndotl = dot(ml_n, ml_l);

	if (ml_role == 2) {
		// Wrapped skin subsurface approximation
		float ml_wrap = clamp((ml_ndotl + 0.45) / 1.45, 0.0, 1.0);
		float ml_sss_band = exp(-pow((ml_ndotl + 0.08) * 3.4, 2.0));
		vec3 ml_sss = vec3(0.88, 0.26, 0.16) * ml_sss_band * 0.38;
		DIFFUSE_LIGHT += (vec3(ml_wrap) + ml_sss) * LIGHT_COLOR * ATTENUATION / 3.14159265;
	} else {
		float ml_diff = max(ml_ndotl, 0.0);
		DIFFUSE_LIGHT += LIGHT_COLOR * (ATTENUATION * ml_diff / 3.14159265);
	}

	// Fresnel physical rimlight (MF_Character_Parent_2023_Rim)
	float ml_fres = pow(1.0 - max(dot(ml_n, ml_v), 0.0), ml_rim_power);
	float ml_dir_gate = smoothstep(-0.2, 0.7, ml_ndotl);
	DIFFUSE_LIGHT += ml_rim_color.rgb * ml_fres * ml_rim_strength * (0.35 + 0.65 * ml_dir_gate) * LIGHT_COLOR * ATTENUATION / 3.14159265;

	vec3 ml_h = normalize(ml_v + ml_l);
	float ml_spec_pow = mix(96.0, 12.0, ROUGHNESS);
	float ml_spec = pow(max(dot(ml_n, ml_h), 0.0), ml_spec_pow) * (0.25 + 0.75 * (1.0 - ROUGHNESS));
	SPECULAR_LIGHT += LIGHT_COLOR * (ATTENUATION * ml_spec * max(ml_ndotl, 0.0) / 3.14159265);
}
