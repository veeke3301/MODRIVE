extends SceneTree
const Store = preload("res://mods/mod_store.gd")
const Driver = preload("res://game/driver.gd")
const Coupe = preload("res://game/coupe.gd")
const Stage = preload("res://game/stage.gd")
const Circuit = preload("res://game/circuit.gd")
var failures := 0
var count := 0

func expect(condition, message:String) -> void:
	count += 1
	if not condition:
		print("FAIL ",message)
		failures += 1

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var dir := OS.get_cmdline_user_args()[0]
	await test_import_pipeline(dir)
	await test_collection(dir)
	await test_native(dir)
	await test_vehicle_config(dir)
	test_corsa(dir)
	test_topology(dir)
	test_memory()
	var store := Store.new(dir.path_join("mods"))
	for file in ["stride.glb","bad_ref.glb","wrong_scene.glb","broken.glb","url.glb","loop.glb","bad_id.zip","oversize.zip","bad_dep.zip","bad_manifest.zip","missing_model.zip","traversal.zip","invalid.zip","duplicate.zip","foreign.zip"]:
		expect(not store.install(dir.path_join(file),"car") and store.last_report.error,file+" should fail")
	expect("JBeam" in store.last_report.error and "KN5" in store.last_report.error,"diagnose foreign formats")
	expect(store.catalog.is_empty(),"no partial installs")
	expect(store.install(dir.path_join("copper.zip"),"car")=="copper",store.last_report.describe())
	expect("tones" in store.status("copper"),"dependency blocks selection")
	expect(store.install(dir.path_join("tones.zip"),"car")=="tones",store.last_report.describe())
	expect(not store.status("copper"),"dependency resolved")
	store.disabled.append("tones")
	expect(store.status("copper")!="","disabled library")
	store.disabled.clear()
	var car := store.load_mod("copper")
	expect(car!=null,"real GLB decode")
	if car:
		var mat = car.get_child(0).get_child(0).get_active_material(0)
		expect(is_equal_approx(mat.metallic,0.7) and mat.albedo_texture!=null,"PBR and texture conversion")
		car.free()
	expect(not store.install(dir.path_join("copper.zip"),"map"),"duplicate id refused")
	expect(store.install(dir.path_join("missing.zip"),"car")=="missing" and store.last_report.notes.size()>=2,"missing texture and material warnings")
	expect(store.install(dir.path_join("seat.zip"),"car")=="seat","interior")
	expect(store.install(dir.path_join("field.zip"),"car")=="field","map")
	var standalone := store.install(dir.path_join("car.glb"),"car")
	expect(standalone.begins_with("glb_car_"),"loose GLB")
	store.scan()
	expect(store.catalog.get(standalone,{}).get("name")=="car.glb","GLB title persists")
	expect(store.catalog.size()==6 and store.issues.is_empty(),"rescan from disk")
	expect("Цикл" in store.dependencies.check("a",{"a":{"dependencies":["b"]},"b":{"dependencies":["a"]}},[]),"cycle")
	var world := Stage.new()
	root.add_child(world)
	world.setup(false,1)
	var map := store.load_mod("field")
	if map:
		world.add_child(map)
		var d := Driver.new()
		world.add_child(d)
		var sample := store.load_mod(standalone)
		d.setup(sample,world.camera,map.get_meta("spawn"),store.load_mod("seat"))
		d.change_camera()
		d.change_camera()
		expect(d.interior.visible and not d.model.visible,"cockpit camera")
		d.throttle = 1.0
		for i in 95: await physics_frame
		expect(d.is_on_floor() and d.speed>3.0 and d.position.z<9.0,"accelerate on imported map")
		d.reset()
		expect(d.position.z==10.0 and d.speed==0.0,"reset to spawn")
	else:
		expect(false,"load previously installed map")
	world.free()
	var circuit := Circuit.new()
	root.add_child(circuit)
	circuit.build()
	var coupe := Coupe.new()
	circuit.add_child(coupe)
	coupe.construct()
	expect(coupe.wheels.size()==4 and circuit.has_meta("spawn"),"built-in assets")
	circuit.free()
	var app = load("res://app/Main.tscn").instantiate()
	root.add_child(app)
	for i in 3: await process_frame
	var ui = app.ui
	expect(ui.screen=="home" and ui.hitboxes.has("play"),"dashboard ready")
	# Hit the actual touch rectangles, including the return button on each panel.
	for tab in ["garage","maps","mods","settings","import"]:
		tap_button(ui,tab)
		for frame in 2: await process_frame
		expect(ui.screen==tab and ui.hitboxes.has("home"),"open "+tab+" by touch")
		tap_button(ui,"home")
		for frame in 2: await process_frame
		expect(ui.screen=="home" and ui.hitboxes.has("play"),"return from "+tab)
	ui.activate("garage")
	await process_frame
	ui.activate("paint:2")
	expect(app.settings.paint==2 and app.car.paint.albedo_color.is_equal_approx(Color(Coupe.COLORS[2])),"paint selection")
	ui.activate("home")
	app.settings.map="builtin_map"
	app.normalize()
	ui.activate("play")
	expect(ui.screen=="maps" and not app.driver and not app.list_content("map"),"empty garage prompts to import a map")
	expect(app.store.install(dir.path_join("field.zip"),"map")=="field","install test road")
	app.normalize()
	expect(app.settings.map=="field","first installed map selected")
	ui.show_screen("home")
	ui.activate("play")
	while app.busy: await process_frame
	for i in 30:
		await physics_frame
		if app.driver.is_on_floor(): break
	expect(ui.screen=="drive" and app.driver.is_on_floor(),"drive from home")
	ui.pointer(1,ui.hitboxes.hold_left.get_center(),true)
	ui.pointer(2,ui.hitboxes.hold_gas.get_center(),true)
	for i in 15: await physics_frame
	expect(app.driver.speed>0.1 and app.driver.steer_angle>0,"two simultaneous touches")
	ui.activate("pause")
	expect(ui.touches.is_empty() and app.driver.stopped,"pause resets controls")
	ui.activate("leave")
	expect(ui.screen=="home" and app.driver==null and app.car!=null,"return to studio")
	Store.Storage.remove(app.store,["field"])
	app.normalize()
	# Exercise the file dialog callback with real fixtures. Android's system picker
	# itself needs a device. test.sh isolates user:// from the owner's garage.
	if OS.get_environment("XDG_DATA_HOME")==dir.path_join("userdata"):
		await test_restore(app,dir)
	else:
		app.free()
	print("MODRIVE tests: %d checks, %d failures" % [count,failures])
	quit(1 if failures else 0)

