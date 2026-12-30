extends RefCounted
## Pure scene data. No TorqueScript, prefab scripts, remote assets or host paths.
const ModelFile=preload("res://mods/model_file.gd")
const SCENE_CHUNK:=256*1024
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
var terrain_materials:={}
var roads:=[]
var props:=[]
var forest:=preload("res://mods/level_forest.gd").new()
var spawns:=[]
var metadata_bytes:=0
var node_count:=0
var chunks:=0
var skipped:={}
var records:=0
var prefab_stack:={}
var persistent_ids:={}
var legacy=preload("res://mods/legacy_materials.gd").new()

static func xyz(v) -> Vector3:
	return AXES*Vector3(v[0],v[1],v[2])

static func positive(n,fallback:float,cap:float) -> float:
	# Older exporters serialize editor fields such as squareSize and
	# maxHeight as decimal strings. Accept only bounded, complete literals.
	if n is String and n.length()<=48 and n.strip_edges().is_valid_float():
		n=n.strip_edges().to_float()
	if (n is float or n is int) and is_finite(n) and n>0 and n<=cap: return n
	return fallback

static func rotation(a) -> Basis:
	if not a is Array or a.size()!=9: return Basis.IDENTITY
	for v in a:
		if not (v is float or v is int) or not is_finite(v) or absf(v)>1.01: return Basis.IDENTITY
	var b:=Basis(Vector3(a[0],a[1],a[2]),Vector3(a[3],a[4],a[5]),Vector3(a[6],a[7],a[8]))
	if absf(b.determinant()-1)>.05: return Basis.IDENTITY
	return AXES*b.orthonormalized()*AXES.inverse()

func resolve(value,base:="") -> String:
	if not value is String: return ""
	var path:String=value.to_lower().replace("\\","/").trim_prefix("/").trim_prefix("./")
	if not Pack.Archive.safe_name(path): return ""
	var marker:=("/"+folder).find("/levels/")
	if marker<0:
		# A stripped ZIP can start at the level root, possibly under an
		# arbitrary packaging directory. Only the selected root may supply
		# the part after /levels/<id>/, never an adjacent archive folder.
		if not pack.choice.get("root_level",false): return ""
		if path.begins_with("levels/"):
			var end:=path.find("/",7)
			if end<0: return ""
			return pack.lookup.get(folder+path.substr(end+1),"")
		if base and base.to_lower().begins_with(folder):
			var relative:=base.to_lower()+"/"+path
			if Pack.Archive.safe_name(relative) and pack.lookup.has(relative): return pack.lookup[relative]
		if folder and path.begins_with(folder) and pack.lookup.has(path): return pack.lookup[path]
		return pack.lookup.get(folder+path,"")
	var prefix:=folder.left(marker)
	# Never dereference host paths or other levels. Root-level shared assets must
	# be present in the selected archive's allowlisted lookup.
	if path.begins_with("levels/"):
		path=prefix+path
		if not path.begins_with(folder): return ""
	elif path.begins_with("art/") or path.begins_with("assets/"):
		var local:String=pack.lookup.get(folder+path,"")
		if local: return local
		path=prefix+path
	elif not path.begins_with(folder) and not path.begins_with(prefix+"art/") and not path.begins_with(prefix+"assets/"):
		if base and Pack.Archive.safe_name(base.to_lower()+"/"+path):
			var rel:=base.to_lower()+"/"+path
			if rel.begins_with(folder) and pack.lookup.has(rel): return pack.lookup[rel]
		path=folder+path
	if not path.begins_with(folder) and not path.begins_with(prefix+"art/") and not path.begins_with(prefix+"assets/"): return ""
	return pack.lookup.get(path,"")

func resolve_shape(value,base:="") -> String:
	if not value is String or value.get_extension().to_lower() not in ["dae","cdae"]: return ""
	var path:=resolve(value,base)
	if path: return path
	var alt:=".dae" if value.get_extension().to_lower()=="cdae" else ".cdae"
	return resolve(value.get_basename()+alt,base)

func parse(text:String) -> Dictionary:
	var json:=JSON.new()
	if json.parse(text)!=OK or not json.data is Dictionary: return {}
	return json.data

func reserve_metadata(name:String,size:int) -> bool:
	metadata_bytes+=size
	if metadata_bytes>mini(pack.job.budget/2,134217728):
		return pack.report.fail("Недостаточно памяти для описания уровня · "+name)
	return true

func read_text(name:String) -> String:
	if not name or not reserve_metadata(name,pack.byte_size(name)): return ""
	return pack.bytes(name).get_string_from_utf8().trim_prefix("\ufeff")

