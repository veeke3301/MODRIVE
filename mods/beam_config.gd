extends RefCounted
## Only declarative data. Never load a BeamNG script or resolve a filesystem URI.
const MaterialFields=preload("res://mods/material_converter.gd")
var vehicle:=preload("res://mods/beam_vehicle.gd").new()
var pack
var report
var builder
var selected:={}
var declared:={}
var keep:={}
var transforms:={}
var observed:={}
var found_parts:={}
var parts:={}
var resolved_types:={}
var known_slots:={}
var active_graph:=false
var paints:={}
var by_file:={}
var patterns:RegEx
var skip_count:=0
var remaining:=0

func parse(file:String) -> Dictionary:
	var length:int=pack.byte_size(file)
	if length>8388608 or length>remaining:
		report.warn("Пропущено большое описание · "+file)
		return {}
	remaining-=length
	var text:String=pack.bytes(file).get_string_from_utf8().trim_prefix("\ufeff")
	var json:=JSON.new()
	if json.parse(text)==OK:
		if json.data is Dictionary: return json.data
		report.warn("Ожидался объект JSON/JBeam · "+file)
		return {}
	# Keep source line breaks while adding missing JBeam separators. Comments
	# and quoted strings are tokenized, never interpreted as an expression.
	var tokens:=PackedStringArray()
	var stack:=PackedStringArray()
	var offset:=0
	var previous:=""
	while offset<text.length():
		if tokens.size()>450000 or pack.job.cancelled():
			report.warn("Превышен бюджет токенов JBeam · "+file)
			return {}
		var hit:=patterns.search(text,offset)
		if not hit or hit.get_start()!=offset: break
		var token:=hit.get_string()
		offset=hit.get_end()
		if token.unicode_at(0)<=32:
			tokens.append(token)
			continue
		if token.begins_with("//") or token.begins_with("/*"):
			tokens.append(" "+"\n".repeat(token.count("\n")))
			continue
		if token=="," and stack:
			# Some exporters leave an empty property between commas. A
			# missing cell in an array still occupies its original column.
			if stack[-1]=="{" and previous==",": continue
			if stack[-1]=="[" and previous in ["[",","]: tokens.append("null")
		if previous and previous not in ["[","{",":",","] and token not in ["]","}",":",","]:
			tokens.append(",")
		if token in ["[","{"]:
			if stack.size()>=80: break
			stack.append(token)
		elif token in ["]","}"]:
			if stack.is_empty() or stack[-1] != ("[" if token=="]" else "{"): break
			stack.remove_at(stack.size()-1)
		# Non-standard numeric spellings found in declarative table cells.
		if not token.begins_with('"') and token.is_valid_float():
			if token.begins_with("+"): token=token.substr(1)
			if token.begins_with("."): token="0"+token
			elif token.begins_with("-."): token="-0"+token.substr(1)
			if token.ends_with("."): token+="0"
		tokens.append(token)
		previous=token
	if offset!=text.length() or not stack.is_empty():
		report.warn("Не удалось разобрать "+file+" · строка "+str(text.substr(0,offset).count("\n")+1))
		return {}
	if json.parse(" ".join(tokens))!=OK:
		report.warn("Не удалось разобрать "+file+" · строка "+str(json.get_error_line()+1)+" · "+json.get_error_message().left(120))
		return {}
	if not json.data is Dictionary:
		report.warn("Ожидался объект JSON/JBeam · "+file)
		return {}
	return json.data

