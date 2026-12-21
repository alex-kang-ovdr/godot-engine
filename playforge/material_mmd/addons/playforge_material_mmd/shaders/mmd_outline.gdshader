shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;

// World-space inverted-hull outline matching Blender SOLIDIFY / bmesh hull offset.
// outline_color is linear RGB to match Blender ShaderNodeEmission.

uniform float outline_width_m : hint_range(0.0, 0.02) = 0.0018;
uniform vec3 outline_color = vec3(0.09, 0.06, 0.08);
uniform bool use_vertex_mask = false;
uniform float mask_threshold : hint_range(0.0, 1.0) = 0.05;
uniform int debug_view_mode : hint_range(0, 3) = 0;

void vertex() {
	float w = use_vertex_mask ? COLOR.r : 1.0;
	if (w < mask_threshold || outline_width_m <= 0.0) {
		VERTEX += vec3(0.0);
	} else {
		vec3 n = NORMAL * inversesqrt(max(dot(NORMAL, NORMAL), 0.000001));
		VERTEX += n * (outline_width_m * w);
	}
}

void fragment() {
	if (debug_view_mode == 1 || debug_view_mode == 2 || debug_view_mode == 3 || outline_width_m <= 0.0) {
		discard;
	}
	ALBEDO = outline_color;
}
