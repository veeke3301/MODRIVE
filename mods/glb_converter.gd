extends RefCounted
const MAX_ELEMENTS := 12000000

func decode(data: PackedByteArray, report, textures) -> Variant:
	if not preflight(data,report,textures): return null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.create_animations = false
	if doc.append_from_buffer(data,"",state) != OK:
		report.fail("Не удалось прочитать геометрию GLB.")
		return null
	return [doc,state]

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
	copy_geometry(raw,Transform3D.IDENTITY,root, report)
	raw.free()
	if root.get_child_count() == 0: report.fail("В GLB нет статических 3D-моделей.")
	if report.error:
		root.free()
		return null
	return root

func copy_geometry(node:Node, parent:Transform3D, root:Node3D, report) -> void:
	var pose := parent
	if node is Node3D: pose = pose * node.transform
	if node is MeshInstance3D and node.mesh:
		var m := MeshInstance3D.new()
		m.mesh = node.mesh
		m.name = node.name
		m.transform = pose
		var b := pose*m.get_aabb()
		if not b.is_finite() or b.size.length() > 50000 or b.position.length() > 50000:
			report.fail("Размеры GLB вне допустимого диапазона.")
			m.free()
			return
		root.add_child(m)
	for child in node.get_children(): copy_geometry(child,pose,root,report)

static func index_ok(n, count:int) -> bool:
	return (n is int or n is float) and n >= 0 and n < count and int(n) == n

static func fits_accessor(a:Dictionary,j:Dictionary,spans:Array) -> bool:
	if not index_ok(a.get("bufferView"),spans.size()) or not index_ok(a.get("count"),MAX_ELEMENTS+1) or not a.count: return false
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
	if not part.has("indices"): return int(vertex.count)%3==0
	if not index_ok(part.indices,list.size()): return false
	var indices:Dictionary=list[int(part.indices)]
	return indices.type=="SCALAR" and int(indices.componentType) in [5121,5123,5125] and int(indices.count)%3==0

func preflight(data: PackedByteArray, report, textures) -> bool:
	if data.size()<32 or data.decode_u32(0)!=0x46546c67 or data.decode_u32(4)!=2 or data.decode_u32(8)!=data.size() or data.decode_u32(16)!=0x4e4f534a:
		return report.fail("Ожидается бинарный glTF 2.0 (.glb).")
	var end := data.decode_u32(12)+20
	if end>4194324 or end+8>data.size() or data.decode_u32(end+4)!=0x004e4942 or end+8+data.decode_u32(end)!=data.size():
		return report.fail("В GLB нужен один встроенный блок BIN.")
	var j = JSON.parse_string(data.slice(20,end).get_string_from_utf8())
	if not j is Dictionary: return report.fail("Повреждён заголовок GLB.")
	for key in ["meshes","nodes","buffers","bufferViews","accessors","scenes","images","materials","textures"]:
		if not j.get(key,[]) is Array or j.get(key,[]).size()>9000: return report.fail("Некорректный массив GLB · "+key)
		for entry in j.get(key,[]):
			if not entry is Dictionary: return report.fail("Повреждён раздел GLB · "+key)
	if not j.get("asset") is Dictionary or j.asset.get("version")!="2.0" or j.get("buffers",[]).size()!=1 or j.buffers[0].has("uri"):
		return report.fail("Нужен автономный GLB 2.0 без внешних буферов.")
	if not j.get("animations",[]) == [] or not j.get("skins",[]) == []:
		return report.fail("Поддерживаются только статические модели. Экспортируйте GLB без скелета и анимаций.")
	if not j.get("extensionsRequired",[]) == []: return report.fail("Экспортируйте GLB без обязательных расширений и сжатия.")
	if j.get("nodes",[]).size()>2048 or j.get("images",[]).size()>256 or j.get("meshes",[]).size()>2048:
		return report.fail("Слишком много объектов или текстур в GLB.")
	var total := 0
	for acc in j.get("accessors",[]):
		if not index_ok(acc.get("count"),MAX_ELEMENTS+1) or acc.has("sparse"): return report.fail("Недопустимый размер или sparse-данные GLB.")
		total += int(acc.count)
	if total > MAX_ELEMENTS: return report.fail("Слишком сложная сетка для мобильной версии.")
	if not index_ok(j.buffers[0].get("byteLength"),data.size()-end-7): return report.fail("Неверная длина BIN.")
	var spans := []
	for view in j.get("bufferViews",[]):
		var length = view.get("byteLength")
		var pos = view.get("byteOffset",0)
		if not index_ok(pos,data.size()) or not index_ok(length,data.size()) or length==0 or pos+length>j.buffers[0].byteLength or view.get("buffer")!=0 or view.has("extensions"):
			return report.fail("Некорректный диапазон буфера GLB.")
		spans.append(Vector2i(end+8+int(pos),end+8+int(pos+length)))
	for acc in j.get("accessors",[]):
		if not fits_accessor(acc,j,spans): return report.fail("Атрибут GLB выходит за границы буфера.")
	for img in j.get("images",[]):
		if img.has("uri") or not index_ok(img.get("bufferView"),spans.size()) or img.get("mimeType") not in ["image/png","image/jpeg"]:
			return report.fail("Не найдена встроенная текстура. Упакуйте PNG/JPEG в GLB.")
		var span:Vector2i = spans[int(img.bufferView)]
		if not textures.reserve(data.slice(span.x,span.y),report): return false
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
	for mesh in j.get("meshes",[]):
		if not mesh.get("primitives") is Array: return report.fail("В GLB нет сетки.")
		for part in mesh.primitives:
			if not part is Dictionary or part.get("mode",4)!=4 or part.has("extensions") or part.has("targets"):
				return report.fail("Нужна статическая треугольная сетка без Draco и морфинга.")
			if not fits_mesh(part,j): return report.fail("Повреждены атрибуты или индексы GLB.")
			if not part.has("material"): report.warn("Для поверхностей без материала применён нейтральный PBR.")
			elif not index_ok(part.material,j.get("materials",[]).size()): return report.fail("GLB ссылается на отсутствующий материал.")
	return true
