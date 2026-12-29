extends SceneTree
## Isolated own-data regressions, plus optional read-only index of a supplied ZIP.
const Level=preload("res://mods/beam_level.gd")
const Roads=preload("res://mods/level_roads.gd")
const Pages=preload("res://mods/terrain_pages.gd")
const Store=preload("res://mods/mod_store.gd")
const Job=preload("res://mods/import_job.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
const Props=preload("res://mods/level_props.gd")
var checks:=0
var failures:=0

class FakePack:
	var zip:={"expanded_total":0}
	var choice:={"folder":"outer/levels/test/"}
	var report:=Report.new()
	var job:=Job.new()
	var files:={}
	var lookup:={}
	func put(path:String,text:String) -> void:
		files[path]=text.to_utf8_buffer()
		lookup[path.to_lower()]=path
	func byte_size(path:String) -> int: return files.get(path,PackedByteArray()).size()
	func bytes(path:String) -> PackedByteArray: return files.get(path,PackedByteArray())

func expect(ok:bool,label:String) -> void:
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)

func _init() -> void: call_deferred("run")

func data() -> Dictionary:
	var pack:=FakePack.new()
	var level:=Level.new()
	level.pack=pack
	level.folder=pack.choice.folder
	pack.put(level.folder+"nested/test.dae","")
	pack.put("outer/assets/props/test.dae","")
	pack.put("outer/levels/other/stranger.dae","")
	var pref:=level.folder+"nested/group.prefab.json"
	pack.put(pref,"\n".join([JSON.stringify({"class":"SimGroup"}),JSON.stringify({"class":"TSStatic","shapeName":"test.dae","position":[2,0,0]}),JSON.stringify({"class":"Prefab","filename":"group.prefab.json"})]))
	var scene:=level.folder+"main/items.level.json"
	pack.put(scene,"\n".join([JSON.stringify({"class":"TerrainBlock","terrainFile":"theTerrain.ter","position":[0,0,0]}),"{bad",JSON.stringify({"class":"Prefab","filename":"nested/group.prefab.json","position":[4,0,0]}),JSON.stringify({"class":"TSStatic","shapeName":"/assets/props/test.dae","persistentId":"same","position":[8,0,0]}),JSON.stringify({"class":"TSStatic","shapeName":"/assets/props/test.dae","persistentId":"same"})]))
	level.index_scene(scene)
	expect(level.props.size()==2,"local and shared TSStatic plus persistent-id dedup")
	expect(level.skipped.get("Строки некорректного JSON",0)==1,"recover malformed NDJSON with diagnostic")
	expect(level.skipped.get("Зацикленная/глубокая ссылка Prefab",0)==1,"prefab recursion bounded")
	if level.props:
		var pose:Transform3D=level.props[0][1].get("_modrive_pose")
		expect(pose.origin.is_equal_approx(Vector3(-6,0,0)),"prefab child relative translation")
	expect(not level.resolve("/levels/other/stranger.dae") and not level.resolve("../test.dae") and not level.resolve("https://example.test/x.dae"),"no other level, traversal or network references")
	var road_data:={"class":"DecalRoad","material":"road","nodes":[[8,14,0,6],[24,18,0,5],[24,18,0,4],[45,39,0,6],[54,40,0,5]]}
	level.index_object(road_data)
	level.index_object({"class":"MeshRoad","topMaterial":"deck","sideMaterial":"side","bottomMaterial":"bottom","widthSubdivisions":1,"nodes":[[4,5,0,4,.5,0,0,1],[9,5,1,4,.5,0,0,1],[18,10,3,4,.5,0,0,1],[32,20,3,4,.5,0,0,1],[50,24,0,4,.5,0,0,1]]})
	expect(level.roads.size()==2 and level.roads[0].points.size()==4 and is_equal_approx(level.roads[0].widths[1],4),"coincident road nodes collapse without losing final width")
	level.side=65
	level.step=1
	level.height=65536
	level.offset=Vector3.ZERO
	level.cache="user://stage2-map-"+str(Time.get_ticks_usec())+".ter"
	var f:=FileAccess.open(level.cache,FileAccess.WRITE)
	f.store_8(9)
	f.store_32(level.side)
	for y in level.side:
		for x in level.side:
			# Uneven terrain: alternate fractional-height steps along both axes.
			f.store_16((x+y)%3 if x>=12 and y>=12 else 0)
	for y in level.side:
		for x in level.side:
			f.store_8(255 if x==28 and y==22 else 0)
	f.close()
	var terrain:=Pages.new()
	expect(terrain.open(level),"open synthetic TER")
	var roads:=Roads.new()
	expect(roads.index(terrain),"build bounded road index")
	return {"level":level,"terrain":terrain,"roads":roads}

