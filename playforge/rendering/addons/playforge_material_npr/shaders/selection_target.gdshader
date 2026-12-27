shader_type spatial;
render_mode unshaded, fog_disabled;
// Opaque selected surfaces own the depth buffer. B stores a shading proxy.
#include "hatch_tone.gdshaderinc"
void fragment() {
	float tone = hatch_tone(UV,NORMAL);
	ALBEDO = vec3(1.0,0.0,OUTPUT_IS_SRGB ? tone : pow(tone,2.2));
}
