extends RefCounted
## One shared model and collision data per local DAE/CDAE. Only nearby placements enter the tree.
const Cdae=preload("res://mods/cdae_reader.gd")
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
var forest_placements:=0
var colored:={}
var triangles:=0
var active:={}
var owners:={}
var residents:={}
var forest_owners:={}
var charges:={}
var world_id:=0

# Use shape bounds, not only the pivot. A single road/bridge can cross many
# terrain cells. The prefix only influences scheduling; all models are checked
# again by the normal archive reader before rendering or building collisions.
static func schedule(data) -> void:
	var hints:={}
	for entry in data.props:
		var file:String=entry[0]
		if file.get_extension().to_lower()!="cdae": continue
		if data.pack.job.cancelled(): return
		if not hints.has(file):
			hints[file]=Cdae.hint(data.pack.zip.cdae_hint(file))
		var box:AABB=hints[file]
		if box.size!=Vector3.ZERO: entry[1]["_shape_box"]=entry[1]._modrive_pose*box

func retain_forest(file:String,key:Vector2i) -> void:
	residents[file]=int(residents.get(file,0))+1
	if not forest_owners.has(key): forest_owners[key]=[]
	forest_owners[key].append(file)

func release_model(file:String) -> void:
	residents[file]-=1
	if residents[file]>0: return
	residents.erase(file)
	if charges.has(file):
		remaining+=charges[file][0]
		triangles-=charges[file][1]
		charges.erase(file)
		models.erase(file)

func release(key:Vector2i) -> void:
	for file in forest_owners.get(key,[]): release_model(file)
	forest_owners.erase(key)
	for id in owners.get(key,[]):
		var item:Dictionary=active[id]
		item.count-=1
		if item.count: continue
		item.node.free()
		active.erase(id)
		release_model(item.file)
	owners.erase(key)

func index(pages,paint) -> void:
	level=pages.level
	materials=paint
	remaining=mini(level.pack.job.budget/2,134217728)
	var refs:=0
	for id in level.props.size():
		var prop:Array=level.props[id]
		var obj:Dictionary=prop[1]
		var at:Transform3D=obj.get("_modrive_pose",Transform3D(Basis.IDENTITY,level.xyz(obj.position)))
		var key:Vector2i=pages.cell_key(at.origin)
		var low:=key
		var high:=key
		if obj.has("_shape_box") and world_id!=0:
			var box:AABB=obj._shape_box
			var a:Vector2i=pages.cell_key(box.position)
			var b:Vector2i=pages.cell_key(box.end)
			low=a.min(b).max(Vector2i.ZERO)
			high=a.max(b).min(Vector2i.ONE*((pages.size-2)/pages.CELLS))
			var span:=high-low+Vector2i.ONE
			if span.x<=0 or span.y<=0: continue
			if span.x*span.y>4096 or refs+span.x*span.y>level.pack.job.budget/256:
				level.pack.report.warn("Слишком большой охват объекта · загрузка по точке привязки.")
				low=key
				high=key
		for x in range(low.x,high.x+1):
			for y in range(low.y,high.y+1):
				var cell:=Vector2i(x,y)
				if not groups.has(cell): groups[cell]=PackedInt32Array()
				groups[cell].append(id)
				refs+=1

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
	if (normals and normals.size()!=pos.size()) or (uv and uv.size()!=pos.size()): return false
	var charge:=pos.size()*(52 if mat.has("colors") else 36)+indices.size()*20
	var cap:=int(level.pack.job.limits.get("polygons",0))
	if cap>0 and triangles+indices.size()/3>cap:
		return level.pack.report.fail("Превышен предел треугольников окружения · %d."%cap)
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
	triangles+=indices.size()/3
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
	if mat.has("colors") and mat.colors.size()==pos.size()*4:
		var colors:=PackedColorArray()
		var tint:PackedByteArray=mat.colors
		colors.resize(pos.size())
		for i in pos.size():
			colors[i]=Color8(tint[4*i],tint[4*i+1],tint[4*i+2],tint[4*i+3])
		arrays[Mesh.ARRAY_COLOR]=colors
		# A non-coloured surface can use the same material. Leave it intact.
		if not colored.has(paint):
			var copy:=paint.duplicate() as StandardMaterial3D
			copy.vertex_color_use_as_albedo=true
			colored[paint]=copy
		paint=colored[paint]
	current.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	current.surface_set_material(current.get_surface_count()-1,paint)
	return true

