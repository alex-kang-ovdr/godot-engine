#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_color;
layout(set = 0, binding = 1) uniform sampler2D src_coc;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2D dst_color;

layout(push_constant, std430) uniform Params {
	ivec2 size;
	int sample_count;
	int blade_count;
	float blade_curvature;
	float blade_rotation_rad;
	float anamorphic_squeeze;
	float cats_eye_strength;
	float onion_ring_strength;
	float longitudinal_ca;
	float highlight_boost;
	float luminance_mul;
} params;

const float GOLDEN_ANGLE = 2.39996323;
const float PI = 3.14159265;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= params.size.x || px.y >= params.size.y) {
		return;
	}

	vec2 fsize = vec2(params.size);
	vec2 texel = 1.0 / fsize;
	vec2 uv = (vec2(px) + 0.5) * texel;
	vec4 center = textureLod(src_color, uv, 0.0);
	center.rgb *= params.luminance_mul;
	vec2 center_coc_z = textureLod(src_coc, uv, 0.0).rg;
	float center_coc = center_coc_z.x * 0.5;
	float abs_center_coc = abs(center_coc);

	// Check coarse foreground bleed in half-res (equivalent to 12px full-res)
	float max_near = 0.0;
	for (int k = 0; k < 4; k++) {
		float ang = float(k) * 1.5707963 + 0.4;
		vec2 suv = clamp(uv + vec2(cos(ang), sin(ang)) * texel * 6.0, vec2(0.001), vec2(0.999));
		float sc = textureLod(src_coc, suv, 0.0).r * 0.5;
		if (sc < 0.0) {
			max_near = max(max_near, -sc);
		}
	}

	float blur_r = max(abs_center_coc, max_near * 0.85);
	float near_mask = smoothstep(0.45, 1.8, max_near * 0.85);
	if (blur_r < 0.45) {
		imageStore(dst_color, px, vec4(center.rgb, 0.0));
		return;
	}

	float aspect = fsize.x / max(fsize.y, 1.0);
	vec2 screen_rad = (uv - 0.5) * vec2(aspect, 1.0);
	float sector = (2.0 * PI) / float(max(params.blade_count, 3));

	vec3 accum = center.rgb * 0.12;
	vec3 weight_rgb = vec3(0.12);

	float jitter = fract(52.9829189 * fract(dot(vec2(px), vec2(0.06711056, 0.00583715))));
	int n = clamp(params.sample_count, 8, 48);
	float mip_bias = clamp(log2(max(blur_r * 0.35, 1.0)), 0.0, 1.5);

	for (int i = 0; i < n; i++) {
		float fi = float(i) + jitter * 0.4;
		float r_norm = sqrt((fi + 0.5) / float(n));
		float theta = fi * GOLDEN_ANGLE + params.blade_rotation_rad;

		// N-blade polygon with curvature blend
		float a = mod(theta - params.blade_rotation_rad, sector) - 0.5 * sector;
		float poly_r = cos(0.5 * sector) / max(cos(a), 0.12);
		float shape_r = mix(poly_r, 1.0, params.blade_curvature);

		vec2 dir = vec2(cos(theta), sin(theta)) * shape_r;
		dir.x /= max(params.anamorphic_squeeze, 0.35);

		// Cat's Eye mechanical vignetting near edges of frame
		float cats_eye_mask = 1.0;
		if (params.cats_eye_strength > 0.001) {
			vec2 shifted = dir * r_norm + screen_rad * params.cats_eye_strength * 1.15;
			cats_eye_mask = 1.0 - smoothstep(0.82, 1.18, length(shifted));
			if (cats_eye_mask < 0.02) {
				continue;
			}
		}

		// Onion ring modulation on outer bokeh disk
		float onion = 1.0 + params.onion_ring_strength * 0.48 * cos(r_norm * 20.0) * smoothstep(0.25, 0.9, r_norm);

		// Longitudinal CA shifts R/G/B slightly depending on near vs far CoC sign
		float ca_sign = (center_coc < 0.0) ? -1.0 : 1.0;
		float ca_amt = params.longitudinal_ca * 0.14 * ca_sign;
		vec2 off_g = dir * (r_norm * blur_r) * texel;
		vec2 off_r = off_g * (1.0 + ca_amt);
		vec2 off_b = off_g * (1.0 - ca_amt);

		vec2 uv_g = clamp(uv + off_g, vec2(0.001), vec2(0.999));
		float sc = textureLod(src_coc, uv_g, 0.0).r * 0.5;

		// Prevent background bleed onto in-focus foreground subjects while allowing near bokeh halo
		float sample_w = 1.0;
		if (sc >= 0.0) {
			if (abs_center_coc < 0.6) {
				sample_w = 0.0;
			} else if (center_coc >= 0.0) {
				sample_w = smoothstep(0.15, 0.7, sc) * smoothstep(-0.1, 0.5, sc - center_coc * 0.35 + 0.5);
			}
		} else {
			sample_w = smoothstep(0.18, 1.1, -sc);
		}

		vec3 col_s;
		if (params.longitudinal_ca > 0.005) {
			col_s.r = textureLod(src_color, clamp(uv + off_r, vec2(0.001), vec2(0.999)), mip_bias).r;
			col_s.g = textureLod(src_color, uv_g, mip_bias).g;
			col_s.b = textureLod(src_color, clamp(uv + off_b, vec2(0.001), vec2(0.999)), mip_bias).b;
		} else {
			col_s = textureLod(src_color, uv_g, mip_bias).rgb;
		}
		col_s *= params.luminance_mul;

		float luma = dot(col_s, vec3(0.2126, 0.7152, 0.0722));
		float boost = 1.0 + params.highlight_boost * smoothstep(1.1, 4.5, luma);
		float w = sample_w * cats_eye_mask * onion * boost;

		accum += col_s * w;
		weight_rgb += vec3(w);
	}

	vec3 bokeh_rgb = accum / max(weight_rgb, vec3(0.0001));
	float blend = smoothstep(0.45, 1.6, blur_r);
	vec3 final_rgb = mix(center.rgb, bokeh_rgb, blend);
	imageStore(dst_color, px, vec4(final_rgb, near_mask));
}
