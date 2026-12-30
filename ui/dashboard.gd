extends "res://ui/instruments.gd"
const Coupe = preload("res://game/coupe.gd")
const KIND := {"model":"Выбрать тип","car":"Автомобиль","map":"Карта","interior":"Салон","library":"Текстуры"}
const TITLES := {"garage":"Гараж","maps":"Карты","mods":"Менеджер модов","settings":"Настройки","import":"Импортировать мод","report":"Журнал импорта"}
const NAV := ["garage","maps","mods","settings"]
const HOVER := Color(1,1,1,0.11)
var app
var screen := "home"
var page := 0
var previous_screen := "mods"
var interior_tab := false
var gallery:=preload("res://ui/gallery.gd").new()
var search:=LineEdit.new()
var hitboxes := {}
var touches := {}
var hover := ""
var message := ""
var toast_time := 0.0
var shade := ColorRect.new()
var glass := ColorRect.new()
var tween: Tween
var left_margin := 57.0
var right_margin := 57.0
var last_fps := 0

func configure(main) -> void:
	app = main
	gallery.setup(self,app.browser)
	search.placeholder_text="Поиск по названию"
	search.clear_button_enabled=true
	var input_box:=StyleBoxFlat.new()
	input_box.bg_color=Color("202b37")
	input_box.set_corner_radius_all(13)
	input_box.content_margin_left=22
	input_box.content_margin_right=19
	search.add_theme_stylebox_override("normal",input_box)
	var focus:StyleBoxFlat=input_box.duplicate()
	focus.border_color=ORANGE
	focus.set_border_width_all(2)
	search.add_theme_stylebox_override("focus",focus)
	search.add_theme_color_override("font_placeholder_color",MUTED)
	search.max_length=70
	search.add_theme_font_override("font",Text)
	search.add_theme_font_size_override("font_size",21)
	search.text_changed.connect(func(value):
		app.browser.query=value.strip_edges()
		page=0
		app.browser.filter())
	search.text_submitted.connect(func(_value):search.release_focus())
	add_child(search)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for item in [shade,glass]:
		item.mouse_filter = MOUSE_FILTER_IGNORE
		item.material = ShaderMaterial.new()
		item.show_behind_parent = true
		add_child(item)
	shade.material.shader = preload("res://ui/shade.gdshader")
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glass.material.shader = preload("res://ui/glass.gdshader")
	resized.connect(layout)
	layout()
	show_screen("home")

func layout() -> void:
	if not app: return
	var mobile := OS.has_feature("mobile")
	var safe := DisplayServer.get_display_safe_area() if mobile else Rect2i()
	var pixels := DisplayServer.window_get_size()
	var factor := size.x/maxf(1,pixels.x)
	left_margin = maxf(54,safe.position.x*factor+21) if mobile else 54
	right_margin = maxf(54,(pixels.x-safe.end.x)*factor+21) if safe.has_area() else 54
	glass.position = Vector2(left_margin,size.y*0.5-110)
	glass.size = Vector2(363,320)
	queue_redraw()

func show_screen(target:String) -> void:
	if app.browser.previewing: app.browser.interrupt_preview()
	if target=="mods" and screen not in ["manage","delete","report","alignment"]:
		app.browser.selected.clear()
		app.browser.query=""
		app.browser.category=0
		search.text=""
	if target=="import" and screen!="review": app.browser.replacement=""
	screen = target
	search.release_focus()
	search.visible=screen=="mods" and not app.busy
	if screen=="mods": app.browser.refresh()
	if not app.driver: app.reframe()
	page = 0
	hover = ""
	touches.clear()
	hitboxes.clear()
	glass.visible = screen=="home" and app.settings.quality>0
	shade.material.set_shader_parameter("left",0.0 if screen=="drive" else 0.88)
	shade.material.set_shader_parameter("edge",0.36 if screen=="drive" else 1.0)
	if tween: tween.kill()
	modulate.a = 0.15
	tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_property(self,"modulate:a",1.0,0.24)
	queue_redraw()

func note(text:String) -> void:
	message = text
	toast_time = 5.2
	queue_redraw()

func _process(dt:float) -> void:
	if not app: return
	search.visible=screen=="mods" and not app.busy
	if toast_time>0:
		toast_time -= dt
		if toast_time<=0: queue_redraw()
	if app.settings.fps and Engine.get_frames_drawn()%15==0:
		last_fps = int(Engine.get_frames_per_second())
		queue_redraw()
	if screen=="drive" or app.busy: queue_redraw()

