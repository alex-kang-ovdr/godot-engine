// Shared analytical Blender 4.3 EEVEE Next ShaderToRGB toon parity shader body
// plus optional Cartoon Guide features (all default OFF for exact Pass 3 parity).
// Linear uniforms (shadow_tint, key_color, fill_color, world_ambient_linear) intentionally omit source_color.

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform bool use_shadow_tex = false;
uniform sampler2D shadow_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 shadow_tint = vec3(0.74, 0.70, 0.81);
uniform bool use_emissive_tex = false;
uniform sampler2D emissive_tex : source_color, hint_default_black, filter_linear_mipmap, repeat_enable;
uniform float emissive_strength : hint_range(0.0, 4.0) = 0.85;

uniform vec3 key_dir_world = vec3(0.417574, 0.615661, 0.668265);
uniform float key_energy : hint_range(0.0, 12.0) = 3.0;
uniform vec3 key_color = vec3(1.0, 0.98, 0.95);
uniform vec3 fill_dir_world = vec3(-0.519837, 0.422618, -0.742404);
uniform float fill_energy : hint_range(0.0, 6.0) = 0.65;
uniform vec3 fill_color = vec3(0.82, 0.88, 1.0);
uniform vec3 world_ambient_linear = vec3(0.104, 0.1235, 0.156);
uniform float world_ambient_scale : hint_range(0.0, 2.0) = 0.86;

uniform float ramp_lo : hint_range(0.0, 1.0) = 0.44;
uniform float ramp_hi : hint_range(0.0, 1.0) = 0.49;
uniform float rim_blend : hint_range(0.0, 0.99) = 0.35;
uniform float rim_lo : hint_range(0.0, 1.0) = 0.77;
uniform float rim_hi : hint_range(0.0, 1.0) = 0.91;
uniform float rim_strength : hint_range(0.0, 1.0) = 0.14;
uniform float shadow_receive_weight : hint_range(0.0, 1.0) = 1.0;
uniform float key_enabled_weight : hint_range(0.0, 1.0) = 1.0;
uniform float sky_enabled_weight : hint_range(0.0, 1.0) = 1.0;
uniform int debug_view_mode : hint_range(0, 3) = 0;

uniform bool use_alpha_scissor = false;
uniform bool use_clip_tex = false;
uniform sampler2D clip_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.5;

// Semantic role flags
uniform bool is_face_surface = false;
uniform bool is_hair_surface = false;
uniform bool is_eye_or_detail = false;

// Face shading (Ch.03 & Ch.13B)
uniform int face_normal_mode : hint_range(0, 5) = 0; // 0=Raw, 1=Ellipsoid, 2=Spherical, 3=Cylindrical, 4=Head Forward +Z, 5=FaceRegions 10-Zone
uniform float face_normal_blend : hint_range(0.0, 1.0) = 0.0;
uniform bool face_weight_enabled = false;
uniform float face_weight_falloff : hint_range(0.2, 3.0) = 1.0;
uniform vec3 face_pivot_local = vec3(0.0, 1.45, 0.0);
uniform vec3 face_ellipsoid_radii = vec3(0.09, 0.10, 0.07);
uniform float face_pivot_back_offset : hint_range(0.0, 1.0) = 0.35;
uniform vec3 face_forward_local = vec3(0.0, 0.0, 1.0);
uniform float face_light_pitch_flatten : hint_range(0.0, 1.0) = 0.0;
uniform bool face_smoothstep_enabled = false;
uniform float face_ramp_lo : hint_range(0.0, 1.0) = 0.35;
uniform float face_ramp_hi : hint_range(0.0, 1.0) = 0.49;
uniform float face_mouth_lift : hint_range(0.0, 0.5) = 0.0;
uniform float face_sss_strength : hint_range(0.0, 0.6) = 0.0;
uniform vec3 face_sss_color = vec3(0.95, 0.42, 0.30);
uniform float face_shadow_receive_weight : hint_range(0.0, 1.0) = 1.0;

// UV Texel Checker (Ch.04)
uniform bool uv_check_enabled = false;
uniform float uv_check_scale : hint_range(4.0, 64.0) = 24.0;
uniform float uv_check_blend : hint_range(0.0, 1.0) = 0.85;

