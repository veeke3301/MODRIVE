extends SceneTree
# Self-contained generated regression data. No commercial mod geometry/audio.
const Pack=preload("res://mods/package_reader.gd")
const Builder=preload("res://mods/vehicle_builder.gd")
const Beam=preload("res://mods/beam_config.gd")
const Dae=preload("res://mods/dae_reader.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
const EngineSample=preload("res://mods/engine_sample.gd")
var checks:=0
var failures:=0
var last_error:=""

func expect(ok:bool,label:String) -> void:
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)

func put(zip:ZIPPacker,name:String,content:String) -> void:
	zip.start_file(name)
	zip.write_file(content.to_utf8_buffer())
	zip.close_file()

func dae(body:String) -> String:
	return """<?xml version="1.0"?>
<COLLADA xmlns="http://www.collada.org/2005/11/COLLADASchema">
<asset><up_axis>Y_UP</up_axis></asset>
<!-- > <float_array id="fake"> 0 1 2 </float_array> -->
<library_geometries><geometry id="g" name="body &gt; high"><mesh>
<source id="xyz"><float_array count="15">0 0 0 2 0 0 2 2 0 1 1 0 0 2 0</float_array>
<technique_common><accessor count="5" stride="3"/></technique_common></source>
<source id="normal"><float_array count="15">0 0 1 0 0 1 0 0 1 0 0 1 0 0 1</float_array>
<technique_common><accessor count="5" stride="3"/></technique_common></source>
<source id="uv"><float_array count="10">0 0 1 0 1 1 .5 .5 0 1</float_array>
<technique_common><accessor count="5" stride="2"/></technique_common></source>
<source id="empty"><float_array count="0"/></source>
<vertices id="v"><input semantic="POSITION" source="#xyz"/><input semantic="NORMAL" source="#normal"/></vertices>
"""+body+"</mesh></geometry></library_geometries></COLLADA>"

func convert_dae(path:String,xml:String,budget:=85) -> Builder:
	last_error=""
	var out:=FileAccess.open(path,FileAccess.WRITE)
	out.store_string(xml)
	out.close()
	var pack:=Pack.new()
	var diag:=Report.new()
	var job:=Pack.Job.new()
	job.budget=budget*1048576
	if not pack.open(path,"car",diag,path,job):
		last_error=diag.describe()
		print(last_error)
		return null
	var writer:=Builder.new(pack)
	var config:=Beam.new()
	if not config.read(pack,writer) or not Dae.new().read(pack,writer,config,pack.models[0]):
		last_error=diag.describe()
		print(last_error)
		return null
	return writer

func test_dae(base:String) -> void:
	var inputs:='<input semantic="VERTEX" source="#v" offset="0"/><input semantic="TEXCOORD" source="#uv" offset="0" set="0"/>'
	var body:='<polygons count="1">'+inputs+'<p>0 1 2 3 4</p></polygons>'
	body+='<tristrips count="1">'+inputs+'<p>0 1 4 2</p></tristrips>'
	body+='<trifans count="1">'+inputs+'<p>0 1 3 4</p></trifans>'
	body+='<triangles count="2">'+inputs+'<p>0 1 3</p><p>0 3 4</p></triangles>'
	var xml:=dae(body)
	# Valid comment and quoted '>' in an attribute, not mistaken for tags.
	xml=xml.replace('body &gt; high','body > high')
	var writer:=convert_dae(base+"/small.dae",xml)
	expect(writer!=null and writer.doc.meshes.size()==4,"small XML, polygons, strips, fans and multiple p")
	if writer:
		var count:=0
		for mesh in writer.doc.meshes:
			var prim:Dictionary=mesh.primitives[0]
			count+=writer.doc.accessors[prim.indices].count
			expect(prim.attributes.has("NORMAL") and prim.attributes.has("TEXCOORD_0"),"shared VERTEX normal and UV")
		expect(count==27,"triangulate concave polygon, strips/fans and two triangles")
		var prim:Dictionary=writer.doc.meshes[0].primitives[0]
		var pview:Dictionary=writer.doc.bufferViews[writer.doc.accessors[prim.attributes.POSITION].bufferView]
		var iview:Dictionary=writer.doc.bufferViews[writer.doc.accessors[prim.indices].bufferView]
		var area:=0.0
		expect(writer.doc.accessors[prim.indices].componentType==5123,"small surface keeps exact 16-bit indices")
		for i in range(0,iview.byteLength,6):
			var points:=PackedVector3Array()
			for j in 3:
				var index:int=writer.binary.decode_u16(iview.byteOffset+i+j*2)
				var offset:int=pview.byteOffset+index*12
				points.append(Vector3(writer.binary.decode_float(offset),writer.binary.decode_float(offset+4),writer.binary.decode_float(offset+8)))
			area+=absf((points[1]-points[0]).cross(points[2]-points[0]).z)*.5
		expect(is_equal_approx(area,3.0),"concave polygon area, not overlapping fan")
	# Force the disk-spooled index path (8 MiB threshold) with identical data.
	var big:=xml.replace("<library_geometries>"," ".repeat(9*1048576)+"<library_geometries>")
	var streamed:=convert_dae(base+"/large.dae",big)
	expect(streamed!=null and writer!=null and streamed.binary==writer.binary,"large XML preserves identical geometry")
	expect(convert_dae(base+"/broken.dae",dae('<triangles count="1">'+inputs+'<p>0 1 x</p></triangles>'))==null,"reject malformed integer index")

