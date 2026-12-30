extends SceneTree
# Generated data only. Exercise the ZIP lookup, Beam JSON reader, DDS decoder
# and the actual image bytes that will be stored in a vehicle GLB.
const Level=preload("res://mods/beam_level.gd")
const LevelMaterials=preload("res://mods/level_materials.gd")
const Pack=preload("res://mods/package_reader.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
const Beam=preload("res://mods/beam_config.gd")
const Builder=preload("res://mods/vehicle_builder.gd")
var failures:=0
var checks:=0

func expect(ok:bool,what:String) -> void:
	checks+=1
	if not ok:
		print("FAIL ",what)
		failures+=1

func put(z:ZIPPacker,name:String,bytes:PackedByteArray) -> void:
	z.start_file("vehicles/sample/"+name)
	z.write_file(bytes)
	z.close_file()

func png(color:Color,width:=4) -> PackedByteArray:
	var image:=Image.create_empty(width,4,false,Image.FORMAT_RGBA8)
	image.fill(color)
	return image.save_png_to_buffer()

func dds(normal:bool) -> PackedByteArray:
	# BC5 for normals and BC4 for masks, one block, omitted mip tail.
	var raw:=PackedByteArray()
	raw.resize(148+(16 if normal else 8))
	for pair in [[0,0x20534444],[4,124],[8,0xa1007],[12,4],[16,4],[20,raw.size()-148],[28,3],
			[76,32],[80,4],[84,0x30315844],[108,0x401008],[128,83 if normal else 80],[132,3],[140,1]]:
		raw.encode_u32(pair[0],pair[1])
	raw[148]=128
	if normal: raw[156]=160
	return raw

func pixel(writer,index:int) -> Color:
	var span:Dictionary=writer.doc.bufferViews[writer.doc.images[index].bufferView]
	var pic:=Image.new()
	var result:=pic.load_png_from_buffer(writer.binary.slice(span.byteOffset,span.byteOffset+span.byteLength))
	if result!=OK: return Color.BLACK
	return pic.get_pixel(0,0)

func check_level() -> void:
	var path:="user://shared-materials-%d.zip"%Time.get_ticks_usec()
	var z:=ZIPPacker.new()
	if z.open(path)!=OK:
		expect(false,"shared ZIP")
		return
	var root:="wrapper/levels/demo/"
	var shared:="wrapper/assets/stone/"
	for pair in [[shared+"wall.png",png(Color.RED)],[root+"art/wall.png",png(Color.BLUE)],
			[root+"art/other.png",png(Color.BLUE)],[root+"art/broken.dds",dds(false).slice(0,148)],
			[root+"art/mask.png",png(Color8(128,0,0))],[root+"art/@monitor.png",png(Color.GREEN)],
			[root+"art/panel.png",png(Color8(11,25,63,80))],[root+"demo.ter","stub".to_utf8_buffer()]]:
		z.start_file(pair[0])
		z.write_file(pair[1])
		z.close_file()
	z.close()
	var pack:=Pack.new()
	var report:=Report.new()
	if pack.open(path,"map",report,"",null,"",{"folder":root,"format":"level","level":true}):
		var level:=Level.new()
		level.pack=pack
		level.folder=root
		level.materials={"wall":{"_modrive_base":shared+"spec","baseColorMap":"../wall.dds"},
			"decal":{"baseColorMap":"art/broken.dds","diffuseMap":"art/panel.png"},
			"glass":{"baseColorMap":"@monitor","opacityMap":"art/mask.png"}}
		var paint:=LevelMaterials.new(level)
		var wall:=paint.material("wall",false,false)
		expect(wall.albedo_texture!=null and wall.albedo_texture==paint.images.get(shared+"wall.png"),"shared material resolves its own relative sibling before level basename")
		expect(not paint.resolve("/assets/missing/other.png") and not paint.resolve("../../levels/demo/art/wall.png",shared.trim_suffix("/")),"missing or escaping shared paths cannot borrow level files")
		var decal:=paint.material("decal",true)
		expect(decal.albedo_texture!=null and decal.transparency==BaseMaterial3D.TRANSPARENCY_ALPHA,"valid decal alias supplies its own alpha mode")
		var glass:=paint.material("glass",false,false,{"diffuseMap":"panel.png"},root+"art")
		var combined:="opacity:"+JSON.stringify([root+"art/panel.png",root+"art/mask.png"])
		expect(glass.albedo_texture!=null and glass.albedo_texture==paint.images.get(combined) and not paint.images.has(root+"art/@monitor.png"),"map opacity combines with the DAE binding instead of a runtime target or a white mask")
	else:
		expect(false,"shared map package "+report.describe())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _init() -> void:
	check_level()
	for enabled in [1.0,1,"1","TRUE",true]:
		expect(Beam.MaterialFields.flag(enabled),"numeric and text flags")
	for disabled in [0.0,0,"0","false",false,null,{},[],2.0]:
		expect(not Beam.MaterialFields.flag(disabled),"invalid or disabled flags")
	var path:="user://materials-%d.zip"%Time.get_ticks_usec()
	var z:=ZIPPacker.new()
	if z.open(path)!=OK:
		quit(1)
		return
	var spec:={
		"body":{"Stages":[{"instanceDiffuse":1.0,"colorPaletteMap":"paint.png","diffuseColor":[1,1,1,1]}]},
		"neutral":{"mapTo":"visor","translucent":true,"doubleSided":false,"Stages":[{},{
			"baseColorFactor":[.05,.1,.25,.5],"opacityFactor":.4,"metallicFactor":.6,
			"baseColorMap":"./art/coating.color.dds","normalMap":"ART/shape.normal.png",
			"roughnessMap":"art/rough.data.png","metallicMap":"art/metal.png",
			"ambientOcclusionMap":"art/ao.png","opacityMap":"art/opacity.png",
			"emissiveFactor":[.12,.1,.05],"emissiveMap":"art/lit.png"}]},
		"shared":{"translucent":true,"alphaTest":true,"alphaRef":1,"Stages":[{"baseColorMap":"panel.png","opacityMap":"panel.png"}]},
		"low":{"alphaTest":true,"alphaRef":1},
		"cutout":{"alphaTest":true,"alphaRef":51,"Stages":[{"opacityMap":"art/opacity.png"}]},
		"flat":{"baseColorFactor":[[.4,.2,.6,1]],"roughnessMap":["art/rough.data"],"opacityFactor":[.8]},
		"display":{"Stages":[{"baseColorMap":"@screen","baseColorMapUseUV":1,"diffuseMap":"panel.png","diffuseMapUseUV":0}]},
		"fallback":{"Stages":[{"baseColorMap":"broken.dds","diffuseMap":"panel.png","opacityMap":"art/opacity.png"}]},
		"missing":{"Stages":[{"baseColorMap":"missing.png","diffuseMap":"art/coating.color.png"}]}}
	put(z,"main.materials.json",JSON.stringify(spec).to_utf8_buffer())
	var info:={"defaultPaintName1":"Standard","paints":{"Standard":{"baseColor":[.4,.25,.1,1],"roughness":.74,"metallic":.15}}}
	put(z,"info.json",JSON.stringify(info).to_utf8_buffer())
	put(z,"materials.cs",'singleton Material(pane) { diffuseMap[0]="panel.png"; translucent="1"; alphaTest="1"; alphaRef="0"; };'.to_utf8_buffer())
	put(z,"@screen.png",png(Color.RED))
	put(z,"broken.dds",dds(false).slice(0,148))
	put(z,"panel.png",png(Color8(0,12,95,44)))
	put(z,"paint.png",png(Color.RED))
	put(z,"model.dae","<COLLADA/>".to_utf8_buffer())
	put(z,"art/coating.color.png",png(Color8(12,40,52,128),8))
	put(z,"art/shape.normal.dds",dds(true))
	put(z,"art/rough.data.dds",dds(false))
	put(z,"art/metal.png",png(Color8(64,0,0)))
	put(z,"art/ao.png",png(Color8(170,170,170)))
	put(z,"art/opacity.png",png(Color8(128,0,0)))
	put(z,"art/lit.png",png(Color8(10,11,12)))
	z.close()
	var pack:=Pack.new()
	var report:=Report.new()
	var beam:=Beam.new()
	if not pack.open(path,"car",report):
		print(report.describe())
		quit(1)
		return
	var writer:=Builder.new(pack)
	expect(beam.read(pack,writer),"parse material records")
	var body:Dictionary=writer.doc.materials[writer.material(beam.material("body",{},""))].pbrMetallicRoughness
	expect(body.baseColorFactor==[.4,.25,.1,1.0] and body.roughnessFactor==.74 and body.metallicFactor==.15,"apply info.json paint when the vehicle has no PC")
	var entry:=beam.material("Visor",{},"")
	var mat:Dictionary=writer.doc.materials[writer.material(entry)]
	var pbr:Dictionary=mat.pbrMetallicRoughness
	expect(mat.alphaMode=="BLEND" and not mat.doubleSided and is_equal_approx(pbr.baseColorFactor[3],.2),"multiply alpha by independent opacity")
	expect(pbr.baseColorFactor[1]==.1 and pbr.metallicFactor==.6 and pbr.roughnessFactor==1,"linear factors")
	var tinted:=pixel(writer,pbr.baseColorTexture.index)
	expect(tinted.r8==12 and tinted.b8==52 and tinted.a8==64,"merge opacity and original alpha")
	var data:=pixel(writer,pbr.metallicRoughnessTexture.index)
	expect(data.g8==128 and data.b8==64,"BC4 roughness and red channel metal")
	var normal:=pixel(writer,mat.normalTexture.index)
	expect(normal.r8==128 and normal.g8==160,"BC5 normal channels in DDS")
	expect(pixel(writer,mat.occlusionTexture.index).r8==170 and pixel(writer,mat.emissiveTexture.index).b8==12,"occlusion and emission")
	var before:int=writer.doc.images.size()
	beam.material("Visor",{},"")
	expect(writer.doc.images.size()==before and before==5,"deduplicated original and packed maps")
	var cut:Dictionary=writer.doc.materials[writer.material(beam.material("cutout",{},""))]
	expect(cut.alphaMode=="MASK" and is_equal_approx(cut.alphaCutoff,.2),"material alpha test threshold")
	expect(pixel(writer,cut.pbrMetallicRoughness.baseColorTexture.index).a8==128,"standalone mask")
	var pane:Dictionary=writer.doc.materials[writer.material(beam.material("pane",{},""))]
	expect(pane.alphaMode=="BLEND" and pixel(writer,pane.pbrMetallicRoughness.baseColorTexture.index).a8==44,"legacy translucent + zero alphaRef keeps partial pane coverage")
	var shared:Dictionary=writer.doc.materials[writer.material(beam.material("shared",{},""))]
	expect(shared.alphaMode=="BLEND" and pixel(writer,shared.pbrMetallicRoughness.baseColorTexture.index).a8==44,"shared RGBA base and opacity map preserves original alpha")
	var low:Dictionary=writer.doc.materials[writer.material(beam.material("low",{},""))]
	expect(low.alphaMode=="MASK" and is_equal_approx(low.alphaCutoff,1.0/255),"alphaRef 1 is a byte threshold")
	var flat:=beam.material("flat",{},"")
	expect(flat.color[0]==.4 and flat.color[3]==.8 and pixel(writer,flat.packed).b8==255,"older array properties and scalar metal")
	var prior:=beam.material("shared",{"baseColorMap":"unused.png"},"")
	expect(prior.diffuse>=0 and not report.describe().contains("unused.png"),"do not request an unused COLLADA fallback")
	var display:=beam.material("display",{},"")
	expect(display.get("uv")==0 and display.get("diffuse",-1)>=0 and pixel(writer,display.diffuse).b8==95,"runtime target cannot steal a texture or UV set from an explicit image")
	expect(report.partial and report.describe().contains("Динамическая текстура BeamNG недоступна · @screen") and not report.describe().contains("архиве · @screen"),"diagnose a runtime target instead of reporting a lost file")
	var fallback:=beam.material("fallback",{},"")
	expect(fallback.get("diffuse",-1)>=0 and pixel(writer,fallback.diffuse).a8==22 and pixel(writer,fallback.diffuse).b8==95,"use a valid secondary image with the actual mask when the first declared image is malformed")
	expect(not beam.resolve("/vehicles/common/panel.dds","vehicles/sample") and not beam.resolve("/assets/panel.png","vehicles/sample") and not beam.resolve("materials.cs","vehicles/sample"),"no unrelated basename for missing dependencies or non-image inputs")
	var missing:=beam.material("missing",{},"")
	expect(missing.diffuse>=0 and "missing.png" in report.describe(),"fallback texture diagnostic")
	expect(not beam.resolve("%2e%2e/art/lit.png","") and not beam.resolve("https://example.com/art/lit.png",""),"package only")
	expect(writer.decode_image("broken.dds",dds(true).slice(0,150))==null,"short DDS")
	var constrained:=Builder.new(pack)
	constrained.image_limits.limit_pixels=4
	var index:=constrained.combine_maps("","vehicles/sample/art/opacity.png",true)
	expect(index>=0 and constrained.packed_pixels==4 and pixel(constrained,index).a8==128,"keep a separate opacity mask under a constrained cumulative pixel budget")
	expect(constrained.combine_maps("","vehicles/sample/art/ao.png",true)<0,"exhausted mask budget cannot create another image")
	pack.job.budget=96
	expect(writer.combine_maps("vehicles/sample/art/metal.png","vehicles/sample/art/ao.png")==-1 and not report.error,"bounded optional textures")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("Beam materials ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
