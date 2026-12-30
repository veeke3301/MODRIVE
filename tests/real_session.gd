extends SceneTree
# Opt-in local integration check. Run in an isolated data directory with original ZIPs.
var app
var pictures:=false
var folder:=OS.get_environment("MODRIVE_SHOTS")
var failures:=0
var start:=0
var car_id:=""
var map_id:=""

func _init() -> void:
	call_deferred("run")

func note(message:String) -> void:
	print("[%d ms, %d MiB] "%[Time.get_ticks_msec()-start,OS.get_static_memory_usage()/1048576],message)

func expect(ok:bool,label:String) -> bool:
	if not ok:
		failures+=1
		print("FAIL ",label)
	return ok

func shot(label:String) -> void:
	if not pictures: return
	await process_frame
	await process_frame
	RenderingServer.force_draw()
	var img:=root.get_texture().get_image()
	if expect(img!=null and not img.is_empty(),label+" rendered"):
		expect(img.save_png(folder.path_join(label+".png"))==OK,"save "+label)
		note("frame "+label+" "+str(img.get_size()))

func stats() -> void:
	var model:Node3D=app.car.get_child(0)
	var count:=0
	var textured:=0
	var triangles:=0
	var alpha:=0
	var file:=FileAccess.open("user://surfaces.tsv",FileAccess.WRITE)
	for part in model.get_children():
		if not part is MeshInstance3D: continue
		var bounds:AABB=model.transform*part.transform*part.get_aabb()
		for i in part.mesh.get_surface_count():
			count+=1
			var idx:int=part.mesh.surface_get_array_index_len(i)
			var n:int=(idx if idx>0 else part.mesh.surface_get_array_len(i))/3
			triangles+=n
			var mat=part.get_active_material(i)
			if mat and mat.albedo_texture: textured+=1
			if mat and mat.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED: alpha+=1
			file.store_line("\t".join([part.name,str(bounds.position),str(bounds.end),str(n),str(mat.resource_name if mat else ""),str(mat.albedo_color if mat else ""),str(mat.albedo_texture.get_size() if mat and mat.albedo_texture else "")]))
	file.close()
	note("car=%s surfaces=%d triangles=%d albedo=%d transparent=%d extent=%s"%[app.title(car_id),count,triangles,textured,alpha,app.car.get_meta("extent")])
	note("wheels=%s contacts=%s seat=%s cabin=%s sound=%s"%[app.car.get_meta("wheel_centers",{}),app.car.get_meta("wheel_contacts",{}),app.car.get_meta("driver_position","-"),app.car.has_meta("integrated_cabin"),app.car.has_meta("engine_loop")])
	expect(triangles>0 and count>0,"visible body")

func install(path:String,kind:String,pc:String) -> String:
	if path=="-": return ""
	await app.import_file(path)
	var cards:Array=app.browser.cards
	var selected:Dictionary={}
	for c in cards:
		c.selected=false
		if c.kind!=kind: continue
		if pc and c.choice.get("pc","").get_file().to_lower()!=pc.to_lower(): continue
		if not selected: selected=c
	note("review "+path.get_file()+" count="+str(cards.size())+" first="+str(cards[0].title if cards else "-")+" "+app.store.last_report.describe())
	if not expect(not selected.is_empty(),"classification "+kind+" "+pc): return ""
	selected.selected=true
	await app.browser.commit()
	note("installed "+selected.title+" "+str(app.browser.installed)+" "+app.store.last_report.describe())
	if not expect(app.browser.installed==[selected.id],"install "+path.get_file()): return ""
	var id:String=app.browser.installed[0]
	var dest:String=app.store.path_of(app.store.catalog[id])
	expect(FileAccess.get_sha256(dest)==selected.sha,"copy and ZIP digest match")
	app.ui.show_screen("home")
	await app.choose(id,kind)
	while app.busy: await process_frame
	expect(app.settings[kind]==id,"selected "+kind)
	return id

