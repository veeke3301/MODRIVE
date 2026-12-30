extends SceneTree
# Generated data only. Two slots install the same wheel at different offsets.
const Pack=preload("res://mods/package_reader.gd")
const Builder=preload("res://mods/vehicle_builder.gd")
const Beam=preload("res://mods/beam_config.gd")
const Dae=preload("res://mods/dae_reader.gd")
const Report=preload("res://mods/mod_diagnostics.gd")
const Car=preload("res://mods/car_loader.gd")
const Vehicle=preload("res://mods/beam_vehicle.gd")
const Numbers=preload("res://mods/beam_numbers.gd")
const Assembly=preload("res://mods/beam_assembly.gd")
var checks:=0
var failures:=0

func expect(ok:bool,label:String) -> void:
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)

func put(zip:ZIPPacker,name:String,content:String) -> void:
	zip.start_file("vehicles/sample/"+name)
	zip.write_file(content.to_utf8_buffer())
	zip.close_file()

func dae(names:Array) -> String:
	var data:="""<COLLADA><asset><up_axis>Z_UP</up_axis></asset>
<library_geometries><geometry id="g"><mesh>
<source id="xyz"><float_array count="9">0 0 0 1 0 0 0 1 0</float_array>
<technique_common><accessor count="3" stride="3"/></technique_common></source>
<source id="uv"><float_array count="6">.1 .2 .3 .4 .5 .6</float_array>
<technique_common><accessor count="3" stride="2"/></technique_common></source>
<source id="uv2"><float_array count="6">.7 .8 .9 .1 .2 .3</float_array>
<technique_common><accessor count="3" stride="2"/></technique_common></source>
<vertices id="v"><input semantic="POSITION" source="#xyz"/></vertices>
<triangles material="paint" count="1"><input semantic="VERTEX" source="#v"/>
<input semantic="TEXCOORD" source="#uv" set="0"/>
<input semantic="TEXCOORD" source="#uv2" set="0"/>
<p>0 1 2</p></triangles></mesh></geometry></library_geometries>
<library_visual_scenes><visual_scene>"""
	for label in names:
		data+='<node name="'+label+'"><instance_geometry url="#g"/></node>'
	return data+"</visual_scene></library_visual_scenes></COLLADA>"

func fixture(path:String) -> void:
	var zip:=ZIPPacker.new()
	zip.open(path)
	put(zip,"model.dae",dae(["rim","dial","inactive"]))
	put(zip,"extra.dae",dae(["inactive","helper"]))
	put(zip,"setup.pc",'{"parts":{"option":""},"vars":{"$height":0.4}}')
	put(zip,"main.materials.json",'{"decal":{"Stages":[{"opacityMap":"stamp.png","opacityMapUseUV":1}]}}')
	var mask:=Image.create_empty(2,2,false,Image.FORMAT_RGBA8)
	mask.fill(Color.WHITE)
	zip.start_file("vehicles/sample/stamp.png")
	zip.write_file(mask.save_png_to_buffer())
	zip.close_file()
	put(zip,"parts.jbeam","""{
"base":{"slotType":"main","slots":[["type","default","description"],
 ["cab","cab_part","Cab",{"nodeMove":{"z":"$height"}}],
 ["option","other","Option"]]},
"cab_part":{"slotType":"cab","slots2":[
 ["name","allowTypes","denyTypes","default","description"],
 ["mount1",["wheel"],[],"rear","First",{"variables":{"$track":0.8},"nodeOffset":{"x":0.1,"y":1.25}}],
 ["mount2",["wheel"],[],"rear","Second",{"variables":{"$track":-0.8},"nodeOffset":{"x":0.1,"y":1.25}}]],
 "camerasInternal":[["driver",0.25,-0.5,"$=0.7 + ($adjust or 0)"]],
 "props":[["steering","dial","r","x","y",{},{},{},-1,1,0,1,
 {"baseTranslationGlobal":{"x":0.25,"y":-0.9,"z":0.55},"baseRotationGlobal":{"z":90}}]]},
"rear":{"slotType":["wheel"],"variables":[["name","type","unit","category","default"],["$raise","range","m","Body",0.3]],
 "flexbodies":[["rim",["wheel_RR2"],[],{"pos":{"x":"$track","z":"$=$raise/2"},"materialOverride":[["paint","decal"]]}]]},
"other":{"slotType":"option","flexbodies":[["inactive",[]]]}
}""")
	zip.close()

func values(writer:Builder,index:int,key:String) -> PackedFloat32Array:
	var attrs:Dictionary=writer.doc.meshes[index].primitives[0].attributes
	var view:Dictionary=writer.doc.bufferViews[writer.doc.accessors[attrs[key]].bufferView]
	return writer.binary.slice(view.byteOffset,view.byteOffset+view.byteLength).to_float32_array()

