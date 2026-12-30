extends RefCounted
const CarParts=preload("res://mods/car_loader.gd")
const MEMORY_ERROR := "Недостаточно свободной ОЗУ для геометрии и текстур GLB. Закройте другие приложения и повторите импорт."

func decode(data: PackedByteArray, report, textures) -> Variant:
	var plan:={}
	if not preflight(data,report,textures,plan): return null
	# A validated input can be highly compressed. GLTFDocument allocates
	# CPU mesh buffers and decoded images while the source is still live.
	var required:int=(data.size()+plan.extra.size())*(3 if plan.rewrite else 2)
	required+=textures.pixels*8+plan.elements*16
	if textures.job.cancelled(): return null
	if not textures.job.headroom(required):
		report.fail(MEMORY_ERROR)
		return null
	var extras=plan.doc.asset.get("extras")
	var eye=extras.get("modrive_eyes") if extras is Dictionary else null
	if plan.rewrite: data=rebuild(data,plan)
	plan.clear()
	if textures.job.cancelled(): return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.create_animations = false
	if doc.append_from_buffer(data,"",state) != OK:
		report.fail("Не удалось прочитать геометрию GLB.")
		return null
	return [doc,state,eye]

func convert(data: PackedByteArray, report, textures) -> Node3D:
	return scene(decode(data,report,textures),report)

func scene(decoded,report) -> Node3D:
	if not decoded: return null
	var raw:Node = decoded[0].generate_scene(decoded[1])
	if raw == null:
		report.fail("В GLB нет сцены.")
		return null
	# Keep geometry only. Imported cameras, physics, lights and animations never enter the tree.
	var root := Node3D.new()
	var eye=decoded[2]
	if eye is Array and eye.size()==3 and eye.all(func(n): return (n is float or n is int) and is_finite(n) and absf(n)<=12):
		root.set_meta("beam_eyes",Vector3(eye[0],eye[1],eye[2]))
	copy_geometry(raw,Transform3D.IDENTITY,root, report)
	raw.free()
	if root.get_child_count() == 0: report.fail("В GLB нет статических 3D-моделей.")
	if report.error:
		root.free()
		return null
	return root

func copy_geometry(node:Node, parent:Transform3D, root:Node3D, report, wheel:="", cockpit:=false) -> void:
	var part:=CarParts.wheel_id(node.name)
	if part: wheel=part
	cockpit=cockpit or CarParts.cabin(node.name)
	var pose := parent
	if node is Node3D: pose = pose * node.transform
	if node is MeshInstance3D and node.mesh:
		var m := MeshInstance3D.new()
		m.mesh = node.mesh
		m.name = node.name
		m.transform = pose
		if wheel: m.set_meta("wheel_group",wheel)
		if cockpit: m.set_meta("cabin_group",true)
		var b := pose*m.get_aabb()
		if not b.is_finite() or b.size.length() > 50000 or b.position.length() > 50000:
			report.fail("Размеры GLB вне допустимого диапазона.")
			m.free()
			return
		root.add_child(m)
	for child in node.get_children(): copy_geometry(child,pose,root,report,wheel,cockpit)

static func index_ok(n, count:int) -> bool:
	return (n is int or n is float) and n >= 0 and n < count and int(n) == n

static func fits_accessor(a:Dictionary,j:Dictionary,spans:Array,limit:int) -> bool:
	if not index_ok(a.get("bufferView"),spans.size()) or not index_ok(a.get("count"),limit+1) or not a.count: return false
	var width:int={5120:1,5121:1,5122:2,5123:2,5125:4,5126:4}.get(int(a.componentType),0) if index_ok(a.get("componentType"),5127) else 0
	var components:int={"SCALAR":1,"VEC2":2,"VEC3":3,"VEC4":4,"MAT2":4,"MAT3":9,"MAT4":16}.get(a.get("type",""),0)
	if not width or not components or a.has("sparse"): return false
	var idx:=int(a.bufferView)
	var span:Vector2i=spans[idx]
	var stride=j.bufferViews[idx].get("byteStride",width*components)
	var offset=a.get("byteOffset",0)
	if not index_ok(stride,253) or not index_ok(offset,span.y-span.x) or stride<width*components or int(stride)%width: return false
	return int(offset)+(int(a.count)-1)*int(stride)+width*components<=span.y-span.x

