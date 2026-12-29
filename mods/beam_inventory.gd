extends RefCounted
## BeamNG package boundaries, shared by review and direct package opening.
## All keys are relative, lower-case paths into a validated ZIP index.
const NONE:="/" # Not a valid archive key. An empty folder means the ZIP root.
const SCENE_CLASSES:=["terrainblock","tsstatic","forest","decalroad","meshroad","prefab"]
const LEVEL_FILES:=["items.level.json","main.level.json"]
var maps:={}
var vehicles:={}
var loose:={}
var zip
var lookup:Dictionary
var task
var report
var _metadata_left:=8*1048576
var _probes_left:=256
var _probe_bytes:=4*1048576
var _standard_scenes:={}
var _shared:={}
var _children:={}

static func ignored(low:String) -> bool:
	return low.ends_with("/") or "/__macosx/" in ("/"+low) or low.get_file().begins_with("._")

static func folder_of(low:String,marker:String) -> String:
	var full:="/"+low
	var i:=full.find(marker)
	if i<0: return ""
	var end:=full.find("/",i+marker.length())
	return low.left(end) if end>0 else ""

static func directory(low:String) -> String:
	return low.left(low.length()-low.get_file().length())

static func owner(low:String,folders:Dictionary) -> String:
	if folders.is_empty(): return NONE
	var parent:=low.get_base_dir()
	while parent:
		if folders.has(parent+"/"): return parent+"/"
		parent=parent.get_base_dir()
	return "" if folders.has("") else NONE

static func flat_folder(low:String) -> String:
	var folder:=directory(low)
	if low.get_file()=="items.level.json":
		var marker:=("/"+folder).find("/main/")
		if marker>=0: return folder.left(marker)
	elif low.ends_with(".ter"):
		for suffix in ["art/terrains/","art/terrain/","terrains/","terrain/"]:
			if ("/"+folder).ends_with("/"+suffix): return folder.trim_suffix(suffix)
	elif low.get_extension() in ["pc","jbeam"]:
		for suffix in ["parts/","configs/","configurations/","jbeam/"]:
			if ("/"+folder).ends_with("/"+suffix): return folder.trim_suffix(suffix)
	return folder

func setup(archive,index:Dictionary,job,diag) -> void:
	zip=archive
	lookup=index
	task=job
	report=diag

# Some info.json exports include comments. Keep quoted text such as URLs intact.
static func strip_comments(raw:String) -> String:
	var pieces:=PackedStringArray()
	var quoted:=false
	var start:=0
	var i:=0
	while i<raw.length():
		if quoted and raw[i]=="\\":
			i+=2
			continue
		if raw[i]=='"': quoted=not quoted
		elif not quoted and raw[i]=="/" and i+1<raw.length() and raw[i+1] in ["/","*"]:
			pieces.append(raw.substr(start,i-start))
			if raw[i+1]=="/":
				i=raw.find("\n",i+2)
				if i<0: return " ".join(pieces)
			else:
				i=raw.find("*/",i+2)
				if i<0: return ""
				i+=2
			start=i
			continue
		i+=1
	pieces.append(raw.substr(start))
	return " ".join(pieces)

func metadata(key:String) -> Dictionary:
	var file:String=lookup.get(key.to_lower(),"")
	if not file: return {}
	var cost:=maxi(zip.entries[file].size,zip.entries[file].bytes)
	if cost>mini(262144,_metadata_left):
		report.warn("Превышен бюджет описания · "+file.left(120))
		return {}
	_metadata_left-=cost
	var raw:String=zip.read(file,262144).get_string_from_utf8().trim_prefix("\ufeff")
	var json:=JSON.new()
	if json.parse(raw)!=OK:
		if not key.get_file().to_lower().begins_with("info") or json.parse(strip_comments(raw))!=OK: return {}
	return json.data if json.data is Dictionary else {}

func _register_level(folder:String,canonical:bool) -> void:
	if maps.has(folder): return
	var choice:={"folder":folder,"level":true}
	if not canonical:
		choice["root_level"]=true
	maps[folder]=choice
	var marker:=("/"+folder).find("/levels/")
	var wrapper:=folder.left(marker) if marker>=0 else folder
	for group in ["art/","assets/"]: _shared[wrapper+group]=true

func world_asset(low:String) -> bool:
	var level:=folder_of(low,"/levels/")
	if level: return maps.has(level) or low.get_extension()!="glb"
	if folder_of(low,"/vehicles/") or "/content/" in ("/"+low): return false
	return owner(low,maps)!=NONE or owner(low,_shared)!=NONE

# Match the scene loader's object/group grammar, not arbitrary strings in notes.
static func scene_tree(value,depth:=0) -> bool:
	if depth>32: return false
	if value is Dictionary:
		var kind=value.get("class")
		if kind is String and kind.to_lower() in SCENE_CLASSES: return true
		value=value.get("childs",value.get("children"))
	if value is Array:
		for child in value:
			if scene_tree(child,depth+1): return true
	return false

