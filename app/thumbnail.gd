extends RefCounted
## Render only the filtered mesh copy, with an isolated world, camera and two lights.
const Placement=preload("res://mods/placement.gd")
const Images=preload("res://mods/texture_converter.gd")

static func cached(path:String) -> Image:
	if not FileAccess.file_exists(path) or FileAccess.get_size(path)>1048576: return null
	var bytes:=FileAccess.get_file_as_bytes(path)
	var size:=Images.dimensions(bytes)
	if size.x<1 or size.y<1 or size.x>448 or size.y>448: return null
	return Images.decode(bytes,size)

static func save_preview(path:String,image:Image) -> void:
	if not image or image.is_empty(): return
	var folder:=DirAccess.open(path.get_base_dir())
	if folder and folder.get_space_left()>129*1048576: image.save_png(path)

static func render(parent:Node,model:Node3D,kind:String) -> Image:
	if DisplayServer.get_name()=="headless" or not model.get_child_count():
		model.free()
		return null
	var bounds:=Placement.bounds(model)
	var span:=bounds.size.length()
	if not bounds.is_finite() or span<.0001:
		model.free()
		return null
	var viewport:=SubViewport.new()
	viewport.size=Vector2i(432,240)
	viewport.own_world_3d=true
	viewport.transparent_bg=true
	viewport.gui_disable_input=true
	viewport.render_target_update_mode=SubViewport.UPDATE_DISABLED
	parent.add_child(viewport)
	var scene:=Node3D.new()
	viewport.add_child(scene)
	scene.add_child(model)
	model.scale*=4.6/span
	model.position=-bounds.get_center()*(4.6/span)
	var env:=WorldEnvironment.new()
	env.environment=Environment.new()
	env.environment.background_mode=Environment.BG_COLOR
	env.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color=Color("d9e6ff")
	env.environment.ambient_light_energy=.82
	scene.add_child(env)
	for i in 2:
		var light:=DirectionalLight3D.new()
		light.rotation_degrees=Vector3(-42,-35 if i==0 else 149,0)
		light.light_energy=1.45 if i==0 else .7
		scene.add_child(light)
	var camera:=Camera3D.new()
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect=Camera3D.KEEP_HEIGHT
	camera.size=4.8 if kind=="map" else 3.65
	scene.add_child(camera)
	camera.position=Vector3(2,8,2) if kind=="map" else Vector3(-5,2.4,-3.3)
	camera.look_at(Vector3.ZERO)
	camera.current=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var result:=viewport.get_texture().get_image()
	viewport.queue_free()
	return result
