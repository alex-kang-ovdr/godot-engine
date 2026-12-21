shader_type spatial;
render_mode specular_disabled;
uniform vec4 tint : source_color = vec4(1.0);
uniform int style : hint_enum("Anime","Comic","Wash") = 0;
uniform sampler2D pattern : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 shadow_color : source_color;
uniform vec3 mid_color : source_color;
varying vec2 print_uv;
varying vec3 view_normal;

void vertex() {
	// MultiMesh pieces have non-uniform scale. Use the inverse transpose
	// explicitly so their lighting matches individually drawn ellipsoids.
	view_normal = normalize(transpose(inverse(mat3(MODELVIEW_MATRIX))) * NORMAL);
	// Scale each local projection by its mesh dimensions to keep the print attached.
	print_uv = VERTEX.xy * vec2(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz));
}

void fragment() {
	NORMAL = normalize(view_normal);
	ALBEDO = tint.rgb;
	if (style == 2) {
		float paper = texture(pattern, print_uv * 0.78).r;
		ALBEDO = mix(tint.rgb, vec3(1.0, 0.92, 0.8), 0.13) * (0.46 + paper * 1.08);
	} else if (style == 1) {
		float dots = texture(pattern, print_uv * 0.82).r;
		ALBEDO *= mix(0.54, 1.02, dots);
	}
}

void light() {
	float n = max(dot(normalize(NORMAL), normalize(LIGHT)), 0.0);
	vec3 tone = n < 0.31 ? shadow_color : (n < 0.68 ? mid_color : vec3(1.0));
	DIFFUSE_LIGHT += 0.63 * tone * LIGHT_COLOR * ATTENUATION / PI;
}
