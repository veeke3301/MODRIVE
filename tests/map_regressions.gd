extends SceneTree
## Reproducible map regressions, using only generated data.
const Job=preload("res://mods/import_job.gd")
const Level=preload("res://mods/beam_level.gd")
const Pages=preload("res://mods/terrain_pages.gd")
const Roads=preload("res://mods/level_roads.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
var checks:=0
var failures:=0

class Fixture:
	var job:=Job.new()
	var report:=Report.new()
	var choice:={"folder":"wrapper/levels/demo/"}
	var files:={}
	var names:Array[String]=[]
	var lookup:={}
	var zip:={"expanded_total":0}
	func put(path:String,bytes:PackedByteArray) -> void:
		names.append(path)
		lookup[path.to_lower()]=path
		files[path]=bytes
	func bytes(path:String) -> PackedByteArray: return files.get(path,PackedByteArray())
	func byte_size(path:String) -> int: return bytes(path).size()

func expect(ok:bool,label:String) -> void:
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)

func make_level():
	var level:=Level.new()
	level.pack=Fixture.new()
	level.folder=level.pack.choice.folder
	return level

func test_index() -> void:
	var level=make_level()
	level.pack.job.budget=8*1048576
	var pages:=Pages.new()
	pages.level=level
	pages.size=65536
	pages.step=1
	for y in [10,20]:
		level.index_object({"class":"DecalRoad","nodes":[[1,y,0,4],[34001,y,0,4]]})
	var roads:=Roads.new()
	expect(roads.index(pages) and not level.pack.report.error,"compact index fits memory beyond old budget/384 threshold")
	expect(roads.samples>level.pack.job.budget/384 and roads.samples==22668 and roads.references>=roads.samples,"no loss of samples in a low-budget profile")
	expect(roads.index_bytes<roads.index_budget and roads.index_bytes>roads.references*8,"reserve packed capacity and page keys")
	level.pack.job.limits.road_samples=100
	expect(not Roads.new().index(pages) and level.pack.report.error.contains("предел 100"),"diagnostic cap explains rejection")
	level.pack.report=Report.new()
	level.pack.job.limits.road_samples=1000000000
	level.pack.job.budget=96
	expect(not Roads.new().index(pages) and level.pack.report.error.contains("памяти"),"diagnostic cap cannot bypass actual memory checks")
	level.pack.report=Report.new()
	level.pack.job.budget=8*1048576
	level.pack.job.limits.clear()
	level.roads.clear()
	level.index_object({"class":"DecalRoad","nodes":[[1,5,0,4],[10,5,90000,4]]})
	roads=Roads.new()
	expect(roads.index(pages) and roads.samples==3 and roads.lengths[1]==9.0,"terrain-projected road uses horizontal distance despite arbitrary Z")

func _init() -> void:
	test_index()
	print("Map regressions ",checks," checks, ",failures," failures")
	quit(0 if not failures else 1)
