extends RefCounted
## Compact COLLADA scene reader. Each document is discarded before reading the next one.
const CarParts=preload("res://mods/car_loader.gd")
const BEAM_AXES=Basis(Vector3.LEFT,Vector3.BACK,Vector3.UP)
var pack
var builder
var report
var config
var file:String
var geometry:={}
var materials:={}
var effects:={}
var images:={}
var basis:=Transform3D.IDENTITY
var floats_left:=0
var instances:=0
var xml_count:=0
var parse_error:=""
var spool
var library_nodes:={}
var active_nodes:={}
var visits:=0

func invalid_xml(xml:XMLParser,reason:String) -> Dictionary:
	# A compact index has different line breaks from its source document.
	var location:="строка индекса" if spool else "строка"
	parse_error="%s %d · %s" % [location,xml.get_current_line()+1,reason]
	return {}

func parse(data:PackedByteArray) -> Dictionary:
	var xml:=XMLParser.new()
	# XMLParser can report the last closing tag twice after a terminal CRLF.
	var end:=data.size()
	while end and data[end-1] in [9,10,13,32]: end-=1
	if end!=data.size(): data=data.slice(0,end)
	if not end or xml.open_buffer(data)!=OK: return {}
	var stack:=[{"children":[]}]
	while true:
		var result:=xml.read()
		if result==ERR_FILE_EOF: break
		if result!=OK: return invalid_xml(xml,error_string(result))
		if pack.job.cancelled(): return invalid_xml(xml,"Импорт отменён")
		if stack.size()>80: return invalid_xml(xml,"Вложенность больше 80")
		if xml_count>120000: return invalid_xml(xml,"Больше 120000 узлов")
		var top:Dictionary=stack.back()
		match xml.get_node_type():
			XMLParser.NODE_ELEMENT:
				xml_count+=1
				var tag:=xml.get_node_name().get_slice(":",xml.get_node_name().count(":"))
				var n:={"tag":tag,"attr":{},"children":[],"text":""}
				if spool and tag in ["p","float_array","vcount"]:
					if spool.cursor>=spool.ranges.size(): return invalid_xml(xml,"Нет диапазона для "+tag)
					n["span"]=spool.ranges[spool.cursor]
					spool.cursor+=1
				if xml.get_attribute_count()>48: return invalid_xml(xml,"Больше 48 атрибутов")
				for a in xml.get_attribute_count():
					var value:=xml.get_attribute_value(a)
					if value.length()>2048: return invalid_xml(xml,"Слишком длинный атрибут")
					n.attr[xml.get_attribute_name(a)]=value
				top.children.append(n)
				if not xml.is_empty(): stack.append(n)
			XMLParser.NODE_ELEMENT_END:
				if stack.size()==1: return invalid_xml(xml,"Лишний закрывающий тег")
				if xml.get_node_name().get_slice(":",xml.get_node_name().count(":"))!=top.tag:
					return invalid_xml(xml,"Ожидался тег </"+top.tag.left(64)+">")
				if top.has("pieces"):
					top["values_array"]=parse_numbers("".join(top.pieces),top.tag in ["p","vcount"])
					top.erase("pieces")
					if report.error: return {}
				stack.pop_back()
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if stack.size()==1: continue
				# Godot exposes CDATA as a node name, not node data. Join
				# fragments before parsing numbers split by comments.
				var text:=xml.get_node_data() if xml.get_node_type()==XMLParser.NODE_TEXT else xml.get_node_name()
				if top.tag in ["float_array","p","vcount"]:
					if not top.has("pieces"): top["pieces"]=PackedStringArray()
					top.pieces.append(text)
				elif top.tag in ["matrix","translate","rotate","scale","up_axis","color","init_from","source","float","ref"]:
					top.text+=text
			XMLParser.NODE_UNKNOWN, XMLParser.NODE_COMMENT:
				# Godot 4.8 reports DOCTYPE as a comment too.
				var name:=xml.get_node_name().left(16).to_upper()
				if name.begins_with("DOCTYPE") or name.begins_with("ENTITY"): return invalid_xml(xml,"Запрещённое объявление XML")
	if stack.size()!=1 or stack[0].children.size()!=1: return invalid_xml(xml,"Незакрытый тег или ошибка корневого элемента")
	return stack[0].children[0]

