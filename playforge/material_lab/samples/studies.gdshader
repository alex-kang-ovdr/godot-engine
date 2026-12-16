shader_type spatial;
uniform float phase : hint_range(0.,1.) = .45;
uniform int study;
uniform sampler2D inverse_curve : filter_nearest, repeat_disable;
varying vec3 local;

void vertex() {
	local = VERTEX;
	if (study == 2) {
		float cell = pow(max(0.,sin(UV.x*62.83)*sin(UV.y*37.7)),3.);
		VERTEX += NORMAL * cell * (.025 + .022*sin(TIME*5.+UV.y*25.));
	}
}

void fragment() {
	float rim = 1. - clamp(dot(NORMAL, VIEW),0.,1.);
	if (study == 0) {
		float trim = smoothstep(.86,.9,abs(sin(UV.y*9.42)));
		ALBEDO = mix(vec3(.61,.69,.76),vec3(.025,.04,.055),trim);
		METALLIC = .24 + trim*.65;
		ROUGHNESS = .08 + phase*.84;
	} else if (study == 2) {
		float cell = pow(max(0.,sin(UV.x*62.83)*sin(UV.y*37.7)),3.);
		vec3 toxin = mix(vec3(.51,.92,.12),vec3(.18,.72,1.),phase);
		ALBEDO = mix(vec3(.13,.05,.19),toxin,cell);
		EMISSION = toxin*(cell*.39+pow(rim,3.)*.65);
		ROUGHNESS = .65-cell*.5;
	} else if (study == 3) {
		vec2 grid = UV*vec2(26.,14.);
		grid.x += .5*mod(floor(grid.y),2.);
		vec2 q = abs(fract(grid)-.5);
		float line = smoothstep(.39,.45,max(q.x,dot(q,vec2(.5,.866))));
		float wave = pow(.5+.5*cos(local.y*18.-TIME*3.+phase*6.),6.);
		ALBEDO = vec3(.02,.014,.09);
		EMISSION = mix(vec3(.21,.04,1.),vec3(.04,1.,.89),phase)*(line*(wave+.24)+rim*rim);
	} else if (study == 4) {
		float fur = fract(sin(dot(floor(UV*vec2(260.,42.)),vec2(33.1,74.5)))*1693.);
		float band = step(.45,NORMAL.y*.5+.5+fur*.12);
		vec3 coat = mix(vec3(.91,.29,.06),vec3(.14,.35,.56),phase);
		ALBEDO = mix(coat,vec3(.96,.8,.54),smoothstep(.48,.54,UV.y+fur*.06))*(.56+.44*band);
		EMISSION = coat * pow(rim,2.)*(.34+fur*.85);
	} else {
		vec2 p = UV*14. + vec2(TIME*.51,0.);
		for (int i=0;i<3;i++) { p += .65*sin(p.yx+TIME*.52+float(i)); }
		float caustic = pow(1.-abs(sin(p.x+p.y)),4.);
		float rev = texture(inverse_curve,vec2(UV.y,.875)).r;
		ALBEDO = mix(vec3(.015,.09,.22),vec3(.02,.66,.68),mix(UV.y,rev,phase));
		EMISSION = vec3(.45,.95,1.)*caustic*(.4+phase);
	}
}
