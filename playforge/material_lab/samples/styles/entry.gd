extends RefCounted

# [shape, pattern expression, dark color, light color, accent, metallic, roughness, glow, alpha, description]
const STYLE_DATA := {
	"Ravenesque_MaterialPack": ["cloth", "0.5 + 0.5 * sin((UV.x * 17.0 + UV.y * 11.0 + n * 0.7) * 6.283 + t)", "vec3(0.08, 0.11, 0.16)", "vec3(0.58, 0.31, 0.18)", "vec3(0.94, 0.73, 0.40)", 0.08, 0.82, 0.05, 1.0, "Painterly earth camo with woven silk glints"],
	"F_MED_Dazzle": ["body", "1.0 - smoothstep(mix(0.12, 0.31, NdotL), mix(0.17, 0.36, NdotL), length((fract(UV * vec2(38.0, 26.0)) - 0.5)))", "vec3(0.035, 0.045, 0.12)", "vec3(0.94, 0.90, 0.76)", "vec3(0.95, 0.12, 0.48)", 0.0, 0.9, 0.08, 1.0, "Actual screen-like halftone dots over a comic ink base"],
	"F_MED_IndieBucket": ["body", "smoothstep(0.31, 0.43, NdotL + 0.13 * sin(t + UV.y * 5.0))", "vec3(0.035, 0.07, 0.12)", "vec3(0.18, 0.78, 0.88)", "vec3(1.0, 0.42, 0.13)", 0.05, 0.76, 0.12, 1.0, "Three-tone comic shading with a warm gradient edge"],
	"M_MED_Teriyaki_Fish_Toon": ["body", "0.5 + 0.5 * sin(UV.y * 95.0 + sin(UV.x * 32.0 + t) * 2.0)", "vec3(0.10, 0.035, 0.12)", "vec3(1.0, 0.42, 0.12)", "vec3(1.0, 0.87, 0.45)", 0.18, 0.32, 0.2, 1.0, "Warm cartoon bands with tiny pearlescent scale arcs"],
	"M_MED_Pencil_A": ["body", "max(1.0 - smoothstep(0.0, 0.09, abs(sin((UV.x + UV.y) * 170.0 + t * 0.3))), 1.0 - smoothstep(0.0, 0.08, abs(sin((UV.x - UV.y) * 145.0 - t * 0.2))))", "vec3(0.12, 0.13, 0.14)", "vec3(0.79, 0.73, 0.61)", "vec3(0.29, 0.34, 0.39)", 0.0, 0.96, 0.0, 1.0, "Two crossing graphite hatch directions on warm paper"],
	"Characters_Genshin_keli": ["body", "smoothstep(0.23, 0.7, NdotL) * 0.75 + 0.18 + 0.12 * fres", "vec3(0.12, 0.045, 0.035)", "vec3(0.92, 0.37, 0.16)", "vec3(1.0, 0.79, 0.34)", 0.0, 0.68, 0.08, 1.0, "Warm scarlet and gold anime toon ramp"],
	"Characters_Genshin_nilu": ["body", "0.45 + 0.35 * sin(UV.x * 21.0 + UV.y * 8.0 + t * 0.6) * fres + 0.2 * NdotL", "vec3(0.025, 0.12, 0.20)", "vec3(0.08, 0.58, 0.72)", "vec3(0.95, 0.35, 0.52)", 0.22, 0.36, 0.12, 1.0, "Teal silk and rose-gold layered cloth sheen"],
	"M_MED_Nebula": ["sphere", "0.5 + 0.5 * sin(length((UV - vec2(0.48, 0.52)) * vec2(1.0, 0.8)) * 73.0 - t * 2.5 + sin(UV.x * 18.0) * 3.0)", "vec3(0.018, 0.008, 0.09)", "vec3(0.24, 0.08, 0.62)", "vec3(0.1, 0.8, 1.0)", 0.28, 0.24, 0.75, 1.0, "Indigo nebula clouds with a cyan plasma rim"],
	"M_MED_ZirconSweep": ["sphere", "smoothstep(-0.2, 0.7, sin(UV.x * 11.0 + UV.y * 7.0 - t * 2.4))", "vec3(0.015, 0.045, 0.13)", "vec3(0.08, 0.35, 0.95)", "vec3(0.22, 0.96, 0.90)", 0.38, 0.2, 0.62, 1.0, "Sapphire galaxy base with a traveling turquoise sweep"],
	"M_LRG_Slurp_Monster": ["sphere", "0.5 + 0.5 * sin(UV.y * 34.0 + sin(UV.x * 18.0 + t) * 2.5)", "vec3(0.035, 0.16, 0.12)", "vec3(0.18, 0.9, 0.56)", "vec3(0.70, 1.0, 0.42)", 0.12, 0.14, 0.28, 0.64, "Translucent emerald gel with a moving inner fluid layer"],
	"M_MED_Citadel": ["box", "0.5 + 0.5 * sin(UV.x * 48.0 + UV.y * 32.0 + t * 1.3)", "vec3(0.035, 0.045, 0.075)", "vec3(0.18, 0.22, 0.29)", "vec3(0.1, 0.78, 1.0)", 0.78, 0.26, 0.52, 1.0, "Gunmetal armor plates and pulsing cyan plasma seams"],
	"F_MED_Shapeshifter": ["body", "0.5 + 0.5 * sin(length((UV - 0.5) * vec2(1.0, 1.5)) * 90.0 - t * 2.0 + sin(UV.x * 14.0) * 4.0)", "vec3(0.07, 0.025, 0.22)", "vec3(0.5, 0.08, 0.85)", "vec3(0.1, 0.95, 0.92)", 0.2, 0.34, 0.55, 1.0, "Violet caustic rings with aqua chromatic highlights"],
	"F_MED_Elastic": ["body", "step(0.48, fract(UV.x * 8.0 + UV.y * 6.0 + t * 0.22))", "vec3(0.015, 0.035, 0.12)", "vec3(0.08, 0.38, 0.92)", "vec3(0.18, 0.96, 1.0)", 0.46, 0.22, 0.7, 1.0, "Electric blue hologram panels with moving cyan rim energy"],
	"F_MED_Cactus_Rocker": ["body", "step(0.52, fract(UV.y * 12.0 + sin(UV.x * 18.0 + t * 2.0) * 0.24)) * (0.4 + 0.6 * sin(UV.x * 23.0 + t) * sin(UV.x * 23.0 + t))", "vec3(0.035, 0.06, 0.045)", "vec3(0.22, 0.29, 0.18)", "vec3(0.45, 1.0, 0.16)", 0.08, 0.64, 0.9, 1.0, "Lime audio-reactive equalizer columns over dark fabric"],
	"F_MED_Tie_Dye_Fashion": ["cloth", "0.5 + 0.5 * sin(length((UV - vec2(0.43, 0.56)) * vec2(1.0, 1.35)) * 48.0 + t * 0.7)", "vec3(0.12, 0.035, 0.24)", "vec3(0.95, 0.12, 0.42)", "vec3(1.0, 0.77, 0.15)", 0.04, 0.74, 0.12, 1.0, "Pink, violet and golden concentric dye rings"],
	"M_MED_Inferno": ["body", "smoothstep(-0.3, 0.75, sin(UV.y * 22.0 - t * 2.6 + sin(UV.x * 17.0 + t) * 2.2))", "vec3(0.11, 0.018, 0.005)", "vec3(0.92, 0.09, 0.008)", "vec3(1.0, 0.71, 0.04)", 0.06, 0.45, 1.2, 1.0, "Rising orange flame tongues with hot yellow ember cores"],
	"M_MED_Ancient_Gladiator": ["box", "0.5 + 0.5 * sin((UV.x + UV.y) * 90.0 + t * 0.35)", "vec3(0.15, 0.055, 0.012)", "vec3(0.76, 0.29, 0.035)", "vec3(1.0, 0.77, 0.26)", 0.82, 0.2, 0.3, 1.0, "Faceted amber crystal with polished antique gold edges"],
	"M_MED_RhombCamo": ["box", "step(0.5, fract((UV.x + UV.y) * 10.0)) * step(0.5, fract((UV.x - UV.y) * 10.0))", "vec3(0.025, 0.07, 0.06)", "vec3(0.12, 0.32, 0.23)", "vec3(0.95, 0.57, 0.12)", 0.24, 0.62, 0.36, 1.0, "True diamond-grid camouflage with amber visor pulse"],
	"M_MED_LazarusLens_Wing": ["cloth", "0.5 + 0.5 * sin(UV.x * 27.0 + sin(UV.y * 17.0 + t) * 1.8 + t * 0.5)", "vec3(0.025, 0.11, 0.16)", "vec3(0.04, 0.58, 0.66)", "vec3(0.75, 0.96, 1.0)", 0.32, 0.24, 0.28, 1.0, "Pale cyan lens feathers with traveling wing arcs"],
	"F_MED_Neon_Tight_Suit": ["body", "1.0 - smoothstep(0.025, 0.075, abs(fract(UV.x * 5.0 + UV.y * 2.0 + t * 0.12) - 0.5))", "vec3(0.012, 0.018, 0.035)", "vec3(0.045, 0.075, 0.12)", "vec3(1.0, 0.035, 0.38)", 0.42, 0.2, 1.4, 1.0, "Black lacquer suit with narrow hot-pink neon piping"],
	"M_MED_Cube_Ninja": ["box", "step(0.82, fract(UV.x * 7.0)) * step(0.82, fract(UV.y * 7.0))", "vec3(0.018, 0.015, 0.045)", "vec3(0.12, 0.04, 0.23)", "vec3(0.68, 0.12, 1.0)", 0.34, 0.28, 0.82, 1.0, "Purple cube-runic glyph grid with dark energy glow"],
	"F_MED_SuperNovaTaro": ["sphere", "step(0.955, fract(UV.x * 19.0 + sin(UV.y * 27.0 + t) * 0.35))", "vec3(0.055, 0.015, 0.14)", "vec3(0.36, 0.08, 0.78)", "vec3(1.0, 0.67, 0.18)", 0.38, 0.22, 1.0, 1.0, "Violet cosmic field with scattered gold star sparks"],
	"F_MED_Street_Racer_Drift_Remix": ["body", "step(0.91, fract(UV.x * 13.0 + UV.y * 2.0 + t * 0.25))", "vec3(0.035, 0.025, 0.07)", "vec3(0.12, 0.09, 0.18)", "vec3(0.08, 1.0, 0.8)", 0.58, 0.19, 1.0, 1.0, "Layered midnight racing panels and moving neon foxfire stripe"]
}

