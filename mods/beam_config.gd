extends RefCounted
## Only declarative data. Never load a BeamNG script or resolve a filesystem URI.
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
	if json.parse(text)!=OK:
		# JBeam permits omitted separators. Tokenize quoted strings and comments
		# so their contents cannot create a delimiter or change a part name.
		var tokens:=PackedStringArray()
		var offset:=0
		var previous:=""
		while offset<text.length():
			if tokens.size()>450000 or pack.job.cancelled(): return {}
			var hit:=patterns.search(text,offset)
			if not hit or hit.get_start()!=offset: break
			var token:=hit.get_string()
			offset=hit.get_end()
			if token.unicode_at(0)<=32 or token.begins_with("//") or token.begins_with("/*"): continue
			# Some exporters leave empty columns in JBeam arrays. Preserve column indices.
			if previous=="," and token==",": tokens.append("null")
			if previous and previous not in ["[","{",":",","] and token not in ["]","}",":",","]:
				tokens.append(",")
			tokens.append(token)
			previous=token
		if offset!=text.length() or json.parse(" ".join(tokens).trim_suffix(","))!=OK:
			report.warn("Не удалось разобрать "+file+" · строка "+str(json.get_error_line()))
			return {}
	return json.data if json.data is Dictionary else {}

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
	for path in pack.names:
		var low:String=path.to_lower()
		var base:=low.get_file()
		if low.get_extension() in ["dds","png","jpg","jpeg"]:
			by_file[base]=path if not by_file.has(base) else ""
		if low.ends_with(".pc"): configs.append(path)
		if low.ends_with(".jbeam"): tables.append(path)
		if base.ends_with("materials.json"): surfaces.append(path)
		if base.ends_with("materials.cs"): legacy.read(self,path)
		if base=="info.json" and not preferred and not "/mod_info/" in ("/"+low):
			info=parse(path)
			var pc=info.get("default_pc",info.get("defaultConfig",""))
			if pc is String and pc: preferred=pc.get_file().trim_suffix(".pc").to_lower()
	if configs:
		configs.sort()
		var main:String=configs[0]
		for path in configs:
			if path.get_file().get_basename().to_lower()==preferred: main=path
		var conf:=parse(main)
		var folder:=main.get_base_dir()
		var spec_path:String=pack.lookup.get(folder.path_join("info_"+main.get_file().get_basename()+".json").to_lower(),"")
		vehicle.configure(info,parse(spec_path) if spec_path else {},conf)
		var chosen=conf.get("parts",conf)
		if chosen is Dictionary:
			parts=chosen
			for slot in chosen:
				if chosen[slot] is String and chosen[slot] and chosen[slot].to_lower()!="none": selected[chosen[slot]]=true
		if configs.size()>1: report.warn("Комплектация · "+main.get_file())
	for path in surfaces:
		if pack.job.cancelled(): return false
		var records:=parse(path)
		for key in records:
			var rec=records[key]
			if not rec is Dictionary: continue
			var name=rec.get("mapTo",rec.get("name",key))
			if not name is String or not name: name=key
			var layers=rec.get("Stages",rec.get("stages",[]))
			if not layers is Array: continue
			var layer:Dictionary={}
			for stage in layers:
				if not stage is Dictionary or stage.is_empty(): continue
				if layer:
					report.warn("Многослойный материал · используется первый активный слой · "+name.left(80))
					break
				layer=stage.duplicate()
			if layer.is_empty():
				if layers: continue
				layer=rec.duplicate()
				# Older exports put layers in arrays on the material itself.
				for prop in layer:
					var v=layer[prop]
					if not v is Array or v.is_empty(): continue
					if v[0] is Array or prop not in ["baseColorFactor","baseColor","diffuseColor","emissiveFactor"]:
						layer[prop]=v[0]
			for prop in ["alphaTest","alphaRef","doubleSided","translucent","opacityFactor"]:
				if layers and rec.has(prop): layer[prop]=rec[prop]
			paints[name.to_lower()]=[layer,path.get_base_dir(),layer.get("translucent",false)==true]
	for path in tables:
		if pack.job.cancelled(): return false
		var records:=parse(path)
		for key in records:
			found_parts[key]=true
			var part=records[key]
			if not part is Dictionary: continue
			var slot=part.get("slotType","")
			var include:bool=selected.has(key) or not parts.has(slot) or slot=="main"
			if include: vehicle.cameras(part.get("camerasInternal"))
			if not part.get("flexbodies") is Array: continue
			for row in part.flexbodies:
				if not row is Array or not row or not row[0] is String or row[0]=="mesh": continue
				var name:String=row[0].to_lower()
				declared[name]=true
				if not include: continue
				keep[name]=true
				if row.size()==2: vehicle.remember_group(name,0,row[1])
				if row.size()>2 and row.back() is Dictionary:
					var op:Dictionary=row.back()
					var pos:=axis(op.get("pos"),Vector3.ZERO)
					var rot:=axis(op.get("rot"),Vector3.ZERO)*(PI/180.0)
					var scale:=axis(op.get("scale"),Vector3.ONE)
					if scale.x*scale.y*scale.z!=0:
						if not transforms.has(name): transforms[name]=[]
						var placement:=Transform3D(Basis.from_euler(rot).scaled_local(scale),pos)
						if placement in transforms[name]: continue
						if transforms[name].size()>=64: return report.fail("Слишком много копий детали · "+name)
						vehicle.remember_group(name,transforms[name].size(),row[1])
						transforms[name].append(placement)
	if vehicle.eye!=null: builder.doc.asset["extras"]={"modrive_eyes":vehicle.eye}
	for id in selected:
		if not found_parts.has(id): report.warn("Нет описания детали JBeam · "+str(id).left(96))
	if tables and not declared: report.warn("Нет читаемых flexbodies. Использованы видимые сетки DAE.")
	return not report.error

