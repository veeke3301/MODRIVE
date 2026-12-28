extends RefCounted
const Report = preload("res://mods/mod_diagnostics.gd")
const Pack = preload("res://mods/package_reader.gd")
const Textures = preload("res://mods/texture_converter.gd")
const Materials = preload("res://mods/material_converter.gd")
var assets := preload("res://mods/asset_converter.gd").new()
var dependencies := preload("res://mods/dependency_manager.gd").new()
var loaders := {
	"car":preload("res://mods/car_loader.gd").new(),
	"interior":preload("res://mods/car_loader.gd").new(),
	"map":preload("res://mods/map_loader.gd").new()
}
var directory: String
var catalog := {}
var disabled := []
var issues := []
var labels := ConfigFile.new()
var last_report := Report.new()

func _init(folder := "user://mods") -> void:
	directory = ProjectSettings.globalize_path(folder)
	DirAccess.make_dir_recursive_absolute(directory)
	scan()

func scan() -> void:
	catalog.clear()
	issues.clear()
	labels.load(directory.path_join("labels.cfg"))
	for filename in DirAccess.get_files_at(directory):
		if not filename.ends_with(".mod"): continue
		var report := Report.new()
		var pack := Pack.new()
		var tokens := filename.trim_suffix(".mod").split(".")
		if tokens.size()!=2 or not pack.open(directory.path_join(filename),tokens[1],report,labels.get_value("names",tokens[0],tokens[0])) or pack.manifest.id!=tokens[0] or pack.manifest.type!=tokens[1]:
			issues.append(filename+" · "+report.describe())
			continue
		catalog[pack.manifest.id] = pack.manifest

func status(id:String) -> String:
	return dependencies.check(id,catalog,disabled)

func path_of(m:Dictionary) -> String:
	return directory.path_join(m.id+"."+m.type+".mod")

func get_pack(m:Dictionary, report) -> RefCounted:
	var pack := Pack.new()
	if not pack.open(path_of(m),m.type,report,m.name): return null
	return pack

func load_mod(id:String) -> Node3D:
	last_report = Report.new()
	var reason := status(id)
	if reason:
		last_report.fail(reason)
		return null
	var pack = get_pack(catalog[id],last_report)
	if not pack: return null
	return instantiate(pack,last_report)

func instantiate(pack, report) -> Node3D:
	var m:Dictionary = pack.manifest
	var textures := Textures.new()
	if m.type=="library":
		for f in pack.names:
			if f.get_extension().to_lower() in ["png","jpg","jpeg"] and not textures.convert(pack.bytes(f),report): return null
		return Node3D.new()
	var root := assets.convert(m.model,pack.bytes(m.model),report,textures)
	if not root: return null
	var libs := {}
	for id in m.get("dependencies",[]):
		if catalog.has(id) and catalog[id].type=="library" and status(id).is_empty():
			libs[id] = get_pack(catalog[id],report)
	Materials.new().apply(root, pack, libs, textures, report)
	if report.error:
		root.free()
		return null
	return loaders[m.type].prepare(root,m,report)

func install(source:String, kind:String) -> String:
	last_report = Report.new()
	var pending := directory.path_join(".installing")
	var id := stage(source,kind,pending)
	if FileAccess.file_exists(pending): DirAccess.remove_absolute(pending)
	return id

func stage(source:String, kind:String, pending:String) -> String:
	# SAF may provide content:// URIs without a file suffix or a known length.
	var input := FileAccess.open(source,FileAccess.READ)
	if not input or input.get_length()>Pack.MAX_SIZE:
		last_report.fail("Не удалось открыть файл или его размер превышает 64 МиБ.")
		return ""
	var out := FileAccess.open(pending,FileAccess.WRITE)
	if not out:
		last_report.fail("Не удалось создать временную копию.")
		return ""
	var copied := 0
	while not input.eof_reached():
		var chunk := input.get_buffer(256*1024)
		if chunk.is_empty(): break
		copied += chunk.size()
		if copied>Pack.MAX_SIZE or not out.store_buffer(chunk):
			last_report.fail("Превышен размер файла или закончилось место.")
			return ""
	out.close()
	var pack := Pack.new()
	var label := source.uri_decode().get_file()
	if not pack.open(pending,kind,last_report,label): return ""
	var m:Dictionary = pack.manifest
	if catalog.has(m.id) or FileAccess.file_exists(path_of(m)):
		last_report.fail("Уже установлен мод с id "+m.id+". Для другой версии укажите новый id.")
		return ""
	var sample := instantiate(pack,last_report)
	if not sample: return ""
	sample.free()
	pack.zip = null
	if DirAccess.rename_absolute(pending,path_of(m)) != OK:
		last_report.fail("Не удалось сохранить мод.")
		return ""
	catalog[m.id] = m
	if not m.get("model","").is_empty() and m.id.begins_with("glb_"):
		labels.set_value("names",m.id,m.name)
		if labels.save(directory.path_join("labels.cfg"))!=OK:
			last_report.warn("Не удалось сохранить название файла.")
	var problem := status(m.id)
	if problem: last_report.warn(problem)
	return m.id