func tap_button(ui, id:String) -> void:
	if not ui.hitboxes.has(id):
		expect(false,"missing button "+id)
		return
	var position:Vector2 = ui.hitboxes[id].get_center()
	ui.pointer(7,position,true)
	ui.pointer(7,position,false)

func test_restore(app, dir:String) -> void:
	for file in ["car.glb","field.zip","seat.zip"]:
		await app.import_file(dir.path_join(file))
		expect(not app.busy and app.ui.screen=="review" and app.browser.checked().size()==1,"file review "+file)
		await app.browser.commit()
		expect(not app.busy and app.ui.screen=="complete" and not app.store.last_report.error,"file callback "+file)
	var cars:Array = app.list_content("car")
	if cars.size()!=2:
		expect(false,"one imported car alongside the demo")
		app.free()
		return
	var car_id:String = cars[1]
	await app.choose(car_id,"car")
	await app.choose("field","map")
	await app.choose("seat","interior")
	await app.import_file(dir.path_join("broken.glb"))
	if app.ui.screen=="review": await app.browser.commit()
	expect(not app.busy and app.store.last_report.error and app.store.catalog.size()==3,"failure leaves garage intact")
	for i in 2: await process_frame
	tap_button(app.ui,"details")
	for i in 2: await process_frame
	expect(app.ui.screen=="report" and "broken" in app.import_details[0] and app.import_details.size()>1,"view diagnostics after import")
	app.back()
	expect(app.ui.screen=="mods","return from import report")
	app.ui.show_screen("home")
	await app.browser.stop_preview()
	app.free()
	var restored = load("res://app/Main.tscn").instantiate()
	root.add_child(restored)
	while restored.busy: await process_frame
	for i in 3: await process_frame
	expect(restored.settings.car==car_id and restored.settings.map=="field" and restored.settings.interior=="seat","garage selection survives restart")
	var ui = restored.ui
	tap_button(ui,"play")
	while restored.busy: await process_frame
	for i in 4: await process_frame
	if not restored.driver:
		expect(false,"restored setup starts a drive")
		restored.free()
		return
	expect(restored.driver.interior!=null and restored.driver.spawn_pose.origin.z==10.0,"drive uses saved map and interior")
	tap_button(ui,"camera")
	tap_button(ui,"camera")
	expect(restored.driver.interior!=null and restored.driver.interior.visible,"touch switches to interior")
	ui.pointer(8,ui.hitboxes.hold_gas.get_center(),true)
	restored.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	restored.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	restored.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	expect(ui.screen=="pause" and ui.touches.is_empty() and restored.driver.stopped,"background releases gas and keeps the drive paused")
	restored.back()
	expect(ui.screen=="drive" and not restored.driver.stopped,"resume via system back")
	restored.back()
	for i in 2: await process_frame
	var original:Node3D=restored.car
	tap_button(ui,"leave")
	expect(restored.car==original and original.visible and original.get_parent()==restored.stage,"reuse visible model from cockpit without decoding again")
	expect(ui.screen=="home" and restored.driver==null and restored.settings.car==car_id,"restored drive returns to garage")
	await test_browser(restored,dir)
	restored.free()

