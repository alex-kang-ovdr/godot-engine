shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;

// Stage 2: M_AnimeOutline / MF_ToonOutline_Mobile PoC
// Distance-compensated inverted-hull outline with depth fade
uniform float ml_width_px : hint_range(0.5, 10.0) = 3.2;
uniform vec4 ml_ink_color : source_color = vec4(0.06, 0.04, 0.12, 1.0);
uniform vec4 ml_far_ink_color : source_color = vec4(0.24, 0.28, 0.42, 1.0);
uniform float ml_fade_start : hint_range(1.0, 40.0) = 4.0;
uniform float ml_fade_end : hint_range(2.0, 80.0) = 16.0;

varying float ml_dist_t;

void vertex() {
	vec3 ml_view_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float ml_dist = length(ml_view_pos);
	ml_dist_t = smoothstep(ml_fade_start, max(ml_fade_end, ml_fade_start + 0.1), ml_dist);

	vec4 ml_clip = PROJECTION_MATRIX * vec4(ml_view_pos, 1.0);
	vec3 ml_safe_n = normalize(NORMAL);
	vec4 ml_clip_off = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX + ml_safe_n * 0.01, 1.0);
	vec2 ml_proj_dir = ml_clip_off.xy / max(ml_clip_off.w, 0.0001) - ml_clip.xy / max(ml_clip.w, 0.0001);
	float ml_len = max(length(ml_proj_dir), 0.00001);
	vec2 ml_ndc_dir = ml_proj_dir / ml_len;

	float ml_px = ml_width_px * mix(1.0, 0.45, ml_dist_t);
	ml_clip.xy += ml_ndc_dir * (2.0 * ml_px / max(VIEWPORT_SIZE, vec2(1.0))) * ml_clip.w;
	POSITION = ml_clip;
}

void fragment() {
	ALBEDO = mix(ml_ink_color.rgb, ml_far_ink_color.rgb, ml_dist_t);
}
