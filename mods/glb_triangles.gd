extends RefCounted
## Runs after accessor and bufferView validation. Expand strips/fans into a
## private aligned BIN tail. No source bytes or shared accessors are changed.
var visits:=0
var remaining:=0
var job
var report
var extra:=PackedByteArray()
var offset:=0

func _init(plan:Dictionary, task, diagnostics, available:int) -> void:
	extra=plan.extra
	offset=plan.bin_size
	remaining=available
	job=task
	report=diagnostics

func process(part:Dictionary,j:Dictionary,spans:Array,source) -> bool:
	var mode:=int(part.get("mode",4))
	var vertex_count:=int(j.accessors[int(part.attributes.POSITION)].count)
	var count:=vertex_count
	var at:=0
	var width:=0
	var stride:=0
	if part.has("indices"):
		var acc:Dictionary=j.accessors[int(part.indices)]
		count=int(acc.count)
		at=spans[int(acc.bufferView)].x+int(acc.get("byteOffset",0))
		width={5121:1,5123:2,5125:4}[int(acc.componentType)]
		stride=int(j.bufferViews[int(acc.bufferView)].get("byteStride",width))
	visits+=count
	if count<3 or visits>job.geometry_elements(): return report.fail("Недопустимый объём индексов GLB.")
	if mode==4 and not width: return true
	if mode!=4:
		var maximum:=(count-2)*3
		if maximum>remaining or maximum*4+extra.size()>job.budget/2 or j.accessors.size()>=job.geometry_records() or j.bufferViews.size()>=job.geometry_records():
			return report.fail("Недостаточно памяти для развёртки треугольников GLB.")
	if source is RefCounted and width:
		var length:=(count-1)*stride+width
		if length>job.budget/2: return report.fail("Слишком большой блок индексов GLB.")
		source=source.slice(at,at+length)
		if source.size()!=length: return report.fail("Чтение индексов GLB прервано.")
		at=0
	var result:=PackedInt32Array()
	var first:=0
	var prev:=0
	var last:=0
	for i in count:
		if i%4096==0 and job.cancelled(): return report.fail("Импорт отменён.")
		var index:=i
		match width:
			1: index=source[at]
			2: index=source.decode_u16(at)
			4: index=source.decode_u32(at)
		at+=stride
		if index>=vertex_count: return report.fail("Индекс за границей вершин GLB.")
		if mode==4: continue
		if i==0: first=index
		if i>=2:
			var a:=first if mode==6 else prev
			if a!=last and last!=index and index!=a:
				var flip:=mode==5 and i%2==1
				result.append(last if flip else a)
				result.append(a if flip else last)
				result.append(index)
		prev=last
		last=index
	if mode==4: return true
	if not result: return report.fail("Нет треугольников в полосе или веере GLB.")
	remaining-=result.size()
	var view:int=j.bufferViews.size()
	j.bufferViews.append({"buffer":0,"byteOffset":offset+extra.size(),"byteLength":result.size()*4})
	part.indices=j.accessors.size()
	part.mode=4
	j.accessors.append({"bufferView":view,"componentType":5125,"count":result.size(),"type":"SCALAR"})
	extra.append_array(result.to_byte_array())
	return true
