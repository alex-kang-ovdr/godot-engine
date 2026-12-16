shader_type spatial;
render_mode diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform vec3 accent : source_color = vec3(0.2, 0.9, 0.76);
void fragment() {
	float wave = 0.5 + 0.5 * sin(TIME * 4.0 + UV.y * 18.0 + phase * 6.28318);
	float pulse = smoothstep(0.56, 0.98, wave);
	float ring = 1.0 - smoothstep(0.0, 0.035, abs(fract(UV.y * 5.0 - TIME * 0.24) - 0.5));
	ALBEDO = mix(vec3(0.11, 0.18, 0.27), accent, pulse * 0.35);
	EMISSION = accent * (pulse * (0.2 + phase * 2.1) + ring * 0.34);
	ROUGHNESS = 0.42;
}
