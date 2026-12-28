#ifndef MS_DEFORM_DAMAGE
#define MS_DEFORM_DAMAGE

#include "res://addons/playforge_material_deform/shaders/noise.gdshaderinc"

#include "res://addons/playforge_material_deform/shaders/quality.gdshaderinc"
uniform bool deform_damage_enabled = true;
uniform int cut_count = 0;
uniform float closure[MSD_MAX_CUTS];
uniform vec4 bounds[MSD_MAX_CUTS]; // bind-space bounding spheres
uniform vec4 paths[MSD_PATH_POINTS]; // 9 points, first w < 0 impact, = 0 swipe, > 0 progressive arc

// Material shaders may project the endpoints before testing a cloth stroke.
float msd_segment_distance_squared(vec3 p, vec3 a, vec3 ab, out float t, out vec3 rel) {
	t = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-10), 0.0, 1.0);
	rel = p - (a + t * ab);
	return dot(rel, rel);
}

void msd_nearest_segment(vec3 p, vec3 face, vec4 a, vec4 b,
		inout float nearest, inout float arc, inout float side) {
	vec3 ab = b.xyz - a.xyz;
	float t;
	vec3 rel;
	float ds = msd_segment_distance_squared(p, a.xyz, ab, t, rel);
	if (ds < nearest) {
		nearest = ds;
		arc = mix(a.w, b.w, t);
		side = sign(dot(cross(face, ab), rel));
	}
}

// Round impacts use a negative first arc length. Strokes have eight segments.
vec3 msd_dent(vec3 bind_pos, vec3 n) {
	float dent_disp = 0.0;
	for (int cut = 0; cut < cut_count; cut++) {
		if (bounds[cut].w <= 0.0) { continue; }
		vec3 delta = bind_pos - bounds[cut].xyz;
		if (dot(delta, delta) > bounds[cut].w * bounds[cut].w) { continue; }
		float strength = 1.0 - closure[cut];
		int first = cut * MSD_PATH_SAMPLES;
		float dist = 1.0;
		if (paths[first].w < 0.0) {
			dist = length(delta);
		} else {
			float nearest_squared = 0.01;
			for (int i = 0; i < MSD_PATH_SAMPLES - 1; i++) {
				vec3 a = paths[first + i].xyz;
				vec3 ab = paths[first + i + 1].xyz - a;
				float t;
				vec3 rel;
				nearest_squared = min(nearest_squared, msd_segment_distance_squared(bind_pos, a, ab, t, rel));
			}
			dist = sqrt(nearest_squared);
		}
		float bowl = exp(-dist * dist / (0.022 * 0.022));
		float ridge = exp(-pow((dist - 0.030) / 0.010, 2.0));
		dent_disp += (-0.0095 * bowl + 0.0030 * ridge) * strength;
	}
	float nl = length(n);
	vec3 n_loc = nl > 1e-5 ? (n / nl) : vec3(0.0, 0.0, 1.0);
	return n_loc * clamp(dent_disp, -0.014, 0.0045);
}

// Signed distance to the frayed edge. The material owns pattern projection and shading.
float msd_cut_lip(float arc, float total, float side, float repair, int cut, float nearest,
		out float s, out float width) {
	bool progressive = paths[cut * MSD_PATH_SAMPLES].w > 0.0;
	s = progressive ? arc : arc + float(cut) * 1.317;
	float u = arc / total;
	float taper = pow(max(4.0 * u * (1.0 - u), 0.0), 0.72);
	// Progressive width depends only on distance from the original touch.
	width = (progressive ? 0.0145 * smoothstep(0.0, 0.04, arc)
		: 0.5 * min(0.029, (total / 0.70) * 0.115) * taper) * (1.0 - repair);
	float drift = msd_fiber_noise(s * 58.0) * 0.22;
	float fray = msd_fiber_noise(s * 119.0 + side * 4.0) * 0.27
		+ msd_fiber_noise(s * 383.0 + side * 9.0) * 0.16;
	float lip = width * (1.0 + drift * side + fray);
	float zip = smoothstep(0.0, 0.27, repair - 0.73 * (1.0 - abs(u * 2.0 - 1.0)));
	return sqrt(nearest) - lip + 0.021 * zip;
}

