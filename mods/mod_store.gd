extends RefCounted
const Level=preload("res://mods/beam_level.gd")
const World=preload("res://mods/level_world.gd")
const Storage=preload("res://mods/storage.gd")
const Bundle=preload("res://mods/archive_bundle.gd")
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
var scratch: String
var catalog := {}
var disabled := []
var issues := []
var labels := ConfigFile.new()
var last_report := Report.new()
var maximum:=false
var limits:Dictionary={}
var job
var worker:Thread
var staging:=[]
var reviewed:={}
var review:Bundle

func cleanup() -> void:
	clean_working_files(scratch)
	clean_working_files(directory) # Legacy files and installed cache rebuilds.

func clean_working_files(folder:String) -> void:
	for filename in [".installing",".converting",".dae-working","labels.cfg.tmp",".terrain-working"]:
		var temporary:=folder.path_join(filename)
		if FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(temporary)

func shutdown() -> void:
	if job: job.cancel()
	if worker and worker.is_started(): worker.wait_to_finish()
	if review: review.release()
	cleanup()
	discard()

func _init(folder := "user://mods") -> void:
	directory = ProjectSettings.globalize_path(folder)
	DirAccess.make_dir_recursive_absolute(directory)
	scratch=directory.path_join(".import")
	DirAccess.make_dir_recursive_absolute(scratch)
	Storage.recover(directory)
	Storage.recover(scratch)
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
		if tokens.size()!=2 or not Pack.valid_id(tokens[0]) or not pack.open(directory.path_join(filename),tokens[1],report,labels.get_value("names",tokens[0],tokens[0]),null,tokens[0],labels.get_value("choice",tokens[0],{})) or pack.manifest.id!=tokens[0] or pack.manifest.type!=tokens[1]:
			issues.append(filename+" · "+report.describe())
			continue
		catalog[pack.manifest.id] = pack.manifest

func status(id:String) -> String:
	return dependencies.check(id,catalog,disabled)

func path_of(m:Dictionary) -> String:
	return directory.path_join(m.id+"."+m.type+".mod")

func get_pack(m:Dictionary, report) -> RefCounted:
	var pack := Pack.new()
	if not pack.open(path_of(m),m.type,report,m.name,Job.new(maximum,limits),m.id,labels.get_value("choice",m.id,{})) or pack.manifest.id!=m.id or pack.manifest.type!=m.type: return null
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

func read_installed_level(path:String, id:String, title:String, choice:Dictionary, task, report) -> Dictionary:
	var pack:=Pack.new()
	if not pack.open(path,"map",report,title,task,id,choice): return {}
	if pack.manifest.id!=id or pack.manifest.type!="map" or not pack.choice.get("level",false):
		report.fail("Изменился тип установленной карты.")
		return {}
	var level:=Level.new()
	if not level.read(pack,directory,false) or task.cancelled(): return {}
	var roads=World.prepare_roads(level)
	if not roads: return {}
	task.step("Подготовка старта",95)
	return {"pack":pack,"level":level,"roads":roads}

func read_installed_model(path:String, id:String, title:String, choice:Dictionary, task, report, kind:String) -> Dictionary:
	var pack:=Pack.new()
	if not pack.open(path,kind,report,title,task,id,choice): return {}
	if pack.manifest.id!=id or pack.manifest.type!=kind or pack.choice.get("level",false) or kind=="library":
		report.fail("Изменился тип установленной модели.")
		return {}
	var textures:=Textures.new(task)
	var decoder=assets.decoders.glb
	var plan:={"pack":pack,"textures":textures}
	var cached:=vehicle.cached_format(pack)
	if cached:
		task.step("Чтение кэша модели",25)
		var state=vehicle.read_cache(pack,directory,decoder,textures)
		if state:
			plan["state"]=state
			return plan
		if report.error or task.cancelled(): return {}
	elif pack.manifest.model.get_extension().to_lower()!="glb":
		report.foreign([pack.manifest.model])
		return {}
	var bytes:=vehicle.convert(pack) if cached else pack.bytes(pack.manifest.model)
	if bytes.is_empty() or report.error or task.cancelled(): return {}
	if cached:
		# Only publish this temporary file after validating the detached scene.
		if not vehicle.stage(scratch.path_join(".converting"),bytes,pack): return {}
		plan["cache"]=vehicle.cache_path(directory,pack)
	task.step("Геометрия и материалы",78)
	plan["state"]=decoder.decode(bytes,report,textures)
	return plan if plan.state else {}

