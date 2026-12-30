extends RefCounted
## Only the application-owned copy and its exact, per-ID derivatives.
const CACHE_REVISION := 10
const VARIANTS := [".v2.glb", ".preview.png", ".terrain"]

static func related(base:String,id:String) -> Array:
	var paths:=[]
	for suffix in VARIANTS: paths.append(base.path_join(id+suffix))
	for revision in range(3,CACHE_REVISION+1):
		var prefix:=base.path_join(id+".v"+str(revision))
		for extension in [".glb","-max.glb",".glb.tmp","-max.glb.tmp"]:
			paths.append(prefix+extension)
	return paths

static func bytes(store,id:String) -> int:
	if not store.catalog.has(id): return 0
	var paths:=related(store.directory,id)
	paths.append(store.path_of(store.catalog[id]))
	var total:=0
	for path in paths:
		if FileAccess.file_exists(path): total+=maxi(0,FileAccess.get_size(path))
	return total

static func clear_cache(base:String,id:String,except:="") -> bool:
	var clean:=true
	for path in related(base,id):
		if path!=except and FileAccess.file_exists(path):
			if DirAccess.remove_absolute(path)!=OK: clean=false
	return clean

static func remove(store,ids:Array) -> int:
	if store.job: return 0
	var removed:=0
	store.last_report=store.Report.new()
	for id in ids:
		if not store.catalog.has(id) or not store.Pack.valid_id(id): continue
		var copy:String=store.path_of(store.catalog[id])
		if DirAccess.remove_absolute(copy)!=OK:
			store.last_report.warn("Не удалось удалить "+id)
			continue
		if not clear_cache(store.directory,id): store.last_report.warn("Не весь кэш удалён · "+id)
		for section in ["names","align","choice","installed","hash","cover","partial"]:
			if store.labels.has_section_key(section,id): store.labels.erase_section_key(section,id)
		store.disabled.erase(id)
		store.catalog.erase(id)
		removed+=1
	if store.labels.save(store.directory.path_join("labels.cfg"))!=OK:
		store.last_report.warn("Не удалось записать список модов.")
	return removed

static func working_files(folder:String) -> PackedStringArray:
	var dir:=DirAccess.open(folder)
	if not dir: return PackedStringArray()
	dir.include_hidden=true
	return dir.get_files()

static func recover(folder:String) -> void:
	for filename in working_files(folder):
		if (filename.begins_with(".review-") and filename.trim_prefix(".review-").is_valid_int()) or (filename.begins_with(".model-working-") and filename.trim_prefix(".model-working-").is_valid_int()):
			DirAccess.remove_absolute(folder.path_join(filename))
		if not filename.ends_with(".mod.previous"): continue
		var copy:=folder.path_join(filename.trim_suffix(".previous"))
		if FileAccess.file_exists(copy): DirAccess.remove_absolute(copy+".previous")
		else: DirAccess.rename_absolute(copy+".previous",copy)
