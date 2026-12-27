uniform sampler2D base_map : source_color, hint_default_white, filter_linear_mipmap;
uniform vec3 base_color : source_color = vec3(1.0);

float hatch_tone(vec2 uv, vec3 normal) {
	vec3 paint = texture(base_map,uv).rgb * base_color;
	float reflectance = sqrt(dot(paint,vec3(0.2126,0.7152,0.0722)));
	float light = max(dot(normalize(normal),normalize(vec3(-0.5,0.65,0.58))),0.0);
	return reflectance * (0.34 + light * 0.76);
}
