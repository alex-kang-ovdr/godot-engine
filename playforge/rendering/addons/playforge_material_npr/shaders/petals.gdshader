shader_type spatial;
render_mode cull_disabled, specular_disabled;
uniform sampler2D petals : source_color, filter_linear_mipmap;
uniform sampler2D cutout : filter_linear_mipmap;
uniform vec4 tint : source_color;
uniform bool toon;
void fragment() {
	ALBEDO = texture(petals, UV).rgb * tint.rgb;
	ALPHA = texture(cutout, UV).r;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	ROUGHNESS = 1.0;
}
void light() {
	float n = abs(dot(NORMAL, LIGHT));
	float shade = toon ? (n > 0.55 ? 0.8 : 0.36) : n;
	DIFFUSE_LIGHT += LIGHT_COLOR * (ATTENUATION * shade / PI);
}
