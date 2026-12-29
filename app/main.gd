extends Node
const Coupe = preload("res://game/coupe.gd")
const Stage = preload("res://game/stage.gd")
const Circuit = preload("res://game/circuit.gd")
const Driver = preload("res://game/driver.gd")
const Store = preload("res://mods/mod_store.gd")
const Dashboard = preload("res://ui/dashboard.gd")
const DEFAULTS := {"car":"builtin_car","map":"builtin_map","interior":"builtin_none"}
const NAMES := {"builtin_car":"VECTOR 01","builtin_map":"Полигон 01","builtin_none":"Без салона"}
var settings := {"quality":1,"limit":60,"fps":false,"paint":0,"car":"builtin_car","map":"builtin_map","interior":"builtin_none"}
var store := Store.new()
var ui := Dashboard.new()
var picker := FileDialog.new()
var car:Node3D
var stage
var driver
var busy := false
var import_queue:Array = []
var import_total := 0
var import_details:PackedStringArray=[]
var previous_angle := 0.0

func _ready() -> void:
	get_tree().quit_on_go_back = false
	var config := ConfigFile.new()
	if config.load("user://settings.cfg")==OK:
		for key in settings:
			var value = config.get_value("profile",key,settings[key])
			if typeof(value)==typeof(settings[key]): settings[key]=value
		var off = config.get_value("mods","disabled",[])
		if off is Array: store.disabled=off
	settings.quality = clampi(settings.quality,0,2)
	settings.paint = clampi(settings.paint,0,Coupe.COLORS.size()-1)
	normalize()
	Engine.max_fps = 30 if settings.limit==30 else 60
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(ui)
	ui.configure(self)
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	picker.use_native_dialog = true
	picker.title = "MODRIVE  /  Выберите моды"
	picker.files_selected.connect(import_files)
	picker.file_selected.connect(import_file)
	# Android content providers frequently omit the file extension or return a generic MIME type.
	if OS.get_name()!="Android": picker.filters = PackedStringArray(["*.glb, *.zip, *.dae, *.kn5 ; MODRIVE","* ; Все файлы"])
	add_child(picker)
	get_viewport().size_changed.connect(reframe)
	build_studio()
	if store.issues: ui.note(store.issues[0])

func save() -> void:
	var config := ConfigFile.new()
	for key in settings: config.set_value("profile",key,settings[key])
	config.set_value("mods","disabled",store.disabled)
	if config.save("user://settings.cfg")!=OK: ui.note("Не удалось записать настройки.")

func normalize() -> void:
	for key in DEFAULTS:
		var id:String = settings[key]
		if id!=DEFAULTS[key] and (store.status(id) or (store.catalog[id].type!=key and not (key=="car" and store.catalog[id].type=="interior"))):
			settings[key] = DEFAULTS[key]

func title(id:String) -> String:
	if NAMES.has(id): return NAMES[id]
	return store.catalog.get(id,{}).get("name",id)

func list_content(kind:String) -> Array:
	var ids := []
	if kind!="all": ids.append(DEFAULTS[kind])
	for id in store.catalog:
		if kind=="all" or store.catalog[id].type==kind: ids.append(id)
	return ids

func update_option(key:String,value) -> void:
	settings[key] = value
	match key:
		"quality": stage.apply_quality(value)
		"limit": Engine.max_fps=value
		"paint":
			if car is Coupe: car.paint.albedo_color=Color(Coupe.COLORS[value])
	save()

func make_car() -> Node3D:
	if settings.car=="builtin_car":
		var model := Coupe.new()
		model.construct(settings.paint)
		return model
	return store.load_mod(settings.car)

func build_studio() -> void:
	if stage: stage.free()
	stage = Stage.new()
	add_child(stage)
	stage.setup(true,settings.quality)
	car = make_car()
	if not car:
		ui.note(store.last_report.describe())
		settings.car="builtin_car"
		car=make_car()
	stage.add_child(car)
	car.rotation.y=previous_angle
	reframe()

func reframe() -> void:
	if not driver and stage and car:
		var extent:Vector3 = car.get_meta("extent",Vector3(1.94,1.29,4.45))
		var fit := 4.5/maxf(0.01,maxf(maxf(extent.x,extent.z),extent.y*2.9))
		car.scale = Vector3.ONE*fit
		var size := get_viewport().get_visible_rect().size
		stage.frame_car(size.x/size.y,ui.screen!="home")

func choose(id:String,kind:String) -> void:
	if id!=DEFAULTS[kind]:
		var reason := store.status(id)
		if reason:
			ui.note(reason)
			return
	var before:String = settings[kind]
	settings[kind]=id
	if kind=="car":
		var selected := make_car()
		if not selected:
			settings[kind]=before
			ui.note(store.last_report.describe())
			return
		car.free()
		car=selected
		stage.add_child(car)
		reframe()
		if id!="builtin_car" and store.last_report.notes: ui.note(store.last_report.describe())
	save()

func toggle(id:String) -> void:
	if id in store.disabled: store.disabled.erase(id)
	else: store.disabled.append(id)
	var before:String=settings.car
	normalize()
	if settings.car!=before: build_studio()
	save()

func open_picker() -> void:
	ui.touches.clear()
	picker.popup_centered_ratio(0.86)

