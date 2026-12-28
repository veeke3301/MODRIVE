extends RefCounted
const LIMIT := 4096
const Job = preload("res://mods/import_job.gd")
var limit_pixels := pixel_budget()

static func pixel_budget() -> int:
	return clampi(Job.memory_budget()/8,2*1048576,96*1048576)

var pixels := 0

func reserve(data: PackedByteArray, report) -> bool:
	var dims := dimensions(data)
	if dims.x < 1 or dims.y < 1 or dims.x > LIMIT or dims.y > LIMIT:
		return report.fail("Нужна текстура PNG/JPEG до 4096 × 4096.")
	pixels += dims.x * dims.y
	return pixels <= limit_pixels or report.fail("Не хватает памяти для текстур модели.")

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
	if not reserve(data,report): return null
	var image := Image.new()
	var result := image.load_png_from_buffer(data) if data[0] == 137 else image.load_jpg_from_buffer(data)
	if result != OK:
		report.fail("Повреждённая текстура PNG/JPEG.")
		return null
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
