shader_type spatial;
render_mode specular_disabled;

uniform sampler2D swell : filter_linear_mipmap, repeat_enable;
uniform sampler2D foam : filter_linear_mipmap, repeat_enable;
uniform sampler2D caustic : filter_linear_mipmap, repeat_enable;
uniform float phase = 0.0;
uniform vec3 rocks[4];
uniform vec2 boat_center;
uniform float boat_yaw;
uniform bool show_foam = true;
uniform vec3 deep : source_color = vec3(0.035, 0.47, 0.63);
uniform vec3 shallow : source_color = vec3(0.06, 0.68, 0.72);
varying vec2 point;

void vertex() {
	point = VERTEX.xz;
	VERTEX.y += 0.023 * sin(point.x * 3.0 + phase) + 0.017 * cos(point.y * 4.0 - phase * 1.4);
}

void fragment() {
	vec2 drift = vec2(0.034, -0.025) * phase;
	float a = texture(swell, point * 0.19 + drift).r;
	float b = texture(swell, point.yx * 0.27 - drift * 0.67).r;
	float wave = (a + b) * 0.5;
	float edge = 100.0;
	for (int i = 0; i < 4; i++) {
		edge = min(edge, length(point - rocks[i].xy) - rocks[i].z);
	}
	vec2 p = point - boat_center;
	float c = cos(boat_yaw);
	float s = sin(boat_yaw);
	vec2 hull = vec2(c*p.x-s*p.y, s*p.x+c*p.y) / vec2(1.24,0.43);
	edge = min(edge, (length(hull) - 1.0) * 0.53);
	float band = smoothstep(0.465, 0.49, wave + 0.26 * (1.0 - smoothstep(0.0, 0.9, edge)));
	vec3 water = mix(deep, shallow, band);
	float shimmer = texture(caustic, point * 0.24 + drift * 0.42 + 0.08 * b).r;
	water += vec3(0.06,0.22,0.21) * smoothstep(0.72,0.84, shimmer) * (0.25 + band);
	if (show_foam) {
		float mask = texture(foam, point * 0.5 + drift).r;
		float rim = 1.0 - smoothstep(0.045, 0.077, abs(edge) + 0.18 * (mask - 0.55) + 0.06 * sin(phase * 1.7));
		float flecks = smoothstep(0.94,0.98,mask) * (1.0 - smoothstep(0.08,0.29,edge));
		water = mix(water, vec3(0.52,0.79,0.78), max(rim, flecks));
	}
	ALBEDO = water;
	ROUGHNESS = 1.0;
}
