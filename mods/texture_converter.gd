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
			if data[pos+1] in [192,193,194]:
				return Vector2i(be16(data,pos+7),be16(data,pos+5))
			var length := be16(data,pos+2)
			if length < 2: break
			pos += 2+length
	return Vector2i.ZERO

func convert(data: PackedByteArray, report) -> Texture2D:
	var dims:=dimensions(data)
	if not valid_size(dims):
		report.fail("Повреждён заголовок PNG/JPEG.")
		return null
	if not can_decode(dims) or pixels>=limit_pixels:
		report.warn("Текстура пропущена из-за нехватки памяти.")
		return null
	var pic:=decode(data,dims)
	if not pic:
		report.fail("Повреждённая текстура PNG/JPEG.")
		return null
	var target:=dims
	while target.x*target.y>limit_pixels-pixels: target=reduce(target)
	if target!=dims:
		pic.resize(target.x,target.y,Image.INTERPOLATE_BILINEAR)
		report.warn("Разрешение внешней текстуры адаптировано под доступную память.")
	pixels+=target.x*target.y
	pic.generate_mipmaps()
	return ImageTexture.create_from_image(pic)
