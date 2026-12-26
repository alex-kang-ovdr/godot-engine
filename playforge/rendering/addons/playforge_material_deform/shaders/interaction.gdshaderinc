#ifndef MS_DEFORM_INTERACTION
#define MS_DEFORM_INTERACTION

#include "res://addons/playforge_material_deform/shaders/quality.gdshaderinc"
uniform bool deform_interaction_enabled = true;

uniform vec3 press_center;
uniform vec3 press_offset;
uniform bool pull_active = false;
uniform vec3 pull_center;
uniform float pull_radius = 0.031;
uniform float pull_limit = 0.072;
uniform vec3 pull_offsets[MSD_PULL_NODES];

// The material supplies pattern-space pressure distance and the model basis.
void msd_contact_vertex(vec3 bind_pos, vec3 relative, float hardness, mat3 world_to_mesh,
		inout vec3 position, out float tension) {
	tension = 0.0;
	if (deform_interaction_enabled && dot(press_offset, press_offset) > 0.0) {
		float r = length(relative) / 0.085;
		float dent = exp(-6.2 * r * r);
		float rim = 0.14 * exp(-26.0 * (r - 0.64) * (r - 0.64));
		float damp = mix(1.0, 0.15, smoothstep(0.35, 0.65, hardness));
		vec3 offset = press_offset * (dent - rim) * (1.0 - smoothstep(0.78, 1.0, r)) * damp;
		position += world_to_mesh * offset;
	}
	if (deform_interaction_enabled && pull_active && hardness < 0.5) {
		vec3 delta = bind_pos - pull_center;
		float ring = min(length(delta) * (float(MSD_PULL_NODES - 1) / pull_radius), float(MSD_PULL_NODES - 1));
		int i = min(int(ring), MSD_PULL_NODES - 2);
		vec3 drag = mix(pull_offsets[i], pull_offsets[i + 1], ring - float(i));
		tension = clamp(length(drag) / pull_limit, 0.0, 1.0);
		position += world_to_mesh * drag;
	}
}

void msd_contact_fragment(vec3 bind_pos, vec3 relative, vec3 dx, vec3 dy, vec3 position_view,
		mat3 world_to_view, float strain_value, float facet_bias,
		inout vec3 n, inout vec3 normal_tex, inout vec3 pigment) {
	if (deform_interaction_enabled && dot(press_offset, press_offset) > 0.0) {
		vec3 rel = relative;
		float r = length(rel) / 0.085;
		float dent = exp(-6.2 * r * r);
		float rim = 0.14 * exp(-26.0 * (r - 0.64) * (r - 0.64));
		float slope = (-12.4 * r * dent + 52.0 * (r - 0.64) * rim) * (1.0 - smoothstep(0.78, 1.0, r));
		vec3 view_push = world_to_view * press_offset;
		float amount = -dot(view_push, n) / 0.085;
		vec3 radial = dFdx(position_view) * dot(rel, dx) / max(dot(dx, dx), 1e-10)
			+ dFdy(position_view) * dot(rel, dy) / max(dot(dy, dy), 1e-10);
		radial -= n * dot(radial, n);
		n = normalize(n + radial / max(length(radial), 0.0001) * slope * amount);
		pigment *= 1.0 - 0.55 * max(amount, 0.0) * dent;
	}

	// Preserve a visible pinch on coarse meshes.
	if (deform_interaction_enabled && pull_active) {
		vec3 rel = bind_pos - pull_center;
		float r = length(rel) / pull_radius;
		float tension = clamp(length(pull_offsets[0]) / pull_limit, 0.0, 1.0);
		float pinch = (1.0 - smoothstep(0.0, 1.0, r)) * tension;
		float angle = atan(rel.y + rel.z * 0.42, rel.x + 0.00001);
		float pleat = cos(angle * 9.0 + r * 3.0);
		pigment *= 1.0 + pinch * (0.25 * pleat - 0.29);
		vec3 facet = normalize(cross(dFdx(position_view), dFdy(position_view)) + vec3(0.0, 0.0, facet_bias));
		n = normalize(mix(n, faceforward(facet, -n, facet), min(strain_value, pinch) * 0.7));
		normal_tex.xy += vec2(cos(angle), sin(angle)) * pinch * (0.40 + 0.14 * pleat);
	}
}

#endif