static func vector_ok(v) -> bool:
	if not v is Array or v.size()!=3: return false
	for n in v:
		if not (n is float or n is int) or not is_finite(n) or absf(n)>150000: return false
	return true

static func enabled(value) -> bool:
	if value is bool: return value
	if value is int or value is float: return value==1
	return value is String and value.to_lower() in ["1","true"]

func skipped_object(reason:String) -> void:
	skipped[reason]=int(skipped.get(reason,0))+1

func object_limit() -> int:
	# User diagnostics may loosen the count. Per-record RAM checks stay in
	# effect regardless of the override, including on restored packages.
	var requested:=int(pack.job.limits.get("objects",0))
	return mini(requested,1000000) if requested>0 else 200000

func reserve_prop() -> bool:
	var count:=props.size()
	var limit:=object_limit()
	if count>=limit:
		return pack.report.fail("Объекты TSStatic · нужно не менее %d, предел %d."%[count+1,limit])
	if count>=pack.job.budget/2048 or (count%4096==0 and not pack.job.headroom(8*1048576)):
		return pack.report.fail("Недостаточно памяти для объектов TSStatic · размещено %d."%count)
	return true

func index_object(record:Dictionary,source:="",pose:=Transform3D.IDENTITY) -> void:
	if enabled(record.get("hidden",false)): return
	var clazz:String=str(record.get("class","")).to_lower()
	if clazz in ["","simgroup","simset","missiongroup"]: return
	var pos=record.get("position",[0,0,0])
	if not vector_ok(pos):
		skipped_object("Некорректная позиция · "+clazz.left(50))
		return
	if clazz!="terrainblock": record["position"]=pos
	var pid=record.get("persistentId")
	if pose==Transform3D.IDENTITY and not prefab_stack and pid is String and pid and pid.length()<=128 and pid!="00000000-0000-0000-0000-000000000000":
		if persistent_ids.has(pid): return
		persistent_ids[pid]=true
	match clazz:
		"terrainblock":
			if prefab_stack: return
			if not terrain: terrain=record
			else: skipped_object("Дополнительные блоки рельефа")
		"spawnsphere","playerspawnsphere":
			if spawns.size()<1024:
				if pose!=Transform3D.IDENTITY:
					var at:=AXES.inverse()*(pose*xyz(pos))
					record["position"]=[at.x,at.y,at.z]
					var rot:=AXES.inverse()*pose.basis.orthonormalized()*rotation(record.get("rotationMatrix"))*AXES
					record["rotationMatrix"]=[rot.x.x,rot.x.y,rot.x.z,rot.y.x,rot.y.y,rot.y.z,rot.z.x,rot.z.y,rot.z.z]
				spawns.append(record)
		"forest":
			if not prefab_stack: forest.enabled=true
		"tsforestitemdata":
			forest.define(self,record,source)
		"tsstatic":
			var file:=resolve_shape(record.get("shapeName"),source.get_base_dir())
			if file:
				var scale=record.get("scale",[1,1,1])
				if not Pack.vector_ok(scale):
					skipped_object("Некорректный масштаб TSStatic")
					return
				var s:=Vector3(scale[0],scale[2],scale[1])
				var at:=pose*Transform3D(rotation(record.get("rotationMatrix")).scaled_local(s),xyz(pos))
				if not at.is_finite() or absf(at.basis.determinant())<.000001 or at.basis.get_scale().abs().length()>500:
					skipped_object("Некорректный transform TSStatic")
					return
				if not reserve_prop(): return
				# Retain only placement data, never the source JSON or its child tree.
				props.append([file,{"_modrive_pose":at,"position":pos,
					"collisionType":str(record.get("collisionType","Collision Mesh")).left(64),
					"isRenderEnabled":enabled(record.get("isRenderEnabled",true))}])
			elif record.get("shapeName") is String and resolve(record.shapeName+".link",source.get_base_dir()):
				skipped_object("Внешний .link · TSStatic")
			else: skipped_object("Нет локального DAE · TSStatic")
		"prefab":
			if str(record.get("loadMode","Automatic")).to_lower()=="manual": return
			var file:=resolve(record.get("filename"),source.get_base_dir())
			if not file or file.get_extension().to_lower()!="json" or enabled(record.get("useGlobalTranslation",false)):
				skipped_object("Prefab без поддерживаемого JSON")
				return
			if prefab_stack.has(file) or prefab_stack.size()>=16:
				skipped_object("Зацикленная/глубокая ссылка Prefab")
				return
			var scale=record.get("scale",[1,1,1])
			if not Pack.vector_ok(scale): return
			var s:=Vector3(scale[0],scale[2],scale[1])
			if s.abs().length()>500 or absf(s.x*s.y*s.z)<.000001: return
			var at:=pose*Transform3D(rotation(record.get("rotationMatrix")).scaled_local(s),xyz(pos))
			if not at.is_finite() or at.basis.get_scale().abs().length()>500: return
			prefab_stack[file]=true
			index_scene(file,at)
			prefab_stack.erase(file)
		"decalroad","meshroad":
			index_road(record,clazz=="meshroad",pose)
		_:
			# Report classes that affect the visible/drivable world; gameplay-only
			# waypoints/triggers are intentionally not run or interpreted.
			if clazz in ["groundcover","waterblock","waterplane","river","pointlight","spotlight","prefabv2","beamngvehicle"]:
				skipped_object("Неподдерживаемый класс · "+clazz)

