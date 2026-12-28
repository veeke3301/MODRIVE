extends RefCounted
const Archive = preload("res://mods/zip_stream.gd")
const Job = preload("res://mods/import_job.gd")
var zip
var path := ""
var manifest:Dictionary
var names:Array[String] = []
var lookup := {}
var job
var report
var native := false
var models:Array[String] = []
var origin := ""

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

func open(file:String, kind:String, diagnostics, label:="", task=null, known_id:="") -> bool:
	path=file
	report=diagnostics
	job=task if task else Job.new()
	var src := FileAccess.open(file,FileAccess.READ)
	if not src or src.get_length()<4: return report.fail("Файл пуст или недоступен.")
	var magic := src.get_32()
	if magic==0x04034b50:
		zip=Archive.new()
		if not zip.open(file,src,job,report): return false
		names=zip.names.duplicate()
		var manifests := []
		for name in names:
			lookup[name.to_lower()]=name
			if name.get_file().to_lower()=="mod.json": manifests.append(name)
		if lookup.has("mod.json") or manifests.size()==1:
			var key:String=lookup.get("mod.json",manifests[0])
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
		if manifests.size()>1: return report.fail("Найдено несколько mod.json. Выберите один пакет.")
	elif magic==0x46546c67:
		names.append("model.glb")
	elif magic==0x39366373 or magic&255==60 or magic==0x3cbfbbef or label.get_extension().to_lower()=="dae" or file.ends_with(".dae") or known_id.begins_with("dae_"):
		names.append("model.kn5" if magic==0x39366373 else "model.dae")
	else:
		return report.foreign([label])
	if kind not in ["car","interior","map"]: return report.fail("Неизвестный тип модели.")
	if not select_models(kind): return false
	var source:=models[0].get_extension().to_lower()
	native=source!="glb"
	if native: kind="car"
	var id:=known_id
	if not id:
		if not job.fingerprint: job.fingerprint=FileAccess.get_sha256(file)
		if not job.fingerprint: return report.fail("Не удалось прочитать файл.")
		id=source+"_"+kind+"_"+job.fingerprint.left(20)
	var title := label.left(56).strip_edges()
	if not title or title.is_valid_int() or title.begins_with("msf:"): title=models[0].get_file().get_basename().left(56)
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
		if low.get_file() in ["collider.kn5","driver.kn5"] or "/lods/" in ("/"+low): continue
		if ("/levels/" in ("/"+low) or "/content/tracks/" in ("/"+low)) and ext!="glb": continue
		groups[ext].append(name)
	if groups.kn5 and (ac or not groups.dae):
		var main := ""
		for name in names:
			if name.get_file().to_lower()!="lods.ini": continue
			var section := ""
			for line in bytes(name,262144).get_string_from_utf8().trim_prefix("\ufeff").split("\n"):
				var s:=line.get_slice(";",0).strip_edges()
				if s.begins_with("["): section=s.to_upper()
				if section=="[LOD_0]" and s.get_slice("=",0).strip_edges().to_upper()=="FILE":
					main=s.get_slice("=",1).strip_edges().replace("\\","/").get_file().to_lower()
			break
		var best := -1
		var chosen := ""
		for file in groups.kn5:
			var low:String=file.to_lower()
			var exact:bool=low.get_file()==main or low.get_file().get_basename()==low.get_base_dir().get_file()
			var score:int=byte_size(file)
			if exact: score+=1<<40
			if main and low.get_file()==main: score+=1<<41
			if score>best:
				best=score
				chosen=file
		models.append(chosen)
		if main and chosen.get_file().to_lower()!=main: report.warn("Нет LOD_0 · "+main)
		if groups.kn5.size()>1: report.warn("Основная модель · "+chosen.get_file())
	elif groups.dae:
		for file in groups.dae:
			var rel:=("/"+String(file).to_lower()).split("/vehicles/")
			if rel.size()>1:
				var candidate:=rel[1].get_slice("/",0)
				if candidate!="common":
					if folder and folder!=candidate: return report.fail("В ZIP несколько машин. Выберите архив одного автомобиля.")
					folder=candidate
			models.append(file)
		if models.size()>64: return report.fail("В пакете больше 64 моделей DAE.")
	elif groups.glb:
		if groups.glb.size()>1: return report.fail("Несколько GLB. Для выбора основной модели нужен mod.json.")
		models.append(groups.glb[0])
	else: return report.foreign(names)
	if kind!="car" and models[0].get_extension().to_lower()!="glb":
		report.warn("По найденной модели выбран автомобиль.")
	if beam and not groups.dae and groups.glb: report.warn("Использована вложенная GLB.")
	return not report.error

func driver_position():
	if not native or not zip or models[0].get_extension().to_lower()!="kn5": return null
	var config:String=lookup.get(models[0].get_base_dir().path_join("data/car.ini").to_lower(),"")
	if not config or byte_size(config)>262144: return null
	for line in bytes(config,262144).get_string_from_utf8().split("\n"):
		if line.get_slice("=",0).strip_edges().to_upper()!="DRIVEREYES": continue
		var xyz:=line.get_slice("=",1).get_slice(";",0).split(",")
		if xyz.size()!=3: break
		for i in 3:
			xyz[i]=xyz[i].strip_edges()
			if not xyz[i].is_valid_float() or absf(xyz[i].to_float())>12: return null
		return Vector3(xyz[0].to_float(),xyz[1].to_float(),-xyz[2].to_float())
	return null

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