func touch(ui,id:String) -> void:
	for frame in 2: await process_frame
	tap_button(ui,id)
	for frame in 2: await process_frame
	while ui.app.busy: await process_frame

func test_browser(app,dir:String) -> void:
	var ui=app.ui
	var b=app.browser
	var source:=dir.path_join("collection.zip")
	var sha:=FileAccess.get_sha256(source)
	await touch(ui,"import")
	await touch(ui,"options")
	await touch(ui,"maximum")
	expect(app.store.maximum and app.settings.maximum,"maximum texture option")
	await touch(ui,"maximum")
	await touch(ui,"browse_back")
	expect(not ui.hitboxes.has("download"),"import is local only")
	await app.import_file(dir.path_join("direct.dae"))
	expect(b.cards.size()==1 and b.cards[0].kind=="model" and b.checked().is_empty(),"standalone DAE requires a category")
	await touch(ui,"all")
	await touch(ui,"mark:0")
	expect(b.checked().is_empty(),"an ambiguous DAE cannot be submitted as an unknown type")
	await touch(ui,"category:0")
	expect(b.checked().size()==1 and b.cards[0].kind=="car","explicit car selection")
	await touch(ui,"browse_back")
	await app.import_file(source)
	expect(b.cards.size()==7 and b.checked().size()==6,"one suggested trim per car even in a mixed ZIP")
	await touch(ui,"all")
	expect(b.checked().size()==7,"explicit selection of all trims")
	await touch(ui,"all")
	await touch(ui,"mark:0")
	await touch(ui,"later")
	await touch(ui,"mark:3")
	expect(b.checked().size()==2,"selection persists across pages")
	await touch(ui,"commit")
	expect(ui.screen=="complete" and b.installed.size()==2 and b.failed==0,"two selected items installed")
	await touch(ui,"mods")
	expect(ui.search.visible and b.library.size()==5 and b.total_bytes>0,"installed cards and storage")
	await touch(ui,"filter_kind")
	expect(b.filtered and b.filtered.all(func(c):return c.kind=="car"),"filter cars")
	await touch(ui,"filter_kind")
	expect(b.filtered and b.filtered.all(func(c):return c.kind=="map"),"filter maps")
	for step in 3: await touch(ui,"filter_kind")
	await touch(ui,"sort")
	expect(b.sort_index==1,"sort control")
	await app.import_file(source)
	expect(b.checked().size()==5 and b.cards[0].duplicate and b.cards[3].duplicate,"exclude duplicates on repeat")
	await touch(ui,"mark:0")
	expect(not b.cards[0].selected,"duplicate tap leaves previous install")
	await touch(ui,"commit")
	expect(b.installed.size()==5 and app.store.catalog.size()==10,"install all remaining entries")
	await touch(ui,"mods")
	ui.search.text="Sprint · Snow"
	ui.search.text_changed.emit(ui.search.text)
	expect(b.filtered.size()==1,"case independent search")
	var key:String=b.filtered[0].id
	await touch(ui,"inspect_id:"+key)
	await touch(ui,"switch:"+key)
	expect(key in app.store.disabled,"disable selected model")
	await touch(ui,"switch:"+key)
	await touch(ui,"align")
	await touch(ui,"flip")
	await touch(ui,"more:0")
	await touch(ui,"save_pose")
	var adjustment:Array=app.store.adjustment(key)
	expect(is_equal_approx(adjustment[0],1.1) and absf(adjustment[5])==180,"scale and reverse direction")
	await touch(ui,"again")
	expect(ui.screen=="mods" and not app.store.status(key) and app.store.adjustment(key)==adjustment,"reinstall preserves local fit")
	await touch(ui,"inspect_id:"+key)
	# Simulate a file picker callback for an update without opening a desktop dialog.
	b.replacement=key
	await app.import_file(source)
	var target:int=b.cards.find_custom(func(c):return c.title=="Sprint · Snow")
	expect(target>=0 and b.checked().size()==1,"only one compatible replacement at a time")
	if target>=0:
		b.toggle_card(target)
		await touch(ui,"commit")
		expect(b.installed==[key] and app.store.catalog.size()==10 and app.store.adjustment(key)==adjustment,"replace one item without resetting its position")
		await touch(ui,"mods")
		ui.search.text="Sprint · Snow"
		ui.search.text_changed.emit(ui.search.text)
		await touch(ui,"inspect_id:"+key)
	await touch(ui,"delete_one")
	await touch(ui,"cancel_delete")
	expect(ui.screen=="manage" and app.store.catalog.has(key),"cancel removal")
	await touch(ui,"browse_back")
	ui.search.text="Sprint"
	ui.search.text_changed.emit(ui.search.text)
	await touch(ui,"all")
	var n:int=b.selected.size()
	await touch(ui,"delete_many")
	expect(n==2 and ui.screen=="delete" and b.pending_remove.size()==2,"confirm filtered bulk delete")
	await touch(ui,"remove_confirmed")
	expect(not app.store.catalog.has(key) and app.store.catalog.size()==10-n and FileAccess.get_sha256(source)==sha,"bulk delete owns only installed copies")
	await app.import_file(source)
	await touch(ui,"browse_back")
	expect(not b.cards and not app.store.staging and app.store.catalog.size()==10-n,"cancel review releases private copies")
	ui.show_screen("garage")
	await touch(ui,"cabins")
	await touch(ui,"solo:seat")
	expect(app.driver and app.settings.car=="seat" and app.car.has_meta("standalone_cabin"),"drive the cabin by itself")
	if app.driver: app.leave()
	await b.stop_preview()