static func axis(raw, fallback:Vector3) -> Vector3:
	if not raw is Dictionary: return fallback
	var result:=fallback
	for i in 3:
		var v=raw.get(["x","y","z"][i])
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
	var rel:=ref.strip_edges().uri_decode().to_lower().replace("\\","/").trim_prefix("/").trim_prefix("./")
	if not rel or ":" in rel or ".." in rel.split("/") or rel.length()>1024:
		report.warn("Недопустимый путь текстуры · "+ref.left(110))
		return ""
	var names:=[rel]
	# BeamNG material files often name the source PNG even when the
	# distributed archive only contains its compiled DDS (and vice versa).
	var ext:=rel.get_extension()
	if ext in ["png","dds"]:
		names.append(rel.get_basename()+(".dds" if ext=="png" else ".png"))
	elif ext in ["","color","normal","data"]:
		names.append(rel+".dds")
		names.append(rel+".png")
	for name in names:
		var file:String=pack.lookup.get(name,pack.lookup.get(base.to_lower().path_join(name),""))
		if file: return file
	for name in names:
		var file:String=by_file.get(name.get_file(),"")
		if file: return file
	report.warn("Нет текстуры в архиве · "+ref.left(110))
	return ""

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
	var rgba:=[1.0,1.0,1.0,1.0]
	if color is Array and color.size() in [3,4]:
		for i in color.size():
			if (color[i] is float or color[i] is int) and is_finite(color[i]): rgba[i]=clampf(color[i],0,1)
	return rgba

func material(label:String, source:Dictionary, base:String) -> Dictionary:
	var out:={"name":label}
	var desc:=source
	if paints.has(label.to_lower()):
		var tuple:Array=paints[label.to_lower()]
		desc=tuple[0]
		base=tuple[1]
		out["alpha"]=tuple[2]
		out["cut"]=desc.get("alphaTest",false)==true
		if desc.get("doubleSided") is bool: out["doubleSided"]=desc.doubleSided
		var threshold=desc.get("alphaRef")
		if (threshold is int or threshold is float) and is_finite(threshold):
			out["threshold"]=clampf(threshold/255.0,0,1)
	# Beam PBR stores linear colour and opacity independently. Preserve
	# both without inferring glass from a mesh name or tinting all windows.
	var rgba:=color_factor(desc.get("baseColorFactor",desc.get("baseColor",desc.get("diffuseColor"))))
	var opacity=desc.get("opacityFactor")
	if (opacity is int or opacity is float) and is_finite(opacity):
		rgba[3]*=clampf(opacity,0,1)
	out["color"]=rgba
	for pair in [["metallicFactor","metal"],["roughnessFactor","rough"]]:
		var value=desc.get(pair[0])
		if (value is int or value is float) and is_finite(value): out[pair[1]]=clampf(value,0,1)
	vehicle.apply_paint(desc,base,out,self)
	var diffuse:=map_file(desc,["baseColorMap","colorMap","diffuseMap"],base)
	var opacity_map:=map_file(desc,["opacityMap"],base)
	if opacity_map:
		out["diffuse"]=builder.combine_maps(diffuse,opacity_map,true)
		if out.diffuse>=0 and not out.get("cut",false): out["alpha"]=true
	if diffuse and out.get("diffuse",-1)<0: out["diffuse"]=texture(diffuse)
	for pair in [["normalMap","normal"],["ambientOcclusionMap","ao"],["emissiveMap","emission"]]:
		var file:=map_file(desc,[pair[0]],base)
		if file: out[pair[1]]=texture(file)
	var rough:=map_file(desc,["roughnessMap"],base)
	var metal:=map_file(desc,["metallicMap"],base)
	if rough or metal:
		out["packed"]=builder.combine_maps(rough,metal)
		if out.packed>=0:
			if rough and not out.has("rough"): out["rough"]=1.0
			if metal and not out.has("metal"): out["metal"]=1.0
	if desc.get("emissiveFactor") is Array or out.get("emission",-1)>=0:
		out["glow"]=color_factor(desc.get("emissiveFactor")).slice(0,3)
	return out
