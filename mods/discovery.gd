extends RefCounted
## Worker-side inventory. Every embedded path is an exact key in a validated ZIP.
const Archive=preload("res://mods/zip_stream.gd")
const Pack=preload("res://mods/package_reader.gd")
const LIMIT:=128
var zip
var lookup:={}
var items:=[]
var nested:Array[String]=[]
var checksum:String
var title:String
var path:String
var task
var report
var metadata_left:=8*1048576

func metadata(key:String) -> Dictionary:
	var file:String=lookup.get(key.to_lower(),"")
	if not file: return {}
	var size:int=zip.entries[file].size
	if size>mini(262144,metadata_left): return {}
	metadata_left-=size
	var json:=JSON.new()
	if json.parse(zip.read(file,262144).get_string_from_utf8().trim_prefix("\ufeff"))!=OK or not json.data is Dictionary: return {}
	return json.data

func text(value, fallback:String) -> String:
	if value is String and value.strip_edges():
		return value.strip_edges().replace("\n"," ").replace("\r"," ").left(56)
	return fallback.left(56)

static func guess(name:String) -> String:
	var low:=name.to_lower()
	for key in ["interior","cockpit","cabin","салон","dashboard"]:
		if key in low: return "interior"
	for key in ["levels/","tracks/","map","highway","desert","terrain","road_","road.","circuit","карта","шоссе","трасса"]:
		if key in low: return "map"
	return "car"

func detect_glb(f:FileAccess) -> String:
	var hint:=guess(title)
	if hint!="car": return hint
	f.seek(12)
	var length:=f.get_32()
	if length>4194304 or length+28>f.get_length() or f.get_32()!=0x4e4f534a: return hint
	var json:=JSON.new()
	if json.parse(f.get_buffer(length).get_string_from_utf8())!=OK or not json.data is Dictionary: return hint
	var nodes=json.data.get("nodes",[])
	if nodes is Array:
		for node in nodes:
			if not node is Dictionary: continue
			if guess(str(node.get("name","")))=="map": return "map"
	var list=json.data.get("accessors",[])
	if list is Array:
		for a in list:
			if not a is Dictionary or a.get("type")!="VEC3" or not Pack.vector_ok(a.get("min")) or not Pack.vector_ok(a.get("max")): continue
			var w:=absf(a.max[0]-a.min[0])
			var h:=absf(a.max[1]-a.min[1])
			var d:=absf(a.max[2]-a.min[2])
			if maxf(w,d)>40 and h<maxf(w,d)*.15: return "map"
	return hint

func cover(folder:String, stem:String) -> String:
	for name in [stem, "preview","thumbnail","cover","icon","ui/preview","ui/badge","default","image"]:
		if not name: continue
		for ext in [".jpg",".png",".jpeg"]:
			var key:String=(folder+name+ext).to_lower()
			if lookup.has(key): return lookup[key]
	return ""

func add(name:String,kind:String,ext:String,choice:Dictionary,photo:="",id:="") -> void:
	if items.size()>=LIMIT:
		report.fail("В одном выборе допускается до 128 позиций.")
		return
	var clean:=text(name,title)
	choice["title"]=clean
	items.append({"source":path,"title":clean,"kind":kind,"ext":ext,"choice":choice,
		"id":id,"cover":photo,"sha":checksum,"bytes":FileAccess.get_size(path),
		"selected":true,"duplicate":false,"image":null,"tried":false,"locked":id!="" or ext=="level"})

func scan(file:String,label:String,job,diag,sha:="",file_limit:=Archive.MAX_FILES) -> Array:
	checksum=sha if sha else job.fingerprint
	task=job
	report=diag
	path=file
	title=text(label.get_basename(),"Модель")
	if title.is_valid_int() or title.begins_with("msf:"): title="Модель"
	var f:=FileAccess.open(file,FileAccess.READ)
	if not f or f.get_length()<4:
		report.fail("Не удалось открыть выбранный файл.")
		return []
	var magic:=f.get_32()
	if magic!=0x04034b50:
		var ext:="glb" if magic==0x46546c67 else ("kn5" if magic==0x39366373 else "dae")
		if ext=="dae" and magic&255!=60 and magic!=0x3cbfbbef and label.get_extension().to_lower()!="dae":
			report.foreign([label])
			return []
		add(title,detect_glb(f) if ext=="glb" else guess(title),ext,{})
	else:
		zip=Archive.new()
		if not zip.open(path,f,task,report,file_limit): return []
		index_archive()
	if task.cancelled() or report.error: return []
	if not items and not nested:
		report.foreign(zip.names if zip else [])
		return []
	for item in items:
		if items.size()>1:
			var c:Dictionary=item.choice
			c["token"]=JSON.stringify([c.get("folder",""),c.get("pc",""),c.get("model",""),c.get("skin","")]).sha256_text().left(12)
		if not item.id: item.id=Pack.identity(item.ext,item.kind,item.sha,item.choice)
	return items

