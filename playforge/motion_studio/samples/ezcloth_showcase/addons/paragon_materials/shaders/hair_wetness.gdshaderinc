// 움직이는 가닥을 따라가는 젖은 영역. 마른 상태에서는 거리 연산을 생략한다.
uniform int hair_wet_count = 0;
uniform vec4 hair_wet_spots[8];

float lock_wetness(vec3 world_pos) {
	float wet = 0.0;
	for (int i = 0; i < hair_wet_count; i++) {
		vec4 spot = hair_wet_spots[i];
		vec3 delta = world_pos - spot.xyz;
		delta.y *= 0.52;
		wet = max(wet, spot.w * (1.0 - smoothstep(0.035, 0.135, length(delta))));
	}
	return wet;
}
