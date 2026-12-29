extends SceneTree
# Local, opt-in. Use a disposable user:// and supply absolute paths after --.
const Store=preload("res://mods/mod_store.gd")
const Driver=preload("res://game/driver.gd")
const Stage=preload("res://game/stage.gd")
const Circuit=preload("res://game/circuit.gd")

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var files:=OS.get_cmdline_user_args()
	var limit:=int(OS.get_environment("MODRIVE_TEST_MIB"))
	var failed:=files.is_empty()
	var base:="user://probe-%d/" % Time.get_ticks_usec()
	for i in files.size():
		var ok:=true
		if OS.get_environment("MODRIVE_REVIEW")=="1":
			var index:=Store.new(base+str(i)+"-review")
			var cards:=await index.inspect(files[i],self)
			print("items ",cards.size()," ",index.last_report.describe())
			var filter:=OS.get_environment("MODRIVE_PC_FILTER").split(",",false)
			var matched:={}
			ok=not cards.is_empty()
			for k in cards.size():
				var c:Dictionary=cards[k]
				if not filter.is_empty():
					var pc:String=c.choice.get("pc","")
					var selected:=false
					for requested in filter:
						if pc==requested or pc.ends_with("/"+requested):
							selected=true
							matched[requested]=true
					if not selected: continue
				print("selection ",c.title," ",c.kind," ",c.choice.get("pc","")," ",c.cover)
				if c.cover:
					var pic=await index.preview(c,self)
					if not pic is Image: ok=false
				if not await check(c.source,base+str(i)+"-"+str(k),limit,c.choice): ok=false
			if matched.size()!=filter.size():
				print("FAIL unavailable requested PC(s): ",filter," matched=",matched.keys())
				ok=false
			index.discard()
		else: ok=await check(files[i],base+str(i),limit)
		if not ok:
			print("FAIL ",files[i].get_file())
			failed=true
	quit(1 if failed else 0)

func check(path:String, folder:String, limit:int,choice:={}) -> bool:
	var start:=Time.get_ticks_msec()
	var store:=Store.new(folder)
	var id:String
	if limit:
		store.job=Store.Job.new()
		store.job.budget=limit*1048576
		id=store.finish(store.prepare(path,"car",store.job,choice))
	else:
		id=await store.install_async(path,"car",self,choice)
	print(path.get_file()," import_ms=",Time.get_ticks_msec()-start," ",store.last_report.describe())
	if not id: return false
	store=Store.new(folder)
	if not store.catalog.has(id) or FileAccess.get_sha256(store.path_of(store.catalog[id]))!=FileAccess.get_sha256(path): return false
	var report:=Store.Report.new()
	var pack=store.get_pack(store.catalog[id],report)
	if not pack: return false
	if limit: pack.job.budget=limit*1048576
	var car:=store.instantiate(pack,report)
	if not car:
		print(report.describe())
		return false
	var triangles:=0
	var textured:=0
	var surfaces:=0
	for part in car.get_child(0).get_children():
		for i in part.mesh.get_surface_count():
			surfaces+=1
			var n:int=part.mesh.surface_get_array_index_len(i)
			triangles+=(n if n>0 else part.mesh.surface_get_array_len(i))/3
			var material=part.get_active_material(i)
			if material and material.albedo_texture: textured+=1
	print("reload OK, SHA-256 identical, extent=",car.get_meta("extent")," parts=",car.get_child(0).get_child_count(),
			" triangles=",triangles," surfaces=",surfaces," albedo=",textured)
	print("wheel centers=",car.get_meta("wheel_centers",{})," eyes=",car.get_meta("driver_position","none"),
			" engine=",car.has_meta("engine_loop"))
	var world:=Stage.new()
	root.add_child(world)
	world.setup(false,1)
	var circuit:=Circuit.new()
	world.add_child(circuit)
	circuit.build()
	var driver:=Driver.new()
	world.add_child(driver)
	driver.setup(car,world.camera,circuit.get_meta("spawn"))
	driver.throttle=1
	for tick in 95: await physics_frame
	var ok:=triangles>0 and driver.is_on_floor() and driver.speed>3.0
	print("drive ",path.get_file()," speed=",driver.speed," on_floor=",driver.is_on_floor())
	world.free()
	# The audio mixer releases playback references on its next mixing cycles.
	await create_timer(0.2).timeout
	return ok
