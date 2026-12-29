extends SceneTree
## Opt-in analysis of a private map ZIP, without installation or model files
## in this repository. Run only on a private scratch copy of the input.
const Pack=preload("res://mods/package_reader.gd")
const Level=preload("res://mods/beam_level.gd")
const Pages=preload("res://mods/terrain_pages.gd")
const Roads=preload("res://mods/level_roads.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
const Job=preload("res://mods/import_job.gd")

func _init() -> void:
	var args:=OS.get_cmdline_user_args()
	if not args:
		print("Supply a local ZIP and optional import budget in MiB after --")
		quit(2)
		return
	var dir:=ProjectSettings.globalize_path("user://map-probe-"+str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(dir)
	var report:=Report.new()
	var job:=Job.new()
	if args.size()>1: job.budget=clampi(args[1].to_int(),8,1536)*1048576
	var pack:=Pack.new()
	var level:=Level.new()
	var pages:=Pages.new()
	var roads:=Roads.new()
	var start:=Time.get_ticks_msec()
	var ok:=pack.open(args[0],"map",report,"",job)
	if ok: ok=level.read(pack,dir,true)
	print("scene=",ok," budget=",job.budget," side=",level.side," records=",level.records," props=",level.props.size()," roads=",level.roads.size()," nodes=",level.node_count," time_ms=",Time.get_ticks_msec()-start)
	if ok: ok=pages.open(level) and roads.index(pages)
	print("index=",ok," samples=",roads.samples," refs=",roads.span_references," time_ms=",Time.get_ticks_msec()-start," godot_peak=",OS.get_static_memory_peak_usage())
	print(report.describe())
	if pages.file: pages.file.close()
	if level.cache and FileAccess.file_exists(level.cache): DirAccess.remove_absolute(level.cache)
	DirAccess.remove_absolute(dir)
	quit(0 if ok and not report.error else 1)
