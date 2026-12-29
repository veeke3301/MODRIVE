extends Node3D
const G = preload("res://game/geometry.gd")
var env := Environment.new()
var sun := DirectionalLight3D.new()
var camera := Camera3D.new()
var studio: bool
var air: MeshInstance3D
const MIN_DISTANCE := 500
const MAX_DISTANCE := 10000
const DEFAULT_DISTANCE := 2000
var distance_m := DEFAULT_DISTANCE

func setup(is_studio: bool, quality: int) -> void:
	studio = is_studio
	var world := WorldEnvironment.new()
	var sky := Sky.new()
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	if studio:
		var hdr := ShaderMaterial.new()
		hdr.shader = preload("res://art/studio.gdshader")
		sky.sky_material = hdr
		showroom()
	else:
		var daylight := ProceduralSkyMaterial.new()
		daylight.sky_top_color = Color("3476b3")
		daylight.sky_horizon_color = Color("cad7e2")
		daylight.ground_horizon_color = Color("d9d3c7")
		daylight.ground_bottom_color = Color("5b6268")
		sky.sky_material = daylight
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.56 if studio else 0.83
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.06
	env.tonemap_white = 5.2
	env.glow_intensity = 0.43
	env.glow_bloom = 0.04
	env.fog_light_color = Color("8193a6") if studio else Color("ccdeeb")
	env.fog_density = 0.006 if studio else 0.24 / distance_m
	env.fog_sky_affect = 0.1
	world.environment = env
	add_child(world)
	add_child(sun)
	sun.rotation_degrees = Vector3(-49,-41,0) if studio else Vector3(-28,129,0)
	sun.light_energy = 1.42 if studio else 2.45
	sun.light_color = Color("fff3e7")
	sun.directional_shadow_max_distance = 15 if studio else 97
	sun.shadow_bias = 0.036
	add_child(camera)
	camera.near = 0.12
	camera.far = 550 if studio else distance_m
	camera.current = true
	if not studio:
		air = MeshInstance3D.new()
		var rect := QuadMesh.new()
		rect.size = Vector2(2,2)
		var haze := ShaderMaterial.new()
		haze.shader = preload("res://art/air.gdshader")
		haze.render_priority = 80
		air.mesh = rect
		air.material_override = haze
		air.extra_cull_margin = 16000
		air.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		camera.add_child(air)
	apply_quality(quality)
	if not studio: set_distance(distance_m)

func set_distance(metres:int) -> void:
	if studio: return
	distance_m=clampi(metres,MIN_DISTANCE,MAX_DISTANCE)
	camera.far=distance_m
	env.fog_density=0.24/distance_m
	env.volumetric_fog_density=0.20/distance_m
	if air: air.material_override.set_shader_parameter("visibility_m",float(distance_m))

func apply_quality(quality: int) -> void:
	var viewport := get_viewport()
	viewport.scaling_3d_scale = [0.7,0.88,1.0][quality]
	viewport.msaa_3d = Viewport.MSAA_2X if quality == 2 else Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if quality != 2 and RenderingServer.get_current_rendering_method() != "gl_compatibility" else Viewport.SCREEN_SPACE_AA_DISABLED
	env.fog_enabled = quality == 1 or (studio and quality == 2)
	if air: air.visible = quality==2 and RenderingServer.get_current_rendering_method()!="forward_plus"
	env.glow_enabled = quality > 0
	env.volumetric_fog_enabled = quality == 2 and RenderingServer.get_current_rendering_method() == "forward_plus"
	env.volumetric_fog_density = 0.012 if studio else 0.20/distance_m
	sun.shadow_enabled = quality > 0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if studio else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS

func frame_car(aspect:float, panel:=false) -> void:
	var dist := maxf(7.5, 12.35/aspect) * (1.23 if panel else 1.0)
	camera.position = Vector3(-0.733*dist,1.74,-0.68*dist)
	camera.look_at(Vector3(0,0.71,0))
	camera.h_offset = -dist*(0.113 if panel else 0.084)*aspect
	camera.fov = 31.0

func showroom() -> void:
	var floor_panel := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(70,70)
	floor_panel.mesh = plane
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://art/floor.gdshader")
	floor_panel.material_override = mat
	add_child(floor_panel)
	var g := G.new()
	var wall := G.finish(Color("19232e"),0.34,0.44)
	var trim := G.finish(Color("131e29"),0.22,0.31)
	var tube := G.finish(Color("d4f4ff"),0.16,0.15,3.2)
	var warm := G.finish(Color("ff7028"),0.12,0.24,2.2)
	var u := Vector3(-0.68,0,0.733)
	var v := Vector3(0.733,0,0.68)
	var axes := Basis(u,Vector3.UP,-v)
	for i in range(-14,15):
		var base := v*9.5+u*i*1.52
		g.box(wall,base+Vector3.UP*3.1,Vector3(1.522,6.2,0.27),axes)
		g.box(trim,base-v*0.18+Vector3.UP*0.35,Vector3(1.522,0.70,0.21),axes)
		for j in 6:
			if i in [0,1,2]: continue
			g.box(trim,base-v*0.16+u*(0.253*j-0.63)+Vector3.UP*3.04,Vector3(0.054,4.62,0.12),axes)
	g.box(trim,v*9.15+Vector3.UP*0.085,Vector3(39,0.17,0.34),axes)
	g.box(tube,v*9.01+Vector3.UP*0.19,Vector3(39,0.025,0.044),axes)
	for i in [-1,1]:
		var anchor: Vector3 = v*8.95+u*(5.78*i)
		g.bar(trim,anchor,anchor+Vector3.UP*5.7+u*(i*2.7),0.49)
		g.bar(tube,anchor-v*0.35,anchor+Vector3.UP*5.7+u*(i*2.7)-v*0.35,0.103)
		g.bar(warm,anchor-v*0.31+u*0.27,anchor+Vector3.UP*5.7+u*(i*2.7+0.27)-v*0.31,0.035)
	for y in [3.69,3.82]:
		g.box(tube,v*9.13+Vector3.UP*y,Vector3(36,0.036,0.085),axes)
	g.build(self,"Pavilion")
	for s in [-1,1]:
		var spot := SpotLight3D.new()
		add_child(spot)
		spot.position = Vector3(3.7*s,4.1,2.6)
		spot.look_at(Vector3(0,0.6,0))
		spot.spot_angle = 47.0
		spot.spot_range = 10.0
		spot.light_color = Color("b4d7ff")
		spot.light_energy = 3.2