func child(n:Dictionary, tag:String) -> Dictionary:
	for item in n.get("children",[]):
		if item.tag==tag: return item
	return {}

func each(n:Dictionary,tag:String) -> Array:
	var result:=[]
	for item in n.get("children",[]):
		if item.tag==tag: result.append(item)
	return result

func attr(n:Dictionary,key:String,fallback:="") -> String:
	return n.get("attr",{}).get(key,fallback)

func value(n:Dictionary,tag:String) -> String:
	return child(n,tag).get("text","").strip_edges()

# Store large XML numeric sections as compact arrays. UTF-32 text from one
# element can be released before the parser moves to the next element.
func parse_numbers(text:String,integer:=false) -> PackedFloat32Array:
	var result:=PackedFloat32Array()
	var offset:=0
	while offset<text.length():
		if pack.job.cancelled(): return PackedFloat32Array()
		var end:=mini(offset+65536,text.length())
		if end<text.length():
			while end>offset and text.unicode_at(end)>32: end-=1
			if end==offset:
				report.fail("Слишком длинное число в DAE · "+file)
				return PackedFloat32Array()
		var chunk:=text.substr(offset,end-offset).replace("\n"," ").replace("\t"," ").replace("\r"," ")
		# Index tokens must be true integers; split_floats alone would
		# silently turn malformed strings into zero.
		if integer:
			for token in chunk.split(" ",false):
				if not token.is_valid_int() or token.to_int()<0 or token.to_int()>=16777216:
					report.fail("Некорректный целочисленный индекс DAE · "+file)
					return PackedFloat32Array()
		var values:=chunk.split_floats(" ",false)
		floats_left-=values.size()
		if floats_left<0:
			report.fail("Недостаточно памяти для числовых массивов DAE · "+file)
			return PackedFloat32Array()
		result.append_array(PackedFloat32Array(Array(values)))
		offset=end
	return result

func numbers(n:Dictionary) -> PackedFloat32Array:
	if n.has("span"): return spool.numbers(n.span,self,n.get("tag") in ["p","vcount"])
	if n.has("values_array"): return n.values_array
	return parse_numbers(n.get("text",""))

func read(source, output, settings, path:String) -> bool:
	pack=source
	builder=output
	config=settings
	report=pack.report
	file=path
	var ok:=convert_document()
	if spool: spool.close()
	geometry.clear()
	materials.clear()
	return ok

