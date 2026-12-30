extends SceneTree
## Runs only from tests/zip64.py with an isolated user directory.
func _init() -> void: call_deferred("run")

func run() -> void:
	var path:=OS.get_cmdline_user_args()[0]
	if OS.get_environment("XDG_DATA_HOME")!=path.get_base_dir().path_join("user"):
		quit(1)
		return
	var app=load("res://app/Main.tscn").instantiate()
	root.add_child(app)
	var length:=FileAccess.get_size(path)
	var now:=Time.get_ticks_msec()
	await app.import_file(path)
	if app.ui.screen!="review" or app.browser.checked().size()!=1:
		print("FAIL review ",app.store.last_report.describe())
		quit(1)
		return
	var item:Dictionary=app.browser.checked()[0]
	print("review ms ",Time.get_ticks_msec()-now," files ",app.browser.cards.size())
	await app.browser.commit()
	if app.browser.installed.size()!=1 or FileAccess.file_exists(item.source):
		print("FAIL install ",app.store.last_report.describe())
		quit(1)
		return
	var store=app.store
	store.scan()
	var copy:String=store.path_of(store.catalog[item.id])
	var ok:bool=length>=10*1024*1048576 and FileAccess.get_size(copy)==length and FileAccess.get_sha256(copy)==item.sha
	if app.store.install(path.get_base_dir().path_join("field.zip"),"map")!="field": ok=false
	app.normalize()
	app.ui.activate("run_new")
	while app.busy: await process_frame
	if not app.driver: ok=false
	else:
		for i in 45: await physics_frame
		var point:Vector2=app.ui.hitboxes.hold_gas.get_center()
		app.ui.pointer(4,point,true)
		for i in 120: await physics_frame
		print("speed ",app.driver.speed," contact ",app.driver.is_on_floor())
		ok=ok and app.driver.is_on_floor() and app.driver.speed>1
		app.leave()
	app.browser.confirm_remove([item.id])
	await app.browser.remove_selected()
	ok=ok and FileAccess.get_size(path)==length and not FileAccess.file_exists(copy)
	print("ZIP64 ",length," bytes, result ",ok," total ms ",Time.get_ticks_msec()-now)
	app.free()
	quit(0 if ok else 1)
