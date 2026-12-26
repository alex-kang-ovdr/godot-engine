#ifndef MS_DEFORM_REGIONS
#define MS_DEFORM_REGIONS

#include "res://addons/playforge_material_deform/shaders/quality.gdshaderinc"
uniform bool deform_regions_enabled = true;

// Apply two mirrored, bind-space spherical fields and return their smooth weights.
// Displacements are mesh-local. Mirroring the displacement direction is up to the caller.
vec2 msd_regions(vec3 bind_pos, vec4 first_region, vec4 second_region,
		vec3 first_wave, vec3 second_wave, float seam_width,
		inout vec3 position, inout vec3 n, inout vec3 tangent, inout vec3 bitangent) {
	vec3 p = vec3(abs(bind_pos.x), bind_pos.yz);
	float first_size = max(first_region.w, 1e-6);
	float second_size = max(second_region.w, 1e-6);
	vec3 first = (p - first_region.xyz) / first_size;
	vec3 second = (p - second_region.xyz) / second_size;
	vec2 r = clamp(vec2(dot(first,first), dot(second,second)), 0.0, 1.0);
	vec2 mask = 1.0 - r*r*(3.0 - 2.0*r);
	float seam = clamp(p.x / max(seam_width, 1e-6), 0.0, 1.0);
	float side = seam*seam*(3.0 - 2.0*seam);
	position += (mask.x * first_wave + mask.y * second_wave) * side;
	// Apply the combined displacement gradient to both tangent directions.
	vec2 slope = -12.0 * r * (1.0-r) * side;
	vec3 gh = slope.x * first / first_size;
	vec3 gt = slope.y * second / second_size;
	vec2 edge = mask * (6.0*seam*(1.0-seam)/max(seam_width, 1e-6));
	gh.x = sign(bind_pos.x) * (gh.x + edge.x);
	gt.x = sign(bind_pos.x) * (gt.x + edge.y);
	// Transform the original smooth normal by the cofactor of the deformation.
	// Reconstructing it from skinned tangents changes lighting even on stationary vertices.
	if (dot(gh,gh) + dot(gt,gt) > 0.0 && dot(abs(first_wave)+abs(second_wave),vec3(1.0)) > 0.0) {
		float a = 1.0 + dot(gh, first_wave);
		float b = dot(gh, second_wave);
		float c = dot(gt, first_wave);
		float d = 1.0 + dot(gt, second_wave);
		vec2 projection = vec2(dot(first_wave,n), dot(second_wave,n));
		n = normalize(n * max(0.2,a*d-b*c)
			- gh * (d*projection.x-c*projection.y) - gt * (a*projection.y-b*projection.x));
		tangent = normalize(tangent + first_wave * dot(gh,tangent) + second_wave * dot(gt,tangent));
		bitangent = normalize(bitangent + first_wave * dot(gh,bitangent) + second_wave * dot(gt,bitangent));
	}
	return mask * side;
}

#endif
