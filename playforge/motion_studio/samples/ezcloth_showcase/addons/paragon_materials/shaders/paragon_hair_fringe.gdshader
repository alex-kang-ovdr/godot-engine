shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_never, diffuse_burley, specular_schlick_ggx;

#define HAIR_FRINGE
#include "paragon_hair_common.gdshaderinc"

void vertex() {
	growth_depth = CUSTOM2.x;
	hair_model_y = VERTEX.y;
}