func test_import_pipeline(dir:String) -> void:
	var store:=Store.new(dir.path_join("inbox"))
	var job:=Store.Job.new()
	expect(not job.fits_disk(job.RESERVE+10,11) and job.fits_disk(job.RESERVE+10,10),"disk reserve")
	for file in ["link.zip","ambiguous.zip","headers.zip","bomb.zip","bad_length.zip"]:
		expect(not store.install(dir.path_join(file),"car") and store.last_report.error,"reject "+file)
	# Godot logs an engine error for the deliberately invalid zlib trailer.
	# Capture the returned error and require the specific CRC diagnostic.
	var printing:=Engine.print_error_messages
	Engine.print_error_messages=false
	var corrupt:=store.install(dir.path_join("bad_crc.zip"),"car")
	Engine.print_error_messages=printing
	expect(not corrupt and "CRC" in store.last_report.error and store.catalog.is_empty(),"CRC mismatch prevents install")
	var diagnostics:=Store.Report.new()
	var zip:=Store.Pack.Archive.new()
	var file:=dir.path_join("payload.zip")
	expect(zip.open(file,FileAccess.open(file,FileAccess.READ),job,diagnostics),"ZIP index")
	var data=zip.read("extra/large.bin",1024*1024)
	expect(data.size()==524288 and data[524287]==255,"stream across DEFLATE blocks")
	expect(zip.read("extra/large.bin",100).is_empty() and diagnostics.error,"entry budget")
	var id:=await store.install_async(dir.path_join("wrapper.zip"),"car",self)
	expect(id.begins_with("glb_car_"),"stored ZIP64 entry and comment "+store.last_report.describe())
	expect(store.install(dir.path_join("nested.zip"),"car")=="nested","nested manifest")
	store.scan()
	expect(store.catalog.size()==2 and store.issues.is_empty(),"nested ZIP survives scan")
	var cancel:=func():
		if store.job: store.job.cancel()
	cancel.call_deferred()
	expect(not await store.install_async(dir.path_join("mixed.zip"),"car",self),"cancel before commit")
	expect(store.last_report.error.contains("отмен") and store.catalog.size()==2 and not FileAccess.file_exists(store.directory.path_join(".installing")),"cancel cleanup")
	expect(await store.install_async(dir.path_join("mixed.zip"),"car",self)!="","retry after cancellation")

	var disk:=Store.new(dir.path_join("paged"))
	disk.job=Store.Job.new()
	disk.job.budget=32*1048576
	var packed_id:=disk.finish(disk.prepare(dir.path_join("uniform.zip"),"car",disk.job))
	expect(packed_id!="" and not disk.last_report.error,"rigged GLB from a bounded disk window")
	expect(not Array(DirAccess.get_files_at(disk.directory)).any(func(f):return f.begins_with(".model-working-")),"release the model scratch file")
	var options:=await disk.inspect(dir.path_join("classic.zip"),self)
	expect(options.size()==2 and "Stock" in options[0].title,"show stock before the custom default")
	var classic:=await disk.install_choice(options[0],self,"",true)
	expect(classic and not FileAccess.file_exists(options[0].source) and FileAccess.file_exists(dir.path_join("classic.zip")),"adopt only the private review file")
	var painted:=disk.load_mod(classic) if classic else null
	var legacy=painted.get_child(0).get_child(0).get_active_material(0) if painted else null
	expect(legacy and legacy.albedo_texture and legacy.albedo_color.r<legacy.albedo_color.b and legacy.transparency==0,"legacy color, mapped DDS and opaque paint")
	if painted: painted.free()
	disk.discard()
	var high:=store.install(dir.path_join("uniform.zip"),"car")
	expect(high and "скелета" in store.last_report.describe(),"valid >500:1 deflate stream")
	var wide:=store.load_mod(high) if high else null
	var paint=wide.get_child(0).get_child(0).get_active_material(0) if wide else null
	expect(paint and paint.albedo_texture and paint.albedo_texture.get_width()==8192,"8K wide PNG on rigged GLB from ZIP")
	if wide: wide.free()
	var twins:=store.install(dir.path_join("twins.zip"),"car")
	var model:=store.load_mod(twins) if twins else null
	expect(model and model.get_child(0).get_child_count()==2 and is_equal_approx(model.get_meta("extent").x,1.8),"JBeam repeated flexbodies in metres over centimetre DAE")
	if model: model.free()
	for file_name in ["centimetres.glb","millimetres.glb"]:
		id=store.install(dir.path_join(file_name),"car")
		model=store.load_mod(id) if id else null
		expect(model and model.get_meta("extent").is_equal_approx(Vector3(1.8,1.25,4)),"infer units "+file_name)
		if model: model.free()
	var path:=dir.path_join("rig.glb")
	id=await store.install_async(path,"car",self)
	expect(id and "скелета" in store.last_report.describe(),"accept rig and animation, explain static fallback")
	if not id: return
	expect(FileAccess.get_sha256(store.path_of(store.catalog[id]))==FileAccess.get_sha256(path),"rigged original intact")
	var source:=FileAccess.get_file_as_bytes(path)
	for size in [256,128,1]:
		var report:=Store.Report.new()
		var textures:=Store.Textures.new()
		if size==128: textures.limit_pixels=128*128+64*64
		if size==1: textures.decode_pixels=64*64
		model=store.assets.decoders.glb.convert(source,report,textures)
		expect(model and model.get_child_count()==1 and model.get_child(0) is MeshInstance3D,"static geometry only")
		if not model: continue
		var material=model.get_child(0).get_active_material(0)
		expect(material and material.albedo_texture and material.albedo_texture.get_width()==size and material.emission_texture and material.emission_texture.get_width()==64,"fit large GLB texture, retain small texture · "+str(size))
		model.free()
	expect(source==FileAccess.get_file_as_bytes(path),"no in-place changes to GLB input")