void msd_round_cut(vec3 rel, int cut, float repair, inout float overlap,
		inout float edge, inout float along, inout float offset, inout float half_width) {
	int first = cut * MSD_PATH_SAMPLES;
	float radius = -paths[first].w * (1.0 - repair);
	float phi = atan(rel.y + rel.z * 0.37, rel.x + 0.00001);
	float rim = radius * (1.0 + 0.027 * cos(phi * 11.0) + 0.021 * sin(phi * 21.0));
	float sd = length(rel) - rim + 0.009 * smoothstep(0.85, 1.0, repair);
	overlap += 1.0 - smoothstep(-0.005, 0.001, sd);
	if (sd < edge) {
		edge = sd;
		along = rel.x + float(cut) * 1.317;
		offset = rel.y + rel.z * 0.37;
		half_width = radius;
	}
}

void msd_stroke_cut(float nearest, float arc, float side, float total, int cut, float repair,
		inout float overlap, inout float edge, inout float along, inout float offset, inout float half_width) {
	float s, width;
	float distance_to_lip = msd_cut_lip(arc, total, side, repair, cut, nearest, s, width);
	float coverage = 1.0 - smoothstep(-0.005, 0.001, distance_to_lip);
	overlap = paths[cut * MSD_PATH_SAMPLES].w > 0.0 ? max(overlap, coverage) : overlap + coverage;
	if (distance_to_lip < edge) {
		edge = distance_to_lip;
		along = s;
		offset = sqrt(nearest) * side;
		half_width = width;
	}
}

// Broken warp threads and short loose fibers along the cut.
void msd_cut_threads(float along, float offset, float half_width, float aa, float edge, float inside,
		float merged, out float r, out float fiber, out float fuzz) {
	float bend = offset / max(half_width, 0.003);
	float warp = (along + offset * 0.23 + 0.0028 * bend * bend + 0.0007 * sin(201.0 * offset + along * 15.0)) * 158.0;
	float strand = floor(warp);
	r = msd_hash(strand + 1.8);
	float thread = abs(fract(warp) - (0.25 + r * 0.49)) / 158.0;
	float radius = 0.00020 + 0.00044 * msd_hash(strand + 17.2);
	float span = r > 0.87 ? 0.09 : (0.001 + 0.014 * msd_hash(strand + 7.0 * sign(offset)));
	fiber = (1.0 - smoothstep(max(0.0, radius - aa), radius + aa, thread))
		* smoothstep(-span - aa, -span + aa, edge) * inside;
	float loose = (along - offset * 0.39 + 0.0018 * sin(240.0 * offset + along * 82.0)) * 255.0;
	float curl = abs(fract(loose) - 0.5) / 255.0;
	fuzz = (1.0 - smoothstep(0.0, 0.00038 + aa, curl))
		* smoothstep(-0.009 * msd_hash(floor(loose)) - aa, 0.0, edge) * inside;
	fiber *= (1.0 - merged) * (1.0 - smoothstep(0.003, 0.008, -edge));
	fuzz *= 1.0 - merged;
}

// Use the view-space surface gradient so the relief follows the lighting.
vec3 msd_relief_normal(vec3 position_view, vec3 n, float height) {
	vec3 px = dFdx(position_view);
	vec3 py = dFdy(position_view);
	vec3 tangent_x = cross(py, n);
	vec3 tangent_y = cross(n, px);
	float det_uv = dot(px, tangent_x);
	vec3 slope = dFdx(height) * tangent_x + dFdy(height) * tangent_y;
	return normalize(n - slope * sign(det_uv) / max(abs(det_uv), 1e-12));
}

