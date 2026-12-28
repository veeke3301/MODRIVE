extends SceneTree
const Store = preload("res://mods/mod_store.gd")

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var dir:=OS.get_cmdline_user_args()[0]
	var store:=Store.new(dir.path_join("large"))
	for file in ["large.glb","large.zip"]:
		var path:=dir.path_join(file)
		var start:=Time.get_ticks_msec()
		var id:=await store.install_async(path,"car",self)
		store.scan()
		var car:=store.load_mod(id) if id else null
		if not car:
			print("FAIL ",file," ",store.last_report.describe())
			quit(1)
			return
		print("OK ",file," bytes=",FileAccess.get_size(path)," ms=",Time.get_ticks_msec()-start," extent=",car.get_meta("extent"))
		car.free()
	quit()