func pressed(id:String) -> bool:
	for touch in touches.values():
		if touch.action==id: return true
	return false

func find_button(pos:Vector2) -> String:
	for id in hitboxes:
		if hitboxes[id].has_point(pos): return id
	return ""

func pointer(index:int,pos:Vector2,down:bool) -> void:
	var action := find_button(pos)
	if down:
		touches[index] = {"action":action,"start":pos,"prev":pos}
	elif touches.has(index):
		var touch:Dictionary = touches[index]
		touches.erase(index)
		if touch.action==action and action and not action.begins_with("hold_"):
			activate(action)
	queue_redraw()

func drag(index:int,pos:Vector2) -> void:
	if not touches.has(index): return
	var t:Dictionary = touches[index]
	if screen in ["home","garage"] and not t.action and app.car:
		app.car.rotate_y((pos.x-t.prev.x)*0.008)
	t.prev = pos

func _input(e:InputEvent) -> void:
	if not app or app.picker.visible: return
	if search.visible and (e is InputEventMouseButton or e is InputEventScreenTouch):
		if search.get_rect().has_point(e.position): return
		if e.pressed: search.release_focus()
	if app.busy:
		if e is InputEventScreenTouch or (e is InputEventMouseButton and e.button_index==MOUSE_BUTTON_LEFT):
			if e.pressed and find_button(e.position)=="cancel_import": app.cancel_import()
		return
	if e is InputEventMouseButton and e.button_index==MOUSE_BUTTON_LEFT:
		pointer(-1,e.position,e.pressed)
	elif e is InputEventScreenTouch:
		if e.canceled: touches.erase(e.index)
		else: pointer(e.index,e.position,e.pressed)
	elif e is InputEventScreenDrag: drag(e.index,e.position)
	elif e is InputEventMouseMotion:
		drag(-1,e.position)
		var now := find_button(e.position)
		if hover!=now:
			hover=now
			queue_redraw()

func activate(id:String) -> void:
	if app.busy or app.browser.handle(id): return
	match id:
		"play": app.play()
		"where": show_screen("maps")
		"home","garage","maps","settings","mods","import":
			interior_tab=false
			show_screen(id)
		"pause","resume": app.pause_game(id=="pause")
		"leave": app.leave()
		"reset": app.driver.reset()
		"camera": app.driver.change_camera()
		"open": app.open_picker()
		"details":
			previous_screen=screen
			toast_time=0
			show_screen("report")
		"close_report": show_screen(previous_screen)
		"cars","cabins":
			interior_tab = id=="cabins"
			page=0
		"earlier","later":
			if app.browser.previewing: app.browser.interrupt_preview()
			page=maxi(0,page+(-1 if id=="earlier" else 1))
		"fps": app.update_option("fps",not app.settings.fps)
		"limit": app.update_option("limit",30 if app.settings.limit==60 else 60)
		_:
			var value := id.get_slice(":",1)
			match id.get_slice(":",0):
				"pick": app.choose(value,"map" if screen=="maps" else ("interior" if interior_tab else "car"))
				"switch": app.toggle(value)
				"paint": app.update_option("paint",int(value))
				"quality": app.update_option("quality",int(value))
	queue_redraw()

func button(id:String,r:Rect2,title:String,primary:=false,glyph:="",px:=21) -> void:
	hitboxes[id]=r
	var active := pressed(id) or hover==id
	var fill := Color("ff854e") if primary and active else (ORANGE if primary else (Color("32404d") if active else PANEL))
	box(r,fill,13,STROKE)
	var color := INK if primary else WHITE
	if glyph:
		symbol(glyph,r.get_center() if title.is_empty() else Vector2(r.position.x+29,r.get_center().y),color)
		if title: label(r.position.x+55,r.get_center().y+px*0.36,title,px,color,Bold,r.size.x-65)
	else:
		middle(r,title,px,color)

