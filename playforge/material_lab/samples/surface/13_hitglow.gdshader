shader_type spatial;
render_mode diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float flash = max(phase, exp(-fract(TIME * 0.38) * 13.0) * step(0.94, fract(TIME * 0.38)));
	float edge = pow(1.0 - max(dot(normalize(NORMAL), normalize(VIEW)), 0.0), 2.6);
	float fringe = 0.5 + 0.5 * sin(UV.x * 65.0 + UV.y * 28.0 + TIME * 5.0);
	vec3 team = mix(vec3(1.0, 0.15, 0.08), vec3(0.12, 0.52, 1.0), step(0.5, phase));
	ALBEDO = mix(vec3(0.21, 0.25, 0.32), team, flash * 0.82);
	EMISSION = team * (flash * 1.8 + edge * phase * (0.6 + fringe * 0.6));
	ROUGHNESS = 0.35;
}
