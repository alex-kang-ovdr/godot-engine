uniform float repair_clock = 0.0;
varying float repair_reveal;

float repair_fold(inout vec3 pos, inout vec3 n, inout vec3 t, inout vec3 b, vec4 offset_time, vec4 hinge) {
	if (hinge.w <= 0.0001) return 1.0;
	float phase = (repair_clock - offset_time.w) / hinge.w;
	float depth = clamp(length(hinge.xyz)-1.0,0.0,1.0);
	float reveal = phase - depth;
	if (phase >= 1.0 || phase < 0.0) return reveal;
	vec3 normal = normalize(n);
	vec3 tangent = normalize(t - normal * dot(normal,t));
	mat3 frame = mat3(tangent, cross(normal,tangent), normal);
	vec3 axis = frame * hinge.xyz;
	if (dot(axis,axis) < 0.00001) return reveal;
	axis = normalize(axis);
	vec3 offset = frame * offset_time.xyz;
	float angle = 0.78539816 * (1.0 - smoothstep(0.0, 0.30, phase-depth)) * (1.0-smoothstep(0.7,1.0,phase));
	float s = sin(angle);
	float c = cos(angle);
	mat3 skew = mat3(vec3(0.0,axis.z,-axis.y),vec3(-axis.z,0.0,axis.x),vec3(axis.y,-axis.x,0.0));
	mat3 rot = mat3(1.0) + s * skew + (1.0-c) * (skew * skew);
	// Curl only the growing edge, limiting leverage on long skinned panels.
	vec3 radial = offset - axis * dot(axis, offset);
	pos += (rot * radial - radial) * min(1.0, 0.018 / max(length(radial), 0.00001));
	n = rot * n;
	t = rot * t;
	b = rot * b;
	return reveal;
}
