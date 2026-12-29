extends RefCounted
const Placement=preload("res://mods/placement.gd")
const Job = preload("res://mods/import_job.gd")
const Report = preload("res://mods/mod_diagnostics.gd")
const Pack = preload("res://mods/package_reader.gd")
const Textures = preload("res://mods/texture_converter.gd")
const Materials = preload("res://mods/material_converter.gd")
var vehicle := preload("res://mods/vehicle_converter.gd").new()
var audio := preload("res://mods/engine_sample.gd").new()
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
var maximum:=false
var job
var worker:Thread

func cleanup() -> void:
	for filename in [".installing",".converting",".dae-working"]:
		var temporary:=directory.path_join(filename)
		if FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(temporary)

func shutdown() -> void:
	if job: job.cancel()
	if worker and worker.is_started(): worker.wait_to_finish()
	cleanup()

func _init(folder := "user://mods") -> void:
	directory = ProjectSettings.globalize_path(folder)
	DirAccess.make_dir_recursive_absolute(directory)
	cleanup()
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
		if tokens.size()!=2 or not Pack.valid_id(tokens[0]) or not pack.open(directory.path_join(filename),tokens[1],report,labels.get_value("names",tokens[0],tokens[0]),null,tokens[0]) or pack.manifest.id!=tokens[0] or pack.manifest.type!=tokens[1]:
			issues.append(filename+" · "+report.describe())
			continue
		catalog[pack.manifest.id] = pack.manifest

func status(id:String) -> String:
	return dependencies.check(id,catalog,disabled)

func path_of(m:Dictionary) -> String:
	return directory.path_join(m.id+"."+m.type+".mod")

func get_pack(m:Dictionary, report) -> RefCounted:
	var pack := Pack.new()
	if not pack.open(path_of(m),m.type,report,m.name,Job.new(maximum),m.id) or pack.manifest.id!=m.id or pack.manifest.type!=m.type: return null
	return pack

func adjustment(id:String) -> Array:
	return Placement.clean(labels.get_value("align",id,Placement.DEFAULT))

func set_adjustment(id:String, values:Array) -> bool:
	if not catalog.has(id): return false
	var old:=adjustment(id)
	labels.set_value("align",id,Placement.clean(values))
	var check:=load_mod(id)
	var valid:=check!=null
	if check: check.free()
	if not valid or labels.save(directory.path_join("labels.cfg"))!=OK:
		labels.set_value("align",id,old)
		return false
	return true

func load_mod(id:String) -> Node3D:
	last_report = Report.new()
	var reason := status(id)
	if reason:
		last_report.fail(reason)
		return null
	var pack = get_pack(catalog[id],last_report)
	if not pack: return null
	return instantiate(pack,last_report)

func instantiate(pack, report, prepared:Dictionary={}) -> Node3D:
	var m:Dictionary = pack.manifest
	var textures = prepared.get("textures",Textures.new(pack.job))
	if m.type=="library":
		for f in pack.names:
			if f.get_extension().to_lower() in ["png","jpg","jpeg"]:
				textures.pixels=0 # Library validation does not keep each decoded image.
				textures.convert(pack.bytes(f),report)
				if report.error: return null
		return Node3D.new()
	var root:Node3D
	if prepared.has("state"):
		root=assets.decoders.glb.scene(prepared.state,report)
		prepared.erase("state")
	elif pack.native:
		root=vehicle.load_scene(pack,directory,assets.decoders.glb,textures)
	else:
		root=assets.convert(m.model,pack.bytes(m.model),report,textures)
	if not root: return null
	var libs := {}
	for id in m.get("dependencies",[]):
		if catalog.has(id) and catalog[id].type=="library" and status(id).is_empty():
			libs[id] = get_pack(catalog[id],report)
	Materials.new().apply(root, pack, libs, textures, report)
	if report.error:
		root.free()
		return null
	var ready:Node3D
	var change:=adjustment(m.id)
	if m.type=="map":
		ready=loaders.map.prepare(root,m,report,change,pack.job.budget)
	else:
		ready=loaders[m.type].prepare(root,m,report,not pack.native and not pack.models.is_empty(),change)
	if ready and m.type=="car" and pack.zip:
		var eye=pack.driver_position()
		if pack.native and m.model.get_extension().to_lower()=="dae" and root.has_meta("beam_eyes"):
			eye=root.get_meta("beam_eyes")
		if eye is Vector3:
			var size:Vector3=ready.get_meta("extent")
			var position:Vector3=root.transform*eye
			if absf(position.x)<=size.x*0.5 and absf(position.z)<=size.z*0.5 and position.y>=0.0 and position.y<=size.y:
				ready.set_meta("driver_position",position)
				ready.set_meta("integrated_cabin",true)
			else: report.warn("Точка камеры за границами модели. Координаты пропущены.")
		audio.attach(ready,pack)
		if report.error:
			ready.free()
			return null
	return ready

