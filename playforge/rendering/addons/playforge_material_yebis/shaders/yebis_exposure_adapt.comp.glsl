#version 450

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(std430, set = 0, binding = 0) buffer HistogramSSBO {
	uint bins[64];
} hist_ssbo;

layout(std430, set = 0, binding = 1) buffer ExposureStateSSBO {
	vec4 state; // x = adapted_exposure, y = avg_ev, z = target_exposure, w = initialized
} exp_ssbo;

layout(push_constant, std430) uniform Params {
	float min_ev;
	float max_ev;
	float low_percentile;
	float high_percentile;
	float compensation_ev;
	float key_value;
	float speed_up;
	float speed_down;
	float delta_time;
	int auto_exposure_enabled;
	int camera_cut;
	float pad0;
} params;

shared uint s_counts[64];

void main() {
	uint tid = gl_LocalInvocationIndex;
	s_counts[tid] = hist_ssbo.bins[tid];
	hist_ssbo.bins[tid] = 0u;
	barrier();

	if (tid != 0u) {
		return;
	}

	if (params.auto_exposure_enabled == 0) {
		float manual_exp = exp2(params.compensation_ev);
		exp_ssbo.state = vec4(manual_exp, 0.0, manual_exp, 1.0);
		return;
	}

	uint total = 0u;
	for (int i = 0; i < 64; i++) {
		total += s_counts[i];
	}
	if (total == 0u) {
		exp_ssbo.state = vec4(1.0, 0.0, 1.0, 1.0);
		return;
	}

	float low_cut = float(total) * clamp(params.low_percentile, 0.0, 0.45);
	float high_cut = float(total) * clamp(params.high_percentile, 0.55, 1.0);

	float cum = 0.0;
	float sum_ev = 0.0;
	float sum_w = 0.0;

	for (int i = 0; i < 64; i++) {
		float c = float(s_counts[i]);
		float next_cum = cum + c;
		float overlap = max(0.0, min(next_cum, high_cut) - max(cum, low_cut));
		if (overlap > 0.0) {
			float ev = mix(params.min_ev, params.max_ev, (float(i) + 0.5) / 64.0);
			sum_ev += ev * overlap;
			sum_w += overlap;
		}
		cum = next_cum;
	}

	float avg_ev = (sum_w > 0.0) ? (sum_ev / sum_w) : 0.0;
	float avg_luma = exp2(avg_ev);
	float target_exp = clamp((0.18 * params.key_value / max(avg_luma, 1e-4)) * exp2(params.compensation_ev), 0.15, 6.0);

	float prev_exp = exp_ssbo.state.x;
	bool init_done = exp_ssbo.state.w > 0.5;
	float adapted = target_exp;

	if (init_done && params.camera_cut == 0 && params.delta_time > 0.0) {
		float speed = (target_exp < prev_exp) ? params.speed_up : params.speed_down;
		float alpha = 1.0 - exp(-max(speed, 0.1) * params.delta_time);
		adapted = mix(prev_exp, target_exp, alpha);
	}

	exp_ssbo.state = vec4(adapted, avg_ev, target_exp, 1.0);
}