// Surface DF Ink Lines (Ch.06)
uniform bool df_ink_enabled = false;
uniform float df_ink_near : hint_range(0.05, 0.70) = 0.24;
uniform float df_ink_far : hint_range(0.05, 0.85) = 0.38;
uniform float df_ink_strength : hint_range(0.0, 1.0) = 0.85;
uniform vec3 df_ink_color = vec3(0.04, 0.03, 0.06);

// Cavity / Curvature AO (Ch.07)
uniform bool ao_enabled = false;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.50;
uniform bool ao_pre_ramp = true;

// Multi-tone Cel Ramp + Highlight/Shadow Protection (Ch.07/12/13)
uniform int cel_tones : hint_range(2, 4) = 2;
uniform float cel_mid_pos : hint_range(0.10, 0.75) = 0.34;
uniform float cel_deep_dark : hint_range(0.40, 0.95) = 0.72;
uniform float shadow_lift : hint_range(0.0, 0.40) = 0.0;
uniform bool highlight_guard = false;

// Screen-space Halftone (Ch.07 kiana-ink.gdshaderinc)
uniform int halftone_mode : hint_range(0, 3) = 0; // 0=OFF, 1=Dots, 2=Crosshatch, 3=Stripes
uniform float halftone_pitch_px : hint_range(4.0, 32.0) = 10.0;
uniform float halftone_strength : hint_range(0.0, 1.0) = 0.78;
uniform float halftone_lo : hint_range(0.0, 0.6) = 0.16;
uniform float halftone_hi : hint_range(0.2, 1.0) = 0.72;
uniform vec3 halftone_tint = vec3(0.16, 0.09, 0.25);

// Hair Ellipsoid Anisotropic Gloss Band (Ch.08)
uniform bool hair_gloss_enabled = false;
uniform int hair_gloss_mode : hint_range(0, 1) = 0; // 0=Head-Ellipsoid Unified, 1=Raw UV Bitangent
uniform float hair_gloss_strength : hint_range(0.0, 1.5) = 0.65;
uniform float hair_gloss_shift : hint_range(-0.6, 0.6) = -0.10;
uniform float hair_gloss_exp : hint_range(8.0, 180.0) = 68.0;
uniform bool hair_gloss_toon_step = true;
uniform vec3 hair_center_local = vec3(0.0, 1.50, 0.0);
uniform vec3 hair_up_local = vec3(0.0, 1.0, 0.0);

// Accent / Jewel Selective Emissive Mask (Ch.11)
uniform bool fx_glow_enabled = false;
uniform int fx_glow_mode : hint_range(0, 2) = 0; // 0=Blue-Violet B-G, 1=High-Chroma, 2=Warm Gold
uniform float fx_glow_strength : hint_range(0.0, 3.0) = 1.4;
uniform float fx_glow_thresh : hint_range(0.01, 0.45) = 0.05;

// Diagnostic Channel Visualizer (2=FaceWeight, 3=CavityAO, 4=SurfaceDF, 5=HairTangent, 6=FXMask, 7=FaceRegions 10-Zone)
uniform int diag_mode : hint_range(0, 7) = 0;
uniform int head_subrole = 0;
uniform vec4 face_region_anchors = vec4(0.06, -0.44, -0.165, -0.35);

varying vec3 v_local_pos;
varying vec3 v_face_pivot_normal_view;
varying vec3 v_vert_data;
varying vec2 v_region_df;
varying vec3 v_hair_strand_view;
varying float v_view_dist;
varying vec4 v_face_region;
varying flat vec4 v_face_region_flat;

vec3 mmd_srgb_to_linear(vec3 c) {
	vec3 x = clamp(c, vec3(0.0), vec3(1.0));
	return mix(x / 12.92, pow((x + vec3(0.055)) / 1.055, vec3(2.4)), step(vec3(0.04045), x));
}