static func shape(id: String) -> String:
	if STYLE_DATA.has(id):
		return STYLE_DATA[id][0]
	return "sphere"

static func create(id: String) -> ShaderMaterial:
	if not STYLE_DATA.has(id):
		return null
	var d: Array = STYLE_DATA[id]
	var shader := Shader.new()
	shader.code = _shader_code(d)
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_meta("style_description", d[9])
	return material

static func _shader_code(d: Array) -> String:
	var blend_mode := ", blend_mix, depth_draw_opaque" if float(d[8]) < 1.0 else ""
	return """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggxBLEND_MODE;
uniform float phase : hint_range(0.0, 1.0) = 0.0;
void fragment() {
	float t = TIME * 1.35 + phase * 6.2831853;
	float n = fract(sin(dot(UV * 97.0, vec2(12.9898, 78.233))) * 43758.5453);
	float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 2.4);
	float NdotL = max(dot(normalize(NORMAL), normalize(vec3(-0.35, 0.72, 0.55))), 0.0);
	float pattern = clamp(EFFECT + 0.08 * sin(t), 0.0, 1.0);
	vec3 dark_tone = DARK_TONE;
	vec3 light_tone = LIGHT_TONE;
	vec3 accent = ACCENT;
	vec3 pigment = mix(dark_tone, light_tone, pattern);
	float accent_mask = clamp(max(fres * 0.55, pattern * 0.6), 0.0, 1.0);
	ALBEDO = mix(pigment, accent, accent_mask * 0.5);
	METALLIC = METAL_VALUE;
	ROUGHNESS = ROUGH_VALUE;
	SPECULAR = 0.5;
	EMISSION = accent * (GLOW_VALUE * max(pattern - 0.68, 0.0) + fres * GLOW_VALUE * 0.08);
	ALPHA_WRITE
}
""".replace("BLEND_MODE", blend_mode).replace("EFFECT", str(d[1])).replace("DARK_TONE", str(d[2])).replace("LIGHT_TONE", str(d[3])).replace("ACCENT", str(d[4])).replace("METAL_VALUE", str(d[5])).replace("ROUGH_VALUE", str(d[6])).replace("GLOW_VALUE", str(d[7])).replace("ALPHA_WRITE", "ALPHA = %s;" % d[8] if float(d[8]) < 1.0 else "")