func index_road(record:Dictionary,solid:bool,pose:Transform3D) -> void:
	var nodes=record.get("nodes")
	if not nodes is Array or nodes.size()<2:
		skipped_object("Некорректные узлы дороги")
		return
	if node_count+nodes.size()+props.size()>mini(2000000,pack.job.budget/256):
		pack.report.fail("Недостаточно памяти для объектов уровня.")
		return
	var points:=PackedVector3Array()
	var widths:=PackedFloat32Array()
	var depths:=PackedFloat32Array()
	var ups:=PackedVector3Array()
	var scale:=pose.basis.get_scale().abs()
	var road_scale:=scale.x
	if not scale.is_equal_approx(Vector3.ONE*road_scale):
		skipped_object("Дорога внутри неравномерно масштабированного Prefab")
		return
	for n in nodes:
		if not n is Array or n.size()<4 or not vector_ok(n.slice(0,3)):
			skipped_object("Некорректные узлы дороги")
			return
		var width:=positive(n[3],0,512)*road_scale
		if not width or width>512:
			skipped_object("Некорректная ширина дороги")
			return
		var point:=pose*xyz(n)
		var depth:=(positive(n[4],.25,512) if solid and n.size()>=5 else .25)*road_scale
		var up:=xyz(n.slice(5,8)) if solid and n.size()>=8 and Pack.vector_ok(n.slice(5,8)) else Vector3.UP
		up=pose.basis*up
		up=up.normalized() if up.length_squared()>.01 else Vector3.UP
		if not points.is_empty() and (points[-1].distance_squared_to(point)<.0001 or (not solid and points[-1].slide(Vector3.UP).distance_squared_to(point.slide(Vector3.UP))<.0001)):
			# Repeated positions are not a span. Preserve the final width/normal.
			points[-1]=point
			widths[-1]=width
			depths[-1]=depth
			ups[-1]=up
			continue
		points.append(point)
		widths.append(width)
		depths.append(depth)
		ups.append(up)
	if points.size()<2:
		skipped_object("Дорога без длины")
		return
	var mat:=str(record.get("topMaterial",record.get("material",record.get("Material","")))).left(160)
	var subdiv=record.get("widthSubdivisions",0)
	var priority=record.get("renderPriority",0)
	var bias=record.get("decalBias",0)
	node_count+=nodes.size()
	roads.append({"points":points,"ups":ups,"depths":depths,"repeat":positive(record.get("textureLength"),10,10000),"widths":widths,"solid":solid,
		"mat":mat,"side_mat":str(record.get("sideMaterial",mat)).left(160),"bottom_mat":str(record.get("bottomMaterial",mat)).left(160),
		"subdivisions":clampi(int(subdiv),0,16) if (subdiv is int or subdiv is float) and is_finite(subdiv) else 0,
		"priority":clampi(int(priority),-64,64) if (priority is int or priority is float) and is_finite(priority) else 0,
		"bias":clampf(float(bias),0,.1) if (bias is float or bias is int) and is_finite(bias) else 0.0,
		"render":enabled(record.get("isRenderEnabled",true)),
		"over_objects":enabled(record.get("overObjects",false)),"order":roads.size(),"break_angle":positive(record.get("breakAngle"),3,90)})

