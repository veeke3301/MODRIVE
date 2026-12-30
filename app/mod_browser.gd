extends Node
## A review owns the temporary copies until install, cancel or exit.
const Thumb=preload("res://app/thumbnail.gd")
const Storage=preload("res://mods/storage.gd")
const Placement=preload("res://mods/placement.gd")
const PAGE:=3
const SORT:=["По типу и дате","По названию","По размеру"]
const KINDS:=["car","interior","map"]
var app
var ui
var store
var cards:=[]
var library:=[]
var filtered:=[]
var pictures:={}
var total_bytes:=0
var sort_index:=0
const FILTERS:=["","car","map","interior","library"]
const TABS:=["Все типы","Автомобили","Карты","Салоны","Текстуры"]
var category:=0
var query:=""
var selected:={}
var focused:=""
var replacement:=""
var returning:="mods"
var installed:=[]
var failed:=0
var values:=[]
var fine:=false
var cancelled:=false
var previewing:=false
var generation:=0
var pending_remove:=[]
var affected:=0

func configure(main) -> void:
	app=main
	ui=app.ui
	store=app.store

func thumb_path(id:String) -> String:
	return store.directory.path_join(id+".preview.png")

func refresh() -> void:
	library.clear()
	total_bytes=0
	for id in store.catalog:
		var m:Dictionary=store.catalog[id]
		var count:=Storage.bytes(store,id)
		total_bytes+=count
		var choice:Dictionary=store.labels.get_value("choice",id,{})
		library.append({"id":id,"kind":m.type,"title":app.title(id),"bytes":count,
			"date":store.labels.get_value("installed",id,0),"choice":choice,
			"source":store.path_of(m),"cover":store.labels.get_value("cover",id,""),
			"sha":store.labels.get_value("hash",id,""),"ext":choice.get("format",m.get("model","").get_extension()),
			"tried":false,"image":pictures.get(id)})
	filter()

func filter() -> void:
	if previewing: interrupt_preview()
	filtered=library.filter(func(item):return (not category or item.kind==FILTERS[category]) and (query.is_empty() or item.title.to_lower().contains(query.to_lower())))
	filtered.sort_custom(func(a,b):
		if sort_index==0 and a.kind!=b.kind: return FILTERS.find(a.kind)<FILTERS.find(b.kind)
		if sort_index==0 and a.date!=b.date: return a.date>b.date
		if sort_index==2 and a.bytes!=b.bytes: return a.bytes>b.bytes
		return a.title.naturalnocasecmp_to(b.title)<0)
	ui.page=clampi(ui.page,0,maxi(0,ceili(filtered.size()/float(PAGE))-1))
	ui.queue_redraw()

func rows() -> Array:
	if ui.screen=="manage": return library.filter(func(c):return c.id==focused)
	return cards if ui.screen=="review" else filtered

func start_queue(items:Array) -> void:
	cancelled=false
	app.busy=true
	app.import_queue=items.duplicate()
	app.import_total=items.size()
	ui.touches.clear()
	ui.hitboxes.clear()
	ui.toast_time=0
	ui.queue_redraw()

func cancel() -> void:
	cancelled=true
	app.import_queue.clear()
	if store.job: store.job.cancel()

func interrupt_preview() -> void:
	generation+=1
	if previewing and store.job: store.job.cancel()


func stop_preview() -> void:
	interrupt_preview()
	while previewing: await get_tree().process_frame

func remember(id:String,texture:Texture2D) -> void:
	if not pictures.has(id) and pictures.size()>=24:
		var old:String=pictures.keys()[0]
		pictures.erase(old)
		for entry in library:
			if entry.id==old:
				entry.image=null
				entry.tried=false
				break
	pictures[id]=texture

func _process(_delta:float) -> void:
	if app.busy or previewing or ui.screen not in ["review","mods","manage"]: return
	var entries:=rows()
	var reviewing:bool=ui.screen=="review"
	var ticket:=generation
	for i in range(ui.page*PAGE,mini(entries.size(),(ui.page+1)*PAGE)):
		var item:Dictionary=entries[i]
		if item.image or item.tried: continue
		previewing=true
		var image:Image
		if not reviewing: image=Thumb.cached(thumb_path(item.id))
		if not image:
			var preview=await store.preview(item,get_tree())
			if preview is Image: image=preview
			elif preview is Node3D:
				if ticket!=generation: preview.free()
				else: image=await Thumb.render(self,preview,item.kind)
		if ticket==generation:
			item.tried=true
			if image and not image.is_empty():
				item.image=ImageTexture.create_from_image(image)
				if not reviewing:
					remember(item.id,item.image)
					if not FileAccess.file_exists(thumb_path(item.id)): Thumb.save_preview(thumb_path(item.id),image)
			ui.queue_redraw()
		previewing=false
		return

