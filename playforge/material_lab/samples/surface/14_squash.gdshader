shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
varying vec3 local_p;
void vertex() {
	float beat = sin(TIME * 3.0 + phase * 6.28318);
	float amount = 0.08 + phase * 0.24;
	VERTEX.y *= 1.0 + beat * amount;
	VERTEX.xz *= 1.0 - beat * amount * 0.45;
	local_p = VERTEX;
}
void fragment() {
	float bands = 0.5 + 0.5 * sin(local_p.y * 22.0 + TIME * 2.0);
	ALBEDO = mix(vec3(0.18, 0.42, 0.82), vec3(0.36, 0.9, 0.68), bands * 0.32);
	EMISSION = vec3(0.06, 0.22, 0.38) * bands * phase;
	ROUGHNESS = 0.32;
}
