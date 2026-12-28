shader_type spatial;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
float hash(vec2 p) { return fract(sin(dot(p,vec2(23.384,75.584))) * 4321.141); }
void fragment() {
	vec2 xz=wp.xz;
	float r=length(xz);
	float fine=hash(floor(xz*370.0));
	float cloud=hash(floor(xz*44.0));
	float grain=0.8+fine*0.15+cloud*0.1;
	float inner=1.0-smoothstep(3.12,3.132,r);
	float ring=1.0-smoothstep(0.008,0.014,abs(r-3.048));
	float contact=smoothstep(0.72,1.65,length(xz/vec2(1.01,2.07)));
	vec2 seam=abs(fract(xz/2.5+0.5)-0.5);
	float gap=1.0-smoothstep(0.0007,0.002,min(seam.x,seam.y));
	ALBEDO=(vec3(0.016,0.022,0.029)+0.009*inner)*grain*(1.0-gap*0.36*(1.0-inner))*mix(0.07,1.0,contact);
	ROUGHNESS=0.375+0.042*fine+0.021*cloud;
	METALLIC=0.02;
	SPECULAR=0.22*contact;
	EMISSION=vec3(0.13,0.16,0.19)*ring;
}
