extends SceneTree
## Optional. Supply a local level ZIP and an optional number of shapes.
const Pack=preload("res://mods/package_reader.gd")
const Cdae=preload("res://mods/cdae_reader.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
var triangles:=0
var materials:={}
var collisions:=0
var surfaces:=0
var inverted:=0

func accept(_label:String) -> bool: return true
func material(label:String,_desc:Dictionary,_base:String) -> Dictionary: return {"label":label}
func surface(name:String,pos:PackedVector3Array,normals:PackedVector3Array,uv:PackedVector2Array,ids:PackedInt32Array,m:Dictionary) -> bool:
	triangles+=ids.size()/3
	surfaces+=1
	if name.to_lower().begins_with("col"): collisions+=ids.size()/3
	materials[m.label]=true
	if normals:
		var dot:=(pos[ids[2]]-pos[ids[0]]).cross(pos[ids[1]]-pos[ids[0]]).dot(normals[ids[0]])
		if dot<0: inverted+=1
	return not pos.is_empty() and (not uv or uv.size()==pos.size())

func _init() -> void:
	var args:=OS.get_cmdline_user_args()
	var pack:=Pack.new()
	var report:=Report.new()
	if not args or not pack.open(args[0],"map",report,"",Pack.Job.new(true)):
		print(report.describe())
		quit(2)
		return
	var count:=0
	var failed:=0
	var max_count:=int(args[1]) if args.size()>1 else 100
	for file in pack.names:
		if file.get_extension().to_lower()!="cdae": continue
		if count>=max_count: break
		pack.report=Report.new()
		if not Cdae.new().read(pack,self,self,file):
			if failed<10: print("FAIL ",file," ",pack.report.describe())
			failed+=1
		count+=1
	print("shapes=",count," errors=",failed," surfaces=",surfaces," triangles=",triangles," collision_triangles=",collisions," materials=",materials.size()," opposite_normals=",inverted)
	quit(1 if failed or not triangles else 0)
