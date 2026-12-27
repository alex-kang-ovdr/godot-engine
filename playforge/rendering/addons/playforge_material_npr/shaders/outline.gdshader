shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;

uniform float width_px : hint_range(0.0, 12.0) = 2.0;
uniform vec4 ink_color : source_color = vec4(0.025, 0.02, 0.04, 1.0);
uniform sampler2D outline_mask : hint_default_white, filter_linear;
uniform float distance_fade_start : hint_range(0.0, 500.0) = 40.0;
uniform float distance_fade_end : hint_range(0.01, 1000.0) = 120.0;
uniform bool use_smooth_normals = false;

varying float view_distance;
varying vec2 mesh_uv;
varying float mask_value;
varying float distance_fade;

void vertex() {
	mesh_uv = UV;
	mask_value = texture(outline_mask, UV).r;
	view_distance = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	distance_fade = 1.0 - smoothstep(distance_fade_start, max(distance_fade_end, distance_fade_start + 0.01), view_distance);
	// When enabled, expect a baked smooth normal in vertex COLOR (0..1 encoded).
	vec3 expand_normal = NORMAL;
	if (use_smooth_normals) expand_normal = COLOR.rgb * 2.0 - 1.0;
	vec4 clip_pos = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec3 safe_expand_normal = expand_normal * inversesqrt(max(dot(expand_normal, expand_normal), 0.000001));
	vec4 clip_offset = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX + safe_expand_normal * 0.01, 1.0);
	vec2 projected_direction = clip_offset.xy / max(clip_offset.w, 0.0001) - clip_pos.xy / max(clip_pos.w, 0.0001);
	vec2 ndc_direction = projected_direction * inversesqrt(max(dot(projected_direction, projected_direction), 0.000001));
	clip_pos.xy += ndc_direction * (2.0 * width_px * distance_fade / VIEWPORT_SIZE) * clip_pos.w;
	POSITION = clip_pos;
}

void fragment() {
	float mask_coverage = ink_color.a * mask_value * distance_fade;
	ALBEDO = ink_color.rgb;
	if (mask_coverage < 0.01) discard;
}
