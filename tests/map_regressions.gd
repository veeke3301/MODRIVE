extends SceneTree
## Reproducible map regressions, using only generated data.
const Job=preload("res://mods/import_job.gd")
const Level=preload("res://mods/beam_level.gd")
const Pages=preload("res://mods/terrain_pages.gd")
const Roads=preload("res://mods/level_roads.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
const Materials=preload("res://mods/level_materials.gd")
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

func test_terrain_metadata() -> void:
	var level=make_level()
	level.side=32
	level.terrain_file=level.folder+"art/terrains/grid.ter"
	level.pack.put(level.terrain_file,PackedByteArray())
	var path:String=level.folder+"grid.terrain.json"
	var meta:={"size":32,"squareSize":"1.5","maxHeight":" 96 ","datafile":"/levels/demo/art/terrains/grid.ter"}
	level.pack.put(path,JSON.stringify(meta).to_utf8_buffer())
	var data:Dictionary=level.terrain_metadata()
	expect(Level.positive(data.get("squareSize"),1,1000)==1.5 and Level.positive(data.get("maxHeight"),2048,50000)==96,"root metadata linked by TER path, literal metre fields")
	for invalid in ["NaN","1200","1 + 2","0","1e99"]:
		expect(Level.positive(invalid,3,1000)==3,"reject unsafe or out-of-range terrain field "+invalid)
	meta.size=64
	level.pack.put(path,JSON.stringify(meta).to_utf8_buffer())
	expect(level.terrain_metadata().is_empty(),"ignore wrong grid dimensions")
	meta.size=32
	meta.datafile="/levels/other/art/terrains/grid.ter"
	level.pack.put(path,JSON.stringify(meta).to_utf8_buffer())
	expect(level.terrain_metadata().is_empty(),"ignore descriptor for an unrelated level")

func test_road_visibility() -> void:
	var level=make_level()
	var pages:=Pages.new()
	pages.level=level
	pages.size=33
	pages.step=1
	var points:=PackedVector3Array()
	var paint:=PackedByteArray()
	paint.resize(33*33)
	for y in 33:
		for x in 33: points.append(Vector3(-x,2,y))
	pages.pages[Vector2i.ZERO]={"w":33,"h":33,"points":points,"paint":paint}
	var empty_id:="00000000-0000-0000-0000-000000000000"
	level.index_object({"class":"DecalRoad","persistentId":empty_id,"nodes":[[1,8,90000,4],[25,8,75000,4]]})
	level.index_object({"class":"DecalRoad","persistentId":empty_id,"isRenderEnabled":false,"nodes":[[1,5,2,4],[25,5,2,4]]})
	expect(level.roads.size()==2,"unset object IDs are not unique IDs")
	var roads:=Roads.new()
	expect(roads.index(pages) and roads.samples==8,"disabled decals do not create a visible road")
	expect(roads.spawn(Vector3(-10,2,5),Vector3.LEFT).origin.is_equal_approx(Vector3(-10,2,8)),"spawn follows projected decal, independent of arbitrary node height")
	for hidden in [true,false]:
		level.roads.clear()
		level.index_object({"class":"MeshRoad","isRenderEnabled":not hidden,"topMaterial":"road_invisible","sideMaterial":"edge","nodes":[[2,5,9,4],[25,5,9,4]]})
		roads=Roads.new()
		expect(roads.index(pages),"index collision-only MeshRoad")
		var groups:={}
		var faces:=PackedVector3Array()
		for span in roads.spans[Vector2i.ZERO]:
			roads.solid_span(roads.span_data(span),groups,faces,true)
		expect(not faces.is_empty() and faces[0].y==9 and (groups.is_empty() if hidden else groups.keys()==["edge"]),"keep authored bridge collision, omit only hidden faces")

func test_terrain_material() -> void:
	var level=make_level()
	var pack=level.pack
	var color:=Image.create_empty(4,4,false,Image.FORMAT_RGBA8)
	color.fill(Color(.6,.4,.2))
	for name in ["tint.png","layer.png","normal.png","classic.png"]:
		pack.put(level.folder+"art/"+name,color.save_png_to_buffer())
	pack.put("wrapper/assets/common/wall.png",color.save_png_to_buffer())
	pack.put(level.folder+"art/wall.png",color.save_png_to_buffer())
	var spec:={"terrain_key":{"internalName":"surface","class":"TerrainMaterial",
		"baseColorBaseTex":"/levels/demo/art/tint.png","baseColorBaseTexSize":64,
		"normalBaseTex":"normal.png","baseColorDetailTex":"layer.png","baseColorDetailStrength":[0,.4],
		"baseColorDetailTexSize":2,"diffuseMap":"classic.png","diffuseSize":8},
		"distinct":{"class":"Material","mapTo":"surface","Stages":[{"baseColorMap":"/assets/common/wall.png"}]}}
	var file:String=level.folder+"art/main.materials.json"
	pack.put(file,JSON.stringify(spec).to_utf8_buffer())
	level.index_materials(file)
	level.terrain.materialTextureSet="set"
	level.layers=["surface"]
	var paint:=Materials.new(level)
	var pages:=Pages.new()
	pages.level=level
	var parent:=Node3D.new()
	var d:={"w":2,"h":2,"points":PackedVector3Array([Vector3.ZERO,Vector3.LEFT,Vector3.BACK,Vector3.LEFT+Vector3.BACK]),
		"paint":PackedByteArray([0,0,0,0]),"uv":PackedVector2Array([Vector2.ZERO,Vector2.RIGHT,Vector2.DOWN,Vector2.ONE]),
		"normals":PackedVector3Array([Vector3.UP,Vector3.UP,Vector3.UP,Vector3.UP])}
	expect(pages.emit_page(parent,d,paint,0),"build terrain with imported material")
	var mesh:ArrayMesh=parent.get_child(0).mesh
	var surface:StandardMaterial3D=mesh.surface_get_material(0)
	expect(surface.albedo_texture!=null and surface.albedo_texture==paint.images.get(level.folder+"art/tint.png") and surface.uv1_scale.x==1.0/64,"TerrainBlock with texture set uses base colour and authored metres")
	expect(surface.normal_enabled and surface.detail_enabled and surface.uv2_scale.y==.5 and mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2]!=null,"detail strength vector and material UV2 survive terrain build")
	var wall:=paint.material("surface",false,false)
	expect(wall.albedo_texture!=null and wall.albedo_texture==paint.images.get("wrapper/assets/common/wall.png"),"shared assets by exact path, distinct terrain and static materials")
	# Only a registered full-map raster overrides the PBR tile length.
	level.side=32
	level.step=2
	level.terrain.minimapImage="levels/demo/art/tint.png"
	level.terrain_materials.surface.diffuseSize=64
	level.terrain_materials.surface.baseColorBaseTexSize=4
	surface=Materials.new(level).material("surface")
	expect(surface.uv1_scale.x*level.side*level.step==1.0 and surface.uv2_scale.y==.5,"one minimap projection over the full raster, detail scale preserved")
	level.terrain.minimapImage="levels/demo/art/wall.png"
	expect(Materials.new(level).material("surface").uv1_scale.y==.25,"ordinary tiled PBR texture retains its own scale")
	level.terrain_materials.surface.diffuseSize=8
	level.terrain.clear()
	paint=Materials.new(level)
	surface=paint.material("surface")
	expect(surface.albedo_texture!=null and surface.albedo_texture==paint.images.get(level.folder+"art/classic.png") and surface.uv1_scale.x==.125,"classic TerrainBlock prefers original diffuse map and scale")
	pack.job.limits.texture_pixels=16
	paint=Materials.new(level)
	paint.image_file(level.folder+"art/tint.png")
	expect(paint.image_file(level.folder+"art/layer.png")==null and paint.pixels==16 and "текстур" in pack.report.describe(),"exhausted diagnostic texture budget is reported")
	parent.free()

func _init() -> void:
	test_index()
	test_terrain_metadata()
	test_road_visibility()
	test_terrain_material()
	print("Map regressions ",checks," checks, ",failures," failures")
	quit(0 if not failures else 1)
