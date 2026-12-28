shader_type sky;

// The light cards are also visible in the radiance map used by PBR surfaces.
void sky() {
	vec3 d = EYEDIR;
	vec3 col = mix(vec3(0.018,0.023,0.035),vec3(0.21,0.29,0.4),smoothstep(-0.15,0.38,d.y));
	col *= 1.0 - 0.88*smoothstep(0.34,0.9,d.y);
	float strip = 1.0-smoothstep(0.05,0.077,abs(d.y-0.155));
	col += vec3(0.66,0.85,1.14)*strip*smoothstep(-0.95,-0.5,d.z);
	vec2 uv = d.xz/max(d.y,0.001);
	vec2 card = abs(vec2(abs(uv.x)-0.84,uv.y));
	float key = (1.0-smoothstep(0.16,0.2,card.x))*(1.0-smoothstep(1.2,1.3,card.y));
	col += vec3(4.0,4.2,4.5)*key;
	col += vec3(3.0,2.8,2.6)*(1.0-smoothstep(0.12,0.17,abs(uv.y+0.68)))*(1.0-smoothstep(1.25,1.3,abs(uv.x)));
	COLOR = col;
}