func inspect_files(paths:PackedStringArray) -> void:
	if app.busy or paths.is_empty(): return
	start_queue(Array(paths))
	await stop_preview()
	store.discard()
	cards.clear()
	installed.clear()
	app.import_details.clear()
	failed=0
	var seen:={}
	while app.import_queue:
		var path:String=app.import_queue.pop_front()
		var items:Array=await store.inspect(path,get_tree())
		if not items:
			failed+=1
			app.add_result(path,"")
		var picked:={}
		for c in items:
			if cards.size()>=128: break
			if replacement and c.kind=="model" and store.catalog[replacement].type in KINDS:
				c.kind=store.catalog[replacement].type
				c.id=store.Pack.identity(c.ext,c.kind,c.sha,c.choice)
			if replacement and c.kind!=store.catalog[replacement].type: continue
			if replacement and c.choice.has("manifest") and c.id!=replacement: continue
			if seen.has(c.id): continue
			seen[c.id]=true
			# A mixed collection can contain more than one car with several
			# trims. Each installed trim owns a full private copy of its ZIP.
			if replacement: c.selected=cards.is_empty()
			elif c.choice.get("pc",""):
				var family:=JSON.stringify([c.source,c.choice.get("folder","")])
				c.selected=c.selected and not picked.has(family)
				if c.selected: picked[family]=true
			cards.append(c)
		if cards.size()>=128 and (app.import_queue or items.size()>1):
			app.import_details.append("За один раз можно выбрать до 128 позиций.")
			break
	app.import_queue.clear()
	app.busy=false
	if cancelled or not cards:
		var reason:String="Импорт отменён." if cancelled else store.last_report.describe()
		if not reason: reason="В файле нет совместимой замены." if replacement else "Моделей не найдено."
		store.discard()
		cards.clear()
		replacement=""
		ui.show_screen("mods" if store.catalog else "import")
		ui.note(reason)
		return
	ui.show_screen("review")

func checked() -> Array:
	return cards.filter(func(c):return c.selected)

func toggle_card(index:int) -> void:
	var item:Dictionary=cards[index]
	if item.kind=="model":
		ui.note("Сначала нажмите «Выбрать тип» под моделью.")
		return
	if replacement:
		for c in cards: c.selected=false
		item.selected=true
	elif item.duplicate:
		ui.note("Уже установлено. Для замены откройте мод в менеджере.")
	else: item.selected=not item.selected

func change_kind(index:int) -> void:
	var item:Dictionary=cards[index]
	if item.locked or replacement: return
	if item.kind=="model": item.tried=false
	item.kind=KINDS[(KINDS.find(item.kind)+1)%KINDS.size()]
	item.id=store.Pack.identity(item.ext,item.kind,item.sha,item.choice)
	item.duplicate=store.existing(item)!=""
	item.selected=not item.duplicate

func commit() -> void:
	if app.busy: return
	var items:=checked()
	if not items:
		ui.note("Отметьте хотя бы одну новую позицию.")
		return
	start_queue(items)
	await stop_preview()
	while app.import_queue and not cancelled:
		var item:Dictionary=app.import_queue.pop_front()
		var last_copy:bool=not app.import_queue.any(func(next):return next.source==item.source)
		var id:String=await store.install_choice(item,get_tree(),replacement,last_copy)
		app.add_result(item.title,id)
		if id:
			installed.append(id)
			pictures.erase(id)
			if item.image:
				remember(id,item.image)
				Thumb.save_preview(thumb_path(id),item.image.get_image())
		else: failed+=1
	cards.clear()
	store.discard()
	if replacement and installed: await restore_selection([replacement])
	elif installed: app.normalize()
	replacement=""
	app.busy=false
	app.save()
	ui.show_screen("complete" if installed else ("mods" if store.catalog else "import"))
	if cancelled: ui.note("Импорт отменён. Установленные позиции сохранены.")
	elif not installed: ui.note(store.last_report.describe())

func restore_selection(ids:Array) -> void:
	var previous:String=app.settings.car
	app.normalize()
	if previous!=app.settings.car or previous in ids: await app.build_studio()
	app.save()

func remove_selected() -> void:
	if app.busy or not pending_remove: return
	app.busy=true
	await stop_preview()
	if cancelled:
		app.busy=false
		return
	var count:=Storage.remove(store,pending_remove)
	for id in pending_remove: pictures.erase(id)
	await restore_selection(pending_remove)
	pending_remove.clear()
	selected.clear()
	app.busy=false
	ui.show_screen("mods")
	ui.note("Удалено модов · "+str(count)+"\n"+store.last_report.describe())

