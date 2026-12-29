extends RefCounted
## Literal-only reader for old Beam material blocks. No expressions,
## callbacks, includes or external reads. Paths go through package lookup.
const MAX_BYTES:=2097152
var remaining:=MAX_BYTES
var blocks:=0
var properties:=0
var header:=RegEx.new()
var prop:=RegEx.new()
var tokens:=RegEx.new()

func _init() -> void:
	header.compile('(?i)^\\s*(?:singleton|new)\\s+(Material|TerrainMaterial)\\s*\\(\\s*([a-z0-9_\\-.]{1,128})(?:\\s*:\\s*[a-z0-9_\\-.]{1,128})?\\s*\\)\\s*$')
	prop.compile('(?is)^\\s*(mapTo|internalName|diffuseMap|normalMap|diffuseColor|instanceDiffuse|translucent|translucentBlendOp|alphaTest|alphaRef|specularPower|doubleSided|opacityFactor|detailMap|detailSize|diffuseSize|baseColorBaseTex|baseColorDetailTex|baseColorDetailTexSize|normalDetailTex|roughnessMap|metallicMap|opacityMap|ambientOcclusionMap|emissiveMap)(?:\\s*\\[\\s*([0-3])\\s*\\])?\\s*=\\s*(?:"([^"\\r\\n]{0,768})"|(true|false|[-+0-9.e]+))\\s*$')
	# Skip comments before recognizing delimiters. Quoted paths may include
	# semicolons and braces without starting a new material or assignment.
	tokens.compile('(?s)"(?:[^"\\\\]|\\\\.)*"|//[^\\r\\n]*|/\\*.*?\\*/|[;{}]')

static func color(text:String) -> Array:
	var values:=text.replace("\t"," ").replace(","," ").split(" ",false)
	if values.size() not in [3,4]: return []
	var rgba:=[1.0,1.0,1.0,1.0]
	for i in values.size():
		if not values[i].is_valid_float() or not is_finite(values[i].to_float()): return []
		rgba[i]=clampf(values[i].to_float(),0,1)
	return rgba

# Accept both line-oriented TorqueScript exports and compact blocks. Unknown
# statements, nested blocks and inheritance are never executed nor resolved.
func records(pack,path:String) -> Array:
	var result:=[]
	var size:int=pack.byte_size(path)
	if size<1 or size>remaining:
		pack.report.warn("Слишком большое описание материалов · "+path)
		return result
	remaining-=size
	var data:String=pack.bytes(path,MAX_BYTES).get_string_from_utf8().trim_prefix("\ufeff")
	var name:=""
	var kind:=""
	var fields:={}
	var depth:=0
	var offset:=0
	var statement:=""
	while offset<data.length():
		if blocks>=2048 or properties>=40000 or pack.job.cancelled(): return result
		var hit:=tokens.search(data,offset)
		if not hit: break
		statement+=data.substr(offset,hit.get_start()-offset)
		offset=hit.get_end()
		var tok:=hit.get_string()
		if tok.begins_with('"'):
			statement+=tok
		elif tok.begins_with("//") or tok.begins_with("/*"):
			statement+=" "
		elif tok=="{":
			if depth==0:
				var m:=header.search(statement) if statement.length()<4096 else null
				name=m.get_string(2) if m else ""
				kind=m.get_string(1) if m else ""
				fields={}
			depth+=1
			statement=""
		elif tok=="}":
			if depth==1 and name:
				blocks+=1
				result.append([name,fields,kind.to_lower()])
				name=""
			depth=maxi(depth-1,0)
			statement=""
		elif tok==";":
			if depth==1 and name:
				properties+=1
				var m:=prop.search(statement) if statement.length()<4096 else null
				if m:
					var key:=m.get_string(1).to_lower()+str(int(m.get_string(2)))
					fields[key]=(m.get_string(3) if m.get_string(3) else m.get_string(4)).strip_edges()
			statement=""
		# Bound an unknown giant statement: it cannot match the literal grammar.
		if statement.length()>4096: statement="<unsupported>"
	return result

static func flag(f:Dictionary,key:String) -> bool:
	return str(f.get(key,"")).to_lower() in ["1","true"]

static func literal_number(f:Dictionary,key:String):
	var value:String=f.get(key,"")
	if value.is_valid_float() and is_finite(value.to_float()): return value.to_float()
	return null

static func non_null_map(value:String) -> bool:
	return not value.is_empty() and value.replace("\\","/").get_file().to_lower() not in ["null.dds","null.png"]

func layer(f:Dictionary) -> Dictionary:
	var out:={}
	var index:="0"
	for i in 4:
		if flag(f,"instancediffuse"+str(i)):
			index=str(i)
			out.instanceDiffuse=true
			break
		if not non_null_map(f.get("diffusemap"+index,"")) and non_null_map(f.get("diffusemap"+str(i),"")): index=str(i)
	var tint:=color(f.get("diffusecolor"+index,""))
	if tint: out.baseColor=tint
	for pair in [["diffusemap","baseColorMap"],["normalmap","normalMap"],["detailmap","detailMap"],
			["basecolorbasetex","baseColorBaseTex"],["basecolordetailtex","baseColorDetailTex"],["normaldetailtex","normalDetailTex"],
			["roughnessmap","roughnessMap"],["metallicmap","metallicMap"],["opacitymap","opacityMap"],
			["ambientocclusionmap","ambientOcclusionMap"],["emissivemap","emissiveMap"]]:
		var ref:String=f.get(pair[0]+index,f.get(pair[0]+"0",""))
		if not non_null_map(ref): ref=f.get(pair[0]+"0","")
		if non_null_map(ref): out[pair[1]]=ref
	var power=literal_number(f,"specularpower"+index)
	if power!=null: out.roughnessFactor=clampf(sqrt(2.0/(maxf(0,power)+2)),.07,1)
	for pair in [["alpharef0","alphaRef"],["opacityfactor0","opacityFactor"],["diffusesize0","diffuseSize"],
			["detailsize0","detailSize"],["basecolordetailtexsize0","baseColorDetailTexSize"]]:
		var n=literal_number(f,pair[0])
		if n!=null: out[pair[1]]=n
	out.translucent=flag(f,"translucent0") and str(f.get("translucentblendop0","")).to_lower()!="none"
	out.alphaTest=flag(f,"alphatest0")
	if f.has("doublesided0"): out.doubleSided=flag(f,"doublesided0")
	if f.has("translucentblendop0"): out.translucentBlendOp=f.translucentblendop0
	return out

# The same parser now handles both vehicle and level material declarations.
func read(config,path:String) -> void:
	for entry in records(config.pack,path):
		if entry[2]!="material": continue
		apply(config,path.get_base_dir(),entry[0],entry[1])

func apply(config,base:String,name:String,f:Dictionary) -> void:
	var target:String=f.get("mapto0",name).to_lower()
	if not target or target.length()>128: return
	var desc:=layer(f)
	config.paints[target]=[desc,base,desc.translucent]

func read_level(pack,path:String) -> Dictionary:
	var result:={}
	for entry in records(pack,path):
		var f:Dictionary=entry[1]
		var desc:=layer(f)
		desc["_modrive_base"]=path.get_base_dir()
		for alias in [entry[0],f.get("mapto0",""),f.get("internalname0","")]:
			if alias and alias.length()<=128: result[alias.to_lower()]=desc
	return result
