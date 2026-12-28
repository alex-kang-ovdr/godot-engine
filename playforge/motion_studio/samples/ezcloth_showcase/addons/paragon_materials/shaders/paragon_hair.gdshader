shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

#include "paragon_hair_common.gdshaderinc"

void vertex() {
	growth_depth = CUSTOM2.x;
	hair_model_y = VERTEX.y;
}
