extends RefCounted
## Worker owns the input and staging files. The UI only sees snapshots of this state.
const MIB := 1048576
const RESERVE := 128 * MIB
var mutex := Mutex.new()
var stopped := false
var sealed := false
var phase := "Подготовка"
var percent := 0
var budget:int
var maximum:bool
var available:int
var fingerprint:=""
# Import options are snapshotted before a worker starts. They never increase
# the byte budget, authorise external resources or change archive validation.
const LIMIT_KEYS := ["road_samples","objects","polygons","texture_pixels"]
const LIMIT_CAPS := [8000000,1000000,8000000,192*MIB]
var limits:Dictionary={}

static func clean_limits(values:Dictionary) -> Dictionary:
	var result:={}
	for i in LIMIT_KEYS.size():
		var key:String=LIMIT_KEYS[i]
		var value=values.get(key,0)
		if value is int and value>0: result[key]=mini(value,LIMIT_CAPS[i])
	return result

func _init(high_quality:=false, options:Dictionary={}) -> void:
	limits=clean_limits(options)
	maximum=high_quality
	available=available_bytes()
	budget=compute_budget(available,high_quality)

static func parse_available(text:String) -> int:
	for line in text.split("\n"):
		if not line.begins_with("MemAvailable:"): continue
		var amount:=line.get_slice(":",1).strip_edges().trim_suffix("kB").strip_edges()
		if amount.is_valid_int() and amount.to_int()>0 and amount.to_int()<1<<40:
			return amount.to_int()*1024
	return 0

static func available_bytes() -> int:
	# Procfs files can report length 0. Read a bounded prefix, never use MemTotal.
	if OS.get_name() in ["Android","Linux"]:
		var proc:=FileAccess.open("/proc/meminfo",FileAccess.READ)
		if proc:
			var amount:=parse_available(proc.get_buffer(4096).get_string_from_ascii())
			if amount>0: return amount
	var info:=OS.get_memory_info()
	var amount:=int(info.get("available",0))
	if amount<=0: amount=int(info.get("free",0))
	return maxi(amount,0)

static func compute_budget(amount:int,high_quality:bool) -> int:
	if amount<=0: return 512*MIB/6
	var safe:=maxi(0,amount-mini(256*MIB,amount/4))
	return clampi(safe/(5 if high_quality else 6),8*MIB,(1536 if high_quality else 1024)*MIB)

func headroom(required:int) -> bool:
	var now:=available_bytes()
	return now==0 or now>=required+mini(128*MIB,now/4)

func cancel() -> void:
	mutex.lock()
	if not sealed: stopped=true
	mutex.unlock()

func commit_allowed() -> bool:
	mutex.lock()
	sealed=true
	mutex.unlock()
	return not stopped

func cancelled() -> bool:
	mutex.lock()
	var result := stopped
	mutex.unlock()
	return result

func step(title:String, progress:int) -> void:
	mutex.lock()
	phase=title
	percent=progress
	mutex.unlock()

func snapshot() -> Array:
	mutex.lock()
	var result := [phase,percent,stopped,sealed]
	mutex.unlock()
	return result

func fits_disk(available:int, size:int) -> bool:
	return available>=RESERVE and size>=0 and size<=available-RESERVE

func copy(source:String, dest:String, report) -> bool:
	if cancelled(): return report.fail("Импорт отменён.")
	if not headroom(8*MIB): return report.fail("Недостаточно свободной ОЗУ для копирования мода.")
	var input := FileAccess.open(source,FileAccess.READ)
	var folder := DirAccess.open(dest.get_base_dir())
	if not input or not folder: return report.fail("Не удалось открыть выбранный файл или папку модов.")
	var size := input.get_length()
	# Some Android SAF providers don't report a length.
	if not fits_disk(folder.get_space_left(),maxi(size,0)):
		return report.fail("Недостаточно места для копии. Оставьте ещё 128 МиБ свободными.")
	var output := FileAccess.open(dest,FileAccess.WRITE)
	if not output: return report.fail("Не удалось создать временную копию.")
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var copied := 0
	while not input.eof_reached():
		if cancelled(): return report.fail("Импорт отменён.")
		var chunk := input.get_buffer(512*1024)
		if chunk.is_empty(): break
		# Recheck the remaining known size, including a full block of
		# unknown-length SAF input, even when reads are short.
		if copied==0 or copied/(8*MIB)!=(copied+chunk.size())/(8*MIB):
			var remaining:=size-copied if size>0 else 8*MIB
			if not fits_disk(folder.get_space_left(),maxi(remaining,chunk.size())):
				return report.fail("Мало свободного места во время копирования.")
		if not output.store_buffer(chunk): return report.fail("Ошибка записи копии мода.")
		if hash.update(chunk)!=OK: return report.fail("Не удалось проверить копию мода.")
		copied+=chunk.size()
		step("Копирование · %d МиБ" % (copied/MIB),mini(40,40*copied/size) if size>0 else -1)
	if input.get_error() not in [OK,ERR_FILE_EOF] or (size>0 and size!=copied):
		return report.fail("Чтение прервано. Проверьте доступ к файлу.")
	output.flush()
	if output.get_error()!=OK or output.get_length()!=copied: return report.fail("Записан неполный файл.")
	output.close()
	fingerprint=hash.finish().hex_encode()
	step("Проверка содержимого",42)
	return true