func import_file(path:String) -> void:
	await import_files(PackedStringArray([path]))

func add_result(source:String, id:String) -> void:
	var filename:=source.uri_decode().get_file().replace("\n"," ").replace("\r"," ")
	if not filename or filename.begins_with("msf:"): filename=title(id) if id else "Файл"
	var state:="Установлен" if id else "Ошибка"
	var summary:="• "+state+" · "+filename.left(80)
	var details:=store.last_report.describe()
	if id and (id.begins_with("dae_car_") or id.begins_with("kn5_car_")):
		details="Статическая модель · общая физика MODRIVE\n"+details
	for line in (summary+"\n"+details).split("\n",false):
		var pending:=line.left(1024)
		while pending and import_details.size()<4095:
			var width:=mini(52,pending.length())
			if pending.length()>width:
				var space:=pending.left(width).rfind(" ")
				if space>24: width=space
			import_details.append(pending.left(width))
			pending=pending.substr(width).strip_edges()
	if import_details.size()==4095: import_details.append("Журнал заполнен.")

func import_files(paths:PackedStringArray) -> void:
	if busy or paths.is_empty(): return
	busy=true
	ui.touches.clear()
	ui.hitboxes.clear()
	ui.queue_redraw()
	import_details.clear()
	import_total=paths.size()
	import_queue=Array(paths)
	var installed:=0
	var last:=""
	var errors:PackedStringArray=[]
	while import_queue:
		var path:String=import_queue.pop_front()
		var id:=await store.install_async(path,ui.kind,get_tree())
		add_result(path,id)
		if id:
			installed+=1
			last=id
		elif store.last_report.error:
			errors.append(store.last_report.error)
	busy=false
	if installed:
		ui.show_screen("mods")
		ui.page = floori((store.catalog.size()-1)/4.0)
		save()
	if import_total==1 and installed:
		ui.note("Установлен мод «"+title(last)+"»\n"+store.last_report.describe())
	elif import_total==1:
		ui.note(store.last_report.describe())
	else:
		ui.note("Установлено %d из %d\n%s" % [installed,import_total,"\n".join(errors)])
	ui.queue_redraw()

func cancel_import() -> void:
	import_queue.clear()
	if store.job: store.job.cancel()

func _exit_tree() -> void:
	store.shutdown()

func play() -> void:
	if driver: return
	var road:Node3D
	if settings.map=="builtin_map":
		road=Circuit.new()
		road.build()
	else: road=store.load_mod(settings.map)
	if not road:
		ui.note(store.last_report.describe())
		return
	var cabin:Node3D
	if settings.interior!="builtin_none" and not car.has_meta("standalone_cabin"):
		cabin=store.load_mod(settings.interior)
		if not cabin:
			road.free()
			ui.note(store.last_report.describe())
			return
	previous_angle = car.rotation.y
	stage.remove_child(car)
	car.transform=Transform3D.IDENTITY
	stage.free()
	stage=Stage.new()
	add_child(stage)
	stage.setup(false,settings.quality)
	stage.add_child(road)
	driver=Driver.new()
	stage.add_child(driver)
	driver.setup(car,stage.camera,road.get_meta("spawn"),cabin)
	if road.has_method("follow"): road.follow(driver)
	if road.has_meta("floor_limit"): driver.fall_limit=road.get_meta("floor_limit")
	ui.show_screen("drive")

func pause_game(paused:bool) -> void:
	if not driver: return
	driver.stopped=paused
	ui.show_screen("pause" if paused else "drive")

func leave() -> void:
	driver=null
	build_studio()
	ui.show_screen("home")

func back() -> void:
	if busy:
		cancel_import()
		return
	if picker.visible: return
	match ui.screen:
		"report": ui.show_screen(ui.previous_screen)
		"drive": pause_game(true)
		"pause": pause_game(false)
		"home":
			if OS.get_name()=="Android": get_tree().quit()
		_: ui.show_screen("home")

func _notification(what:int) -> void:
	if what==NOTIFICATION_WM_GO_BACK_REQUEST: back()
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT,NOTIFICATION_APPLICATION_PAUSED] and ui:
		ui.touches.clear()
		if driver: pause_game(true)

func _unhandled_key_input(e:InputEvent) -> void:
	if not e.pressed or e.echo or picker.visible: return
	if busy:
		if e.keycode==KEY_ESCAPE: cancel_import()
		return
	match e.keycode:
		KEY_ESCAPE: back()
		KEY_ENTER:
			if ui.screen=="home": play()
			elif ui.screen=="pause": pause_game(false)
		KEY_C:
			if ui.screen=="drive": driver.change_camera()
		KEY_R:
			if ui.screen=="drive": driver.reset()

func _physics_process(_dt:float) -> void:
	if not driver or driver.stopped: return
	var left := Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT) or ui.pressed("hold_left")
	var right := Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT) or ui.pressed("hold_right")
	var gas := Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP) or ui.pressed("hold_gas")
	var reverse := Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN) or ui.pressed("hold_brake")
	driver.steering=float(left)-float(right)
	driver.throttle=float(gas)-float(reverse)
	driver.brake=Input.is_key_pressed(KEY_SPACE) or ui.pressed("hold_hand")
