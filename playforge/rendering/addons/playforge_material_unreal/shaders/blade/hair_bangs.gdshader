shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, depth_test_default, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float wisp_u_cutoff : hint_range(0.0, 1.0) = 0.50;
uniform float bangs_opacity : hint_range(0.25, 1.00) = 1.0;
// The NM texture already contains the opacity curve.
uniform float tip_softness : hint_range(0.0, 0.60) = 0.0;
uniform float show_stiff_map : hint_range(0.0, 1.0) = 0.0;
uniform vec4 alpha_curve_params = vec4(0.08, 0.90, 0.48, 0.50);
uniform float alpha_free_floor : hint_range(0.0, 0.95) = 0.12;
uniform float roughness_val : hint_range(0.15, 0.9) = 0.38;
uniform float specular_val : hint_range(0.0, 1.0) = 0.52;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.45;
uniform float rim_translucency : hint_range(0.0, 1.0) = 0.22;

float eval_alpha_curve(float t) {
	float fe = clamp(alpha_curve_params.x, 0.0, 0.92);
	float fs = clamp(alpha_curve_params.y, fe + 0.04, 1.0);
	float fl = clamp(alpha_free_floor, 0.0, 0.95);
	if (t <= fe) {
		return 1.0;
	}
	if (t >= fs) {
		return fl;
	}
	float u = (t - fe) / (fs - fe);
	float u_mid = clamp((alpha_curve_params.z - fe) / (fs - fe), 0.08, 0.92);
	float y_mid = clamp((alpha_curve_params.w - fl) / max(1.0 - fl, 0.01), 0.04, 0.96);
	float px = log(0.5) / log(u_mid);
	float s = pow(clamp(u, 0.0, 1.0), px);
	float h = clamp(1.0 - (3.0 * s * s - 2.0 * s * s * s), 0.0, 1.0);
	float py = log(y_mid) / log(0.5);
	return mix(fl, 1.0, pow(max(h, 0.0001), py));
}

uniform bool studio = true;
uniform bool eve;
uniform int debug_view_mode = 0;
void fragment() {
	float u = fract(UV.x);
	if (u >= wisp_u_cutoff) {
		discard;
	}
	vec4 tex = texture(albedo_tex, UV);
	float root_stiff = eval_alpha_curve(1.0 - clamp(COLOR.a, 0.0, 1.0));
	float tip_fac = 1.0 - root_stiff;
	float eff_soft = 1.0 + tip_fac * tip_softness * 0.85;
	float eff_op = bangs_opacity * mix(1.0, 1.0 - tip_softness * 0.32, tip_fac);
	float a = pow(clamp(tex.a, 0.0, 1.0), eff_soft) * eff_op;
	if (a <= 0.0) {
		discard;
	}
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.4);
	if (show_stiff_map > 0.5) {
		vec3 heat = mix(vec3(0.10, 0.62, 1.0), mix(vec3(0.18, 0.92, 0.62), vec3(1.0, 0.24, 0.20), smoothstep(0.45, 1.0, root_stiff)), smoothstep(0.0, 0.55, root_stiff));
		ALBEDO = heat;
		ALPHA = clamp(a * 1.15, 0.0, 1.0);
		ROUGHNESS = 0.6;
		METALLIC = 0.0;
		SPECULAR = 0.1;
		EMISSION = heat * 0.55;
	} else {
		ALBEDO = tex.rgb * tint.rgb;
		ALPHA = a;
		ROUGHNESS = roughness_val;
		METALLIC = 0.0;
		SPECULAR = specular_val;
		BACKLIGHT = backlight_col * backlight_strength;
		EMISSION = (tex.rgb * 0.45 + backlight_col * 0.55) * fresnel * rim_translucency * mix(1.0, 1.35, tip_fac);
	}
	if (studio && debug_view_mode == 0) {
		vec3 bounce = 0.24 * pow(clamp(ALBEDO, vec3(0.0), vec3(1.0)), vec3(1.1));
		vec3 scatter = bounce / (1.0 - bounce);
		EMISSION += scatter * (eve ? 0.42 : 0.30);
		BACKLIGHT += scatter * 0.015;
		ALBEDO *= eve ? 0.975 : 1.027;
	}
	#include "debug.gdshaderinc"
}
