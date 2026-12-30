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
var packed_pixels:=0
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
	return Textures.base_dds(raw,dims)

func decode_image(key:String, raw:PackedByteArray, palette:=false) -> Image:
	var dds:=Textures.is_dds(raw)
	var dims:=Textures.dds_dimensions(raw) if dds else Textures.dimensions(raw)
	if dims.x<=0 or dims.y<=0 or dims.x>Textures.LIMIT or dims.y>Textures.LIMIT:
		report.warn("Не читается 2D-текстура · "+key)
		return null
	if palette and maxi(dims.x,dims.y)>64: return null
	if not image_limits.can_decode(dims) or doc.images.size()>=256 or (dims.x*dims.y>1048576 and not pack.job.headroom(dims.x*dims.y*8)):
		report.warn("Исчерпан бюджет текстур · "+key)
		return null
	var pic:=Textures.decode_dds(raw,dims) if dds else Textures.decode(raw,dims)
	if not pic: report.warn("Пропущена несовместимая текстура · "+key)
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

# Optional material data needs its own preflight so an oversized texture
# cannot consume the ZIP extraction budget or discard a usable mesh.
func texture_bytes(file:String) -> PackedByteArray:
	var size:int=pack.byte_size(file)
	if pack.job.cancelled(): return PackedByteArray()
	if size>pack.job.budget or doc.images.size()>=256 or (pack.zip and size>pack.job.budget*4-pack.zip.expanded_total):
		report.warn("Не хватает бюджета на текстуру · "+file)
		return PackedByteArray()
	return pack.bytes(file)

func map_image(file:String) -> Image:
	if not file: return null
	var bytes:=texture_bytes(file)
	if bytes.is_empty(): return null
	return decode_image(file,bytes)

# glTF takes roughness from G, metallic from B and opacity from base colour A.
# Beam stores these as separate linear, single-channel PNG or BC4 maps.
# Cache by source pair, even on failure. Never write temporary files or URLs.
func combine_maps(first:String, second:String, opacity:=false) -> int:
	if opacity and not second: return -1
	var key:="packed:"+JSON.stringify([opacity,first,second])
	if textures.has(key): return textures[key]
	textures[key]=-1
	var a:=map_image(first)
	if first and not a: return -1
	var b:=a if second==first else map_image(second)
	if second and not b: return -1
	if not a and not b: return -1
	# A reused RGBA base map already carries opacity in its alpha channel.
	# Multiplying it by red would erase dark pixels on glass and decals.
	if opacity and a==b and a.detect_alpha()!=Image.ALPHA_NONE:
		if not textures.has(first): store_image(first,a.save_png_to_buffer())
		textures[key]=textures.get(first,-1)
		return textures[key]
	var size:=a.get_size() if a else b.get_size()
	if b: size=size.max(b.get_size())
	var count:=size.x*size.y
	# Includes unpacked inputs, output and PNG encoder scratch. A pair of
	# orthogonal 1 x N masks must not expand into an unbounded square.
	var left:int=image_limits.limit_pixels-packed_pixels
	if count>maxi(1,pack.job.budget/12) or left<1 or not pack.job.headroom(count*16):
		report.warn("Не хватает памяти для объединения текстур · "+(second if second else first))
		return -1
	# Keep the mask on every surface when the combined pixel allowance
	# cannot hold another full-size pair. Never resize the archive source.
	if count>left:
		while count>left:
			size=Textures.reduce(size)
			count=size.x*size.y
		report.warn("По доступной памяти уменьшена маска до %d × %d · %s"%[size.x,size.y,(second if second else first).get_file()])
	packed_pixels+=count
	if a and a.get_size()!=size: a.resize(size.x,size.y,Image.INTERPOLATE_BILINEAR)
	if b and b.get_size()!=size: b.resize(size.x,size.y,Image.INTERPOLATE_BILINEAR)
	if a: a.convert(Image.FORMAT_RGBA8 if opacity else Image.FORMAT_R8)
	var pixels:=a.get_data() if a else PackedByteArray()
	if b: b.convert(Image.FORMAT_R8)
	var mask:=b.get_data() if b else PackedByteArray()
	a=null
	b=null
	var data:=PackedByteArray()
	if opacity and pixels: data=pixels
	else:
		if data.resize(count*(4 if opacity else 3))!=OK: return -1
		data.fill(255)
	for start in range(0,count,65536):
		if pack.job.cancelled(): return -1
		var stop:=mini(start+65536,count)
		if opacity:
			for i in range(start,stop): data[i*4+3]=(data[i*4+3]*mask[i]+127)/255
		else:
			if pixels:
				for i in range(start,stop): data[i*3+1]=pixels[i]
			if mask:
				for i in range(start,stop): data[i*3+2]=mask[i]
	var img:=Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBA8 if opacity else Image.FORMAT_RGB8,data)
	return store_image(key,img.save_png_to_buffer())

func image(key:String, raw:PackedByteArray) -> int:
	if textures.has(key): return textures[key]
	textures[key]=-1
	var pic:=decode_image(key,raw)
	if not pic: return -1
	var dds:=raw.size()>=128 and raw.decode_u32(0)==0x20534444
	if dds:
		pic.convert(Image.FORMAT_RGBA8)
		raw=pic.save_png_to_buffer()
	return store_image(key,raw)