func _draw() -> void:
	if not app: return
	hitboxes.clear()
	if screen=="drive":
		drive_hud()
	elif screen=="pause":
		draw_rect(Rect2(Vector2.ZERO,size),Color(0,0.02,0.04,0.6))
		var p := size*0.5
		box(Rect2(p.x-228,p.y-175,456,350),Color("111820"),25,STROKE)
		middle(Rect2(p.x-180,p.y-139,360,67),"Пауза",38)
		button("resume",Rect2(p.x-182,p.y-41,364,71),"Продолжить",true)
		button("leave",Rect2(p.x-182,p.y+54,364,71),"В главное меню")
	else:
		if screen=="home":
			home()
		elif screen in ["review","mods","manage","delete","alignment","options","complete"]:
			gallery.draw()
		else:
			panel()
	if app.settings.fps and screen!="pause":
		label(size.x-right_margin-110,24,str(last_fps)+" FPS",15,MUTED,Text,110,HORIZONTAL_ALIGNMENT_RIGHT)
	if toast_time>0 and message:
		var w := minf(770,size.x-2*left_margin)
		var r := Rect2((size.x-w)*0.5,26,w,93)
		box(r,Color("1a232e"),16,STROKE)
		draw_line(r.position+Vector2(12,21),r.position+Vector2(12,72),ORANGE,4)
		draw_multiline_string(Text,r.position+Vector2(33,34),message,HORIZONTAL_ALIGNMENT_LEFT,w-55,19,3,WHITE,TextServer.BREAK_MANDATORY|TextServer.BREAK_WORD_BOUND|TextServer.BREAK_ADAPTIVE)
	if app.busy:
		draw_rect(Rect2(Vector2.ZERO,size),Color(0.01,0.02,0.03,0.78))
		hitboxes.clear()
		var state:Array = app.store.job.snapshot() if app.store.job else ["Подготовка",0,false,false]
		var center:=size*0.5
		var place:=center-Vector2(308,142)
		box(Rect2(place,Vector2(616,284)),Color("111820"),24,STROKE)
		var sequence:="%d / %d" % [maxi(1,app.import_total-app.import_queue.size()),app.import_total]
		label(place.x+32,place.y+45,"ЗАГРУЗКА КАРТЫ" if app.loading_map else "ЗАГРУЗКА МОДЕЛИ" if app.loading_model else "ИМПОРТ   ·   "+sequence,17,MUTED)
		label(place.x+32,place.y+94,"Отмена…" if state[2] else state[0],26,WHITE,Bold,460)
		if state[1]>=0: label(place.x+476,place.y+94,str(state[1])+"%",25,ORANGE,Bold,108,HORIZONTAL_ALIGNMENT_RIGHT)
		var bar:=Rect2(place+Vector2(32,125),Vector2(552,8))
		box(bar,Color("26343f"),4)
		if state[1]<0:
			bar.position.x+=400.0*fmod(Time.get_ticks_msec()/1400.0,1.0)
			bar.size.x=152
		else: bar.size.x*=state[1]/100.0
		if bar.size.x>1: box(bar,ORANGE,4)
		if not state[2] and not state[3]:
			button("cancel_import",Rect2(place+Vector2(32,171),Vector2(552,77)),"Отменить загрузку" if app.loading_map or app.loading_model else "Отменить импорт")

func home() -> void:
	var x := left_margin
	var y := size.y*0.5-110.0
	var right := size.x-right_margin
	logo(Vector2(x,82))
	label(x+258,77,"v"+str(ProjectSettings.get_setting("application/config/version")),16,MUTED,Text)
	button("import",Rect2(right-264,39,264,63),"Импортировать мод",false,"plus",19)
	var launch := Rect2(x,y-112,363,93)
	hitboxes.play = launch
	box(launch,Color("ff8144") if hover=="play" or pressed("play") else ORANGE,16)
	symbol("flag",Vector2(x+46,y-65),INK,1.15)
	label(x+84,y-54,"Играть",32,INK)
	symbol("arrow",Vector2(x+318,y-65),INK,1.12)
	box(Rect2(x,y,363,320),Color(0.06,0.08,0.11,0.44) if glass.visible else PANEL,16,STROKE)
	for i in NAV.size():
		var id:String = NAV[i]
		var row := Rect2(x,y+i*80,363,80)
		hitboxes[id] = row
		var active := hover==id or pressed(id)
		if active: box(row.grow(-4),HOVER,12)
		var mid := row.get_center().y
		symbol(id,Vector2(x+46,mid),ORANGE if active else WHITE)
		label(x+83,mid+8,TITLES[id],23)
		symbol("next",Vector2(x+322,mid),MUTED,0.86)
		if i<3: draw_line(Vector2(x+25,mid+40),Vector2(x+338,mid+40),STROKE,1)
	var bottom := size.y-63
	symbol("maps",Vector2(x+19,bottom-4),ORANGE,1.1)
	label(x+53,bottom-13,"ЛОКАЦИЯ",14,MUTED)
	label(x+53,bottom+16,app.title(app.settings.map),23,WHITE,Bold,370)
	hitboxes["where"] = Rect2(x,bottom-45,425,81)
	var caption:String = app.title(app.settings.car)
	label(right-485,bottom-13,"АВТОМОБИЛЬ",14,MUTED,Bold,485,HORIZONTAL_ALIGNMENT_RIGHT)
	if app.settings.car=="builtin_car":
		label(right-485,bottom+22,caption,37,WHITE,Display,485,HORIZONTAL_ALIGNMENT_RIGHT)
	else:
		label(right-485,bottom+17,caption,24,WHITE,Bold,485,HORIZONTAL_ALIGNMENT_RIGHT)
	var mid_x := size.x*0.54
	symbol("rotate",Vector2(mid_x-74,bottom+1),MUTED,0.77)
	label(mid_x-52,bottom+7,"Обзор 360°",17,MUTED,Text)

