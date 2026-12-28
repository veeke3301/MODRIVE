shader_type spatial;
render_mode cull_disabled;
varying vec3 world_pos;
float grain(vec2 p) {
	vec3 v=fract(p.xyx*vec3(0.103,0.109,0.113));
	v+=dot(v,v.zxy+31.19);
	return fract((v.x+v.z)*v.y);
}
void vertex() { world_pos = (MODEL_MATRIX*vec4(VERTEX,1.0)).xyz; }
void fragment() {
	vec2 xz=world_pos.xz;
	float flecks=grain(floor(xz*105.0));
	float stone=grain(floor(xz*38.0));
	float fade=1.0-smoothstep(4.0,28.0,-VERTEX.z);
	float center=abs(length(vec2(xz.x/61.0,xz.y/103.0))-1.0);
	float tire=0.15*(1.0-smoothstep(0.002,0.011,abs(center-0.034)));
	float mixin=mix(1.0,0.67+0.36*flecks+0.29*stone,fade);
	ALBEDO=vec3(0.055,0.061,0.074)*(mixin-tire);
	ROUGHNESS=mix(0.86,0.74+0.2*stone,fade);
}
