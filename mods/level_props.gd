extends RefCounted
## One shared model and collision data per local DAE. Only nearby placements enter the tree.
const Dae=preload("res://mods/dae_reader.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
var declared:={}
var transforms:={}
var groups:={}
var models:={}
var materials
var level
var pieces:=[]
var current:ArrayMesh
var collision_faces:=PackedVector3Array()
var remaining:=0
var placements:=0

func index(pages,paint) -> void:
	level=pages.level
	materials=paint
	remaining=mini(level.pack.job.budget/2,134217728)
	for prop in level.props:
		var obj:Dictionary=prop[1]
		var at:Transform3D=obj.get("_modrive_pose",Transform3D(Basis.IDENTITY,level.xyz(obj.position)))
		var key:Vector2i=pages.cell_key(at.origin)
		if not groups.has(key): groups[key]=[]
		groups[key].append(prop)

static func collision_label(label:String) -> bool:
	var name:=label.to_lower()
	return name.begins_with("colmesh") or name.begins_with("collision") or name.begins_with("col_") or name.begins_with("colbox") or (name.begins_with("col") and name.length()>3 and name.substr(3,1).is_valid_int())

func accept(label:String) -> bool:
	# LOS geometry is a different query-only channel, not physical collision.
	return not label.to_lower().begins_with("loscol")

func material(label:String,desc:Dictionary,base:String) -> Dictionary:
	return {"label":label,"desc":desc,"base":base}

# Build tangent frames only for material surfaces that use normal/detail maps.
static func make_tangents(pos:PackedVector3Array,normals:PackedVector3Array,uv:PackedVector2Array,indices:PackedInt32Array) -> PackedFloat32Array:
	var tangents:=PackedVector3Array()
	var bitangents:=PackedVector3Array()
	tangents.resize(pos.size())
	bitangents.resize(pos.size())
	for j in range(0,indices.size()-2,3):
		var a:=indices[j]
		var b:=indices[j+1]
		var c:=indices[j+2]
		var du:=uv[b]-uv[a]
		var dv:=uv[c]-uv[a]
		var det:=du.cross(dv)
		if absf(det)<.0000001: continue
		var t:=((pos[b]-pos[a])*dv.y-(pos[c]-pos[a])*du.y)/det
		var bt:=((pos[c]-pos[a])*du.x-(pos[b]-pos[a])*dv.x)/det
		for k in [a,b,c]:
			tangents[k]+=t
			bitangents[k]+=bt
	var result:=PackedFloat32Array()
	for i in pos.size():
		var n:=normals[i].normalized()
		var t:=tangents[i].slide(n).normalized()
		if not t: t=(Vector3.RIGHT if absf(n.x)<.9 else Vector3.FORWARD).slide(n).normalized()
		var hand:=-1.0 if n.cross(t).dot(bitangents[i])<0 else 1.0
		result.append_array(PackedFloat32Array([t.x,t.y,t.z,hand]))
	return result

func surface(label:String,pos:PackedVector3Array,normals:PackedVector3Array,uv:PackedVector2Array,indices:PackedInt32Array,mat:Dictionary) -> bool:
	var charge:=pos.size()*32+indices.size()*20
	if charge>remaining or not indices or not pos or pieces.size()>=16: return false
	for p in pos:
		if not p.is_finite() or p.length()>50000: return false
	for n in normals:
		if not n.is_finite(): return false
	for v in uv:
		if not v.is_finite(): return false
	for i in indices:
		if i<0 or i>=pos.size(): return false
	remaining-=charge
	if collision_label(label):
		for i in indices: collision_faces.append(pos[i])
		return true
	if current.get_surface_count()>=96:
		pieces.append(current)
		current=ArrayMesh.new()
	var arrays:=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=pos
	arrays[Mesh.ARRAY_INDEX]=indices
	if normals: arrays[Mesh.ARRAY_NORMAL]=normals
	if uv: arrays[Mesh.ARRAY_TEX_UV]=uv
	var paint:StandardMaterial3D=materials.material(mat.label,false,false,mat.desc,mat.base)
	if (paint.normal_enabled or paint.detail_enabled) and normals.size()==pos.size() and uv.size()==pos.size():
		if pos.size()*40>remaining: return false
		remaining-=pos.size()*16
		arrays[Mesh.ARRAY_TANGENT]=make_tangents(pos,normals,uv,indices)
	current.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	current.surface_set_material(current.get_surface_count()-1,paint)
	return true

func model(path:String) -> Dictionary:
	if models.has(path): return models[path]
	models[path]={}
	var pack=level.pack
	if remaining<=0 or pack.byte_size(path)>pack.job.budget*4-pack.zip.expanded_total:
		pack.report.warn("Пропущены модели окружения: исчерпан бюджет геометрии/распаковки.")
		return {}
	pieces=[]
	collision_faces=PackedVector3Array()
	current=ArrayMesh.new()
	var before:=remaining
	var original=pack.report
	pack.report=Report.new()
	var ok:=Dae.new().read(pack,self,self,path)
	var local=pack.report
	var error:String=local.error
	pack.report=original
	if not ok or error or (not current.get_surface_count() and pieces.is_empty() and collision_faces.is_empty()):
		remaining=before
		original.warn("Пропущен объект окружения · "+path.get_file()+(" · "+error.left(100) if error else ""))
	else:
		if current.get_surface_count(): pieces.append(current)
		var dedicated:ConcavePolygonShape3D
		if not collision_faces.is_empty():
			dedicated=ConcavePolygonShape3D.new()
			dedicated.backface_collision=true
			dedicated.set_faces(collision_faces)
		var data:={"meshes":pieces,"dedicated":dedicated,"visible_shapes":[],"bounds":AABB(),"has_bounds":false}
		for mesh in pieces:
			data.bounds=mesh.get_aabb() if not data.has_bounds else data.bounds.merge(mesh.get_aabb())
			data.has_bounds=true
		models[path]=data
	for note in local.notes:
		original.warn(path.get_file().left(96)+" · "+note.left(180))
	pieces=[]
	collision_faces=PackedVector3Array()
	current=null
	return models[path]

func add_collider(parent:Node3D,pose:Transform3D,shape:Shape3D,offset:=Vector3.ZERO) -> void:
	if not shape: return
	var body:=StaticBody3D.new()
	var collider:=CollisionShape3D.new()
	collider.shape=shape
	collider.position=offset
	body.transform=pose
	body.add_child(collider)
	parent.add_child(body)

func build(parent:Node3D,key:Vector2i,collision:=true) -> void:
	for entry in groups.get(key,[]):
		var obj:Dictionary=entry[1]
		var template:=model(entry[0])
		if not template: continue
		var pose:Transform3D=obj.get("_modrive_pose",Transform3D.IDENTITY)
		if level.enabled(obj.get("isRenderEnabled",true)):
			for mesh in template.meshes:
				var part:=MeshInstance3D.new()
				part.mesh=mesh
				part.transform=pose
				parent.add_child(part)
		if collision:
			var mode:=str(obj.get("collisionType","Collision Mesh")).to_lower()
			if mode=="bounds" and template.has_bounds:
				# An authored Bounds mode is a box collision only, never a visual substitute.
				var box:=BoxShape3D.new()
				box.size=template.bounds.size.max(Vector3.ONE*.001)
				add_collider(parent,pose,box,template.bounds.get_center())
			elif mode=="collision mesh" and template.dedicated:
				add_collider(parent,pose,template.dedicated)
			elif mode!="none":
				if mode=="collision mesh": level.pack.report.warn("Нет выделенной сетки коллизий у части TSStatic; используется видимая геометрия.")
				if template.visible_shapes.is_empty():
					for mesh in template.meshes:
						var shape:ConcavePolygonShape3D=mesh.create_trimesh_shape()
						if shape:
							shape.backface_collision=true
							template.visible_shapes.append(shape)
				if template.visible_shapes.is_empty():
					level.pack.report.warn("Нет геометрии для коллизии · "+str(entry[0]).get_file().left(96))
				for shape in template.visible_shapes: add_collider(parent,pose,shape)
		placements+=1