static func fits_mesh(part:Dictionary,j:Dictionary) -> bool:
	var attrs=part.get("attributes")
	var list:Array=j.get("accessors",[])
	if not attrs is Dictionary or not index_ok(attrs.get("POSITION"),list.size()): return false
	var vertex:Dictionary=list[int(attrs.POSITION)]
	if vertex.type!="VEC3": return false
	for key in attrs:
		if not index_ok(attrs[key],list.size()) or list[int(attrs[key])].count!=vertex.count: return false
	var plain:bool=part.get("mode",4)==4
	if not part.has("indices"): return not plain or int(vertex.count)%3==0
	if not index_ok(part.indices,list.size()): return false
	var indices:Dictionary=list[int(part.indices)]
	return indices.type=="SCALAR" and int(indices.componentType) in [5121,5123,5125] and (not plain or int(indices.count)%3==0)

# Freeze optional motion in a private GLB header. Keep mesh transforms and
# original vertex/index data. No animation players or joints reach the scene.
func static_geometry(j:Dictionary, report) -> bool:
	var changed:bool=j.has("animations") or j.has("skins")
	j.erase("animations")
	j.erase("skins")
	for node in j.get("nodes",[]):
		for key in ["skin","weights"]:
			if node.erase(key): changed=true
	for mesh in j.get("meshes",[]):
		if mesh.erase("weights"): changed=true
		for part in mesh.primitives:
			if part.erase("targets"): changed=true
			for key in part.attributes.keys():
				if key.begins_with("JOINTS_") or key.begins_with("WEIGHTS_"):
					part.attributes.erase(key)
					changed=true
	if changed: report.warn("Загружена исходная форма модели без воспроизведения скелета, анимаций и морфинга.")
	return changed

func plan_images(j:Dictionary, spans:Array, data, textures, report, plan:Dictionary) -> bool:
	var sizes:Array[Vector2i]=[]
	var targets:Array[Vector2i]=[]
	var total:=0
	var work:=0
	for img in j.get("images",[]):
		if img.has("uri") or not index_ok(img.get("bufferView"),spans.size()) or img.get("mimeType") not in ["image/png","image/jpeg"]:
			return report.fail("Нужны встроенные PNG/JPEG без внешних ссылок.")
		var span:Vector2i=spans[int(img.bufferView)]
		var dims:Vector2i=textures.dimensions(data.slice(span.x,mini(span.y,span.x+1048576)))
		if not textures.valid_size(dims): return report.fail("Неверный заголовок изображения GLB · "+str(sizes.size()+1))
		sizes.append(dims)
		var area:=dims.x*dims.y
		var target:=Vector2i.ZERO
		if span.y-span.x<=textures.job.budget and textures.can_decode(dims) and work+area<=textures.job.budget*2:
			work+=area
			target=dims
		total+=maxi(1,target.x*target.y)
		targets.append(target)
	# Fit the largest maps first. Keep small details at their original resolution.
	var left:int=textures.limit_pixels-textures.pixels
	if targets.size()>left: return report.fail("Нет памяти даже для минимальных текстур GLB.")
	while total>left:
		var big:=-1
		var area:=1
		for i in targets.size():
			var n:=targets[i].x*targets[i].y
			if n>area:
				big=i
				area=n
		if big<0: return report.fail("Недостаточно памяти для текстур GLB.")
		targets[big]=textures.reduce(targets[big])
		total-=area-targets[big].x*targets[big].y
	# Avoid overwriting bytes that a second accessor or image can also reference.
	var extra:=PackedByteArray()
	var resized:=0
	var skipped:=0
	for i in targets.size():
		if textures.job.cancelled(): return report.fail("Импорт отменён.")
		var img:Dictionary=j.images[i]
		var span:Vector2i=spans[int(img.bufferView)]
		var reencode:bool=data is RefCounted and img.mimeType=="image/png" and span.y-span.x>8*1048576 and span.y-span.x>=sizes[i].x*sizes[i].y*3
		if targets[i]==sizes[i] and not reencode: continue
		var target:=targets[i]
		var pic:Image
		if target!=Vector2i.ZERO:
			if not textures.job.headroom(span.y-span.x+sizes[i].x*sizes[i].y*8): return report.fail(MEMORY_ERROR)
			var bytes:PackedByteArray=data.slice(span.x,span.y)
			if not bytes: return report.fail("Не удалось прочитать байты изображения GLB.")
			pic=textures.decode(bytes,sizes[i])
			bytes=PackedByteArray()
			if not pic: return report.fail("Не удалось прочитать изображение GLB · "+str(i+1))
			if target!=sizes[i]:
				pic.resize(target.x,target.y,Image.INTERPOLATE_BILINEAR)
				resized+=1
		else:
			# Never pass an unsafe declared size to the native image decoder.
			pic=Image.create_empty(1,1,false,Image.FORMAT_RGBA8)
			pic.fill(Color.WHITE)
			skipped+=1
		var png:=pic.save_png_to_buffer()
		if target==sizes[i] and (png.size()>=span.y-span.x or extra.size()+png.size()>textures.job.budget/2): continue
		if png.is_empty() or extra.size()+png.size()>textures.job.budget/2:
			return report.fail("Недостаточно памяти для адаптированных текстур GLB.")
		img["mimeType"]="image/png"
		img["bufferView"]=j.bufferViews.size()
		j.bufferViews.append({"buffer":0,"byteOffset":plan.bin_size+extra.size(),"byteLength":png.size()})
		extra.append_array(png)
		while extra.size()%4: extra.append(0)
	if resized: report.warn("Для доступной памяти уменьшено текстур · %d. Оригиналы сохранены." % resized)
	if skipped: report.warn("Текстуры сверх лимита декодирования заменены нейтральными · %d." % skipped)
	textures.pixels+=total
	plan["extra"]=extra
	return true

