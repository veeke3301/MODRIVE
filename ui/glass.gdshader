shader_type canvas_item;
uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap;
void fragment(){
	vec2 dx = min(UV,vec2(1.0)-UV)/fwidth(UV);
	vec2 dr = max(vec2(12.0)-dx,0.0);
	float alpha = 1.0-smoothstep(11.0,12.0,length(dr));
	vec3 scene=textureLod(screen,SCREEN_UV,3.8).rgb;
	COLOR=vec4(mix(scene,vec3(0.062,0.078,0.102),0.73),alpha*0.97);
}