func read(source, output) -> bool:
	pack=source
	report=source.report
	builder=output
	remaining=mini(pack.job.budget/3,33554432)
	patterns=RegEx.new()
	patterns.compile('"[^"\\\\]*(?:\\\\.[^"\\\\]*)*"|//[^\\r\\n]*|/\\*(?s:.*?)\\*/|\\s+|[\\[\\]{}:,]|[^\\s"\\[\\]{}:,/]+')
	var configs:=[]
	var tables:=[]
	var surfaces:=[]
	var legacy:=preload("res://mods/legacy_materials.gd").new()
	var preferred:=""
	var info:={}
	var info_candidates:=[]
	for path in pack.names:
		var low:String=path.to_lower()
		var base:=low.get_file()
		if low.get_extension() in ["dds","png","jpg","jpeg"]:
			by_file[base]=path if not by_file.has(base) else ""
		if low.ends_with(".pc"): configs.append(path)
		if low.ends_with(".jbeam"): tables.append(path)
		if base.ends_with("materials.json"): surfaces.append(path)
		if base.ends_with("materials.cs"): legacy.read(self,path)
		if base=="info.json" and not "/mod_info/" in ("/"+low):
			info_candidates.append(path)
	# Search the selected model/PC folder first. Common part metadata must
	# not override a vehicle's default configuration and paint palette.
	var model_folder:String=pack.choice.get("folder","").trim_suffix("/")
	if not model_folder:
		for model in pack.models:
			var folder:String=model.get_base_dir().to_lower()
			if "/vehicles/common" in ("/"+folder): continue
			model_folder=folder
			break
	info_candidates.sort_custom(func(a,b):
		var aa:String=a.get_base_dir().to_lower()
		var bb:String=b.get_base_dir().to_lower()
		var rank_a:=0 if aa==model_folder else (2 if "/vehicles/common" in ("/"+aa) else 1)
		var rank_b:=0 if bb==model_folder else (2 if "/vehicles/common" in ("/"+bb) else 1)
		return rank_a<rank_b if rank_a!=rank_b else a<b)
	if not info_candidates.is_empty():
		info=parse(info_candidates[0])
		var pc=info.get("default_pc",info.get("defaultConfig",""))
		if pc is String and pc: preferred=pc.get_file().get_basename().to_lower()
	var conf:={}
	var spec:={}
	if configs:
		configs.sort()
		var main:String=configs[0]
		for path in configs:
			if path.get_file().get_basename().to_lower()==preferred: main=path
		conf=parse(main)
		var folder:=main.get_base_dir()
		var spec_path:String=pack.lookup.get(folder.path_join("info_"+main.get_file().get_basename()+".json").to_lower(),"")
		if spec_path: spec=parse(spec_path)
		var chosen=conf.get("parts",conf)
		if chosen is Dictionary:
			for slot in chosen:
				if not slot is String or not chosen[slot] is String: continue
				if slot in ["format","model","license","name"]: continue
				parts[slot]=chosen[slot]
				if chosen[slot] and chosen[slot].to_lower()!="none": selected[chosen[slot]]=true
		if configs.size()>1: report.warn("Комплектация · "+main.get_file())
	# Single-configuration exports may only supply paints in info.json.
	vehicle.configure(info,spec,conf)
	for path in surfaces:
		if pack.job.cancelled(): return false
		var records:=parse(path)
		for key in records:
			var rec=records[key]
			if not rec is Dictionary: continue
			var name=rec.get("mapTo",rec.get("name",key))
			if not name is String or not name: name=key
			var layer:=MaterialFields.descriptor(rec,report,name)
			var entry:=[layer,path.get_base_dir(),MaterialFields.flag(layer.get("translucent"))]
			for alias in [key,name,rec.get("name"),rec.get("internalName")]:
				if alias is String and alias and alias.length()<=256: paints[alias.to_lower()]=entry
	# Retain only declarative mesh/slot/camera metadata, not physics tables.
	# Resolve explicit PC values before following known slot defaults.
	var records_by_part:={}
	for path in tables:
		if pack.job.cancelled(): return false
		var records:=parse(path)
		for key in records:
			var part=records[key]
			if not part is Dictionary or not key is String: continue
			found_parts[key]=true
			if records_by_part.size()>=16000: return report.fail("Слишком много описаний деталей JBeam.")
			if records_by_part.has(key):
				report.warn("Повторное описание детали JBeam · "+key.left(96))
				continue
			records_by_part[key]={"slotType":part.get("slotType",""),"slots":part.get("slots",[]),
				"slots2":part.get("slots2",[]),"flexbodies":part.get("flexbodies",[]),"camerasInternal":part.get("camerasInternal",[])}
	resolve_defaults(records_by_part)
	for key in records_by_part:
		if pack.job.cancelled(): return false
		var part:Dictionary=records_by_part[key]
		var include:=part_included(key,part.slotType)
		if include: vehicle.cameras(part.camerasInternal)
		if not part.flexbodies is Array: continue
		var inherited:={}
		for row in part.flexbodies:
			if row is Dictionary:
				merge_options(inherited,row)
				continue
			if not row is Array or not row or not row[0] is String or row[0]=="mesh": continue
			var name:String=row[0].to_lower()
			declared[name]=true
			if not include: continue
			keep[name]=true
			var op:=inherited.duplicate(true)
			for i in range(2,row.size()):
				if row[i] is Dictionary: merge_options(op,row[i])
			var pos:=axis(op.get("pos"),Vector3.ZERO)
			var rot:=axis(op.get("rot"),Vector3.ZERO)*(PI/180.0)
			var scale:=axis(op.get("scale"),Vector3.ONE)
			if is_zero_approx(scale.x) or is_zero_approx(scale.y) or is_zero_approx(scale.z):
				report.warn("Нулевой масштаб детали JBeam · "+name.left(96))
				continue
			if not transforms.has(name): transforms[name]=[]
			var placement:=Transform3D(Basis.from_euler(rot).scaled_local(scale),pos)
			var index:int=transforms[name].find(placement)
			if index<0:
				if transforms[name].size()>=64: return report.fail("Слишком много копий детали · "+name)
				index=transforms[name].size()
				transforms[name].append(placement)
			vehicle.remember_group(name,index,row[1] if row.size()>1 else [])

	if vehicle.eye!=null: builder.doc.asset["extras"]={"modrive_eyes":vehicle.eye}
	for id in selected:
		if not found_parts.has(id): report.warn("Нет описания детали JBeam · "+str(id).left(96))
	if tables and not declared: report.warn("Нет читаемых flexbodies. Использованы видимые сетки DAE.")
	return not report.error

