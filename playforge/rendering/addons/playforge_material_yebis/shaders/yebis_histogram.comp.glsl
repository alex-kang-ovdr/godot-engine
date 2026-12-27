#version 450

layout(local_size_x = 16, local_size_y = 16, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_color;
layout(rg16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_local_luma;
layout(std430, set = 0, binding = 2) buffer HistogramSSBO {
	uint bins[64];
} hist_ssbo;

layout(push_constant, std430) uniform Params {
	ivec2 qtr_size;
	float min_ev;
	float max_ev;
	float center_weight;
	float luminance_mul;
	float pad0;
	float pad1;
} params;

shared uint local_bins[64];

void main() {
	uint lid = gl_LocalInvocationIndex;
	if (lid < 64u) {
		local_bins[lid] = 0u;
	}
	barrier();

	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x < params.qtr_size.x && px.y < params.qtr_size.y) {
		vec2 uv = (vec2(px) + 0.5) / vec2(params.qtr_size);
		vec3 col = textureLod(src_color, uv, 0.0).rgb * params.luminance_mul;
		float luma = max(dot(col, vec3(0.2126, 0.7152, 0.0722)), 1e-4);
		float ev = log2(luma);

		// Store log-luminance in quarter-res map for Local Exposure
		imageStore(dst_local_luma, px, vec4(ev, luma, 0.0, 0.0));

		float norm = clamp((ev - params.min_ev) / max(params.max_ev - params.min_ev, 0.1), 0.0, 1.0);
		uint bin_idx = min(uint(norm * 63.99), 63u);

		// Center-weighted metering
		vec2 d = (uv - 0.5) * 2.0;
		float w = mix(1.0, max(0.2, 1.0 - dot(d, d) * 0.75), params.center_weight);
		uint wt = max(1u, uint(w * 16.0));
		atomicAdd(local_bins[bin_idx], wt);
	}

	barrier();

	if (lid < 64u && local_bins[lid] > 0u) {
		atomicAdd(hist_ssbo.bins[lid], local_bins[lid]);
	}
}
