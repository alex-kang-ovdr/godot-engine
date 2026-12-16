shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
varying vec3 p;
float hash21(vec2 x) { return fract(sin(dot(x, vec2(127.1, 311.7))) * 43758.5453); }
void vertex() { p = VERTEX; }
void fragment() {
	vec2 cell = floor(p.xz * 9.0 + vec2(floor(p.y * 5.0)));
	float shape = hash21(cell);
	float camo = floor(shape * 4.0);
	vec3 c0 = vec3(0.055, 0.10, 0.085);
	vec3 c1 = vec3(0.20, 0.27, 0.18);
	vec3 c2 = vec3(0.43, 0.40, 0.26);
	vec3 c3 = vec3(0.09, 0.17, 0.19);
	vec3 col = camo < 1.0 ? c0 : (camo < 2.0 ? c1 : (camo < 3.0 ? c2 : c3));
	float seam = max(step(0.92, fract(p.x * 9.0)), step(0.92, fract(p.z * 9.0)));
	float rubber = smoothstep(0.52, 0.82, sin(p.y * 38.0 + p.x * 12.0));
	float glow = smoothstep(0.94, 1.0, sin(TIME * 2.0 + p.y * 8.0)) * phase;
	ALBEDO = mix(col, vec3(0.025, 0.038, 0.04), rubber * 0.3);
	ROUGHNESS = mix(0.84, 0.29, rubber);
	METALLIC = 0.06;
	EMISSION = vec3(0.18, 0.75, 0.58) * (seam * phase * 0.25 + glow * 0.48);
}
