shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform vec3 iris_color : source_color = vec3(0.08, 0.48, 0.74);
uniform int mode : hint_enum("Eye", "Mouth") = 0;
uniform float eye_radius = 0.46;
varying vec3 local_p;
void vertex() { local_p = VERTEX; }
void fragment() {
	// Eye details are centered on the sphere's local +Z-facing hemisphere.
	vec2 q = local_p.xy / max(eye_radius, 0.001);
	float r = length(q);
	if (mode == 0) {
		float iris = 1.0 - smoothstep(0.39, 0.45, r);
		float pupil = 1.0 - smoothstep(0.17, 0.20, r);
		float spokes = 0.5 + 0.5 * sin(atan(q.y, q.x) * 38.0 + sin(r * 35.0) + TIME * 0.35);
		float limbal = smoothstep(0.43, 0.46, r) * (1.0 - smoothstep(0.49, 0.52, r));
		float glint = pow(max(dot(normalize(NORMAL), normalize(VIEW)), 0.0), 48.0);
		vec3 col = mix(vec3(0.88, 0.79, 0.67), iris_color * (0.58 + 0.7 * spokes), iris);
		col = mix(col, vec3(0.012, 0.018, 0.025), pupil);
		ALBEDO = col;
		EMISSION = iris_color * spokes * iris * phase * 0.18 + vec3(1.0) * (glint * 0.65 + limbal * 0.08);
		ROUGHNESS = mix(0.44, 0.10, glint);
		CLEARCOAT = 0.85;
	} else {
		float mouth_shape = 1.0 - smoothstep(0.29, 0.35, length(vec2(q.x * 1.15, q.y * 1.7)));
		float opening = smoothstep(0.24, 0.28, mouth_shape) * step(abs(q.x), 0.58);
		float lip = (1.0 - smoothstep(0.24, 0.27, abs(q.y + 0.05 * cos(q.x * 5.0)))) * step(abs(q.x), 0.68);
		float teeth = opening * smoothstep(0.02, 0.08, q.y + 0.02);
		vec3 col = mix(vec3(0.74, 0.37, 0.34), vec3(0.16, 0.025, 0.035), opening);
		col = mix(col, vec3(0.95, 0.83, 0.68), teeth * 0.85);
		ALBEDO = mix(vec3(0.58, 0.28, 0.27), col, max(opening, lip * 0.45));
		EMISSION = vec3(0.16, 0.025, 0.035) * phase * opening * 0.2;
		ROUGHNESS = 0.48;
	}
}
