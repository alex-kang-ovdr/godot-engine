shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;

// Inverted-hull silhouette outline:
// - Default (screen_space_mode = false): world-space offset matching Blender SOLIDIFY / bmesh parity.
// - Screen-space mode (Cartoon Guide Ch.02/09): pixel-width Jacobian projection + distance fade + face scale.
// outline_color & outline_far_color are linear RGB to match Blender ShaderNodeEmission.

uniform float outline_width_m : hint_range(0.0, 0.02) = 0.0018;
uniform vec3 outline_color = vec3(0.09, 0.06, 0.08);
uniform bool use_vertex_mask = false;
uniform float mask_threshold : hint_range(0.0, 1.0) = 0.05;
uniform int debug_view_mode : hint_range(0, 3) = 0;

uniform bool face_mouth_outline_suppress = false;
uniform vec3 face_pivot_local = vec3(0.0, 1.45, 0.0);
uniform vec3 face_ellipsoid_radii = vec3(0.09, 0.10, 0.07);

uniform bool screen_space_mode = false;
uniform float outline_width_px : hint_range(0.0, 12.0) = 2.4;
uniform float outline_dist_near : hint_range(0.2, 20.0) = 1.0;
uniform float outline_dist_far : hint_range(0.5, 40.0) = 6.0;
uniform float outline_far_scale : hint_range(0.1, 1.0) = 0.45;
uniform vec3 outline_far_color = vec3(0.22, 0.25, 0.36);
uniform float outline_far_color_blend : hint_range(0.0, 1.0) = 0.0;
uniform bool is_face_surface = false;
uniform float outline_face_scale : hint_range(0.0, 1.5) = 1.0;

varying float v_outline_keep;
varying float v_dist_t;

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
	float face_w = is_face_surface ? outline_face_scale : 1.0;
	v_outline_keep = mouth_keep * (w < mask_threshold ? 0.0 : 1.0) * (face_w <= 0.001 ? 0.0 : 1.0);
	float eff_w = w * mouth_keep * face_w;

	vec3 n = NORMAL * inversesqrt(max(dot(NORMAL, NORMAL), 0.000001));
	vec3 mv_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float dist = length(mv_pos);
	v_dist_t = smoothstep(outline_dist_near, max(outline_dist_far, outline_dist_near + 0.1), dist);

	if (screen_space_mode) {
		vec4 clip = PROJECTION_MATRIX * vec4(mv_pos, 1.0);
		if (w >= mask_threshold && outline_width_px > 0.0 && eff_w > 0.001) {
			vec3 view_n = MODELVIEW_NORMAL_MATRIX * n;
			vec4 delta = PROJECTION_MATRIX * vec4(view_n, 0.0);
			vec2 vp = max(VIEWPORT_SIZE, vec2(1.0));
			vec2 projected = (delta.xy * clip.w - clip.xy * delta.w) * vp;
			float plen_sq = dot(projected, projected);
			if (plen_sq > 1e-12) {
				vec2 dir_px = projected * inversesqrt(plen_sq);
				float width = outline_width_px * mix(1.0, outline_far_scale, v_dist_t) * eff_w;
				clip.xy += dir_px * (2.0 * width / vp) * clip.w;
			}
		}
		POSITION = clip;
	} else {
		vec3 v_out = VERTEX;
		if (w >= mask_threshold && outline_width_m > 0.0 && eff_w > 0.001) {
			v_out += n * (outline_width_m * eff_w);
		}
		POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(v_out, 1.0);
	}
}

void fragment() {
	if (debug_view_mode == 1 || debug_view_mode == 2 || (!screen_space_mode && outline_width_m <= 0.0) || (screen_space_mode && outline_width_px <= 0.0) || v_outline_keep < 0.25) {
		discard;
	}
	ALBEDO = mix(outline_color, outline_far_color, v_dist_t * outline_far_color_blend);
}
