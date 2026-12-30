extends RefCounted
## Apply PBR overrides only to named materials. Preserve embedded glTF maps by default.
const Archive=preload("res://mods/zip_stream.gd")
const COLOR_MAPS=["baseColorMap","colorMap","diffuseMap"]
const IMAGE_EXTENSIONS=["dds","png","jpg","jpeg"]
const COLOR_FIELDS=["baseColorFactor","baseColor","diffuseColor","emissiveFactor"]
const MAP_FIELDS=["baseColorMap","colorMap","diffuseMap","normalMap","roughnessMap","metallicMap",
	"ambientOcclusionMap","occlusionMap","emissiveMap","opacityMap","baseColorBaseTex","baseColorDetailTex",
	"detailMap","normalDetailTex","roughnessDetailTex","metallicDetailTex","ambientOcclusionDetailTex"]
const NUMBER_FIELDS=["roughnessFactor","metallicFactor","opacityFactor","normalStrength","normalScale",
	"alphaRef","diffuseSize","detailSize","baseColorDetailTexSize","emissiveIntensity"]
const GLOBAL_FIELDS=["alphaTest","alphaRef","doubleSided","translucent","translucentBlendOp","opacityFactor"]

static func flag(value) -> bool:
	return (value is bool and value) or ((value is int or value is float) and value==1) or (value is String and value.to_lower() in ["1","true"])

static func numeric(value,fallback:float) -> float:
	return float(value) if (value is int or value is float) and is_finite(value) else fallback

static func alpha_threshold(value) -> float:
	# Torque alphaRef integers use [0,255]; current exports also use fractions.
	var n:=numeric(value,0.5)
	return clampf(n/255.0 if n>=1.0 else n,0,1)

static func rgba(value) -> Array:
	var result:=[1.0,1.0,1.0,1.0]
	if value is String:
		value=preload("res://mods/legacy_materials.gd").color(value)
	if value is Array and value.size() in [3,4]:
		for i in value.size(): result[i]=clampf(numeric(value[i],1),0,1)
	return result

static func active(layer:Dictionary) -> bool:
	for key in MAP_FIELDS:
		if layer.get(key) is String and layer[key]: return true
	for key in COLOR_FIELDS+NUMBER_FIELDS:
		if layer.get(key)!=null: return true
	return false

# Normalize historical flat arrays and modern Stages to one supported PBR
# layer. Extra shader layers are diagnosed, never mixed arbitrarily.
static func descriptor(spec:Dictionary,report,label:String) -> Dictionary:
	var layers=spec.get("Stages",spec.get("stages",[]))
	if layers is Dictionary:
		var ordered:=[]
		for i in 4:
			if layers.has(str(i)): ordered.append(layers[str(i)])
		layers=ordered
	if not layers is Array: layers=[]
	var result:={}
	var count:=0
	for stage in layers:
		if not stage is Dictionary or not active(stage): continue
		count+=1
		if result.is_empty(): result=stage.duplicate()
	if count>1: report.warn("Многослойный материал · используется первый активный слой · "+label.left(80))
	if result.is_empty():
		result=spec.duplicate()
		# In flat exports per-stage arrays use the first declaration. Preserve
		# vector-valued colours, including arrays of those colours.
		for prop in result:
			var value=result[prop]
			if not value is Array or value.is_empty(): continue
			if value[0] is Array or prop not in COLOR_FIELDS: result[prop]=value[0]
	else:
		for prop in GLOBAL_FIELDS:
			if spec.has(prop): result[prop]=spec[prop]
	return result

# A render target is provided by BeamNG at runtime. Never let a matching
# archive basename (or a script named as a map) masquerade as that target.
static func skip_reference(ref:String,report) -> bool:
	var rel:=ref.strip_edges().uri_decode().replace("\\","/").trim_prefix("/").trim_prefix("./")
	if rel.begins_with("@"):
		report.omitted("Динамическая текстура BeamNG недоступна · "+rel.left(110))
		return true
	return rel.get_file().to_lower() in ["null.dds","null.png"]

static func variants(rel:String) -> Array[String]:
	var names:Array[String]=[rel]
	var ext:=rel.get_extension()
	if ext in IMAGE_EXTENSIONS:
		for alternative in IMAGE_EXTENSIONS:
			if ext!=alternative: names.append(rel.get_basename()+"."+alternative)
	elif ext in ["","color","normal","data"]:
		for alternative in IMAGE_EXTENSIONS: names.append(rel+"."+alternative)
	return names

