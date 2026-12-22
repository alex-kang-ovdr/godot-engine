shader_type spatial;
render_mode ambient_light_disabled, diffuse_lambert, specular_disabled, cull_disabled, depth_draw_never, blend_mix;

// Alpha-blended decal / cutout parity shader matching Blender EEVEE Next ShaderToRGB toon graph.

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float diffuse_alpha : hint_range(0.0, 1.0) = 1.0;
uniform bool use_clip_tex = false;
uniform sampler2D clip_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.0;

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

uniform bool uv_check_enabled = false;
uniform float uv_check_scale : hint_range(4.0, 64.0) = 24.0;
uniform float uv_check_blend : hint_range(0.0, 1.0) = 0.85;
uniform int cel_tones : hint_range(2, 4) = 2;
uniform float cel_mid_pos : hint_range(0.10, 0.75) = 0.34;
uniform float cel_deep_dark : hint_range(0.40, 0.95) = 0.72;

uniform int diag_mode : hint_range(0, 7) = 0;
uniform int head_subrole = 0;
uniform vec3 face_pivot_local = vec3(0.0, 1.45, 0.0);
uniform vec3 face_ellipsoid_radii = vec3(0.09, 0.10, 0.07);
uniform vec4 face_region_anchors = vec4(0.06, -0.44, -0.165, -0.35);

varying vec3 v_local_pos;
varying vec4 v_face_region;
varying flat vec4 v_face_region_flat;

vec3 mmd_alpha_srgb_to_linear(vec3 c) {
	vec3 x = clamp(c, vec3(0.0), vec3(1.0));
	return mix(x / 12.92, pow((x + vec3(0.055)) / 1.055, vec3(2.4)), step(vec3(0.04045), x));
}

int mmd_alpha_classify_face_zone(vec3 local_pos) {
	if (head_subrole <= 0) {
		return 0;
	}
	vec3 rad = max(face_ellipsoid_radii, vec3(0.005));
	vec3 nc = (local_pos - face_pivot_local) / rad;
	float ax = abs(nc.x);
	float ny = nc.y;
	float nz = nc.z;
	bool in_head = (ax < 1.8 && ny > -1.5 && ny < 1.6 && abs(nz) < 1.8);
	if (head_subrole == 3) {
		return in_head ? 5 : 0;
	}
	if (head_subrole == 4) {
		return in_head ? 3 : 0;
	}
	if (head_subrole == 5) {
		if (!in_head) return 0;
		if (ax < 0.38 && ny < (face_region_anchors.x - 0.26)) {
			return ny < face_region_anchors.y ? 8 : 5;
		}
		return 5;
	}
	return 0;
}

vec3 mmd_alpha_face_zone_srgb(int zid) {
	if (zid == 3) return vec3(128.0, 255.0, 128.0) / 255.0;
	if (zid == 5) return vec3(128.0, 128.0, 0.0) / 255.0;
	if (zid == 8) return vec3(128.0, 128.0, 255.0) / 255.0;
	return vec3(0.0);
}

void vertex() {
	v_local_pos = VERTEX;
	v_face_region = CUSTOM0;
	v_face_region_flat = CUSTOM0;
}