// Returns remaining clearcoat and emission weights for layered materials.
vec2 msd_armor_damage(vec3 bind_pos, vec3 face, vec3 position_view,
		inout vec3 armor_nrm, inout vec3 armor_base, inout float armor_metal,
		inout float armor_rough, inout float armor_spec) {
	float dent_h = 0.0;
	float gouge_mask = 0.0;
	float bevel_mask = 0.0;
	float chip_mask = 0.0;
	float scratch_mask = 0.0;
	for (int cut = 0; cut < cut_count; cut++) {
		if (bounds[cut].w <= 0.0) { continue; }
		vec3 delta = bind_pos - bounds[cut].xyz;
		if (dot(delta, delta) > bounds[cut].w * bounds[cut].w) { continue; }
		float strength = 1.0 - closure[cut];
		if (strength <= 0.001) { continue; }
		int first = cut * MSD_PATH_SAMPLES;
		float dist = 1.0;
		float arc = 0.0;
		float side = 1.0;
		if (paths[first].w < 0.0) {
			dist = length(delta);
			arc = atan(delta.y, delta.x + 1e-5) * 0.04 + float(cut) * 1.13;
		} else {
			float nearest = 0.012;
			for (int i = 0; i < MSD_PATH_SAMPLES - 1; i++) {
				msd_nearest_segment(bind_pos, face, paths[first + i], paths[first + i + 1], nearest, arc, side);
			}
			arc += float(cut) * 1.37;
			dist = sqrt(nearest);
		}
		if (dist > 0.056) { continue; }
		// 넓은 금속 찌그러짐 함몰(bowl) + 바깥으로 밀려난 융기(ridge)
		float bowl = exp(-dist * dist / (0.023 * 0.023));
		float ridge = exp(-pow((dist - 0.031) / 0.0105, 2.0));
		dent_h += (-0.014 * bowl + 0.0045 * ridge) * strength;
		// 날카로운 주 흠집(어두운 골 + 밝게 드러난 생금속 베벨)
		float jitter = msd_fiber_noise(arc * 95.0) * 0.0022 + msd_fiber_noise(arc * 240.0) * 0.0010;
		float j_dist = abs(dist + jitter);
		float g_w = 0.0034;
		float g_core = (1.0 - smoothstep(g_w * 0.32, g_w, j_dist)) * strength;
		float g_bevel = (1.0 - smoothstep(g_w * 0.65, g_w * 2.8, abs(j_dist - g_w * 1.15))) * strength;
		dent_h -= 0.0045 * g_core;
		gouge_mask = max(gouge_mask, g_core);
		bevel_mask = max(bevel_mask, g_bevel);
		if (deform_quality == 0) { continue; }
		// 도장 까짐 및 평행 잔 스크래치 3줄
		float chip_n = msd_cells(vec2(arc * 190.0, side * 12.0)) * 0.6 + msd_fiber_noise(arc * 155.0 + side * 7.0) * 0.5;
		float chip = (1.0 - smoothstep(0.0048, 0.0135 + 0.005 * chip_n, j_dist)) * smoothstep(0.05, 0.40, chip_n + 0.38) * strength;
		float s1 = (1.0 - smoothstep(0.0005, 0.0018, abs(dist - 0.0075 - msd_fiber_noise(arc * 78.0) * 0.0025))) * smoothstep(0.0, 0.42, msd_hash(floor(arc * 24.0) + 3.1));
		float s2 = (1.0 - smoothstep(0.0005, 0.0016, abs(dist - 0.0135 - msd_fiber_noise(arc * 92.0 + 4.0) * 0.0028))) * smoothstep(0.10, 0.52, msd_hash(floor(arc * 29.0) + 9.7));
		float s3 = (1.0 - smoothstep(0.0004, 0.0015, abs(dist - 0.0195 - msd_fiber_noise(arc * 68.0 - 2.0) * 0.0026))) * smoothstep(0.18, 0.58, msd_hash(floor(arc * 26.0) + 5.4));
		chip_mask = max(chip_mask, chip);
		scratch_mask = max(scratch_mask, (s1 + s2 + s3) * 0.90 * strength);
	}
	if (abs(dent_h) > 0.00005 || gouge_mask > 0.01 || chip_mask > 0.01 || scratch_mask > 0.01) {
		armor_nrm = msd_relief_normal(position_view, armor_nrm, dent_h);
		// 찌그러짐 내부 음영 및 생철/강철 광택 대비
		vec3 raw_steel = vec3(0.86, 0.90, 0.95);
		vec3 gouge_dark = vec3(0.05, 0.055, 0.068);
		float dent_ao = clamp(1.0 + dent_h * 55.0, 0.34, 1.28);
		armor_base *= dent_ao;
		armor_base = mix(armor_base, raw_steel * 0.90, clamp(chip_mask * 0.82, 0.0, 1.0));
		armor_base = mix(armor_base, raw_steel, clamp(scratch_mask * 0.90, 0.0, 1.0));
		armor_base = mix(armor_base, raw_steel * 1.08, clamp(bevel_mask * 0.92, 0.0, 1.0));
		armor_base = mix(armor_base, gouge_dark, clamp(gouge_mask * 0.92, 0.0, 1.0));
		float bare_m = clamp(max(max(bevel_mask, scratch_mask), chip_mask * 0.85), 0.0, 1.0);
		armor_metal = mix(armor_metal, 0.96, bare_m);
		armor_rough = mix(armor_rough, 0.14, bare_m);
		armor_rough = mix(armor_rough, 0.62, gouge_mask);
		armor_spec = mix(armor_spec, 0.95, bare_m);
		return vec2(1.0 - clamp(max(gouge_mask, bare_m * 0.85), 0.0, 1.0),
			1.0 - max(gouge_mask, chip_mask * 0.6));
	}
	return vec2(1.0);
}

#endif