func drive() -> void:
	await app.play()
	while app.busy: await process_frame
	if not expect(app.driver!=null,"start "+app.store.last_report.describe()): return
	var d=app.driver
	var map=d.streamed_map
	var spawn:Vector3=d.position
	for i in 65: await physics_frame
	note("at rest %s floor=%s spawn=%s"%[d.position,d.is_on_floor(),spawn])
	expect(d.is_on_floor(),"resting contact")
	await shot("start")
	if map:
		note("zone props=%s models=%s images=%s chunks=%s roads=%s"%[map.props.placements,map.props.models.size(),map.materials.images.size(),map.chunks.size(),map.roads.samples])
		var camera:Camera3D=app.stage.camera
		d.stopped=true
		var center:Vector3=d.global_position
		camera.global_position=center+Vector3(26,41,49)
		camera.look_at(center)
		await shot("map")
		d.stopped=false
		d.update_camera(1,true)
	d.orbit(Vector2(260,-5))
	await shot("side")
	d.center_view()
	d.change_camera()
	if d.model.has_meta("integrated_cabin") or d.interior:
		d.change_camera()
		note("interior eye="+str(d.camera.global_position-d.global_position))
		await shot("interior")
	d.change_camera()
	for i in 3: await process_frame
	if not expect(app.ui.hitboxes.has("hold_gas"),"gas hitbox"): return
	var pedal:Vector2=app.ui.hitboxes.hold_gas.get_center()
	app.ui.pointer(19,pedal,true)
	var contact:=0
	var peak:=0.0
	var travelled:=0.0
	for i in 210:
		await physics_frame
		if d.is_on_floor(): contact+=1
		peak=maxf(peak,d.speed)
		travelled=maxf(travelled,d.position.distance_to(spawn))
	app.ui.pointer(19,pedal,false)
	note("drive distance=%.2f peak=%.2f contact=%d/210"%[travelled,peak,contact])
	await shot("drive")
	expect(contact>=180 and peak>5 and travelled>10,"sustained movement with contact")
	if map:
		note("after drive props=%s images=%s built=%s, report=%s"%[map.props.placements,map.materials.images.size(),map.built,app.store.last_report.describe()])
		expect(not map.failed_near and not map.lod.failed,"level stream")
	d.reset()
	for i in 60: await physics_frame
	expect(d.is_on_floor() and d.position.distance_to(spawn)<1.5,"reset to solid spawn")
	var car:Node3D=app.car
	app.leave()
	while app.busy: await process_frame
	expect(not app.driver and app.car==car and app.car.visible and app.settings.car==car_id,"return to garage")

func run() -> void:
	start=Time.get_ticks_msec()
	var args:=OS.get_cmdline_user_args()
	var isolated:=OS.get_environment("XDG_DATA_HOME").simplify_path()
	if not args or not isolated.is_absolute_path() or not FileAccess.file_exists(isolated.path_join(".modrive-test")) or not OS.get_user_data_dir().begins_with(isolated+"/"):
		print("Use a disposable XDG_DATA_HOME with .modrive-test marker. Arguments: install CAR.zip MAP.zip [PC] or restart")
		quit(2)
		return
	pictures=folder!="" and DisplayServer.get_name()!="headless"
	if pictures:
		DirAccess.make_dir_recursive_absolute(folder)
		RenderingServer.render_loop_enabled=false
	app=load("res://app/Main.tscn").instantiate()
	root.add_child(app)
	var frames:=0
	while app.busy:
		await process_frame
		frames+=1
	note("startup loading frames="+str(frames))
	note("ready version="+str(ProjectSettings.get_setting("application/config/version"))+" mode="+args[0]+" renderer="+(RenderingServer.get_current_rendering_method() if pictures else "no captures"))
	if args[0]=="install" and args.size()>=3:
		car_id=await install(args[1],"car",args[3] if args.size()>3 else "")
		if not failures: map_id=await install(args[2],"map","")
		if not failures:
			var state:=FileAccess.open("user://selection.json",FileAccess.WRITE)
			state.store_string(JSON.stringify([car_id,map_id]))
			state.close()
			app.save()
			if car_id: stats()
			await shot("garage")
	elif args[0]=="restart":
		var ids=JSON.parse_string(FileAccess.get_file_as_string("user://selection.json"))
		if expect(ids is Array and ids.size()==2,"first launch state"):
			car_id=ids[0]
			map_id=ids[1]
			if car_id: expect(app.settings.car==car_id and app.store.catalog.has(car_id),"car on cold launch")
			if map_id: expect(app.settings.map==map_id and app.store.catalog.has(map_id),"map on cold launch")
			if not failures:
				if car_id: stats()
				await shot("restored")
				if map_id: await drive()
	else: expect(false,"arguments")
	note("failures="+str(failures))
	app.free()
	await create_timer(.2).timeout
	quit(1 if failures else 0)
