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
var memory_source:String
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
	var sample:=memory_sample()
	available=sample.bytes
	memory_source=sample.source
	budget=compute_budget(available,high_quality)

static func parse_available(text:String) -> int:
	for line in text.split("\n"):
		if not line.begins_with("MemAvailable:"): continue
		var amount:=line.get_slice(":",1).strip_edges().trim_suffix("kB").strip_edges()
		if amount.is_valid_int() and amount.to_int()>0 and amount.to_int()<1<<40:
			return amount.to_int()*1024
	return 0

# Android's public memory API includes reclaimable RAM. Keep the system's
# low-memory threshold untouched. A measured shortage must never select the
# fallback for unknown hardware (0).
static func android_usable(free:int,total:int,threshold:int,low:bool) -> int:
	if low: return 1
	if free<0 or total<=0 or free>total or threshold<0: return 0
	return maxi(1,free-threshold)

static func android_memory() -> int:
	if not Engine.has_singleton("AndroidRuntime") or not Engine.has_singleton("JavaClassWrapper"): return 0
	var runtime=Engine.get_singleton("AndroidRuntime")
	var activity=runtime.getActivity()
	if not activity: return 0
	var manager=activity.getSystemService("activity")
	if not manager: return 0
	# Godot 4.8 uses the binary name after the last dot as the constructor.
	var cls=Engine.get_singleton("JavaClassWrapper").wrap("android.app.ActivityManager$MemoryInfo")
	if not cls or not cls.has_java_method("ActivityManager$MemoryInfo"): return 0
	var snapshot=cls.call("ActivityManager$MemoryInfo")
	if not snapshot: return 0
	manager.getMemoryInfo(snapshot)
	return android_usable(snapshot.availMem,snapshot.totalMem,snapshot.threshold,snapshot.lowMemory)

static func memory_sample() -> Dictionary:
	var platform:=OS.get_name()
	if platform=="Android":
		var measured:=android_memory()
		if measured>0: return {"source":"ActivityManager","bytes":measured}
	# Procfs files can report length 0. Read a bounded prefix, never use MemTotal.
	if platform in ["Android","Linux"]:
		var proc:=FileAccess.open("/proc/meminfo",FileAccess.READ)
		if proc:
			var amount:=parse_available(proc.get_buffer(4096).get_string_from_ascii())
			if amount>0: return {"source":"MemAvailable","bytes":amount}
	var info:=OS.get_memory_info()
	# The Unix fallback in Godot 4.8 adds SwapFree to "available". Swap
	# cannot be counted towards native geometry, textures or GPU transfers.
	var amount:=0 if platform in ["Android","Linux"] else int(info.get("available",0))
	if amount>0: return {"source":"available","bytes":amount}
	amount=int(info.get("free",0))
	return {"source":"free" if amount>0 else "unknown","bytes":maxi(amount,0)}

static func available_bytes() -> int:
	return memory_sample().bytes

func memory_summary() -> String:
	var usable:="%d МиБ"%(available/MIB) if available else "нет данных"
	return "ОЗУ · %s · доступно %s · бюджет %d МиБ"%[memory_source,usable,budget/MIB]

# An element is an attribute or an index, not a triangle. The same ceilings
# apply to conversion, preflight and replay of the private cache.
func geometry_elements() -> int:
	return clampi(budget/24,12000000,48000000)

func geometry_parts() -> int:
	return clampi(budget/(192*1024),2048,4096)

func geometry_records() -> int:
	return maxi(9000,geometry_parts()*4+512)

static func compute_budget(amount:int,high_quality:bool) -> int:
	if amount<=0: return 512*MIB/6
	var safe:=maxi(0,amount-mini(256*MIB,amount/4))
	return clampi(safe/(5 if high_quality else 6),8*MIB,(1536 if high_quality else 1024)*MIB)

func geometry_header() -> int:
	return clampi(budget/64,4*MIB,8*MIB)

func headroom(required:int) -> bool:
	var now:=available_bytes()
	if now==0: return required<=256*MIB
	return now>=required+mini(128*MIB,now/4)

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