func test_dae_markup(base:String) -> void:
	var xml:=dae('<triangles count="1"><input semantic="VERTEX" source="#v"/><p>0 1 3</p></triangles>')
	var writer:=convert_dae(base+"/plain.dae",xml)
	var marked:=xml.replace("Y_UP","<![CDATA[Y_UP]]>").replace("0 0 0 2 0 0","0 0 0 2<!-- split token -->.0 0 0").replace("<p>0 1 3</p>","<p>0 <![CDATA[1 3]]></p>")
	var small:=convert_dae(base+"/marked.dae",marked)
	expect(small!=null and writer!=null and small.binary==writer.binary,"inline CDATA and comments inside numeric tokens")
	# Place the first closing ']' at the end of one physical disk chunk.
	var prefix:=marked.get_slice("<![CDATA[1 3]]>",0)+"<![CDATA[1 3"
	var pad:=256*1024-1-prefix.to_utf8_buffer().size()
	var large:=marked.replace("<![CDATA[1 3]]>","<![CDATA["+" ".repeat(pad)+"1 3]]>")
	large=large.replace("</p>","<!--"+"<p> 999 </p>".repeat(720000)+"--></p>")
	var streamed:=convert_dae(base+"/marked-large.dae",large)
	expect(streamed!=null and writer!=null and streamed.binary==writer.binary,"bounded comment and CDATA across disk chunks")
	var unsafe:='<!DOCTYPE COLLADA SYSTEM "bad">'
	expect(convert_dae(base+"/external.dae",xml.replace("<COLLADA",unsafe+"<COLLADA"))==null and "объявление" in last_error,"reject external DTD even when parser reports a comment")
	expect(convert_dae(base+"/external-large.dae",large.replace("<COLLADA",unsafe+"<COLLADA"))==null and "байт" in last_error,"stream reports byte offset of rejected DTD")
	expect(convert_dae(base+"/wrong-tag.dae",xml.replace("</p>","</q>"))==null and "строка" in last_error and "</p>" in last_error,"name the mismatched tag and source line")
	expect(convert_dae(base+"/truncated.dae",large.left(large.length()-3))==null and "байт" in last_error,"stream diagnoses truncated markup")

