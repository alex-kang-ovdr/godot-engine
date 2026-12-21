#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_tex;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_tex;
layout(set = 0, binding = 2) uniform sampler2D extra_tex;

layout(push_constant, std430) uniform Params {
	ivec2 dst_size;
	int mode; // 0 = downsample, 1 = upsample+add(extra_tex), 2 = final_bloom_combine
	float radius;
	float weight_a;
	float weight_b;
	float pad0;
	float pad1;
} params;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.dst_size.x || px.y >= params.dst_size.y) {
		return;
	}

	vec2 uv = (vec2(px) + 0.5) / vec2(params.dst_size);
	vec2 texel = 1.0 / vec2(params.dst_size);

	if (params.mode == 0) {
		// Dual Kawase Downsample
		vec2 hp = texel * 0.5 * params.radius;
		vec3 sum = textureLod(src_tex, uv, 0.0).rgb * 4.0;
		sum += textureLod(src_tex, uv + vec2(-hp.x, -hp.y), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2( hp.x, -hp.y), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2(-hp.x,  hp.y), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2( hp.x,  hp.y), 0.0).rgb;
		imageStore(dst_tex, px, vec4(sum * 0.125, 1.0));
	} else if (params.mode == 1) {
		// Dual Kawase Upsample + Add lower mip
		vec2 hp = texel * 0.5 * params.radius;
		vec3 sum = textureLod(src_tex, uv + vec2(-hp.x * 2.0, 0.0), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2(-hp.x,  hp.y), 0.0).rgb * 2.0;
		sum += textureLod(src_tex, uv + vec2(0.0,  hp.y * 2.0), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2( hp.x,  hp.y), 0.0).rgb * 2.0;
		sum += textureLod(src_tex, uv + vec2( hp.x * 2.0, 0.0), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2( hp.x, -hp.y), 0.0).rgb * 2.0;
		sum += textureLod(src_tex, uv + vec2(0.0, -hp.y * 2.0), 0.0).rgb;
		sum += textureLod(src_tex, uv + vec2(-hp.x, -hp.y), 0.0).rgb * 2.0;
		vec3 up = sum * (1.0 / 12.0);
		vec3 base = textureLod(extra_tex, uv, 0.0).rgb;
		imageStore(dst_tex, px, vec4(base * params.weight_a + up * params.weight_b, 1.0));
	} else {
		// Combine Bloom + Streak + Ghost into glare_accum (passed via src_tex=bloom, extra_tex=streak+ghost)
		vec3 bloom = textureLod(src_tex, uv, 0.0).rgb * params.weight_a;
		vec3 fx = textureLod(extra_tex, uv, 0.0).rgb * params.weight_b;
		imageStore(dst_tex, px, vec4(bloom + fx, 1.0));
	}
}
