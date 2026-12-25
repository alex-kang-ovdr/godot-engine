// MultiMesh version of Kepler3D module_vertex_mask.gdshader (see shaders/kepler/).
//
// Same asset contract, same vertex math, same uniform names:
//   COLOR.r  = yaw (turret assembly) weight, also isolates the reactor core
//   COLOR.gba = barrel 0/1/2 masks (hinge swivel, translation, recoil)
//
// What changes: the original gets `yaw`, `recoil_offsets` and `piece_recoil` from GDScript
// every frame, per material. Here they come per instance from INSTANCE_CUSTOM and are
// rebuilt on the GPU with the original rules, so the CPU only writes on events:
//   INSTANCE_CUSTOM = (yaw_from, yaw_to, t_aim, t_fire)
//   yaw    = Flight rotate_toward(heading, target, turret_slew * dt), integrated in closed form
//   stroke = AtlasSprite.recoil_offset(recoil_distance, recoil_time, age, recoil_kick)
//            for barrel k: age = kepler_sim_time - t_fire - barrel_fire_delay[k]
//   offset = ModuleVisual.recoil_vector(k, stroke)  (recoil_axes[k] * min(stroke, recoil_max[k]))
//
// PBR extension for the Material Studio "after" GLBs (glTF semantics, factor * texture):
// orm_texture (G = roughness, B = metallic), normal_texture, emission_texture, uv set select.
// With the default white textures the output equals the original shader.
shader_type spatial;

global uniform float kepler_sim_time;

// --- Original module_vertex_mask uniforms (names kept) ---
uniform vec4 base_color : source_color = vec4(1.0);
uniform sampler2D base_texture : source_color, hint_default_white, filter_linear_mipmap;
uniform vec4 emission_color : source_color = vec4(0.0);
uniform float metalness = 0.0;
uniform float surface_roughness = 0.5;
uniform mat3 barrel_origins;
uniform mat3 barrel_translations;
uniform vec3 barrel_angles = vec3(0.0);
uniform vec3 core_vibration = vec3(0.0);
uniform vec4 core_glow : source_color = vec4(0.0);
uniform float core_activity = 1.0;
uniform float reveal = 1.0;
uniform int sprite_layer = -1;
uniform bool show_mask = false;

// --- Per-kind motion (replaces per-frame yaw / recoil_offsets / piece_recoil) ---
uniform float turret_slew = 2.6;                         // rad/s, Flight "turret_slew"
uniform mat3 recoil_axes;                                // column k = unit recoil direction of barrel k
uniform vec3 recoil_max = vec3(0.0);                     // |RecoilPivot - Muzzle| - 0.005 per barrel
uniform float recoil_distance = 0.2;                     // PartTuning RECOIL[kind]
uniform float recoil_time = 0.315;
uniform float recoil_kick = 0.055;
uniform vec3 barrel_fire_delay = vec3(0.0, 0.16, 0.32);  // burst: k * burst_interval, volley: 0
uniform int recoil_mode = 0;                             // 0 barrel_only, 1 weapon_piece, 2 none

// --- PBR extension ---
uniform sampler2D orm_texture : hint_default_white, filter_linear_mipmap;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap;
uniform bool use_normal_texture = false;
uniform float normal_scale = 1.0;
uniform sampler2D emission_texture : source_color, hint_default_white, filter_linear_mipmap;
uniform bool use_uv2 = false;

vec3 turn_y(vec3 point, float angle) {
	float s = sin(angle);
	float c = cos(angle);
	return vec3(c * point.x + s * point.z, point.y, -s * point.x + c * point.z);
}

// AtlasSprite.recoil_offset (MobileSuit._recoil_curve_offset), unchanged.
float recoil_offset(float distance, float duration, float age, float kick_seconds) {
	if (age < 0.0 || duration <= 0.0 || age >= duration) {
		return 0.0;
	}
	float kick_time = min(kick_seconds, duration * 0.95);
	if (age <= kick_time) {
		return distance * (0.18 + 0.82 * (1.0 - pow(1.0 - age / kick_time, 2.0)));
	}
	return distance * pow((duration - age) / (duration - kick_time), 2.0);
}

