shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Stage 8: Superlevel_Galaxy / MF_ThinFilm_TechArt (SuperPrisma) / MF_S22ChromeCharacters PoC
// 0 = Camera-Stabilized Galaxy Parallax, 1 = Thin-Film Anodized Rainbow, 2 = Liquid Chrome
uniform int ml_fx_mode = 0;
uniform float ml_time = 0.0;

float ml_hash21(vec2 ml_p) {
	ml_p = fract(ml_p * vec2(123.34, 456.21));
	ml_p += dot(ml_p, ml_p + 45.32);
	return fract(ml_p.x * ml_p.y);
}

vec3 ml_iridescent(float ml_cos_theta, float ml_shift) {
	vec3 ml_phase = vec3(0.0, 0.33, 0.67);
	return 0.5 + 0.5 * cos(6.28318 * (ml_cos_theta * 1.45 + ml_shift + ml_phase));
}

void fragment() {
	vec3 ml_n = normalize(NORMAL);
	vec3 ml_v = normalize(VIEW);
	float ml_ndotv = max(dot(ml_n, ml_v), 0.0);

	if (ml_fx_mode == 0) {
		// Camera-stabilized screen-space nebula & crisp starfield parallax
		vec2 ml_suv = (SCREEN_UV - 0.5) * vec2(1.777, 1.0);
		vec2 ml_par1 = ml_suv * 5.0 + ml_n.xy * 0.18 + vec2(ml_time * 0.03, -ml_time * 0.02);
		vec2 ml_par2 = ml_suv * 12.0 + ml_n.xy * 0.32 - vec2(ml_time * 0.05, ml_time * 0.025);

		float ml_neb = sin(ml_par1.x * 2.4 + cos(ml_par1.y * 1.9)) * 0.5 + 0.5;
		float ml_neb2 = cos(ml_par1.y * 3.1 - sin(ml_par1.x * 2.1)) * 0.5 + 0.5;
		vec3 ml_neb_col = mix(vec3(0.03, 0.02, 0.14), vec3(0.32, 0.09, 0.58), pow(ml_neb, 1.8));
		ml_neb_col = mix(ml_neb_col, vec3(0.08, 0.54, 0.88), pow(ml_neb2, 2.8) * 0.65);

		vec2 ml_gv = fract(ml_par2) - 0.5;
		vec2 ml_id = floor(ml_par2);
		float ml_star_rnd = ml_hash21(ml_id);
		float ml_star = smoothstep(0.14, 0.01, length(ml_gv - (ml_star_rnd - 0.5) * 0.55)) * step(0.56, ml_star_rnd);
		float ml_rim = pow(1.0 - ml_ndotv, 2.5);

		ALBEDO = vec3(0.02, 0.02, 0.08);
		ROUGHNESS = 0.25;
		METALLIC = 0.25;
		EMISSION = ml_neb_col * 0.72 + vec3(1.0, 0.96, 1.0) * ml_star * 2.4 + vec3(0.45, 0.34, 1.0) * ml_rim * 0.75;
	} else if (ml_fx_mode == 1) {
		// Thin-Film Interference / SuperPrisma Anodized Rainbow
		vec3 ml_film = ml_iridescent(1.0 - ml_ndotv, UV.y * 0.35 + ml_time * 0.12);
		ALBEDO = mix(vec3(0.18, 0.22, 0.32), ml_film, 0.88);
		ROUGHNESS = 0.14;
		METALLIC = 0.90;
		CLEARCOAT = 0.95;
		CLEARCOAT_ROUGHNESS = 0.06;
		EMISSION = ml_film * (0.18 + pow(1.0 - ml_ndotv, 2.2) * 0.65);
	} else {
		// Liquid Chrome (MF_S22ChromeCharacters) with synthetic studio softbox reflection
		vec3 ml_r = reflect(-ml_v, ml_n);
		float ml_ripple = sin(ml_n.x * 9.0 + ml_time * 1.4) * sin(ml_n.y * 9.0 - ml_time * 1.1) * 0.03;
		float ml_horiz = smoothstep(-0.25, 0.35, ml_r.y + ml_ripple * 2.0);
		vec3 ml_sky_refl = mix(vec3(0.14, 0.20, 0.32), vec3(0.76, 0.88, 1.0), ml_horiz);
		float ml_softbox_1 = smoothstep(0.55, 0.88, dot(normalize(ml_r), normalize(vec3(-0.4, 0.7, 0.55))));
		float ml_softbox_2 = smoothstep(0.68, 0.92, dot(normalize(ml_r), normalize(vec3(0.55, 0.35, 0.4))));
		vec3 ml_chrome_refl = ml_sky_refl + vec3(0.95, 0.98, 1.0) * ml_softbox_1 * 0.85 + vec3(0.35, 0.82, 1.0) * ml_softbox_2 * 0.65;

		ALBEDO = vec3(0.86, 0.90, 0.95);
		ROUGHNESS = clamp(0.06 + ml_ripple, 0.02, 0.15);
		METALLIC = 1.0;
		CLEARCOAT = 1.0;
		CLEARCOAT_ROUGHNESS = 0.02;
		EMISSION = ml_chrome_refl * 0.55;
	}
}
