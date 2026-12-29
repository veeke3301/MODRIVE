extends RefCounted
## Pure scene data. No TorqueScript, prefab scripts, remote assets or host paths.
const Pack=preload("res://mods/package_reader.gd")
const AXES:=Basis(Vector3.LEFT,Vector3.BACK,Vector3.UP)
var pack
var folder:String
var info:={}
var terrain:={}
var terrain_file:=""
var cache:=""
var side:=0
var step:=1.0
var height:=2048.0
var offset:=Vector3.ZERO
var layers:=[]
var materials:={}
var roads:=[]
var props:=[]
var spawns:=[]
var metadata_bytes:=0
var node_count:=0
var chunks:=0

static func xyz(v) -> Vector3:
	return AXES*Vector3(v[0],v[1],v[2])

static func positive(n,fallback:float,cap:float) -> float:
	if (n is float or n is int) and is_finite(n) and n>0 and n<=cap: return n
	return fallback

static func rotation(a) -> Basis:
	if not a is Array or a.size()!=9: return Basis.IDENTITY
	for v in a:
		if not (v is float or v is int) or not is_finite(v) or absf(v)>1.01: return Basis.IDENTITY
	var b:=Basis(Vector3(a[0],a[1],a[2]),Vector3(a[3],a[4],a[5]),Vector3(a[6],a[7],a[8]))
	if absf(b.determinant()-1)>.05: return Basis.IDENTITY
	return AXES*b.orthonormalized()*AXES.inverse()

func resolve(value) -> String:
	if not value is String: return ""
	var path:String=value.to_lower().replace("\\","/").trim_prefix("/").trim_prefix("./")
	if not Pack.Archive.safe_name(path): return ""
	if path.begins_with("levels/"):
		var prefix:=folder.find("levels/")
		path=folder.left(prefix)+path
	elif not path.begins_with(folder): path=folder+path
	if not path.begins_with(folder): return ""
	return pack.lookup.get(path,"")

func parse(text:String) -> Dictionary:
	var json:=JSON.new()
	if json.parse(text)!=OK or not json.data is Dictionary: return {}
	return json.data

func read_text(name:String) -> String:
	if not name: return ""
	var size:int=pack.byte_size(name)
	metadata_bytes+=size
	if metadata_bytes>mini(pack.job.budget/2,134217728):
		pack.report.fail("Недостаточно памяти для описания уровня · "+name)
		return ""
	return pack.bytes(name).get_string_from_utf8().trim_prefix("\ufeff")

func index_object(record:Dictionary) -> void:
	if record.get("hidden")==true: return
	var pos=record.get("position",[0,0,0])
	if not Pack.vector_ok(pos): return
	if not record.has("position"): record["position"]=pos
	match record.get("class"):
		"TerrainBlock":
			if not terrain: terrain=record
			else: pack.report.warn("Доступен первый блок рельефа.")
		"SpawnSphere","PlayerSpawnSphere":
			if spawns.size()<1024: spawns.append(record)
		"TSStatic":
			if props.size()>=mini(12000,pack.job.budget/8192):
				pack.report.fail("Превышен бюджет объектов карты.")
				return
			var file:=resolve(record.get("shapeName"))
			if file.get_extension().to_lower()=="dae": props.append([file,record])
			else: pack.report.warn("Часть окружения отсутствует или использует внешний формат.")
		"DecalRoad","MeshRoad":
			var nodes=record.get("nodes")
			if not nodes is Array or nodes.size()<2: return
			node_count+=nodes.size()
			if node_count+props.size()>mini(250000,pack.job.budget/2048):
				pack.report.fail("Недостаточно памяти для объектов уровня.")
				return
			var points:=PackedVector3Array()
			var widths:=PackedFloat32Array()
			var depths:=PackedFloat32Array()
			var ups:=PackedVector3Array()
			for n in nodes:
				if not n is Array or n.size()<4 or not Pack.vector_ok(n.slice(0,3)): return
				var width:=positive(n[3],0,512)
				if not width: return
				points.append(xyz(n))
				widths.append(width)
				depths.append(positive(n[4],.25,512) if n.size()>=5 else .25)
				var up:=xyz(n.slice(5,8)) if n.size()>=8 and Pack.vector_ok(n.slice(5,8)) else Vector3.UP
				ups.append(up.normalized() if up.length_squared()>.01 else Vector3.UP)
			roads.append({"points":points,"ups":ups,"depths":depths,"repeat":positive(record.get("textureLength"),10,10000),"widths":widths,"solid":record["class"]=="MeshRoad",
				"mat":str(record.get("topMaterial",record.get("material",record.get("Material","")))).left(160)})

func index_materials(file:String) -> void:
	var doc:=parse(read_text(file))
	for k in doc:
		var rec=doc[k]
		if not rec is Dictionary: continue
		for field in ["internalName","name","mapTo"]:
			if rec.get(field) is String and not materials.has(rec[field].to_lower()): materials[rec[field].to_lower()]=rec
		materials[k.to_lower()]=rec

