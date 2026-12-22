shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;

// Dedicated Part-ID region buffer shader (Cartoon Guide Ch.01/05/13A).
// Writes semantic Part-ID (UV2.x) to R, valid mask 1.0 to G, and face weight (COLOR.g) to B.

uniform bool skip_surface = false;
uniform bool occluder = false;
uniform bool use_alpha_scissor = false;
uniform bool use_clip_tex = false;
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform sampler2D clip_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.5;

void fragment() {
	if (skip_surface) {
		discard;
	}
	if (use_alpha_scissor) {
		float a = use_clip_tex ? texture(clip_tex, UV).r : texture(albedo_tex, UV).a;
		if (a < alpha_scissor) {
			discard;
		}
	}
	// Encode display-space ID & face weight into linear so sRGB SubViewport stores exact values.
	float r = clamp(UV2.x, 0.0, 1.0);
	float b = clamp(COLOR.g, 0.0, 1.0);
	float enc_r = r <= 0.04045 ? r / 12.92 : pow((r + 0.055) / 1.055, 2.4);
	float enc_b = b <= 0.04045 ? b / 12.92 : pow((b + 0.055) / 1.055, 2.4);
	ALBEDO = occluder ? vec3(0.0) : vec3(enc_r, 1.0, enc_b);
}
