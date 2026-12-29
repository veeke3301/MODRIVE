extends RefCounted
## Model, INI files and paint must belong to the same car directory.
## All references are ZIP keys. No OS paths are ever opened here.
var folder:=""
var skin:=""
var title:=""

static func relative(value:String) -> String:
	var name:=value.strip_edges().trim_prefix('"').trim_suffix('"').replace("\\","/").trim_prefix("./").to_lower()
	if not name or ":" in name or name.length()>512: return ""
	for segment in name.split("/"):
		if segment in ["",".",".."]: return ""
	return name

static func entry(pack, file:String, section:String, field:String) -> String:
	if not file or pack.byte_size(file)>262144: return ""
	var active:=section.is_empty()
	var raw:String=pack.bytes(file,262144).get_string_from_utf8().trim_prefix("\ufeff")
	for line in raw.split("\n"):
		var s:=line.get_slice(";",0).get_slice("#",0).strip_edges()
		if s.begins_with("[") and not section.is_empty():
			active=s.trim_prefix("[").trim_suffix("]").strip_edges().to_upper()==section
		elif active and "=" in s and s.get_slice("=",0).strip_edges().to_upper()==field:
			return s.get_slice("=",1).strip_edges()
	return ""

func choose(pack, files:Array) -> bool:
	var roots:={}
	var ini:=""
	for file in files:
		var low:String="/"+file.to_lower()
		var marker:=low.find("/content/cars/")
		if marker>=0:
			var start:=marker+"/content/cars/".length()
			var end:=low.find("/",start)
			if end>start: roots[low.substr(1,end-1)]=true
	if roots.size()>1: return pack.report.fail("В ZIP несколько машин Assetto Corsa. Выберите папку одного автомобиля.")
	if roots: folder=roots.keys()[0]
	var configs:=[]
	for path in pack.names:
		var low:String=path.to_lower()
		if low.get_file()!="lods.ini": continue
		var candidate:=low.get_base_dir()
		if candidate.get_file()=="data": candidate=candidate.get_base_dir()
		if roots and candidate!=folder: continue
		if "/skins/" in ("/"+low): continue
		configs.append([candidate,path])
	if configs.size()>1: return pack.report.fail("Несколько lods.ini. Выберите один автомобиль.")
	if configs:
		folder=configs[0][0]
		ini=configs[0][1]
	var ref:=entry(pack,ini,"LOD_0","FILE")
	var main:=relative(ref)
	if ref and not main: return pack.report.fail("Недопустимый путь LOD_0 в "+ini)
	var wanted:=folder.path_join(main)
	var best:=-1
	var chosen:=""
	for file in files:
		var low:String=file.to_lower()
		if folder and not low.begins_with(folder+"/"): continue
		if "/skins/" in ("/"+low) or "/extension/" in ("/"+low): continue
		var match_lod:bool=main!="" and low==wanted
		if not match_lod and "/lods/" in ("/"+low): continue
		var score:int=pack.byte_size(file)
		if low.get_file().get_basename()==low.get_base_dir().get_file(): score+=1<<40
		if match_lod: score+=1<<42
		if score>best:
			chosen=file
			best=score
	if not chosen: return pack.report.fail("Не найдена основная модель KN5 · "+wanted)
	if main and chosen.to_lower()!=wanted: pack.report.warn("Нет LOD_0 · "+main)
	if files.size()>1: pack.report.warn("Основная модель · "+chosen.get_file())
	pack.models.append(chosen)
	if not ini and not folder: folder=chosen.get_base_dir().to_lower()
	var ui:String=pack.lookup.get(folder.path_join("ui/ui_car.json"),"")
	if ui and pack.byte_size(ui)<=262144:
		var json:=JSON.new()
		if json.parse(pack.bytes(ui,262144).get_string_from_utf8().trim_prefix("\ufeff"))==OK and json.data is Dictionary:
			var name=json.data.get("name")
			if name is String: title=name.strip_edges().replace("\n"," ").replace("\r"," ").left(56)
	var skins:={}
	var prefix:=folder.path_join("skins/")
	for filename in pack.lookup:
		if not filename.begins_with(prefix) or filename.get_extension() not in ["dds","png","jpg","jpeg"]: continue
		var child:String=filename.trim_prefix(prefix)
		if "/" in child: skins[child.get_slice("/",0)]=true
	if skins.has("default"): skin=prefix+"default/"
	elif skins.size()==1: skin=prefix+skins.keys()[0]+"/"
	elif skins.size()>1: pack.report.warn("Несколько вариантов окраски без default. Использованы материалы KN5.")
	return not pack.report.error

func eyes(pack):
	var config:String=pack.lookup.get(folder.path_join("data/car.ini"),"")
	var xyz:=entry(pack,config,"","DRIVEREYES").split(",")
	if xyz.size()!=3: return null
	for i in 3:
		xyz[i]=xyz[i].strip_edges()
		if not xyz[i].is_valid_float() or not is_finite(xyz[i].to_float()) or absf(xyz[i].to_float())>12: return null
	return Vector3(-xyz[0].to_float(),xyz[1].to_float(),-xyz[2].to_float())

func texture(pack,key:String,embedded:bool) -> String:
	var name:=relative(key)
	if not name or name.get_extension() not in ["dds","png","jpg","jpeg"]: return ""
	if skin and pack.lookup.has(skin+name.get_file()): return pack.lookup[skin+name.get_file()]
	if not embedded:
		for prefix in ["","texture/","textures/"]:
			var path:=folder.path_join(prefix+name)
			if pack.lookup.has(path): return pack.lookup[path]
	return ""
