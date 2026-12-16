shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform vec3 base_tint : source_color = vec3(0.12, 0.19, 0.29);
varying vec3 p;
float hash3(vec3 x) { x = fract(x * 0.1031); x += dot(x, x.yxz + 33.33); return fract((x.x + x.y) * x.z); }
void vertex() { p = VERTEX; }
void fragment() {
	vec3 cell = floor(p * 13.0);
	float n = hash3(cell);
	float dissolve = (p.y + 1.0) * 0.40 + (n - 0.5) * 0.20 + sin(TIME * 1.7 + cell.x) * 0.018;
	float edge = 1.0 - smoothstep(phase - 0.035, phase + 0.045, dissolve);
	if (dissolve < phase - 0.035) discard;
	float grid = max(max(step(0.91, fract(p.x * 13.0)), step(0.91, fract(p.y * 13.0))), step(0.91, fract(p.z * 13.0)));
	ALBEDO = mix(base_tint, vec3(0.04, 0.72, 0.94), edge);
	EMISSION = vec3(0.08, 0.75, 1.0) * (edge * 2.4 + grid * 0.28);
	ROUGHNESS = mix(0.72, 0.16, edge);
}