# Only read quoted image names from old material data. Never evaluate .cs.
func legacy_roads(file:String) -> void:
	var start:=RegEx.create_from_string("(?i)^\\s*(?:singleton|new)\\s+Material\\s*\\(\\s*([a-z0-9_-]+)\\s*\\)")
	var value:=RegEx.create_from_string('(?i)^\\s*diffuseMap\\[0\\]\\s*=\\s*"([^"]+)"\\s*;')
	var key:=""
	for line in read_text(file).split("\n",false):
		if line.length()>2048: continue
		var m:=start.search(line)
		if m: key=m.get_string(1).to_lower()
		elif "}" in line: key=""
		elif key:
			var v:=value.search(line)
			if v and not materials.has(key): materials[key]={"diffuseMap":v.get_string(1)}

func read(source,dir:String,staging:bool) -> bool:
	pack=source
	folder=pack.choice.folder
	info=parse(read_text(resolve("info.json")))
	var first:=""
	var files:=[]
	for name in pack.names:
		var low:String=name.to_lower()
		if not low.begins_with(folder): continue
		if low.ends_with(".ter") and (not first or low.get_file()=="theterrain.ter"): first=name
		if low.ends_with("items.level.json"): files.append(name)
		if low.ends_with("/materials.cs"): legacy_roads(name)
		if low.ends_with("materials.json"): index_materials(name)
		if pack.report.error or pack.job.cancelled(): return false
	if not files and resolve("main.level.json"):
		var todo:=[parse(read_text(resolve("main.level.json")))]
		var visited:=0
		while todo:
			var rec=todo.pop_back()
			visited+=1
			if visited>100000 or pack.report.error or pack.job.cancelled(): return false
			if not rec is Dictionary: continue
			index_object(rec)
			if rec.get("childs") is Array: todo.append_array(rec.childs)
	for i in files.size():
		pack.job.step("Объекты карты · %d / %d"%[i+1,files.size()],45+int(10*i/files.size()))
		var text:=read_text(files[i])
		if pack.report.error: return false
		for line in text.split("\n",false):
			if pack.job.cancelled() or pack.report.error: return false
			index_object(parse(line))
			if props.size()+node_count>mini(250000,pack.job.budget/2048):
				return pack.report.fail("Слишком много объектов для доступной памяти.")
	terrain_file=resolve(terrain.get("terrainFile"))
	if not terrain_file: terrain_file=first
	if not terrain_file:
		return pack.report.fail("Карта BeamNG.drive · не найден поддерживаемый рельеф TER.")
	var size:int=pack.byte_size(terrain_file)
	var final_path:String=dir.path_join(pack.manifest.id+".terrain")
	cache=dir.path_join(".terrain-working") if staging else final_path
	if staging or not FileAccess.file_exists(cache) or FileAccess.get_size(cache)!=size:
		var dst:=DirAccess.open(dir)
		if not dst or not pack.job.fits_disk(dst.get_space_left(),size):
			return pack.report.fail("Мало места для рельефа.")
		var temp:=dir.path_join(".terrain-working")
		var out:=FileAccess.open(temp,FileAccess.WRITE)
		if not out: return pack.report.fail("Не удалось создать кэш рельефа.")
		pack.zip.read(terrain_file,size,out)
		out.flush()
		var ok:=out.get_error()==OK and out.get_length()==size
		out.close()
		if not ok or pack.report.error or pack.job.cancelled():
			DirAccess.remove_absolute(temp)
			return false
		if not staging and DirAccess.rename_absolute(temp,cache)!=OK:
			return pack.report.fail("Не удалось сохранить рельеф.")
	var f:=FileAccess.open(cache,FileAccess.READ)
	if not f or size<9: return pack.report.fail("Пустой файл рельефа.")
	var version:=f.get_8()
	side=f.get_32()
	if version<7 or version>9 or side<2 or side>65536 or side*side*3+9>size:
		return pack.report.fail("Неподдерживаемая версия или повреждённая сетка TER · "+terrain_file)
	var meta:=parse(read_text(pack.lookup.get(terrain_file.to_lower().get_basename()+".terrain.json","")))
	step=positive(terrain.get("squareSize",meta.get("squareSize")),1,1000)
	height=positive(terrain.get("maxHeight",meta.get("maxHeight")),2048,50000)
	offset=xyz(terrain.position) if terrain.has("position") else Vector3(side*step*.5,0,-side*step*.5)
	if side*step>150000: return pack.report.fail("Размер уровня выходит за диапазон координат физики.")
	var table:=5+3*side*side
	if version==8 and size>=5+7*side*side+4: table+=4*side*side
	f.seek(table)
	var count:=f.get_32()
	if count<=254:
		for i in count:
			if f.get_position()>=size: break
			var n:=f.get_8()
			if f.get_position()+n>size: break
			layers.append(f.get_buffer(n).get_string_from_utf8())
	if meta.get("materials") is Array and (not layers or layers.size()!=count):
		layers.clear()
		for value in meta.materials:
			if value is String and layers.size()<254: layers.append(value)
	if not layers: pack.report.warn("Имена слоёв TER не определены.")
	pack.job.step("Рельеф %d × %d м"%[side*step,side*step],82)
	return not pack.report.error
