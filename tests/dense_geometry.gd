extends SceneTree
const Store = preload("res://mods/mod_store.gd")

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var dir:=OS.get_cmdline_user_args()[0]
	var store:=Store.new(dir.path_join("mods"))
	var start:=Time.get_ticks_msec()
	var id:=await store.install_async(dir.path_join("dense.zip"),"car",self)
	var installed:=Time.get_ticks_msec()
	store.scan()
	var car:=store.load_mod(id) if id else null
	if not car:
		print("FAIL ",store.last_report.describe())
		quit(1)
		return
	var count:=0
	var vertices:=0
	for part in car.get_child(0).get_children():
		for i in part.mesh.get_surface_count():
			count+=part.mesh.surface_get_array_index_len(i)
			vertices+=part.mesh.surface_get_array_len(i)
	print("vertices=",vertices," triangles=",count/3," install_ms=",installed-start,
		" reload_ms=",Time.get_ticks_msec()-installed," cache_bytes=",FileAccess.get_size(store.directory.path_join(id+"."+store.vehicle.REVISION+".glb")))
	car.free()
	quit(0 if count==OS.get_cmdline_user_args()[1].to_int()*3 else 1)
