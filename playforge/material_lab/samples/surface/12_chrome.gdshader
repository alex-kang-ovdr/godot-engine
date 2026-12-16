shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	vec3 r = reflect(-v, n);
	float ripple = sin(n.x * 12.0 + TIME * 1.2) * cos(n.y * 11.0 - TIME * 0.9) * (0.02 + phase * 0.06);
	float horizon = smoothstep(-0.7, 0.7, r.y + ripple);
	float box1 = pow(max(dot(r, normalize(vec3(-0.45, 0.7, 0.55))), 0.0), 18.0);
	float box2 = pow(max(dot(r, normalize(vec3(0.55, 0.2, 0.72))), 0.0), 32.0);
	ALBEDO = mix(vec3(0.12, 0.18, 0.29), vec3(0.72, 0.82, 0.95), horizon);
	METALLIC = 1.0;
	ROUGHNESS = 0.035 + phase * 0.08;
	EMISSION = vec3(0.9, 0.96, 1.0) * (box1 + box2) * 0.65;
}