func load_level_async(id:String,tree:SceneTree) -> Node3D:
	return await load_installed(id,tree,true)

func load_installed(id:String,tree:SceneTree,level:=false) -> Node3D:
	if job: return null
	last_report=Report.new()
	var reason:=status(id)
	if reason:
		last_report.fail(reason)
		return null
	job=Job.new(maximum,limits)
	job.step("Открытие карты" if level else "Открытие модели",0)
	var m:Dictionary=catalog[id]
	var choice:Dictionary=labels.get_value("choice",id,{}).duplicate(true)
	worker=Thread.new()
	var world:Node3D
	var reader:=read_installed_level if level else read_installed_model.bind(m.type)
	if worker.start(reader.bind(path_of(m),id,m.name,choice,job,last_report))==OK:
		while worker.is_alive(): await tree.process_frame
		var plan=worker.wait_to_finish()
		if not job.commit_allowed():
			last_report.fail("Загрузка отменена.")
		elif plan and not last_report.error:
			world=instantiate(plan.pack,last_report,plan)
		if world and plan.has("cache") and DirAccess.rename_absolute(scratch.path_join(".converting"),plan.cache)!=OK:
			last_report.warn("Модель загружена, но кэш не удалось обновить.")
		if not world and not last_report.error: last_report.fail("Не удалось открыть карту." if level else "Не удалось открыть модель.")
	else: last_report.fail("Не удалось запустить фоновую загрузку.")
	cleanup()
	worker=null
	job=null
	return world

func instantiate(pack, report, prepared:Dictionary={}) -> Node3D:
	var m:Dictionary = pack.manifest
	if pack.choice.get("level",false):
		var data=prepared.get("level")
		if not data:
			data=Level.new()
			if not data.read(pack,directory,false): return null
		var world:=World.new()
		if world.setup(data,adjustment(m.id),prepared.get("roads")): return world
		world.free()
		return null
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
	elif vehicle.cached_format(pack):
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
	job=Job.new(maximum,limits)
	return finish(prepare(source,kind,job))

func install_async(source:String, kind:String, tree:SceneTree, choice:={}, replace:="", consume_review:=false) -> String:
	if job: return ""
	job=Job.new(maximum,limits)
	# Only the final consumer of a private, already hashed copy may rename it.
	# External paths, including Android document URIs, always go through copy().
	if consume_review and source in staging and reviewed.has(source):
		job.fingerprint=reviewed[source]
		reviewed.erase(source)
	worker=Thread.new()
	if worker.start(prepare.bind(source,kind,job,choice,replace,false,not job.fingerprint.is_empty()))!=OK:
		if job.fingerprint: reviewed[source]=job.fingerprint
		worker=null
		last_report=Report.new()
		last_report.fail("Не удалось запустить фоновый импорт.")
		job=null
		return ""
	while worker.is_alive():
		await tree.process_frame
	var result:=finish(worker.wait_to_finish())
	if consume_review and source in staging and not reviewed.has(source):
		staging.erase(source)
		if FileAccess.file_exists(source): DirAccess.remove_absolute(source)
	return result

