extends Node
const Coupe = preload("res://game/coupe.gd")
const Stage = preload("res://game/stage.gd")
const Driver = preload("res://game/driver.gd")
const Store = preload("res://mods/mod_store.gd")
const Dashboard = preload("res://ui/dashboard.gd")
const DEFAULTS := {"car":"builtin_car","map":"","interior":"builtin_none"}
const NAMES := {"builtin_car":"VECTOR 01","":"Выбрать карту","builtin_none":"Без салона"}
var browser:=preload("res://app/mod_browser.gd").new()
var settings := {"distance_m":Stage.DEFAULT_DISTANCE,"maximum":false,"quality":1,"limit":60,"fps":false,"paint":0,"car":"builtin_car","map":"","interior":"builtin_none"}
var store := Store.new()
var ui := Dashboard.new()
var picker := FileDialog.new()
var car:Node3D
var stage
var driver
var busy := false
var loading_map := false
var loading_model := false
var import_queue:Array = []
var import_total := 0
var import_details:PackedStringArray=[]
var previous_angle := 0.0
var view_points:={}
var pinch_span:=0.0
var pinch_distance:=0
var distance_dirty:=false

func _ready() -> void:
	get_tree().quit_on_go_back = false
	var config := ConfigFile.new()
	if config.load("user://settings.cfg")==OK:
		for key in settings:
			var value = config.get_value("profile",key,settings[key])
			if typeof(value)==typeof(settings[key]): settings[key]=value
		var off = config.get_value("mods","disabled",[])
		if off is Array: store.disabled=off
	store.maximum=settings.maximum
	if OS.get_name()=="Android":
		var probe:=Store.Job.new(store.maximum)
		print("MODRIVE_RAM source=%s usable_mib=%d budget_mib=%d"%[probe.memory_source,probe.available/1048576,probe.budget/1048576])
	browser.configure(self)
	add_child(browser)
	settings.distance_m = clampi(settings.distance_m,Stage.MIN_DISTANCE,Stage.MAX_DISTANCE)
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
	picker.canceled.connect(func():browser.replacement="")
	picker.files_selected.connect(import_files)
	picker.file_selected.connect(import_file)
	# Android content providers frequently omit the file extension or return a generic MIME type.
	if OS.get_name()!="Android": picker.filters = PackedStringArray(["*.glb, *.zip, *.dae, *.kn5 ; MODRIVE","* ; Все файлы"])
	add_child(picker)
	get_viewport().size_changed.connect(reframe)
	await build_studio()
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

	if not settings.map:
		for id in list_content("map"):
			if not store.status(id):
				settings.map=id
				break

func title(id:String) -> String:
	if NAMES.has(id): return NAMES[id]
	return store.catalog.get(id,{}).get("name",id)

func list_content(kind:String) -> Array:
	var ids := []
	if kind!="all" and kind!="map": ids.append(DEFAULTS[kind])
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

func load_model(id:String) -> Node3D:
	var was_busy:=busy
	if not was_busy:
		browser.start_queue([id])
		import_queue.clear()
	loading_model=true
	await browser.stop_preview()
	var result:Node3D
	if not browser.cancelled: result=await store.load_installed(id,get_tree())
	loading_model=false
	busy=was_busy
	ui.queue_redraw()
	if browser.cancelled:
		if result: result.free()
		store.last_report.fail("Загрузка отменена.")
		return null
	return result

func make_car() -> Node3D:
	if settings.car=="builtin_car":
		var model := Coupe.new()
		model.construct(settings.paint)
		return model
	return await load_model(settings.car)

func build_studio(existing:Node3D=null) -> void:
	if stage: stage.free()
	stage = Stage.new()
	add_child(stage)
	stage.setup(true,settings.quality)
	car = existing if existing else await make_car()
	if not car:
		ui.note(store.last_report.describe())
		settings.car="builtin_car"
		car=await make_car()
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
	if kind=="interior" and id!="builtin_none" and car.has_meta("standalone_cabin"):
		await choose("builtin_car","car")
	if kind=="car":
		var selected := await make_car()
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
	if settings.car!=before: await build_studio()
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
	if id and store.last_report.partial: state="Установлен частично"
	var summary:="• "+state+" · "+filename.left(80)
	var details:=store.last_report.describe()
	if store.last_report.memory: details+="\n"+store.last_report.memory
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
	await browser.inspect_files(paths)

func cancel_import() -> void:
	browser.cancel()

func _exit_tree() -> void:
	store.shutdown()