func panel() -> void:
	var panel_width := 548.0 if screen in ["garage","maps"] else 672.0
	var x := left_margin
	var y := size.y*0.5-330
	draw_rect(Rect2(0,0,size.x,size.y),Color(0.015,0.026,0.043,0.17))
	box(Rect2(x-16,y-35,panel_width+32,731),Color(0.046,0.066,0.091,0.963),22,STROKE)
	button("close_report" if screen=="report" else "home",Rect2(x+9,y-7,62,60),"",false,"back")
	label(x+92,y+35,TITLES[screen],32,WHITE,Bold,panel_width-95)
	x+=12
	var w := panel_width-24
	y+=88
	draw_line(Vector2(x,y-16),Vector2(x+w,y-16),STROKE,1.5)
	match screen:
		"report":
			var total:=maxi(1,ceili(app.import_details.size()/14.0))
			page=clampi(page,0,total-1)
			for i in mini(14,app.import_details.size()-page*14):
				var line:String=app.import_details[page*14+i]
				var heading:=line.begins_with("•")
				label(x+4,y+29+33*i,line,18,ORANGE if heading else WHITE,Bold if heading else Text,w-8)
			label(x,y+534,"Страница %d из %d" % [page+1,total],18,MUTED)
			if page>0: button("earlier",Rect2(x+w-146,y+494,64,61),"",false,"prev")
			if page+1<total: button("later",Rect2(x+w-69,y+494,64,61),"",false,"next")
		"settings":
			label(x,y+31,"Качество графики",23)
			for i in 3:
				button("quality:"+str(i),Rect2(x+i*(w+9)/3.0,y+54,(w-18)/3.0,65),["Экономия","Баланс","Высокое"][i],app.settings.quality==i,"",19)
			var hint:String = ["70% разрешения 3D, без теней и свечения","88% разрешения 3D, тени и свечение","100% разрешения 3D, сглаживание MSAA 2×"][app.settings.quality]
			label(x,y+162,hint,18,MUTED,Text,w)
			label(x,y+254,"Ограничение частоты кадров",22)
			button("limit",Rect2(x+w-154,y+211,154,65),str(app.settings.limit)+" FPS")
			label(x,y+356,"Показывать FPS",22)
			button("fps",Rect2(x+w-154,y+315,154,65),"Вкл" if app.settings.fps else "Выкл",app.settings.fps)
			label(x,y+482,"Рендерер",17,MUTED)
			label(x,y+521,RenderingServer.get_current_rendering_method().to_upper()+"   /   "+RenderingServer.get_video_adapter_name(),18,WHITE,Text,w)
		"import":
			box(Rect2(x,y+5,w,202),Color("202b37"),18,STROKE)
			symbol("plus",Vector2(x+52,y+58),ORANGE,1.55)
			label(x+99,y+67,"Добавить моды",29)
			label(x+28,y+124,"Выбери ZIP или модель. Игра сама найдёт",21,MUTED,Text,w-56)
			label(x+28,y+160,"автомобили, комплектации, салоны и карты.",21,MUTED,Text,w-56)
			label(x,y+260,"ZIP    /    GLB    /    DAE    /    KN5",21,WHITE)
			label(x,y+304,"Распаковывать архивы вручную не нужно.",19,MUTED,Text,w)
			var split:float=(w-10)*.5
			button("options",Rect2(x,y+354,split,64),"Дополнительно",false,"settings",20)
			button("details" if app.import_details else "mods",Rect2(x+split+10,y+354,split,64),"Журнал импорта" if app.import_details else "Мои моды",false,"",20)
			button("open",Rect2(x,y+480,w,82),"Выбрать файл",true,"plus",23)
		_:
			var selection := "map" if screen=="maps" else ("interior" if interior_tab else "car")
			var ids:Array = app.list_content(selection)
			if screen=="garage":
				button("cars",Rect2(x,y,w*0.5-5,57),"Автомобили",not interior_tab)
				button("cabins",Rect2(x+w*0.5+5,y,w*0.5-5,57),"Салоны",interior_tab)
			else:
				label(x,y+36,"Доступно карт"+"  ·  "+str(ids.size()),21,MUTED)
			if not ids:
				label(x,y+168,"Добавьте карту для заезда" if selection=="map" else "Модов пока нет",27)
				label(x,y+213,"Выберите архив или модель с устройства.",20,MUTED,Text,w)
			var limit := 4
			page = clampi(page,0,maxi(0,ceili(float(ids.size())/limit)-1))
			for i in mini(limit,ids.size()-page*limit):
				var id:String = ids[i+page*limit]
				var built := id.begins_with("builtin")
				var m:Dictionary = app.store.catalog.get(id,{})
				var reason:String = app.store.status(id) if not built else ""
				var active:bool = app.settings[selection]==id
				var solo:=screen=="garage" and interior_tab and not built
				var row := Rect2(x,y+75+i*86,w-129 if solo else w,77)
				if solo: button("solo:"+id,Rect2(x+w-120,row.position.y,120,77),"Ехать",true,"",19)
				var code := "pick:"+id
				hitboxes[code]=row
				box(row,HOVER if hover==code or pressed(code) else PANEL,11,ORANGE if active else STROKE)
				symbol(m.get("type",selection),Vector2(x+35,row.get_center().y),ORANGE if active else MUTED)
				label(x+68,row.position.y+32,app.title(id),20,WHITE,Bold,row.size.x-150)
				var details:String = "Встроено" if built else KIND[m.type]+"  ·  v"+m.version+"  ·  "+id
				label(x+68,row.position.y+58,reason if reason else details,16,ORANGE if reason else MUTED,Text,row.size.x-126)
				if active: symbol("done",Vector2(row.end.x-34,row.get_center().y),ORANGE)
			if screen=="garage" and not interior_tab and app.settings.car=="builtin_car":
				for i in Coupe.COLORS.size():
					var chip := Rect2(x+i*57,y+432,54,60)
					draw_circle(chip.get_center(),18,Color(Coupe.COLORS[i]),true,-1,true)
					if i==app.settings.paint: draw_arc(chip.get_center(),22,0,TAU,48,WHITE,2.4,true)
					hitboxes["paint:"+str(i)]=chip
			if page>0: button("earlier",Rect2(x+w-142,y+427,64,61),"",false,"prev")
			if (page+1)*limit<ids.size(): button("later",Rect2(x+w-66,y+427,64,61),"",false,"next")
			button("import",Rect2(x,y+505,w,67),"Импортировать мод",false,"plus")

