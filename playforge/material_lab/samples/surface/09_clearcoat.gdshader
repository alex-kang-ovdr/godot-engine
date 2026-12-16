shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float flake = step(0.965, fract(sin(dot(floor(UV * 180.0), vec2(12.9898, 78.233))) * 43758.5453));
	float shimmer = flake * (0.25 + 0.75 * sin(TIME * 3.0 + UV.x * 45.0));
	ALBEDO = mix(vec3(0.12, 0.32, 0.57), vec3(0.82, 0.9, 1.0), shimmer * (0.2 + phase * 0.8));
	METALLIC = 0.52;
	ROUGHNESS = mix(0.38, 0.14, phase);
	CLEARCOAT = 0.65 + phase * 0.34;
	CLEARCOAT_ROUGHNESS = 0.16 - phase * 0.11;
	EMISSION = vec3(0.05, 0.12, 0.2) * shimmer * 0.2;
}
