extends RefCounted
## Read horizontal runs, not the whole heightfield. Shared edges come from identical samples.
const CELLS:=32
var level
var file:FileAccess
var pages:={}
var limit:=128
var size:int
var step:float
var offset:Vector3

func open(data) -> bool:
	level=data
	size=data.side
	step=data.step
	offset=data.offset
	file=FileAccess.open(data.cache,FileAccess.READ)
	return file!=null and file.get_length()>=5+3*size*size

func grid(p:Vector3) -> Vector2:
	return Vector2(offset.x-p.x,p.z-offset.z)/step

func cell_key(p:Vector3) -> Vector2i:
	return Vector2i((grid(p)/CELLS).floor())

func inside(key:Vector2i) -> bool:
	return key.x>=0 and key.y>=0 and key.x*CELLS<size-1 and key.y*CELLS<size-1

func page(key:Vector2i) -> Dictionary:
	if pages.has(key): return pages[key]
	if not inside(key): return {}
	var start:=key*CELLS
	var w:=mini(CELLS+1,size-start.x)
	var h:=mini(CELLS+1,size-start.y)
	var points:=PackedVector3Array()
	var paint:=PackedByteArray()
	var uv:=PackedVector2Array()
	var factor:float=level.height/65535.0
	for j in h:
		var row:=start.x+(start.y+j)*size
		file.seek(5+row*2)
		var data:=file.get_buffer(w*2)
		file.seek(5+2*size*size+row)
		var colors:=file.get_buffer(w)
		if data.size()!=w*2 or colors.size()!=w: return {}
		paint.append_array(colors)
		for i in w:
			var x:=(start.x+i)*step
			var z:=(start.y+j)*step
			points.append(offset+Vector3(-x,data.decode_u16(i*2)*factor,z))
			uv.append(Vector2(x,size*step-z))
	var result:={"w":w,"h":h,"points":points,"paint":paint,"uv":uv}
	if pages.size()>=limit: pages.erase(pages.keys()[0])
	pages[key]=result
	return result

func elevation(p:Vector3) -> float:
	var g:=grid(p)
	if g.x<0 or g.y<0 or g.x>=size-1 or g.y>=size-1: return NAN
	var page_data:=page(cell_key(p))
	if not page_data: return NAN
	var w:int=page_data.w
	var i:=int(g.x)%CELLS+w*(int(g.y)%CELLS)
	if page_data.paint[i]==255: return NAN
	var pts:PackedVector3Array=page_data.points
	var u:=g.x-floorf(g.x)
	var v:=g.y-floorf(g.y)
	if u+v<=1.0: return pts[i].y*(1-u-v)+pts[i+1].y*u+pts[i+w].y*v
	return pts[i+w+1].y*(u+v-1)+pts[i+1].y*(1-v)+pts[i+w].y*(1-u)

static func geometry(parent:Node3D,mesh:ArrayMesh,faces:PackedVector3Array) -> void:
	if mesh.get_surface_count():
		var part:=MeshInstance3D.new()
		part.mesh=mesh
		parent.add_child(part)
	if faces.is_empty(): return
	var shape:=ConcavePolygonShape3D.new()
	shape.backface_collision=true
	shape.set_faces(faces)
	var collider:=CollisionShape3D.new()
	collider.shape=shape
	var body:=StaticBody3D.new()
	body.add_child(collider)
	parent.add_child(body)

func build(parent:Node3D,key:Vector2i,materials) -> bool:
	var d:=page(key)
	if not d: return false
	var w:int=d.w
	var h:int=d.h
	var pts:PackedVector3Array=d.points
	var groups:={}
	var normals:=PackedVector3Array()
	var faces:=PackedVector3Array()
	for y in h:
		for x in w:
			var i:=y*w+x
			var dx:=pts[i+int(x<w-1)]-pts[i-int(x>0)]
			var dz:=pts[i+w*int(y<h-1)]-pts[i-w*int(y>0)]
			normals.append(dx.cross(dz).normalized())
			if x==w-1 or y==h-1 or d.paint[i]==255: continue
			var slot:int=d.paint[i]
			if slot>=level.layers.size(): slot=-1
			if not groups.has(slot): groups[slot]=PackedInt32Array()
			for k in [i,i+w,i+1,i+1,i+w,i+1+w]:
				groups[slot].append(k)
				faces.append(pts[k])
	var mesh:=ArrayMesh.new()
	for slot in groups:
		var arrays:=[]
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX]=pts
		arrays[Mesh.ARRAY_NORMAL]=normals
		arrays[Mesh.ARRAY_TEX_UV]=d.uv
		arrays[Mesh.ARRAY_INDEX]=groups[slot]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		mesh.surface_set_material(mesh.get_surface_count()-1,materials.material(level.layers[slot] if slot>=0 else ""))
	geometry(parent,mesh,faces)
	return true
