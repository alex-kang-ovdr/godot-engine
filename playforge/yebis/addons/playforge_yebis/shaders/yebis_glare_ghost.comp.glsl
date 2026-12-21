#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_mip;
layout(set = 0, binding = 1) uniform sampler2D src_streak;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2D dst_combined;

layout(push_constant, std430) uniform Params {
	ivec2 dst_size;
	int ghost_count;
	float ghost_intensity;
	float ghost_dispersal;
	float halo_intensity;
	float halo_radius;
	float chromatic_shift;
} params;

vec3 sample_chromatic(vec2 uv, vec2 dir, float shift) {
	if (uv.x <= 0.02 || uv.x >= 0.98 || uv.y <= 0.02 || uv.y >= 0.98) {
		return vec3(0.0);
	}
	float edge_fade = smoothstep(0.02, 0.14, uv.x) * smoothstep(0.02, 0.14, 1.0 - uv.x)
		* smoothstep(0.02, 0.14, uv.y) * smoothstep(0.02, 0.14, 1.0 - uv.y);
	vec3 res;
	res.r = textureLod(src_mip, clamp(uv + dir * shift, vec2(0.005), vec2(0.995)), 1.0).r;
	res.g = textureLod(src_mip, clamp(uv, vec2(0.005), vec2(0.995)), 1.0).g;
	res.b = textureLod(src_mip, clamp(uv - dir * shift, vec2(0.005), vec2(0.995)), 1.0).b;
	return res * edge_fade;
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.dst_size.x || px.y >= params.dst_size.y) {
		return;
	}

	vec2 uv = (vec2(px) + 0.5) / vec2(params.dst_size);
	vec2 flipped_uv = vec2(1.0) - uv;
	vec2 ghost_vec = (vec2(0.5) - flipped_uv) * params.ghost_dispersal;
	vec2 dir = normalize(ghost_vec + vec2(1e-5));
	float ca = params.chromatic_shift * 0.28;

	vec3 ghost_sum = vec3(0.0);
	if (params.ghost_intensity > 0.001 && params.ghost_count > 0) {
		int cnt = clamp(params.ghost_count, 1, 8);
		for (int i = 0; i < cnt; i++) {
			vec2 suv = flipped_uv + ghost_vec * float(i + 1) * 0.65;
			float d = length(vec2(0.5) - suv) / 0.7071;
			float falloff = pow(max(1.0 - d, 0.0), 7.5);
			vec3 tint = mix(vec3(0.65, 0.90, 1.20), vec3(1.18, 0.82, 0.65), float(i) / float(max(cnt - 1, 1)));
			vec3 s = sample_chromatic(suv, dir, ca);
			float peak = max(max(s.r, s.g), s.b);
			s *= smoothstep(0.35, 1.5, peak);
			ghost_sum += s * falloff * tint;
		}
		ghost_sum *= params.ghost_intensity * (0.45 / float(cnt));
	}

	vec3 halo_sum = vec3(0.0);
	if (params.halo_intensity > 0.001) {
		vec2 to_center = vec2(0.5) - flipped_uv;
		float dist_c = length(uv - 0.5);
		vec2 huv = flipped_uv + normalize(to_center + vec2(1e-5)) * params.halo_radius;
		float band = smoothstep(params.halo_radius - 0.12, params.halo_radius, dist_c)
			* (1.0 - smoothstep(params.halo_radius, params.halo_radius + 0.14, dist_c));
		vec3 hs = sample_chromatic(huv, dir, ca * 1.4);
		float hpeak = max(max(hs.r, hs.g), hs.b);
		halo_sum = hs * smoothstep(0.6, 2.0, hpeak) * band * params.halo_intensity * 0.22;
	}

	vec3 streak = textureLod(src_streak, uv, 0.0).rgb;
	imageStore(dst_combined, px, vec4(streak + ghost_sum + halo_sum, 1.0));
}