vec3 mmd_alpha_uv_checker(vec2 uv, float scale) {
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

void fragment() {
	float a = texture(albedo_tex, UV).a * albedo_color.a * diffuse_alpha;
	if (use_clip_tex) {
		a = texture(clip_tex, UV).r;
	}
	if (diag_mode == 7) {
		if (head_subrole == 0 || mmd_alpha_classify_face_zone(v_local_pos) == 0 || a < 0.20) {
			discard;
		}
		ALBEDO = vec3(1.0);
		ALPHA = 1.0;
		ROUGHNESS = 1.0;
		METALLIC = 0.0;
		SPECULAR = 0.0;
	} else {
		if (alpha_scissor > 0.0 && a <= alpha_scissor) {
			discard;
		}
		ALBEDO = vec3(1.0);
		ALPHA = alpha_scissor > 0.0 ? 1.0 : a;
		ROUGHNESS = 1.0;
		METALLIC = 0.0;
		SPECULAR = 0.0;
	}
}

void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 key_view = normalize((VIEW_MATRIX * vec4(key_dir_world, 0.0)).xyz);
		if (dot(normalize(LIGHT), key_view) <= 0.95) {
			DIFFUSE_LIGHT += vec3(0.0);
		} else {
		vec3 n = normalize(NORMAL);
		vec3 v = normalize(VIEW);
		vec3 l_key = normalize(LIGHT);
		vec3 l_fill = normalize((VIEW_MATRIX * vec4(fill_dir_world, 0.0)).xyz);

		float atten = mix(1.0, ATTENUATION, shadow_receive_weight);
		vec3 e_key = (key_energy / 3.14159265) * key_color * max(dot(n, l_key), 0.0) * atten * key_enabled_weight;
		vec3 e_fill = (fill_energy / 3.14159265) * fill_color * max(dot(n, l_fill), 0.0) * key_enabled_weight;
		vec3 e_world = world_ambient_linear * world_ambient_scale * sky_enabled_weight;
		vec3 raw_light = e_key + e_fill + e_world;
		float bw = dot(raw_light, vec3(0.2126, 0.7152, 0.0722));
		float cel_fac = clamp((bw - ramp_lo) / max(ramp_hi - ramp_lo, 0.0001), 0.0, 1.0);

		vec3 base_col = texture(albedo_tex, UV).rgb * albedo_color.rgb;
		if (uv_check_enabled) {
			base_col = mix(base_col, mmd_alpha_uv_checker(UV, uv_check_scale), uv_check_blend);
		}
		vec3 sh_col = use_shadow_tex ? texture(shadow_tex, UV).rgb : (base_col * shadow_tint);
		vec3 cel_col;
		if (cel_tones <= 2) {
			cel_col = mix(sh_col, base_col, cel_fac);
		} else if (cel_tones == 3) {
			float deep_t = smoothstep(cel_mid_pos * ramp_lo - 0.02, cel_mid_pos * ramp_lo + 0.02, bw);
			vec3 sh_band = mix(sh_col * cel_deep_dark, sh_col, deep_t);
			cel_col = mix(sh_band, base_col, cel_fac);
		} else {
			float deep_t = smoothstep(cel_mid_pos * ramp_lo - 0.02, cel_mid_pos * ramp_lo + 0.02, bw);
			float hi_pos = min(0.95, ramp_hi + 0.24);
			float hi_t = smoothstep(hi_pos - 0.025, hi_pos + 0.025, bw);
			vec3 sh_band = mix(sh_col * cel_deep_dark, sh_col, deep_t);
			vec3 lit_band = mix(mix(sh_col, base_col, 0.74), base_col * 1.04, hi_t);
			cel_col = mix(sh_band, lit_band, cel_fac);
		}

		float facing_exp = rim_blend < 0.5 ? max(2.0 * rim_blend, 0.0001) : (0.5 / max(1.0 - rim_blend, 0.0001));
		float facing = 1.0 - pow(clamp(abs(dot(n, v)), 0.0, 1.0), facing_exp);
		float rim = clamp((facing - rim_lo) / max(rim_hi - rim_lo, 0.0001), 0.0, 1.0);

		vec3 em_col = use_emissive_tex ? (texture(emissive_tex, UV).rgb * emissive_strength) : vec3(0.0);
		vec3 final_col = cel_col + vec3(rim * rim_strength) + em_col;

		vec3 out_col = final_col;
		if (debug_view_mode == 1) {
			out_col = base_col;
		} else if (debug_view_mode == 2) {
			out_col = raw_light * 0.18;
		} else if (debug_view_mode == 3) {
			out_col = mix(vec3(0.65) * vec3(0.74, 0.70, 0.81), vec3(0.65), cel_fac) + vec3(rim * rim_strength);
		}
		if (diag_mode == 7) {
			out_col = mmd_alpha_srgb_to_linear(mmd_alpha_face_zone_srgb(mmd_alpha_classify_face_zone(v_local_pos)));
		}
		DIFFUSE_LIGHT += out_col;
		}
	}
}
