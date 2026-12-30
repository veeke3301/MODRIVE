extends RefCounted
## Static TSShape v31. https://documentation.beamng.com/modding/file_formats/cdae/
## The first present detail mesh of each object is its highest authored LOD.
const Stream=preload("res://mods/shape_stream.gd")
const AXES:=Basis(Vector3.LEFT,Vector3.BACK,Vector3.UP)
const SHAPE:=[20,24,4,4,4,4,8,12,8,12,4,12,12,8,12,8,12,8,52]
const MESH:=[12,8,8,4,12,1,12,4,16]
const MIB:=1048576
const MAX_BYTES:=1024*MIB # offsets are stored in signed Vector2i
const MAX_ZSTD:=384*MIB
var pack
var builder
var config
var vehicle:=false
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

# Zstd single frame with an explicit size. Do not allocate based on
# bodysize alone. In Beam caches it can describe the compressed payload.
static func frame_size(raw:PackedByteArray,offset:int,limit:int) -> int:
	if offset<0 or raw.size()-offset<6 or raw.decode_u32(offset)!=0xfd2fb528: return 0
	var flags:=raw[offset+4]
	if flags&0x1b: return 0 # No dictionaries or reserved flags.
	var single:bool=bool(flags&32)
	var width:=1<<(flags>>6)
	if width==1 and not single: return 0
	var pos:=offset+5
	if not single:
		var window:=raw[pos]
		var base:=1<<(10+(window>>3))
		if base+base/8*(window&7)>limit: return 0
		pos+=1
	if pos>raw.size()-width: return 0
	match width:
		1: return raw[pos]
		2: return raw.decode_u16(pos)+256
		4: return raw.decode_u32(pos)
		_: return raw.decode_u64(pos)

func read(source,output,settings,file:String,raw:=PackedByteArray(),disk:FileAccess=null) -> bool:
	pack=source
	builder=output
	config=settings
	vehicle="vehicle" in config
	path=file
	var size:int=pack.byte_size(file)
	if size<9 or size>MAX_BYTES: return fail("длина файла вне диапазона · %d байт" % size)
	if not pack.job.headroom(MIB): return fail("недостаточно свободной ОЗУ для индекса")
	# A binary .dae can reuse the verified ZIP spool from DaeStream. Apply
	# the same disk-backed path to large .cdae entries, with one CRC pass.
	if not raw and not disk and size>=mini(8*MIB,pack.job.budget/4):
		var model:=preload("res://mods/model_file.gd").new()
		var ok:=model.open(pack,path) and convert_shape(raw,model.stream,size)
		model.close()
		return ok
	if not raw and not disk: raw=pack.bytes(path,size)
	return convert_shape(raw,disk,size)

