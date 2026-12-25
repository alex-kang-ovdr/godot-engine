shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_prepass_alpha;
#define SOFT_LOCKS
#include "res://addons/playforge_material_mmd/shaders/nocturne_shared.gdshaderinc"
void fragment(){
 vec3 n=normalize(vNormal);
 if(n.z<0.0)n=-n;
 vec3 tangent=unit3(address-n*dot(address,n));
 vec4 fringe=petalHair(n,tangent,0.0,max(length(dFdx(local)),length(dFdy(local))));
 ALBEDO=OUTPUT_IS_SRGB?fringe.rgb:srgbToLinear(fringe.rgb);
 ALPHA=fringe.a;
}
