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
	var store := Store.new(dir.path_join("mods"))
	for file in ["broken.glb","url.glb","loop.glb","bad_id.zip","oversize.zip","bad_dep.zip","bad_manifest.zip","missing_model.zip","traversal.zip","invalid.zip","duplicate.zip","foreign.zip"]:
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
	ui.activate("garage")
	await process_frame
	ui.activate("paint:2")
	expect(app.settings.paint==2 and app.car.paint.albedo_color.is_equal_approx(Color(Coupe.COLORS[2])),"paint selection")
	ui.activate("home")
	ui.activate("play")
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
	app.free()
	print("MODRIVE tests: %d checks, %d failures" % [count,failures])
	quit(1 if failures else 0)
