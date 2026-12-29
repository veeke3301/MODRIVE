extends RefCounted
const Archive = preload("res://mods/zip_stream.gd")
const Job = preload("res://mods/import_job.gd")
const Inventory = preload("res://mods/beam_inventory.gd")
var zip
var corsa:=preload("res://mods/corsa_package.gd").new()
var path := ""
var manifest:Dictionary
var names:Array[String] = []
var lookup := {}
var job
var report
var native := false
var models:Array[String] = []
var origin := ""
var choice:={}

static func identity(ext:String,kind:String,sha:String,selection:Dictionary) -> String:
	var suffix:String=selection.get("token","")
	return ext+"_"+kind+"_"+sha.left(20)+("_"+suffix if suffix else "")

func filter_selection() -> void:
	if not choice.has("folder"): return
	var prefix:String=choice.folder
	var pc:String=choice.get("pc","")
	var excluded:Dictionary=choice.get("exclude",{})
	var filtered:Array[String]=[]
	var level:=bool(choice.get("level",false))
	var ac:bool=choice.get("format","")=="kn5"
	var marker:=("/"+prefix).find("/levels/" if level else "/vehicles/")
	var wrapper:=prefix.left(marker) if marker>=0 else ""
	for name in names:
		var low:=name.to_lower()
		if low.ends_with(".pc") and (not low.begins_with(prefix) or (pc and name!=pc)): continue
		if excluded and Inventory.owner(low,excluded)!=Inventory.NONE: continue
		# Flat exports can start at the ZIP root. A broad prefix must not
		# absorb separate packages from the canonical game folders.
		if ac and not low.begins_with(prefix): continue
		if not ac and marker<0 and ("/levels/" in ("/"+low) or "/vehicles/" in ("/"+low) or "/content/" in ("/"+low)):
			continue
		if not low.begins_with(prefix):
			if level:
				if marker<0 or not (low.begins_with(wrapper+"art/") or low.begins_with(wrapper+"assets/")): continue
			elif marker>=0 and low.begins_with(wrapper+"vehicles/common/"): pass
			elif low.begins_with(wrapper+"art/sound/") or low.begins_with(wrapper+"assets/"):
				if low.get_extension() in ["dae","jbeam","kn5","glb"]: continue
			elif wrapper and low.begins_with("art/sound/") and not lookup.has(wrapper+low):
				# Some wrapped vehicles deliberately ship global audio at root.
				if low.get_extension() not in ["json","wav","ogg"]: continue
			else: continue
		filtered.append(name)
	names=filtered
	lookup.clear()
	for name in names:
		var low:=name.to_lower()
		lookup[low]=name
		if not level and wrapper and low.begins_with(wrapper): lookup[low.trim_prefix(wrapper)]=name

func detect_package(kind:String) -> bool:
	var inventory:=Inventory.new()
	inventory.setup(zip,lookup,job,report)
	inventory.index()
	if job.cancelled() or report.error: return false
	if inventory.maps and (kind=="map" or not inventory.vehicles):
		if inventory.maps.size()>1: return report.fail("В архиве несколько карт. Выберите нужные уровни.")
		choice=inventory.maps.values()[0]
		choice["format"]="level"
	elif inventory.vehicles:
		if inventory.vehicles.size()>1: return report.fail("В ZIP несколько машин. Выберите нужную в списке.")
		choice=inventory.model_choice(inventory.vehicles.keys()[0])
	elif inventory.loose:
		if inventory.loose.size()>1: return report.fail("В ZIP несколько папок моделей. Выберите нужную в списке.")
		choice=inventory.model_choice(inventory.loose.keys()[0])
	filter_selection()
	return true

static func valid_id(id) -> bool:
	if not id is String or id.length()<1 or id.length()>64 or id.begins_with("builtin"): return false
	for c in id:
		if not "abcdefghijklmnopqrstuvwxyz0123456789_-".contains(c): return false
	return true

static func vector_ok(v) -> bool:
	if not v is Array or v.size()!=3: return false
	for n in v:
		if not (n is float or n is int) or not is_finite(n) or absf(n)>50000: return false
	return true

