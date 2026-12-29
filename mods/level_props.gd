extends RefCounted
## One shared model and collision shape per local DAE. Only nearby placements enter the tree.
const Dae=preload("res://mods/dae_reader.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
var vehicle:=preload("res://mods/beam_vehicle.gd").new()
var declared:={}
var transforms:={}
var groups:={}
var models:={}
var materials
var level
var pieces:=[]
var current:ArrayMesh
var remaining:=0
var placements:=0

func index(pages,paint) -> void:
	level=pages.level
	materials=paint
	remaining=mini(level.pack.job.budget/2,134217728)
	for prop in level.props:
		var key:Vector2i=pages.cell_key(level.xyz(prop[1].position))
		if not groups.has(key): groups[key]=[]
		groups[key].append(prop)

func accept(label:String) -> bool:
	var name:=label.to_lower()
	return not (name.begins_with("colmesh") or name.begins_with("collision") or name.begins_with("loscol"))

func material(label:String,desc:Dictionary,base:String) -> Dictionary:
	return {"label":label,"desc":desc,"base":base}

func surface(_label:String,pos:PackedVector3Array,normals:PackedVector3Array,uv:PackedVector2Array,indices:PackedInt32Array,mat:Dictionary) -> bool:
	var charge:=pos.size()*32+indices.size()*20
	if charge>remaining or not indices or not pos or pieces.size()>=16: return false
	if current.get_surface_count()>=96:
		pieces.append(current)
		current=ArrayMesh.new()
	remaining-=charge
	for p in pos:
		if not p.is_finite() or p.length()>50000: return false
	for n in normals:
		if not n.is_finite(): return false
	for v in uv:
		if not v.is_finite(): return false
	var arrays:=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=pos
	arrays[Mesh.ARRAY_INDEX]=indices
	if normals: arrays[Mesh.ARRAY_NORMAL]=normals
	if uv: arrays[Mesh.ARRAY_TEX_UV]=uv
	current.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var paint:StandardMaterial3D=materials.material(mat.label)
	if not paint.albedo_texture:
		var ref=mat.desc.get("baseColorMap","")
		if ref is String and ref:
			var texture:Texture2D=materials.image(mat.base.path_join(ref))
			if not texture: texture=materials.image(mat.base.path_join(ref.get_file()))
			if texture:
				paint=paint.duplicate()
				paint.albedo_color=Color.WHITE
				paint.albedo_texture=texture
	current.surface_set_material(current.get_surface_count()-1,paint)
	return true

func model(path:String) -> Array:
	if models.has(path): return models[path]
	models[path]=[]
	var pack=level.pack
	if remaining<=0 or pack.byte_size(path)>pack.job.budget*4-pack.zip.expanded_total: return []
	pieces=[]
	current=ArrayMesh.new()
	var original=pack.report
	pack.report=Report.new()
	var ok:=Dae.new().read(pack,self,self,path)
	var error:String=pack.report.error
	pack.report=original
	if not ok or error or not current.get_surface_count():
		original.warn("Пропущен объект окружения · "+path.get_file())
	else:
		pieces.append(current)
		for mesh in pieces:
			var shape:ConcavePolygonShape3D=mesh.create_trimesh_shape()
			if shape: shape.backface_collision=true
			models[path].append([mesh,shape])
	pieces=[]
	current=null
	return models[path]

func build(parent:Node3D,key:Vector2i) -> void:
	for entry in groups.get(key,[]):
		var obj:Dictionary=entry[1]
		var template:=model(entry[0])
		if not template: continue
		var scale= obj.get("scale",[1,1,1])
		if not level.pack.vector_ok(scale): continue
		var s:=Vector3(scale[0],scale[2],scale[1])
		if s.abs().length()>500 or absf(s.x*s.y*s.z)<.000001: continue
		var pose:=Transform3D(level.rotation(obj.get("rotationMatrix")).scaled_local(s),level.xyz(obj.position))
		for data in template:
			if obj.get("isRenderEnabled")!=false:
				var part:=MeshInstance3D.new()
				part.mesh=data[0]
				part.transform=pose
				parent.add_child(part)
			if data[1] and str(obj.get("collisionType","")).to_lower()!="none":
				var body:=StaticBody3D.new()
				var collider:=CollisionShape3D.new()
				collider.shape=data[1]
				body.transform=pose
				body.add_child(collider)
				parent.add_child(body)
		placements+=1
