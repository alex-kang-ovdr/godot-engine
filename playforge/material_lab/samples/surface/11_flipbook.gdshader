shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform int frame_set : hint_enum("9 Frames", "11 Frames", "16 Frames") = 0;
uniform float frames_per_second : hint_range(1.0, 24.0) = 8.0;
varying float face_mask;
void vertex() { face_mask = COLOR.r; }
void fragment() {
	int frames = frame_set == 0 ? 9 : (frame_set == 1 ? 11 : 16);
	int frame = int(floor(fract(TIME * frames_per_second / float(frames) + phase) * float(frames)));
	float enabled = step(0.5, face_mask);
	vec2 q = vec2(UV.x,1.0-UV.y);
	float left_eye = length((q - vec2(0.34, 0.68)) * vec2(1.0, 1.35));
	float right_eye = length((q - vec2(0.66, 0.68)) * vec2(1.0, 1.35));
	float blink = (frame % 5 == 0) ? 0.12 : 1.0;
	float eyes = (1.0 - smoothstep(0.045 * blink, 0.075 * blink, min(left_eye, right_eye))) * enabled;
	float expression = float(frame % 4);
	float mouth_y = 0.37 + (expression == 1.0 ? 0.045 : (expression == 2.0 ? -0.035 : 0.0));
	float mouth_width = expression == 3.0 ? 0.10 : 0.16;
	float curve = 0.018 * cos((q.x - 0.5) * 12.0) * (expression == 2.0 ? -1.0 : 1.0);
	float mouth = (1.0 - smoothstep(0.87, 1.0, length(vec2((q.x - 0.5) / mouth_width, (q.y - mouth_y - curve) * (expression == 3.0 ? 11.0 : 21.0))))) * enabled;
	float teeth = mouth * smoothstep(mouth_y + 0.015, mouth_y + 0.04, q.y);
	vec3 face = vec3(0.88, 0.78, 0.66);
	face = mix(face, vec3(0.018, 0.026, 0.04), eyes);
	face = mix(face, vec3(0.22, 0.035, 0.055), mouth);
	face = mix(face, vec3(0.98, 0.88, 0.72), teeth * 0.85);
	ALBEDO = face;
	EMISSION = vec3(0.12, 0.025, 0.035) * mouth * phase * 0.7;
	ROUGHNESS = 0.6;
}
