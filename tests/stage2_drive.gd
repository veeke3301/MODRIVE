extends SceneTree
# Opt-in smoke drive for a user-supplied native BeamNG ZIP. No map-specific
# coordinates, artificial ground, or corrections to the car's trajectory.
const Store=preload("res://mods/mod_store.gd")
const Stage=preload("res://game/stage.gd")
const Driver=preload("res://game/driver.gd")
const Coupe=preload("res://game/coupe.gd")

func _init() -> void: call_deferred("run")

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if not args:
		print("Supply an original level ZIP after --")
		quit(2)
		return
	var dir:="user://drive-%d"%Time.get_ticks_usec()
	var store:=Store.new(dir)
	var start:=Time.get_ticks_msec()
	var cards:=await store.inspect(args[0],self)
	var options:=cards.filter(func(c):return c.ext=="level")
	print("index=",options.size()," time_ms=",Time.get_ticks_msec()-start," ",store.last_report.describe())
	if options.is_empty():
		store.shutdown()
		quit(1)
		return
	var selected:Dictionary=options[0]
	var id:=await store.install_choice(selected,self,"",true)
	print("install=",id," time_ms=",Time.get_ticks_msec()-start," ",store.last_report.describe())
	store.shutdown()
	if not id:
		quit(1)
		return
	store=Store.new(dir)
	var car:Node3D
	if args.size()>1:
		var vehicles:=await store.inspect(args[1],self)
		var choices:=vehicles.filter(func(c):return c.kind=="car")
		var vehicle_id:=""
		if choices: vehicle_id=await store.install_choice(choices[0],self,"",true)
		print("vehicle=",vehicle_id," ",store.last_report.describe())
		store.shutdown()
		store=Store.new(dir)
		if vehicle_id and store.catalog.has(vehicle_id) and FileAccess.get_sha256(store.path_of(store.catalog[vehicle_id]))==choices[0].sha:
			car=store.load_mod(vehicle_id)
		if not car:
			print("FAIL vehicle install or reload ",store.last_report.describe())
			quit(1)
			return
		print("vehicle reload=",store.catalog[vehicle_id].name," ",store.last_report.describe())
	if not store.catalog.has(id) or FileAccess.get_sha256(store.path_of(store.catalog[id]))!=selected.sha:
		print("FAIL catalog or stored package")
		quit(1)
		return
	var map=await store.load_level_async(id,self)
	print("reload=",map!=null," time_ms=",Time.get_ticks_msec()-start," ",store.last_report.describe())
	if not map:
		quit(1)
		return
	var scene:=Stage.new()
	root.add_child(scene)
	scene.setup(false,1)
	scene.add_child(map)
	var pose:Transform3D=map.get_meta("spawn")
	var driver:=Driver.new()
	scene.add_child(driver)
	if not car:
		car=Coupe.new()
		car.construct()
	driver.setup(car,scene.camera,pose)
	map.follow(driver)
	driver.fall_limit=map.get_meta("floor_limit")
	for i in 60: await physics_frame
	var rest:=driver.is_on_floor()
	print("at rest=",rest," position=",driver.position," spawn=",map.get_meta("start_name"))
	driver.throttle=1
	var contact:=0
	var peak:=0.0
	var max_dist:=0.0
	var crossings:=0
	var prev:Vector2i=map.center
	for i in 210:
		if i==60: driver.orbit(Vector2(240,35))
		if i in [125,165]: driver.change_camera()
		await physics_frame
		peak=maxf(peak,driver.speed)
		max_dist=maxf(max_dist,driver.position.distance_to(pose.origin))
		if driver.is_on_floor(): contact+=1
		if map.center!=prev: crossings+=1
		prev=map.center
	driver.throttle=0
	driver.brake=true
	for i in 160: await physics_frame
	var stopped:=driver.is_on_floor() and absf(driver.speed)<.1
	print("distance=",max_dist," speed_peak=",peak," contact=",contact,"/210 crossings=",crossings," stopped=",stopped," forest_index=",map.props.level.forest.count," forest_drawn=",map.props.forest_placements," props=",map.props.placements," tiles=",map.lod.tiles.size()," images=",map.materials.images.size()," center=",map.center)
	driver.reset()
	for i in 60: await physics_frame
	var reset_ok:=driver.is_on_floor() and driver.position.distance_to(pose.origin)<1.5
	var ok:bool=rest and peak>5 and max_dist>10 and contact>180 and stopped and reset_ok and not map.failed_near and not map.lod.failed and scene.camera.global_transform.is_finite() and not store.last_report.error
	print("reset=",reset_ok," built=",map.built," lod=",map.lod.loaded," ",store.last_report.describe())
	scene.free()
	store.shutdown()
	print("PASS map drive" if ok else "FAIL map drive")
	quit(0 if ok else 1)
