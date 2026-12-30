extends RefCounted
## Only declarative data. Never load a BeamNG script or resolve a filesystem URI.
const MaterialFields=preload("res://mods/material_converter.gd")
const Assembly=preload("res://mods/beam_assembly.gd")
var assembly:Assembly
var prop_poses:={}
var cockpit_meshes:={}
var overrides:={}
var unused_count:=0
var mesh_work:=0
var use_assembly:=false
var vehicle:=preload("res://mods/beam_vehicle.gd").new()
var pack
var report
var builder
var selected:={}
var declared:={}
var keep:={}
var transforms:={}
var observed:={}
var parts:={}
var resolved_types:={}
var known_slots:={}
var active_graph:=false
var filter_common:=false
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
	var shared_tables:=[]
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
		if low.ends_with(".jbeam"):
			if "/vehicles/common/" in ("/"+low): shared_tables.append(path)
			else: tables.append(path)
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
				if slot in ["format","model","license","name","mainPartName"]: continue
				parts[slot]=chosen[slot]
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
	var complete:=true
	tables.append_array(shared_tables)
	for path in tables:
		if pack.job.cancelled(): return false
		var shared:bool="/vehicles/common/" in ("/"+path.to_lower())
		var records:=parse(path)
		if not records: complete=false
		for key in records:
			var part=records[key]
			if not part is Dictionary or not key is String: continue
			if records_by_part.size()>=16000: return report.fail("Слишком много описаний деталей JBeam.")
			if records_by_part.has(key):
				report.warn("Повторное описание детали JBeam · "+key.left(96))
				continue
			records_by_part[key]={"common":shared,"slotType":part.get("slotType",""),"slots":part.get("slots",[]),
				"slots2":part.get("slots2",[]),"props":part.get("props",[]),"variables":part.get("variables",[]),"flexbodies":part.get("flexbodies",[]),"camerasInternal":part.get("camerasInternal",[])}
	if not resolve_defaults(records_by_part,conf.get("mainPartName",parts.get("main",""))): return false
	# A shared parts library can describe hundreds of unrelated variants.
	# Treat it as a library only when the local vehicle has a readable graph.
	if active_graph and complete:
		for key in selected:
			var part:Dictionary=records_by_part[key]
			if not part.common and part.flexbodies is Array and part.flexbodies:
				filter_common=true
				break
	for key in records_by_part:
		var part:Dictionary=records_by_part[key]
		if part_included(key,part): vehicle.defaults(part.variables)
	assembly=Assembly.new(vehicle.variables)
	for key in records_by_part:
		if pack.job.cancelled(): return false
		var part:Dictionary=records_by_part[key]
		var contexts:Array=selected.get(key,[{}]) if part_included(key,part) else []
		for options in contexts:
			vehicle.cameras(part.camerasInternal,assembly,options)
		for options in contexts if contexts else [null]:
			var context:={} if options==null else {"ops":options,"vars":options.get("variables",{})}
			if not flexbodies(part.flexbodies,context) or not props(part.props,context): return false
	# A complete modular vehicle with selectable parts can include unused
	# authoring objects in a separate parts library.
	use_assembly=filter_common and pack.models.size()>1 and not parts.is_empty() and not keep.is_empty() and declared.size()>keep.size()
	if assembly.unresolved: report.omitted("Нечитаемые координаты JBeam · %d. Положение деталей может отличаться." % assembly.unresolved)
	if vehicle.eye!=null: builder.doc.asset["extras"]={"modrive_eyes":vehicle.eye}
	if tables and not declared: report.warn("Нет читаемых flexbodies. Использованы видимые сетки DAE.")
	return not report.error

