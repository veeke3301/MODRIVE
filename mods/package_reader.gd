extends RefCounted
## ZIP is never extracted. Check the directory before ZIPReader allocates file buffers.
const MAX_SIZE := 64*1024*1024
const MAX_EXPANDED := 96*1024*1024
const MAX_ENTRIES := 256
var zip: ZIPReader
var path := ""
var manifest: Dictionary
var names: Array[String] = []

static func valid_id(id) -> bool:
	if not id is String or id.length()<1 or id.length()>64 or id.begins_with("builtin"): return false
	for c in id:
		if not "abcdefghijklmnopqrstuvwxyz0123456789_-".contains(c): return false
	return true

static func valid_path(name: String) -> bool:
	if name.is_empty() or name.length()>200 or name.begins_with("/") or name.contains("\\") or name.contains(":"): return false
	for part in name.trim_suffix("/").split("/"):
		if part in ["",".",".."]: return false
	return true

static func vector_ok(v) -> bool:
	if not v is Array or v.size()!=3: return false
	for n in v:
		if not (n is float or n is int) or not is_finite(n) or absf(n)>50000: return false
	return true

func open(file: String, kind: String, report, label := "") -> bool:
	path = file
	var src := FileAccess.open(file,FileAccess.READ)
	if not src or src.get_length()<4 or src.get_length()>MAX_SIZE: return report.fail("Файл не читается или превышает 64 МиБ.")
	var magic := src.get_32()
	if magic == 0x46546c67:
		var id := "glb_"+kind+"_"+FileAccess.get_sha256(file).left(20)
		manifest = {"schema":1,"id":id,"version":"1.0","type":kind,"name":label.left(56) if label else id,"model":"model.glb","dependencies":[],"materials":{}}
		names.append("model.glb")
	elif magic == 0x04034b50:
		if not directory(src,report): return false
		if "mod.json" not in names: return report.foreign(names)
		zip = ZIPReader.new()
		if zip.open(file)!=OK or Array(zip.get_files())!=names: return report.fail("Каталог ZIP повреждён.")
		var raw = JSON.parse_string(zip.read_file("mod.json").get_string_from_utf8())
		if not raw is Dictionary: return report.fail("Не удалось прочитать mod.json.")
		manifest = raw
	else:
		return report.foreign([label])
	return validate(report)

func directory(src: FileAccess, report) -> bool:
	var length := src.get_length()
	if length<22: return report.fail("Неполный ZIP.")
	src.seek(length-22)
	if src.get_32()!=0x06054b50 or src.get_32()!=0:
		return report.fail("Нужен обычный однодисковый ZIP без комментария.")
	var count := src.get_16()
	if count<1 or count>MAX_ENTRIES or count!=src.get_16(): return report.fail("Допускается не более 256 файлов.")
	var size := src.get_32()
	var offset := src.get_32()
	if offset+size!=length-22 or src.get_16()!=0: return report.fail("Некорректный ZIP.")
	src.seek(offset)
	var total := 0
	var seen := {}
	for i in count:
		var h := src.get_buffer(46)
		if h.size()!=46 or h.decode_u32(0)!=0x02014b50 or h.decode_u16(8)&1 or h.decode_u16(10) not in [0,8]:
			return report.fail("Нужен ZIP без шифрования, с методом Store или Deflate.")
		var expanded := h.decode_u32(24)
		total += expanded
		var n := h.decode_u16(28)
		if n>200 or n<1 or expanded>MAX_SIZE or total>MAX_EXPANDED or h.decode_u32(42)>=offset or h.decode_u32(20)>length:
			return report.fail("Превышен лимит ZIP. После распаковки допускается 96 МиБ.")
		var name := src.get_buffer(n).get_string_from_utf8()
		if not valid_path(name) or seen.has(name.to_lower()) or name.to_utf8_buffer().size()!=n:
			return report.fail("Небезопасный путь или дубликат в ZIP.")
		if name=="mod.json" and expanded>65536: return report.fail("Размер mod.json превышает 64 КиБ.")
		seen[name.to_lower()] = true
		names.append(name)
		src.seek(src.get_position()+h.decode_u16(30)+h.decode_u16(32))
	return src.get_position()==length-22 or report.fail("Некорректный размер каталога ZIP.")

func validate(report) -> bool:
	var m := manifest
	if m.get("schema")!=1 or not valid_id(m.get("id")): return report.fail("Проверьте schema = 1 и id в mod.json.")
	if m.get("type") not in ["car","map","interior","library"]: return report.fail("Неизвестный тип мода.")
	for k in ["name","version"]:
		if not m.get(k) is String or m[k].strip_edges().is_empty() or m[k].length()>64 or m[k].contains("\n"):
			return report.fail("Некорректное поле mod.json · "+k)
	if not m.get("dependencies",[]) is Array or m.get("dependencies",[]).size()>24: return report.fail("Некорректные зависимости.")
	for id in m.get("dependencies",[]):
		if not valid_id(id) or id==m.id: return report.fail("Проверьте идентификаторы зависимостей.")
	if m.type=="library":
		if not zip or not names.any(func(f):return f.get_extension().to_lower() in ["jpg","jpeg","png"]):
			return report.fail("В библиотеке нет PNG/JPEG.")
	elif not m.get("model") is String or m.model not in names: return report.fail("Не найдена модель из mod.json.")
	for k in ["spawn","offset"]:
		if not vector_ok(m.get(k,[0,0,0])): return report.fail("Нужны три координаты · "+k)
	for k in ["yaw","scale"]:
		var x = m.get(k,1)
		if not (x is int or x is float) or not is_finite(x) or absf(x)>360 or (k=="scale" and x<=0):
			return report.fail("Некорректное число · "+k)
	if not m.get("materials",{}) is Dictionary or m.get("materials",{}).size()>32: return report.fail("Неверный список материалов.")
	for key in m.get("materials",{}):
		var block = m.materials[key]
		if not block is Dictionary or not block.get("albedo","") is String or not block.get("color","") is String: return report.fail("Неверный материал · "+key)
		var tex:String = block.get("albedo","")
		if tex.contains(":") and tex.get_slice(":",0) not in m.get("dependencies",[]): return report.fail("Добавьте библиотеку текстур в dependencies.")
		for p in ["metallic","roughness"]:
			var v = block.get(p,0)
			if not (v is float or v is int) or v<0 or v>1: return report.fail("Параметр PBR вне диапазона 0–1.")
	return true

func bytes(name:String) -> PackedByteArray:
	if name not in names: return PackedByteArray()
	return zip.read_file(name) if zip else FileAccess.get_file_as_bytes(path)