func rebuild(data:PackedByteArray,plan:Dictionary) -> PackedByteArray:
	var j:Dictionary=plan.doc
	var extra:PackedByteArray=plan.extra
	var size:int=plan.bin_size+extra.size()
	j.buffers[0].byteLength=size
	var json:=JSON.stringify(j,"",false,true).to_utf8_buffer()
	while json.size()%4: json.append(32)
	var out:=PackedInt32Array([0x46546c67,2,28+json.size()+size,json.size(),0x4e4f534a]).to_byte_array()
	out.append_array(json)
	out.append_array(PackedInt32Array([size,0x004e4942]).to_byte_array())
	for p in range(data.size()-int(plan.bin_size),data.size(),1048576):
		out.append_array(data.slice(p,mini(p+1048576,data.size())))
	out.append_array(extra)
	return out

func preflight(data, report, textures, plan:Dictionary) -> bool:
	if data.size()<32 or data.decode_u32(0)!=0x46546c67 or data.decode_u32(4)!=2 or data.decode_u32(8)!=data.size() or data.decode_u32(16)!=0x4e4f534a:
		return report.fail("Ожидается бинарный glTF 2.0 (.glb).")
	var end:int=data.decode_u32(12)+20
	if end>textures.job.geometry_header()+20 or end+8>data.size() or data.decode_u32(end+4)!=0x004e4942 or end+8+data.decode_u32(end)!=data.size():
		return report.fail("В GLB нужен один встроенный блок BIN.")
	var j = JSON.parse_string(data.slice(20,end).get_string_from_utf8())
	if not j is Dictionary: return report.fail("Повреждён заголовок GLB.")
	var limit:int=textures.job.geometry_elements()
	var parts:int=textures.job.geometry_parts()
	var records:int=textures.job.geometry_records()
	for key in ["meshes","nodes","buffers","bufferViews","accessors","scenes","images","materials","textures"]:
		if not j.get(key,[]) is Array or j.get(key,[]).size()>(records if key in ["accessors","bufferViews"] else 9000): return report.fail("Некорректный массив GLB · "+key)
		for entry in j.get(key,[]):
			if not entry is Dictionary: return report.fail("Повреждён раздел GLB · "+key)
	if not j.get("asset") is Dictionary or j.asset.get("version")!="2.0" or j.get("buffers",[]).size()!=1 or j.buffers[0].has("uri"):
		return report.fail("Нужен автономный GLB 2.0 без внешних буферов.")
	if not j.get("animations",[]) is Array or not j.get("skins",[]) is Array:
		return report.fail("Повреждены разделы анимации GLB.")
	if not j.get("extensionsRequired",[]) == []: return report.fail("Экспортируйте GLB без обязательных расширений и сжатия.")
	if j.get("nodes",[]).size()>parts or j.get("images",[]).size()>256 or j.get("meshes",[]).size()>parts:
		return report.fail("Слишком много объектов или текстур в GLB.")
	var total := 0
	for acc in j.get("accessors",[]):
		if not index_ok(acc.get("count"),limit+1) or acc.has("sparse"): return report.fail("Недопустимый размер или sparse-данные GLB.")
		total += int(acc.count)
	if total>limit: return report.fail(MEMORY_ERROR)
	if not index_ok(j.buffers[0].get("byteLength"),data.size()-end-7): return report.fail("Неверная длина BIN.")
	var spans := []
	for view in j.get("bufferViews",[]):
		var length = view.get("byteLength")
		var pos = view.get("byteOffset",0)
		if not index_ok(pos,data.size()) or not index_ok(length,data.size()) or length==0 or pos+length>j.buffers[0].byteLength or view.get("buffer")!=0 or view.has("extensions"):
			return report.fail("Некорректный диапазон буфера GLB.")
		spans.append(Vector2i(end+8+int(pos),end+8+int(pos+length)))
	for acc in j.get("accessors",[]):
		if not fits_accessor(acc,j,spans,limit): return report.fail("Атрибут GLB выходит за границы буфера.")
	for tex in j.get("textures",[]):
		if not index_ok(tex.get("source"),j.get("images",[]).size()): return report.fail("Не найдено изображение GLB.")
	if not index_ok(j.get("scene",0),j.get("scenes",[]).size()): return report.fail("Не указана сцена GLB.")
	for sc in j.scenes:
		if not sc.get("nodes",[]) is Array: return report.fail("Повреждён список узлов GLB.")
		var roots:={}
		for i in sc.get("nodes",[]):
			if not index_ok(i,j.get("nodes",[]).size()) or roots.has(int(i)): return report.fail("Некорректный узел сцены GLB.")
			roots[int(i)]=true
	var parents := {}
	for i in j.get("nodes",[]).size():
		var node:Dictionary = j.nodes[i]
		if node.has("mesh") and not index_ok(node.mesh,j.get("meshes",[]).size()): return report.fail("Отсутствует сетка GLB.")
		if not node.get("children",[]) is Array or node.has("extensions"):
			return report.fail("Неподдерживаемое расширение или узел GLB.")
		for child in node.get("children",[]):
			if not index_ok(child,j.nodes.size()) or parents.has(int(child)): return report.fail("Проверьте иерархию GLB.")
			parents[int(child)] = i
	for child in parents:
		var depth := 0
		while parents.has(child):
			depth += 1
			if depth>64: return report.fail("Цикл или слишком глубокая иерархия GLB.")
			child = parents[child]
	# A tiny list of shared accessors may expand into many independent
	# surfaces in the native loader. Charge every use before decoding.
	var expanded:=0
	var surfaces:=0
	for mesh in j.get("meshes",[]):
		if not mesh.get("primitives") is Array: return report.fail("В GLB нет сетки.")
		for part in mesh.primitives:
			if not part is Dictionary or not index_ok(part.get("mode",4),7) or part.get("mode",4)<4 or part.has("extensions"):
				return report.fail("Нужна треугольная сетка без сжатия Draco.")
			if not fits_mesh(part,j): return report.fail("Повреждены атрибуты или индексы GLB.")
			surfaces+=1
			expanded+=part.attributes.size()*int(j.accessors[int(part.attributes.POSITION)].count)
			if part.has("indices"): expanded+=int(j.accessors[int(part.indices)].count)
			if expanded>limit or surfaces>records: return report.fail(MEMORY_ERROR)
			if not part.has("material"): report.warn("Для поверхностей без материала применён нейтральный PBR.")
			elif not index_ok(part.material,j.get("materials",[]).size()): return report.fail("GLB ссылается на отсутствующий материал.")
	plan["elements"]=maxi(total,expanded)
	plan["doc"]=j
	plan["bin_size"]=data.size()-end-8
	if plan.bin_size%4: return report.fail("Некорректное выравнивание BIN.")
	if not plan_images(j,spans,data,textures,report,plan): return false
	var triangles:=preload("res://mods/glb_triangles.gd").new(plan,textures.job,report,limit-plan.elements)
	for mesh in j.get("meshes",[]):
		for part in mesh.primitives:
			if not triangles.process(part,j,spans,data): return false
	plan.elements=limit-triangles.remaining
	plan.extra=triangles.extra
	plan["rewrite"]=static_geometry(j,report) or not plan.extra.is_empty()
	return true