func test_bound_texture(base:String) -> void:
	var xml:=dae("""<triangles material="panel" count="1">
<input semantic="VERTEX" source="#v"/>
<input semantic="TEXCOORD" source="#xyz" set="0"/>
<input semantic="TEXCOORD" source="#uv" set="1"/>
<p>0 1 2</p></triangles>""")
	xml=xml.replace("</COLLADA>","""<library_images><image id="cloth">
<init_from><ref>/vehicles/sample/trim/fabric.color.dds</ref></init_from></image></library_images>
<library_effects><effect id="fx"><profile_COMMON>
<newparam sid="sampler"><sampler2D><instance_image url="#cloth"/></sampler2D></newparam>
<technique><lambert><diffuse><texture texture="sampler" texcoord="fabricUV"/></diffuse></lambert></technique>
</profile_COMMON></effect></library_effects>
<library_materials><material id="seat"><instance_effect url="#fx"/></material></library_materials>
<library_visual_scenes><visual_scene><node name="interior"><node name="seat"><instance_geometry url="#g">
<bind_material><technique_common><instance_material symbol="panel" target="#seat">
<bind_vertex_input semantic="fabricUV" input_semantic="TEXCOORD" input_set="1"/>
</instance_material></technique_common></bind_material></instance_geometry></node></node></visual_scene></library_visual_scenes>
</COLLADA>""")
	var path:=base+"/wrapped.zip"
	var zip:=ZIPPacker.new()
	zip.open(path)
	put(zip,"Release/vehicles/sample/car.dae",xml)
	put(zip,"Release/vehicles/sample/seat.jbeam",'{"seat":{"slotType":"main","flexbodies":[["seat",[],{"pos":{"x":1,"y":2,"z":3}}]]}}')
	var img:=Image.create_empty(4,4,false,Image.FORMAT_RGBA8)
	for folder in ["common","sample"]:
		img.fill(Color.RED if folder=="common" else Color.GREEN)
		zip.start_file("Release/vehicles/"+folder+"/trim/fabric.color.png")
		zip.write_file(img.save_png_to_buffer())
		zip.close_file()
	zip.close()
	var pack:=Pack.new()
	var diag:=Report.new()
	if not pack.open(path,"car",diag):
		expect(false,"open wrapped archive")
		return
	var writer:=Builder.new(pack)
	var beam:=Beam.new()
	var ok:=beam.read(pack,writer) and Dae.new().read(pack,writer,beam,pack.models[0])
	expect(ok and writer.doc.meshes.size()==1,"read COLLADA with explicit texture binding")
	expect(writer.textures.get("Release/vehicles/sample/trim/fabric.color.png",-1)==0 and writer.doc.images.size()==1,
		"COLLADA 1.5 resolves the exact virtual path inside a wrapper despite a common file with the same name")
	if ok and writer.doc.meshes.size()==1:
		var attrs:Dictionary=writer.doc.meshes[0].primitives[0].attributes
		var view:Dictionary=writer.doc.bufferViews[writer.doc.accessors[attrs.TEXCOORD_0].bufferView]
		expect(writer.binary.decode_float(view.byteOffset+8)==1.0,"bind_vertex_input selects set 1 for the seat fabric")
		var pview:Dictionary=writer.doc.bufferViews[writer.doc.accessors[attrs.POSITION].bufferView]
		var origin:=writer.binary.slice(pview.byteOffset,pview.byteOffset+12).to_float32_array()
		expect(origin==PackedFloat32Array([-1,3,2]),"Z-up JBeam position on a Y-up DAE mesh")
		var store:=preload("res://mods/mod_store.gd").new(base+"/garage")
		var id:=store.install(path,"car")
		var car:=store.load_mod(id) if id else null
		expect(car!=null and car.has_meta("integrated_cabin"),"preserve DAE interior group through the GLB cache")
		if car: car.free()
		store.shutdown()
	DirAccess.remove_absolute(path)

