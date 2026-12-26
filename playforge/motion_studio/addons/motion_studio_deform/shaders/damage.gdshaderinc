#ifndef MS_DEFORM_DAMAGE
#define MS_DEFORM_DAMAGE

#include "res://addons/motion_studio_deform/shaders/noise.gdshaderinc"

uniform int cut_count = 0;
uniform float closure[8];
uniform vec4 bounds[8]; // bind-space bounding spheres
uniform vec4 paths[72]; // 9 evenly spaced points per stroke, w = arc length

// Round impacts use a negative first arc length. Strokes have eight segments.
vec3 msd_dent(vec3 bind_pos, vec3 n) {
	float dent_disp = 0.0;
	for (int cut = 0; cut < cut_count; cut++) {
		if (bounds[cut].w <= 0.0) { continue; }
		vec3 delta = bind_pos - bounds[cut].xyz;
		if (dot(delta, delta) > bounds[cut].w * bounds[cut].w) { continue; }
		float strength = 1.0 - closure[cut];
		int first = cut * 9;
		float dist = 1.0;
		if (paths[first].w < 0.0) {
			dist = length(delta);
		} else {
			float nearest_squared = 0.01;
			for (int i = 0; i < 8; i++) {
				vec3 a = paths[first + i].xyz;
				vec3 ab = paths[first + i + 1].xyz - a;
				float t = clamp(dot(bind_pos - a, ab) / max(dot(ab, ab), 1e-10), 0.0, 1.0);
				nearest_squared = min(nearest_squared, dot(bind_pos - (a + t * ab), bind_pos - (a + t * ab)));
			}
			dist = sqrt(nearest_squared);
		}
		float bowl = exp(-dist * dist / (0.022 * 0.022));
		float ridge = exp(-pow((dist - 0.030) / 0.010, 2.0));
		dent_disp += (-0.0095 * bowl + 0.0030 * ridge) * strength;
	}
	float nl = length(n);
	vec3 n_loc = nl > 1e-5 ? (n / nl) : vec3(0.0, 0.0, 1.0);
	return n_loc * clamp(dent_disp, -0.014, 0.0045);
}

// Signed distance to the frayed edge. The material owns pattern projection and shading.
float msd_cut_lip(float arc, float total, float side, float repair, int cut, float nearest,
		out float s, out float width) {
	s = arc + float(cut) * 1.317;
	float u = arc / total;
	float taper = pow(max(4.0 * u * (1.0 - u), 0.0), 0.72);
	width = 0.5 * min(0.029, (total / 0.70) * 0.115) * taper * (1.0 - repair);
	float drift = msd_fiber_noise(s * 58.0) * 0.22;
	float fray = msd_fiber_noise(s * 119.0 + side * 4.0) * 0.27
		+ msd_fiber_noise(s * 383.0 + side * 9.0) * 0.16;
	float lip = width * (1.0 + drift * side + fray);
	float zip = smoothstep(0.0, 0.27, repair - 0.73 * (1.0 - abs(u * 2.0 - 1.0)));
	return sqrt(nearest) - lip + 0.021 * zip;
}

#endif