func test_assembly(path:String) -> void:
	fixture(path)
	var pack:=Pack.new()
	var report:=Report.new()
	if not pack.open(path,"car",report):
		expect(false,report.describe())
		return
	var beam:=Beam.new()
	var writer:=Builder.new(pack)
	expect(beam.read(pack,writer),"parse nested slots")
	expect(beam.transforms.get("rim",[]).size()==2,"one part, two slot placements")
	expect(not beam.keep.has("inactive"),"explicit empty PC slot")
	for file in pack.models:
		expect(Dae.new().read(pack,writer,beam,file),"convert selected parts")
	beam.finish()
	expect(beam.skip_count==2 and beam.unused_count==1 and writer.doc.meshes.size()==3,"ignore unassembled library objects with diagnostics")
	if writer.doc.meshes.size()!=3: return
	var eye=beam.vehicle.eye
	expect(eye!=null and Vector3(eye[0],eye[1],eye[2]).is_equal_approx(Vector3(-.25,1.1,-.5)),"driver inherits slot move")
	for i in 2:
		var pos:=values(writer,i,"POSITION")
		expect(Vector3(pos[0],pos[1],pos[2]).is_equal_approx(Vector3(-.9 if i==0 else .9,.55,1.25)),"mirrored wheel track, arithmetic lift and axle shift")
		var mat:Dictionary=writer.doc.materials[writer.doc.meshes[i].primitives[0].material]
		expect(mat.name=="decal" and is_equal_approx(values(writer,i,"TEXCOORD_0")[0],.7),"instance material override and Beam mask UV1")
		expect(Car.wheel_id(writer.doc.nodes[i].name)=="rr2","keep secondary axle")
	var prop:=values(writer,2,"POSITION")
	expect(Vector3(prop[0],prop[1],prop[2]).is_equal_approx(Vector3(-.25,.95,-.9)) and is_equal_approx(prop[5],.1),"global prop pivot and rotation")
	expect(is_equal_approx(values(writer,2,"TEXCOORD_0")[0],.1),"duplicate UV0 defaults to first stream")
	expect(Car.cabin(writer.doc.nodes[2].name),"steering prop belongs to interior")

func test_numbers() -> void:
	var reader:=Numbers.new({"$x":.25})
	expect(is_equal_approx(reader.number("$=case($width == nil, ($x+0.2)*2, $width)"),.9),"literal missing-value fallback")
	expect(is_equal_approx(reader.number("$=case($width == nil, 12, $width)",{"$width":.7}),.7),"slot variable overrides fallback")
	for text in ["$=unsafe()","$=1/0","$=os.execute(0)","$=1e300","$=0x1","$="+"(".repeat(20)+"1"+")".repeat(20)]:
		expect(not is_finite(reader.number(text)),"reject unsafe or oversized coordinate")
	expect(Vehicle.wheel_side("rimFL")=="fl" and Vehicle.wheel_side("wheel_RL1")=="rl" and Vehicle.wheel_side("tire_FR_2")=="fr2","wheel group variants")
	expect(Vehicle.wheel_side("wheelhub_FL")=="" and Vehicle.wheel_side("rimFront")=="","do not guess ambiguous wheel groups")
	var beam:=Beam.new()
	var assembly:=Assembly.new(beam.vehicle.variables)
	var turn:=assembly.frame(Vector3.RIGHT,{"nodeRotate":{"z":90,"px":1},"nodeMove1":{"x":1}}, {})
	expect((turn*Vector3.RIGHT).is_equal_approx(Vector3(1,1,0)),"rotation about a pivot before a local shift")

func test_axle_pitch() -> void:
	var wheels:={}
	for side in ["fl","fr","rl","rr"]:
		var front:bool=side[0]=="f"
		var pos:=Vector3(-1 if side[1]=="l" else 1,.05 if front else 0.0,-1.5 if front else 1.5)
		wheels[side]=AABB(pos,Vector3(.2,.8,.8))
	var pitch:=Car.axle_pitch(wheels,0)
	var tilt:=Basis(Vector3.RIGHT,pitch)
	expect(pitch<0 and is_equal_approx((tilt*wheels.fl.get_center()).y,(tilt*wheels.rr.get_center()).y),"level the wheel contact plane with rigid pitch")
	wheels.fr.position.y+=.04
	expect(not Car.axle_pitch(wheels,0),"do not tilt an asymmetric assembly")
	wheels.erase("rr")
	expect(not Car.axle_pitch(wheels,0),"do not infer missing tyres")

func _init() -> void:
	var path:="user://assembly-"+str(Time.get_ticks_usec())+".zip"
	test_numbers()
	test_axle_pitch()
	test_assembly(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("vehicle assembly ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
