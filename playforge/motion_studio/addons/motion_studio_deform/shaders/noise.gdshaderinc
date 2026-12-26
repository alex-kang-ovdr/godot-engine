#ifndef MS_DEFORM_NOISE
#define MS_DEFORM_NOISE

float msd_hash(float x) {
	x = fract(x * 0.1031);
	x *= x + 33.33;
	return fract(x * (x + x));
}

float msd_fiber_noise(float x) {
	float i = floor(x);
	float f = fract(x);
	return mix(msd_hash(i), msd_hash(i + 1.0), f * f * (3.0 - 2.0 * f)) - 0.5;
}

float msd_cells(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float h = dot(i, vec2(1.0, 317.0));
	return mix(mix(msd_hash(h), msd_hash(h + 1.0), f.x), mix(msd_hash(h + 317.0), msd_hash(h + 318.0), f.x), f.y);
}

#endif