func convert_document() -> bool:
	floats_left=mini(24000000,pack.job.budget/6)
	var raw:PackedByteArray
	if pack.byte_size(file)>=mini(8388608,pack.job.budget/4):
		spool=preload("res://mods/dae_stream.gd").new()
		raw=spool.open(pack,file)
		if spool.binary:
			return preload("res://mods/cdae_reader.gd").new().read(pack,builder,config,file,raw,spool.stream)
	else: raw=pack.bytes(file)
	if raw.is_empty(): return report.fail("Не удалось прочитать структуру DAE · "+file)
	if raw[0]==31:
		return preload("res://mods/cdae_reader.gd").new().read(pack,builder,config,file,raw)
	var root:=parse(raw)
	raw=PackedByteArray()
	if root and spool and spool.cursor!=spool.ranges.size(): return report.fail("Повреждён индекс DAE · "+file)
	if root.get("tag")!="COLLADA": return report.fail("Неверный или слишком сложный XML COLLADA · "+file+(" · "+parse_error if parse_error else ""))
	var asset:=child(root,"asset")
	var unit:=attr(child(asset,"unit"),"meter","1").to_float()
	if not is_finite(unit) or unit<=0 or unit>1000: return report.fail("Неизвестный масштаб DAE · "+file)
	match value(asset,"up_axis"):
		"Z_UP": basis.basis=BEAM_AXES
		"X_UP": basis.basis=Basis(Vector3.UP,Vector3.LEFT,Vector3.BACK)
		"Y_UP","": pass
		_: return report.fail("Неизвестная вертикальная ось DAE · "+file)
	basis.basis=basis.basis.scaled(Vector3.ONE*unit)
	for image in each(child(root,"library_images"),"image"):
		# COLLADA 1.5 nests the local reference in <init_from><ref>.
		var init:=child(image,"init_from")
		var ref:=value(init,"ref")
		images[attr(image,"id")]=ref if ref else init.get("text","").strip_edges()
	for effect in each(child(root,"library_effects"),"effect"):
		effects[attr(effect,"id")]=read_effect(child(effect,"profile_COMMON"))
	for mat in each(child(root,"library_materials"),"material"):
		var name:=attr(mat,"name",attr(mat,"id"))
		var fx:=attr(child(mat,"instance_effect"),"url").trim_prefix("#")
		materials[attr(mat,"id")]=[name,effects.get(fx,{})]
	for geo in each(child(root,"library_geometries"),"geometry"):
		geometry[attr(geo,"id")]=geo
	for node in each(child(root,"library_nodes"),"node"):
		var key:=attr(node,"id")
		if key: library_nodes[key]=node
	var scenes:=each(child(root,"library_visual_scenes"),"visual_scene")
	var main:=attr(child(child(root,"scene"),"instance_visual_scene"),"url").trim_prefix("#")
	for scene in scenes:
		if main and attr(scene,"id")!=main: continue
		for n in each(scene,"node"):
			if not visit(n,basis): return false
		break
	if not instances:
		for id in geometry:
			var geo:Dictionary=geometry[id]
			var label:=attr(geo,"name",id)
			if config.accept(label) and not mesh(geo,label,basis,{}): return false
	return not report.error

func read_effect(profile:Dictionary) -> Dictionary:
	var out:={}
	var refs:={}
	for param in each(profile,"newparam"):
		var key:=attr(param,"sid")
		if child(param,"surface"): refs[key]=value(child(param,"surface"),"init_from")
		var sampler:=child(param,"sampler2D")
		if sampler:
			var url:=attr(child(sampler,"instance_image"),"url")
			refs[key]=url.trim_prefix("#") if url.begins_with("#") else value(sampler,"source")
	var technique:=child(profile,"technique")
	for tag in ["phong","lambert","blinn","constant"]:
		var diffuse:=child(child(technique,tag),"diffuse")
		if not diffuse: continue
		var texture:=child(diffuse,"texture")
		var key:=attr(texture,"texture")
		for i in 2: key=refs.get(key,key)
		if key:
			out["baseColorMap"]=images.get(key,key)
			out["texcoord"]=attr(texture,"texcoord")
		var color:=numbers(child(diffuse,"color"))
		if color.size() in [3,4]: out["baseColor"]=Array(color)
		break
	return out