func test_beam(base:String) -> void:
	var path:=base+"/slots.zip"
	var zip:=ZIPPacker.new()
	zip.open(path)
	put(zip,"vehicles/common/info.json",'{"default_pc":"wrong"}')
	put(zip,"vehicles/sample/info.json",'{"default_pc":"standard"}')
	put(zip,"vehicles/sample/body.dae","<COLLADA/>")
	put(zip,"vehicles/sample/standard.pc",'{"parts":{"option":""}}')
	put(zip,"vehicles/sample/alt.pc",'{"parts":{"body":"alt"}}')
	var jbeam:="""{
 // Missing commas and literal decimals
 "frame":{"slotType":"main" "slots":[["type","default","description"] ["body","standard","Body"] ["option","addon","Optional"]]
 "powertrain":[["differential",,{"diffType":["open","locked"],, "gearRatio":4.1}]]
 "flexbodies":[["mesh","[group]"] ["mixed",[]] ["mixed",["wheel_FR"],{"pos":{"x":+.8}}]]
 "camerasInternal":[["dash", .3, -.2, 1.2]]}
 "standard":{"slotType":"body" "flexbodies":[["standard_mesh",[]]]}
 "alt":{"slotType":["body"] "flexbodies":[["alt_mesh",[]]]}
 "addon":{"slotType":"option" "flexbodies":[["option_mesh",[]]]}
}"""
	put(zip,"vehicles/sample/parts.jbeam",jbeam)
	zip.close()
	var pack:=Pack.new()
	var diag:=Report.new()
	expect(pack.open(path,"car",diag),"open selected vehicle ZIP")
	var beam:=Beam.new()
	var writer:=Builder.new(pack)
	expect(beam.read(pack,writer),"parse JBeam comments, implicit separators and decimal literals")
	expect(beam.keep.has("standard_mesh") and not beam.keep.has("alt_mesh") and not beam.keep.has("option_mesh"),"slot defaults plus explicit empty PC slot")
	expect(beam.transforms.get("mixed",[]).size()==2,"preserve mixed default and transformed mesh instances")
	expect(beam.vehicle.eye!=null and is_equal_approx(beam.vehicle.eye[0],-.3),"literal camera")
	var recovered:=beam.parse("vehicles/sample/parts.jbeam")
	var row:Array=recovered.get("frame",{}).get("powertrain",[[]])[0]
	expect(row.size()==3 and row[1]==null and row[2].gearRatio==4.1,"ignore duplicate property delimiter but retain empty table cell")
	expect(not "Не удалось разобрать" in diag.describe(),"no false JBeam parse diagnostics")
	DirAccess.remove_absolute(path)

func test_named_slots(base:String) -> void:
	var path:=base+"/axles.zip"
	var zip:=ZIPPacker.new()
	zip.open(path)
	put(zip,"vehicles/sample/info.json",'{"paints":{"red":{"baseColor":[1,0,0]}},"defaultPaintName1":"red"}')
	put(zip,"vehicles/sample/car.dae","<COLLADA/>")
	put(zip,"vehicles/sample/default.pc",'''{"mainPartName":"frame","colors":[[0,1,0,1]],"vars":{"$front":0.84},
	"parts":{"front":"hub","rear":"hub","spare":"","trim":"old_trim","lights":"wrong_type"}}''')
	put(zip,"vehicles/sample/car.jbeam",'''{
	"frame":{"slotType":"main",
	 "variables":[["name","type","unit","category","default"],["$front","range","m","Body",0.7],["$height","range","m","Body",0.32]],
	 "slots":[["type","default","description"],
	  ["part","old","Front",{"name":"front","pos":{"x":"$front","y":-1.1}}],
	  ["part","old","Rear",{"name":"rear","pos":{"x":0.8,"y":1.2}}],
	  ["part","hub","Spare",{"name":"spare","pos":{"y":2}}],
	  ["light","lamp","Lights",{"name":"lights"}]]},
	"hub":{"slotType":["part","aux"],"slots2":[["name","allowTypes","default"],["outer",["rim"],"ring"]]},
	"ring":{"slotType":"rim","flexbodies":[["circle",["wheel_LF"],{"pos":{"z":"$height"}}]]},
	"plain":{"slotType":"rim","flexbodies":[["plain",[]]]},
	"old":{"slotType":["part","external"],"slots":[["trim","old_trim"]],"flexbodies":[["old_hub",[]]]},
	"old_trim":{"slotType":"trim","flexbodies":[["extra",[]]]},
	"lamp":{"slotType":"light","flexbodies":[["lamp",[]]]},
	"wrong_type":{"slotType":"part","flexbodies":[["wrong",[]]]},
	"other":{"slotType":"main","flexbodies":[["other",[]]]}
	}''')
	zip.close()
	var pack:=Pack.new()
	var diag:=Report.new()
	var beam:=Beam.new()
	expect(pack.open(path,"car",diag) and beam.read(pack,Builder.new(pack)),"read repeated named slots")
	expect(beam.keep.has("circle") and beam.keep.has("lamp") and beam.keep.size()==2,
		"mainPartName, named slots, stale child removal, incompatible PC part falls back to default")
	var copies:Array=beam.transforms.get("circle",[])
	expect(copies.size()==2 and copies[0].origin.is_equal_approx(Vector3(.84,-1.1,.32)) and copies[1].origin.is_equal_approx(Vector3(.8,1.2,.32)),
		"each slot placement reaches nested flexbodies with local variables, PC overrides and no sibling bleed")
	expect(beam.vehicle.label("circle",0,"spoke")=="wheel_fl_spoke","JBeam wheel_LF group and FL mesh use the same axle")
	expect(beam.vehicle.paint_slots[0].get("baseColor",[])[1]==1,"explicit PC color precedes default palette")
	DirAccess.remove_absolute(path)

