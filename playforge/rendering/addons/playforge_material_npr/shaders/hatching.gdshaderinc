uniform float pitch = 6.0;
uniform vec4 cuts;
uniform float last_cut;
uniform vec3 paper : source_color;
uniform vec3 ink : source_color;
uniform float paper_alpha = 1.0;

float stroke(float d) {
	float f = abs(fract(d / pitch + 0.5) - 0.5) * pitch;
	return 1.0 - smoothstep(0.25,1.15,f);
}
vec4 crosshatch(vec2 pixel, float light) {
	float a = pixel.x + pixel.y;
	float b = pixel.x - pixel.y;
	float line = stroke(a) * step(light,cuts.x);
	line = max(line,stroke(b) * step(light,cuts.y));
	line = max(line,stroke(a + pitch * 0.5) * step(light,cuts.z));
	line = max(line,stroke(b + pitch * 0.5) * step(light,cuts.w));
	line = max(line,step(light,last_cut));
	return vec4(mix(paper,ink,line),mix(paper_alpha,1.0,line));
}
