shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform vec3 glass_tint : source_color = vec3(0.35, 0.78, 0.91);
void fragment() {
	float f = pow(1.0 - max(dot(normalize(NORMAL), normalize(VIEW)), 0.0), 3.0);
	float caustic = 0.5 + 0.5 * sin(UV.x * 31.0 + sin(UV.y * 17.0 + TIME * 0.6));
	ALBEDO = glass_tint * (0.28 + f * 0.9);
	EMISSION = glass_tint * (f * 0.48 + caustic * phase * 0.22);
	ROUGHNESS = 0.07 + 0.12 * (1.0 - f);
	METALLIC = 0.18;
	ALPHA = 0.30 + f * 0.52;
}
