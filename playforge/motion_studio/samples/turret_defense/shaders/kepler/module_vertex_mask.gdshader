// Verbatim copy of Kepler3D godot/scripts/module_vertex_mask.gdshader (Kepler3D_20261206_8f9e372).
// Kept unmodified as the single-instance reference; tests/kepler_parity.gd renders it against
// kepler_module_mask_instanced.gdshader and requires identical pixels.
shader_type spatial;

uniform vec4 base_color : source_color = vec4(1.0);
uniform sampler2D base_texture : source_color, hint_default_white, filter_linear_mipmap;
uniform vec4 emission_color : source_color = vec4(0.0);
uniform float metalness = 0.0;
uniform float surface_roughness = 0.5;
uniform float yaw = 0.0;
uniform mat3 recoil_offsets;
uniform mat3 barrel_origins;
uniform mat3 barrel_translations;
uniform vec3 barrel_angles = vec3(0.0);
uniform vec3 piece_recoil = vec3(0.0);
uniform vec3 core_vibration = vec3(0.0);
uniform vec4 core_glow : source_color = vec4(0.0);
uniform float core_activity = 1.0;
uniform float reveal = 1.0;
uniform int sprite_layer = -1;
uniform bool show_mask = false;

vec3 turn_y(vec3 point, float angle) {
	float s = sin(angle);
	float c = cos(angle);
	return vec3(c * point.x + s * point.z, point.y, -s * point.x + c * point.z);
}

void vertex() {
	// R rotates the assembly and isolates the vibrating reactor core. G/B/A select the barrels.
	float angle = yaw * COLOR.r;
	// Single north-facing images are baked at rest. The 3D view applies the same hinge transform at runtime.
	float swivel = sprite_layer < 0 ? -dot(COLOR.gba, barrel_angles) : 0.0;
	vec3 hinge = barrel_origins * COLOR.gba;
	VERTEX = hinge + turn_y(VERTEX - hinge, swivel);
	if (sprite_layer < 0) VERTEX += barrel_translations * COLOR.gba;
	VERTEX += recoil_offsets * COLOR.gba + piece_recoil * COLOR.r;
	VERTEX = turn_y(VERTEX, angle) + core_vibration * COLOR.r;
	NORMAL = turn_y(NORMAL, angle+swivel);
	TANGENT = turn_y(TANGENT, angle+swivel);
	BINORMAL = turn_y(BINORMAL, angle+swivel);
}

void fragment() {
	if (sprite_layer >= 0) {
		int layer = COLOR.g > 0.5 ? 2 : (COLOR.b > 0.5 ? 3 : (COLOR.a > 0.5 ? 4 : (COLOR.r > 0.5 ? 1 : 0)));
		if (layer != sprite_layer) discard;
	}
	float dither = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
	if (reveal < dither) {
		discard;
	}
	vec3 painted = base_color.rgb * texture(base_texture, UV).rgb;
	vec3 mask_hue = vec3(0.09) + COLOR.r * vec3(0.44, 0.14, 0.05)
		+ COLOR.g * vec3(0.13, 0.68, 0.17)
		+ COLOR.b * vec3(0.03, 0.28, 0.85)
		+ COLOR.a * vec3(0.66, 0.11, 0.5);
	ALBEDO = show_mask ? clamp(mask_hue, vec3(0.0), vec3(1.0)) : painted;
	METALLIC = show_mask ? 0.0 : metalness;
	ROUGHNESS = show_mask ? 0.72 : surface_roughness;
	EMISSION = show_mask ? mask_hue * 0.24
		: emission_color.rgb * mix(1.0, core_activity, COLOR.r) + core_glow.rgb * COLOR.r;
}
