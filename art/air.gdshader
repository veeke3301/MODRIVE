shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled;
uniform sampler2D depth_map : hint_depth_texture, repeat_disable, filter_nearest;
uniform float visibility_m = 2000.0;
// Eight samples along the view ray. Extinction depends on altitude and wind-blown density.
void vertex(){
	POSITION=vec4(VERTEX.xy,1.0,1.0);
}
void fragment(){
	float depth=textureLod(depth_map,SCREEN_UV,0.0).r;
	#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 clip=vec3(SCREEN_UV,depth)*2.0-1.0;
	#else
	vec3 clip=vec3(SCREEN_UV*2.0-1.0,depth);
	#endif
	vec4 view=INV_PROJECTION_MATRIX*vec4(clip,1.0);
	vec3 endpos=view.xyz/max(0.0001,view.w);
	float dist=min(length(endpos),visibility_m);
	vec3 ray=mat3(INV_VIEW_MATRIX)*normalize(endpos);
	float step_size=dist/8.0;
	float density=0.0;
	for(int i=0;i<8;i++){
		vec3 p=CAMERA_POSITION_WORLD+ray*(float(i)+0.5)*step_size;
		float breeze=0.82+0.18*sin(p.x*0.092+TIME*0.16)*cos(p.z*0.087+TIME*0.08);
		density+=exp(-max(0.0,p.y)*0.064)*breeze;
	}
	float forward_scatter=pow(max(0.0,dot(ray,normalize(vec3(-0.74,0.43,0.54)))),8.0);
	ALBEDO=mix(vec3(0.62,0.74,0.85),vec3(1.15,0.94,0.73),forward_scatter);
	ALPHA=1.0-exp(-0.26*density*step_size/visibility_m);
}
