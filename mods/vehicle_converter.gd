extends RefCounted
const Builder = preload("res://mods/vehicle_builder.gd")
const Kn5 = preload("res://mods/kn5_reader.gd")
const Dae = preload("res://mods/dae_reader.gd")
const Beam = preload("res://mods/beam_config.gd")
const REVISION := "v%d" % preload("res://mods/storage.gd").CACHE_REVISION

func cache_path(directory:String, pack) -> String:
	# Native models use only data inside their immutable source. The generated
	# identifier includes its SHA-256 prefix, covering textures and configuration.
	return directory.path_join(pack.manifest.id+"."+REVISION+("-max" if pack.job.maximum else "")+".glb")

func cached_format(pack) -> bool:
	return pack.native or (pack.manifest.type!="library" and pack.manifest.get("model","").get_extension().to_lower()=="glb" and preload("res://mods/model_file.gd").needed(pack,pack.manifest.model))

func convert(pack) -> PackedByteArray:
	if not pack.native:
		return preload("res://mods/glb_converter.gd").new().prepare_file(pack)
	var builder:=Builder.new(pack)
	var empty:=PackedByteArray()
	if pack.models[0].get_extension().to_lower()=="kn5":
		if not Kn5.new().read(pack,builder): return empty
	else:
		var config:=Beam.new()
		if not config.read(pack,builder): return empty
		for i in pack.models.size():
			var file:String=pack.models[i]
			if pack.job.cancelled(): return empty
			pack.job.step("DAE · %d из %d" % [i+1,pack.models.size()],52+int(21*i/pack.models.size()))
			if not Dae.new().read(pack,builder,config,file): return empty
		config.finish()
		if config.skip_count: pack.report.warn("Исключены детали других комплектаций · "+str(config.skip_count))
	if pack.report.error or pack.job.cancelled(): return empty
	pack.job.step("Сборка модели MODRIVE",74)
	return builder.build()

func stage(path:String,bytes:PackedByteArray,pack) -> bool:
	var folder:=DirAccess.open(path.get_base_dir())
	if not folder or not pack.job.fits_disk(folder.get_space_left(),bytes.size()):
		return pack.report.fail("Недостаточно места для кэша автомобиля.")
	var out:=FileAccess.open(path,FileAccess.WRITE)
	if not out or not out.store_buffer(bytes): return pack.report.fail("Не удалось записать кэш автомобиля.")
	out.flush()
	var ok:=out.get_error()==OK and out.get_length()==bytes.size()
	out.close()
	return ok or pack.report.fail("Неполная запись кэша автомобиля.")

func load_scene(pack, directory:String, decoder, textures) -> Node3D:
	var decoded=read_cache(pack,directory,decoder,textures)
	if decoded: return decoder.scene(decoded,pack.report)
	if pack.report.error or pack.job.cancelled(): return null
	var bytes:=self.convert(pack)
	if bytes.is_empty(): return null
	var root:Node3D=decoder.convert(bytes,pack.report,textures)
	if root:
		var file:=cache_path(directory,pack)
		var tmp:=file+".tmp"
		if not stage(tmp,bytes,pack) or DirAccess.rename_absolute(tmp,file)!=OK:
			if FileAccess.file_exists(tmp): DirAccess.remove_absolute(tmp)
			root.free()
			pack.report.fail("Не удалось обновить кэш.")
			return null
	return root

# GLTFDocument can parse buffers on the import worker. Scene creation belongs
# to the main thread. A cache miss is recoverable, memory pressure is not.
func read_cache(pack, directory:String, decoder, textures) -> Variant:
	var file:=cache_path(directory,pack)
	if FileAccess.file_exists(file) and FileAccess.get_size(file)<=pack.job.budget:
		if not pack.job.headroom(FileAccess.get_size(file)*2):
			pack.report.fail("Недостаточно свободной ОЗУ для открытия модели из кэша.")
			return null
		var check:=preload("res://mods/mod_diagnostics.gd").new()
		var state=decoder.decode(FileAccess.get_file_as_bytes(file),check,textures)
		if state: return state
		if pack.job.cancelled(): return null
		if check.error==decoder.MEMORY_ERROR:
			# Retrying conversion of an intact model would allocate even more.
			pack.report.fail(check.error)
			return null
		pack.report.warn("Повреждён кэш. Модель восстановлена из исходного файла.")
		textures.pixels=0
	return null