func drive_hud() -> void:
	if not app.driver: return
	var d = app.driver
	var x := left_margin
	var right := size.x-right_margin
	var bottom := size.y-40.0
	button("pause",Rect2(x,34,72,65),"",false,"pause")
	button("reset",Rect2(right-161,34,72,65),"",false,"rotate")
	button("camera",Rect2(right-72,34,72,65),"",false,"camera")
	button("hold_left",Rect2(x,bottom-133,136,133),"",false,"prev")
	button("hold_right",Rect2(x+154,bottom-133,136,133),"",false,"next")
	button("hold_brake",Rect2(right-317,bottom-128,143,128),"Тормоз",pressed("hold_brake"),"",23)
	button("hold_gas",Rect2(right-156,bottom-185,156,185),"Газ",true,"",28)
	button("hold_hand",Rect2(right-302,bottom-223,115,74),"Ручник",pressed("hold_hand"),"",18)
	var c := size.x/2
	var speed := absf(d.speed)*3.6
	box(Rect2(c-145,bottom-138,290,138),Color(0.02,0.035,0.06,0.76),20,STROKE)
	label(c-115,bottom-46,"%03d"%roundi(speed),78,WHITE,Display,129,HORIZONTAL_ALIGNMENT_RIGHT)
	label(c+36,bottom-49,"км/ч",22,MUTED)
	label(c+37,bottom-88,"R" if d.speed< -0.3 else ("D" if speed>1 else "N"),26,ORANGE)
	draw_rect(Rect2(c-112,bottom-23,224,5),STROKE)
	draw_rect(Rect2(c-112,bottom-23,224*minf(1,speed/200.0),5),ORANGE)