func test_root_paths() -> void:
	for folder in ["","wrapper/test/"]:
		var pack:=FakePack.new()
		pack.choice={"folder":folder,"root_level":true}
		var level:=Level.new()
		level.pack=pack
		level.folder=folder
		pack.put(folder+"TheTerrain.ter","")
		pack.put(folder+"art/props/bridge.dae","")
		pack.put(folder+"nested/test.dae","")
		pack.put("other/wall.dae","")
		expect(level.resolve("/levels/test/TheTerrain.ter")==folder+"TheTerrain.ter","root level remaps absolute terrain path")
		expect(level.resolve("art/props/bridge.dae")==folder+"art/props/bridge.dae","root level art")
		expect(level.resolve("./test.dae",folder+"nested")==folder+"nested/test.dae","root level relative prefab reference")
		expect(not level.resolve("../other/wall.dae") and not level.resolve("/levels/test/../other/wall.dae") and not level.resolve("https://example.org/bridge.dae"),"root level still rejects unsafe paths")
		if folder: expect(not level.resolve("wall.dae","other"),"root level cannot leave its wrapper")
		pack.choice.erase("root_level")
		expect(not level.resolve("/levels/test/TheTerrain.ter"),"root mapping requires a recognized level")

func test_placement_limits() -> void:
	var pack:=FakePack.new()
	var level:=Level.new()
	level.pack=pack
	level.folder=pack.choice.folder
	pack.put(level.folder+"sign.dae","")
	var entry:={"class":"TSStatic","shapeName":"sign.dae"}
	pack.job.limits.objects=1
	level.index_object(entry)
	level.index_object({"class":"TSStatic","shapeName":"unavailable.dae"})
	expect(level.props.size()==1 and not pack.report.error,"unavailable TSStatic does not consume placement limit")
	level.index_object(entry)
	expect(level.props.size()==1 and pack.report.error.contains("предел 1"),"diagnostic cap for retained TSStatic")
	pack.report=Report.new()
	pack.job.budget=2048
	pack.job.limits.objects=1000000
	level.index_object(entry)
	expect(level.props.size()==1 and pack.report.error.contains("памяти"),"diagnostic TSStatic cap cannot bypass memory")
	pack.report=Report.new()
	pack.job.budget=512*1048576
	level.records=250000
	level.index_tree(entry,"",Transform3D.IDENTITY)
	expect(level.props.size()==2 and not pack.report.error,"more than 250000 scene records under diagnostic budget")