func flexbodies(rows,context:Dictionary) -> bool:
	if not rows is Array: return true
	var inherited:={}
	for row in rows:
		mesh_work+=1
		if mesh_work>160000 or pack.job.cancelled(): return report.fail("Превышено число строк геометрии JBeam или импорт отменён.")
		if row is Dictionary:
			merge_options(inherited,row)
			continue
		if not row is Array or not row or not row[0] is String or not row[0] or row[0]=="mesh": continue
		var name:String=row[0].to_lower()
		declared[name]=true
		if not context: continue
		var op:Dictionary=context.get("ops",{}).duplicate()
		merge_options(op,inherited)
		for i in range(2,row.size()):
			if row[i] is Dictionary: merge_options(op,row[i])
		if MaterialFields.flag(op.get("disable")): continue
		var frame:Dictionary=context.ops.duplicate()
		Assembly.modifiers(frame,op)
		var pos:=assembly.vector(op.get("pos"),context.vars)
		var rot:=assembly.vector(op.get("rot"),context.vars)
		var scale:=assembly.vector(op.get("scale"),context.vars,Vector3.ONE)
		if is_zero_approx(scale.x) or is_zero_approx(scale.y) or is_zero_approx(scale.z):
			report.warn("Нулевой масштаб детали JBeam · "+name.left(96))
			continue
		var placement:=assembly.frame(pos,frame,context.vars)*Transform3D(Assembly.rotation(rot).scaled_local(scale),pos)
		var replace:={}
		if op.get("materialOverride") is Array:
			if op.materialOverride.size()>128: return report.fail("Слишком много замен материала JBeam.")
			for pair in op.materialOverride:
				if pair is Array and pair.size()>=2 and pair[0] is String and pair[1] is String and pair[0] and pair[1]:
					replace[pair[0].to_lower()]=pair[1]
		if not add_instance(name,placement,row[1] if row.size()>1 else [],replace,{}): return false
	return true

# Props keep their DAE pivot. A static zero-input pose does not run electrics.
# JBeam global base fields explicitly replace authored position/rotation.
func props(rows,context:Dictionary) -> bool:
	if not rows is Array: return true
	var inherited:={}
	for row in rows:
		mesh_work+=1
		if mesh_work>160000 or pack.job.cancelled(): return report.fail("Превышено число строк геометрии JBeam или импорт отменён.")
		if row is Dictionary:
			inherited.merge(row,true)
			continue
		if not row is Array or row.size()<2 or not row[1] is String or not row[1]: continue
		var name:String=row[1].to_lower()
		if name in ["mesh","spotlight","pointlight"]: continue
		declared[name]=true
		if not context: continue
		var op:=inherited.duplicate()
		for i in range(12,row.size()):
			if row[i] is Dictionary: op.merge(row[i],true)
		if MaterialFields.flag(op.get("disable")): continue
		var pose:={}
		for key in ["baseTranslationGlobal","baseTranslationGlobalElastic","baseTranslationGlobalRigid"]:
			if op.get(key) is Dictionary:
				pose["position"]=assembly.vector(op[key],context.vars)
				break
		if op.get("baseRotationGlobal") is Dictionary:
			pose["rotation"]=Basis.from_euler(assembly.vector(op.baseRotationGlobal,context.vars)*(PI/180.0),EULER_ORDER_YZX)
		var frame:Dictionary=context.ops.duplicate()
		Assembly.modifiers(frame,op)
		var where:=assembly.frame(pose.get("position",Vector3.ZERO),frame,context.vars)
		if row[0] is String and row[0]=="steering": cockpit_meshes[name]=true
		if not add_instance(name,where,[],{},pose): return false
	return true

func add_instance(name:String,placement:Transform3D,groups,replace:Dictionary,prop:Dictionary) -> bool:
	keep[name]=true
	if not transforms.has(name): transforms[name]=[]
	var index:=-1
	for i in transforms[name].size():
		if transforms[name][i]==placement and prop_poses.get(name,{}).get(i,{})==prop and overrides.get(name,{}).get(i,{})==replace:
			index=i
			break
	if index<0:
		if transforms[name].size()>=64: return report.fail("Слишком много копий детали · "+name)
		index=transforms[name].size()
		transforms[name].append(placement)
	if replace:
		if not overrides.has(name): overrides[name]={}
		overrides[name][index]=replace
	if prop:
		if not prop_poses.has(name): prop_poses[name]={}
		prop_poses[name][index]=prop
	vehicle.remember_group(name,index,groups)
	return true

