extends SceneTree
## Normal-incidence quadrature of the actual shared BRDF in a linear HDR buffer.
## Each row uses a different F0, each column a different roughness.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(6,3)
	viewport.use_hdr_2d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var rect := ColorRect.new()
	rect.size = viewport.size
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = """
shader_type canvas_item;
render_mode unshaded;
#include "res://addons/playforge_npr/shaders/common.gdshaderinc"
void fragment(){
	// Rotational symmetry reduces hemispherical integration to one dimension.
	float m = floor(FRAGCOORD.y) * 0.5;
	float r = 0.25 + floor(FRAGCOORD.x) * 0.15;
	vec3 z = vec3(0.,0.,1.);
	vec3 total = vec3(0.);
	for (int i=0; i<1024; i++) {
		float t = (float(i)+0.5)/1024.;
		float c = 1.-t*t;
		vec3 l = vec3(sqrt(max(0.,1.-c*c)),0.,c);
		total += npr_ggx_brdf(z,z,l,vec3(1.),r,m,1.)*(2.*t);
	}
	COLOR=vec4(total*(6.2831853/1024.),1.);
}
"""
	rect.material = mat
	viewport.add_child(rect)
	for i in 5:
		await RenderingServer.frame_post_draw
	var im := viewport.get_texture().get_image()
	var bad := im.get_format() not in [Image.FORMAT_RGBH,Image.FORMAT_RGBAH,Image.FORMAT_RGBF,Image.FORMAT_RGBAF]
	for y in 3:
		var row := []
		for x in 6:
			var e := im.get_pixel(x,y).r
			row.append(e)
			bad = bad or not is_finite(e) or e < 0.1 or e > 1.002
		print("NPR_FURNACE metallic=",y*0.5," reflected=",row)
	print("NPR_FURNACE ", "FAIL" if bad else "PASS"," format=",im.get_format())
	viewport.queue_free()
	await process_frame
	quit(int(bad))