func convert_shape(raw:PackedByteArray,disk:FileAccess,size:int) -> bool:
	stream=Stream.new(raw,disk)
	if stream.length!=size: return fail("неполный файл")
	# Read at most the metadata and the Zstd frame header before committing
	# memory to an untrusted payload. Uncompressed mesh data stays on disk.
	var prefix:=stream.block(0,mini(size,8+262144+14)) if disk else raw
	var meta:=header(prefix)
	if not meta: return fail("ожидается кэш v31 с заголовком MessagePack")
	var offset:=8+prefix.decode_u32(4)
	var length:int=meta.bodysize
	if length<=0: return fail("неверный размер данных")
	if meta.compression:
		var limit:=mini(MAX_ZSTD,pack.job.budget)
		var expanded:=frame_size(prefix,offset,limit)
		var packed:=size-offset
		if expanded<=0 or length not in [expanded,packed]:
			return fail("заголовок, окно или длина кадра Zstd")
		if maxi(expanded,packed)>limit:
			return fail("кадр Zstd %.1f → %.1f МиБ, лимит %.1f МиБ" % [packed/float(MIB),expanded/float(MIB),limit/float(MIB)])
		# Godot decodes a single Zstd buffer. Keep room for input, output
		# and decoder workspace, then release the input before indexing.
		var needed:=packed+2*expanded
		if not pack.job.headroom(needed): return fail("для Zstd нужно %.1f МиБ свободной ОЗУ" % (needed/float(MIB)))
		if pack.job.cancelled(): return false
		var bytes:=stream.block(offset,packed)
		if not stream.valid: return fail("неполный кадр Zstd")
		var body:=bytes.decompress(expanded,FileAccess.COMPRESSION_ZSTD)
		if body.size()!=expanded: return fail("ошибка распаковки Zstd")
		stream=Stream.new(body)
	else:
		if length!=size-offset: return fail("несовпадение длины")
		stream.at=offset
	if pack.job.cancelled(): return false
	bounds(stream)
	var fields:=[]
	for i in SHAPE.size():
		var keep:=i in [0,1,6,7]
		fields.append(stream.vector(SHAPE[i],4096 if keep else 2000000,keep))
	if not stream.valid: return fail("повреждены таблицы формы")
	var names:Array[String]=[]
	for i in stream.count(16384):
		names.append(stream.string())
		if not stream.valid or stream.text_bytes>pack.job.budget/16: return fail("таблица имён")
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
			mesh.append(stream.span(MESH[j],6000000 if j==7 else 1500000))
		var count:=stream.count(1500000)
		stream.integer()
		if not stream.valid or mesh[0].y!=count*12 or mesh[1].y not in [0,count*8] or mesh[4].y not in [0,count*12] or mesh[3].y not in [0,count*4]:
			return fail("повреждены атрибуты вершин")
		meshes.append(mesh)
	if stream.integer()!=0: return fail("анимационные последовательности пока не поддерживаются")
	if stream.at<stream.length:
		for i in stream.count(4096):
			materials.append(stream.string())
			for j in 4: stream.integer()
			stream.number()
			stream.number()
			if stream.text_bytes>pack.job.budget/16: return fail("объём имён материалов")
			if not stream.valid: break
	if not stream.valid or stream.at!=stream.length: return fail("таблица материалов или конец данных")
	var objects:PackedByteArray=fields[1]
	var used:={}
	# A cache may also contain disconnected, unreferenced authoring meshes.
	# Require a matching part catalogue and a real configuration, never
	# filter standalone models or map geometry by vehicle conventions.
	var only_declared:=false
	if vehicle and config.active_graph and config.parts and config.keep and config.declared.size()>config.keep.size():
		var known:=0
		for i in range(0,objects.size(),24):
			var id:=objects.decode_s32(i)
			if id>=0 and id<names.size() and config.declared.has(names[id].to_lower()): known+=1
		only_declared=known>objects.size()/48
	for i in range(0,objects.size(),24):
		var name:=objects.decode_s32(i)
		var count:=objects.decode_s32(i+4)
		var first:=objects.decode_s32(i+8)
		var node:=objects.decode_s32(i+12)
		if name<0 or name>=names.size() or node< -1 or node>=poses.size() or first<0 or count<0 or count>meshes.size()-first:
			return fail("ссылка объекта вне таблицы")
		if vehicle:
			if not config.accept(names[name],only_declared): continue
		elif not config.accept(names[name]): continue
		for k in range(first,first+count):
			if used.has(k): return fail("пересечение диапазонов сеток")
			used[k]=true
			if not meshes[k]: continue
			var mesh:=load_mesh(meshes[k])
			if not mesh: return false
			var pose:Transform3D=poses[node] if node>=0 else Transform3D.IDENTITY
			var label:=names[name]
			var copies:Array=config.transforms.get(label.to_lower(),[]) if vehicle else []
			for j in maxi(1,copies.size()):
				var placed:Transform3D=config.placement(label,j,pose) if vehicle else pose
				var display:=label if copies.size()<=1 else label+"_"+str(j)
				var replacements:Dictionary={}
				if vehicle:
					replacements=config.overrides.get(label.to_lower(),{}).get(j,{})
					if config.cockpit_meshes.has(label.to_lower()): display+="_interior"
				if vehicle: display=config.vehicle.label(label,j,display)
				if not emit_mesh(mesh,display,Transform3D(AXES,Vector3.ZERO)*placed,replacements): return false
			break
	return emitted>0 or vehicle or fail("нет статических поверхностей")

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

