extends RefCounted
## Creates a lightweight demo ShaderMaterial for one catalog material layer.

const IDS := [
	"MF_Anisotropic_TechArt", "MF_ClothFuzz_TechArt", "MF_ThinFilm_TechArt",
	"MF_MetalLUT_TechArt", "MF_Silk_TechArt", "MF_Subsurface_TechArt",
	"MF_AdvancedEmissive_TechArt", "MF_Core_QualitySwitch", "Base_CharacterGMapColor",
	"MF_Base_Customization_Primary", "Core_HideElementsWithVertexColor", "CharacterSkinFX_Suite",
	"Weapons_Wraps_MaterialFunctions"
]
const SHAPE_BY_ID := ["sphere", "sphere", "torus", "sphere", "torus", "body", "torus", "box", "body", "box", "body", "body", "box"]
const INCLUDE := "res://addons/playforge_material_fortlab/layers/material_layers.gdshaderinc"
const LAYER_INCLUDE = preload("res://addons/playforge_material_fortlab/layers/material_layers.gdshaderinc")

static func shape(id: String) -> String:
	var i := IDS.find(id)
	return SHAPE_BY_ID[i] if i >= 0 else "sphere"

static func create(id: String) -> ShaderMaterial:
	var i := IDS.find(id)
	if i < 0:
		push_warning("Unknown FortLab layer: %s" % id)
		return null
	var shader := Shader.new()
	shader.code = _source(i)
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("phase", 0.0)
	material.set_shader_parameter("quality_tier", 2)
	if id == "MF_MetalLUT_TechArt":
		material.set_shader_parameter("metal_curve_lut", _make_metal_curve())
	return material

static func _make_metal_curve() -> GradientTexture1D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(0.12, 0.16, 0.22))
	gradient.add_point(0.32, Color(0.28, 0.38, 0.52))
	gradient.add_point(0.72, Color(0.78, 0.86, 0.98))
	gradient.set_color(3, Color(1.0, 0.96, 0.82))
	var lut := GradientTexture1D.new()
	lut.gradient = gradient
	lut.width = 128
	return lut

static func _source(layer: int) -> String:
	return """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "%s"
uniform float phase : hint_range(0.0, 1.0) = 0.0;
uniform vec4 base_tint : source_color = vec4(0.16, 0.48, 0.72, 1.0);
uniform vec4 accent_tint : source_color = vec4(0.22, 0.92, 0.83, 1.0);
uniform int quality_tier : hint_enum("Low", "Medium", "High") = 2;
uniform sampler2D metal_curve_lut : source_color, filter_linear;
uniform vec4 gmap_red : source_color = vec4(1.0,0.38,0.25,1.0);
uniform vec4 gmap_green : source_color = vec4(0.22,0.82,0.58,1.0);
uniform vec4 gmap_blue : source_color = vec4(0.24,0.48,1.0,1.0);
uniform vec4 gmap_alpha : source_color = vec4(0.92,0.76,0.32,1.0);
uniform vec4 hide_channels = vec4(0.0,0.0,0.0,1.0);
uniform float hide_threshold : hint_range(0.0,1.0) = 0.92;
uniform float exposure : hint_range(0.1,4.0) = 1.0;
uniform float decal_strength : hint_range(0.0,1.0) = 0.8;
varying vec3 layer_tangent;
varying vec3 object_position;
varying vec3 object_normal;
void vertex() {
	object_position = VERTEX;
	object_normal = NORMAL;
	layer_tangent = normalize((MODELVIEW_MATRIX * vec4(TANGENT, 0.0)).xyz);
}
void fragment() {
	float travel = fract(phase + TIME * 0.025);
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	vec3 l = normalize(vec3(0.35, 0.72, 0.6));
	vec3 c = base_tint.rgb;
	ROUGHNESS = 0.42;
	METALLIC = 0.18;
	if (LAYER == 0) { c += ml_anisotropic_brush(n,v,l,layer_tangent,0.32+phase*.6)*accent_tint.rgb; }
	else if (LAYER == 1) { c = ml_cloth_fuzz(c,n,v,accent_tint.rgb,phase*3.0); ROUGHNESS=0.5+phase*.47; }
	else if (LAYER == 2) { c = ml_thinfilm(c,dot(n,v),travel); }
	else if (LAYER == 3) { c = ml_metal_lut(metal_curve_lut,c,max(dot(n,normalize(v+l)),0.0),phase); METALLIC=phase; }
	else if (LAYER == 4) { c = ml_silk(c,n,v,l,layer_tangent,travel); ROUGHNESS=0.28; }
	else if (LAYER == 5) { c = ml_subsurface(c,n,normalize(vec3(.8,.2,-.5)),vec3(1.0,0.28,0.19),phase*2.4); }
	else if (LAYER == 6) { float line = smoothstep(.75,.99,sin(UV.y*75.0-TIME*6.0));
		c = ml_emissive_pulse(accent_tint.rgb,travel,2.2);
		EMISSION = c*(.4+line*2.0)/max(.1,exposure); }
	else if (LAYER == 7) { float tier=ml_quality_tier(quality_tier,0.0,0.5,1.0); c *= mix(0.72,1.0,tier); ROUGHNESS=mix(0.82,0.36,tier);
		if (quality_tier > 0) { c = ml_cloth_fuzz(c,n,v,accent_tint.rgb,.7); }
		if (quality_tier > 1) { c = ml_thinfilm(c,dot(n,v),travel); } }
	else if (LAYER == 8) { c = ml_gmap4(c,COLOR,gmap_red,gmap_green,gmap_blue,gmap_alpha); }
	else if (LAYER == 9) { vec3 w = pow(abs(object_normal),vec3(4.0));
		w /= max(dot(w,vec3(1.0)),.001);
		vec3 p = object_position + vec3(travel*.3);
		vec3 pattern = w.x*ml_weapon_wrap(c,c,accent_tint.rgb,p.yz,.72,travel)
			+ w.y*ml_weapon_wrap(c,c,accent_tint.rgb,p.xz,.72,travel)
			+ w.z*ml_weapon_wrap(c,c,accent_tint.rgb,p.xy,.72,travel);
		c = mix(c,pattern,decal_strength);
		EMISSION = accent_tint.rgb * smoothstep(.94,.99,sin(18.*p.y-TIME*2.)); }
	else if (LAYER == 10) { if (ml_vertex_hide_mask(COLOR,hide_channels,hide_threshold)>0.5) discard; }
	else if (LAYER == 11) { float visor = smoothstep(.15,.23,1.-abs(UV.y-.45)*6.);
		c = ml_skin_fx(mix(c,vec3(.02,.04,.09),visor),n,v,travel);
		EMISSION = visor*accent_tint.rgb*pow(.5+.5*cos(UV.x*12.-travel*6.283),8.); }
	else { c = ml_weapon_wrap_masked(c,accent_tint.rgb,step(0.46,fract(UV.x*5.0+UV.y*2.0)),0.34,travel); }
	ALBEDO = c;
}
""".replace("LAYER", str(layer)).replace("%s", INCLUDE)
