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
	var result:=sample_region(key*CELLS,1,CELLS)
	if not result: return {}
	if pages.size()>=limit: pages.erase(pages.keys()[0])
	pages[key]=result
	return result

# Read a bounded number of rows from the original TER for every level of
# detail. A one-sample halo keeps lighting normals identical at shared edges.
func sample_region(start:Vector2i,stride:int,divisions:int) -> Dictionary:
	if stride<1 or divisions<1 or divisions>CELLS or start.x<0 or start.y<0: return {}
	var finish:=(start+Vector2i.ONE*stride*divisions).min(Vector2i.ONE*(size-1))
	if finish.x<=start.x or finish.y<=start.y: return {}
	var w:=ceili(float(finish.x-start.x)/stride)+1
	var h:=ceili(float(finish.y-start.y)/stride)+1
	var points:=PackedVector3Array()
	var paint:=PackedByteArray()
	var uv:=PackedVector2Array()
	var normals:=PackedVector3Array()
	points.resize(w*h)
	paint.resize(w*h)
	uv.resize(w*h)
	normals.resize(w*h)
	var factor:float=level.height/65536.0
	var left:=maxi(0,start.x-stride)
	var right:=mini(size-1,finish.x+stride)
	var width:=right-left+1
	var rows:=[]
	for j in range(-1,h+1):
		var z:=clampi(start.y+j*stride,0,size-1)
		file.seek(5+(left+z*size)*2)
		var data:=file.get_buffer(width*2)
		if data.size()!=width*2: return {}
		rows.append(data)
		if j<0 or j>=h: continue
		file.seek(5+2*size*size+left+z*size)
		var colors:=file.get_buffer(width)
		if colors.size()!=width: return {}
		for i in w:
			var x:=mini(finish.x,start.x+i*stride)
			var index:=j*w+i
			paint[index]=colors[x-left]
			points[index]=offset+Vector3(-x*step,data.decode_u16((x-left)*2)*factor,z*step)
			uv[index]=Vector2(x*step,(size-z)*step)
	for j in h:
		var low:=maxi(start.y+(j-1)*stride,0)
		var high:=mini(start.y+(j+1)*stride,size-1)
		var here:PackedByteArray=rows[j+1]
		for i in w:
			var x:=mini(finish.x,start.x+i*stride)
			var before:=maxi(x-stride,0)
			var after:=mini(x+stride,size-1)
			var dx:=(here.decode_u16((after-left)*2)-here.decode_u16((before-left)*2))*factor
			var dz:float=(rows[j+2].decode_u16((x-left)*2)-rows[j].decode_u16((x-left)*2))*factor
			normals[j*w+i]=Vector3(dx/((after-before)*step),1.0,-dz/((high-low)*step)).normalized()
	return {"w":w,"h":h,"points":points,"paint":paint,"uv":uv,"normals":normals}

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
	return emit_page(parent,page(key),materials,0)

func build_distant(parent:Node3D,tile:Vector3i,materials,divisions:int) -> bool:
	var start:=Vector2i(tile.x,tile.y)*CELLS
	var stride:=tile.z*CELLS/divisions
	return emit_page(parent,sample_region(start,stride,divisions),materials,stride)

func emit_page(parent:Node3D,d:Dictionary,materials,lod_stride:int) -> bool:
	if not d: return false
	var w:int=d.w
	var h:int=d.h
	var pts:PackedVector3Array=d.points
	var groups:={}
	var faces:=PackedVector3Array()
	for y in h-1:
		for x in w-1:
			var i:=y*w+x
			var slot:int=d.paint[i]
			if slot==255: continue
			if slot>=level.layers.size(): slot=-1
			if not groups.has(slot): groups[slot]=PackedInt32Array()
			var group:PackedInt32Array=groups[slot]
			for k in [i,i+w,i+1,i+1,i+w,i+1+w]:
				group.append(k)
				if not lod_stride: faces.append(pts[k])
	var mesh:=ArrayMesh.new()
	var normals:PackedVector3Array=d.normals
	var uv:PackedVector2Array=d.uv
	if lod_stride:
		# Short vertical edge skirts cover differing sample intervals. They
		# remain visual only, never creating walls at the edge of a road.
		var drop:=Vector3.DOWN*minf(level.height,maxf(1.0,step*lod_stride))
		# One lowered vertex per border sample, shared even across corners.
		# Index zero belongs to the original grid and marks an unused entry.
		var lower:=PackedInt32Array()
		lower.resize(w*h)
		for edge in [Vector3i(0,1,w),Vector3i((h-1)*w,1,w),Vector3i(0,w,h),Vector3i(w-1,w,h)]:
			for j in edge.z-1:
				var a:int=edge.x+j*edge.y
				var b:int=a+edge.y
				var inside_cell:=mini(a/w,h-2)*w+mini(a%w,w-2)
				var slot:int=d.paint[inside_cell]
				if slot==255: continue
				if slot>=level.layers.size(): slot=-1
				for k in [a,b]:
					if lower[k]: continue
					lower[k]=pts.size()
					pts.append(pts[k]+drop)
					uv.append(uv[k])
					normals.append(normals[k])
				var group:PackedInt32Array=groups[slot]
				for k in [a,b,lower[a],lower[a],b,lower[b]]: group.append(k)
	for slot in groups:
		var arrays:=[]
		arrays.resize(Mesh.ARRAY_MAX)
		var indices:PackedInt32Array=groups[slot]
		if groups.size()==1:
			arrays[Mesh.ARRAY_VERTEX]=pts
			arrays[Mesh.ARRAY_NORMAL]=normals
			arrays[Mesh.ARRAY_TEX_UV]=uv
		else:
			# Upload only vertices actually used by each material.
			var remap:={}
			var vertices:=PackedVector3Array()
			var directions:=PackedVector3Array()
			var coords:=PackedVector2Array()
			for j in indices.size():
				var k:=indices[j]
				if not remap.has(k):
					remap[k]=vertices.size()
					vertices.append(pts[k])
					directions.append(normals[k])
					coords.append(uv[k])
				indices[j]=remap[k]
			arrays[Mesh.ARRAY_VERTEX]=vertices
			arrays[Mesh.ARRAY_NORMAL]=directions
			arrays[Mesh.ARRAY_TEX_UV]=coords
		var paint:StandardMaterial3D=materials.material(level.layers[slot] if slot>=0 else "")
		if paint.detail_enabled: arrays[Mesh.ARRAY_TEX_UV2]=arrays[Mesh.ARRAY_TEX_UV]
		if paint.normal_enabled or paint.detail_enabled:
			var tangents:=PackedFloat32Array()
			var directions:PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
			tangents.resize(4*directions.size())
			for i in directions.size():
				var n:=directions[i]
				var tangent:=Vector3(-n.y,n.x,0).normalized()
				tangents[4*i]=tangent.x
				tangents[4*i+1]=tangent.y
				tangents[4*i+2]=tangent.z
				tangents[4*i+3]=-1.0
			arrays[Mesh.ARRAY_TANGENT]=tangents
		arrays[Mesh.ARRAY_INDEX]=indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		mesh.surface_set_material(mesh.get_surface_count()-1,paint)
	geometry(parent,mesh,faces)
	if lod_stride and parent.get_child_count():
		parent.get_child(0).cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return true