func confirm_remove(ids:Array) -> void:
	returning=ui.screen
	pending_remove=ids.duplicate()
	affected=0
	var unavailable:Array=store.disabled.duplicate()
	for id in ids:
		if id not in unavailable: unavailable.append(id)
	for id in store.catalog:
		if id not in ids and not store.status(id) and store.dependencies.check(id,store.catalog,unavailable):
			affected+=1
	ui.show_screen("delete")

func reinstall() -> void:
	start_queue([focused])
	app.import_queue.clear()
	await stop_preview()
	if cancelled:
		app.busy=false
		return
	var id:String=await store.reinstall(focused,get_tree())
	var message:String=store.last_report.describe()
	if id:
		pictures.erase(id)
		await restore_selection([id])
	app.busy=false
	ui.show_screen("mods")
	ui.note("Переустановлено · "+app.title(id) if id else message)

func drive(ids:Array,solo:=false) -> void:
	var choices:={}
	for id in ids:
		if not store.catalog.has(id): continue
		var kind:String=store.catalog[id].type
		if kind=="library" or choices.has(kind): continue
		var problem:String=store.status(id)
		if problem:
			ui.note(problem)
			return
		choices[kind]=id
	if not choices: return
	if solo and choices.has("interior"):
		choices["car"]=choices.interior
		choices.erase("interior")
	for kind in choices:
		await app.choose(choices[kind],kind)
		if app.settings[kind]!=choices[kind]: return
	await app.play()
	if app.driver and choices.has("interior"):
		for i in 2: app.driver.change_camera()

func align() -> void:
	start_queue([focused])
	app.import_queue.clear()
	await stop_preview()
	if cancelled:
		app.busy=false
		return
	var ok:bool=store.set_adjustment(focused,values)
	var reason:String=store.last_report.describe()
	if ok: await restore_selection([focused])
	app.busy=false
	if ok: ui.show_screen("manage")
	ui.note("Положение сохранено" if ok else (reason if reason else "Не удалось сохранить положение."))

func close_review() -> void:
	start_queue(["cancel"])
	cancel()
	await stop_preview()
	cards.clear()
	store.discard()
	app.busy=false
	ui.show_screen("manage" if replacement else "import")
	replacement=""

func back() -> bool:
	match ui.screen:
		"review": close_review()
		"manage","complete": ui.show_screen("mods")
		"delete","alignment": ui.show_screen(returning)
		"options": ui.show_screen("import")
		_: return false
	return true

func handle(action:String) -> bool:
	var value:=action.get_slice(":",1)
	match action.get_slice(":",0):
		"browse_back","cancel_delete": back()
		"mark": toggle_card(int(value))
		"category": change_kind(int(value))
		"all":
			if ui.screen=="review":
				var on:=cards.any(func(c):return c.kind!="model" and not c.duplicate and not c.selected)
				for item in cards: item.selected=on and item.kind!="model" and not item.duplicate
			else:
				var on:=filtered.any(func(c):return not selected.has(c.id))
				for item in filtered:
					if on: selected[item.id]=true
					else: selected.erase(item.id)
		"commit": commit()
		"filter_kind":
			category=(category+1)%FILTERS.size()
			selected.clear()
			ui.page=0
			filter()
		"sort":
			sort_index=(sort_index+1)%3
			ui.page=0
			filter()
		"mark_id":
			if selected.has(value): selected.erase(value)
			else: selected[value]=true
		"inspect_id":
			focused=value
			ui.show_screen("manage")
		"delete_one": confirm_remove([focused])
		"delete_many": confirm_remove(selected.keys())
		"remove_confirmed": remove_selected()
		"again": reinstall()
		"update":
			replacement=focused
			app.open_picker()
		"run_new": drive(installed)
		"run_new_solo": drive(installed,true)
		"run_one": drive([focused])
		"run_solo": drive([focused],true)
		"solo": drive([value],true)
		"options": ui.show_screen("options")
		"maximum":
			store.maximum=not store.maximum
			app.update_option("maximum",store.maximum)
		"align":
			values=store.adjustment(focused)
			returning="manage"
			ui.show_screen("alignment")
		"precision": fine=not fine
		"reset_pose": values=Placement.DEFAULT.duplicate()
		"flip": values[5]=wrapf(values[5]+180,-180,180)
		"less","more":
			var i:=int(value)
			var delta:float=[.1,.1,.1,.1,15,15,15][i]
			if fine: delta*=.1
			values[i]+=delta*(1 if action.begins_with("more") else -1)
			values=Placement.clean(values)
		"save_pose": align()
		_: return false
	ui.queue_redraw()
	return true