void vertex() {
	vec4 c = INSTANCE_CUSTOM;

	// yaw: shortest arc at turret_slew, same closed form as TurretField.yaw_at().
	float d = mod(c.y - c.x + PI, TAU) - PI;
	float yaw = c.x + sign(d) * clamp((kepler_sim_time - c.z) * turret_slew, 0.0, abs(d));

	// recoil strokes -> ModuleVisual.recoil_vector / housing_offset
	vec3 age = vec3(kepler_sim_time - c.w) - barrel_fire_delay;
	vec3 stroke = vec3(
		recoil_offset(recoil_distance, recoil_time, age.x, recoil_kick),
		recoil_offset(recoil_distance, recoil_time, age.y, recoil_kick),
		recoil_offset(recoil_distance, recoil_time, age.z, recoil_kick));
	vec3 travel = min(stroke, recoil_max) * step(vec3(1.0e-9), stroke);
	mat3 recoil_offsets = mat3(0.0);
	vec3 piece_recoil = vec3(0.0);
	if (recoil_mode == 0) {
		recoil_offsets = mat3(recoil_axes[0] * travel.x, recoil_axes[1] * travel.y, recoil_axes[2] * travel.z);
	} else if (recoil_mode == 1) {
		// Vector3.max_axis_index(): first axis wins ties.
		int i = stroke.x >= stroke.y ? (stroke.x >= stroke.z ? 0 : 2) : (stroke.y >= stroke.z ? 1 : 2);
		piece_recoil = recoil_axes[i] * travel[i];
	}

	// ---- original module_vertex_mask vertex() from here ----
	float angle = yaw * COLOR.r;
	float swivel = sprite_layer < 0 ? -dot(COLOR.gba, barrel_angles) : 0.0;
	vec3 hinge = barrel_origins * COLOR.gba;
	VERTEX = hinge + turn_y(VERTEX - hinge, swivel);
	if (sprite_layer < 0) VERTEX += barrel_translations * COLOR.gba;
	VERTEX += recoil_offsets * COLOR.gba + piece_recoil * COLOR.r;
	VERTEX = turn_y(VERTEX, angle) + core_vibration * COLOR.r;
	NORMAL = turn_y(NORMAL, angle + swivel);
	TANGENT = turn_y(TANGENT, angle + swivel);
	BINORMAL = turn_y(BINORMAL, angle + swivel);
}

void fragment() {
	vec2 uv = use_uv2 ? UV2 : UV;
	if (sprite_layer >= 0) {
		int layer = COLOR.g > 0.5 ? 2 : (COLOR.b > 0.5 ? 3 : (COLOR.a > 0.5 ? 4 : (COLOR.r > 0.5 ? 1 : 0)));
		if (layer != sprite_layer) discard;
	}
	float dither = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
	if (reveal < dither) {
		discard;
	}
	vec3 painted = base_color.rgb * texture(base_texture, uv).rgb;
	vec3 mask_hue = vec3(0.09) + COLOR.r * vec3(0.44, 0.14, 0.05)
		+ COLOR.g * vec3(0.13, 0.68, 0.17)
		+ COLOR.b * vec3(0.03, 0.28, 0.85)
		+ COLOR.a * vec3(0.66, 0.11, 0.5);
	vec4 orm = texture(orm_texture, uv);
	ALBEDO = show_mask ? clamp(mask_hue, vec3(0.0), vec3(1.0)) : painted;
	METALLIC = show_mask ? 0.0 : metalness * orm.b;
	ROUGHNESS = show_mask ? 0.72 : surface_roughness * orm.g;
	if (use_normal_texture && !show_mask) {
		NORMAL_MAP = texture(normal_texture, uv).rgb;
		NORMAL_MAP_DEPTH = normal_scale;
	}
	EMISSION = show_mask ? mask_hue * 0.24
		: emission_color.rgb * texture(emission_texture, uv).rgb * mix(1.0, core_activity, COLOR.r) + core_glow.rgb * COLOR.r;
}
