shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float nv = 1.0 - max(dot(normalize(NORMAL), normalize(VIEW)), 0.0);
	float film = nv * 1.8 + UV.y * 0.22 + phase * 0.18 + TIME * 0.035;
	vec3 rainbow = 0.5 + 0.5 * cos(6.28318 * (film + vec3(0.0, 0.33, 0.67)));
	float weave = 0.5 + 0.5 * sin(UV.x * 140.0) * sin(UV.y * 100.0);
	ALBEDO = mix(vec3(0.16, 0.20, 0.28), rainbow, 0.68 + phase * 0.28);
	ALBEDO *= 0.88 + 0.12 * weave;
	METALLIC = 0.82;
	ROUGHNESS = 0.12 + weave * 0.1;
	CLEARCOAT = 0.9;
	EMISSION = rainbow * pow(nv, 2.0) * 0.32;
}
