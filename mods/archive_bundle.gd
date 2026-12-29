extends RefCounted
## Worker-owned review of a ZIP distribution. Archive paths are labels only.
## Only leaf sources needed by the review survive until install/discard.
const Discovery = preload("res://mods/discovery.gd")
const Report = preload("res://mods/mod_diagnostics.gd")
const Archive = preload("res://mods/zip_stream.gd")
const MAX_DEPTH := 2
const MAX_BYTES := 16 * 1024 * 1048576
var folder:String
var task
var report
var owned:Array[String] = []
var next_index := 0
var bytes_left := 0
var archives_left := Discovery.LIMIT
var files_left := Archive.MAX_FILES * 2
var items := []
var visited := {}

func _init(directory:String, job, diagnostics) -> void:
	folder = directory
	task = job
	report = diagnostics

func allocate() -> String:
	# Several files may be under review. Do not reuse a still-owned path.
	while true:
		var candidate := folder.path_join(".review-"+str(next_index))
		next_index += 1
		if not FileAccess.file_exists(candidate):
			owned.append(candidate)
			return candidate
	return ""

func release(keep:Dictionary={}) -> void:
	for path in owned:
		if not keep.has(path) and FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	owned.clear()

func inspect(source:String) -> Array:
	var copy := allocate()
	if not task.copy(source,copy,report): return []
	task.step("Ищем модели и комплектации",46)
	var length := FileAccess.get_size(copy)
	bytes_left = mini(MAX_BYTES,maxi(mini(task.budget*4,256*1048576),mini(length,MAX_BYTES)*3))
	visit(copy,source.uri_decode().get_file(),task.fingerprint,0,report)
	if task.cancelled() or report.error: return []
	if not items:
		report.fail("Вложенные ZIP не содержат доступных моделей.")
		return []
	return items

func visit(path:String,label:String,sha:String,depth:int,diag) -> void:
	if visited.has(sha): return
	visited[sha] = true
	var scan := Discovery.new()
	var found := scan.scan(path,label,task,diag,sha,files_left)
	if scan.zip: files_left -= scan.zip.entries.size()
	if task.cancelled() or diag.error: return
	if found.size()>Discovery.LIMIT-items.size():
		report.fail("В одном выборе допускается до %d позиций." % Discovery.LIMIT)
		return
	items.append_array(found)
	for name in scan.nested:
		if task.cancelled() or report.error: return
		if depth>=MAX_DEPTH:
			report.warn("Превышена глубина вложения ZIP (%d) · %s" % [MAX_DEPTH,name])
			break
		if archives_left<=0 or files_left<=0:
			report.warn("Превышен лимит вложенных ZIP или записей · "+name)
			break
		archives_left -= 1
		var child := Report.new()
		var entry:Dictionary = scan.zip.entries[name]
		# Charge work even if a member is corrupt, unsupported or a duplicate.
		var cost := maxi(entry.size,entry.bytes)
		if cost>bytes_left:
			report.warn("Превышен общий бюджет вложенных ZIP · "+name)
			continue
		bytes_left -= cost
		var copy := allocate()
		var digest := extract(scan.zip,name,copy,child)
		if digest and not task.cancelled():
			visit(copy,name.get_file(),digest,depth+1,child)
		if child.error: report.warn(name+" · "+child.error)
		for warning in child.notes: report.warn(name.left(96)+" · "+warning.left(200))
		# Free failed members, duplicates and pure distribution wrappers early.
		if not items.any(func(item):return item.source==copy) and FileAccess.file_exists(copy):
			DirAccess.remove_absolute(copy)

func extract(archive,name:String,path:String,diag) -> String:
	var sink := FileAccess.open(path,FileAccess.WRITE)
	var hash := HashingContext.new()
	if not sink or hash.start(HashingContext.HASH_SHA256)!=OK:
		diag.fail("Не удалось создать временную копию ZIP.")
		return ""
	# Isolate damage to this member. Valid siblings can still be reviewed.
	var previous = archive.report
	archive.report = diag
	archive.read(name,MAX_BYTES,sink,hash)
	archive.report = previous
	sink.flush()
	if diag.error: return ""
	if sink.get_error()!=OK or sink.get_length()!=archive.entries[name].size:
		diag.fail("Записан неполный вложенный ZIP.")
		return ""
	sink.close()
	var check := FileAccess.open(path,FileAccess.READ)
	if not check or check.get_length()<4 or check.get_32()!=0x04034b50:
		diag.fail("Неверная сигнатура вложенного ZIP.")
		return ""
	return hash.finish().hex_encode()
