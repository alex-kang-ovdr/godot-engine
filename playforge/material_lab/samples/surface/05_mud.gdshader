shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
varying vec3 p;
void vertex() { p = VERTEX; }
void fragment() {
	vec3 w = p * 4.2;
	float grain = sin(w.x * 2.3 + sin(w.z * 3.1)) * cos(w.y * 2.0 + w.z);
	float patch = smoothstep(-0.18, 0.24, grain + sin(p.x * 7.0 + p.y * 3.0) * 0.25 + phase * 0.3);
	float wet = smoothstep(0.64, 0.92, sin(p.x * 18.0 + p.z * 11.0 + TIME * 0.12) * 0.5 + 0.5) * patch;
	vec3 dry = vec3(0.23, 0.115, 0.055);
	ALBEDO = mix(vec3(0.40, 0.34, 0.25), dry, patch);
	ROUGHNESS = mix(0.88, 0.27, wet);
	METALLIC = 0.02;
	EMISSION = vec3(0.08, 0.095, 0.12) * wet * 0.12;
}