func index_archive() -> void:
	var manifests:=[]
	for name in zip.names:
		var low:String=name.to_lower()
		if low.begins_with("__macosx/") or low.get_file().begins_with("._"): continue
		lookup[low]=name
		if low.get_file()=="mod.json": manifests.append(name)
	if lookup.has("mod.json"): manifests=[lookup["mod.json"]]
	if manifests.size()>LIMIT:
		report.fail("Слишком много манифестов в одном ZIP.")
		return
	var reserved:=[]
	for file in manifests:
		var m:=metadata(file)
		if not Pack.valid_id(m.get("id")) or m.get("type") not in ["car","interior","map","library"]:
			report.fail("Проверьте "+file)
			return
		var folder:String=file.left(file.length()-file.get_file().length())
		reserved.append(folder.to_lower())
		var photo:=cover(folder,"")
		if m.get("preview") is String: photo=lookup.get((folder+m.preview).to_lower(),photo)
		add(text(m.get("name"),m.id),m.type,"mod",{"manifest":file},photo,m.id)
		if not folder: return
	var beam:={}
	var ac:={}

	var maps:={}
	for low in lookup:
		if task.cancelled() or report.error: return
		if reserved.any(func(prefix): return low.begins_with(prefix)): continue
		var file:String=lookup[low]
		var ext:String=low.get_extension()
		var base:String=low.get_file()
		if ext=="zip":
			nested.append(file)
			continue
		if ext not in ["ter","dae","kn5","pc","glb","ini","json","jpg","png","dds","jpeg"]: continue
		var full:String="/"+low
		var folder:=""
		for marker in ["/vehicles/","/content/cars/","/levels/","/content/tracks/"]:
			var i:=full.find(marker)
			if i<0: continue
			var end:=full.find("/",i+marker.length())
			if end>0: folder=low.left(end)
			break
		if folder and "/levels/" in full:
			if ext=="ter" or base in ["info.json","items.level.json","main.level.json"] or ext=="dae":
				maps[folder]=true
			if ext!="glb": continue
		if ext=="glb":
			add(file.get_file().get_basename() if title=="Модель" or lookup.size()>1 else title,guess(file),"glb",{"model":file},cover(low.trim_suffix(base),base.get_basename()))
		elif ext in ["dae","pc"]:
			if "/vehicles/common/" in full: continue
			if not beam.has(folder): beam[folder]={"pcs":[],"dae":false}
			if ext=="dae": beam[folder].dae=true
			else: beam[folder].pcs.append(file)
		elif ext=="kn5" and base not in ["collider.kn5","driver.kn5"] and "/content/driver/" not in full:
			if "/levels/" in full: continue
			if "/content/tracks/" in full:
				add(base.get_basename(),"map","kn5",{"model":file},cover(folder,"preview"))
				continue
			if not folder:
				folder=low.trim_suffix(base)
				if folder.ends_with("lods/"): folder=folder.trim_suffix("lods/")
			ac[folder]=true
	if beam.size()+ac.size()+maps.size()>LIMIT:
		report.fail("Слишком много папок моделей.")
		return
	for folder in maps:
		var meta:=metadata(folder+"info.json")
		var photo:=cover(folder,"preview")
		if meta.get("previews") is Array and meta.previews.size() and meta.previews[0] is String:
			photo=lookup.get(folder+meta.previews[0].to_lower(),photo)
		var level_name:=text(meta.get("title",meta.get("name")),folder.trim_suffix("/").get_file())
		add(level_name,"map","level",{"folder":folder,"level":true},photo)
	for folder in beam:
		if not beam[folder].dae: continue
		var info:=metadata(folder+"info.json")
		var car:=text(info.get("Name",info.get("name")),folder.trim_suffix("/").get_file() if folder else title)
		var configs:Array=beam[folder].pcs
		if configs.is_empty(): configs.append("")
		# Reject before sorting stock variants or reading their metadata.
		if configs.size()>LIMIT-items.size():
			report.fail("В одном выборе допускается до %d позиций." % LIMIT)
			return
		# Preserve archive order except for readily recognisable stock variants.
		var first:=[]
		for pc in configs:
			var code:String=pc.get_file().get_basename().to_lower()
			if code in ["stock","standard","base"]: first.push_front(pc)
			elif code.begins_with("stock "): first.append(pc)
		for pc in first: configs.erase(pc)
		configs=first+configs
		for pc in configs:
			if report.error or task.cancelled(): return
			var stem:String=pc.get_file().get_basename()
			var spec:=metadata(folder+"info_"+stem+".json") if stem else {}
			var name:=car
			if configs.size()>1:
				var desc:=text(spec.get("Configuration"),stem)
				if pc in first and not desc.to_lower().contains(stem.to_lower()): desc=stem+" · "+desc
				name+=" · "+desc
			add(name,"car" if folder else guess(name),"dae",{"folder":folder,"pc":pc},cover(folder,stem))
	for folder in ac:
		if report.error or task.cancelled(): return
		var ui:=metadata(folder+"ui/ui_car.json")
		var name:=text(ui.get("name"),folder.trim_suffix("/").get_file() if folder else title)
		var skins:={}
		for key in lookup:
			if key.begins_with(folder+"skins/"):
				var skin:String=key.trim_prefix(folder+"skins/").get_slice("/",0)
				if skin and key.get_extension() in ["dds","png","jpg","jpeg"]: skins[skin]=true
		if skins.size()<2:
			var photo:=cover(folder+"skins/"+str(skins.keys()[0])+"/","preview") if skins else ""
			add(name,"car","kn5",{"folder":folder},photo if photo else cover(folder,"preview"))
		else:
			for skin in skins:
				if report.error or task.cancelled(): return
				var prefix:String=folder+"skins/"+skin+"/"
				var detail:=metadata(prefix+"ui_skin.json")
				add(name+" · "+text(detail.get("skinname"),skin),"car","kn5",{"folder":folder,"skin":prefix},cover(prefix,"preview"))
