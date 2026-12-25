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
uniform int cut_count = 0;
uniform float closure[8];
uniform vec4 bounds[8]; // bind-space bounding spheres
uniform vec4 paths[72]; // 9 evenly spaced points per stroke, w = arc length
uniform int wet_count = 0;
uniform vec4 wet_spots[16];
uniform float wet_time = 0.0;
uniform vec3 press_center;
uniform vec3 press_offset;
uniform bool pull_active = false;
uniform vec3 pull_center;
uniform float pull_radius = 0.031;
uniform float pull_limit = 0.072;
uniform vec3 pull_offsets[9];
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
	strain = 0.0;
	if (dot(press_offset,press_offset)>0.0) {
		float r=length(pattern(rest)-pattern(press_center))/0.085;
		float dent=exp(-6.2*r*r);
		float rim=0.14*exp(-26.0*(r-0.64)*(r-0.64));
		float damp = mix(1.0, 0.15, smoothstep(0.35, 0.65, v_armor));
		vec3 offset=press_offset*(dent-rim)*(1.0-smoothstep(0.78,1.0,r))*damp;
		VERTEX+=transpose(mat3(MODEL_MATRIX))*offset;
	}
	if (pull_active && v_armor < 0.5) {
		vec3 delta = rest-pull_center;
		float ring = min(length(delta)*(8.0/pull_radius),8.0);
		int i = min(int(ring),7);
		vec3 drag = mix(pull_offsets[i],pull_offsets[i+1],ring-float(i));
		strain = clamp(length(drag)/pull_limit,0.0,1.0);
		// The nine simulated rings are world-space displacements.
		VERTEX += transpose(mat3(MODEL_MATRIX))*drag;
	}
	// 갑옷 파츠 충격 지점에 실제 3D 찌그러짐(함몰 + 외곽 융기)을 적용한다.
	if (v_armor > 0.5 && cut_count > 0) {
		float dent_disp = 0.0;
		for (int cut = 0; cut < cut_count; cut++) {
			if (bounds[cut].w <= 0.0) { continue; }
			vec3 delta = rest - bounds[cut].xyz;
			if (dot(delta, delta) > bounds[cut].w * bounds[cut].w) { continue; }
			float strength = 1.0 - closure[cut];
			int first = cut * 9;
			float dist = 1.0;
			if (paths[first].w < 0.0) {
				dist = length(delta);
			} else {
				float nearest = 0.01;
				for (int i = 0; i < 8; i++) {
					vec3 a = paths[first + i].xyz;
					vec3 ab = paths[first + i + 1].xyz - a;
					float t = clamp(dot(rest - a, ab) / max(dot(ab, ab), 1e-10), 0.0, 1.0);
					nearest = min(nearest, dot(rest - (a + t * ab), rest - (a + t * ab)));
				}
				dist = sqrt(nearest);
			}
			float bowl = exp(-dist * dist / (0.022 * 0.022));
			float ridge = exp(-pow((dist - 0.030) / 0.010, 2.0));
			dent_disp += (-0.0095 * bowl + 0.0030 * ridge) * strength;
		}
		float nl = length(NORMAL);
		vec3 n_loc = nl > 1e-5 ? (NORMAL / nl) : vec3(0.0, 0.0, 1.0);
		VERTEX += n_loc * clamp(dent_disp, -0.014, 0.0045);
	}
}

float hash(float x) {
	x = fract(x * 0.1031);
	x *= x + 33.33;
	return fract(x * (x + x));
}

float fiber_noise(float x) {
	float i = floor(x);
	float f = fract(x);
	return mix(hash(i), hash(i + 1.0), f * f * (3.0 - 2.0*f)) - 0.5;
}

float cells(vec2 p) {
	vec2 i=floor(p);
	vec2 f=fract(p);
	f=f*f*(3.0-2.0*f);
	float h=dot(i,vec2(1.0,317.0));
	return mix(mix(hash(h),hash(h+1.0),f.x),mix(hash(h+317.0),hash(h+318.0),f.x),f.y);
}

