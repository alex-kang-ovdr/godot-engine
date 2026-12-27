shader_type spatial;
render_mode cull_disabled;
#include "res://addons/playforge_material_deform/shaders/surface.gdshaderinc"
varying vec3 delta_view;
void vertex() {
	// Arbitrary triangle IDs on the irregular 78-particle cage.
	ivec3 ids = ivec3(CUSTOM0.xyz);
	vec3 delta = surface_motion[ids.x] * UV.x + surface_motion[ids.y] * UV.y
		+ surface_motion[ids.z] * (1.0 - UV.x - UV.y);
	VERTEX += delta;
	delta_view = mat3(MODELVIEW_MATRIX) * delta;
}
void fragment() {
	NORMAL = msd_surface_normal(VERTEX,delta_view,NORMAL);
	ALBEDO = vec3(0.0666,0.2051,0.3613);
	ROUGHNESS = 0.58;
}
