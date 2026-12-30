extends SceneTree
# Original, generated TER with alternating layers, a hole, and non-flat
# heights. The far draw distance must not allocate a 10 km physics square.
const Terrain=preload("res://mods/terrain_pages.gd")
const Lod=preload("res://mods/terrain_lod.gd")
const Stage=preload("res://game/stage.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
var checks:=0
var failures:=0
var mat:=StandardMaterial3D.new()

func material(_slot:String) -> StandardMaterial3D: return mat

func expect(ok:bool,label:String) -> void:
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)

func _init() -> void: call_deferred("run")

func make_data() -> Dictionary:
	var path:="user://lod-test.terrain"
	var side:=1025
	var file:=FileAccess.open(path,FileAccess.WRITE)
	file.store_8(9)
	file.store_32(side)
	var heights:=PackedByteArray()
	var paint:=PackedByteArray()
	heights.resize(2*side)
	paint.resize(side)
	for i in side:
		heights.encode_u16(i*2,32768+(i%13)*8)
		paint[i]=i%2
	for j in side: file.store_buffer(heights)
	for j in side:
		paint[0]=255 if not j else 0
		file.store_buffer(paint)
	file.close()
	return {"side":side,"step":16.0,"offset":Vector3(8192,0,-8192),"cache":path,"height":2048.0,
		"layers":["rock","sand"],"pack":{"job":{"budget":256*1048576},"report":Report.new()}}

func check_tiles() -> void:
	var data:=make_data()
	var terrain:=Terrain.new()
	expect(terrain.open(data),"open generated TER")
	var a:=terrain.page(Vector2i.ZERO)
	var b:=terrain.page(Vector2i.RIGHT)
	expect(is_equal_approx(a.points[0].y,1024.0),"TER scale /65536")
	expect(is_nan(terrain.elevation(data.offset)),"keep authored hole")
	expect(a.points[32]==b.points[0] and a.normals[32]==b.normals[0],"identical samples and normals across borders")
	var node:=Node3D.new()
	root.add_child(node)
	mat.normal_enabled=true
	mat.detail_enabled=true
	expect(terrain.build(node,Vector2i.ZERO,self),"build full resolution")
	var mesh:ArrayMesh=node.get_child(0).mesh
	var arrays:=mesh.surface_get_arrays(0)
	expect(mesh.get_surface_count()==2 and arrays[Mesh.ARRAY_VERTEX].size()<33*33,"compact per-layer buffers")
	expect(arrays[Mesh.ARRAY_TEX_UV2].size()==arrays[Mesh.ARRAY_VERTEX].size() and arrays[Mesh.ARRAY_TANGENT].size()==4*arrays[Mesh.ARRAY_VERTEX].size(),"material coordinates")
	expect(node.get_child(1).get_child(0).shape.get_faces().size()==(32*32-1)*6,"collision matches visible cells")
	var lod:=Lod.new()
	lod.plan(terrain,Vector2i(16,16),2,500,1.0)
	var small:=lod.wanted.size()
	lod.plan(terrain,Vector2i(16,16),2,10000,1.0)
	expect(lod.wanted.size()>small and lod.wanted.size()<450,"bounded horizon")
	var cells:={}
	var overlap:=false
	var coarse:=false
	for key in lod.wanted:
		if key.z>1: coarse=true
		for i in key.z:
			for j in key.z:
				var p:=Vector2i(key.x+i,key.y+j)
				if cells.has(p): overlap=true
				cells[p]=true
	expect(coarse and not overlap and cells.size()==32*32-25 and not cells.has(Vector2i(16,16)),"quadtree excludes physics area and covers horizon")
	while lod.pending: lod.stream(node,terrain,self)
	expect(lod.failed==0 and lod.tiles.size()==lod.wanted.size(),"stream complete")
	var visual_only:=true
	for chunk in lod.tiles.values():
		for part in chunk.get_children():
			if not part is MeshInstance3D: visual_only=false
	expect(visual_only and terrain.pages.size()==2,"no distant colliders or near-cache churn")
	lod.plan(terrain,Vector2i(2,2),2,500,1.0)
	expect(lod.tiles.size()<=small and node.get_child_count()==lod.tiles.size()+2,"release distant tiles")
	data.pack.job.budget=64*1048576
	lod.plan(terrain,Vector2i(6,7),2,10000,1.0)
	expect(lod.divisions==8 and lod.pending.size()<450,"bounded small-memory plan")
	node.free()
	terrain.file.close()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(data.cache))

func run() -> void:
	check_tiles()
	var app=load("res://app/Main.tscn").instantiate()
	root.add_child(app)
	var fixtures:=OS.get_cmdline_user_args()[0]
	expect(app.store.install(fixtures.path_join("field.zip"),"map")=="field","install camera test level")
	app.normalize()
	await app.play()
	await process_frame
	await process_frame
	var cam:Camera3D=app.stage.camera
	expect(cam.far==2000 and app.stage.env.fog_density<.001,"outdoor visibility")
	var start:=cam.global_position
	var free:=Vector2(540,260)
	var gas:Vector2=app.ui.hitboxes.hold_gas.get_center()
	app.view_press(0,gas,true)
	app.view_motion(0,free)
	expect(app.view_points.is_empty(),"pedal cannot turn camera")
	app.view_press(1,free,true)
	app.view_motion(1,free+Vector2(360,35))
	app.driver.update_camera(1,true)
	expect(cam.global_position.distance_to(start)>5 and cam.global_transform.is_finite(),"orbit while driving")
	var yaw:float=app.driver.orbit_yaw
	app.view_press(2,free,true)
	app.view_motion(2,Vector2(200,265))
	expect(cam.far>2000 and app.driver.orbit_yaw==yaw,"pinch adjusts distance only")
	app.adjust_distance(50000)
	expect(cam.far==10000,"upper range")
	app.adjust_distance(-500)
	expect(cam.far==500,"lower range")
	app.view_press(2,free,false)
	var config:=ConfigFile.new()
	expect(config.load("user://settings.cfg")==OK and config.get_value("profile","distance_m")==500,"persist range on release")
	app.driver.change_camera()
	expect(app.driver.orbit_yaw==0 and app.driver.orbit_pitch==0,"switch restores neutral view")
	app.pause_game(true)
	expect(app.view_points.is_empty(),"no stale fingers after pause")
	app.free()
	print("Stage 2 stream: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)