# Never infer a slot choice from an expression or override an explicit empty
# PC slot. Only follow defaults on main/selected parts. If metadata is
# incomplete, preserve unclassified geometry rather than deleting it.
func resolve_defaults(records:Dictionary) -> void:
	var all_slots:={}
	for key in records:
		var rows:=slot_rows(records[key])
		all_slots[key]=rows
		for row in rows:
			var name:String=row.name
			known_slots[name]=true
			for alias in row.types: known_slots[alias]=true
	var visited:={}
	for iteration in 32:
		var changed:=false
		for key in records:
			var slot=records[key].slotType
			if visited.has(key) or not (selected.has(key) or (slot is String and slot=="main") or (slot is Array and "main" in slot)): continue
			visited[key]=true
			active_graph=true
			changed=true
			for row in all_slots[key]:
				add_default(row.name,row.default)
				if parts.has(row.name):
					for alias in row.types: resolved_types[alias]=true
		if not changed: return
	report.warn("Превышена глубина дерева слотов JBeam.")

static func slot_rows(part:Dictionary) -> Array:
	var result:=[]
	if part.slots is Array:
		for row in part.slots:
			if row is Array and row.size()>=2 and row[0] is String and row[0] and row[0]!="type":
				result.append({"name":row[0],"default":row[1],"types":[]})
	if part.slots2 is Array:
		var headers:=[]
		for row in part.slots2:
			if row is Array and row.size()>1 and row[0] is String and row[0]=="name":
				headers=row
				continue
			var item:Dictionary={}
			if row is Dictionary:
				item=row
			elif row is Array and not headers.is_empty():
				for i in mini(headers.size(),row.size()):
					if headers[i] is String: item[headers[i]]=row[i]
			var name=item.get("name",item.get("type",""))
			if not name is String or not name: continue
			var types:=PackedStringArray()
			if item.get("allowTypes") is Array:
				for value in item.allowTypes:
					if value is String: types.append(value)
			result.append({"name":name,"default":item.get("default",item.get("defaultPart","")),"types":types})
	return result

func add_default(slot:String,part) -> void:
	if not slot or not part is String or parts.has(slot) or slot.begins_with("$") or part.begins_with("$"): return
	parts[slot]=part
	if part and part.to_lower()!="none": selected[part]=true

func part_included(key:String,slot) -> bool:
	if selected.has(key): return true
	if slot is String: return slot_unresolved(slot)
	if slot is Array:
		for item in slot:
			if item is String and slot_unresolved(item): return true
		return slot.is_empty()
	return true

func slot_unresolved(slot:String) -> bool:
	# A slot declared only by inactive alternatives is not an unspecified
	# choice: the whole branch is inactive. Keep unknown external slots
	# when local metadata cannot establish their reachability.
	return slot=="main" or (not parts.has(slot) and not resolved_types.has(slot) and not (active_graph and known_slots.has(slot)))

static func merge_options(target:Dictionary,source:Dictionary) -> void:
	for key in ["pos","rot","scale"]:
		var value=source.get(key)
		var out:Dictionary=target.get(key,{})
		if value is Dictionary:
			for coord in ["x","y","z"]:
				if value.has(coord): out[coord]=value[coord]
		elif value is Array and value.size()==3:
			for i in 3: out[["x","y","z"][i]]=value[i]
		else: continue
		target[key]=out

static func axis(raw, fallback:Vector3) -> Vector3:
	if not raw is Dictionary and not (raw is Array and raw.size()==3): return fallback
	var result:=fallback
	for i in 3:
		var v=raw.get(["x","y","z"][i]) if raw is Dictionary else raw[i]
		if (v is float or v is int) and is_finite(v) and absf(v)<10000: result[i]=v
	return result

func finish() -> void:
	for name in keep:
		if not observed.has(name): report.warn("Нет сетки для детали · "+name.left(96))