func store_image(key:String, raw:PackedByteArray) -> int:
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
	var out:={"name":m.get("name","Paint"),"doubleSided":m.get("doubleSided",true),"pbrMetallicRoughness":pbr}
	if m.get("diffuse",-1)>=0: pbr["baseColorTexture"]={"index":m.diffuse}
	if m.get("normal",-1)>=0: out["normalTexture"]={"index":m.normal}
	if m.get("packed",-1)>=0: pbr["metallicRoughnessTexture"]={"index":m.packed}
	if m.get("ao",-1)>=0: out["occlusionTexture"]={"index":m.ao}
	if m.get("emission",-1)>=0: out["emissiveTexture"]={"index":m.emission}
	if m.has("glow"): out["emissiveFactor"]=m.glow
	# GLB stores one alpha mode. BLEND preserves partial coverage when
	# Beam enables both translucency and a low alpha test on window panes.
	if m.get("alpha",false): out["alphaMode"]="BLEND"
	elif m.get("cut",false):
		out["alphaMode"]="MASK"
		out["alphaCutoff"]=m.get("threshold",0.5)
	elif pbr.baseColorFactor[3]<1: out["alphaMode"]="BLEND"
	materials[key]=doc.materials.size()
	doc.materials.append(out)
	return materials[key]

func surface(label:String, pos:PackedVector3Array, normals:PackedVector3Array, uv:PackedVector2Array,
		indices:PackedInt32Array, mat:Dictionary) -> bool:
	if pack.job.cancelled(): return report.fail("Импорт отменён.")
	if pos.is_empty() or indices.is_empty() or indices.size()%3 or normals.size() not in [0,pos.size()] or uv.size() not in [0,pos.size()]:
		return report.fail("Некорректная поверхность · "+label)
	var job=pack.job
	elements+=pos.size()+normals.size()+uv.size()+indices.size()
	if elements>job.geometry_elements():
		return report.fail("Элементы сетки · %d из %d · %s"%[elements,job.geometry_elements(),label])
	if doc.meshes.size()>=job.geometry_parts():
		return report.fail("Предел поверхностей · %d · %s"%[job.geometry_parts(),label])
	# 65535 is reserved for primitive restart in unsigned short glTF.
	# Each primitive has local indices, even in a multi-million vertex car.
	var narrow:=pos.size()<=65535
	var size:=(pos.size()+normals.size())*12+uv.size()*8+indices.size()*(2 if narrow else 4)
	var required:=((binary.size()+3)&~3)+size
	if required>job.budget:
		return report.fail("Геометрия с текстурами · %s из %s · %s"%[String.humanize_size(required),String.humanize_size(job.budget),label])
	if (size>=4194304 or doc.meshes.size()%32==0) and not job.headroom(required+size):
		return report.fail("Мало ОЗУ для записи сетки · "+label)
	var lo:=pos[0]
	var hi:=lo
	for i in pos.size():
		if not pos[i].is_finite() or (normals and not normals[i].is_finite()) or (uv and not uv[i].is_finite()):
			return report.fail("Некорректные координаты · "+label)
		lo=lo.min(pos[i])
		hi=hi.max(pos[i])
	var encoded:=PackedByteArray()
	if narrow and encoded.resize(indices.size()*2)!=OK: return report.fail("Мало ОЗУ для индексов · "+label)
	for i in indices.size():
		if i%16384==0 and job.cancelled(): return report.fail("Импорт отменён.")
		var index:=indices[i]
		if index<0 or index>=pos.size(): return report.fail("Индекс за границей сетки · "+label)
		if narrow: encoded.encode_u16(i*2,index)
	if not narrow: encoded=indices.to_byte_array()
	var xyz:=accessor(pos.to_byte_array(),pos.size(),"VEC3")
	doc.accessors[xyz]["min"]=[lo.x,lo.y,lo.z]
	doc.accessors[xyz]["max"]=[hi.x,hi.y,hi.z]
	var attrs:={"POSITION":xyz}
	if normals: attrs["NORMAL"]=accessor(normals.to_byte_array(),normals.size(),"VEC3")
	if uv: attrs["TEXCOORD_0"]=accessor(uv.to_byte_array(),uv.size(),"VEC2")
	var part:={"attributes":attrs,"indices":accessor(encoded,indices.size(),"SCALAR",5123 if narrow else 5125),"material":material(mat)}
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
	if pack.job.cancelled(): return PackedByteArray()
	if header.size()>pack.job.geometry_header():
		report.fail("Слишком большой заголовок модели · "+String.humanize_size(header.size()))
		return PackedByteArray()
	if size>pack.job.budget or not pack.job.headroom(size):
		report.fail("Недостаточно памяти для сконвертированной модели.")
		return PackedByteArray()
	var glb:=PackedInt32Array([0x46546c67,2,size,header.size(),0x4e4f534a]).to_byte_array()
	glb.append_array(header)
	glb.append_array(PackedInt32Array([binary.size(),0x004e4942]).to_byte_array())
	glb.append_array(binary)
	if glb.size()!=size:
		report.fail("Не удалось собрать полный буфер GLB.")
		return PackedByteArray()
	return glb
