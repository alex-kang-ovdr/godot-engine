#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_depth;
layout(rg16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_coc;

layout(std140, set = 0, binding = 2) uniform FrameMatrices {
	mat4 inv_proj;
	mat4 reprojection;
} frame_mats;

layout(push_constant, std430) uniform Params {
	ivec2 size;
	float focus_distance;
	float focal_length_mm;
	float f_stop;
	float sensor_width_mm;
	float max_blur_radius;
	float near_blur_scale;
	float far_blur_scale;
	float pad0;
	float pad1;
	float pad2;
} params;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.size.x || px.y >= params.size.y) {
		return;
	}

	vec2 uv = (vec2(px) + 0.5) / vec2(params.size);
	float depth = textureLod(src_depth, uv, 0.0).r;

	float linear_z = 10000.0;
	if (depth > 0.00001) {
		vec4 view_pos = frame_mats.inv_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
		linear_z = max(-(view_pos.z / max(abs(view_pos.w), 1e-5)), 0.05);
	}

	float f_m = params.focal_length_mm * 0.001;
	float aperture = f_m / max(params.f_stop, 0.5);
	float focus_d = max(params.focus_distance, f_m + 0.05);
	float coc_m = aperture * (linear_z - focus_d) / max(linear_z * (focus_d - f_m), 0.0001);
	float coc_px = (coc_m / max(params.sensor_width_mm * 0.001, 0.001)) * float(params.size.x) * 0.25;

	if (coc_px < 0.0) {
		coc_px = max(coc_px * params.near_blur_scale, -params.max_blur_radius);
	} else {
		coc_px = min(coc_px * params.far_blur_scale, params.max_blur_radius);
	}

	imageStore(dst_coc, px, vec4(coc_px, linear_z, 0.0, 0.0));
}
