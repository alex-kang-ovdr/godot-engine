#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_color;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_color;

layout(push_constant, std430) uniform Params {
	ivec2 size;
	float scale;
	float pad0;
} params;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.size.x || px.y >= params.size.y) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(params.size);
	vec4 c = textureLod(src_color, uv, 0.0);
	imageStore(dst_color, px, vec4(c.rgb * params.scale, c.a));
}
