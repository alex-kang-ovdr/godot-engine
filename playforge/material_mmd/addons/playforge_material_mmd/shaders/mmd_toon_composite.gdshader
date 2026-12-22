shader_type canvas_item;
render_mode unshaded, blend_disabled;

// Fullscreen composite post-pass (Cartoon Guide Ch.01/05/10/13A/13C):
// 1) Character-only 33^3 Inverse ACES/AgX 3D LUT color restoration (masked by G > 0.5)
// 2) 1-sided 4-neighbor Part-ID overlap internal ink lines (drawn only on higher-ID side)
// 3) Debug region buffer view

uniform sampler2D scene : hint_screen_texture, filter_nearest, repeat_disable;
uniform sampler2D regions : filter_nearest, repeat_disable;
uniform sampler3D inverse_cube : filter_linear, repeat_disable;

uniform bool draw_lines = false;
uniform bool undo_tonemap = false;
uniform float inv_lut_strength : hint_range(0.0, 1.0) = 1.0;
uniform bool debug_regions = false;

uniform float radius_px : hint_range(1.0, 4.0) = 1.5;
uniform float threshold : hint_range(0.02, 0.5) = 0.10;
uniform float line_strength : hint_range(0.0, 1.0) = 0.88;
uniform vec3 ink_color = vec3(0.06, 0.04, 0.10);

float contrast_edge(vec2 center, vec2 uv) {
	vec2 neighbor = texture(regions, clamp(uv, vec2(0.0), vec2(1.0))).rg;
	// Draw ink strictly on the higher-ID side, never along the background.
	return (center.r - neighbor.r) * step(0.5, neighbor.g);
}

void fragment() {
	vec3 color = texture(scene, SCREEN_UV).rgb;
	vec3 data = texture(regions, SCREEN_UV).rgb;
	if (debug_regions) {
		if (data.g > 0.5) {
			float gray = data.r;
			color = mix(vec3(gray), vec3(0.18, 0.85, 0.92), data.b * 0.45);
		} else {
			color = vec3(0.08, 0.09, 0.11);
		}
	} else if (data.g > 0.5) {
		if (undo_tonemap && inv_lut_strength > 0.001) {
			float n = float(textureSize(inverse_cube, 0).x);
			vec3 uvw = (clamp(color, 0.0, 1.0) * (n - 1.0) + 0.5) / n;
			vec3 restored = texture(inverse_cube, uvw).rgb;
			color = mix(color, restored, inv_lut_strength);
		}
		if (draw_lines && line_strength > 0.001) {
			vec2 d = radius_px / vec2(max(textureSize(regions, 0), ivec2(1)));
			float dx = max(
				contrast_edge(data.rg, SCREEN_UV + vec2(d.x, 0.0)),
				contrast_edge(data.rg, SCREEN_UV - vec2(d.x, 0.0))
			);
			float dy = max(
				contrast_edge(data.rg, SCREEN_UV + vec2(0.0, d.y)),
				contrast_edge(data.rg, SCREEN_UV - vec2(0.0, d.y))
			);
			float edge = smoothstep(threshold, threshold + 0.03, max(dx, dy));
			color = mix(color, ink_color, edge * line_strength);
		}
	}
	COLOR = vec4(color, 1.0);
}
