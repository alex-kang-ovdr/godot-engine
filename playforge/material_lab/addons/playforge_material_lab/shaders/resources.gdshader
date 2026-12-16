shader_type spatial;
uniform int mode = 0;
uniform float phase : hint_range(0., 1.) = 0.45;
uniform sampler2D atlas : filter_nearest, repeat_disable;
uniform sampler2D speckle : filter_linear_mipmap, repeat_enable;
uniform sampler2D rainbow : source_color, repeat_enable;
uniform vec3 sun = vec3(0.5, 0.7, 0.2);
uniform float exposure = 1.0;
uniform float ml_time = 0.0;
uniform float wind = 0.5;

void vertex(){
	if (mode == 0) {
		VERTEX.z += wind * UV.y * 0.18 * sin(8.0 * UV.x + ml_time * 4.0);
	}
}

void fragment(){
	float ndl = clamp(dot(NORMAL, normalize(mat3(VIEW_MATRIX) * sun)) * .5 + .5, 0., 1.);
	if (mode == 0) {
		ALBEDO = mix(vec3(.03,.06,.21),vec3(.94,.43,.11), ndl);
		EMISSION = ALBEDO * exposure * .45;
	} else if (mode == 1) {
		float row = floor(min(phase * 4.,3.));
		float k = texture(atlas, vec2(ndl,(row+.5)*.25)).r;
		ALBEDO = mix(vec3(.05,.02,.15), vec3(.12,.81,.69),k);
		EMISSION = ALBEDO * .32;
	} else if (mode == 2) {
		float row = floor(min(UV.y*4.,3.));
		ALBEDO = texture(atlas, vec2(fract(floor(UV.x*16.)/16.+phase), (row+.5)*.25)).rgb;
	} else {
		float n = texture(speckle, UV * vec2(1.,3.)).r;
		ALBEDO = texture(rainbow,vec2(fract(UV.y+phase+.09*n),.5)).rgb;
		ROUGHNESS = .06 + n*.6;
		METALLIC = .46;
		EMISSION = ALBEDO * smoothstep(.76,.94,n);
	}
}
