extends RefCounted
## Static TSShape v31. https://documentation.beamng.com/modding/file_formats/cdae/
## The first present detail mesh of each object is its highest authored LOD.
const Stream=preload("res://mods/shape_stream.gd")
const AXES:=Basis(Vector3.LEFT,Vector3.BACK,Vector3.UP)
const SHAPE:=[20,24,4,4,4,4,8,12,8,12,4,12,12,8,12,8,12,8,52]
const MESH:=[12,8,8,4,12,1,12,4,16]
const MAX_BYTES:=96*1048576
var pack
var builder
var path:String
var stream:Stream
var materials:Array[String]=[]
var work:=0
var emitted:=0

static func header(raw:PackedByteArray) -> Dictionary:
	if raw.size()<9 or raw[0]!=31: return {}
	var size:=raw.decode_u32(4)
	if size<1 or size>262144 or size>raw.size()-8: return {}
	var reader:=Stream.new(raw.slice(8,8+size))
	var meta=reader.metadata()
	if not reader.valid or reader.at!=size or not meta is Dictionary: return {}
	if not meta.get("compression") is bool or not meta.get("bodysize") is int: return {}
	return meta

static func bounds(s:Stream) -> AABB:
	s.number()
	s.integer()
	s.number()
	s.number()
	s.numbers(3)
	var b:=s.numbers(6)
	var lo:=Vector3(b[0],b[1],b[2])
	var hi:=Vector3(b[3],b[4],b[5])
	if not s.valid or lo.min(hi)!=lo:
		s.valid=false
		return AABB()
	return Transform3D(AXES,Vector3.ZERO)*AABB(lo,hi-lo)

static func hint(raw:PackedByteArray) -> AABB:
	var meta:=header(raw)
	if not meta or meta.compression: return AABB()
	var s:=Stream.new(raw)
	s.at=8+raw.decode_u32(4)
	return bounds(s)

func fail(reason:String) -> bool:
	return pack.report.fail("CDAE · "+path.get_file().left(96)+" · "+reason)

func read(source,output,_settings,file:String) -> bool:
	pack=source
	builder=output
	path=file
	var limit:=mini(MAX_BYTES,pack.job.budget/4)
	var size:int=pack.byte_size(file)
	if size>limit or size<9 or not pack.job.headroom(size*4): return fail("размер или память")
	var raw:PackedByteArray=pack.bytes(file,limit)
	if raw.is_empty(): return false
	var meta:=header(raw)
	if not meta: return fail("ожидается кэш v31 с заголовком MessagePack")
	var offset:=8+raw.decode_u32(4)
	var length:int=meta.bodysize
	if length<=0 or length>limit or not pack.job.headroom(length*4): return fail("размер данных вне бюджета")
	if meta.compression:
		raw=raw.slice(offset).decompress(length,FileAccess.COMPRESSION_ZSTD)
		offset=0
	if raw.size()-offset!=length: return fail("несовпадение длины")
	stream=Stream.new(raw)
	stream.at=offset
	bounds(stream)
	var fields:=[]
	for i in SHAPE.size():
		fields.append(stream.vector(SHAPE[i],4096 if i in [0,1] else 2000000,i in [0,1,6,7]))
	if not stream.valid: return fail("повреждены таблицы формы")
	var names:Array[String]=[]
	for i in stream.count(16384):
		names.append(stream.string())
		if not stream.valid: return fail("таблица имён")
	var poses:=hierarchy(fields[0],fields[6],fields[7])
	if not stream.valid: return fail("неверная иерархия узлов")
	var meshes:=[]
	for i in stream.count(8192):
		if pack.job.cancelled(): return false
		var kind:=stream.integer()
		if kind==4:
			meshes.append([])
			continue
		if kind!=0 or stream.integer()!=1 or stream.integer()!=1 or stream.integer()!=-1:
			return fail("неподдерживаемая сетка, кадры или наследование")
		stream.numbers(6)
		stream.numbers(3)
		stream.number()
		var mesh:=[]
		for j in MESH.size():
			mesh.append(stream.vector(MESH[j],6000000 if j==7 else 1500000,j in [0,1,3,4,6,7]))
		var count:=stream.count(1500000)
		stream.integer()
		if not stream.valid or mesh[0].size()!=count*12 or mesh[1].size() not in [0,count*8] or mesh[4].size() not in [0,count*12] or mesh[3].size() not in [0,count*4]:
			return fail("повреждены атрибуты вершин")
		meshes.append(mesh)
	if stream.integer()!=0: return fail("анимационные последовательности пока не поддерживаются")
	if stream.at<raw.size():
		for i in stream.count(4096):
			materials.append(stream.string())
			for j in 4: stream.integer()
			stream.number()
			stream.number()
			if not stream.valid: break
	if not stream.valid or stream.at!=raw.size(): return fail("таблица материалов или конец данных")
	var objects:PackedByteArray=fields[1]
	var used:={}
	for i in range(0,objects.size(),24):
		var name:=objects.decode_s32(i)
		var count:=objects.decode_s32(i+4)
		var first:=objects.decode_s32(i+8)
		var node:=objects.decode_s32(i+12)
		if name<0 or name>=names.size() or node< -1 or node>=poses.size() or first<0 or count<0 or count>meshes.size()-first:
			return fail("ссылка объекта вне таблицы")
		if not output.accept(names[name]): continue
		for k in range(first,first+count):
			if used.has(k): return fail("пересечение диапазонов сеток")
			used[k]=true
			if not meshes[k]: continue
			var pose:Transform3D=poses[node] if node>=0 else Transform3D.IDENTITY
			if not emit_mesh(meshes[k],names[name],Transform3D(AXES,Vector3.ZERO)*pose): return false
			break
	return emitted>0 or fail("нет статических поверхностей")

