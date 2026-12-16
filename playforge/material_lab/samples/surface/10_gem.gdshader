shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	vec3 n = normalize(NORMAL);
	float facet = abs(sin(dot(n, normalize(vec3(0.8, 1.7, 2.4))) * 18.0));
	float fres = pow(1.0 - max(dot(n, normalize(VIEW)), 0.0), 2.0);
	float caustic = 0.5 + 0.5 * sin(UV.x * 22.0 + UV.y * 31.0 - TIME * 0.8);
	vec3 jewel = mix(vec3(0.10, 0.28, 0.85), vec3(0.76, 0.25, 0.92), facet);
	ALBEDO = jewel * (0.38 + 0.7 * facet);
	EMISSION = jewel * (fres * (0.45 + phase) + caustic * phase * 0.24);
	ROUGHNESS = 0.08;
	METALLIC = 0.14;
	ALPHA = 0.72 + fres * 0.24;
}