func model(path:String) -> Dictionary:
	if models.has(path): return models[path]
	models[path]={}
	var pack=level.pack
	if remaining<=0 or pack.byte_size(path)>pack.job.budget*4-pack.zip.expanded_total:
		pack.report.omitted("Пропущены модели окружения: исчерпан бюджет геометрии/распаковки.")
		return {}
	pieces=[]
	collision_faces=PackedVector3Array()
	current=ArrayMesh.new()
	var before:=remaining
	var old_count:=triangles
	var original=pack.report
	pack.report=Report.new()
	var reader=Cdae.new() if path.get_extension().to_lower()=="cdae" else Dae.new()
	var ok:bool=reader.read(pack,self,self,path)
	var local=pack.report
	var error:String=local.error
	pack.report=original
	if not ok or error or (not current.get_surface_count() and pieces.is_empty() and collision_faces.is_empty()):
		remaining=before
		triangles=old_count
		original.omitted("Пропущен объект окружения · "+path.get_file()+(" · "+error.left(100) if error else ""))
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
		charges[path]=[before-remaining,triangles-old_count]
	if local.partial: original.partial=true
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

func build(chunk:Node3D,key:Vector2i,collision:=true) -> void:
	if world_id!=0: owners[key]=[]
	for id in groups.get(key,[]):
		var entry:Array=level.props[id]
		if active.has(id):
			active[id].count+=1
			owners[key].append(id)
			continue
		var obj:Dictionary=entry[1]
		var template:=model(entry[0])
		if not template: continue
		var parent:=chunk
		if world_id!=0:
			parent=Node3D.new()
			instance_from_id(world_id).add_child(parent)
			active[id]={"file":entry[0],"node":parent,"count":1}
			owners[key].append(id)
			residents[entry[0]]=int(residents.get(entry[0],0))+1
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
	if level is Object and level.get("forest") and level.forest.count: build_forest(chunk,key,collision)

func build_forest(parent:Node3D,key:Vector2i,collision:=true) -> void:
	var pack=level.pack
	var rows:Dictionary=level.forest.instances(key,pack.job,pack.report)
	var room:=mini(32*1048576,pack.job.budget/16)
	var colliders:StaticBody3D
	for id in rows:
		if pack.report.error or pack.job.cancelled(): return
		var descriptor:Dictionary=level.forest.shapes[id]
		var template:=model(descriptor.file)
		if not template: continue
		if world_id!=0: retain_forest(descriptor.file,key)
		var poses:Array=rows[id]
		var shapes:=[]
		var center:=Vector3.ZERO
		if collision:
			var mode:String=descriptor.mode
			if mode=="bounds" and template.has_bounds:
				var box:=BoxShape3D.new()
				box.size=template.bounds.size.max(Vector3.ONE*.001)
				center=template.bounds.get_center()
				shapes.append(box)
			elif mode in ["dedicated","collision mesh"] and template.dedicated:
				shapes.append(template.dedicated)
			elif mode in ["collision mesh","visible mesh","visible mesh final"]:
				if template.visible_shapes.is_empty():
					for mesh in template.meshes:
						var shape:ConcavePolygonShape3D=mesh.create_trimesh_shape()
						if shape:
							shape.backface_collision=true
							template.visible_shapes.append(shape)
				shapes=template.visible_shapes
		var cost:int=template.meshes.size()*(2048+poses.size()*128)+shapes.size()*poses.size()*2048
		if cost>room or not pack.job.headroom(cost):
			pack.report.warn("Forest · мало памяти для плотного участка "+str(key))
			continue
		room-=cost
		for mesh in template.meshes:
			var batch:=MultiMesh.new()
			batch.transform_format=MultiMesh.TRANSFORM_3D
			batch.mesh=mesh
			batch.instance_count=poses.size()
			for i in poses.size(): batch.set_instance_transform(i,poses[i])
			var part:=MultiMeshInstance3D.new()
			part.multimesh=batch
			parent.add_child(part)
		for shape in shapes:
			if not colliders:
				colliders=StaticBody3D.new()
				parent.add_child(colliders)
			for pose in poses:
				var collider:=CollisionShape3D.new()
				collider.shape=shape
				collider.transform=pose.translated_local(center)
				colliders.add_child(collider)
		if template.meshes or shapes: forest_placements+=poses.size()