func test_scene_stream() -> void:
	var dir:=ProjectSettings.globalize_path("user://stage2-lines-"+str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(dir)
	var path:=dir.path_join("level.zip")
	var scene:="levels/stream/main/items.level.json"
	var prefab:="levels/stream/main/demo.prefab.json"
	var header:='\ufeff{"class":"SpawnSphere","name":"'
	# The first byte of Я is the last byte in a block.
	var payload:=header+"a".repeat(Level.SCENE_CHUNK-header.to_utf8_buffer().size()-1)+'Я"}\r\n'
	payload+='{"class":"Prefab","filename":"demo.prefab.json","position":[4,0,0]}\n'
	payload+='{"class":"SpawnSphere","name":"last"}'
	var group:={"class":"SimGroup","children":[{"class":"TSStatic","shapeName":"sign.dae","position":[1,2,3]}]}
	var files:={scene:payload,prefab:JSON.stringify(group,"  "),"levels/stream/main/sign.dae":"test",
		"levels/stream/long.json":"x".repeat(524289)}
	var writer:=ZIPPacker.new()
	writer.open(path)
	for name in files:
		writer.start_file(name)
		writer.write_file(files[name].to_utf8_buffer())
		writer.close_file()
	writer.close()
	var pack:=Store.Pack.new()
	var report:=Report.new()
	var job:=Job.new()
	job.budget=8*1048576
	if not pack.open(path,"map",report,"",job):
		expect(false,"open scene stream fixture "+report.describe())
		return
	var level:=Level.new()
	level.pack=pack
	level.folder=pack.choice.folder
	level.index_scene(scene)
	expect(not report.error and pack.zip.streamed_total>=payload.to_utf8_buffer().size() and level.spawns.size()==2 and level.spawns[0].name.ends_with("Я") and level.spawns[1].name=="last","stream UTF-8 across chunks, BOM, CRLF and unterminated final line")
	expect(level.props.size()==1 and level.props[0][1]._modrive_pose.origin==Vector3(-5,3,2),"formatted prefab nested inside streamed items")
	expect(DirAccess.get_files_at(dir).size()==1,"release checked scene scratch file on success")
	level.index_scene("levels/stream/long.json")
	expect(report.error.contains("запись JSON") and DirAccess.get_files_at(dir).size()==1,"bound individual records and release scratch on failure")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(dir)

func test_geometry(d:Dictionary) -> void:
	var terrain=d.terrain
	var roads=d.roads
	var r:Dictionary=d.level.roads[1]
	var pts:PackedVector3Array=r.points
	for i in range(1,pts.size()-1):
		var first:Array=roads.section([r,i-1,0,1,0.0,pts[i-1].distance_to(pts[i])],1.0)
		var second:Array=roads.section([r,i,0,1,0.0,pts[i].distance_to(pts[i+1])],0.0)
		expect(Vector3(first[0]).is_equal_approx(second[0]) and Vector3(first[1]).is_equal_approx(second[1]),"consecutive spline edges align at authored node")
	var refs:=0
	var valid:=true
	for key in roads.decals:
		refs+=roads.decals[key].size()
		for span in roads.decals[key]:
			var row:Array=roads.span_data(span)
			valid=valid and row[0]==d.level.roads[0] and row[1]<row[0].points.size()-1 and row[2]<row[3] and row[5]>0
	expect(valid and refs==roads.span_references and refs>10,"compact road references recover authored segments and samples")
	var max_delta:=0.0
	var min_delta:=INF
	var triangles:=0
	for key in roads.decals:
		var groups:={}
		for span in roads.decals[key]: roads.project_span(roads.span_data(span),key,terrain.page(key),groups)
		for batch in groups.values():
			var p:PackedVector3Array=batch[0]
			var n:PackedVector3Array=batch[1]
			for i in range(0,p.size(),3):
				triangles+=1
				var at:Vector3=(p[i]+p[i+1]+p[i+2])/3.0
				var ground:float=terrain.elevation(at)
				if not is_finite(ground):
					expect(false,"decal triangle over a TerrainBlock hole")
					continue
				min_delta=minf(min_delta,at.y-ground)
				max_delta=maxf(max_delta,at.y-ground)
				if (p[i+2]-p[i]).cross(p[i+1]-p[i]).dot(n[i])<=0:
					expect(false,"decal winding/normal mismatch")
	expect(triangles>40 and min_delta>.01 and max_delta<.1,"decal triangles follow exact TER surface with bounded bias, not straight chords")
	print("synthetic decal triangles=",triangles," offset=",min_delta,"..",max_delta)
	var faces:=PackedVector3Array()
	var groups:={}
	var row_count:=0
	for key in roads.spans:
		for span in roads.spans[key]:
			roads.solid_span(roads.span_data(span),groups,faces,true)
			row_count+=1
	expect(groups.has("deck") and groups.has("side") and groups.has("bottom") and not faces.is_empty(),"physical MeshRoad retains upper, lower and lateral material groups")
	var bad_caps:=0
	for i in range(0,faces.size(),3):
		# No transverse face across the center of the initial flush ramp.
		if absf(faces[i].x+4)<.001 and absf(faces[i+1].x+4)<.001 and absf(faces[i+2].x+4)<.001: bad_caps+=1
	expect(row_count>3 and bad_caps==0,"flush ramp has no colliding entry cap")
	expect(Props.collision_label("Colmesh-1") and Props.collision_label("collision_02") and not Props.collision_label("ColorWall"),"dedicated collision names kept out of visible mesh")
	test_bridge_projection(d)
	terrain.file.close()
	DirAccess.remove_absolute(d.level.cache)

func test_bridge_projection(d:Dictionary) -> void:
	var level=d.level
	level.roads.clear()
	level.index_object({"class":"MeshRoad","topMaterial":"deck","nodes":[[6,5,2,6],[53,5,2,6]]})
	level.index_object({"class":"DecalRoad","material":"paint","overObjects":true,"nodes":[[6,5,2,2],[53,5,2,2]]})
	var roads:=Roads.new()
	expect(roads.index(d.terrain) and roads.decks.size()==2,"bridge crossing a page boundary has both projection receivers")
	var pages_with_paint:=0
	for key in roads.decals:
		var groups:={}
		for span in roads.decals[key]:
			roads.project_span(roads.span_data(span),key,d.terrain.page(key),groups)
		for p in groups.paint[0]:
			if p.y>2 and p.y<2.1:
				pages_with_paint+=1
				break
	expect(pages_with_paint==2,"project overObjects onto both halves of a streamed MeshRoad")
	level.pack.job.cancel()
	expect(not Roads.new().index(d.terrain),"cancel before indexing a road")

func test_prop_reports() -> void:
	var pack:=FakePack.new()
	var level:=Level.new()
	level.pack=pack
	var props:=Props.new()
	props.level=level
	props.remaining=1048576
	var path:="props/bridge.dae"
	pack.put(path,'<COLLADA><library_geometries><geometry id="g"><mesh><lines count="1"/></mesh></geometry></library_geometries></COLLADA>')
	var original=pack.report
	props.model(path)
	expect(pack.report==original and not original.error and original.describe().contains("bridge.dae · Линии DAE"),"prop DAE warnings retained without failing level")
	var node:=Node3D.new()
	props.models[path]={"meshes":[],"dedicated":null,"visible_shapes":[],"has_bounds":false}
	var obj:={"collisionType":"None"}
	level.props=[[path,obj]]
	props.groups[Vector2i.ZERO]=PackedInt32Array([0])
	props.build(node,Vector2i.ZERO)
	expect(not original.describe().contains("Нет геометрии"),"disabled collision is intentional")
	obj.collisionType="Visible Mesh"
	props.build(node,Vector2i.ZERO)
	expect(original.describe().contains("Нет геометрии для коллизии · bridge.dae") and not node.get_child_count(),"missing collision named without substitute")
	node.free()

func probe(input:String) -> void:
	var store:=Store.new("user://stage2-level-probe-"+str(Time.get_ticks_usec()))
	var cards:=await store.inspect(input,self)
	var ok:=false
	for card in cards:
		if card.ext!="level": continue
		var pack:=Store.Pack.new()
		var job:=Store.Job.new()
		job.fingerprint=card.sha
		var report:=Store.Report.new()
		var start:=Time.get_ticks_msec()
		if pack.open(card.source,"map",report,card.title,job,"",card.choice):
			var level:=Level.new()
			if level.read(pack,store.directory,true):
				var terrain:=Pages.new()
				var roads:=Roads.new()
				ok=terrain.open(level) and roads.index(terrain)
				print("PROBE ",card.title," side=",level.side," roads=",level.roads.size()," props=",level.props.size()," nodes=",level.node_count," samples=",roads.samples," refs=",roads.span_references," budget=",job.budget," elapsed_ms=",Time.get_ticks_msec()-start)
		print(report.describe())
		break
	expect(ok,"original ZIP scene and road index")
	store.shutdown()

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args: await probe(args[0])
	else:
		test_root_paths()
		test_placement_limits()
		test_scene_stream()
		test_geometry(data())
		test_prop_reports()
	print("STAGE2_MAP ",checks," checks, ",failures," failures")
	quit(0 if not failures else 1)
