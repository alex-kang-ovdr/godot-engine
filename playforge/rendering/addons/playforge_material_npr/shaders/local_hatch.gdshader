shader_type spatial;
render_mode unshaded, depth_draw_never, fog_disabled;
#include "hatching.gdshaderinc"
#include "hatch_tone.gdshaderinc"
void fragment() {
	float tone = hatch_tone(UV,NORMAL);
	vec4 hatch = crosshatch(FRAGCOORD.xy,tone);
	ALBEDO = hatch.rgb;
	ALPHA = hatch.a;
}
