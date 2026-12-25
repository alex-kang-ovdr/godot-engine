// World-aligned prototype grid approximating the UE sample's M_PrototypeGrid / MF_ProcGrid
// (10 cm minor cells, 100 cm major cells, triplanar). Used only by the Godot reconstruction.
shader_type spatial;

uniform vec3 base_color : source_color = vec3(0.50, 0.50, 0.52);
uniform vec3 line_color : source_color = vec3(0.12, 0.12, 0.13);
uniform float minor_cell = 0.1;
uniform float major_cell = 1.0;
uniform float minor_width = 0.006;
uniform float major_width = 0.016;

varying vec3 world_pos;
varying vec3 world_nrm;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float grid_lines(vec2 p, float cell, float width) {
	vec2 g = abs(fract(p / cell + 0.5) - 0.5) * cell;
	float d = min(g.x, g.y);
	float aa = fwidth(d) * 1.5 + 1e-5;
	return 1.0 - smoothstep(width * 0.5, width * 0.5 + aa, d);
}

void fragment() {
	vec3 n = abs(world_nrm);
	vec2 uv = n.x > n.y && n.x > n.z ? world_pos.zy : (n.y > n.z ? world_pos.xz : world_pos.xy);
	float minor = grid_lines(uv, minor_cell, minor_width) * 0.35;
	float major = grid_lines(uv, major_cell, major_width);
	float l = max(minor, major);
	ALBEDO = mix(base_color, line_color, l);
	ROUGHNESS = 0.85;
	METALLIC = 0.0;
}
