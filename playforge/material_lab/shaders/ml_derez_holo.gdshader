shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Stage 7: CharacterDeRezShader PoC
// Holographic voxel wipe + glowing edge + scanline fresnel + dither discard
uniform vec4 ml_body_color : source_color = vec4(0.14, 0.20, 0.30, 1.0);
uniform vec4 ml_holo_color : source_color = vec4(0.14, 0.92, 1.0, 1.0);
uniform vec4 ml_grid_color : source_color = vec4(0.35, 0.65, 1.0, 1.0);
uniform float ml_wipe_height : hint_range(-1.5, 1.5) = 0.12;
uniform float ml_time = 0.0;

varying vec3 ml_local_p;

void vertex() {
	ml_local_p = VERTEX;
}

float ml_hash31(vec3 ml_p) {
	ml_p = fract(ml_p * vec3(443.897, 441.423, 437.195));
	ml_p += dot(ml_p, ml_p.yzx + 19.19);
	return fract((ml_p.x + ml_p.y) * ml_p.z);
}

void fragment() {
	// Quantized voxel cells for Source DeRez cube dissolution
	vec3 ml_voxel = floor(ml_local_p * 14.0);
	float ml_rnd = ml_hash31(ml_voxel);
	float ml_wipe = ml_local_p.y - ml_wipe_height + (ml_rnd - 0.5) * 0.32;

	if (ml_wipe > 0.22) {
		discard;
	}

	float ml_edge = smoothstep(-0.08, 0.16, ml_wipe);
	float ml_scan = 0.5 + 0.5 * sin(ml_local_p.y * 85.0 - ml_time * 8.0);
	float ml_fres = pow(1.0 - max(dot(normalize(NORMAL), normalize(VIEW)), 0.0), 2.4);

	vec3 ml_voxel_wire = step(0.86, fract(ml_local_p * 14.0)) * ml_grid_color.rgb;
	vec3 ml_holo_glow = mix(ml_holo_color.rgb, vec3(0.95, 1.0, 1.0), ml_edge) * (1.2 + 0.8 * ml_scan + ml_fres);

	ALBEDO = mix(ml_body_color.rgb, ml_holo_color.rgb * 0.4, ml_edge);
	ROUGHNESS = mix(0.38, 0.12, ml_edge);
	METALLIC = mix(0.2, 0.85, ml_edge);
	EMISSION = ml_holo_glow * ml_edge * 2.2 + ml_voxel_wire * 0.45 + ml_holo_color.rgb * ml_fres * 0.45;
}