func hierarchy(nodes:PackedByteArray,rot:PackedByteArray,pos:PackedByteArray) -> Array:
	var poses:=[]
	var count:=nodes.size()/20
	if rot.size()!=8*count or pos.size()!=12*count:
		stream.valid=false
		return poses
	for i in count:
		var parent:=nodes.decode_s32(i*20+4)
		var q:=Quaternion(rot.decode_s16(i*8),rot.decode_s16(i*8+2),rot.decode_s16(i*8+4),rot.decode_s16(i*8+6))
		var p:=Vector3(pos.decode_float(i*12),pos.decode_float(i*12+4),pos.decode_float(i*12+8))
		if parent< -1 or parent>=i or q.length_squared()<1 or not p.is_finite() or p.length()>150000:
			stream.valid=false
			return poses
		var pose:=Transform3D(Basis(q.normalized().inverse()),p)
		poses.append(poses[parent]*pose if parent>=0 else pose)
	return poses

func emit_mesh(mesh:Array,label:String,pose:Transform3D) -> bool:
	var vertices:PackedVector3Array=mesh[0].to_vector3_array()
	var normals:PackedVector3Array=mesh[4].to_vector3_array()
	var uv:PackedVector2Array=mesh[1].to_vector2_array()
	var prim:PackedByteArray=mesh[6]
	var indices:PackedInt32Array=mesh[7].to_int32_array()
	if prim.size()>4096*12 or not prim or not vertices: return fail("число примитивов")
	vertices=pose*vertices
	for i in normals.size(): normals[i]=pose.basis*normals[i]
	var previous:=0
	for k in range(0,prim.size(),12):
		if pack.job.cancelled(): return false
		var first:=prim.decode_u32(k)
		var count:=prim.decode_u32(k+4)
		var flags:=prim.decode_u32(k+8)
		var material:=flags&0x0fffffff
		if first<previous or count<3 or count%3 or count>indices.size()-first or (flags&0xc0000000)!=0:
			return fail("диапазон или тип примитива")
		previous=first+count
		var slot:=""
		if not (flags&0x10000000):
			if material>=materials.size(): return fail("не найден материал")
			slot=materials[material]
		var local:=indices.slice(first,previous)
		var lo:=vertices.size()
		var hi:=-1
		for index in local:
			if index<0 or index>=vertices.size(): return fail("индекс за пределами сетки")
			lo=mini(lo,index)
			hi=maxi(hi,index)
		work+=(hi-lo+1)*48+count*16
		if work>pack.job.budget/2: return fail("превышен бюджет поверхностей")
		if lo:
			for i in local.size(): local[i]-=lo
		var desc:Dictionary=builder.material(slot,{},path.get_base_dir())
		if mesh[3]: desc["colors"]=mesh[3].slice(lo*4,(hi+1)*4)
		if not builder.surface(label,vertices.slice(lo,hi+1),normals.slice(lo,hi+1) if normals else normals,
				uv.slice(lo,hi+1) if uv else uv,local,desc):
			return fail("поверхность не создана · "+label.left(72))
		emitted+=1
	return true