func test_native(dir:String) -> void:
	var store:=Store.new(dir.path_join("native"))
	for file in ["truncated.kn5","invalid.dae","unavailable.kn5","two_cars.zip"]:
		expect(not store.install(dir.path_join(file),"car") and store.last_report.error,"reject "+file)
	expect(store.catalog.is_empty(),"no partial conversions")
	var wid:=store.install(dir.path_join("wheels.dae"),"car")
	var wheel:=store.load_mod(wid) if wid else null
	expect(wheel and wheel.get_meta("wheel_centers",{}).has("fl") and is_equal_approx(wheel.get_meta("extent").x,1.8),"DAE triangles, units and wheel center")
	if wheel: wheel.free()
	var partial:=store.install(dir.path_join("partial.zip"),"car")
	expect(partial and "no-paint.dds" in store.last_report.describe() and "missing_exhaust" in store.last_report.describe(),"warn on optional missing texture and part")
	expect("sfxBlend2D" in store.last_report.describe(),"diagnose unavailable engine blend")
	for file in ["beam.zip","corsa.zip","direct.kn5","direct.dae"]:
		var id:=await store.install_async(dir.path_join(file),"car",self)
		var info:=store.last_report.describe()
		print("Source ",file," ",id," ",info)
		expect(not id.is_empty(),"install "+file+" "+info)
		if not id: continue
		var cache:=store.directory.path_join(id+"."+store.vehicle.REVISION+".glb")
		expect(FileAccess.file_exists(cache) and FileAccess.get_sha256(store.path_of(store.catalog[id]))==FileAccess.get_sha256(dir.path_join(file)),"cache and original "+file)
		if file=="corsa.zip": expect("BANK" in info and "ACD" in info,"diagnose unsupported resources")
		store.scan()
		if file=="beam.zip":
			var digest:=FileAccess.get_sha256(cache)
			var bad:=FileAccess.open(cache,FileAccess.WRITE)
			bad.store_string("incomplete")
			bad.close()
			var recovered:=await store.load_installed(id,self)
			expect(recovered and FileAccess.get_sha256(cache)==digest and not store.job,"worker rebuilds damaged cache from original")
			if recovered: recovered.free()
		var car:=await store.load_installed(id,self)
		expect(car and car.get_meta("extent").is_equal_approx(Vector3(1.8,1.25,4)),"dimensions on reload "+file+" "+store.last_report.describe())
		if not car: continue
		var pieces:=car.get_child(0)
		var mat=pieces.get_child(0).get_active_material(0)
		if file=="corsa.zip":
			expect(car.get_meta("driver_position",Vector3.ZERO).is_equal_approx(Vector3(.34,1.1,-.18)),"open INI driver eyes")
		if file=="beam.zip":
			expect(pieces.get_child_count()==2 and pieces.has_node("body_a") and not pieces.has_node("body_b"),"JBeam slot and PC choice")
			expect(is_equal_approx(mat.metallic,0.2) and mat.albedo_texture and mat.albedo_texture.get_width()==16,"DDS baseColorMap and JSON")
			expect(car.has_meta("engine_loop") and car.get_meta("engine_loop").loop_end==1024,"compatible PCM engine loop")
		if file=="corsa.zip" or file.ends_with("kn5"):
			expect(mat.albedo_texture!=null and is_equal_approx(mat.roughness,0.5),"KN5 embedded PNG and scalar")
		if file in ["beam.zip","corsa.zip"]:
			expect(car.has_meta("integrated_cabin"),"built-in cabin "+file)
			var world:=Stage.new()
			root.add_child(world)
			world.setup(false,1)
			var circuit:=Circuit.new()
			world.add_child(circuit)
			circuit.build()
			var d:=Driver.new()
			world.add_child(d)
			d.setup(car,world.camera,circuit.get_meta("spawn"))
			d.change_camera()
			d.change_camera()
			expect(d.camera_mode==2 and d.model.visible,"cockpit "+file)
			d.throttle=1
			for i in 65: await physics_frame
			expect(d.is_on_floor() and d.speed>2,"accelerate "+file)
			world.free()
		else: car.free()
		DirAccess.remove_absolute(cache)
		car=store.load_mod(id)
		expect(car and FileAccess.file_exists(cache),"rebuild missing cache "+file)
		if car: car.free()

