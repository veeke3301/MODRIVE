extends RefCounted
## A small literal-only reader for old Beam material blocks. No expressions,
## callbacks, includes or external reads. Paths go through the package lookup.
const MAX_BYTES:=2097152
var remaining:=MAX_BYTES
var blocks:=0
var properties:=0
var header:=RegEx.new()
var prop:=RegEx.new()

func _init() -> void:
	header.compile('(?i)^\\s*(?:singleton|new)\\s+Material\\s*\\(\\s*([a-z0-9_\\-.]{1,128})(?:\\s*:\\s*[a-z0-9_\\-.]{1,128})?\\s*\\)\\s*\\{?\\s*$')
	prop.compile('(?i)^\\s*(mapTo|diffuseMap|normalMap|diffuseColor|instanceDiffuse|translucent|translucentBlendOp|alphaTest|specularPower)(?:\\s*\\[\\s*([0-3])\\s*\\])?\\s*=\\s*(?:"([^"\\\\]{1,768})"|(true|false|[0-9.]+))\\s*$')

static func color(text:String) -> Array:
	var values:=text.split(" ",false)
	if values.size() not in [3,4]: return []
	var rgba:=[1.0,1.0,1.0,1.0]
	for i in values.size():
		if not values[i].is_valid_float() or not is_finite(values[i].to_float()): return []
		rgba[i]=clampf(values[i].to_float(),0,1)
	return rgba

func read(config,path:String) -> void:
	var size:int=config.pack.byte_size(path)
	if size<1 or size>remaining:
		config.report.warn("Слишком большое описание материалов · "+path)
		return
	remaining-=size
	var data:String=config.pack.bytes(path,MAX_BYTES).get_string_from_utf8().trim_prefix("\ufeff")
	var name:=""
	var fields:={}
	var inside:=false
	var comment:=false
	for raw in data.split("\n"):
		if blocks>=2048 or properties>=40000 or config.pack.job.cancelled(): return
		var line:String=raw.get_slice("//",0).strip_edges()
		if comment:
			if "*/" in line: comment=false
			continue
		if "/*" in line:
			comment=not "*/" in line
			continue
		if not line or line.length()>4096: continue
		if not name:
			var match_header:=header.search(line)
			if not match_header: continue
			name=match_header.get_string(1)
			fields={}
			inside=line.ends_with("{")
		elif not inside:
			inside=line=="{"
			if not inside: name=""
		elif line in ["}","};","} ;"]:
			blocks+=1
			apply(config,path.get_base_dir(),name,fields)
			name=""
			inside=false
		else:
			for field in line.split(";",false):
				properties+=1
				var m:=prop.search(field)
				if not m: continue
				var key:=m.get_string(1).to_lower()+str(int(m.get_string(2)))
				var value:=m.get_string(3) if m.get_string(3) else m.get_string(4)
				fields[key]=value.strip_edges()

func apply(config,base:String,name:String,f:Dictionary) -> void:
	var target:String=f.get("mapto0",name).to_lower()
	if not target or target.length()>128: return
	var layer:={}
	var index:="0"
	for i in 4:
		if f.get("instancediffuse"+str(i),"").to_lower() in ["1","true"]:
			index=str(i)
			layer.instanceDiffuse=true
			break
		if not f.get("diffusemap"+index,"") or f.get("diffusemap"+index,"").to_lower().ends_with("/null.dds"):
			if f.has("diffusemap"+str(i)): index=str(i)
	var tint:=color(f.get("diffusecolor"+index,""))
	if tint: layer.baseColor=tint
	for pair in [["diffusemap","baseColorMap"],["normalmap","normalMap"]]:
		var ref:String=f.get(pair[0]+index,f.get(pair[0]+"0",""))
		if ref and not ref.to_lower().ends_with("/null.dds"): layer[pair[1]]=ref
	var power:String=f.get("specularpower"+index,"")
	if power.is_valid_float() and is_finite(power.to_float()):
		layer.roughnessFactor=clampf(sqrt(2.0/(maxf(0,power.to_float())+2)),.07,1)
	var alpha:bool=f.get("translucent0","").to_lower() in ["1","true"] and f.get("translucentblendop0","").to_lower()!="none"
	layer.alphaTest=f.get("alphatest0","").to_lower() in ["1","true"]
	config.paints[target]=[layer,base,alpha]
