#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_mip;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_streak;

layout(push_constant, std430) uniform Params {
	ivec2 dst_size;
	int star_rays;
	float star_angle_rad;
	float star_intensity;
	float star_length;
	float anamorphic_intensity;
	float anamorphic_stretch;
	vec4 anamorphic_tint;
} params;

vec3 sample_streak_dir(vec2 uv, vec2 texel, vec2 dir, float len_scale, int taps) {
	vec3 c0 = textureLod(src_mip, uv, 0.0).rgb;
	float peak0 = max(max(c0.r, c0.g), c0.b);
	c0 *= smoothstep(0.25, 1.4, peak0);
	vec3 acc = c0;
	float wsum = 1.0;

	const float decay = 0.904;
	float w = decay;
	float inv_taps = 1.0 / float(max(taps, 1));
	vec2 step_uv = dir * texel * len_scale;

	for (int i = 1; i <= taps; i++) {
		float dist = float(i) * inv_taps;
		float wt = w * (1.0 - dist * 0.25);
		vec2 off = step_uv * float(i);
		vec3 cp = textureLod(src_mip, clamp(uv + off, vec2(0.001), vec2(0.999)), 0.0).rgb;
		vec3 cn = textureLod(src_mip, clamp(uv - off, vec2(0.001), vec2(0.999)), 0.0).rgb;
		cp *= smoothstep(0.25, 1.4, max(max(cp.r, cp.g), cp.b));
		cn *= smoothstep(0.25, 1.4, max(max(cn.r, cn.g), cn.b));
		vec3 spec = mix(vec3(1.0), vec3(1.0 + 0.14 * sin(dist * 6.0), 1.0, 1.0 + 0.14 * cos(dist * 6.0)), 0.45);
		acc += (cp + cn) * wt * spec;
		wsum += 2.0 * wt;
		w *= decay;
	}
	return (acc / max(wsum, 1e-4)) * 3.4;
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.dst_size.x || px.y >= params.dst_size.y) {
		return;
	}

	vec2 texel = 1.0 / vec2(params.dst_size);
	vec2 uv = (vec2(px) + 0.5) * texel;
	vec3 total = vec3(0.0);

	// Horizontal Anamorphic Flare (symmetric 12-tap / 10-tap recurrence)
	if (params.anamorphic_intensity > 0.001) {
		int ana_taps = (params.star_intensity <= 0.001) ? 10 : 12;
		vec3 ana = sample_streak_dir(uv, texel, vec2(1.0, 0.0), params.anamorphic_stretch * 0.52, ana_taps);
		total += ana * params.anamorphic_tint.rgb * params.anamorphic_intensity * 1.15;
	}

	// Multi-directional Aperture Diffraction Star Streaks
	if (params.star_intensity > 0.001 && params.star_rays >= 2) {
		int axes = clamp(params.star_rays / 2, 1, 4);
		vec3 star_acc = vec3(0.0);
		for (int a = 0; a < axes; a++) {
			float ang = params.star_angle_rad + float(a) * (3.14159265 / float(axes));
			vec2 dir = vec2(cos(ang), sin(ang));
			star_acc += sample_streak_dir(uv, texel, dir, params.star_length * 0.68, 12);
		}
		total += (star_acc / float(axes)) * params.star_intensity * 1.15;
	}

	imageStore(dst_streak, px, vec4(total, 1.0));
}
