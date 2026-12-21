shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Stage 3: VRM4U / MToonUtil PoC
// Shade shift + toony factor + procedural spherical MatCap + rim + subtle FOV correction
uniform vec4 ml_lit_color : source_color = vec4(0.92, 0.78, 0.70, 1.0);
uniform vec4 ml_shade_color : source_color = vec4(0.50, 0.36, 0.56, 1.0);
uniform vec4 ml_rim_color : source_color = vec4(0.45, 0.82, 1.0, 1.0);
uniform vec4 ml_matcap_tint : source_color = vec4(0.88, 0.94, 1.0, 1.0);
uniform float ml_shade_shift : hint_range(-1.0, 1.0) = -0.05;
uniform float ml_toony : hint_range(0.0, 1.0) = 0.84;
uniform float ml_matcap_strength : hint_range(0.0, 1.5) = 0.48;
uniform float ml_rim_power : hint_range(1.0, 8.0) = 3.6;
uniform float ml_fov_z_flatten : hint_range(0.0, 0.4) = 0.14;

void vertex() {
	vec4 ml_vpos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	ml_vpos.z = mix(ml_vpos.z, -length(ml_vpos.xyz) * 0.98, ml_fov_z_flatten * 0.25);
	POSITION = PROJECTION_MATRIX * ml_vpos;
}

void fragment() {
	float ml_detail = sin(UV.x * 16.0) * cos(UV.y * 16.0) * 0.04;
	ALBEDO = mix(ml_lit_color.rgb, ml_lit_color.rgb * 0.90, ml_detail + 0.5);
	ROUGHNESS = 0.45;
	METALLIC = 0.0;
}

void light() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	vec3 ml_l = normalize(LIGHT);

	float ml_ndotl = dot(ml_n, ml_l);
	float ml_feather = mix(0.45, 0.04, ml_toony);
	float ml_band = smoothstep(ml_shade_shift - ml_feather, ml_shade_shift + ml_feather, ml_ndotl) * ATTENUATION;
	vec3 ml_mtoon_diff = mix(ml_shade_color.rgb, vec3(0.88), ml_band);

	vec2 ml_mc_uv = ml_n.xy * 0.5 + 0.5;
	float ml_mc_spot = exp(-dot(ml_mc_uv - vec2(0.36, 0.72), ml_mc_uv - vec2(0.36, 0.72)) * 22.0);
	float ml_mc_ring = smoothstep(0.68, 0.96, 1.0 - abs(length(ml_mc_uv - vec2(0.5)) - 0.36) * 4.8) * 0.28;
	vec3 ml_matcap = ml_matcap_tint.rgb * (ml_mc_spot * 0.65 + ml_mc_ring) * ml_matcap_strength;

	float ml_rim = pow(1.0 - max(dot(ml_n, ml_v), 0.0), ml_rim_power) * 0.65;
	vec3 ml_lc = min(LIGHT_COLOR, vec3(2.6)) * 0.78;

	DIFFUSE_LIGHT += ml_mtoon_diff * ml_lc / 3.14159265;
	SPECULAR_LIGHT += (ml_matcap + ml_rim_color.rgb * ml_rim) * ml_lc * ATTENUATION / 3.14159265;
}
