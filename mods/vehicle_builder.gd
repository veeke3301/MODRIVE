extends RefCounted
## Writers see only bounded typed arrays. No source path, script or URI becomes a glTF reference.
const Textures = preload("res://mods/texture_converter.gd")
var pack
var report
var binary := PackedByteArray()
var doc := {"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[]}],"nodes":[],"meshes":[],
	"materials":[],"buffers":[],"bufferViews":[],"accessors":[],"images":[],"textures":[]}
var materials := {}
var textures := {}
var image_limits
var elements := 0

func _init(source) -> void:
	pack=source
	report=source.report
	image_limits=Textures.new(source.job)

func view(bytes:PackedByteArray) -> int:
	while binary.size()%4: binary.append(0)
	doc.bufferViews.append({"buffer":0,"byteOffset":binary.size(),"byteLength":bytes.size()})
	binary.append_array(bytes)
	return doc.bufferViews.size()-1

func accessor(bytes:PackedByteArray, count:int, kind:String, component:=5126) -> int:
	doc.accessors.append({"bufferView":view(bytes),"componentType":component,"count":count,"type":kind})
	return doc.accessors.size()-1

# Some exporters stop the block-compressed mip chain at 4x4. Decode the
# full-resolution level on its own. Godot builds fresh mipmaps on upload.
static func base_dds(raw:PackedByteArray, dims:Vector2i) -> PackedByteArray:
	var fourcc:=raw.decode_u32(84)
	var start:=128
	var block:=0
	match fourcc:
		0x31545844,0x31495441,0x55344342: block=8 # DXT1, ATI1, BC4U
		0x33545844,0x35545844,0x32495441,0x55354342: block=16
		0x30315844:
			if raw.size()<148 or raw.decode_u32(132)!=3 or raw.decode_u32(136)&4 or raw.decode_u32(140)!=1: return PackedByteArray()
			start=148
			match raw.decode_u32(128):
				71,72,80,81: block=8
				74,75,77,78,83,84,95,96,98,99: block=16
	if not block: return raw
	var end:=start+((dims.x+3)/4)*((dims.y+3)/4)*block
	if end>raw.size(): return PackedByteArray()
	var base:=raw.slice(0,end)
	base.encode_u32(8,(base.decode_u32(8)&~0x20008)|0x80000)
	base.encode_u32(20,end-start)
	base.encode_u32(28,1)
	base.encode_u32(108,0x1000)
	return base

func decode_image(key:String, raw:PackedByteArray, palette:=false) -> Image:
	var dds:=raw.size()>=128 and raw.decode_u32(0)==0x20534444
	var dims:=Textures.dimensions(raw)
	if dds:
		dims=Vector2i(raw.decode_u32(16),raw.decode_u32(12))
		if raw.decode_u32(4)!=124 or raw.decode_u32(24)>1 or raw.decode_u32(28)>16 or raw.decode_u32(112)!=0:
			dims=Vector2i.ZERO
		if raw.decode_u32(84)==0x30315844 and (raw.size()<148 or raw.decode_u32(140)!=1): dims=Vector2i.ZERO
	if dims.x<=0 or dims.y<=0 or dims.x>Textures.LIMIT or dims.y>Textures.LIMIT:
		report.warn("Не читается 2D-текстура · "+key)
		return null
	if palette and maxi(dims.x,dims.y)>64: return null
	if not image_limits.can_decode(dims) or doc.images.size()>=256:
		report.warn("Исчерпан бюджет текстур · "+key)
		return null
	var pic:=Image.new()
	var result:int
	if dds:
		var level:=base_dds(raw,dims)
		if level.is_empty():
			report.warn("Повреждён базовый слой DDS · "+key)
			return null
		result=pic.load_dds_from_buffer(level)
		if result==OK and pic.is_compressed(): result=pic.decompress()
	else:
		result=pic.load_png_from_buffer(raw) if raw[0]==137 else pic.load_jpg_from_buffer(raw)
	if result!=OK or pic.get_size()!=dims:
		report.warn("Пропущена несовместимая текстура · "+key)
		return null
	return pic

# Palette masks with a single RGB primary choose one vehicle paint.
# Do not sample one pixel and silently recolor a multi-layer material.
func solid_channel(key:String,raw:PackedByteArray) -> int:
	var pic:=decode_image(key,raw,true)
	if not pic: return -1
	var first:=pic.get_pixel(0,0)
	var index:=[Color.RED,Color.GREEN,Color.BLUE].find(first)
	if index<0: return -1
	for y in pic.get_height():
		for x in pic.get_width():
			if pic.get_pixel(x,y)!=first: return -1
	return index