func install(source:String, kind:String) -> String:
	if job: return ""
	job=Job.new(maximum)
	return finish(prepare(source,kind,job))

func install_async(source:String, kind:String, tree:SceneTree) -> String:
	if job: return ""
	job=Job.new(maximum)
	worker=Thread.new()
	if worker.start(prepare.bind(source,kind,job))!=OK:
		last_report=Report.new()
		last_report.fail("Не удалось запустить фоновый импорт.")
		job=null
		return ""
	while worker.is_alive():
		await tree.process_frame
	return finish(worker.wait_to_finish())

# No active nodes or shared catalog mutations on this worker.
func prepare(source:String, kind:String, task) -> Dictionary:
	var report:=Report.new()
	var result:={"report":report}
	var pending:=directory.path_join(".installing")
	if not task.copy(source,pending,report): return result
	var pack:=Pack.new()
	if not pack.open(pending,kind,report,source.uri_decode().get_file(),task): return result
	var m:=pack.manifest
	if FileAccess.file_exists(path_of(m)):
		report.fail("Этот мод уже установлен · "+m.id)
		return result
	if task.cancelled(): return result
	task.step("Распаковка и чтение модели",50)
	if pack.native or (m.type!="library" and m.model.get_extension().to_lower()=="glb"):
		var bytes:=vehicle.convert(pack) if pack.native else pack.bytes(m.model)
		if pack.native and not bytes.is_empty() and not task.cancelled():
			if not vehicle.stage(directory.path_join(".converting"),bytes,pack): return result
		if bytes.is_empty() or report.error or task.cancelled(): return result
		task.step("Геометрия и материалы",78)
		var textures:=Textures.new(task)
		result["textures"]=textures
		result["state"]=assets.decoders.glb.decode(bytes,report,textures)
		if not result.state: return result
	result["pack"]=pack
	task.step("Проверка 3D-сцены",94)
	return result

func finish(plan:Dictionary) -> String:
	last_report=plan.get("report",Report.new())
	var id:=""
	if job.cancelled():
		last_report.fail("Импорт отменён.")
	elif plan.has("pack") and not last_report.error and job.commit_allowed():
		id=commit_package(plan)
	elif not last_report.error:
		last_report.fail("Не удалось подготовить мод.")
	cleanup()
	worker=null
	job=null
	return id

func commit_package(plan:Dictionary) -> String:
	var pack=plan.pack
	var m:Dictionary=pack.manifest
	if catalog.has(m.id) or FileAccess.file_exists(path_of(m)):
		last_report.fail("Этот мод уже установлен · "+m.id)
		return ""
	var sample := instantiate(pack,last_report,plan)
	if not sample: return ""
	sample.free()
	if last_report.error: return ""
	if pack.native and DirAccess.rename_absolute(directory.path_join(".converting"),vehicle.cache_path(directory,pack))!=OK:
		last_report.fail("Не удалось сохранить кэш автомобиля.")
		return ""
	if DirAccess.rename_absolute(pack.path,path_of(m)) != OK:
		if pack.native: DirAccess.remove_absolute(vehicle.cache_path(directory,pack))
		last_report.fail("Не удалось сохранить мод.")
		return ""
	catalog[m.id] = m
	labels.set_value("names",m.id,m.name)
	if labels.save(directory.path_join("labels.cfg"))!=OK:
		last_report.warn("Не удалось сохранить название файла.")
	var problem := status(m.id)
	if problem: last_report.warn(problem)
	return m.id
