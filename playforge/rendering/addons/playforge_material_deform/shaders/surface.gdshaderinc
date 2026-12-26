#ifndef MS_DEFORM_SURFACE
#define MS_DEFORM_SURFACE

#include "res://addons/playforge_material_deform/shaders/quality.gdshaderinc"
uniform bool deform_surface_enabled = true;

// Packed triangle link: base vertex, triangle selector, two 8-bit barycentric weights.
// Callers choose the grid stride per LOD and the vertex attribute holding the links.
uniform int surface_lod = -1;
uniform vec3 surface_motion[MSD_SURFACE_CAPACITY];

vec3 msd_surface_delta(int link, int stride) {
	int k = link >> 17;
	int dir = 1;
	if ((link & 65536) != 0) {
		k += stride + 1;
		dir = -1;
	}
	vec2 w = vec2(float((link >> 8) & 255),float(link & 255)) / 255.0;
	return surface_motion[k] * (1.0-w.x-w.y)
		+ surface_motion[k+dir] * w.x + surface_motion[k+dir*stride] * w.y;
}

// Fragment stage. Only the change in geometric normal rotates the smooth normal.
vec3 msd_surface_normal(vec3 position_view, vec3 delta_view, vec3 n) {
	vec3 dx = dFdx(position_view), dy = dFdy(position_view);
	vec3 old_n = cross(dx-dFdx(delta_view),dy-dFdy(delta_view));
	vec3 new_n = cross(dx,dy);
	if (dot(old_n,old_n) > 1e-20 && dot(new_n,new_n) > 1e-20) {
		old_n = normalize(old_n);
		new_n = normalize(new_n);
		vec3 axis = cross(old_n,new_n);
		n = normalize(n + cross(axis,n) + cross(axis,cross(axis,n))/max(0.01,1.0+dot(old_n,new_n)));
	}
	return n;
}

#endif
