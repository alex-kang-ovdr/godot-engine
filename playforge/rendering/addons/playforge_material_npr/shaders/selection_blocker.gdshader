shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, fog_disabled;
// Draw after the opaque target. Green survives only in front of its depth.
void fragment() {
	ALBEDO = vec3(0.0,1.0,0.0);
	ALPHA = 1.0;
}