func accept(label:String) -> bool:
	var name:=label.to_lower()
	observed[name]=true
	if name.begins_with("colmesh") or name.begins_with("collision_"): return false
	if declared.has(name) and not keep.has(name):
		skip_count+=1
		return false
	return true

func resolve(ref:String, base:String) -> String:
	if ref.replace("\\","/").get_file().to_lower() in ["null.dds","null.png"]: return ""
	var file:=MaterialFields.resolve_local(pack,ref,base,"",by_file)
	if not file: report.warn("Нет доступной текстуры в архиве · "+ref.left(110))
	return file

func map_file(desc:Dictionary, keys:Array, base:String) -> String:
	for key in keys:
		var ref=desc.get(key)
		if ref is String and ref:
			var file:=resolve(ref,base)
			if file: return file
	return ""

func texture(file:String) -> int:
	if not file: return -1
	if builder.textures.has(file): return builder.textures[file]
	return builder.image(file,builder.texture_bytes(file))

static func color_factor(color) -> Array:
	return MaterialFields.rgba(color)

func material(label:String, source:Dictionary, base:String) -> Dictionary:
	var out:={"name":label}
	var desc:=source
	var source_base:=base
	if paints.has(label.to_lower()):
		var tuple:Array=paints[label.to_lower()]
		desc=tuple[0]
		base=tuple[1]
		out["alpha"]=tuple[2]
	out["cut"]=MaterialFields.flag(desc.get("alphaTest"))
	if desc.get("doubleSided")!=null: out["doubleSided"]=MaterialFields.flag(desc.doubleSided)
	if desc.has("alphaRef"): out["threshold"]=MaterialFields.alpha_threshold(desc.alphaRef)
	# Beam PBR stores linear colour and opacity independently. Preserve
	# both without inferring glass from a mesh name or tinting all windows.
	var rgba:=color_factor(desc.get("baseColorFactor",desc.get("baseColor",desc.get("diffuseColor",source.get("baseColor")))))
	var opacity:=MaterialFields.numeric(desc.get("opacityFactor"),1.0)
	rgba[3]*=clampf(opacity,0,1)
	out["color"]=rgba
	if not out.has("alpha"): out["alpha"]=MaterialFields.flag(desc.get("translucent"))
	for pair in [["metallicFactor","metal"],["roughnessFactor","rough"]]:
		var value=desc.get(pair[0])
		if (value is int or value is float) and is_finite(value): out[pair[1]]=clampf(value,0,1)
	vehicle.apply_paint(desc,base,out,self)
	var diffuse:=map_file(desc,["baseColorMap","colorMap","diffuseMap"],base)
	var fallback:=map_file(source,["baseColorMap","colorMap","diffuseMap"],source_base) if desc!=source else ""
	if not diffuse: diffuse=fallback
	var opacity_map:=map_file(desc,["opacityMap"],base)
	if opacity_map:
		out["diffuse"]=builder.combine_maps(diffuse,opacity_map,true)
		if out.diffuse<0 and fallback and fallback!=diffuse: out.diffuse=builder.combine_maps(fallback,opacity_map,true)
		if out.diffuse<0 and diffuse: out.diffuse=builder.combine_maps("",opacity_map,true)
		if out.diffuse>=0 and not out.get("cut",false): out["alpha"]=true
	if diffuse and out.get("diffuse",-1)<0: out["diffuse"]=texture(diffuse)
	if fallback and out.get("diffuse",-1)<0: out["diffuse"]=texture(fallback)
	for entry in [["normal",["normalMap"]],["ao",["ambientOcclusionMap","occlusionMap"]],["emission",["emissiveMap"]]]:
		var file:=map_file(desc,entry[1],base)
		if not file and desc!=source: file=map_file(source,entry[1],source_base)
		if file: out[entry[0]]=texture(file)
	var rough:=map_file(desc,["roughnessMap"],base)
	var metal:=map_file(desc,["metallicMap"],base)
	if rough or metal:
		out["packed"]=builder.combine_maps(rough,metal)
		if out.packed<0 and rough and metal:
			out.packed=builder.combine_maps(rough,"")
			if out.packed>=0: metal=""
			else:
				out.packed=builder.combine_maps("",metal)
				if out.packed>=0: rough=""
		if out.packed>=0:
			if rough and not out.has("rough"): out["rough"]=1.0
			if metal and not out.has("metal"): out["metal"]=1.0
	if desc.get("emissiveFactor") is Array or out.get("emission",-1)>=0:
		out["glow"]=color_factor(desc.get("emissiveFactor")).slice(0,3)
	return out