func index_tree(initial,source:String,pose:Transform3D) -> void:
	var todo:=[initial]
	var limit:=mini(maxi(250000,object_limit()),pack.job.budget/512)
	while todo:
		if pack.report.error or pack.job.cancelled(): return
		var rec=todo.pop_back()
		records+=1
		if records>limit:
			pack.report.fail("Записи объектов уровня · нужно не менее %d, предел %d с учётом памяти."%[records,limit])
			return
		if rec is Array:
			if todo.size()+rec.size()>100000:
				pack.report.fail("Слишком много объектов в группе уровня.")
				return
			for i in range(rec.size()-1,-1,-1): todo.append(rec[i])
		elif rec is Dictionary:
			if enabled(rec.get("hidden",false)): continue
			index_object(rec,source,pose)
			var children=rec.get("childs",rec.get("children",[]))
			if children is Array:
				if todo.size()+children.size()>100000:
					pack.report.fail("Слишком много объектов в группе уровня.")
					return
				for i in range(children.size()-1,-1,-1): todo.append(children[i])

func index_scene(file:String,pose:=Transform3D.IDENTITY) -> void:
	var size:int=pack.byte_size(file)
	if not size or not reserve_metadata(file,size): return
	if size<=SCENE_CHUNK:
		index_lines(file,pose,size)
		return
	# CRC is checked before any record enters the scene. Each nested prefab
	# owns a separate scratch file under the private package directory.
	var source:=ModelFile.new()
	if source.open(pack,file): index_lines(file,pose,size,source)
	source.close()

func index_lines(file:String,pose:Transform3D,size:int,source:ModelFile=null) -> void:
	var line_number:=0
	var offset:=0
	var pending:=PackedByteArray()
	var first:=true
	var limit:=mini(8*1048576,pack.job.budget/16)
	var json:=JSON.new()
	while offset<size:
		if pack.job.cancelled() or pack.report.error: return
		var end:=mini(offset+SCENE_CHUNK,size)
		var block:PackedByteArray=source.slice(offset,end) if source else pack.bytes(file)
		if pack.report.error or not block: return
		offset=end
		var start:=0
		while start<block.size():
			if pack.job.cancelled() or pack.report.error: return
			var stop:=block.find(10,start)
			var last:=stop<0
			if last: stop=block.size()
			if pending.size()+stop-start>limit:
				pack.report.fail("Слишком большая запись JSON · "+file.get_file()+":"+str(line_number+1))
				return
			# Join bytes before decoding so a UTF-8 code point may span chunks.
			pending.append_array(block.slice(start,stop))
			start=stop+1
			if last and offset<size: break
			line_number+=1
			var line:=pending.get_string_from_utf8().strip_edges()
			pending=PackedByteArray()
			if line_number==1: line=line.trim_prefix("\ufeff").strip_edges()
			if not line: continue
			# Native items are NDJSON. Legacy scenes and prefabs can be a
			# single formatted group or array, bounded as one JSON document.
			if first and (line.begins_with("[") or (line.begins_with("{") and (line.ends_with("{") or line.ends_with(",") or line.ends_with("[")))):
				if size>limit:
					pack.report.fail("Слишком большой цельный документ JSON · "+file.get_file())
					return
				var raw:PackedByteArray=source.slice(0,size) if source else block
				if pack.report.error: return
				if json.parse(raw.get_string_from_utf8().trim_prefix("\ufeff"))==OK:
					index_tree(json.data,file,pose)
					return
			first=false
			if json.parse(line)!=OK or not json.data is Dictionary:
				if not skipped.has("Строки некорректного JSON"):
					pack.report.warn("JSON · "+file.get_file()+":"+str(line_number)+" · "+json.get_error_message().left(100))
				skipped_object("Строки некорректного JSON")
				continue
			index_tree(json.data,file,pose)

func index_materials(file:String) -> void:
	var doc:=parse(read_text(file))
	for k in doc:
		var rec=doc[k]
		if not rec is Dictionary: continue
		rec["_modrive_base"]=file.get_base_dir()
		# Terrain layers refer to TerrainMaterial.internalName, while TSStatic
		# and road materials can independently use the same name or mapTo.
		var target:=terrain_materials if str(rec.get("class","")).to_lower()=="terrainmaterial" else materials
		for field in ["internalName","name","mapTo"]:
			if rec.get(field) is String and rec[field]: target[rec[field].to_lower()]=rec
		target[k.to_lower()]=rec

# Literal-only legacy parser. Never evaluate .cs.
func legacy_roads(file:String) -> void:
	materials.merge(legacy.read_level(pack,file),false)

