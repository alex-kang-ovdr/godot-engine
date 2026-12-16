shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
float hash21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
void fragment() {
	vec2 uv = (SCREEN_UV - 0.5) * vec2(1.78, 1.0) + NORMAL.xy * 0.15;
	vec2 neb = uv * 4.5 + vec2(TIME * 0.018, -TIME * 0.012);
	float cloud = sin(neb.x * 2.0 + cos(neb.y * 2.6)) * cos(neb.y * 1.8 - sin(neb.x * 1.5)) * 0.5 + 0.5;
	vec3 col = mix(vec3(0.025, 0.018, 0.11), vec3(0.42, 0.08, 0.53), pow(cloud, 1.8));
	vec2 grid = uv * 42.0;
	float star = (1.0 - smoothstep(0.0, 0.08, length(fract(grid) - 0.5))) * step(0.88, hash21(floor(grid)));
	ALBEDO = vec3(0.018, 0.012, 0.055);
	EMISSION = col * (0.55 + phase * 0.55) + vec3(0.8, 0.92, 1.0) * star * 2.0;
	ROUGHNESS = 0.3;
}