func open(file:String, kind:String, diagnostics, label:="", task=null, known_id:="",selection:={}) -> bool:
	choice=selection
	path=file
	report=diagnostics
	job=task if task else Job.new()
	var src := FileAccess.open(file,FileAccess.READ)
	if not src or src.get_length()<4: return report.fail("Файл пуст или недоступен.")
	var magic := src.get_32()
	if magic==0x04034b50:
		zip=Archive.new()
		if not zip.open(file,src,job,report): return false
		var manifests := []
		for name in zip.names:
			var low:String=name.to_lower()
			if Inventory.ignored(low): continue
			names.append(name)
			lookup[low]=name
			if low.get_file()=="mod.json" and "/mod_info/" not in ("/"+low): manifests.append(name)
		if choice.has("manifest"):
			if choice.manifest not in manifests: return report.fail("Нет выбранного манифеста.")
			manifests=[choice.manifest]
		elif choice:
			filter_selection()
			manifests.clear()
		if (not choice and lookup.has("mod.json")) or manifests.size()==1:
			var key:String=manifests[0] if choice else lookup.get("mod.json",manifests[0])
			var raw = JSON.parse_string(bytes(key,65536).get_string_from_utf8())
			if not raw is Dictionary: return report.fail("Не удалось прочитать "+key)
			manifest=raw
			origin=key.left(key.length()-key.get_file().length())
			if origin:
				names.clear()
				lookup.clear()
				for name in zip.entries:
					if name.begins_with(origin):
						var relative:String=name.trim_prefix(origin)
						names.append(relative)
						lookup[relative.to_lower()]=relative
			return validate(report)
		if not choice and not manifests and not detect_package(kind): return false
		if choice.get("level",false):
			if not names or not (choice.get("root_level",false) or "/levels/" in ("/"+choice.folder)):
				return report.fail("Не найден каталог уровня BeamNG.drive.")
			if not known_id and not job.fingerprint: job.fingerprint=FileAccess.get_sha256(file)
			var key:=known_id if known_id else identity("level","map",job.fingerprint,choice)
			var level_name:String=choice.get("title",choice.folder.trim_suffix("/").get_file())
			if not level_name: level_name=label.get_basename().left(56) if label else "Карта"
			manifest={"schema":1,"id":key,"type":"map","version":"1.0","name":level_name,"dependencies":[]}
			return valid_id(key)
		if manifests.size()>1: return report.fail("Найдено несколько mod.json. Выберите один пакет.")
	elif magic==0x46546c67:
		names.append("model.glb")
	elif magic==0x39366373 or magic&255==60 or magic==0x3cbfbbef or label.get_extension().to_lower()=="dae" or file.ends_with(".dae") or known_id.begins_with("dae_") or choice.get("format")=="dae":
		names.append("model.kn5" if magic==0x39366373 else "model.dae")
	else:
		return report.foreign([label])
	if kind not in ["car","interior","map"]: return report.fail("Неизвестный тип модели.")
	if choice.has("model"):
		if choice.model not in names: return report.fail("В архиве отсутствует выбранная модель.")
		models.append(choice.model)
	elif not select_models(kind): return false
	if choice.get("skin"): corsa.skin=choice.skin
	var source:=models[0].get_extension().to_lower()
	native=source!="glb"
	if not native and not choice:
		var low:="/"+models[0].to_lower()
		if "/levels/" in low or "/content/tracks/" in low: kind="map"
	var id:=known_id
	if not id:
		if not job.fingerprint: job.fingerprint=FileAccess.get_sha256(file)
		if not job.fingerprint: return report.fail("Не удалось прочитать файл.")
		id=identity(source,kind,job.fingerprint,choice)
	var title := corsa.title if corsa.title else label.left(56).strip_edges()
	if not title or title.is_valid_int() or title.begins_with("msf:"): title=models[0].get_file().get_basename().left(56)
	if choice.get("title",""): title=choice.title
	manifest={"schema":1,"id":id,"version":"1.0","type":kind,"name":title,"model":models[0],"dependencies":[],"materials":{}}
	return validate(report)