void fragment() {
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
				float jitter = fiber_noise(arc * 95.0) * 0.0022 + fiber_noise(arc * 240.0) * 0.0010;
				float j_dist = abs(dist + jitter);
				float g_w = 0.0034;
				float g_core = (1.0 - smoothstep(g_w * 0.32, g_w, j_dist)) * strength;
				float g_bevel = (1.0 - smoothstep(g_w * 0.65, g_w * 2.8, abs(j_dist - g_w * 1.15))) * strength;
				dent_h -= 0.0045 * g_core;
				float chip_n = cells(vec2(arc * 190.0, side * 12.0)) * 0.6 + fiber_noise(arc * 155.0 + side * 7.0) * 0.5;
				float chip = (1.0 - smoothstep(0.0048, 0.0135 + 0.005 * chip_n, j_dist)) * smoothstep(0.05, 0.40, chip_n + 0.38) * strength;
				float s1 = (1.0 - smoothstep(0.0005, 0.0018, abs(dist - 0.0075 - fiber_noise(arc * 78.0) * 0.0025))) * smoothstep(0.0, 0.42, hash(floor(arc * 24.0) + 3.1));
				float s2 = (1.0 - smoothstep(0.0005, 0.0016, abs(dist - 0.0135 - fiber_noise(arc * 92.0 + 4.0) * 0.0028))) * smoothstep(0.10, 0.52, hash(floor(arc * 29.0) + 9.7));
				float s3 = (1.0 - smoothstep(0.0004, 0.0015, abs(dist - 0.0195 - fiber_noise(arc * 68.0 - 2.0) * 0.0026))) * smoothstep(0.18, 0.58, hash(floor(arc * 26.0) + 5.4));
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
			float mottling = cells(sheet*41.0)*0.14+cells(sheet*154.0)*0.08;
			float wet = 0.0;
			for (int j=0;j<wet_count;j++) {
				vec3 d = rest-wet_spots[j].xyz;
				d.y = (d.y+0.014)*0.84;
				float r = length(d)*9.0 + mottling;
				wet = max(wet,wet_spots[j].w*(1.0-smoothstep(0.61,1.16,r)));
			}
			base *= mix(vec3(1.0),vec3(0.45,0.52,0.58),wet);
			ROUGHNESS = mix(ROUGHNESS,0.12,wet);
			SPECULAR = mix(SPECULAR,0.92,wet);
		}
	} else {
	if (dot(press_offset,press_offset)>0.0) {
		// Smooth normal slope in the undeformed surface frame.
		vec3 rel=surface_p-pattern(press_center);
		float r=length(rel)/0.085;
		float dent=exp(-6.2*r*r);
		float rim=0.14*exp(-26.0*(r-0.64)*(r-0.64));
		float slope=(-12.4*r*dent+52.0*(r-0.64)*rim)*(1.0-smoothstep(0.78,1.0,r));
		vec3 view_push=mat3(VIEW_MATRIX)*press_offset;
		float amount=-dot(view_push,NORMAL)/0.085;
		vec3 radial=dFdx(VERTEX)*dot(rel,dx)/max(dot(dx,dx),1e-10)
			+dFdy(VERTEX)*dot(rel,dy)/max(dot(dy,dy),1e-10);
		radial-=NORMAL*dot(radial,NORMAL);
		NORMAL=normalize(NORMAL+radial/max(length(radial),0.0001)*slope*amount);
		base*=1.0-0.55*max(amount,0.0)*dent;
	}
	if (pull_active) {
		// Preserve a visible pinch even on panels coarser than the grab radius.
		vec3 rel=rest-pull_center;
		float r=length(rel)/pull_radius;
		float tension=clamp(length(pull_offsets[0])/pull_limit,0.0,1.0);
		float pinch=(1.0-smoothstep(0.0,1.0,r))*tension;
		float angle=atan(rel.y+rel.z*0.42,rel.x+0.00001);
		float pleat=cos(angle*9.0+r*3.0);
		base*=1.0+pinch*(0.25*pleat-0.29);
		vec3 facet=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
		NORMAL=normalize(mix(NORMAL,faceforward(facet,-NORMAL,facet),min(strain,pinch)*0.7));
		NORMAL_MAP.xy+=vec2(cos(angle),sin(angle))*pinch*(0.40+0.14*pleat);
	}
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
		float s = arc + float(cut) * 1.317;
		float u = arc / total;
		float taper = pow(max(4.0*u*(1.0-u), 0.0), 0.72);
		// Width is half the original for both short and capped cuts.
		float width = 0.5 * min(0.029, (total / 0.70) * 0.115) * taper * (1.0-repair);
		float drift = fiber_noise(s*58.0)*0.22;
		float fray = fiber_noise(s*119.0 + side*4.0) * 0.27
			+ fiber_noise(s*383.0 + side*9.0) * 0.16;
		float lip = width * (1.0 + drift*side + fray);
		float zip = smoothstep(0.0,0.27,repair-0.73*(1.0-abs(u*2.0-1.0)));
		float distance_to_lip = sqrt(nearest) - lip + 0.021*zip;
		// Suppress internal seams where two open cuts meet.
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
		float folds = fiber_noise(along * 47.0 + offset * 16.0);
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
		float pore = (hash(dot(floor(st*1150.0),vec2(1.0,327.0)))-0.5)*(1.0-smoothstep(0.0004,0.0014,pixel));
		float occlusion = smoothstep(0.0,0.005,-edge);
		dermis *= mix(vec3(0.29,0.19,0.16),vec3(0.96,0.91,0.88),occlusion)*(1.0+0.062*pore);
		lining = mix(lining,dermis,exposed);
		float rolled = 1.0 - smoothstep(0.0, 0.009, abs(edge - 0.003));
		float ridge = 1.0 - smoothstep(0.0005, 0.002 + aa, abs(edge - 0.0018));
		float grain = hash(floor(along*607.0) + sign(offset)*12.0);
		float lip_light = offset > 0.0 ? 0.53 : 0.29;
		vec3 yarn = mix(vec3(0.36,0.325,0.26),vec3(0.86,0.82,0.73),grain);
		base *= 1.0 - 0.50*rolled;
		base = mix(base, yarn, ridge * lip_light * (0.53 + 0.47*grain));
		base = mix(base, lining, inside);

		// Unevenly broken warp threads, with a few surviving the pull.
		float bend = offset / max(half_width, 0.003);
		float warp = (along + offset*0.23 + 0.0028*bend*bend+0.0007*sin(201.0*offset+along*15.0))*158.0;
		float strand = floor(warp);
		float r = hash(strand + 1.8);
		float thread = abs(fract(warp) - (0.25 + r*0.49)) / 158.0;
		float radius = 0.00020 + 0.00044*hash(strand + 17.2);
		float span = r > 0.87 ? 0.09 : (0.001 + 0.014*hash(strand + 7.0*sign(offset)));
		float fiber = (1.0-smoothstep(max(0.0,radius-aa),radius+aa,thread))
			* smoothstep(-span-aa, -span+aa, edge) * inside;
		float loose = (along - offset*0.39 + 0.0018*sin(240.0*offset+along*82.0))*255.0;
		float curl = abs(fract(loose)-0.5)/255.0;
		float fuzz = (1.0-smoothstep(0.0,0.00038+aa,curl))
			* smoothstep(-0.009*hash(floor(loose))-aa,0.0,edge)*inside;
		// Feather the transition between the sculpt and the skin on the suit.
		// Stable bind-space grain preserves opaque depth sorting on mobile.
		float window = 1.0-smoothstep(0.015,0.024,length((rest.xy-vec2(0.0,1.135))*vec2(1.11,1.0)));
		fiber *= (1.0-merged)*(1.0-smoothstep(0.003,0.008,-edge));
		fuzz *= 1.0-merged;
		window *= smoothstep(0.002,0.011,-edge);
		float threshold = hash(dot(floor(rest.xy*4200.0),vec2(1.0,569.0)));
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
			float fine = (cells(st*1420.0)-0.5)*(1.0-smoothstep(0.00036,0.0013,pixel));
			float pigment = cells(st*144.0)*0.62+cells(st*49.0)*0.38-0.5;
			float fleck = smoothstep(0.82,0.98,cells(st*328.0));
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
		float mottling = cells(sheet*41.0)*0.14+cells(sheet*154.0)*0.08;
		float wet = 0.0;
		for (int j=0;j<wet_count;j++) {
			vec3 d = rest-wet_spots[j].xyz;
			d.y = (d.y+0.014)*0.84;
			float r = length(d)*9.0 + mottling;
			wet = max(wet,wet_spots[j].w*(1.0-smoothstep(0.61,1.16,r)));
		}
		vec2 grid = sheet*vec2(92.0,71.0);
		float column = hash(floor(grid.x));
		grid.y += wet_time*step(0.65,column)*column*1.45;
		float id = dot(floor(grid),vec2(1.0,307.0));
		vec2 bead = fract(grid)-0.5 + (vec2(hash(id),hash(id+8.1))-0.5)*0.48;
		float radius = 0.065+hash(id+1.78)*0.16;
		float aa = min(0.17,pixel*69.0);
		float drop = (1.0-smoothstep(radius-aa,radius+aa,length(bead)))
			*smoothstep(0.22,0.7,hash(id+4.31))*wet*(1.0-smoothstep(0.0016,0.004,pixel));
		float glint = pow(max(0.0,1.0-length(bead/radius-vec2(-0.32,0.38))),3.0);
		base *= mix(vec3(1.0),vec3(0.29,0.38,0.46),wet);
		base += wet*vec3(0.006,0.014,0.022)+drop*(0.06+glint*1.6)*vec3(0.65,0.89,1.0);
		ROUGHNESS = mix(ROUGHNESS,0.18-0.11*drop,wet);
		SPECULAR = mix(SPECULAR,0.87,wet);
		METALLIC *= 1.0-0.61*wet;
		NORMAL_MAP.xy += 0.32*drop*bead/radius;
	}
	}
	ALBEDO = base;
}
