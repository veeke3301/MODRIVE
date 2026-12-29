extends SceneTree
## Opt-in inspection only. No level content is distributed. This is not a driving test.
const Store=preload("res://mods/mod_store.gd")
const Level=preload("res://mods/beam_level.gd")
const Materials=preload("res://mods/level_materials.gd")

func _init(): call_deferred("run")

func run():
	var inputs:=OS.get_cmdline_user_args()
	if inputs.is_empty():
		quit(2)
		return
	var store:=Store.new("user://level-probe-"+str(Time.get_ticks_usec()))
	var cards:=await store.inspect(inputs[0],self)
	var ok:=false
	for card in cards:
		if card.ext!="level": continue
		var pack:=Store.Pack.new()
		var task:=Store.Job.new()
		task.fingerprint=card.sha
		var report:=Store.Report.new()
		if pack.open(card.source,"map",report,card.title,task,"",card.choice):
			var level:=Level.new()
			ok=level.read(pack,store.directory,true)
			print("map=",card.title," preview=",card.cover," side=",level.side," step=",level.step," layers=",level.layers," roads=",level.roads.size()," props=",level.props.size()," starts=",level.spawns.size())
			if ok and level.side:
				var materials:=Materials.new(level)
				var found:=0
				for key in ["MapDiffuse","AsphaltRoad_lanes"]:
					var m:=materials.material(key,key.begins_with("Asphalt"))
					if m.albedo_texture:
						print("texture ",key," ",m.albedo_texture.get_size())
						found+=1
				if card.title=="Desert Highway":
					ok=level.side==4096 and level.step==4 and level.layers.size()==11 and level.roads.size()==323 and level.spawns.size()==13 and level.props.size()>0 and found==2
			ok=ok and not report.error
		print(report.describe())
		break
	# Until the runtime exists, legacy selection must explicitly diagnose a level.
	if ok:
		var old:=Store.Pack.new()
		var diag:=Store.Report.new()
		var task:=Store.Job.new()
		task.fingerprint=cards[0].sha
		ok=old.open(cards[0].source,"map",diag,"",task) and old.manifest.type=="map" and old.choice.get("level",false)
		print("legacy picker recognizes map=",ok)
	if not ok: print("FAIL ",store.last_report.describe())
	store.shutdown()
	quit(0 if ok else 1)
