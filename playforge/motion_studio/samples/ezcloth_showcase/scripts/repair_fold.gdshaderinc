uniform float repair_clock = 0.0;
#ifdef ARMOR_TRIANGLES
// One reveal time per indexed face. Motion stays continuous at shared vertices.
varying flat float repair_reveal;
#else
varying float repair_reveal;
#endif

vec3 fold_rotate(vec3 v, vec3 axis, float s, float c) {
	return v*c + cross(axis,v)*s + axis*(dot(axis,v)*(1.0-c));
}

float repair_fold(inout vec3 pos, inout vec3 n, inout vec3 t, inout vec3 b, vec4 offset_time, vec4 hinge) {
	if (hinge.w <= 0.0001) return 1.0;
	float phase = (repair_clock - offset_time.w) / hinge.w;
	float depth = clamp(length(hinge.xyz)-1.0,0.0,1.0);
#ifdef ARMOR_TRIANGLES
	// Leave the last fifth of the interval for the tip to settle.
	depth *= 0.8;
#endif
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
	// Rodrigues delta for the perpendicular offset. No matrix products.
	vec3 radial = offset - axis * dot(axis, offset);
	float limit = min(1.0, 0.018 * inversesqrt(max(dot(radial,radial), 1e-10)));
	pos += ((c-1.0)*radial + s*cross(axis,radial)) * limit;
	n = fold_rotate(n,axis,s,c);
	t = fold_rotate(t,axis,s,c);
	b = fold_rotate(b,axis,s,c);
	return reveal;
}
