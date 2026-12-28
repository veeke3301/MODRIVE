extends RefCounted
## Worker owns the input and staging files. The UI only sees snapshots of this state.
const MIB := 1048576
const RESERVE := 128 * MIB
var mutex := Mutex.new()
var stopped := false
var sealed := false
var phase := "Подготовка"
var percent := 0
var budget := memory_budget()
var fingerprint := ""

static func memory_budget() -> int:
	var info := OS.get_memory_info()
	var available := int(info.get("available",0))
	if available<=0: available=int(info.get("free",0))
	if available<=0: available=512*MIB
	# Leave room for the scene, decoded arrays, driver allocations and the OS.
	return clampi(available/6, 8*MIB, 768*MIB)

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
		if copied%(8*MIB)==0 and not fits_disk(folder.get_space_left(),chunk.size()):
			return report.fail("Мало свободного места во время копирования.")
		if not output.store_buffer(chunk): return report.fail("Ошибка записи копии мода.")
		hash.update(chunk)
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