int mmd_classify_face_zone(vec3 local_pos) {
	if (head_subrole <= 0) {
		return 0;
	}
	vec3 rad = max(face_ellipsoid_radii, vec3(0.005));
	vec3 nc = (local_pos - face_pivot_local) / rad;
	float nx = nc.x;
	float ny = nc.y;
	float nz = nc.z;
	float ax = abs(nx);
	float eye_ny = face_region_anchors.x;
	float mouth_ny = face_region_anchors.y;
	float nose_ny = face_region_anchors.z;
	float neck_cz = face_region_anchors.w;
	bool in_head = (ax < 1.8 && ny > -1.5 && ny < 1.6 && abs(nz) < 1.8);
	if (head_subrole == 3) {
		return in_head ? 5 : 0;
	}
	if (head_subrole == 4) {
		return in_head ? 3 : 0;
	}
	if (head_subrole == 5) {
		if (!in_head) {
			return 0;
		}
		if (ax < 0.38 && ny < (eye_ny - 0.26)) {
			return ny < mouth_ny ? 8 : 5;
		}
		return 5;
	}
	if (head_subrole == 2) {
		if (ny < -2.9 || ny > 0.25 || ax >= 2.4 || abs(nz) >= 2.2) {
			return 0;
		}
		float back_z_thresh = neck_cz - 0.08;
		int z_out = ny > -2.05 ? 3 : 4;
		if (ny > (-1.38 + 0.32 * ax) && nz >= back_z_thresh) {
			z_out = 5;
		}
		if (ax > 0.52) {
			if (ny < -1.10) {
				z_out = nx > 0.0 ? 7 : 6;
			} else {
				z_out = nx > 0.0 ? 1 : 2;
			}
		}
		if (nz < back_z_thresh && ax < 0.72) {
			z_out = ny > -1.85 ? 9 : 10;
		}
		return z_out;
	}
	if (head_subrole == 1) {
		float split_y = eye_ny - 0.14 - 0.10 * exp(-pow((ax - 0.36) / 0.24, 2.0));
		int fz_out = ny > split_y ? 3 : 4;
		if (ny < -0.86 && nz < 0.55) {
			fz_out = 5;
		}
		float nd_t = 1.0 - abs(ny - nose_ny) / 0.16;
		if (ny > (nose_ny - 0.12) && ny < (nose_ny + 0.16) && nx > (-0.075 * max(nd_t, 0.0)) && nx < 0.015) {
			fz_out = 2;
		}
		float mx_t = ax / 0.21;
		float lo_lip = mouth_ny - 0.08 * (1.0 - mx_t * mx_t);
		float hi_lip = mouth_ny + 0.065 * (1.0 - mx_t);
		if (ax < 0.21 && nz > 0.20 && ny > lo_lip && ny < hi_lip) {
			fz_out = ny < mouth_ny ? 8 : 5;
		}
		if (ax > 0.74 || nz < 0.16) {
			int side_col = nx > 0.0 ? 1 : 2;
			if (nx > 0.0 && ny > -0.72 && ny < -0.40 && nz > -0.08 && nz < 0.32) {
				side_col = 5;
			}
			fz_out = side_col;
		}
		if (nz < -0.18 && ax < 0.68) {
			fz_out = ny > -0.55 ? 9 : 10;
		}
		return fz_out;
	}
	return 0;
}

vec3 mmd_face_zone_srgb(int zid) {
	if (zid == 1) return vec3(255.0, 0.0, 128.0) / 255.0;
	if (zid == 2) return vec3(0.0, 0.0, 128.0) / 255.0;
	if (zid == 3) return vec3(128.0, 255.0, 128.0) / 255.0;
	if (zid == 4) return vec3(128.0, 255.0, 255.0) / 255.0;
	if (zid == 5) return vec3(128.0, 128.0, 0.0) / 255.0;
	if (zid == 6) return vec3(0.0, 0.0, 255.0) / 255.0;
	if (zid == 7) return vec3(255.0, 0.0, 255.0) / 255.0;
	if (zid == 8) return vec3(128.0, 128.0, 255.0) / 255.0;
	if (zid == 9) return vec3(128.0, 0.0, 128.0) / 255.0;
	if (zid == 10) return vec3(128.0, 0.0, 255.0) / 255.0;
	return vec3(0.0);
}