# A PC addresses a slot by name. Its type can be shared by several slots.
# Traverse reachable parts with inherited placement data, including repeated
# instances of one part. A stale PC choice below an inactive trim is not a root.
func resolve_defaults(records:Dictionary,main_part) -> bool:
	var all_slots:={}
	var roots:=[]
	var shared_roots:=[]
	for key in records:
		if pack.job.cancelled(): return false
		var slot=records[key].slotType
		if (slot is String and slot=="main") or (slot is Array and "main" in slot):
			if records[key].common: shared_roots.append(key)
			else: roots.append(key)
		var rows:=slot_rows(records[key])
		all_slots[key]=rows
		for row in rows:
			known_slots[row.name]=true
			for alias in row.types: known_slots[alias]=true
	if not roots: roots=shared_roots
	if main_part is String and main_part in roots: roots=[main_part]
	active_graph=not roots.is_empty()
	var queue:=[]
	for root in roots: enqueue(queue,root,{},0)
	for name in parts:
		if active_graph and (name=="main" or known_slots.has(name)): continue
		var key:String=parts[name]
		if key and key.to_lower()!="none":
			if records.has(key): enqueue(queue,key,{},0)
			else: report.warn("Нет описания детали JBeam · "+key.left(96))
	var cursor:=0
	while cursor<queue.size():
		if pack.job.cancelled(): return false
		var current:Array=queue[cursor]
		cursor+=1
		for row in all_slots[current[0]]:
			var choice=parts.get(row.name,row.default)
			if not choice is String or choice.begins_with("$"): continue
			for alias in row.types: resolved_types[alias]=true
			if not choice or choice.to_lower()=="none": continue
			if not fits_slot(records,choice,row.types):
				report.warn("Нет подходящей детали JBeam · "+choice.left(96))
				choice=row.default
				if not choice is String or not fits_slot(records,choice,row.types): continue
			var options:Dictionary=current[1].duplicate()
			merge_options(options,row.options)
			if not enqueue(queue,choice,options,current[2]+1): return false
	return true

func enqueue(queue:Array,key:String,options:Dictionary,depth:int) -> bool:
	if not selected.has(key): selected[key]=[]
	if options in selected[key]: return true
	if depth>50 or queue.size()>=32768 or selected[key].size()>=64:
		return report.fail("Превышена сложность дерева слотов JBeam · "+key.left(96))
	selected[key].append(options)
	queue.append([key,options,depth])
	return true

static func fits_slot(records:Dictionary,key:String,types:Array) -> bool:
	if not records.has(key): return false
	var slot=records[key].slotType
	if not slot or not types: return true
	if slot is Array:
		for item in slot:
			if item in types: return true
		return false
	return slot in types

static func slot_rows(part:Dictionary) -> Array:
	var result:=[]
	for section in ["slots","slots2"]:
		if not part[section] is Array: continue
		var headers:=[] if section=="slots2" else ["type","default","description"]
		var inherited:={}
		for row in part[section]:
			var item:Dictionary={}
			if row is Dictionary:
				if not row.has("name") and not row.has("type"):
					merge_options(inherited,row)
					continue
				item=row
			elif row is Array and row.size()>1:
				if row[0] is String and row[0] in ["name","type"]:
					headers=row
					continue
				for i in row.size():
					if row[i] is Dictionary: item.merge(row[i],true)
					elif i<headers.size() and headers[i] is String: item[headers[i]]=row[i]
			var name=item.get("name",item.get("type",""))
			if not name is String or not name or name.begins_with("$"): continue
			var types:=[]
			if item.get("type") is String: types.append(item.type)
			if item.get("allowTypes") is Array:
				for value in item.allowTypes:
					if value is String: types.append(value)
			var options:=inherited.duplicate()
			merge_options(options,item)
			result.append({"name":name,"default":item.get("default",item.get("defaultPart","")),"types":types,"options":options})
	return result

func part_included(key:String,part:Dictionary) -> bool:
	if selected.has(key): return true
	if filter_common and part.common: return false
	var slot=part.slotType
	# Keep geometry without a local slot declaration. Additional aliases on
	# a disabled part are not independent reasons to include it.
	for name in slot if slot is Array else [slot]:
		if not name is String: continue
		if parts.has(name) or resolved_types.has(name): return false
		if active_graph and (name=="main" or known_slots.has(name)): return false
	return true

static func merge_options(target:Dictionary,source:Dictionary) -> void:
	Assembly.modifiers(target,source)
	if source.get("materialOverride") is Array: target["materialOverride"]=source.materialOverride
	if source.get("variables") is Dictionary:
		var locals:Dictionary=target.get("variables",{}).duplicate()
		for key in source.variables:
			var number=source.variables[key]
			if locals.size()<128 and key is String and key.length()<=128 and (number is int or number is float) and is_finite(number):
				locals[key]=number
		target["variables"]=locals
	for key in ["pos","rot","scale"]:
		var value=source.get(key)
		if not value is Dictionary and not (value is Array and value.size()==3): continue
		var out:Dictionary=target.get(key,{}).duplicate()
		for i in 3:
			var coord:String=["x","y","z"][i]
			var v=value.get(coord) if value is Dictionary else value[i]
			if v is float or v is int or (v is String and v.length()<=128): out[coord]=v
		target[key]=out

