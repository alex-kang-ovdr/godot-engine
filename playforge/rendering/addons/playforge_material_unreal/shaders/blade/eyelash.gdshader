shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, depth_test_default, diffuse_burley, specular_schlick_ggx;

uniform vec4 albedo_col : source_color = vec4(0.014, 0.008, 0.007, 1.0);
uniform float lash_opacity : hint_range(0.15, 1.00) = 0.78;
uniform float lash_softness : hint_range(0.50, 2.20) = 1.25;
uniform float roughness_val : hint_range(0.15, 0.90) = 0.42;
uniform float specular_val : hint_range(0.0, 1.0) = 0.45;
uniform vec3 backlight_col : source_color = vec3(0.45, 0.25, 0.14);
uniform float backlight_strength : hint_range(0.0, 1.5) = 0.35;
uniform float rim_translucency : hint_range(0.0, 1.0) = 0.24;

uniform int debug_view_mode = 0;
void fragment() {
	// Verified GLB eyelash UVs run UV.y = 1.0 (eyelid root) -> 0.0 (lash tip).
	float tip_t = clamp(1.0 - UV.y, 0.0, 1.0);
	float root_fade = smoothstep(0.0, 0.14, tip_t);
	float tip_fade = pow(clamp(1.0 - smoothstep(0.28, 1.0, tip_t), 0.0, 1.0), lash_softness);
	float ndv = clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float edge_soft = mix(0.62, 1.0, ndv);
	float a = root_fade * mix(0.06, 1.0, tip_fade) * edge_soft * lash_opacity;
	if (a < 0.015) {
		discard;
	}
	float fresnel = pow(1.0 - ndv, 2.4);
	ALBEDO = albedo_col.rgb;
	ALPHA = a;
	ROUGHNESS = roughness_val;
	METALLIC = 0.0;
	SPECULAR = specular_val;
	BACKLIGHT = backlight_col * backlight_strength;
	EMISSION = (albedo_col.rgb * 0.35 + backlight_col * 0.65) * fresnel * rim_translucency;
	#include "debug.gdshaderinc"
}
