shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;

// World-space inverted-hull outline matching Blender SOLIDIFY / bmesh hull offset.
// outline_color is linear RGB to match Blender ShaderNodeEmission.

uniform float outline_width_m : hint_range(0.0, 0.02) = 0.0018;
uniform vec3 outline_color = vec3(0.09, 0.06, 0.08);
uniform bool use_vertex_mask = false;
uniform float mask_threshold : hint_range(0.0, 1.0) = 0.05;
uniform int debug_view_mode : hint_range(0, 3) = 0;

uniform bool face_mouth_outline_suppress = false;
uniform vec3 face_pivot_local = vec3(0.0, 1.45, 0.0);
uniform vec3 face_ellipsoid_radii = vec3(0.09, 0.10, 0.07);
varying float v_outline_keep;

void vertex() {
	float w = use_vertex_mask ? COLOR.r : 1.0;
	float mouth_keep = 1.0;
	if (face_mouth_outline_suppress) {
		vec3 nc = (VERTEX - face_pivot_local) / max(face_ellipsoid_radii, vec3(0.005));
		float mx = 1.0 - smoothstep(0.22, 0.34, abs(nc.x));
		float my = smoothstep(-0.84, -0.76, nc.y) * (1.0 - smoothstep(-0.26, -0.16, nc.y));
		float mz = smoothstep(0.18, 0.35, nc.z);
		mouth_keep = 1.0 - (mx * my * mz);
	}
	v_outline_keep = mouth_keep;
	float eff_w = w * mouth_keep;
	if (w < mask_threshold || outline_width_m <= 0.0 || eff_w <= 0.001) {
		VERTEX += vec3(0.0);
	} else {
		vec3 n = NORMAL * inversesqrt(max(dot(NORMAL, NORMAL), 0.000001));
		VERTEX += n * (outline_width_m * eff_w);
	}
}

void fragment() {
	if (debug_view_mode == 1 || debug_view_mode == 2 || outline_width_m <= 0.0 || v_outline_keep < 0.25) {
		discard;
	}
	ALBEDO = outline_color;
}
