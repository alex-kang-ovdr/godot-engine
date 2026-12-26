shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Both local suits use the same glTF metallic-roughness packing.
uniform sampler2D diffuse_map : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_map : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D orm_map : filter_linear_mipmap, repeat_enable;
uniform float normal_depth = 0.52;
uniform bool use_color = false;
uniform sampler2D skin_diffuse : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D skin_normal : hint_normal, filter_linear_mipmap, repeat_disable;
uniform vec4 skin_patch;
uniform bool has_skin = false;
uniform bool has_abdomen = false;
uniform bool waist_layer = false;
uniform mat3 torso_frame = mat3(1.0);
#include "res://addons/motion_studio_deform/shaders/interaction.gdshaderinc"
#include "res://addons/motion_studio_deform/shaders/damage.gdshaderinc"
#include "res://addons/motion_studio_deform/shaders/wetness.gdshaderinc"

// Render-space residuals after the large bone motion. No CPU vertex skinning.
#include "res://addons/motion_studio_deform/shaders/surface.gdshaderinc"
#include "res://addons/motion_studio_deform/shaders/regions.gdshaderinc"
varying vec3 surface_view_delta;
// Mirrored surface center and spherical radius, in bind-space metres.
uniform vec4 landing_hip_region = vec4(0.094,0.985,-0.092,0.15);
uniform vec4 landing_thigh_region = vec4(0.104,0.812,-0.08,0.20);
// DEV_ONLY_BEGIN
uniform int landing_preview = 0;
varying float landing_weight;
// DEV_ONLY_END
uniform vec4 landing_forward = vec4(0.0);
uniform vec4 landing_lateral = vec4(0.0);
uniform vec4 landing_offsets = vec4(0.0);
// 갑옷 파츠(이브 Metal01/02, 타키 Boost)는 1.0으로 설정해 찢기 대신 전용 금속 흠집·찌그러짐을 적용한다.
uniform float armor_override = 0.0;
varying vec3 rest;
varying float v_armor;
varying float strain;

// Project overlapping zipper, trim and suit triangles onto the same pattern.
// The separate skinned surface has its own depth and normal inside this window.
vec3 pattern(vec3 p) {
	float zone = (1.0-smoothstep(0.058,0.086,abs(p.x)))
		*(1.0-smoothstep(0.061,0.086,abs(p.y-1.136)))
		*smoothstep(0.045,0.067,p.z)*(1.0-smoothstep(0.126,0.144,p.z));
	return vec3(p.xy,mix(p.z,0.110-3.65*p.x*p.x,zone));
}

void vertex() {
	rest = CUSTOM0.xyz;
	v_armor = armor_override >= 0.0 ? armor_override : CUSTOM0.w;
	surface_view_delta = vec3(0.0);
	if (surface_lod >= 0 && CUSTOM1.w > 0.0 && v_armor < 0.5) {
		int stride = surface_lod == 0 ? 7 : (surface_lod == 1 ? 5 : 3);
		vec3 offset = msd_surface_delta(int(CUSTOM1[surface_lod]), stride) * CUSTOM1.w;
		VERTEX += transpose(mat3(MODEL_MATRIX)) * offset;
		surface_view_delta = mat3(VIEW_MATRIX) * offset;
	}
	bool landing_active = any(notEqual(abs(landing_offsets) + abs(landing_forward) + abs(landing_lateral), vec4(0.0)));
	// DEV_ONLY_BEGIN
	landing_weight = 0.0;
	landing_active = landing_active || landing_preview != 0;
	// DEV_ONLY_END
	if (v_armor < 0.5 && rest.y > 0.35 && rest.y < 1.32 && landing_active) {
		// Both rigs share a bind pose with the left hip at +X and the back at -Z.
		vec2 up = rest.x > 0.0 ? landing_offsets.xy : landing_offsets.zw;
		vec2 front = rest.x > 0.0 ? landing_forward.xy : landing_forward.zw;
		vec2 outward = -sign(rest.x) * (rest.x > 0.0 ? landing_lateral.xy : landing_lateral.zw);
		vec3 hip_wave = vec3(outward.x, up.x, front.x);
		vec3 thigh_wave = vec3(outward.y, up.y, front.y);
		vec2 region_weights = msd_regions(rest, landing_hip_region, landing_thigh_region,
			hip_wave, thigh_wave, 0.055, VERTEX, NORMAL, TANGENT, BINORMAL);
		// DEV_ONLY_BEGIN
		landing_weight = landing_preview == 1 ? region_weights.x : region_weights.y;
		// DEV_ONLY_END
	}
	float contact_strain = 0.0;
	if (dot(press_offset, press_offset) > 0.0 || pull_active) {
		msd_contact_vertex(rest, pattern(rest) - pattern(press_center), v_armor,
			transpose(mat3(MODEL_MATRIX)), VERTEX, contact_strain);
	}
	strain = contact_strain;
	if (v_armor > 0.5 && cut_count > 0) {
		VERTEX += msd_dent(rest, NORMAL);
	}
}

