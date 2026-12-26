#ifndef MS_DEFORM_WETNESS
#define MS_DEFORM_WETNESS

#include "res://addons/playforge_material_deform/shaders/quality.gdshaderinc"
uniform bool deform_wetness_enabled = true;

#include "res://addons/playforge_material_deform/shaders/noise.gdshaderinc"

uniform int wet_count = 0;
uniform vec4 wet_spots[MSD_WET_SPOTS];
uniform float wet_time = 0.0;

float msd_wet_mask(vec3 bind_pos, vec2 sheet) {
	float mottling = deform_quality == 0 ? 0.0 : msd_cells(sheet * 41.0) * 0.14 + msd_cells(sheet * 154.0) * 0.08;
	float wet = 0.0;
	for (int j = 0; j < wet_count; j++) {
		vec3 d = bind_pos - wet_spots[j].xyz;
		d.y = (d.y + 0.014) * 0.84;
		float r = length(d) * 9.0 + mottling;
		wet = max(wet, wet_spots[j].w * (1.0 - smoothstep(0.61, 1.16, r)));
	}
	return wet;
}

// xy: normal-map offset, z: bead coverage, w: specular glint.
vec4 msd_droplets(vec2 sheet, float wet, float pixel) {
	if (deform_quality < 2) { return vec4(0.0); }
	vec2 grid = sheet * vec2(92.0, 71.0);
	float column = msd_hash(floor(grid.x));
	grid.y += wet_time * step(0.65, column) * column * 1.45;
	float id = dot(floor(grid), vec2(1.0, 307.0));
	vec2 bead = fract(grid) - 0.5 + (vec2(msd_hash(id), msd_hash(id + 8.1)) - 0.5) * 0.48;
	float radius = 0.065 + msd_hash(id + 1.78) * 0.16;
	float aa = min(0.17, pixel * 69.0);
	float drop = (1.0 - smoothstep(radius - aa, radius + aa, length(bead)))
		* smoothstep(0.22, 0.7, msd_hash(id + 4.31)) * wet * (1.0 - smoothstep(0.0016, 0.004, pixel));
	float glint = pow(max(0.0, 1.0 - length(bead / radius - vec2(-0.32, 0.38))), 3.0);
	return vec4(0.32 * drop * bead / radius, drop, glint);
}

#endif
