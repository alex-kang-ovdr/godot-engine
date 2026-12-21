#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_color;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_half;

layout(push_constant, std430) uniform Params {
	ivec2 dst_size;
	float threshold;
	float soft_knee;
	float luminance_mul;
	float pad0;
	float pad1;
	float pad2;
} params;

float karis_weight(vec3 c) {
	float l = max(max(c.r, c.g), c.b);
	return 1.0 / (1.0 + l * 0.25);
}

vec3 extract_bright(vec3 c) {
	float br = max(max(c.r, c.g), c.b);
	float knee = max(params.threshold * params.soft_knee, 1e-4);
	float soft = clamp(br - params.threshold + knee, 0.0, 2.0 * knee);
	soft = (soft * soft) / (4.0 * knee);
	float contrib = max(soft, br - params.threshold) / max(br, 1e-4);
	return c * max(contrib, 0.0);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.dst_size.x || px.y >= params.dst_size.y) {
		return;
	}

	vec2 texel = 1.0 / vec2(params.dst_size * 2);
	vec2 uv = (vec2(px) + 0.5) / vec2(params.dst_size);

	// 13-tap Karis-averaged downsample to suppress specular fireflies
	vec3 a = textureLod(src_color, uv + texel * vec2(-2.0,  2.0), 0.0).rgb * params.luminance_mul;
	vec3 b = textureLod(src_color, uv + texel * vec2( 0.0,  2.0), 0.0).rgb * params.luminance_mul;
	vec3 c = textureLod(src_color, uv + texel * vec2( 2.0,  2.0), 0.0).rgb * params.luminance_mul;
	vec3 d = textureLod(src_color, uv + texel * vec2(-1.0,  1.0), 0.0).rgb * params.luminance_mul;
	vec3 e = textureLod(src_color, uv + texel * vec2( 1.0,  1.0), 0.0).rgb * params.luminance_mul;
	vec3 f = textureLod(src_color, uv + texel * vec2(-2.0,  0.0), 0.0).rgb * params.luminance_mul;
	vec3 g = textureLod(src_color, uv, 0.0).rgb * params.luminance_mul;
	vec3 h = textureLod(src_color, uv + texel * vec2( 2.0,  0.0), 0.0).rgb * params.luminance_mul;
	vec3 i = textureLod(src_color, uv + texel * vec2(-1.0, -1.0), 0.0).rgb * params.luminance_mul;
	vec3 j = textureLod(src_color, uv + texel * vec2( 1.0, -1.0), 0.0).rgb * params.luminance_mul;
	vec3 k = textureLod(src_color, uv + texel * vec2(-2.0, -2.0), 0.0).rgb * params.luminance_mul;
	vec3 l = textureLod(src_color, uv + texel * vec2( 0.0, -2.0), 0.0).rgb * params.luminance_mul;
	vec3 m = textureLod(src_color, uv + texel * vec2( 2.0, -2.0), 0.0).rgb * params.luminance_mul;

	vec3 g0 = (d + e + i + j) * 0.25;
	vec3 g1 = (a + b + f + g) * 0.25;
	vec3 g2 = (b + c + g + h) * 0.25;
	vec3 g3 = (f + g + k + l) * 0.25;
	vec3 g4 = (g + h + l + m) * 0.25;

	float w0 = karis_weight(g0) * 0.5;
	float w1 = karis_weight(g1) * 0.125;
	float w2 = karis_weight(g2) * 0.125;
	float w3 = karis_weight(g3) * 0.125;
	float w4 = karis_weight(g4) * 0.125;

	vec3 avg = (g0 * w0 + g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) / max(w0 + w1 + w2 + w3 + w4, 1e-4);
	vec3 bright = clamp(extract_bright(avg) * 0.36, vec3(0.0), vec3(14.0));
	imageStore(dst_half, px, vec4(bright, 1.0));
}