vec3 mmd_uv_checker(vec2 uv, float scale) {
	vec2 g = uv * scale;
	vec2 cell = floor(g);
	float checker = mod(cell.x + cell.y, 2.0);
	vec2 f = fract(g);
	vec2 fw = max(fwidth(g), vec2(0.002));
	vec2 edge = smoothstep(vec2(0.0), fw * 1.4, f) * smoothstep(vec2(0.0), fw * 1.4, 1.0 - f);
	float grid = 1.0 - min(edge.x, edge.y);
	vec2 quad = floor(fract(uv) * 2.0);
	vec3 tint = mix(vec3(0.20, 0.45, 0.85), vec3(0.22, 0.72, 0.56), quad.x);
	tint = mix(tint, mix(vec3(0.86, 0.55, 0.22), vec3(0.75, 0.30, 0.62), quad.x), quad.y);
	vec3 col = mix(vec3(0.14), tint, checker);
	return mix(col, vec3(0.95), grid * 0.75);
}

float mmd_halftone_ink(vec2 pixel, float shade, int mode, float pitch) {
	vec2 p = pixel / max(pitch, 2.0);
	vec2 q = vec2(p.x + p.y, p.x - p.y) * 0.70710678;
	vec2 stripe = abs(fract(q) - 0.5) * 2.0;
	float d = stripe.x;
	float limit = shade;
	if (mode == 2) {
		// Crosshatch
		d = min(stripe.x, stripe.y);
		limit = 1.0 - sqrt(max(1.0 - shade, 0.0));
	} else if (mode == 1) {
		// Circular dots
		vec2 xy = abs(fract(p) - 0.5);
		d = shade <= 0.5 ? length(xy) : -length(0.5 - xy);
		limit = shade <= 0.5 ? sqrt(max(shade / 3.14159265, 0.0)) : -sqrt(max((1.0 - shade) / 3.14159265, 0.0));
	}
	float aa = 0.5 / max(pitch, 2.0) * (mode == 1 ? 1.0 : 2.0);
	float ink = 1.0 - smoothstep(limit - aa, limit + aa, d);
	return shade <= 0.0 ? 0.0 : (shade >= 1.0 ? 1.0 : ink);
}

float mmd_compute_fx_mask(vec3 base_col, int mode, float thresh) {
	if (is_face_surface || is_hair_surface) {
		return 0.0;
	}
	if (mode == 0) {
		return smoothstep(thresh, thresh + 0.18, base_col.b - base_col.g);
	} else if (mode == 1) {
		float max_c = max(base_col.r, max(base_col.g, base_col.b));
		float min_c = min(base_col.r, min(base_col.g, base_col.b));
		return smoothstep(thresh + 0.12, thresh + 0.35, max_c - min_c) * smoothstep(0.10, 0.28, max_c);
	}
	float warm = base_col.r - base_col.b;
	return smoothstep(thresh + 0.10, thresh + 0.32, warm) * smoothstep(0.18, 0.38, base_col.g);
}

float mmd_sample_surface_df(vec2 uv) {
	vec2 ts = vec2(textureSize(albedo_tex, 0));
	vec2 px = vec2(1.0) / max(ts, vec2(16.0));
	vec3 c_r = texture(albedo_tex, uv + vec2(px.x, 0.0)).rgb;
	vec3 c_l = texture(albedo_tex, uv - vec2(px.x, 0.0)).rgb;
	vec3 c_u = texture(albedo_tex, uv + vec2(0.0, px.y)).rgb;
	vec3 c_d = texture(albedo_tex, uv - vec2(0.0, px.y)).rgb;
	float edge = length(c_r - c_l) + length(c_u - c_d);
	float tex_df = 1.0 - clamp(edge * 2.2, 0.0, 1.0);
	float geo_df = clamp(v_region_df.y, 0.0, 1.0);
	return min(geo_df, tex_df);
}