func test_vehicle_config(dir:String) -> void:
	var folder:=dir.path_join("vehicle_config")
	var store:=Store.new(folder)
	for file in ["configured.zip","unavailable_optional.zip"]:
		var id:=await store.install_async(dir.path_join(file),"car",self)
		expect(id!="","import configuration "+file+" "+store.last_report.describe())
		if not id: continue
		store=Store.new(folder)
		var car:=store.load_mod(id)
		expect(car!=null,"reload configured car "+file)
		if not car: continue
		var hubs:Dictionary=car.get_meta("wheel_centers",{})
		expect(hubs.size()==2 and is_equal_approx(hubs.fl.x,-.8) and is_equal_approx(hubs.fr.x,.8),"placement groups survive cache")
		var mat=car.get_child(0).get_child(0).get_active_material(0)
		expect(mat.albedo_color.b>mat.albedo_color.r and is_equal_approx(mat.metallic,.46) and is_equal_approx(mat.albedo_color.a,1),"green mask selects second paint, preserves alpha")
		if file=="configured.zip":
			expect(car.get_meta("driver_position",Vector3.ZERO).is_equal_approx(Vector3(-.36,1.1,-.2)),"literal dash camera with PC offset")
			var sound=car.get_meta("engine_loop",false)
			expect(sound and sound.loop_end==4 and sound.mix_rate==44100 and sound.data.decode_s16(2)<0 and sound.data.decode_s16(4)>0,"float WAV to PCM16")
		else:
			expect(not car.has_meta("driver_position") and not car.has_meta("engine_loop"),"no script evaluation and no external sound")
		car.free()

func test_corsa(dir:String) -> void:
	var store:=Store.new(dir.path_join("corsa"))
	for file in ["ac_many.zip","ac_bad_path.zip"]:
		expect(not store.install(dir.path_join(file),"car") and store.last_report.error,"reject ambiguous or invalid car path "+file)
	var cases:={"ac_skin.zip":8,"ac_manyskins.zip":1,"ac_external.zip":32}
	for file in cases:
		var id:=store.install(dir.path_join(file),"car")
		var info:=store.last_report.describe()
		expect(id!="","AC layout "+file+" "+info)
		if not id: continue
		store.scan()
		var car:=store.load_mod(id)
		expect(car!=null,"KN5 reload "+file)
		if not car: continue
		var m=car.get_child(0).get_child(0).get_active_material(0)
		expect(m.albedo_texture and m.albedo_texture.get_width()==cases[file],"AC texture priority "+file)
		if file=="ac_skin.zip":
			expect(store.catalog[id].name=="Workshop Touring" and "Окраска" in info,"car metadata and skin")
			expect(car.get_meta("driver_position",Vector3.ZERO).is_equal_approx(Vector3(.25,1.08,.05)),"INI remains relative to car, not LOD")
		if file=="ac_manyskins.zip": expect("Несколько вариантов" in info,"warn on ambiguous skin")
		car.free()

