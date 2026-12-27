#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_color;
layout(set = 0, binding = 1) uniform sampler2D src_depth;
layout(set = 0, binding = 2) uniform sampler2D src_velocity;
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image2D dst_color;

layout(std140, set = 0, binding = 4) uniform FrameMatrices {
	mat4 inv_proj;
	mat4 reprojection;
} frame_mats;

layout(push_constant, std430) uniform Params {
	ivec2 size;
	int samples;
	int use_velocity;
	float velocity_scale;
	float max_velocity;
	float luminance_mul;
	float pad0;
} params;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.size.x || px.y >= params.size.y) {
		return;
	}

	vec2 texel = 1.0 / vec2(params.size);
	vec2 uv = (vec2(px) + 0.5) * texel;
	vec4 center = textureLod(src_color, uv, 0.0);
	float depth = textureLod(src_depth, uv, 0.0).r;

	vec2 vel = vec2(0.0);
	if (params.use_velocity == 1) {
		// In Forward+, velocity texture can be empty for static/sky pixels, so combine with depth reprojection if near zero
		vec2 obj_vel = textureLod(src_velocity, uv, 0.0).xy;
		if (dot(obj_vel, obj_vel) > 1e-8) {
			vel = obj_vel;
		} else {
			vec4 curr_ndc = vec4(uv * 2.0 - 1.0, depth, 1.0);
			vec4 prev_ndc = frame_mats.reprojection * curr_ndc;
			vec2 prev_uv = (prev_ndc.xy / max(abs(prev_ndc.w), 1e-5)) * 0.5 + 0.5;
			vel = prev_uv - uv;
		}
	} else {
		vec4 curr_ndc = vec4(uv * 2.0 - 1.0, depth, 1.0);
		vec4 prev_ndc = frame_mats.reprojection * curr_ndc;
		vec2 prev_uv = (prev_ndc.xy / max(abs(prev_ndc.w), 1e-5)) * 0.5 + 0.5;
		vel = prev_uv - uv;
	}

	vel *= params.velocity_scale;
	float v_len = length(vel);
	float v_px = length(vel * vec2(params.size));
	if (v_px < 0.6 || params.samples <= 1) {
		imageStore(dst_color, px, vec4(center.rgb * params.luminance_mul, center.a));
		return;
	}

	if (v_len > params.max_velocity) {
		vel *= params.max_velocity / v_len;
	}

	// Conditional 4-way diagonal neighbor velocity search when center velocity isn't already saturated
	vec2 max_vel = vel;
	float max_len = length(vel);
	if (params.use_velocity == 1 && v_len < params.max_velocity * 0.55) {
		float search_px = 14.0;
		const vec2 dirs[4] = vec2[](
			vec2(0.707, 0.707), vec2(-0.707, 0.707), vec2(0.707, -0.707), vec2(-0.707, -0.707)
		);
		for (int d = 0; d < 4; d++) {
			vec2 suv = clamp(uv + dirs[d] * texel * search_px, vec2(0.001), vec2(0.999));
			vec2 nv = textureLod(src_velocity, suv, 0.0).xy * params.velocity_scale;
			float nl = length(nv);
			if (nl > max_len) {
				max_len = nl;
				max_vel = nv;
			}
		}
		if (max_len > params.max_velocity) {
			max_vel *= params.max_velocity / max_len;
		}
	}

	vec2 blur_vec = mix(vel, max_vel, 0.65);
	float blur_px = length(blur_vec * vec2(params.size));
	int count = clamp(int(ceil(blur_px * 0.7)), 4, clamp(params.samples, 4, 16));
	vec3 accum = vec3(0.0);
	float weight_sum = 0.0;

	// Interleaved gradient noise jitter to eliminate banding
	float jitter = fract(52.9829189 * fract(dot(vec2(px), vec2(0.06711056, 0.00583715)))) - 0.5;

	for (int i = 0; i < count; i++) {
		float t = (float(i) + 0.5 + jitter * 0.75) / float(count) - 0.5;
		vec2 suv = clamp(uv + blur_vec * t, vec2(0.001), vec2(0.999));
		vec3 s = textureLod(src_color, suv, 0.0).rgb * params.luminance_mul;
		float sd = textureLod(src_depth, suv, 0.0).r;
		float w = (sd >= depth - 0.003) ? 1.0 : 0.45;
		accum += s * w;
		weight_sum += w;
	}

	imageStore(dst_color, px, vec4(accum / max(weight_sum, 1e-4), center.a));
}