func terrain_metadata() -> Dictionary:
	# Some levels put the descriptor beside info.json and store the TER
	# under art/terrains. Require an exact virtual path for a moved descriptor.
	var adjacent:=terrain_file.to_lower().get_basename()+".terrain.json"
	var root:=folder+adjacent.get_file()
	for path in [adjacent] if adjacent==root else [adjacent,root]:
		var name:String=pack.lookup.get(path,"")
		if not name: continue
		var meta:=parse(read_text(name))
		if meta.has("datafile") or path!=adjacent:
			if resolve(meta.get("datafile"),name.get_base_dir())!=terrain_file: continue
		if meta.has("size") and positive(meta["size"],0,65536)!=side: continue
		return meta
	return {}

func read(source,dir:String,staging:bool,collect_forest:=true) -> bool:
	pack=source
	folder=pack.choice.folder
	info=parse(read_text(resolve("info.json")))
	var first:=""
	var old_materials:=[]
	var terrains:=[]
	var files:=[]
	for name in pack.names:
		var low:String=name.to_lower()
		if low.begins_with(folder):
			if low.ends_with(".ter"):
				terrains.append(name)
				if low.get_file()=="theterrain.ter": first=name
			if low.get_file()=="items.level.json": files.append(name)
		# pack.names contains only the selected level and explicit shared assets.
		if low.get_file()=="materials.cs": old_materials.append(name)
		if low.ends_with("materials.json"): index_materials(name)
		if pack.report.error or pack.job.cancelled(): return false
	for file in old_materials:
		legacy_roads(file)
		if pack.report.error or pack.job.cancelled(): return false
	if not files:
		var main:=resolve("main.level.json")
		if main: files.append(main)
		else:
			# Only read scene records identified by the archive inventory, within
			# the selected root. Do not treat other JSON assets as scene graphs.
			for relative in pack.choice.get("scenes",[]):
				if not relative is String or not relative.ends_with(".json"): continue
				var scene:String=pack.lookup.get(folder+relative,"")
				if scene and scene not in files: files.append(scene)
	if files:
		files.sort()
		for i in files.size():
			pack.job.step("Объекты карты · %d / %d"%[i+1,files.size()],45+int(10*i/files.size()))
			index_scene(files[i])
			if pack.report.error or pack.job.cancelled(): return false
	if pack.report.error or pack.job.cancelled(): return false
	for reason in skipped:
		pack.report.omitted("%s: %d"%[reason,skipped[reason]])
	if terrain.get("terrainFile") is String and terrain.terrainFile:
		terrain_file=resolve(terrain.terrainFile)
		if not terrain_file:
			return pack.report.fail("Карта BeamNG.drive · недоступен TerrainBlock: "+str(terrain.terrainFile).left(200))
	elif first: terrain_file=first
	elif terrains.size()==1: terrain_file=terrains[0]
	else:
		return pack.report.fail("Карта BeamNG.drive · не найден однозначный поддерживаемый рельеф TER.")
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
	var meta:=terrain_metadata()
	step=positive(terrain.get("squareSize"),positive(meta.get("squareSize"),1,1000),1000)
	height=positive(terrain.get("maxHeight"),positive(meta.get("maxHeight"),2048,50000),50000)
	if terrain.has("position"): offset=xyz(terrain.position)
	else: offset=Vector3(side*step*.5,0,-side*step*.5)
	if side*step>150000: return pack.report.fail("Размер уровня выходит за диапазон координат физики.")
	if not rotation(terrain.get("rotationMatrix")).is_equal_approx(Basis.IDENTITY):
		return pack.report.fail("Повернутый TerrainBlock не поддерживается без преобразования всей сетки.")
	var table:=5+3*side*side
	# v8's older layer texture map uses 4 extra bytes per sample; v9 does not.
	if version==8 and size>=5+7*side*side+4: table+=4*side*side
	if table+4>size: return pack.report.fail("Повреждена таблица материалов TER.")
	f.seek(table)
	var count:=f.get_32()
	if count<=255:
		for i in count:
			if f.get_position()>=size: break
			var n:=f.get_8()
			if not n or f.get_position()+n>size: break
			layers.append(f.get_buffer(n).get_string_from_utf8())
	if layers.size()!=count or not layers:
		if meta.get("materials") is Array:
			layers.clear()
			for value in meta.materials:
				if value is String and value and layers.size()<255: layers.append(value)
			if layers: pack.report.warn("Имена слоёв TER восстановлены из .terrain.json.")
		if layers.size()!=count: pack.report.warn("Неполная таблица материалов TER.")
	if not layers: pack.report.warn("Имена слоёв TER не определены.")
	if collect_forest and not forest.read(self): return false
	pack.job.step("Рельеф %d × %d м"%[side*step,side*step],82)
	return not pack.report.error
