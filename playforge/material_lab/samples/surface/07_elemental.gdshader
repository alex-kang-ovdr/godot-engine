shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform int element_mode : hint_enum("Fire", "Ice", "Lightning", "Dissolve") = 0;
varying vec3 p;
void vertex() { p = VERTEX; }
void fragment() {
	float fire = sin(p.y * 12.0 - TIME * 3.2 + sin(p.x * 9.0 + p.z * 7.0)) * 0.5 + 0.5;
	float ice = smoothstep(0.62, 0.88, sin(p.x * 21.0 + p.y * 13.0 + sin(p.z * 17.0)) * 0.5 + 0.5);
	float lightning = smoothstep(0.88, 0.97, sin(p.x * 29.0 + sin(p.y * 13.0 + TIME * 4.0) * 2.0) * sin(p.z * 23.0 - TIME * 3.0));
	vec3 fire_col = vec3(0.95, 0.18, 0.025) * (0.55 + fire);
	vec3 ice_col = vec3(0.13, 0.72, 0.94) * (0.65 + ice);
	vec3 lightning_col = vec3(0.42, 0.62, 1.0);
	if (element_mode == 0) {
		ALBEDO = fire_col;
		EMISSION = fire_col * (0.3 + fire * 0.7);
		ROUGHNESS = 0.31;
	} else if (element_mode == 1) {
		ALBEDO = mix(ice_col, vec3(0.74, 0.95, 1.0), ice * 0.48);
		EMISSION = ice_col * 0.58;
		ROUGHNESS = 0.16;
	} else if (element_mode == 2) {
		ALBEDO = mix(vec3(0.08, 0.12, 0.26), lightning_col, lightning * 0.78);
		EMISSION = lightning_col * (0.25 + lightning * 3.2);
		ROUGHNESS = 0.22;
	} else {
		float dissolve = (p.y + 1.0) * 0.45 + (sin(p.x * 17.0 + p.z * 12.0) - 0.5) * 0.16;
		float edge = 1.0 - smoothstep(phase - 0.04, phase + 0.04, dissolve);
		if (dissolve < phase - 0.04) discard;
		ALBEDO = mix(vec3(0.055, 0.12, 0.20), vec3(0.08, 0.78, 1.0), edge);
		EMISSION = vec3(0.05, 0.72, 1.0) * edge * 2.2;
		ROUGHNESS = mix(0.62, 0.12, edge);
	}
}
