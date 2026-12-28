shader_type canvas_item;
uniform float edge = 0.8;
uniform float left = 0.86;
void fragment() {
	vec2 uv = UV;
	float vignette = smoothstep(0.27,0.78,length(uv-vec2(0.59,0.49)));
	float grad = left*(1.0-smoothstep(0.0,0.48,uv.x));
	float bottom = 0.86*smoothstep(0.74,1.02,uv.y);
	float top = 0.64*(1.0-smoothstep(0.0,0.25,uv.y));
	COLOR = vec4(0.018,0.027,0.045,clamp(grad+(top+bottom+vignette*0.25)*edge,0.0,0.95));
}