void fragment() {
	if (surface_lod >= 0) {
		NORMAL = msd_surface_normal(VERTEX, surface_view_delta, NORMAL);
	}
	vec3 base = texture(diffuse_map, UV).rgb;
	if (use_color) {
		base *= COLOR.rgb;
	}
	vec3 orm = texture(orm_map, UV).rgb;
	NORMAL_MAP = texture(normal_map, UV).rgb;
	NORMAL_MAP_DEPTH = normal_depth;
	ROUGHNESS = orm.g;
	METALLIC = orm.b;
	SPECULAR = 0.5;

	// Work in the original three-dimensional pattern, without UV seams.
	vec3 dx = dFdx(rest);
	vec3 dy = dFdy(rest);
	vec3 face = normalize(cross(dx, dy));
	float pixel = max(0.00015, min(length(dx), length(dy)));
	float edge = 1.0;
	float along = 0.0;
	float offset = 0.0;
	float half_width = 0.0;
	vec3 surface_p = pattern(rest);
	float overlap = 0.0;
	// 갑옷 파츠 전용 손상 분기: 찢기·피부 노출·discard 없이 흠집·도장 까짐·찌그러짐만 표현한다.
	if (armor_override > 0.5) {
		if (cut_count > 0) {
			float dent_h = 0.0;
			float gouge_mask = 0.0;
			float bevel_mask = 0.0;
			float chip_mask = 0.0;
			float scratch_mask = 0.0;
			for (int cut = 0; cut < cut_count; cut++) {
				if (bounds[cut].w <= 0.0) { continue; }
				vec3 delta = rest - bounds[cut].xyz;
				if (dot(delta, delta) > bounds[cut].w * bounds[cut].w) { continue; }
				float strength = 1.0 - closure[cut];
				if (strength <= 0.001) { continue; }
				int first = cut * 9;
				float dist = 1.0;
				float arc = 0.0;
				float side = 1.0;
				if (paths[first].w < 0.0) {
					dist = length(delta);
					arc = atan(delta.y, delta.x + 1e-5) * 0.04 + float(cut) * 1.13;
				} else {
					float nearest = 0.012;
					for (int i = 0; i < 8; i++) {
						vec4 a = paths[first + i];
						vec4 b = paths[first + i + 1];
						vec3 ab = b.xyz - a.xyz;
						float t = clamp(dot(rest - a.xyz, ab) / max(dot(ab, ab), 1e-10), 0.0, 1.0);
						vec3 rel = rest - (a.xyz + t * ab);
						float ds = dot(rel, rel);
						if (ds < nearest) {
							nearest = ds;
							arc = mix(a.w, b.w, t) + float(cut) * 1.37;
							side = sign(dot(cross(face, ab), rel));
						}
					}
					dist = sqrt(nearest);
				}
				if (dist > 0.056) { continue; }
				float bowl = exp(-dist * dist / (0.023 * 0.023));
				float ridge = exp(-pow((dist - 0.031) / 0.0105, 2.0));
				dent_h += (-0.014 * bowl + 0.0045 * ridge) * strength;
				float jitter = msd_fiber_noise(arc * 95.0) * 0.0022 + msd_fiber_noise(arc * 240.0) * 0.0010;
				float j_dist = abs(dist + jitter);
				float g_w = 0.0034;
				float g_core = (1.0 - smoothstep(g_w * 0.32, g_w, j_dist)) * strength;
				float g_bevel = (1.0 - smoothstep(g_w * 0.65, g_w * 2.8, abs(j_dist - g_w * 1.15))) * strength;
				dent_h -= 0.0045 * g_core;
				float chip_n = msd_cells(vec2(arc * 190.0, side * 12.0)) * 0.6 + msd_fiber_noise(arc * 155.0 + side * 7.0) * 0.5;
				float chip = (1.0 - smoothstep(0.0048, 0.0135 + 0.005 * chip_n, j_dist)) * smoothstep(0.05, 0.40, chip_n + 0.38) * strength;
				float s1 = (1.0 - smoothstep(0.0005, 0.0018, abs(dist - 0.0075 - msd_fiber_noise(arc * 78.0) * 0.0025))) * smoothstep(0.0, 0.42, msd_hash(floor(arc * 24.0) + 3.1));
				float s2 = (1.0 - smoothstep(0.0005, 0.0016, abs(dist - 0.0135 - msd_fiber_noise(arc * 92.0 + 4.0) * 0.0028))) * smoothstep(0.10, 0.52, msd_hash(floor(arc * 29.0) + 9.7));
				float s3 = (1.0 - smoothstep(0.0004, 0.0015, abs(dist - 0.0195 - msd_fiber_noise(arc * 68.0 - 2.0) * 0.0026))) * smoothstep(0.18, 0.58, msd_hash(floor(arc * 26.0) + 5.4));
				gouge_mask = max(gouge_mask, g_core);
				bevel_mask = max(bevel_mask, g_bevel);
				chip_mask = max(chip_mask, chip);
				scratch_mask = max(scratch_mask, (s1 + s2 + s3) * 0.90 * strength);
			}
			if (abs(dent_h) > 0.00005 || gouge_mask > 0.01 || chip_mask > 0.01 || scratch_mask > 0.01) {
				vec3 px_a = dFdx(VERTEX);
				vec3 py_a = dFdy(VERTEX);
				vec3 tx_a = cross(py_a, NORMAL);
				vec3 ty_a = cross(NORMAL, px_a);
				float det_a = dot(px_a, tx_a);
				vec3 sl_a = dFdx(dent_h) * tx_a + dFdy(dent_h) * ty_a;
				NORMAL = normalize(NORMAL - sl_a * sign(det_a) / max(abs(det_a), 1e-12));
				vec3 raw_steel = vec3(0.86, 0.90, 0.95);
				vec3 gouge_dark = vec3(0.05, 0.055, 0.068);
				base *= clamp(1.0 + dent_h * 55.0, 0.34, 1.28);
				base = mix(base, raw_steel * 0.90, clamp(chip_mask * 0.82, 0.0, 1.0));
				base = mix(base, raw_steel, clamp(scratch_mask * 0.90, 0.0, 1.0));
				base = mix(base, raw_steel * 1.08, clamp(bevel_mask * 0.92, 0.0, 1.0));
				base = mix(base, gouge_dark, clamp(gouge_mask * 0.92, 0.0, 1.0));
				float bare_m = clamp(max(max(bevel_mask, scratch_mask), chip_mask * 0.85), 0.0, 1.0);
				METALLIC = mix(METALLIC, 0.96, bare_m);
				ROUGHNESS = mix(ROUGHNESS, 0.14, bare_m);
				ROUGHNESS = mix(ROUGHNESS, 0.62, gouge_mask);
				SPECULAR = mix(SPECULAR, 0.95, bare_m);
			}
		}
		if (wet_count > 0) {
			vec2 sheet = rest.xy+rest.z*vec2(0.67,-0.23);
			float wet = msd_wet_mask(rest, sheet);
			base *= mix(vec3(1.0),vec3(0.45,0.52,0.58),wet);
			ROUGHNESS = mix(ROUGHNESS,0.12,wet);
			SPECULAR = mix(SPECULAR,0.92,wet);
		}
	} else {
	msd_contact_fragment(rest, surface_p - pattern(press_center), dx, dy, VERTEX, mat3(VIEW_MATRIX),
		strain, 0.0, NORMAL, NORMAL_MAP, base);
	for (int cut = 0; cut < cut_count; cut++) {
		if(bounds[cut].w<=0.0) {continue;}
		float repair = closure[cut];
		vec3 delta = rest - bounds[cut].xyz;
		if (dot(delta,delta) > bounds[cut].w * bounds[cut].w) {
			continue;
		}
		int first = cut * 9;
		if (paths[first].w<0.0) {
			vec3 rel=surface_p-pattern(bounds[cut].xyz);
			float radius=-paths[first].w*(1.0-repair);
			float phi=atan(rel.y+rel.z*0.37,rel.x+0.00001);
			float rim=radius*(1.0+0.027*cos(phi*11.0)+0.021*sin(phi*21.0));
			float sd=length(rel)-rim+0.009*smoothstep(0.85,1.0,repair);
			overlap+=1.0-smoothstep(-0.005,0.001,sd);
			if (sd<edge) {
				edge=sd;
				along=rel.x+float(cut)*1.317;
				offset=rel.y+rel.z*0.37;
				half_width=radius;
			}
			continue;
		}
		float total = paths[first + 8].w;
		float nearest = 0.0049;
		float arc = 0.0;
		float side = 0.0;
		for (int i = 0; i < 8; i++) {
			vec4 a = paths[first+i];
			vec4 b = paths[first+i+1];
			vec3 origin = pattern(a.xyz);
			vec3 ab = pattern(b.xyz) - origin;
			float t = clamp(dot(surface_p-origin, ab) / max(dot(ab, ab), 1e-10), 0.0, 1.0);
			vec3 rel = surface_p - (origin + t*ab);
			float ds = dot(rel, rel);
			if (ds < nearest) {
				nearest = ds;
				arc = mix(a.w,b.w,t);
				side = sign(dot(cross(face, ab),rel));
			}
		}
		if (nearest >= 0.0049) {
			continue;
		}
		float s, width;
		float distance_to_lip = msd_cut_lip(arc, total, side, repair, cut, nearest, s, width);
		overlap += 1.0-smoothstep(-0.005,0.001,distance_to_lip);
		if (distance_to_lip < edge) {
			edge = distance_to_lip;
			along = s;
			offset = sqrt(nearest)*side;
			half_width = width;
		}
	}

	float merged = smoothstep(1.0,1.8,overlap);
	edge -= 0.006*merged;
	// Raise each folded lip above the recess. Use the view-space surface
	// gradient so the relief responds to the lights as the actor moves.
	float roll = 1.0 - smoothstep(0.0, 0.007, abs(edge - 0.003));
	float height = 0.0019*roll - 0.0022*(1.0 - smoothstep(-0.004, 0.001, edge));
	vec3 px = dFdx(VERTEX);
	vec3 py = dFdy(VERTEX);
	vec3 tangent_x = cross(py, NORMAL);
	vec3 tangent_y = cross(NORMAL, px);
	float determinant_uv = dot(px, tangent_x);
	vec3 slope = dFdx(height)*tangent_x + dFdy(height)*tangent_y;
	if (waist_layer && (edge >= 0.011 || abs(rest.x)>0.069)) {discard;}
	if (edge < 0.018) {
		NORMAL = normalize(NORMAL - slope*sign(determinant_uv)/max(abs(determinant_uv), 1e-12));
		float aa = min(0.0035, pixel*0.75);
		float inside = 1.0 - smoothstep(-aa, aa, edge);
		float shade = smoothstep(0.0, 0.017, -edge);
		// Opaque twill remains beneath the chest and pelvis. The mask stays in
		// the suit's bind pose, so animation cannot shift the coverage.
		// Fade the small checks at a distance to keep the weave stable.
		vec2 weave = vec2(rest.x + rest.z*0.43, rest.y - rest.z*0.17);
		float twill = sin(dot(weave, vec2(1260.0, -1740.0))) *
			cos(dot(weave, vec2(1770.0, 1280.0)));
		float folds = msd_fiber_noise(along * 47.0 + offset * 16.0);
		vec3 lining = mix(vec3(0.001,0.002,0.004), vec3(0.011,0.029,0.056), shade);
		lining *= 0.91 + 0.38 * folds + 0.10 * cos(offset * 274.0 + folds * 3.2);
		lining *= 1.0 + 0.41*twill*(1.0 - smoothstep(0.0006, 0.002, pixel));
		float waist = smoothstep(1.025,1.031,rest.y)*(1.0-smoothstep(1.210,1.216,rest.y));
		float sleeve = smoothstep(0.207,0.213,abs(rest.x))*smoothstep(0.87,0.88,rest.y);
		float leg = smoothstep(0.09,0.10,rest.y)*(1.0-smoothstep(0.723,0.73,rest.y));
		// A fitted inner bodice covers the bust and hips. Its curved neckline
		// follows the character's rest frame even during turns.
		float neck_y = 1.352 + 0.031*smoothstep(0.0,0.097,abs(rest.x));
		float neckline = smoothstep(neck_y,neck_y+0.003,rest.y);
		float side = smoothstep(0.114,0.128,abs(rest.x))*(1.0-smoothstep(0.042,0.076,rest.z));
		float shoulders = max(neckline,max(side,1.0-smoothstep(-0.014,0.014,rest.z)))
			*smoothstep(1.195,1.21,rest.y);
		float exposed = has_skin ? max(max(waist,sleeve),max(leg,shoulders)) : 0.0;
		// Mirrored patches avoid sampling adjacent islands of the skin atlas.
		vec2 st = vec2(rest.x+0.57*rest.z,rest.y+0.29*rest.z);
		vec2 uv_skin = skin_patch.xy + skin_patch.zw*(abs(fract(st*vec2(8.7,6.9)+0.13)*2.0-1.0)*2.0-1.0);
		vec3 dermis = texture(skin_diffuse,uv_skin).rgb;
		vec3 detail = texture(skin_normal,uv_skin).rgb;
		float pore = (msd_hash(dot(floor(st*1150.0),vec2(1.0,327.0)))-0.5)*(1.0-smoothstep(0.0004,0.0014,pixel));
		float occlusion = smoothstep(0.0,0.005,-edge);
		dermis *= mix(vec3(0.29,0.19,0.16),vec3(0.96,0.91,0.88),occlusion)*(1.0+0.062*pore);
		lining = mix(lining,dermis,exposed);
		float rolled = 1.0 - smoothstep(0.0, 0.009, abs(edge - 0.003));
		float ridge = 1.0 - smoothstep(0.0005, 0.002 + aa, abs(edge - 0.0018));
		float grain = msd_hash(floor(along*607.0) + sign(offset)*12.0);
		float lip_light = offset > 0.0 ? 0.53 : 0.29;
		vec3 yarn = mix(vec3(0.36,0.325,0.26),vec3(0.86,0.82,0.73),grain);
		base *= 1.0 - 0.50*rolled;
		base = mix(base, yarn, ridge * lip_light * (0.53 + 0.47*grain));
		base = mix(base, lining, inside);

		// Unevenly broken warp threads, with a few surviving the pull.
		float bend = offset / max(half_width, 0.003);
		float warp = (along + offset*0.23 + 0.0028*bend*bend+0.0007*sin(201.0*offset+along*15.0))*158.0;
		float strand = floor(warp);
		float r = msd_hash(strand + 1.8);
		float thread = abs(fract(warp) - (0.25 + r*0.49)) / 158.0;
		float radius = 0.00020 + 0.00044*msd_hash(strand + 17.2);
		float span = r > 0.87 ? 0.09 : (0.001 + 0.014*msd_hash(strand + 7.0*sign(offset)));
		float fiber = (1.0-smoothstep(max(0.0,radius-aa),radius+aa,thread))
			* smoothstep(-span-aa, -span+aa, edge) * inside;
		float loose = (along - offset*0.39 + 0.0018*sin(240.0*offset+along*82.0))*255.0;
		float curl = abs(fract(loose)-0.5)/255.0;
		float fuzz = (1.0-smoothstep(0.0,0.00038+aa,curl))
			* smoothstep(-0.009*msd_hash(floor(loose))-aa,0.0,edge)*inside;
		// Feather the transition between the sculpt and the skin on the suit.
		// Stable bind-space grain preserves opaque depth sorting on mobile.
		float window = 1.0-smoothstep(0.015,0.024,length((rest.xy-vec2(0.0,1.135))*vec2(1.11,1.0)));
		fiber *= (1.0-merged)*(1.0-smoothstep(0.003,0.008,-edge));
		fuzz *= 1.0-merged;
		window *= smoothstep(0.002,0.011,-edge);
		float threshold = msd_hash(dot(floor(rest.xy*4200.0),vec2(1.0,569.0)));
		bool over_waist = rest.z>0.060 && rest.z<0.132;
		if (has_abdomen && over_waist && edge < -aa && window>threshold && max(fiber,0.63*fuzz)<0.39) {discard;}
		base = mix(base, yarn * (0.37 + 0.63*r), max(fiber,0.63*fuzz));
		ROUGHNESS = mix(ROUGHNESS, mix(0.79,0.57+pore*0.045,exposed*inside), max(inside, ridge));
		SPECULAR = mix(0.5,0.32,inside*exposed);
		METALLIC *= 1.0 - max(inside, ridge);
		NORMAL_MAP = mix(NORMAL_MAP,detail,inside*exposed);
		NORMAL_MAP_DEPTH = mix(NORMAL_MAP_DEPTH,0.31*exposed,inside);
		// The outer suit contains raised seams and overlapping trim. Neither
		// their vertex normals nor their UV tangents belong to exposed skin.
		float belly = waist*inside*smoothstep(0.003,0.040,rest.z)
			*(1.0-smoothstep(0.118,0.156,abs(rest.x)));
		if (!waist_layer && belly>0.0) {
			vec3 local_n = normalize(vec3(rest.x*8.8,(rest.y-1.135)*1.72,1.0));
			vec3 skin_n = normalize(mat3(VIEW_MATRIX)*torso_frame*local_n);
			vec3 up = mat3(VIEW_MATRIX)*torso_frame[1];
			vec3 skin_t = normalize(cross(up,skin_n));
			NORMAL = normalize(mix(NORMAL,skin_n,belly));
			TANGENT = normalize(mix(TANGENT,skin_t,belly));
			BINORMAL = normalize(mix(BINORMAL,cross(skin_n,skin_t),belly));
			NORMAL_MAP = mix(NORMAL_MAP,detail,belly);
			NORMAL_MAP_DEPTH = mix(NORMAL_MAP_DEPTH,0.19,belly);
		}
		if (waist_layer) {
			// Fine pore relief, warm subsurface tint in folds, and the baked
			// occlusion of the sculpted superior fold and umbilical stalk.
			float fine = (msd_cells(st*1420.0)-0.5)*(1.0-smoothstep(0.00036,0.0013,pixel));
			float pigment = msd_cells(st*144.0)*0.62+msd_cells(st*49.0)*0.38-0.5;
			float fleck = smoothstep(0.82,0.98,msd_cells(st*328.0));
			vec3 warmth = mix(vec3(1.0),vec3(0.92,0.58,0.49),COLOR.g);
			base = dermis*warmth*mix(vec3(1.0),vec3(0.16,0.055,0.041),COLOR.r);
			base *= 1.0+window*(pigment*0.13+fine*0.072-fleck*0.11);
			ROUGHNESS = 0.59+fine*0.08+0.14*COLOR.g;
			SPECULAR = 0.32*(1.0-COLOR.r);
			METALLIC = 0.0;
			NORMAL_MAP = detail;
			NORMAL_MAP_DEPTH = 0.19;
		}
	}
	if (wet_count > 0) {
		vec2 sheet = rest.xy+rest.z*vec2(0.67,-0.23);
		float wet = msd_wet_mask(rest, sheet);
		vec4 droplets = msd_droplets(sheet, wet, pixel);
		float drop = droplets.z;
		float glint = droplets.w;
		base *= mix(vec3(1.0),vec3(0.29,0.38,0.46),wet);
		base += wet*vec3(0.006,0.014,0.022)+drop*(0.06+glint*1.6)*vec3(0.65,0.89,1.0);
		ROUGHNESS = mix(ROUGHNESS,0.18-0.11*drop,wet);
		SPECULAR = mix(SPECULAR,0.87,wet);
		METALLIC *= 1.0-0.61*wet;
		NORMAL_MAP.xy += droplets.xy;
	}
	}
	// DEV_ONLY_BEGIN
	if (landing_preview != 0 && v_armor < 0.5) {
		vec4 region = landing_preview == 1 ? landing_hip_region : landing_thigh_region;
		float dist = length(vec3(abs(rest.x),rest.yz) - region.xyz);
		float w = clamp(landing_weight,0.0,1.0);
		vec3 cold = mix(vec3(0.015,0.08,0.95),vec3(0.0,0.94,0.67),smoothstep(0.0,0.42,w));
		vec3 hot = mix(vec3(1.0,0.78,0.015),vec3(1.0,0.035,0.01),smoothstep(0.68,1.0,w));
		vec3 heat = mix(cold,hot,smoothstep(0.42,0.68,w));
		float ink = smoothstep(0.0,0.045,w) * 0.84;
		float mark = 1.0 - smoothstep(0.008,0.010,dist);
		heat = mix(heat,vec3(0.008),mark);
		heat = mix(heat,vec3(1.0),1.0-smoothstep(0.005,0.007,dist));
		ink = max(ink,mark);
		base = mix(base,heat*0.24,ink);
		EMISSION = heat*ink;
		SPECULAR *= 1.0-ink;
		METALLIC *= 1.0-ink;
	}
	// DEV_ONLY_END
	ALBEDO = base;
}
