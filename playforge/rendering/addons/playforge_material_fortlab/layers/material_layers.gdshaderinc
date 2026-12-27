// Original, reusable material-layer helpers for the PlayForge demo.
// All functions are pure and can be included by other spatial shaders.
const float ML_PI = 3.14159265359;

float ml_sat(float x) { return clamp(x, 0.0, 1.0); }
float ml_hash(vec3 p) { return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }
vec3 ml_anisotropic_brush(vec3 n, vec3 v, vec3 l, vec3 tangent, float roughness) {
	vec3 h = normalize(v + l);
	vec3 b = normalize(cross(n, tangent));
	float a = max(0.045, roughness * roughness);
	float t = dot(tangent, h) / a;
	float q = dot(b, h) * a;
	return vec3(exp(-0.5 * (t*t + q*q)) * ml_sat(dot(n,l)));
}
vec3 ml_clearcoat(vec3 base, vec3 n, vec3 v, float coat, float phase) {
	float f = pow(1.0 - ml_sat(dot(n,v)), 5.0);
	return mix(base, mix(base, vec3(0.78,0.91,1.0), 0.22 + 0.12*sin(phase*ML_PI*2.0)), coat*(0.12+0.62*f));
}
vec3 ml_cloth_fuzz(vec3 base, vec3 n, vec3 v, vec3 fuzz, float strength) {
	float edge = pow(1.0-ml_sat(dot(n,v)), 2.4);
	return base + fuzz * edge * strength;
}
vec3 ml_thinfilm(vec3 base, float ndv, float phase) {
	float angle = (1.0-ml_sat(ndv))*5.4 + phase*ML_PI*2.0;
	vec3 spectrum = 0.5 + 0.5*cos(angle + vec3(0.0,2.1,4.2));
	return mix(base, base*spectrum*1.3, 0.28 + 0.38*(1.0-ml_sat(ndv)));
}
vec3 ml_metal_curve(vec3 base, float ndh, float metallic) {
	float ramp = smoothstep(0.18,0.92,ndh);
	return mix(base, base*(0.32+1.55*ramp), metallic);
}
vec3 ml_metal_lut(sampler2D curve_lut, vec3 base, float ndh, float metallic) {
	vec3 curve = texture(curve_lut, vec2(clamp(ndh,0.0,1.0),0.5)).rgb;
	return mix(base,base*curve,clamp(metallic,0.0,1.0));
}
vec3 ml_silk(vec3 base, vec3 n, vec3 v, vec3 l, vec3 tangent, float phase) {
	float band = pow(1.0-abs(dot(normalize(tangent),normalize(v+l))), 5.0);
	return base + vec3(0.42,0.24,0.38)*band*(0.55+0.45*sin(phase*ML_PI*2.0));
}
vec3 ml_gem(vec3 base, vec3 n, vec3 v, vec3 l, float phase) {
	float facet = pow(ml_sat(dot(reflect(-v,n),l)), 16.0);
	vec3 split = 0.5+0.5*cos(phase*ML_PI*2.0+vec3(0.0,2.0,4.0));
	return base + split*facet*1.8;
}
vec3 ml_subsurface(vec3 base, vec3 n, vec3 l, vec3 tint, float thickness) {
	float back = pow(ml_sat(dot(-n,l)+0.28), 2.0)*thickness;
	return base + tint*back*0.42;
}
vec3 ml_emissive_pulse(vec3 color, float phase, float rate) {
	float pulse = 0.62 + 0.38*sin(phase*ML_PI*2.0 + TIME*rate);
	return color*pulse;
}
float ml_quality(float requested, float low, float high) { return mix(low, high, step(0.5,requested)); }
float ml_quality_tier(int tier, float low, float medium, float high) {
	return tier == 0 ? low : (tier == 1 ? medium : high);
}
vec3 ml_character_rim(vec3 base, vec3 n, vec3 v, vec3 rim, float power) {
	float edge = pow(1.0-ml_sat(dot(n,v)), power);
	return base + rim*edge*0.8;
}
vec3 ml_gmap_color(vec3 base, vec3 shadow, vec3 light, float mask) {
	return mix(shadow,light,smoothstep(0.18,0.82,mask))*base;
}
vec3 ml_gmap4(vec3 base, vec4 mask, vec4 swatch_r, vec4 swatch_g, vec4 swatch_b, vec4 swatch_a) {
	return base * (swatch_r.rgb*mask.r + swatch_g.rgb*mask.g + swatch_b.rgb*mask.b + swatch_a.rgb*mask.a);
}
vec3 ml_wrap_custom(vec3 base, vec3 pattern, float mask, float phase) {
	float animated = 0.5+0.5*sin(phase*ML_PI*2.0 + TIME*1.2);
	return mix(base,pattern,mask*(0.62+0.18*animated));
}
// General-purpose weapon/gear wrap: repeated diagonal bands, palette mask and edge wear.
vec3 ml_weapon_wrap(vec3 base, vec3 palette_a, vec3 palette_b, vec2 uv, float wear, float phase) {
	float bands = smoothstep(0.42,0.58,0.5+0.5*sin((uv.x+uv.y*0.72+phase*0.08)*ML_PI*18.0));
	vec3 pattern = mix(palette_a,palette_b,bands);
	float scuff = smoothstep(0.62,0.94,ml_hash(vec3(floor(uv*vec2(96.0,48.0)),floor(TIME*4.0))));
	pattern = mix(pattern,vec3(0.66,0.72,0.76),scuff*wear*0.34);
	return mix(base,pattern,0.76);
}
vec3 ml_weapon_wrap_masked(vec3 base, vec3 wrap_color, float mask, float roughness, float phase) {
	float shimmer = 0.94+0.06*sin((phase+TIME*0.025)*ML_PI*2.0);
	return mix(base,wrap_color*shimmer,clamp(mask,0.0,1.0)) * (1.0-0.08*roughness);
}
float ml_temporal_dither(vec3 p, float phase) { return step(ml_hash(floor(p*48.0)+vec3(floor(TIME*24.0))), phase); }
vec3 ml_vertex_hide(vec3 base, vec4 color, float threshold) { return mix(base,vec3(0.0),step(threshold,color.a)); }
float ml_vertex_hide_mask(vec4 color, vec4 channel_mask, float threshold) {
	return step(threshold,dot(color,channel_mask));
}
vec3 ml_camera_offset_tint(vec3 base, vec3 view_dir, float phase) {
	return base*(0.94+0.06*abs(view_dir.z)) + vec3(0.03,0.08,0.13)*phase;
}
vec3 ml_flipbook_face(vec3 base, vec2 uv, float phase) {
	float mouth = smoothstep(0.34,0.43,abs(sin(phase*ML_PI*2.0)) + abs(uv.y-0.5)*0.1);
	return mix(base,base*vec3(0.35,0.12,0.16),mouth*step(0.38,uv.y)*step(uv.y,0.62));
}
vec3 ml_chrome_shift(vec3 base, vec3 n, vec3 v, float phase) {
	vec3 c=0.5+0.5*cos(phase*ML_PI*2.0+dot(reflect(-v,n),vec3(3.0,5.0,7.0))+vec3(0.0,2.1,4.2));
	return mix(base,c,0.58);
}
vec3 ml_hit_fringe(vec3 base, vec3 n, vec3 v, vec3 hit, float phase) {
	float edge=pow(1.0-ml_sat(dot(n,v)),3.0)*(0.55+0.45*sin(phase*ML_PI*2.0));
	return base+hit*edge;
}
vec3 ml_skin_fx(vec3 base, vec3 n, vec3 v, float phase) {
	float scan=0.5+0.5*sin((n.y*30.0+phase*4.0+TIME)*ML_PI);
	return base + vec3(0.12,0.28,0.34)*pow(1.0-ml_sat(dot(n,v)),3.0)*scan*0.55;
}
