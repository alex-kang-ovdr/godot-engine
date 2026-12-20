shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, depth_test_default, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float wisp_u_cutoff : hint_range(0.0, 1.0) = 0.50;
uniform float bangs_opacity : hint_range(0.25, 1.00) = 0.80;
uniform float bangs_softness : hint_range(0.60, 2.00) = 1.12;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.38;
uniform float specular_val : hint_range(0.0, 1.0) = 0.52;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.45;
uniform float rim_translucency : hint_range(0.0, 1.0) = 0.22;

void fragment() {
	float u = fract(UV.x);
	if (u >= wisp_u_cutoff) {
		discard;
	}
	vec4 tex = texture(albedo_tex, UV);
	float a = pow(clamp(tex.a, 0.0, 1.0), bangs_softness) * bangs_opacity;
	if (a < 0.015) {
		discard;
	}
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.4);
	ALBEDO = tex.rgb * tint.rgb;
	ALPHA = a;
	ROUGHNESS = roughness_val;
	METALLIC = 0.0;
	SPECULAR = specular_val;
	BACKLIGHT = backlight_col * backlight_strength;
	EMISSION = (tex.rgb * 0.45 + backlight_col * 0.55) * fresnel * rim_translucency;
}