static func canonical(path:String) -> String:
	var pieces:=PackedStringArray()
	for segment in path.split("/"):
		if segment==".": continue
		if segment=="..":
			if pieces.is_empty(): return ""
			pieces.resize(pieces.size()-1)
		elif not segment: return ""
		else: pieces.append(segment)
	var result:="/".join(pieces)
	return result if Archive.safe_name(result) else ""

# Resolve strictly against the validated package index. Relative parent
# components can name sibling assets but cannot escape the level or archive.
# Full virtual paths and unambiguous filenames remain supported by the same API.
static func resolve_local(pack,ref:String,base:String,scope:String,by_file:Dictionary) -> String:
	var rel:=ref.strip_edges().uri_decode().replace("\\","/").to_lower()
	if not rel or rel.length()>768 or rel.contains(":") or rel.begins_with("//") or rel.get_file() in ["null.dds","null.png"]: return ""
	for i in rel.length():
		if rel.unicode_at(i)<32: return ""
	var rooted:=rel.begins_with("/")
	rel=rel.trim_prefix("/").trim_prefix("./")
	if rel.begins_with("@"): return ""
	var contains_parent:=".." in rel.split("/")
	var shared:=rel.begins_with("assets/") or rel.begins_with("vehicles/common/")
	var virtual:=rooted or rel.begins_with("levels/") or rel.begins_with("vehicles/") or rel.begins_with("content/")
	if contains_parent and (virtual or base.is_empty()): return ""
	var bases:Array[String]=[]
	if base and not virtual: bases.append(base.to_lower().path_join(rel))
	if not contains_parent:
		# A mod may be wrapped in a release folder. Resolve virtual vehicle
		# paths next to the referring file before falling back to basenames
		# (which can collide between this vehicle and vehicles/common).
		if not scope and rel.begins_with("vehicles/"):
			var owner:=base.to_lower()
			var marker:=("/"+owner+"/").find("/vehicles/")
			if marker>0: bases.append(owner.left(marker)+rel)
		bases.append(rel)
		if scope and rel.begins_with("levels/"):
			var pos:=scope.find("levels/")
			if pos>=0: bases.append(scope.left(pos)+rel)
		if scope and not rel.begins_with(scope): bases.append(scope.path_join(rel))
	# Use exact source representatives before attempting extension aliases.
	var paths:Array[String]=[]
	for candidate in bases:
		var safe:=canonical(candidate)
		if safe and (not scope or safe.begins_with(scope)) and safe not in paths: paths.append(safe)
	for path in paths:
		if path.get_extension() in IMAGE_EXTENSIONS and pack.lookup.has(path): return pack.lookup[path]
	for path in paths:
		for candidate in variants(path):
			if candidate.get_extension() in IMAGE_EXTENSIONS and pack.lookup.has(candidate): return pack.lookup[candidate]
	# A missing shared dependency is not the vehicle's own same-named image.
	if contains_parent or shared: return ""
	for candidate in variants(rel):
		var file:String=by_file.get(candidate.get_file(),"")
		if file and (not scope or file.to_lower().begins_with(scope)): return file
	return ""

func apply(root: Node3D, pack, libraries:Dictionary, textures, report) -> void:
	var rules:Dictionary = pack.manifest.get("materials",{})
	var seen := {}
	var cache := {}
	for mesh in root.get_children():
		if not mesh is MeshInstance3D or not mesh.mesh: continue
		for i in mesh.mesh.get_surface_count():
			var base: Material = mesh.get_active_material(i)
			if not base is StandardMaterial3D:
				base = StandardMaterial3D.new()
				mesh.set_surface_override_material(i,base)
				report.warn("Применён нейтральный материал PBR.")
			var key := base.resource_name
			if not rules.has(key): continue
			seen[key] = true
			var rule: Dictionary = rules[key]
			var mat := base.duplicate() as StandardMaterial3D
			if rule.has("metallic"): mat.metallic = rule.metallic
			if rule.has("roughness"): mat.roughness = rule.roughness
			if rule.has("color"): mat.albedo_color = Color.from_string(rule.color,mat.albedo_color)
			var path:String = rule.get("albedo","")
			if path:
				var src = libraries.get(path.get_slice(":",0)) if path.contains(":") else pack
				var name := path.get_slice(":",1) if path.contains(":") else path
				if not src or name not in src.names:
					report.warn("Не найдена текстура · "+path)
				else:
					if not cache.has(path):
						cache[path] = textures.convert(src.bytes(name),report)
					if cache[path]: mat.albedo_texture = cache[path]
			mesh.set_surface_override_material(i,mat)
	for key in rules:
		if not seen.has(key): report.warn("Нет материала в GLB · "+key)