func test_topology(dir:String) -> void:
	var store:=Store.new(dir.path_join("topology"))
	for file in ["bad_index.glb","bad_strip.glb","bad_fan.glb"]:
		expect(not store.install(dir.path_join(file),"car") and store.last_report.error,"reject invalid indices "+file)
	var cases:={"strip.glb":12,"fan.glb":18,"groups.glb":36,"explicit_triangles.glb":3}
	for file in cases:
		var path:=dir.path_join(file)
		var id:=store.install(path,"car")
		expect(id!="","import GLB "+file+" "+store.last_report.describe())
		if not id: continue
		var car:=store.load_mod(id)
		expect(car and car.get_child(0).get_child(0).mesh.surface_get_array_index_len(0)==cases[file],"triangle count "+file)
		if not car: continue
		var hubs:Dictionary=car.get_meta("wheel_centers",{})
		if file=="groups.glb": expect(hubs.has("fr") and car.has_meta("integrated_cabin"),"preserve semantic parents")
		else: expect(hubs.has("fl"),"left front wheel "+file)
		expect(FileAccess.get_sha256(store.path_of(store.catalog[id]))==FileAccess.get_sha256(path),"retain topology source "+file)
		car.free()
	var loader=preload("res://mods/car_loader.gd")
	expect(loader.wheel_id("WHEEL_LF_Hub")=="fl" and loader.wheel_id("WHEEL_LR_Mesh")=="rl","KN5 left wheels")
	expect(loader.wheel_id("WHEEL_RF_Hub")=="fr" and loader.wheel_id("WHEEL_RR_Mesh")=="rr","KN5 right wheels")
	expect(loader.wheel_id("wheel_front")=="" and loader.wheel_id("steeringWheel")=="","ignore ambiguous wheel labels")
	var decoder=store.assets.decoders.glb
	var report:=Store.Report.new()
	var plan:={}
	var ok:bool=decoder.preflight(FileAccess.get_file_as_bytes(dir.path_join("strip.glb")),report,Store.Textures.new(),plan)
	expect(ok and plan.extra.to_int32_array()==PackedInt32Array([0,1,2,2,1,3,4,5,6,6,5,7]),"strip winding survives repeated vertices")

func test_memory():
	var job=Store.Job
	expect(job.parse_available("MemTotal: 88888888 kB\nMemFree: 1 kB\nMemAvailable: 12345 kB\n")==12345*1024,"available RAM, not total or free")
	expect(job.parse_available("MemTotal: 100000 kB")==0,"missing available")
	expect(job.android_usable(6<<30,12<<30,384<<20,false)==(6<<30)-(384<<20),"64-bit Android memory and OS threshold")
	expect(job.android_usable(600<<20,4<<30,128<<20,true)==1,"low memory must not select fallback")
	expect(job.android_usable(128<<20,4<<30,130<<20,false)==1,"Android below LMK reserve")
	expect(job.android_usable(14<<30,8<<30,256<<20,false)==0,"impossible Android sample rejected")
	var current:=Store.Job.new()
	expect(current.memory_summary().contains("МиБ") and current.memory_source!="","import RAM diagnostic")
	current.budget=85<<20
	expect(current.geometry_elements()==12000000 and current.geometry_parts()==2048,"small-device ceilings")
	current.budget=1024<<20
	expect(current.geometry_elements()>12000000 and current.geometry_parts()==4096,"expand on large-memory devices")
	current.budget=1536<<20
	expect(current.geometry_elements()==48000000 and current.geometry_records()>=4*current.geometry_parts()+256,"hard limits cover accessor and image views")
	expect(job.compute_budget(4*1073741824,true)>job.compute_budget(4*1073741824,false),"maximum import mode")
	expect(job.compute_budget(512*1048576,true)<128*1048576,"small memory stays bounded")