func placement(label:String,index:int,pose:Transform3D) -> Transform3D:
	var name:=label.to_lower()
	if not transforms.has(name): return pose
	var prop:Dictionary=prop_poses.get(name,{}).get(index,{})
	if prop.has("position"): pose.origin=prop.position
	if prop.has("rotation"): pose.basis=prop.rotation.scaled_local(pose.basis.get_scale())
	return transforms[name][index]*pose

func finish() -> void:
	var missing:=PackedStringArray()
	for name in keep:
		if not observed.has(name):
			if vehicle.wheel_groups.has(name): missing.insert(0,name.left(96))
			else: missing.append(name.left(96))
	if missing: report.omitted("Неполная сборка · нет сеток DAE · %d · %s" % [missing.size(),", ".join(missing.slice(0,4))])
	if unused_count: report.warn("Не задействованы в сборке JBeam · %d сеток DAE." % unused_count)

func accept(label:String,only_declared:=use_assembly) -> bool:
	var name:=label.to_lower()
	observed[name]=true
	if name.begins_with("loscol") or name.begins_with("colmesh") or name.begins_with("collision_"): return false
	if declared.has(name) and not keep.has(name):
		skip_count+=1
		return false
	if only_declared and not declared.has(name):
		unused_count+=1
		return false
	return true

func resolve(ref:String, base:String) -> String:
	if MaterialFields.skip_reference(ref,report): return ""
	var file:=MaterialFields.resolve_local(pack,ref,base,"",by_file)
	if not file: report.omitted("Нет доступной текстуры в архиве · "+ref.left(110))
	return file

func map_file(desc:Dictionary, keys:Array, base:String) -> String:
	for key in keys:
		var ref=desc.get(key)
		if ref is String and ref:
			var file:=resolve(ref,base)
			if file: return file
	return ""

# Try only the aliases declared by this material, followed by its actual
# COLLADA binding. Resolve the fallback lazily: an unused DAE placeholder
# must not mark an otherwise complete material as missing.
func bind_texture(out:Dictionary,slot:String,keys:Array,desc:Dictionary,base:String,source:Dictionary,source_base:String,opacity:="") -> void:
	var tried:={}
	for layer in [desc,source]:
		for key in keys:
			var ref=layer.get(key)
			if not ref is String or not ref: continue
			var file:=resolve(ref,base)
			if not file or tried.has(file): continue
			tried[file]=[layer,key]
			var index:int=builder.combine_maps(file,opacity,true) if opacity else texture(file)
			if index<0: continue
			out[slot]=index
			if slot in ["diffuse","normal"]: bind_uv(out,layer,key)
			if opacity:
				if not out.get("cut",false): out["alpha"]=true
				bind_uv(out,desc,"opacityMap")
			return
		if is_same(desc,source): break
		base=source_base
	if opacity:
		# If the mask is invalid or too costly, keep the original colour.
		for file in tried:
			var index:=texture(file)
			if index>=0:
				out[slot]=index
				bind_uv(out,tried[file][0],tried[file][1])
				report.omitted("Пропущена маска прозрачности · "+opacity.get_file())
				return
		var mask:int=builder.combine_maps("",opacity,true)
		if mask>=0:
			out[slot]=mask
			if not out.get("cut",false): out["alpha"]=true
			bind_uv(out,desc,"opacityMap")
		else: report.omitted("Пропущена маска прозрачности · "+opacity.get_file())
	if tried: report.omitted("Не удалось загрузить текстуру · "+str(tried.keys()[0]).get_file())

func bind_uv(out:Dictionary,layer:Dictionary,key:String) -> void:
	var uv=layer.get(key+"UseUV")
	if not (uv is int or uv is float) or not is_finite(uv) or uv<0 or uv>31 or int(uv)!=uv: return
	if not out.has("uv"): out["uv"]=int(uv)
	elif out.uv!=int(uv): report.warn("Разные каналы UV материала · "+out.name.left(80))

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
	var opacity_map:=map_file(desc,["opacityMap"],base)
	bind_texture(out,"diffuse",MaterialFields.COLOR_MAPS,desc,base,source,source_base,opacity_map)
	for entry in [["normal",["normalMap"]],["ao",["ambientOcclusionMap","occlusionMap"]],["emission",["emissiveMap"]]]:
		bind_texture(out,entry[0],entry[1],desc,base,source,source_base)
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