void vertex() {
	v_local_pos = VERTEX;
	v_vert_data = COLOR.rgb;
	v_region_df = UV2;
	v_face_region = CUSTOM0;
	v_face_region_flat = CUSTOM0;
	vec3 mv_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_view_dist = length(mv_pos);

	vec3 pn_local = NORMAL;
	if (face_normal_mode == 5 && CUSTOM0.a > 0.5 && !is_eye_or_detail) {
		vec3 fwd = normalize(face_forward_local);
		vec3 up_ref = abs(fwd.y) > 0.95 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
		vec3 right = normalize(cross(up_ref, fwd));
		vec3 up_o = cross(fwd, right);
		vec3 vdec = CUSTOM0.rgb * 2.0 - vec3(1.0);
		float is_side = abs(vdec.x);
		float is_lip_chin = max(0.0, (1.0 - abs(vdec.x)) * (1.0 - abs(vdec.y)));
		float front_z = mix(vdec.y, 0.28, is_side) + 0.70 * is_lip_chin;
		float up_y = vdec.z * mix(0.06, 0.45, is_lip_chin);
		vec3 raw_d = right * (vdec.x * 0.88) + up_o * up_y + fwd * front_z;
		vec3 n_zone = dot(raw_d, raw_d) > 1e-6 ? normalize(raw_d) : fwd;
		if (is_face_surface) {
			vec3 rad = max(face_ellipsoid_radii, vec3(0.005));
			vec3 pivot = face_pivot_local - fwd * (rad.z * face_pivot_back_offset);
			vec3 d = VERTEX - pivot;
			vec3 r2 = rad * rad * vec3(1.15 * 1.15, 1.15 * 1.15, 1.35 * 1.35);
			vec3 n_ell = normalize(d / max(r2, vec3(0.00001)));
			vec3 mixed_n = mix(n_ell, n_zone, 0.45);
			pn_local = dot(mixed_n, mixed_n) > 1e-6 ? normalize(mixed_n) : n_ell;
		} else {
			pn_local = n_zone;
		}
	} else if (is_face_surface && face_normal_mode > 0 && face_normal_mode < 5) {
		vec3 fwd = normalize(face_forward_local);
		vec3 rad = max(face_ellipsoid_radii, vec3(0.005));
		vec3 pivot = face_pivot_local - fwd * (rad.z * face_pivot_back_offset);
		vec3 d = VERTEX - pivot;
		if (face_normal_mode == 1) {
			vec3 r2 = rad * rad * vec3(1.15 * 1.15, 1.15 * 1.15, 1.35 * 1.35);
			pn_local = normalize(d / max(r2, vec3(0.00001)));
		} else if (face_normal_mode == 2) {
			pn_local = normalize(d);
		} else if (face_normal_mode == 3) {
			pn_local = normalize(vec3(d.x, d.y * 0.08, d.z));
		} else {
			pn_local = fwd;
		}
	}
	v_face_pivot_normal_view = normalize((MODELVIEW_MATRIX * vec4(pn_local, 0.0)).xyz);

	// Hair strand direction: Mode 0 = Head-Ellipsoid Unified, Mode 1 = Raw UV Bitangent
	vec3 up_l = normalize(length(hair_up_local) > 0.001 ? hair_up_local : vec3(0.0, 1.0, 0.0));
	vec3 strand_l;
	if (hair_gloss_mode == 0) {
		vec3 rel = VERTEX - hair_center_local;
		vec3 ell_n = rel / vec3(1.0, 1.15, 1.0);
		if (dot(ell_n, ell_n) < 1e-8) {
			ell_n = NORMAL;
		} else {
			ell_n = normalize(ell_n);
		}
		vec3 down = -up_l;
		vec3 proj = down - dot(down, ell_n) * ell_n;
		if (dot(proj, proj) < 1e-4) {
			proj = cross(ell_n, vec3(1.0, 0.0, 0.0));
			if (dot(proj, proj) < 1e-4) {
				proj = cross(ell_n, vec3(0.0, 0.0, 1.0));
			}
		}
		strand_l = normalize(proj);
	} else {
		if (dot(BINORMAL, BINORMAL) > 0.01) {
			strand_l = normalize(BINORMAL);
		} else {
			vec3 fallback = cross(NORMAL, up_l);
			strand_l = dot(fallback, fallback) > 1e-4 ? normalize(fallback) : up_l;
		}
	}
	v_hair_strand_view = normalize((MODELVIEW_MATRIX * vec4(strand_l, 0.0)).xyz);
}