# No active nodes or shared catalog mutations on this worker.
func prepare(source:String, kind:String, task, choice:={}, replace:="", preview:=false, reviewed_copy:=false) -> Dictionary:
	var report:=Report.new()
	var result:={"report":report,"replace":replace}
	var pending:=scratch.path_join(".installing")
	if preview or (reviewed_copy and task.fingerprint and source in staging): pending=source
	elif not task.copy(source,pending,report): return result
	var pack:=Pack.new()
	if not pack.open(pending,kind,report,source.uri_decode().get_file(),task,replace,choice): return result
	var m:=pack.manifest
	if replace and (not catalog.has(replace) or replace!=m.id or catalog[replace].type!=m.type):
		report.fail("Для обновления выберите ту же категорию и идентификатор пакета.")
		return result
	if not preview and not replace and FileAccess.file_exists(path_of(m)):
		report.fail("Этот мод уже установлен · "+m.id)
		return result
	if task.cancelled(): return result
	task.step("Распаковка и чтение модели",50)
	if pack.choice.get("level",false):
		var level:=Level.new()
		if not level.read(pack,scratch,true,not preview): return result
		result["level"]=level
		if not preview:
			result["roads"]=World.prepare_roads(level)
			if not result.roads: return result
	elif pack.native or (m.type!="library" and m.model.get_extension().to_lower()=="glb"):
		var cached:=vehicle.cached_format(pack)
		var bytes:=vehicle.convert(pack) if cached else pack.bytes(m.model)
		if cached and not preview and not bytes.is_empty() and not task.cancelled():
			if not vehicle.stage(scratch.path_join(".converting"),bytes,pack): return result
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
	last_report.memory=job.memory_summary()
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
	if not plan.replace and (catalog.has(m.id) or FileAccess.file_exists(path_of(m))):
		last_report.fail("Этот мод уже установлен · "+m.id)
		return ""
	var sample := instantiate(pack,last_report,plan)
	if not sample: return ""
	sample.free()
	if last_report.error: return ""
	var target:=path_of(m)
	var backup:=target+".previous"
	var cache:=vehicle.cache_path(directory,pack) if vehicle.cached_format(pack) else ""
	if plan.replace and DirAccess.rename_absolute(target,backup)!=OK:
		last_report.fail("Нельзя сохранить предыдущую копию.")
		return ""
	if DirAccess.rename_absolute(pack.path,target)!=OK:
		if plan.replace: DirAccess.rename_absolute(backup,target)
		last_report.fail("Не удалось сохранить мод.")
		return ""
	var saved:=labels.encode_to_text()
	labels.set_value("names",m.id,m.name)
	labels.set_value("partial",m.id,last_report.partial)
	labels.set_value("choice",m.id,pack.choice)
	labels.set_value("hash",m.id,pack.job.fingerprint)
	labels.set_value("cover",m.id,pack.choice.get("cover",""))
	labels.set_value("installed",m.id,int(Time.get_unix_time_from_system()))
	var label_path:=directory.path_join("labels.cfg")
	if labels.save(label_path+".tmp")!=OK or DirAccess.rename_absolute(label_path+".tmp",label_path)!=OK:
		labels.clear()
		labels.parse(saved)
		DirAccess.remove_absolute(target)
		if plan.replace: DirAccess.rename_absolute(backup,target)
		last_report.fail("Не удалось сохранить настройки пакета.")
		return ""
	if plan.replace:
		Storage.clear_cache(directory,m.id)
		DirAccess.remove_absolute(backup)
	if plan.has("level") and DirAccess.rename_absolute(plan.level.cache,directory.path_join(m.id+".terrain"))!=OK:
		last_report.warn("Рельеф будет восстановлен из архива.")
	if cache and DirAccess.rename_absolute(scratch.path_join(".converting"),cache)!=OK:
		last_report.warn("Модель будет заново сконвертирована при открытии.")
	catalog[m.id]=m
	var problem := status(m.id)
	if problem: last_report.warn(problem)
	return m.id

func discard() -> void:
	for path in staging:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	staging.clear()
	reviewed.clear()

func existing(item:Dictionary) -> String:
	if catalog.has(item.id): return item.id
	for id in catalog:
		if labels.get_value("hash",id,"")==item.sha and catalog[id].type==item.kind and labels.get_value("choice",id,{}).get("token","")==item.choice.get("token",""):
			return id
	return ""