func visit(n:Dictionary, pose:Transform3D,depth:=0,cabin:=false) -> bool:
	visits+=1
	if depth>80 or visits>30000: return report.fail("Превышена сложность иерархии DAE.")
	if pack.job.cancelled(): return false
	if "vehicle" in config and CarParts.cabin(attr(n,"name",attr(n,"id"))): cabin=true
	for op in n.children:
		if op.tag not in ["matrix","translate","scale","rotate"]: continue
		var v:=numbers(op)
		if op.tag=="matrix" and v.size()==16:
			pose*=Transform3D(Basis(Vector3(v[0],v[4],v[8]),Vector3(v[1],v[5],v[9]),Vector3(v[2],v[6],v[10])),Vector3(v[3],v[7],v[11]))
		elif op.tag=="translate" and v.size()==3: pose=pose.translated_local(Vector3(v[0],v[1],v[2]))
		elif op.tag=="scale" and v.size()==3: pose=pose.scaled_local(Vector3(v[0],v[1],v[2]))
		elif op.tag=="rotate" and v.size()==4 and Vector3(v[0],v[1],v[2]).length()>0:
			pose=pose.rotated_local(Vector3(v[0],v[1],v[2]).normalized(),deg_to_rad(v[3]))
		else: return report.fail("Некорректная матрица DAE · "+file)
	for item in each(n,"instance_geometry"):
		instances+=1
		var id:=attr(item,"url").trim_prefix("#")
		var label:=attr(n,"name",attr(n,"id",id))
		if not geometry.has(id): return report.fail("Нет локальной геометрии DAE · "+id)
		var mesh_name:=attr(geometry[id],"name",id)
		if not config.declared.has(label.to_lower()) and config.declared.has(mesh_name.to_lower()): label=mesh_name
		if not config.accept(label): continue
		var bindings:={}
		for m in each(child(child(item,"bind_material"),"technique_common"),"instance_material"):
			var target:=attr(m,"target").trim_prefix("#")
			var uv_set:=-1
			if materials.has(target):
				var uv_name:String=materials[target][1].get("texcoord","")
				for input in each(m,"bind_vertex_input"):
					if not uv_name or attr(input,"input_semantic")!="TEXCOORD" or attr(input,"semantic")!=uv_name: continue
					var channel:=attr(input,"input_set")
					if channel.is_valid_int() and channel.to_int()>=0: uv_set=channel.to_int()
					break
			bindings[attr(m,"symbol")]=[target,uv_set]
		if not mesh(geometry[id],label,pose,bindings,cabin or CarParts.cabin(mesh_name)): return false
	for nested in each(n,"node"):
		if not visit(nested,pose,depth+1,cabin): return false
	for ref in each(n,"instance_node"):
		var url:=attr(ref,"url")
		var key:=url.trim_prefix("#")
		if not url.begins_with("#") or not library_nodes.has(key) or active_nodes.has(key):
			return report.fail("Не найдена или зациклена локальная ссылка DAE · "+key.left(80))
		active_nodes[key]=true
		if not visit(library_nodes[key],pose,depth+1,cabin): return false
		active_nodes.erase(key)
	return true

func mesh(geo:Dictionary,label:String,pose:Transform3D,bindings:Dictionary,cabin:=false) -> bool:
	if not "vehicle" in config: return mesh_copy(geo,label,pose,bindings)
	var key:=label.to_lower()
	var copies:Array=config.transforms.get(key,[])
	cabin=cabin or config.cockpit_meshes.has(key)
	# Preserve the role of a parent group in the flattened GLB without
	# changing the lookup key for the flexbody or its wheel groups.
	var display:=label.left(90)+"_interior" if cabin and not CarParts.cabin(label) else label
	if not copies: return mesh_copy(geo,config.vehicle.label(label,0,display),pose,bindings)
	# Flexbody offsets use BeamNG metres and Z-up, regardless of how the
	# author exported the mesh itself. This also matches camerasInternal.
	var axes:=Transform3D(BEAM_AXES,Vector3.ZERO)
	for i in copies.size():
		var placed:Transform3D=config.placement(label,i,axes.inverse()*pose)
		var replacements:Dictionary=config.overrides.get(key,{}).get(i,{})
		var instance_name:=display if copies.size()==1 else display+"_"+str(i)
		if not mesh_copy(geo,config.vehicle.label(label,i,instance_name),axes*placed,bindings,replacements): return false
	return true