func test_collection(dir:String) -> void:
	var folder:=dir.path_join("selection")
	var store:=Store.new(folder)
	var source:=dir.path_join("collection.zip")
	var sha:=FileAccess.get_sha256(source)
	var cards:=await store.inspect(source,self)
	expect(cards.size()==7,"two Beam trims, another car, two AC skins, highway and cabin")
	var ids:=[]
	var test_id:=""
	for card in cards:
		if card.title=="Sprint · Snow":
			var image=await store.preview(card,self)
			expect(image is Image and image.get_width()==8,"configuration image from archive")
		if card.kind=="interior":
			var model=await store.preview(card,self)
			expect(model is Node3D and model.get_child_count()>0,"geometry for generated preview")
			if model: model.free()
		var id:=await store.install_choice(card,self)
		expect(id and id==card.id and not id in ids,card.title+" · "+store.last_report.describe())
		if id:
			ids.append(id)
			if card.title=="Sprint · Snow":
				test_id=id
				expect("Не удалось разобрать" not in store.last_report.describe(),"empty JBeam array column")
	store.discard()
	store=Store.new(folder)
	expect(store.catalog.size()==7 and not store.issues,"re-open selected items")
	for id in ids:
		var model=store.load_mod(id)
		expect(model!=null,"reloaded "+id)
		if model: model.free()
	var duplicates:=await store.inspect(source,self)
	expect(duplicates.size()==7 and duplicates.all(func(c):return c.duplicate and not c.selected),"do not silently overwrite")
	store.discard()
	if test_id:
		var before:=Store.Storage.bytes(store,test_id)
		expect(before>FileAccess.get_size(source),"cache included in storage")
		expect(not await store.install_async(dir.path_join("broken.glb"),"car",self,{},test_id),"reject invalid replacement")
		expect(before==Store.Storage.bytes(store,test_id),"preserve previous version")
		expect(await store.reinstall(test_id,self)==test_id,"rebuild from private copy")
		ids.erase(test_id)
		var adjacent:int=Store.Storage.bytes(store,ids[0])
		var thumbnail:=folder.path_join(test_id+".preview.png")
		FileAccess.open(thumbnail,FileAccess.WRITE).store_8(1)
		expect(Store.Storage.remove(store,[test_id,"../collection"])==1,"delete exactly one selected trim")
		expect(not FileAccess.file_exists(thumbnail) and not FileAccess.file_exists(folder.path_join(test_id+"."+store.vehicle.REVISION+".glb")) and adjacent==Store.Storage.bytes(store,ids[0]),"remove private derivatives only")
		expect(Store.Storage.remove(store,ids)==6 and FileAccess.get_sha256(source)==sha,"bulk deletion leaves Downloads intact")
		expect(not Store.new(folder).catalog and not store.labels.has_section_key("choice",test_id),"deletion survives reboot")
	var manifest_cards:=await store.inspect(dir.path_join("bundle.zip"),self)
	expect(manifest_cards.size()==2,"nested manifests")
	for card in manifest_cards:
		expect(await store.install_choice(card,self)==card.id,"nested selection "+card.title)
	store.discard()
	var maps:=await store.inspect(dir.path_join("desert_highway.glb"),self)
	expect(maps.size()==1 and maps[0].kind=="map","standalone highway")
	store.discard()
	expect(not await store.inspect(dir.path_join("traversal.zip"),self),"scan rejects unsafe zip")
	store.discard()
	var level_zip:=dir.path_join("unbuilt_level.zip")
	var levels:=await store.inspect(level_zip,self)
	expect(levels.size()==1 and levels[0].kind=="map" and levels[0].ext=="level","level priority over DAE props")
	for kind in ["car","map"]:
		expect(not store.install(level_zip,kind) and "Карта BeamNG.drive" in store.last_report.error,"no misleading car import for "+kind)
	store.discard()

	var map_id:=await store.install_async(dir.path_join("mesa.zip"),"map",self)
	expect(map_id!="" and FileAccess.file_exists(folder.path_join(map_id+".terrain")),"commit TER after validation")
	if not map_id: return
	var interrupt:=func():
		if store.job: store.job.cancel()
	interrupt.call_deferred()
	var aborted=await store.load_level_async(map_id,self)
	expect(not aborted and "отмен" in store.last_report.error and store.job==null,"cancel level reload")
	if aborted: aborted.free()
	var road=await store.load_level_async(map_id,self)
	expect(road and road.has_meta("spawn") and absf(road.get_meta("spawn").origin.y-8.32)<.01,"project sky spawn onto native terrain")
	if road:
		expect(road.props.placements==1 and road.roads.samples>1 and is_nan(road.terrain.elevation(Vector3(255,0,-255))),"TER hole, instanced COLLADA CRLF, both road classes")
		road.free()
	expect(not store.install(dir.path_join("bad_ter.zip"),"map") and not FileAccess.file_exists(folder.path_join(".terrain-working")),"corrupt TER cannot replace installed map")
	DirAccess.remove_absolute(folder.path_join(map_id+".terrain"))
	road=store.load_mod(map_id)
	expect(road and FileAccess.file_exists(folder.path_join(map_id+".terrain")),"regenerate terrain cache")
	if road: road.free()
	expect(Store.Storage.remove(store,[map_id])==1 and not FileAccess.file_exists(folder.path_join(map_id+".terrain")),"remove private terrain only")

	var tiny:=store.install(dir.path_join("small_gt.glb"),"car")
	var gt:=store.load_mod(tiny) if tiny else null
	expect(gt and is_equal_approx(gt.get_meta("extent").z,4.5) and gt.get_meta("wheel_centers").fl.z<0,"small GLB vehicle faces forward in metres")
	if gt: gt.free()
	expect(store.set_adjustment(tiny,[1.1,0,0,0,0,180,0]),"manual corrections after automatic alignment")
	gt=store.load_mod(tiny) if tiny else null
	expect(gt and is_equal_approx(gt.get_meta("extent").z,4.95) and gt.get_meta("wheel_centers").fl.z>0,"manual yaw and scale take precedence")
	if gt: gt.free()
