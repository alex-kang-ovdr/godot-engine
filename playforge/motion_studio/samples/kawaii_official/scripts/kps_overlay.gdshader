// 1:1 comparison of the Godot reconstruction (godot_tex, SubViewport through the per-example camera)
// against the UE reference capture (ue_tex, same camera / resolution / frame).
shader_type canvas_item;

uniform sampler2D godot_tex : filter_linear, source_color;
uniform sampler2D ue_tex : filter_linear, source_color;
uniform int mode = 2;          // 0 Godot, 1 UE, 2 Overlay, 3 Difference, 4 Wipe, 5 Edges
uniform float opacity : hint_range(0.0, 1.0) = 0.5;
uniform float wipe : hint_range(0.0, 1.0) = 0.5;
uniform float diff_gain = 3.0;
uniform vec2 texel = vec2(1.0 / 1600.0, 1.0 / 900.0);

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

float edge(sampler2D t, vec2 uv) {
	float l = luma(texture(t, uv - vec2(texel.x, 0.0)).rgb);
	float r = luma(texture(t, uv + vec2(texel.x, 0.0)).rgb);
	float d = luma(texture(t, uv - vec2(0.0, texel.y)).rgb);
	float u = luma(texture(t, uv + vec2(0.0, texel.y)).rgb);
	return clamp(length(vec2(r - l, u - d)) * 4.0, 0.0, 1.0);
}

void fragment() {
	vec3 g = texture(godot_tex, UV).rgb;
	vec3 u = texture(ue_tex, UV).rgb;
	vec3 c = g;
	if (mode == 1) {
		c = u;
	} else if (mode == 2) {
		c = mix(g, u, opacity);
	} else if (mode == 3) {
		c = clamp(abs(g - u) * diff_gain, 0.0, 1.0);
	} else if (mode == 4) {
		c = UV.x < wipe ? u : g;
		if (abs(UV.x - wipe) < texel.x * 1.5) {
			c = vec3(1.0, 0.8, 0.1);
		}
	} else if (mode == 5) {
		// UE edges in magenta, Godot edges in green over a dimmed Godot frame.
		float eu = edge(ue_tex, UV);
		float eg = edge(godot_tex, UV);
		c = g * 0.35 + vec3(eu, eg, eu);
	}
	COLOR = vec4(c, 1.0);
}
