extends SceneTree
# Opt-in inventory on original, local ZIPs. No copies, geometry conversion or install.
# XDG_DATA_HOME=... godot --headless --script tests/discovery_probe.gd -- /path/mod.zip ...
const Discovery=preload("res://mods/discovery.gd")
const Pack=preload("res://mods/package_reader.gd")
const Job=preload("res://mods/import_job.gd")
const Report=preload("res://mods/mod_diagnostics.gd")

func probe(path:String) -> bool:
	var start:=Time.get_ticks_msec()
	var job:=Job.new()
	var report:=Report.new()
	job.fingerprint=FileAccess.get_sha256(path)
	if not job.fingerprint: return false
	var scan:=Discovery.new()
	var cards:=scan.scan(path,path.get_file(),job,report)
	print("Inventory ",path.get_file()," · ",cards.size()," · ",Time.get_ticks_msec()-start," ms incl. SHA-256 · ",report.describe())
	if not cards or report.error: return false
	var ids:={}
	var groups:={}
	for card in cards:
		if ids.has(card.id):
			print("FAIL duplicate ID ",card.title)
			return false
		ids[card.id]=true
		var folder:String=card.choice.get("folder","")
		var group:String=card.kind+" · "+folder
		if not groups.has(group): groups[group]=[]
		groups[group].append(card)
	for group in groups:
		var first:Dictionary=groups[group][0]
		var pack:=Pack.new()
		var diag:=Report.new()
		if not pack.open(path,first.kind,diag,first.title,job,"",first.choice) or pack.manifest.id!=first.id or pack.manifest.type!=first.kind:
			print("FAIL package ",first.title," ",diag.describe())
			return false
		print("  ",group," · ",groups[group].size(), " · ",first.title," · ",first.choice.get("pc","")," · ",pack.models.size()," models, ",pack.names.size()," members")
	return true

func _init() -> void:
	var files:=OS.get_cmdline_user_args()
	var failed:=files.is_empty()
	for file in files:
		if not probe(file): failed=true
	quit(1 if failed else 0)