func inspect_file(source:String,bundle:Bundle) -> Array:
	var found:=bundle.inspect(source)
	for item in found:
		item.choice["format"]=item.ext
		item.choice["cover"]=item.cover
		item.duplicate=existing(item)!=""
		item.selected=item.kind!="model" and not item.duplicate
	bundle.task.step("Каталог готов",100)
	return found

func inspect(source:String,tree:SceneTree) -> Array:
	if job: return []
	job=Job.new(maximum,limits)
	last_report=Report.new()
	worker=Thread.new()
	var result:=[]
	review=Bundle.new(scratch,job,last_report)
	if worker.start(inspect_file.bind(source,review))==OK:
		while worker.is_alive(): await tree.process_frame
		result=worker.wait_to_finish()
	else: last_report.fail("Не удалось запустить просмотр архива.")
	if job.cancelled():
		last_report.fail("Поиск отменён.")
		result=[]
	for item in result:
		if reviewed.has(item.source): continue
		staging.append(item.source)
		reviewed[item.source]=item.sha
	review.release(reviewed)
	review=null
	worker=null
	job=null
	return result

func preview_plan(item:Dictionary,task) -> Dictionary:
	task.fingerprint=item.sha
	if item.cover:
		var archive=Pack.Archive.new()
		var diag:=Report.new()
		var f:=FileAccess.open(item.source,FileAccess.READ)
		if f and archive.open(item.source,f,task,diag) and archive.entries.has(item.cover) and archive.entries[item.cover].size<=8388608:
			var data:PackedByteArray=archive.read(item.cover,8388608)
			var dim:=Textures.dimensions(data)
			if dim.x>0 and dim.y>0 and dim.x<=4096 and dim.y<=4096 and dim.x*dim.y<=mini(task.budget/8,8388608):
				var image:=Textures.decode(data,dim)
				if image:
					var factor:=minf(1,448.0/maxi(dim.x,dim.y))
					if factor<1: image.resize(maxi(1,int(dim.x*factor)),maxi(1,int(dim.y*factor)))
					return {"image":image}
	if item.kind in ["library","model"]: return {}
	# Automatic thumbnails must not trigger a second full conversion of
	# a large archive. Explicit installation always uses the normal reader.
	if FileAccess.get_size(item.source)>mini(task.budget/2,128*1048576): return {}
	return prepare(item.source,item.kind,task,item.choice,"",true)

func preview(item:Dictionary,tree:SceneTree) -> Variant:
	if job: return null
	job=Job.new(maximum,limits)
	worker=Thread.new()
	var result=null
	if worker.start(preview_plan.bind(item.duplicate(true),job))==OK:
		while worker.is_alive(): await tree.process_frame
		var plan:Dictionary=worker.wait_to_finish()
		if not job.cancelled():
			if plan.has("image"): result=plan.image
			elif plan.has("state"): result=assets.decoders.glb.scene(plan.state,plan.report)
			elif plan.has("level"):
				result=level_preview(plan.level)
		cleanup()
	worker=null
	job=null
	return result

func level_preview(level) -> Node3D:
	var pages:=preload("res://mods/terrain_pages.gd").new()
	if not pages.open(level): return null
	var pose:Vector3=level.xyz(level.spawns[0].position) if level.spawns else level.offset+Vector3(-1,0,1)*level.step*level.side*.5
	var center:=pages.cell_key(pose)
	var paint:=preload("res://mods/level_materials.gd").new(level)
	var model:=Node3D.new()
	for i in range(-1,2):
		for j in range(-1,2):
			var part:=Node3D.new()
			pages.build(part,center+Vector2i(i,j),paint)
			for mesh in part.get_children():
				if mesh is MeshInstance3D:
					part.remove_child(mesh)
					model.add_child(mesh)
			part.free()
	return model

func install_choice(item:Dictionary,tree:SceneTree,replace:="",consume_review:=false) -> String:
	return await install_async(item.source,item.kind,tree,item.choice,replace,consume_review)

func reinstall(id:String,tree:SceneTree) -> String:
	if not catalog.has(id): return ""
	return await install_async(path_of(catalog[id]),catalog[id].type,tree,labels.get_value("choice",id,{}),id)
