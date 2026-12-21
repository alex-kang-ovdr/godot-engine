shader_type canvas_item;
render_mode unshaded;
#include "hatching.gdshaderinc"
uniform sampler2D selection : filter_nearest, repeat_disable;
uniform vec3 fill : source_color;
uniform vec3 edge_color : source_color;
uniform float fill_alpha;
uniform float edge_alpha;
uniform float radius;
uniform bool hatch;
uniform bool show_mask;
void fragment() {
	vec3 mask = texture(selection,UV).rgb;
	float target = step(0.5,mask.r);
	float hidden = step(0.5,mask.g);
	vec4 result;
	if (show_mask) {
		result = vec4(mix(vec3(0.05,0.8,0.58),vec3(1.0,0.26,0.07),hidden),target*0.9);
	} else if (hatch) {
		result = crosshatch(FRAGCOORD.xy,mask.b);
		result.a *= target * (1.0-hidden);
	} else {
		vec2 offset = SCREEN_PIXEL_SIZE * radius;
		float inner = min(texture(selection,UV + vec2(offset.x,0.0)).r,texture(selection,UV - vec2(offset.x,0.0)).r);
		inner = min(inner,min(texture(selection,UV + vec2(0.0,offset.y)).r,texture(selection,UV - vec2(0.0,offset.y)).r));
		float edge = 1.0-step(0.5,inner);
		result = vec4(mix(fill,edge_color,edge),mix(fill_alpha,edge_alpha,edge)*target*hidden);
	}
	COLOR = result;
}