void fragment() {
	if (diag_mode == 7 && (head_subrole == 0 || mmd_classify_face_zone(v_local_pos) == 0)) {
		discard;
	}
	if (use_alpha_scissor) {
		float a = use_clip_tex ? texture(clip_tex, UV).r : (texture(albedo_tex, UV).a * albedo_color.a);
		if (a < alpha_scissor) {
			discard;
		}
	}
	// Keep ALBEDO = 1 so DIFFUSE_LIGHT passes the exact toon+rim+emissive result verbatim.
	ALBEDO = vec3(1.0);
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 key_view = normalize((VIEW_MATRIX * vec4(key_dir_world, 0.0)).xyz);
		if (dot(normalize(LIGHT), key_view) > 0.95) {
			vec3 n_mesh = normalize(NORMAL);
			float fw_mask = (is_face_surface && face_weight_enabled) ? pow(clamp(v_vert_data.g, 0.0, 1.0), face_weight_falloff) : 1.0;
			float eff_nblend = face_normal_blend * fw_mask;
			bool use_vreg_neck = (!is_face_surface && face_normal_mode == 5 && !is_eye_or_detail && v_face_region.a > 0.5);
			bool use_face_pn = (is_face_surface && face_normal_mode > 0 && eff_nblend > 0.001);
			vec3 n_shade = (use_face_pn || (use_vreg_neck && face_normal_blend > 0.001))
				? normalize(mix(n_mesh, normalize(v_face_pivot_normal_view), use_face_pn ? eff_nblend : face_normal_blend))
				: n_mesh;
			vec3 v = normalize(VIEW);
			vec3 l_key = normalize(LIGHT);
			vec3 l_key_shade = l_key;
			if ((is_face_surface || use_vreg_neck) && face_light_pitch_flatten > 0.001) {
				vec3 kd_flat = key_dir_world;
				kd_flat.y *= (1.0 - face_light_pitch_flatten);
				l_key_shade = normalize((VIEW_MATRIX * vec4(normalize(kd_flat), 0.0)).xyz);
			}
			vec3 l_fill = normalize((VIEW_MATRIX * vec4(fill_dir_world, 0.0)).xyz);

			float atten_w = is_face_surface ? (shadow_receive_weight * face_shadow_receive_weight) : shadow_receive_weight;
			float atten = mix(1.0, ATTENUATION, atten_w);
			vec3 e_key = (key_energy / 3.14159265) * key_color * max(dot(n_shade, l_key_shade), 0.0) * atten * key_enabled_weight;
			vec3 e_fill = (fill_energy / 3.14159265) * fill_color * max(dot(n_shade, l_fill), 0.0) * key_enabled_weight;
			vec3 e_world = world_ambient_linear * world_ambient_scale * sky_enabled_weight;
			vec3 raw_light = e_key + e_fill + e_world;
			float bw = dot(raw_light, vec3(0.2126, 0.7152, 0.0722));
			if (use_vreg_neck) {
				vec3 vdec_n = v_face_region.rgb * 2.0 - vec3(1.0);
				float chin_band = max(0.0, -vdec_n.z) * max(0.0, 1.0 - abs(vdec_n.x)) * max(0.0, 1.0 - abs(vdec_n.y));
				bw -= 0.14 * chin_band;
			}
			if (is_face_surface && face_mouth_lift > 0.001) {
				vec3 nc = (v_local_pos - face_pivot_local) / max(face_ellipsoid_radii, vec3(0.005));
				vec3 md = (nc - vec3(0.0, -0.58, 0.62)) / vec3(0.36, 0.28, 0.55);
				float mouth_mask = exp(-dot(md, md) * 1.6) * smoothstep(0.15, 0.45, nc.z);
				bw += face_mouth_lift * mouth_mask;
			}

			// Pre-ramp Cavity AO shaping (Ch.07)
			float cavity_ao = clamp(v_vert_data.r, 0.08, 1.0);
			float bw_ramp = (ao_enabled && ao_pre_ramp)
				? clamp(bw - ao_strength * (1.0 - cavity_ao) * 0.65, 0.0, 1.0)
				: bw;

			float cel_fac;
			if (is_face_surface && face_smoothstep_enabled) {
				float fw = clamp(fwidth(bw_ramp) * 0.75, 0.0, 0.04);
				cel_fac = smoothstep(face_ramp_lo - fw, face_ramp_hi + fw, bw_ramp);
			} else {
				cel_fac = clamp((bw_ramp - ramp_lo) / max(ramp_hi - ramp_lo, 0.0001), 0.0, 1.0);
			}

			vec3 base_col = texture(albedo_tex, UV).rgb * albedo_color.rgb;
			if (uv_check_enabled) {
				base_col = mix(base_col, mmd_uv_checker(UV, uv_check_scale), uv_check_blend);
			}
			vec3 sh_col = use_shadow_tex ? texture(shadow_tex, UV).rgb : (base_col * shadow_tint);
			if (shadow_lift > 0.001) {
				vec3 lifted = max(sh_col, vec3(0.08) + base_col * 0.45);
				sh_col = mix(sh_col, lifted, shadow_lift);
			}

			// Multi-tone cel ramp (2 = exact existing Blender Parity)
			vec3 cel_col;
			if (cel_tones <= 2) {
				cel_col = mix(sh_col, base_col, cel_fac);
			} else if (cel_tones == 3) {
				float deep_t = smoothstep(cel_mid_pos * ramp_lo - 0.02, cel_mid_pos * ramp_lo + 0.02, bw_ramp);
				vec3 sh_band = mix(sh_col * cel_deep_dark, sh_col, deep_t);
				cel_col = mix(sh_band, base_col, cel_fac);
			} else {
				float deep_t = smoothstep(cel_mid_pos * ramp_lo - 0.02, cel_mid_pos * ramp_lo + 0.02, bw_ramp);
				float hi_pos = min(0.95, ramp_hi + 0.24);
				float hi_t = smoothstep(hi_pos - 0.025, hi_pos + 0.025, bw_ramp);
				vec3 sh_band = mix(sh_col * cel_deep_dark, sh_col, deep_t);
				vec3 lit_band = mix(mix(sh_col, base_col, 0.74), base_col * 1.04, hi_t);
				cel_col = mix(sh_band, lit_band, cel_fac);
			}

			// Post-ramp AO comparison mode (Ch.07)
			if (ao_enabled && !ao_pre_ramp) {
				cel_col *= mix(1.0, cavity_ao, ao_strength);
			}

			if (is_face_surface && face_sss_strength > 0.001) {
				float sss_band = 4.0 * cel_fac * (1.0 - cel_fac);
				cel_col += base_col * face_sss_color * (sss_band * face_sss_strength);
			}

			// Screen-space halftone shading (Ch.07, skips eyes/brows/mouth)
			if (halftone_mode > 0 && !is_eye_or_detail && halftone_strength > 0.001) {
				float shade = 1.0 - smoothstep(halftone_lo, max(halftone_hi, halftone_lo + 0.05), bw_ramp);
				float cov = mmd_halftone_ink(FRAGCOORD.xy, shade * 0.75, halftone_mode, halftone_pitch_px);
				cel_col = mix(cel_col, cel_col * halftone_tint, halftone_strength * cov);
			}

			float facing_exp = rim_blend < 0.5 ? max(2.0 * rim_blend, 0.0001) : (0.5 / max(1.0 - rim_blend, 0.0001));
			float facing = 1.0 - pow(clamp(abs(dot(n_mesh, v)), 0.0, 1.0), facing_exp);
			float rim = clamp((facing - rim_lo) / max(rim_hi - rim_lo, 0.0001), 0.0, 1.0);

			// Hair ellipsoid anisotropic gloss band (Ch.08)
			vec3 hair_spec = vec3(0.0);
			if (hair_gloss_enabled && is_hair_surface && hair_gloss_strength > 0.001) {
				vec3 h = normalize(v + l_key);
				vec3 t_dir = normalize(v_hair_strand_view);
				float jitter = (sin(UV.x * 130.0) * 0.5 + cos(UV.x * 210.0) * 0.5) * 0.04;
				vec3 t_shift = normalize(t_dir + n_mesh * (hair_gloss_shift + jitter));
				float tdoth = clamp(dot(t_shift, h), -1.0, 1.0);
				float sin_th = sqrt(max(1.0 - tdoth * tdoth, 0.0));
				float gloss = pow(sin_th, hair_gloss_exp);
				if (hair_gloss_toon_step) {
					gloss = smoothstep(0.28, 0.42, gloss);
				}
				float l_mask = smoothstep(-0.15, 0.35, dot(n_mesh, l_key)) * atten;
				vec3 spec_tint = mix(vec3(1.0, 0.96, 0.92), base_col + vec3(0.35), 0.35);
				hair_spec = spec_tint * (gloss * hair_gloss_strength * l_mask * 0.55);
			}

			// Surface DF Ink Lines (Ch.06)
			float df_val = 1.0;
			float df_cov = 0.0;
			if (df_ink_enabled && !is_eye_or_detail && df_ink_strength > 0.001) {
				df_val = mmd_sample_surface_df(UV);
				float dist_t = smoothstep(1.2, 6.0, v_view_dist);
				float thresh = mix(df_ink_near, df_ink_far, dist_t);
				float aa = clamp(0.5 * fwidth(df_val), 0.002, 0.45);
				float role_w = is_face_surface ? 0.25 : 1.0;
				df_cov = (1.0 - smoothstep(thresh - aa, thresh + aa, df_val)) * df_ink_strength * role_w;
			}

			vec3 em_col = use_emissive_tex ? (texture(emissive_tex, UV).rgb * emissive_strength) : vec3(0.0);
			float fx_m = 0.0;
			if (fx_glow_enabled && fx_glow_strength > 0.001) {
				fx_m = mmd_compute_fx_mask(base_col, fx_glow_mode, fx_glow_thresh);
				em_col += base_col * (fx_m * fx_glow_strength);
			}

			vec3 final_col = cel_col + vec3(rim * rim_strength) + hair_spec + em_col;
			if (df_cov > 0.001) {
				final_col = mix(final_col, df_ink_color, df_cov);
			}
			// Soft highlight clip protection (Ch.12)
			if (highlight_guard) {
				vec3 over = max(final_col - vec3(0.88), vec3(0.0));
				final_col = min(final_col, vec3(0.88)) + over / (vec3(1.0) + over * 2.4);
			}

			vec3 out_col = final_col;
			if (debug_view_mode == 1) {
				out_col = base_col;
			} else if (debug_view_mode == 2) {
				out_col = raw_light * 0.18;
			} else if (debug_view_mode == 3) {
				out_col = mix(vec3(0.65) * vec3(0.74, 0.70, 0.81), vec3(0.65), cel_fac) + vec3(rim * rim_strength);
			}

			// Diagnostic channel visualizer overrides
			if (diag_mode == 2) {
				float fw_vis = is_face_surface ? clamp(v_vert_data.g, 0.0, 1.0) : 0.0;
				out_col = mix(vec3(0.08, 0.09, 0.12), vec3(0.18, 0.90, 0.72), fw_vis);
			} else if (diag_mode == 3) {
				out_col = vec3(cavity_ao);
			} else if (diag_mode == 4) {
				float dvis = mmd_sample_surface_df(UV);
				out_col = vec3(dvis);
			} else if (diag_mode == 5) {
				vec3 tvis = normalize(v_hair_strand_view) * 0.5 + 0.5;
				out_col = is_hair_surface ? tvis : (vec3(0.10) * base_col);
			} else if (diag_mode == 6) {
				float mvis = mmd_compute_fx_mask(base_col, fx_glow_mode, fx_glow_thresh);
				out_col = vec3(mvis);
			} else if (diag_mode == 7) {
				int zid = mmd_classify_face_zone(v_local_pos);
				out_col = mmd_srgb_to_linear(mmd_face_zone_srgb(zid));
			}

			DIFFUSE_LIGHT += out_col;
		}
	}
}