func mesh_copy(geo:Dictionary,label:String,pose:Transform3D,bindings:Dictionary,replacements:={}) -> bool:
	if not pose.is_finite() or absf(pose.basis.determinant())<1.0e-14:
		return report.fail("Вырожденная матрица DAE · "+label)
	if spool:
		floats_left=mini(24000000,pack.job.budget/6)
		if not pack.job.headroom(8388608): return report.fail("Не хватает свободной памяти для сетки DAE.")
	var data:=child(geo,"mesh")
	var sources:={}
	var vertices:={}
	for src in each(data,"source"):
		var acc:=child(child(src,"technique_common"),"accessor")
		var raw:=child(src,"float_array")
		var requested:=attr(acc,"source").trim_prefix("#")
		if requested:
			raw={}
			for candidate in each(src,"float_array"):
				if attr(candidate,"id")==requested:
					raw=candidate
					break
		if not raw: continue
		var params:=PackedStringArray()
		for param in each(acc,"param"):
			params.append(attr(param,"name").to_upper())
		var step:=attr(acc,"stride",str(params.size()) if params else "3").to_int()
		var offset:=attr(acc,"offset","0").to_int()
		if attr(raw,"count")=="0": continue
		var values:=numbers(raw)
		if step<1 or step>32 or offset<0 or values.is_empty() or offset>=values.size():
			return report.fail("Повреждён массив DAE · "+label)
		# The last tuple need not include unused trailing padding. Validate
		# the last component once its semantic is known in primitive().
		var available:=1+(values.size()-1-offset)/step
		var limit:=attr(acc,"count",str((values.size()-offset)/step)).to_int()
		var declared_count:=attr(raw,"count",str(values.size())).to_int()
		if declared_count!=values.size() or limit<1 or limit>available or params.size()>step:
			report.warn("Пропущен некорректный источник DAE · "+attr(src,"id").left(80))
			continue
		sources[attr(src,"id")]=[values,step,offset,limit,params,attr(src,"id").left(80)]
	for verts in each(data,"vertices"):
		var channels:={}
		for input in each(verts,"input"):
			var sem:=attr(input,"semantic")
			var key:=attr(input,"source").trim_prefix("#")
			if sem in ["POSITION","NORMAL","TEXCOORD"] and sources.has(key): channels[sem]=sources[key]
		vertices[attr(verts,"id")]=channels
	var after_sources:=floats_left
	for block in data.get("children",[]):
		if spool: floats_left=after_sources
		if block.tag not in ["triangles","polylist","polygons","tristrips","trifans"]:
			if block.tag in ["lines","linestrips"]: report.warn("Линии DAE не являются поверхностью · "+label.left(80))
			continue
		var symbol:=attr(block,"material")
		var binding:Array=bindings.get(symbol,[symbol,-1])
		var key:String=binding[0]
		var appearance:Array=materials.get(key,[key if key else label,{}])
		var selected:String=replacements.get(appearance[0].to_lower(),appearance[0])
		var mat:Dictionary=config.material(selected,appearance[1],file.get_base_dir())
		if not primitive(block,label,pose,sources,vertices,mat,mat.get("uv",binding[1])):
			return report.fail("Повреждены индексы DAE · "+label+" · "+file)
	return true

# Named COLLADA params can be reordered, with unnamed slots for padding.
# Preserve positional layouts for exporters using custom component names.
static func components(params:PackedStringArray,uv:bool) -> PackedInt32Array:
	var names:=["X","Y","Z"]
	if uv:
		names=["X","Y"]
		if params.has("S") and params.has("T"): names=["S","T"]
		elif params.has("U") and params.has("V"): names=["U","V"]
	var slots:=PackedInt32Array()
	for name in names:
		var index:=params.find(name)
		if index<0:
			slots.clear()
			for i in params.size():
				if params[i]: slots.append(i)
				if slots.size()==names.size(): return slots
			return PackedInt32Array([0,1] if uv else [0,1,2])
		slots.append(index)
	return slots

