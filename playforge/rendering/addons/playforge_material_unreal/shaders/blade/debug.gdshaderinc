// Included inside fragment() after coverage has been resolved.
if (debug_view_mode == 1) {
	EMISSION = ALBEDO;
	ALBEDO = vec3(0.0);
	SPECULAR = 0.0;
	METALLIC = 0.0;
	BACKLIGHT = vec3(0.0);
} else if (debug_view_mode >= 2) {
	ALBEDO = vec3(0.461);
	METALLIC = 0.0;
	EMISSION = vec3(0.0);
	BACKLIGHT = vec3(0.0);
	if (debug_view_mode == 2) {
		ROUGHNESS = 0.95;
		SPECULAR = 0.0;
	}
}