func image(key:String, raw:PackedByteArray) -> int:
	if textures.has(key): return textures[key]
	textures[key]=-1
	var pic:=decode_image(key,raw)
	if not pic: return -1
	var dds:=raw.size()>=128 and raw.decode_u32(0)==0x20534444
	if dds:
		pic.convert(Image.FORMAT_RGBA8)
		raw=pic.save_png_to_buffer()
	if raw.is_empty() or binary.size()+raw.size()>pack.job.budget:
		report.warn("Не хватает памяти для текстуры · "+key)
		return -1
	var idx:int=doc.images.size()
	doc.images.append({"bufferView":view(raw),"mimeType":"image/png" if raw[0]==137 else "image/jpeg"})
	doc.textures.append({"source":idx})
	textures[key]=idx
	return idx

func material(m:Dictionary) -> int:
	var key:=JSON.stringify(m)
	if materials.has(key): return materials[key]
	var pbr:={"baseColorFactor":m.get("color",[1,1,1,1]),"metallicFactor":m.get("metal",0.0),
		"roughnessFactor":m.get("rough",0.58)}
	var out:={"name":m.get("name","Paint"),"doubleSided":true,"pbrMetallicRoughness":pbr}
	if m.get("diffuse",-1)>=0: pbr["baseColorTexture"]={"index":m.diffuse}
	if m.get("normal",-1)>=0: out["normalTexture"]={"index":m.normal}
	if m.get("alpha",false) or pbr.baseColorFactor[3]<1: out["alphaMode"]="BLEND"
	elif m.get("cut",false): out["alphaMode"]="MASK"
	materials[key]=doc.materials.size()
	doc.materials.append(out)
	return materials[key]

func surface(label:String, pos:PackedVector3Array, normals:PackedVector3Array, uv:PackedVector2Array,
		indices:PackedInt32Array, mat:Dictionary) -> bool:
	if pack.job.cancelled(): return report.fail("Импорт отменён.")
	elements+=pos.size()+normals.size()+uv.size()+indices.size()
	if elements>12000000 or doc.meshes.size()>=2048 or binary.size()+pos.size()*32+indices.size()*4>pack.job.budget:
		return report.fail("Модель превышает бюджет геометрии · "+label)
	if pos.is_empty() or indices.is_empty() or indices.size()%3 or normals.size() not in [0,pos.size()] or uv.size() not in [0,pos.size()]:
		return report.fail("Некорректная поверхность · "+label)
	var lo:=pos[0]
	var hi:=lo
	for i in pos.size():
		if not pos[i].is_finite() or (normals and not normals[i].is_finite()) or (uv and not uv[i].is_finite()):
			return report.fail("Некорректные координаты · "+label)
		lo=lo.min(pos[i])
		hi=hi.max(pos[i])
	for index in indices:
		if index<0 or index>=pos.size(): return report.fail("Индекс за границей сетки · "+label)
	var xyz:=accessor(pos.to_byte_array(),pos.size(),"VEC3")
	doc.accessors[xyz]["min"]=[lo.x,lo.y,lo.z]
	doc.accessors[xyz]["max"]=[hi.x,hi.y,hi.z]
	var attrs:={"POSITION":xyz}
	if normals: attrs["NORMAL"]=accessor(normals.to_byte_array(),normals.size(),"VEC3")
	if uv: attrs["TEXCOORD_0"]=accessor(uv.to_byte_array(),uv.size(),"VEC2")
	var part:={"attributes":attrs,"indices":accessor(indices.to_byte_array(),indices.size(),"SCALAR",5125),"material":material(mat)}
	var name:=label.left(100).validate_node_name()
	doc.scenes[0].nodes.append(doc.nodes.size())
	doc.nodes.append({"mesh":doc.meshes.size(),"name":name})
	doc.meshes.append({"primitives":[part],"name":name})
	return true

func build() -> PackedByteArray:
	if not doc.meshes:
		report.fail("В выбранной комплектации нет видимых треугольных сеток.")
		return PackedByteArray()
	while binary.size()%4: binary.append(0)
	doc.buffers.append({"byteLength":binary.size()})
	if not doc.images:
		doc.erase("images")
		doc.erase("textures")
	var header:=JSON.stringify(doc).to_utf8_buffer()
	while header.size()%4: header.append(32)
	var size:=28+header.size()+binary.size()
	if size>pack.job.budget:
		report.fail("Недостаточно памяти для сконвертированной модели.")
		return PackedByteArray()
	var glb:=PackedInt32Array([0x46546c67,2,size,header.size(),0x4e4f534a]).to_byte_array()
	glb.append_array(header)
	glb.append_array(PackedInt32Array([binary.size(),0x004e4942]).to_byte_array())
	glb.append_array(binary)
	return glb
