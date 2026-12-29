extends SceneTree
# Original synthetic 32-cell TER. Skirt indices may be shared, but every
# drawn edge, hole and material must survive surface compaction.
const Terrain=preload("res://mods/terrain_pages.gd")
var mat:=StandardMaterial3D.new()
var checks:=0
var failures:=0

func material(_slot:String) -> StandardMaterial3D: return mat

func expect(ok:bool,label:String) -> void:
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)

func check_tile(terrain,divisions:int,split:bool) -> void:
	var node:=Node3D.new()
	var stride:=32/divisions
	var d:Dictionary=terrain.sample_region(Vector2i.ZERO,stride,divisions)
	if split:
		d.paint[0]=255
		d.paint[1]=1
	expect(terrain.emit_page(node,d,self,stride),"emit distant tile")
	expect(node.get_child_count()==1 and node.get_child(0) is MeshInstance3D,"visual only")
	var mesh:ArrayMesh=node.get_child(0).mesh
	expect(mesh.get_surface_count()==(2 if split else 1),"surface count")
	var triangles:=0
	var valid:=true
	var lowered:={}
	for slot in mesh.get_surface_count():
		var arrays:=mesh.surface_get_arrays(slot)
		var points:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
		var tangents:PackedFloat32Array=arrays[Mesh.ARRAY_TANGENT]
		var indices:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
		triangles+=indices.size()/3
		if not split:
			expect(points.size()==(divisions+1)**2+4*divisions,"one lowered vertex per border sample")
		valid=valid and arrays[Mesh.ARRAY_TEX_UV]==arrays[Mesh.ARRAY_TEX_UV2]
		valid=valid and tangents.size()==4*points.size()
		for i in points.size():
			var p:=points[i]
			if p.y<0:
				valid=valid and p.y==-stride and (p.x==0 or p.x==-32 or p.z==0 or p.z==32)
				lowered[p]=true
			valid=valid and tangents[4*i]<-0.99 and tangents[4*i+3]<0
		for k in indices:
			if k<0 or k>=points.size() or (split and points[k]==Vector3.ZERO): valid=false
	expect(valid,"indices, skirt depth, tangent orientation and detail UV")
	expect(lowered.size()==4*divisions-(1 if split else 0),"unique lowered positions including corners")
	expect(triangles==2*(divisions**2+4*divisions-(3 if split else 0)),"preserve all triangles except hole and its two skirts")
	node.free()

func _init() -> void:
	mat.normal_enabled=true
	mat.detail_enabled=true
	var path:="user://terrain-buffers.terrain"
	var file:=FileAccess.open(path,FileAccess.WRITE)
	var data:=PackedByteArray()
	data.resize(5+3*33*33)
	data[0]=9
	data.encode_u32(1,33)
	file.store_buffer(data)
	file.close()
	var terrain:=Terrain.new()
	expect(terrain.open({"side":33,"step":1.0,"offset":Vector3.ZERO,"cache":path,"height":128.0,"layers":["rock","sand"]}),"open TER")
	for divisions in [8,16]:
		check_tile(terrain,divisions,false)
		check_tile(terrain,divisions,true)
	terrain.file.close()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("Terrain buffers: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)
