shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float nv = max(dot(normalize(NORMAL), normalize(VIEW)), 0.0);
	float band = 0.5 + 0.5 * cos((1.0 - nv) * 24.0 + UV.y * 5.0 + TIME * 0.4);
	vec3 spectrum = 0.5 + 0.5 * cos(6.28318 * (band + vec3(0.0, 0.33, 0.67) + phase * 0.25));
	float edge = pow(1.0 - nv, 2.0);
	ALBEDO = mix(vec3(0.18, 0.24, 0.31), spectrum, 0.23 + phase * 0.42);
	METALLIC = 0.72;
	ROUGHNESS = 0.19;
	CLEARCOAT = 0.7;
	EMISSION = spectrum * edge * 0.3;
}
