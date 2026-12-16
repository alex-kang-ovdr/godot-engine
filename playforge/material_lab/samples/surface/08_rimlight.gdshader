shader_type spatial;
render_mode diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform vec3 rim_color : source_color = vec3(0.15, 0.82, 1.0);
void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float rim = pow(1.0 - max(dot(n, v), 0.0), mix(2.8, 0.9, phase));
	float directional = 0.55 + 0.45 * max(dot(n, normalize(vec3(-0.4, 0.7, 0.5))), 0.0);
	float breathe = 0.82 + 0.18 * sin(TIME * 1.8);
	ALBEDO = vec3(0.16, 0.24, 0.34);
	EMISSION = rim_color * rim * directional * breathe * (0.55 + phase * 1.3);
	ROUGHNESS = 0.48;
}