# Only the selected, highest detail mesh is held in addition to the index.
# Shared copies reuse its buffers. Preserve all original vertices and UVs.
func load_mesh(spans:Array) -> Array:
	var bytes:=0
	for i in [0,1,3,4,6,7]: bytes+=spans[i].y
	var limit:=mini(pack.job.budget,96*MIB)
	if bytes>limit:
		fail("сетка %.1f МиБ, лимит %.1f МиБ" % [bytes/float(MIB),limit/float(MIB)])
		return []
	if bytes>MIB and not pack.job.headroom(bytes*4):
		fail("для сетки нужно %.1f МиБ свободной ОЗУ" % (bytes*4/float(MIB)))
		return []
	var mesh:=[]
	mesh.resize(MESH.size())
	for i in [0,1,3,4,6,7]:
		if pack.job.cancelled(): return []
		mesh[i]=stream.block(spans[i].x,spans[i].y)
		if not stream.valid:
			fail("неполный блок сетки")
			return []
	return mesh

func emit_mesh(mesh:Array,label:String,pose:Transform3D,replacements:Dictionary) -> bool:
	var vertices:PackedVector3Array=mesh[0].to_vector3_array()
	var normals:PackedVector3Array=mesh[4].to_vector3_array()
	var uv:PackedVector2Array=mesh[1].to_vector2_array()
	var prim:PackedByteArray=mesh[6]
	var indices:PackedInt32Array=mesh[7].to_int32_array()
	if prim.size()>4096*12 or not prim or not vertices: return fail("число примитивов")
	vertices=pose*vertices
	if not pose.is_finite() or absf(pose.basis.determinant())<1.0e-14: return fail("вырожденная матрица")
	var normal_matrix:=pose.basis.inverse().transposed()
	for i in normals.size():
		if i%16384==0 and pack.job.cancelled(): return false
		normals[i]=(normal_matrix*normals[i]).normalized()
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
			slot=replacements.get(slot.to_lower(),slot)
		var local:=indices.slice(first,previous)
		var lo:=vertices.size()
		var hi:=-1
		for i in local.size():
			if i%16384==0 and pack.job.cancelled(): return false
			var index:=local[i]
			if index<0 or index>=vertices.size(): return fail("индекс за пределами сетки")
			lo=mini(lo,index)
			hi=maxi(hi,index)
		work+=(hi-lo+1)*48+count*16
		# The vehicle writer enforces its combined geometry and GLB limits.
		if not vehicle and work>pack.job.budget/2: return fail("превышен бюджет поверхностей")
		if lo:
			for i in local.size():
				if i%16384==0 and pack.job.cancelled(): return false
				local[i]-=lo
		# Map surfaces go to ArrayMesh (clockwise). Vehicles pass through
		# glTF (counterclockwise), whose importer reverses the winding.
		if vehicle!=(pose.basis.determinant()<0):
			for i in range(0,local.size(),3):
				if i%49152==0 and pack.job.cancelled(): return false
				var tmp:=local[i+1]
				local[i+1]=local[i+2]
				local[i+2]=tmp
		var desc:Dictionary=config.material(slot,{},path.get_base_dir())
		if mesh[3]: desc["colors"]=mesh[3].slice(lo*4,(hi+1)*4)
		if not builder.surface(label,vertices.slice(lo,hi+1),normals.slice(lo,hi+1) if normals else normals,
				uv.slice(lo,hi+1) if uv else uv,local,desc):
			return fail("поверхность не создана · "+label.left(72))
		emitted+=1
	return true
