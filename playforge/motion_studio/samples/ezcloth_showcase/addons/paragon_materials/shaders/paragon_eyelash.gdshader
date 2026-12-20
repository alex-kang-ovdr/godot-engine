shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_schlick_ggx;

// Ports UE4 Paragon M_EyelashMaster.

uniform sampler2D tex_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_tex_albedo = false;
uniform vec3 lash_color : source_color = vec3(0.06, 0.04, 0.03);
uniform float alpha_scissor : hint_range(0.05, 0.95) = 0.35;
uniform float uv_tile : hint_range(0.5, 32.0) = 1.0;
uniform bool alpha_from_rgb = false;
uniform int debug_view_mode = 0;

void fragment() {
	vec4 tex = use_tex_albedo ? texture(tex_albedo, UV * uv_tile) : vec4(lash_color, 1.0);
	float rgb_lum = clamp(dot(tex.rgb, vec3(0.333)), 0.0, 1.0);
	float alpha_m = use_tex_albedo ? (alpha_from_rgb ? rgb_lum : max(tex.a, rgb_lum)) : 1.0;
	if (alpha_m < alpha_scissor) {
		discard;
	}
	ALBEDO = use_tex_albedo ? tex.rgb * lash_color * 2.2 : lash_color;
	ALPHA = alpha_m;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;
	ROUGHNESS = 0.36;
	METALLIC = 0.0;
	SPECULAR = 0.45;
	AO_LIGHT_AFFECT = 0.0;

	if (debug_view_mode == 1) {
		EMISSION = clamp(ALBEDO, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 0.0;
	} else if (debug_view_mode == 2) {
		ALBEDO = vec3(0.461);
		ROUGHNESS = 0.95;
		SPECULAR = 0.0;
		EMISSION = vec3(0.0);
	} else if (debug_view_mode == 3) {
		ALBEDO = vec3(0.461);
		EMISSION = vec3(0.0);
	}
}