func test_audio(base:String) -> void:
	var quiet:=PackedByteArray()
	quiet.resize(4096)
	for i in 2048: quiet.encode_s16(i*2,400 if i%2 else -400)
	var original:=quiet.duplicate()
	var normalized:=EngineSample.normalized_wave(quiet.duplicate(),44100,1)
	expect(normalized!=null and normalized.loop_end==2048 and abs(normalized.data.decode_s16(0))>1000,"normalize quiet PCM")
	expect(quiet==original,"private normalization input leaves source samples intact")
	var loud:=PackedByteArray()
	loud.resize(2048)
	for i in 1024: loud.encode_s16(i*2,-32767 if i%2==0 else 32767)
	normalized=EngineSample.normalized_wave(loud,44100,1)
	expect(normalized!=null and abs(normalized.data.decode_s16(0))<6000,"attenuate loud PCM without clipping")
	var silent:=PackedByteArray()
	silent.resize(1024)
	normalized=EngineSample.normalized_wave(silent,44100,1)
	expect(normalized!=null and normalized.data==silent,"leave silence unchanged")
	var ogg_path:=OS.get_environment("MODRIVE_TEST_OGG")
	if ogg_path:
		var clip:=AudioStreamOggVorbis.load_from_buffer(FileAccess.get_file_as_bytes(ogg_path))
		var decoded:=EngineSample.new().ogg_pcm(clip,Pack.Job.new())
		expect(decoded!=null and decoded.loop_mode==AudioStreamWAV.LOOP_FORWARD and decoded.loop_end>1000,"bounded Ogg decode/normalization")

func test_index_width() -> void:
	var pack:=Pack.new()
	pack.job=Pack.Job.new()
	pack.report=Report.new()
	var writer:=Builder.new(pack)
	var points:=PackedVector3Array()
	points.resize(65537)
	points[1]=Vector3.RIGHT
	points[65536]=Vector3.UP
	var ok:=writer.surface("panel",points,PackedVector3Array(),PackedVector2Array(),PackedInt32Array([0,1,65536]),{})
	expect(ok,"preserve large local vertex indices")
	if not ok: return
	var acc:Dictionary=writer.doc.accessors[writer.doc.meshes[0].primitives[0].indices]
	var view:Dictionary=writer.doc.bufferViews[acc.bufferView]
	expect(acc.componentType==5125 and writer.binary.decode_u32(view.byteOffset+8)==65536,"32-bit index does not wrap")
	writer.elements=pack.job.geometry_elements()
	expect(not writer.surface("full",points,PackedVector3Array(),PackedVector2Array(),PackedInt32Array([0,1,65536]),{}) and "full" in pack.report.error,"model ceiling reports exact part")

func _init() -> void:
	test_index_width()
	var base:="user://stage2-vehicle-"+str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(base)
	test_dae(base)
	test_dae_markup(base)
	test_bound_texture(base)
	test_beam(base)
	test_named_slots(base)
	test_audio(base)
	print("stage2 vehicle: ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
