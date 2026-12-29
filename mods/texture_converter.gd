extends RefCounted
const LIMIT := 8192
const Job = preload("res://mods/import_job.gd")
var job
var pixels:=0
var limit_pixels:int
var decode_pixels:int

func _init(task=null) -> void:
	job=task if task else Job.new()
	# The persistent budget covers RGBA and mip levels. Only one larger
	# source image is decoded at a time when adaptation is necessary.
	limit_pixels=clampi(job.budget/(4 if job.maximum else 6),1048576,(192 if job.maximum else 96)*1048576)
	decode_pixels=mini(LIMIT*LIMIT,job.budget/3)

static func reduce(dims:Vector2i) -> Vector2i:
	return Vector2i(maxi(1,dims.x/2),maxi(1,dims.y/2))

static func valid_size(dims:Vector2i) -> bool:
	return dims.x>0 and dims.y>0 and dims.x<=16384 and dims.y<=16384

func can_decode(dims:Vector2i) -> bool:
	return valid_size(dims) and dims.x<=LIMIT and dims.y<=LIMIT and dims.x*dims.y<=decode_pixels

static func decode(data:PackedByteArray,dims:Vector2i) -> Image:
	var pic:=Image.new()
	var result:=pic.load_png_from_buffer(data) if data[0]==137 else pic.load_jpg_from_buffer(data)
	if result!=OK or pic.get_size()!=dims: return null
	return pic

static func be16(data: PackedByteArray, k: int) -> int:
	return data[k]*256 + data[k+1]

static func dimensions(data: PackedByteArray) -> Vector2i:
	if data.size() < 24: return Vector2i.ZERO
	if data.slice(0,8).hex_encode() == "89504e470d0a1a0a":
		return Vector2i(be16(data,16)*65536+be16(data,18),be16(data,20)*65536+be16(data,22))
	if be16(data,0) == 0xffd8:
		var pos := 2
		while pos+9 < data.size() and data[pos] == 255:
			if data[pos+1] == 255:
				pos += 1
				continue
			var marker:int=data[pos+1]
			# Stop at scan/EOI; standalone markers carry no segment length.
			if marker in [0xDA,0xD9]: break
			if marker==0x01 or (marker>=0xD0 and marker<=0xD8):
				pos+=2
				continue
			var length := be16(data,pos+2)
			if length < 2 or pos+2+length>data.size(): break
			if marker in [0xC0,0xC1,0xC2,0xC3,0xC5,0xC6,0xC7,0xC9,0xCA,0xCB,0xCD,0xCE,0xCF] and length>=8:
				return Vector2i(be16(data,pos+7),be16(data,pos+5))
			pos += 2+length
	return Vector2i.ZERO

# DDS is only accepted by the external/native image reader, not the glTF
# header validator (whose embedded image types remain PNG/JPEG).
static func is_dds(raw:PackedByteArray) -> bool:
	return raw.size()>=4 and raw.decode_u32(0)==0x20534444

static func dds_dimensions(raw:PackedByteArray) -> Vector2i:
	if raw.size()<128 or not is_dds(raw) or raw.decode_u32(4)!=124 or raw.decode_u32(76)!=32:
		return Vector2i.ZERO
	# Only 2D textures, not cube/volume/array textures. Reject malicious
	# dimensions and mip counts before handing anything to the decoder.
	if raw.decode_u32(24)>1 or raw.decode_u32(28)>16 or raw.decode_u32(112)!=0: return Vector2i.ZERO
	if raw.decode_u32(84)==0x30315844 and (raw.size()<148 or raw.decode_u32(132)!=3 or raw.decode_u32(136)&4 or raw.decode_u32(140)!=1):
		return Vector2i.ZERO
	var dims:=Vector2i(raw.decode_u32(16),raw.decode_u32(12))
	return dims if valid_size(dims) else Vector2i.ZERO

# Some Beam exports omit mip levels below 4 x 4. We decode exactly the
# validated full-resolution block-compressed base, rebuild mips on upload.
static func base_dds(raw:PackedByteArray,dims:Vector2i) -> PackedByteArray:
	if dds_dimensions(raw)!=dims: return PackedByteArray()
	var fourcc:=raw.decode_u32(84)
	var start:=128
	var block:=0
	match fourcc:
		0x31545844,0x31495441,0x55344342: block=8 # DXT1, ATI1, BC4U
		0x33545844,0x35545844,0x32495441,0x55354342: block=16
		0x30315844:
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

static func decode_dds(raw:PackedByteArray,dims:Vector2i) -> Image:
	var level:=base_dds(raw,dims)
	if level.is_empty(): return null
	var pic:=Image.new()
	var result:=pic.load_dds_from_buffer(level)
	if result==OK and pic.is_compressed(): result=pic.decompress()
	if result!=OK or pic.get_size()!=dims: return null
	# Keep all original samples. Mips (if present) are recreated after any
	# resizing or channel packing; never reinterpret data maps as display RGB.
	if pic.has_mipmaps(): pic.clear_mipmaps()
	return pic

func convert(data: PackedByteArray, report) -> Texture2D:
	var dds:=is_dds(data)
	var dims:=dds_dimensions(data) if dds else dimensions(data)
	if not valid_size(dims):
		report.fail("Повреждён заголовок текстуры (PNG/JPEG/DDS).")
		return null
	if not can_decode(dims) or pixels>=limit_pixels or (dims.x*dims.y>1048576 and not job.headroom(dims.x*dims.y*8)):
		report.warn("Текстура пропущена из-за нехватки памяти.")
		return null
	var pic:=decode_dds(data,dims) if dds else decode(data,dims)
	if not pic:
		report.fail("Повреждённая или несовместимая текстура (PNG/JPEG/DDS).")
		return null
	var target:=dims
	while target.x*target.y>limit_pixels-pixels: target=reduce(target)
	if target!=dims:
		pic.resize(target.x,target.y,Image.INTERPOLATE_BILINEAR)
		report.warn("Разрешение внешней текстуры адаптировано под доступную память.")
	pixels+=target.x*target.y
	pic.generate_mipmaps()
	return ImageTexture.create_from_image(pic)