func _probe_scene(low:String) -> void:
	var folder:=folder_of(low,"/levels/")
	var canonical:=not folder.is_empty()
	if not canonical:
		folder=owner(low,maps)
		if folder==NONE: folder=directory(low)
	if _standard_scenes.has(folder): return
	var file:String=lookup[low]
	var cost:=maxi(zip.entries[file].size,zip.entries[file].bytes)
	if _probes_left<=0 or cost>mini(_probe_bytes,262144):
		report.warn("Не все дополнительные JSON проверены при поиске сцен.")
		return
	_probes_left-=1
	_probe_bytes-=cost
	var raw:String=zip.read(file,262144).get_string_from_utf8().trim_prefix("\ufeff")
	if not '"class"' in raw: return
	var json:=JSON.new()
	var found:=false
	if json.parse(raw)==OK:
		found=scene_tree(json.data)
	else:
		for line in raw.split("\n",false):
			if task.cancelled(): return
			if '"class"' in line and json.parse(line)==OK and scene_tree(json.data):
				found=true
				break
	if not found: return
	_register_level(folder,canonical)
	if not maps[folder].has("scenes"): maps[folder]["scenes"]=[]
	maps[folder].scenes.append(low.trim_prefix(folder))

# A stripped package may contain another package in a subdirectory. Save
# just the immediate child roots so reloads never need to classify again.
func _separate_roots(reserved:Dictionary,candidates:Dictionary) -> void:
	var roots:=reserved.duplicate()
	roots.merge(maps)
	roots.merge(candidates)
	roots.merge(loose)
	for child in roots:
		if not child: continue
		var parent:=owner(child.trim_suffix("/"),roots)
		if parent==NONE: continue
		if not _children.has(parent): _children[parent]={}
		_children[parent][child]=true
	for folder in maps:
		if _children.has(folder): maps[folder]["exclude"]=_children[folder]

func model_choice(folder:String,pc:="") -> Dictionary:
	var selection:={"folder":folder,"format":"dae","pc":pc}
	if _children.has(folder): selection["exclude"]=_children[folder]
	return selection

func index(reserved:Dictionary={}) -> void:
	var probes:=[]
	var sources:=[]
	var roots:={}
	for low in lookup:
		if task.cancelled() or report.error: return
		if ignored(low) or owner(low,reserved)!=NONE: continue
		var ext:String=low.get_extension()
		if ext not in ["ter","json","dae","cdae","pc","jbeam"]: continue
		var base:String=low.get_file()
		var level:=folder_of(low,"/levels/")
		if base in LEVEL_FILES or ext=="ter" or (level and (low==level+"info.json" or ext in ["dae","cdae"])):
			var folder:String=level if level else flat_folder(low)
			_register_level(folder,not level.is_empty())
			if base in LEVEL_FILES: _standard_scenes[folder]=true
			continue
		if ext=="cdae": continue
		var vehicle:=folder_of(low,"/vehicles/")
		if not level and ("/content/cars/" in ("/"+low) or "/content/tracks/" in ("/"+low)): continue
		if ext=="json":
			if not level and (vehicle or "/mod_info/" in ("/"+low)): continue
			if base in ["mod.json","info.json"] or base.begins_with("info_") or base.ends_with("materials.json") or base.ends_with(".terrain.json") or base.ends_with(".sfxblend2d.json"): continue
			probes.append(low)
		elif not level and not vehicle.ends_with("vehicles/common/"):
			sources.append(low)
			if not vehicle and ext in ["pc","jbeam"]: roots[flat_folder(low)]=true
	for low in probes:
		if task.cancelled() or report.error: return
		_probe_scene(low)
	var candidates:={}
	for low in sources:
		if task.cancelled() or report.error: return
		if world_asset(low): continue
		var folder:=folder_of(low,"/vehicles/")
		if not folder:
			folder=owner(low,roots)
			if folder==NONE:
				if low.ends_with(".dae"): loose[directory(low)]=true
				continue
		if not candidates.has(folder): candidates[folder]={"pcs":[],"dae":false,"jbeam":false}
		match low.get_extension():
			"pc": candidates[folder].pcs.append(lookup[low])
			"jbeam": candidates[folder].jbeam=true
			"dae": candidates[folder].dae=true
	for folder in candidates:
		if task.cancelled() or report.error: return
		var group:Dictionary=candidates[folder]
		if not group.dae:
			report.warn("Дополнение автомобиля без собственной модели DAE · "+folder)
			continue
		var info:=metadata(folder+"info.json")
		var kind:=str(info.get("Type",info.get("type",""))).strip_edges().to_lower()
		if kind in ["prop","trailer"]:
			report.warn("Объект без самостоятельного управления · "+folder)
			continue
		if maps and not kind and not group.pcs and not group.jbeam:
			report.warn("Геометрия без описания машины в архиве карты · "+folder)
			continue
		group["info"]=info
		vehicles[folder]=group
	if loose and (maps or vehicles or candidates):
		report.warn("DAE без привязки к уровню или автомобилю · "+str(loose.size())+" папок.")
		loose.clear()
	_separate_roots(reserved,candidates)