func primitive(block:Dictionary,label:String,pose:Transform3D,sources:Dictionary,vertices:Dictionary,mat:Dictionary,preferred_uv:int) -> bool:
	var size:=0
	var inputs:={}
	# VERTEX can contain multiple streams with the same index (normal
	# and texture coordinates as well as position). Explicit input sets
	# have priority. A material can bind its diffuse UVs per instance.
	for inp in each(block,"input"):
		var offset:=attr(inp,"offset","0").to_int()
		if offset<0 or offset>31: return false
		size=maxi(size,offset+1)
		if attr(inp,"semantic")!="VERTEX": continue
		var ref:=attr(inp,"source").trim_prefix("#")
		if not vertices.has(ref): return false
		for sem in vertices[ref]:
			var src:Array=vertices[ref][sem]
			inputs[sem]=[offset,src[0],src[1],src[2],src[3],src[4],src[5]]
	var uv_inputs:=[]
	var uv_sets:Array[int]=[]
	for inp in each(block,"input"):
		if attr(inp,"semantic")!="TEXCOORD": continue
		var set_id:=attr(inp,"set","0").to_int()
		if set_id<0 or set_id>2147483647: return false
		uv_inputs.append(inp)
		uv_sets.append(set_id)
	var chosen_uv:Dictionary={}
	if uv_inputs:
		var selected:=uv_sets.find(preferred_uv)
		# Some exporters write set 0 twice for the original UV0 and UV1.
		# Fall back to the requested ordinal only on duplicate set ids.
		if selected<0 and preferred_uv>=0 and preferred_uv<uv_inputs.size() and uv_sets.count(uv_sets[preferred_uv])>1:
			selected=preferred_uv
		if selected<0:
			if preferred_uv>=0: report.warn("Нет привязанного канала UV DAE · "+label.left(80))
			selected=uv_sets.find(uv_sets.min())
		chosen_uv=uv_inputs[selected]
	for inp in each(block,"input"):
		var sem:=attr(inp,"semantic")
		if sem not in ["POSITION","NORMAL","TEXCOORD"]: continue
		if sem=="TEXCOORD" and not is_same(inp,chosen_uv): continue
		var offset:=attr(inp,"offset","0").to_int()
		var ref:=attr(inp,"source").trim_prefix("#")
		if not sources.has(ref): return false
		var src:Array=sources[ref]
		inputs[sem]=[offset,src[0],src[1],src[2],src[3],src[4],src[5]]
	if not inputs.has("POSITION") or size==0: return false
	for sem in inputs:
		var input:Array=inputs[sem]
		var slots:=components(input[5],sem=="TEXCOORD")
		var last:int=input[3]+(input[4]-1)*input[2]
		for slot in slots:
			if slot>=input[2] or last+slot>=input[1].size():
				return report.fail("Неполный источник DAE · %s · %s · %s" % [input[6],sem,file])
		input[5]=slots
	var refs:=PackedFloat32Array()
	var faces:=PackedInt32Array()
	var count:=attr(block,"count").to_int()
	if not attr(block,"count").is_valid_int() or count<0 or count>2000000: return false
	if count==0: return true
	if block.tag=="polygons" and each(block,"ph"):
		report.warn("Многоугольники DAE с отверстиями не поддержаны · "+label.left(80))
		return false
	for p in each(block,"p"):
		var run:=numbers(p)
		if run.is_empty() or run.size()%size or refs.size()/size+run.size()/size>6000000: return false
		for index in run:
			if not is_finite(index) or index<0 or index>=16777216 or index!=floorf(index): return false
		refs.append_array(run)
		if block.tag in ["polygons","tristrips","trifans"]:
			faces.append(run.size()/size)
		elif block.tag=="triangles":
			if (run.size()/size)%3: return false
			var old:=faces.size()
			if faces.resize(old+run.size()/size/3)!=OK: return false
			for i in range(old,faces.size()): faces[i]=3
	if block.tag=="polylist":
		var poly:=numbers(child(block,"vcount"))
		for n in poly:
			if not is_finite(n) or n!=floorf(n) or n<3 or n>4096: return false
			faces.append(int(n))
	if faces.size()!=count or refs.is_empty(): return false
	var pos:=PackedVector3Array()
	var norm:=PackedVector3Array()
	var uv:=PackedVector2Array()
	var idx:=PackedInt32Array()
	var lookup:={}
	var start:=0
	var a:Array=inputs.POSITION
	var b:Array=inputs.get("NORMAL",[])
	var c:Array=inputs.get("TEXCOORD",[])
	var xyz:PackedInt32Array=a[5]
	var normal_slots:PackedInt32Array=b[5] if b else PackedInt32Array()
	var st:PackedInt32Array=c[5] if c else PackedInt32Array()
	var normal_matrix:=pose.basis.inverse().transposed()
	var flip:=pose.basis.determinant()<0
	for face in count:
		if face%2048==0 and pack.job.cancelled(): return false
		var n:=faces[face]
		if n<3 or n>(2000000 if block.tag in ["tristrips","trifans"] else 4096) or start+n*size>refs.size(): return false
		var corners:=PackedInt32Array()
		for j in n:
			if j%16384==0 and pack.job.cancelled(): return false
			var key:=Vector3i(int(refs[start+a[0]]),int(refs[start+b[0]]) if b else 0,int(refs[start+c[0]]) if c else 0)
			start+=size
			if not lookup.has(key):
				if pos.size()>mini(1500000,pack.job.budget/160): return false
				lookup[key]=pos.size()
				var p:int=key.x*a[2]+a[3]
				if key.x<0 or key.x>=a[4]: return false
				pos.append(pose*Vector3(a[1][p+xyz[0]],a[1][p+xyz[1]],a[1][p+xyz[2]]))
				if b:
					p=key.y*b[2]+b[3]
					if key.y<0 or key.y>=b[4]: return false
					norm.append((normal_matrix*Vector3(b[1][p+normal_slots[0]],b[1][p+normal_slots[1]],b[1][p+normal_slots[2]])).normalized())
				if c:
					p=key.z*c[2]+c[3]
					if key.z<0 or key.z>=c[4]: return false
					uv.append(Vector2(c[1][p+st[0]],1-c[1][p+st[1]]))
			corners.append(lookup[key])
		if block.tag=="tristrips":
			for j in range(2,n):
				append_triangle(idx,corners[j-2],corners[j-1],corners[j],flip!=(j%2!=0))
		elif block.tag=="trifans" or n==3:
			for j in range(2,n): append_triangle(idx,corners[0],corners[j-1],corners[j],flip)
		else:
			if not polygon(idx,corners,pos,flip):
				report.warn("Вырожденный/самопересекающийся многоугольник DAE · "+label.left(80))
				return false
	return start==refs.size() and builder.surface(label,pos,norm,uv,idx,mat)

