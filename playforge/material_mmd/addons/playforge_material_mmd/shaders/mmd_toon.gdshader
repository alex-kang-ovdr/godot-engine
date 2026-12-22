shader_type spatial;
render_mode ambient_light_disabled, diffuse_lambert, specular_disabled, cull_disabled, depth_draw_opaque;

// Analytical Blender 4.3 EEVEE Next ShaderToRGB toon parity shader.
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

void fragment() {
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
			vec3 sh_col = use_shadow_tex ? texture(shadow_tex, UV).rgb : (base_col * shadow_tint);
			vec3 cel_col = mix(sh_col, base_col, cel_fac);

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
			DIFFUSE_LIGHT += out_col;
		}
	}
}
