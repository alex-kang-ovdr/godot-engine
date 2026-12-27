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

#include "res://addons/playforge_material_deform/shaders/interaction.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/damage.gdshaderinc"
#include "res://addons/playforge_material_deform/shaders/wetness.gdshaderinc"
varying vec3 rest;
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
	strain = 0.0;
	if (deform_interaction_enabled) {
		msd_contact_vertex(rest, pattern(rest)-pattern(press_center), 0.0,
			transpose(mat3(MODEL_MATRIX)), VERTEX, strain);
	}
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
	if (deform_interaction_enabled) {
		msd_contact_fragment(rest, surface_p-pattern(press_center), dx, dy, VERTEX,
			mat3(VIEW_MATRIX), strain, 0.0, NORMAL, NORMAL_MAP, base);
	}
	if (deform_damage_enabled && cut_count > 0) {
		for (int cut = 0; cut < cut_count; cut++) {
			if(bounds[cut].w<=0.0) {continue;}
			float repair = closure[cut];
			vec3 delta = rest - bounds[cut].xyz;
			if (dot(delta,delta) > bounds[cut].w * bounds[cut].w) {
				continue;
			}
			int first = cut * MSD_PATH_SAMPLES;
			if (paths[first].w<0.0) {
				vec3 rel=surface_p-pattern(bounds[cut].xyz);
				msd_round_cut(rel, cut, repair, overlap, edge, along, offset, half_width);
				continue;
			}
			float total = paths[first + MSD_PATH_SAMPLES - 1].w;
			float nearest = 0.0049;
			float arc = 0.0;
			float side = 0.0;
			for (int i = 0; i < MSD_PATH_SAMPLES - 1; i++) {
				vec4 a = paths[first+i];
				vec4 b = paths[first+i+1];
				msd_nearest_segment(surface_p, face, vec4(pattern(a.xyz), a.w), vec4(pattern(b.xyz), b.w), nearest, arc, side);
			}
			if (nearest >= 0.0049) {
				continue;
			}
			msd_stroke_cut(nearest, arc, side, total, cut, repair, overlap, edge, along, offset, half_width);
		}

		float merged = smoothstep(1.0,1.8,overlap);
		edge -= 0.006*merged;
		// Raise each folded lip above the recess. Use the view-space surface
		// gradient so the relief responds to the lights as the actor moves.
		float roll = 1.0 - smoothstep(0.0, 0.007, abs(edge - 0.003));
		float height = 0.0019*roll - 0.0022*(1.0 - smoothstep(-0.004, 0.001, edge));
		vec3 lip_normal = msd_relief_normal(VERTEX, NORMAL, height);
		if (edge < 0.018) {
			NORMAL = lip_normal;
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
			float r, fiber, fuzz;
			msd_cut_threads(along, offset, half_width, aa, edge, inside, merged, r, fiber, fuzz);
			// Feather the transition between the sculpt and the skin on the suit.
			// Stable bind-space grain preserves opaque depth sorting on mobile.
			float window = 1.0-smoothstep(0.015,0.024,length((rest.xy-vec2(0.0,1.135))*vec2(1.11,1.0)));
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
	}
	if (waist_layer && (!deform_damage_enabled || edge >= 0.011 || abs(rest.x)>0.069)) {discard;}
	if (deform_wetness_enabled && wet_count > 0) {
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
	ALBEDO = base;
}