# Read the validated model from disk and retain just the active byte ranges.
# Overlapping views share storage. Images replaced during preflight leave no
# original full-sized copy in the buffer sent to Godot.
func prepare_file(pack) -> PackedByteArray:
	var input:=preload("res://mods/model_file.gd").new()
	var result:=PackedByteArray()
	if input.open(pack,pack.manifest.model):
		var plan:={}
		var limits:=preload("res://mods/texture_converter.gd").new(pack.job)
		if preflight(input,pack.report,limits,plan) and not pack.report.error and not pack.job.cancelled():
			result=compact(input,plan,pack)
	input.close()
	return result

func compact(input,plan:Dictionary,pack) -> PackedByteArray:
	var empty:=PackedByteArray()
	var doc:Dictionary=plan.doc
	var used:={}
	for records in [doc.get("images",[]),doc.get("accessors",[])]:
		for row in records: used[int(row.bufferView)]=true
	var spans:=[]
	var views:=[]
	var remap:={}
	for key in used:
		var v:Dictionary=doc.bufferViews[key]
		var pos:=int(v.get("byteOffset",0))
		var end:=pos+int(v.byteLength)
		remap[key]=views.size()
		views.append(v)
		if pos<plan.bin_size: spans.append([pos&~3,(end+3)&~3,v])
	spans.sort_custom(func(a,b):return a[0]<b[0])
	var regions:=[]
	var kept:=0
	for span in spans:
		if regions.is_empty() or regions[-1][1]<span[0]:
			regions.append([span[0],span[1],kept])
			kept+=span[1]-span[0]
		elif regions[-1][1]<span[1]:
			kept+=span[1]-regions[-1][1]
			regions[-1][1]=span[1]
		span[2].byteOffset=regions[-1][2]+int(span[2].get("byteOffset",0))-regions[-1][0]
	for key in used:
		var view:Dictionary=doc.bufferViews[key]
		if int(view.get("byteOffset",0))>=plan.bin_size:
			view.byteOffset=int(view.byteOffset)-plan.bin_size+kept
	for records in [doc.get("images",[]),doc.get("accessors",[])]:
		for row in records: row.bufferView=remap[int(row.bufferView)]
	doc.bufferViews=views
	var size:int=kept+plan.extra.size()
	doc.buffers[0].byteLength=size
	var json:=JSON.stringify(doc,"",false,true).to_utf8_buffer()
	while json.size()%4: json.append(32)
	var total:=28+json.size()+size
	if total>pack.job.budget or json.size()>pack.job.geometry_header() or not pack.job.headroom(total*2):
		pack.report.fail("Для обработанной модели нужно "+String.humanize_size(total)+". Проверьте доступную память.")
		return empty
	var out:=PackedInt32Array([0x46546c67,2,total,json.size(),0x4e4f534a]).to_byte_array()
	out.append_array(json)
	out.append_array(PackedInt32Array([size,0x004e4942]).to_byte_array())
	var base:int=input.size()-plan.bin_size
	for region in regions:
		for p in range(region[0],region[1],1048576):
			if pack.job.cancelled(): return empty
			out.append_array(input.slice(base+p,base+mini(p+1048576,region[1])))
			if pack.report.error: return empty
	out.append_array(plan.extra)
	if out.size()!=total:
		pack.report.fail("Не удалось собрать рабочую копию GLB.")
		return empty
	return out