func play() -> void:
	if driver or busy: return
	var road:Node3D
	if not settings.map:
		ui.show_screen("maps")
		return
	if store.labels.get_value("choice",settings.map,{}).get("level",false):
		loading_map=true
		browser.start_queue([settings.map])
		import_queue.clear()
		await browser.stop_preview()
		if not browser.cancelled: road=await store.load_level_async(settings.map,get_tree())
		loading_map=false
		busy=false
		ui.queue_redraw()
		if browser.cancelled:
			if road: road.free()
			ui.note("Загрузка отменена.")
			return
	else: road=await load_model(settings.map)
	if not road:
		ui.note(store.last_report.describe())
		return
	var cabin:Node3D
	if settings.interior!="builtin_none" and not car.has_meta("standalone_cabin"):
		cabin=await load_model(settings.interior)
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
	stage.set_distance(settings.distance_m)
	if road.has_method("set_distance"): road.set_distance(settings.distance_m)
	stage.add_child(road)
	driver=Driver.new()
	stage.add_child(driver)
	driver.setup(car,stage.camera,road.get_meta("spawn"),cabin)
	if road.has_method("follow"): road.follow(driver)
	if road.has_signal("stream_error"): road.stream_error.connect(on_stream_error)
	if road.has_meta("floor_limit"): driver.fall_limit=road.get_meta("floor_limit")
	ui.show_screen("drive")

func on_stream_error(detail:String) -> void:
	pause_game(true)
	ui.note(detail)

func pause_game(paused:bool) -> void:
	if not driver: return
	clear_view_input()
	driver.stopped=paused
	ui.show_screen("pause" if paused else "drive")

func leave() -> void:
	if not driver: return
	clear_view_input()
	driver.remove_child(car)
	car.visible=true
	car.transform=Transform3D.IDENTITY
	driver=null
	build_studio(car)
	ui.show_screen("home")

func back() -> void:
	if busy:
		cancel_import()
		return
	if picker.visible or browser.back(): return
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
	if ui.search.has_focus():
		if e.keycode==KEY_ESCAPE: ui.search.release_focus()
		return
	if busy:
		if e.keycode==KEY_ESCAPE: cancel_import()
		return
	match e.keycode:
		KEY_ESCAPE: back()
		KEY_ENTER:
			if ui.screen=="home": play()
			elif ui.screen=="pause": pause_game(false)
		KEY_PAGEUP,KEY_PAGEDOWN:
			if ui.screen=="drive":
				adjust_distance(settings.distance_m+(500 if e.keycode==KEY_PAGEUP else -500))
				flush_distance()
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

# Only pointers that START on empty scenery control the camera. Pedals and
# steering keep their own touch IDs even if the finger slides off a button.
func adjust_distance(value:int) -> void:
	if not driver: return
	var metres:=clampi(value,Stage.MIN_DISTANCE,Stage.MAX_DISTANCE)
	if metres==settings.distance_m: return
	settings.distance_m=metres
	stage.set_distance(metres)
	if driver.streamed_map: driver.streamed_map.set_distance(metres)
	ui.note("Дальность · %d м"%metres)
	distance_dirty=true

func flush_distance() -> void:
	if distance_dirty:
		save()
		distance_dirty=false

func clear_view_input() -> void:
	view_points.clear()
	pinch_span=0.0
	flush_distance()

func view_press(id:int,pos:Vector2,down:bool) -> void:
	if down:
		if view_points.size()>=2 or ui.find_button(pos)!="": return
		view_points[id]=pos
		if view_points.size()==2:
			var points:=view_points.values()
			pinch_span=maxf(24,points[0].distance_to(points[1]))
			pinch_distance=settings.distance_m
	elif view_points.erase(id):
		pinch_span=0.0
		flush_distance()

func view_motion(id:int,pos:Vector2) -> void:
	if not view_points.has(id): return
	var delta:Vector2=pos-view_points[id]
	view_points[id]=pos
	if view_points.size()==2 and pinch_span>0:
		var points:=view_points.values()
		var span:float=points[0].distance_to(points[1])
		adjust_distance(500*roundi((pinch_distance+(span-pinch_span)*12.0)/500.0))
	elif driver: driver.orbit(delta)

func _input(e:InputEvent) -> void:
	if not driver or driver.stopped or ui.screen!="drive" or busy: return
	if e is InputEventScreenTouch:
		view_press(e.index,e.position,e.pressed and not e.canceled)
	elif e is InputEventScreenDrag: view_motion(e.index,e.position)
	elif e is InputEventMouseButton and e.button_index==MOUSE_BUTTON_LEFT:
		view_press(-1,e.position,e.pressed)
	elif e is InputEventMouseMotion: view_motion(-1,e.position)
