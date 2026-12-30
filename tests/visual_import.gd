extends SceneTree
# Opt-in local rendered check. Use a disposable XDG_DATA_HOME outside the checkout.
# Usage: godot --script tests/visual_import.gd -- input.zip /tmp/screens [pc-name]
const Store=preload("res://mods/mod_store.gd")
const Stage=preload("res://game/stage.gd")
const Car=preload("res://game/coupe.gd")
const Driver=preload("res://game/driver.gd")

func _init() -> void: call_deferred("run")

func capture(path:String) -> bool:
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	var pic:=root.get_texture().get_image()
	if not pic or pic.is_empty(): return false
	print("capture ",path," size=",pic.get_size()," memory=",OS.get_static_memory_usage())
	return pic.save_png(path)==OK

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()<2 or not args[1].is_absolute_path() or DisplayServer.get_name()=="headless":
		print("Supply ZIP and a private absolute destination with an active display")
		quit(2)
		return
	var folder:String=args[1]
	if DirAccess.make_dir_recursive_absolute(folder)!=OK:
		quit(2)
		return
	var location:="user://visual-"+str(Time.get_ticks_usec())
	var store:=Store.new(location)
	var cards:=await store.inspect(args[0],self)
	print("found=",cards.size()," ",store.last_report.describe())
	var option:Dictionary={}
	for card in cards:
		print("category=",card.kind," name=",card.title)
		if option or card.kind not in ["car","map"]: continue
		if args.size()>2 and not card.choice.get("pc","").ends_with(args[2]): continue
		option=card
	if not option:
		store.shutdown()
		quit(1)
		return
	var id:=await store.install_choice(option,self,"",true)
	print("installed=",id," ",store.last_report.describe())
	store.shutdown()
	store=Store.new(location)
	if not id or not store.catalog.has(id):
		quit(1)
		return
	var node=store.load_mod(id)
	print("reload=",node!=null," ",store.last_report.describe())
	if not node:
		quit(1)
		return
	var stage:=Stage.new()
	root.add_child(stage)
	var ok:=true
	if option.kind=="car":
		stage.setup(true,2)
		stage.add_child(node)
		var size:Vector3=node.get_meta("extent")
		node.scale=Vector3.ONE*4.5/maxf(size.x,maxf(size.z,size.y*2.9))
		stage.frame_car(16.0/9.0)
		stage.camera.h_offset=0
		for i in 3:
			node.rotation.y=[0.0,PI,PI*.25][i]
			if not await capture(folder.path_join("car"+str(i)+".png")): ok=false
	else:
		stage.setup(false,2)
		stage.add_child(node)
		var driver:=Driver.new()
		stage.add_child(driver)
		var car:=Car.new()
		car.construct()
		driver.setup(car,stage.camera,node.get_meta("spawn"))
		for i in 6: await physics_frame
		if not await capture(folder.path_join("spawn.png")): ok=false
		var point:Vector3=node.get_meta("spawn").origin
		driver.stopped=true
		driver.set_physics_process(false)
		driver.set_process(false)
		stage.camera.position=point+Vector3(26,41,23)
		stage.camera.look_at(point)
		if not await capture(folder.path_join("overhead.png")): ok=false
		if "props" in node: print("placements=",node.props.placements," forest=",node.props.forest_placements," textures=",node.materials.images.size())
	stage.free()
	store.shutdown()
	quit(0 if ok else 1)