func select_models(kind:String) -> bool:
	var groups := {"glb":[],"dae":[],"kn5":[]}
	var beam := false
	var ac := false
	var folder := ""
	for name in names:
		var low:=name.to_lower()
		var ext:=low.get_extension()
		if low.begins_with("__macosx/") or low.get_file().begins_with("._"): continue
		if ext=="jbeam" or ("/vehicles/" in ("/"+low)): beam=true
		if low.ends_with("ui_car.json") or "/content/cars/" in ("/"+low) or low.get_file()=="lods.ini": ac=true
		if ext not in groups: continue
		if choice.get("format","") in ["dae","kn5"] and ext!=choice.format: continue
		# An index with no DAE group may still contain props and common parts.
		if ext=="dae" and zip and not choice: continue
		if low.get_file() in ["collider.kn5","driver.kn5"]: continue
		if ("/levels/" in ("/"+low) or "/content/tracks/" in ("/"+low)) and ext!="glb" and not (kind=="map" and choice): continue
		groups[ext].append(name)
	if groups.kn5 and (ac or not groups.dae):
		if not corsa.choose(self,groups.kn5): return false
	elif groups.dae:
		var shared:Array[String]=[]
		for file in groups.dae:
			var rel:=("/"+String(file).to_lower()).split("/vehicles/")
			if rel.size()>1:
				var candidate:=rel[1].get_slice("/",0)
				if candidate=="common":
					shared.append(file)
					continue
				if folder and folder!=candidate: return report.fail("В ZIP несколько машин. Выберите архив одного автомобиля.")
				folder=candidate
			models.append(file)
		if not models: return report.fail("Нет собственной модели автомобиля DAE.")
		models.append_array(shared)
		if models.size()>64: return report.fail("В пакете больше 64 моделей DAE.")
	elif groups.glb:
		if groups.glb.size()>1: return report.fail("Несколько GLB. Для выбора основной модели нужен mod.json.")
		models.append(groups.glb[0])
	else: return report.foreign(names)
	if beam and not groups.dae and groups.glb: report.warn("Использована вложенная GLB.")
	return not report.error

func driver_position():
	if not native or not zip or models[0].get_extension().to_lower()!="kn5": return null
	return corsa.eyes(self)

func byte_size(name:String) -> int:
	if not zip: return FileAccess.get_size(path)
	return int(zip.entries.get(origin+name,{}).get("size",0))

func bytes(name:String,cap:=0x7fffffff) -> PackedByteArray:
	if zip: return zip.read(origin+name,cap)
	if name not in names: return PackedByteArray()
	if byte_size(name)>mini(job.budget,cap):
		report.fail("Недостаточно памяти для модели · "+name)
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)

func validate(diag) -> bool:
	var m := manifest
	if m.get("schema")!=1 or not valid_id(m.get("id")): return diag.fail("Проверьте schema = 1 и id в mod.json.")
	if m.get("type") not in ["car","map","interior","library"]: return diag.fail("Неизвестный тип мода.")
	for k in ["name","version"]:
		if not m.get(k) is String or m[k].strip_edges().is_empty() or m[k].length()>64 or m[k].contains("\n"):
			return diag.fail("Некорректное поле mod.json · "+k)
	if not m.get("dependencies",[]) is Array or m.get("dependencies",[]).size()>24: return diag.fail("Некорректные зависимости.")
	for id in m.get("dependencies",[]):
		if not valid_id(id) or id==m.id: return diag.fail("Проверьте идентификаторы зависимостей.")
	if m.type=="library":
		if not zip or not names.any(func(f):return f.get_extension().to_lower() in ["jpg","jpeg","png"]):
			return diag.fail("В библиотеке нет PNG/JPEG.")
	elif not m.get("model") is String or m.model not in names: return diag.fail("Не найдена модель из mod.json.")
	for k in ["spawn","offset"]:
		if not vector_ok(m.get(k,[0,0,0])): return diag.fail("Нужны три координаты · "+k)
	for k in ["yaw","scale"]:
		var x = m.get(k,1)
		if not (x is int or x is float) or not is_finite(x) or absf(x)>360 or (k=="scale" and x<=0):
			return diag.fail("Некорректное число · "+k)
	if not m.get("materials",{}) is Dictionary or m.get("materials",{}).size()>32: return diag.fail("Неверный список материалов.")
	for key in m.get("materials",{}):
		var block = m.materials[key]
		if not block is Dictionary or not block.get("albedo","") is String or not block.get("color","") is String: return diag.fail("Неверный материал · "+key)
		var tex:String = block.get("albedo","")
		if tex.contains(":") and tex.get_slice(":",0) not in m.get("dependencies",[]): return diag.fail("Добавьте библиотеку текстур в dependencies.")
		for p in ["metallic","roughness"]:
			var v = block.get(p,0)
			if not (v is float or v is int) or v<0 or v>1: return diag.fail("Параметр PBR вне диапазона 0–1.")
	return true