static func append_triangle(idx:PackedInt32Array,a:int,b:int,c:int,flip:bool) -> void:
	idx.append(a)
	idx.append(c if flip else b)
	idx.append(b if flip else c)

# Project a planar polygon onto its largest normal component. A simple
# fan corrupts concave panels/road polygons. Preserve its original winding.
static func polygon(idx:PackedInt32Array,corners:PackedInt32Array,pos:PackedVector3Array,flip:bool) -> bool:
	var normal:=Vector3.ZERO
	var origin:=pos[corners[0]]
	for i in corners.size():
		normal+=(pos[corners[i]]-origin).cross(pos[corners[(i+1)%corners.size()]]-origin)
	var axis:=normal.abs().max_axis_index()
	if normal.length_squared()<1e-20: return false
	var projected:=PackedVector2Array()
	for i in corners:
		var p:=pos[i]-origin
		match axis:
			0: projected.append(Vector2(p.y,p.z))
			1: projected.append(Vector2(p.z,p.x))
			2: projected.append(Vector2(p.x,p.y))
	var clockwise:=Geometry2D.is_polygon_clockwise(projected)
	var triangles:=Geometry2D.triangulate_polygon(projected)
	if triangles.size()!=3*(corners.size()-2): return false
	for i in range(0,triangles.size(),3):
		var a:=triangles[i]
		var b:=triangles[i+1]
		var c:=triangles[i+2]
		var tri_clockwise:=(projected[b]-projected[a]).cross(projected[c]-projected[a])<0
		append_triangle(idx,corners[a],corners[b],corners[c],flip!=(tri_clockwise!=clockwise))
	return true
