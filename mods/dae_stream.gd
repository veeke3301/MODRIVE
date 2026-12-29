extends RefCounted
## Compact XML index and file spans for large numeric nodes. A face array is
## materialized only for the primitive that consumes it.
const CHUNK:=256*1024
var ranges:=[]
var stream:FileAccess
var temp:=""
var pack
var file:String
var cursor:=0
var work:=0

func close() -> void:
	if stream: stream.close()
	stream=null
	if temp and FileAccess.file_exists(temp): DirAccess.remove_absolute(temp)

func open(source,path:String) -> PackedByteArray:
	pack=source
	file=path
	var disk:String=pack.path
	var size:int=pack.byte_size(path)
	if pack.zip:
		temp=disk.get_base_dir().path_join(".dae-working")
		var folder:=DirAccess.open(temp.get_base_dir())
		if not folder or not pack.job.fits_disk(folder.get_space_left(),size):
			pack.report.fail("Не хватает места для временного разбора DAE.")
			return PackedByteArray()
		var sink:=FileAccess.open(temp,FileAccess.WRITE)
		if not sink:
			pack.report.fail("Не удалось подготовить DAE на диске.")
			return PackedByteArray()
		pack.zip.read(pack.origin+path,size,sink)
		sink.flush()
		var ok:bool=not pack.report.error and sink.get_length()==size and sink.get_error()==OK
		sink.close()
		if not ok: return PackedByteArray()
		disk=temp
	stream=FileAccess.open(disk,FileAccess.READ)
	if not stream: return PackedByteArray()
	return index_xml(size)

func index_xml(size:int) -> PackedByteArray:
	var xml:=PackedByteArray()
	var pending:=PackedByteArray()
	var numeric:=""
	var start:=0
	var limit:int=mini(24*1048576,pack.job.budget/5)
	var offset:=0
	var tags:=0
	while offset<size:
		if pack.job.cancelled(): return PackedByteArray()
		var chunk:=stream.get_buffer(mini(CHUNK,size-offset))
		if chunk.is_empty(): return PackedByteArray()
		var base:=offset-pending.size()
		offset+=chunk.size()
		pending.append_array(chunk)
		var pos:=0
		while pos<pending.size():
			var lt:=pending.find(60,pos)
			if lt<0: lt=pending.size()
			if not numeric and lt>pos:
				var body:=pending.slice(pos,lt)
				if body.size()<1024 or not body.get_string_from_utf8().strip_edges().is_empty(): xml.append_array(body)
			pos=lt
			if pos==pending.size(): break
			# Tag termination is not the first '>' when inside an attribute.
			# Exporters also include comments containing markup-like text.
			var gt:=markup_end(pending,pos)
			if gt<0: break
			if gt-lt>65536: return PackedByteArray()
			var markup:=pending.slice(lt,gt+1)
			var text:=markup.get_string_from_utf8()
			if text.begins_with("<!--") or text.begins_with("<?"):
				if numeric: return PackedByteArray()
				pos=gt+1
				continue
			if text.begins_with("<!"):
				# CDATA/DOCTYPE inside a numeric stream cannot be treated as
				# plain numbers; do not resolve or expand entity definitions.
				return PackedByteArray()
			var tag:=text.replace("\n"," ").replace("\t"," ").replace("\r"," ").get_slice(" ",0).trim_suffix(">").trim_suffix("/")
			var key:=tag.trim_prefix("<").trim_prefix("/").get_slice(":",tag.count(":"))
			if numeric:
				if not tag.begins_with("</") or key!=numeric: return PackedByteArray()
				ranges.append([start,base+lt-start])
				numeric=""
			elif not tag.begins_with("</") and key in ["p","vcount","float_array"]:
				if markup[markup.size()-2]==47:
					ranges.append([base+gt,0])
				else:
					numeric=key
					start=base+gt+1
			xml.append_array(markup)

			pos=gt+1
			tags+=1
			if tags>240000 or xml.size()>limit: return PackedByteArray()
		pending=pending.slice(pos)
		if pending.size()>65536 or xml.size()>limit: return PackedByteArray()
		pack.job.step("Индекс DAE",60+int(8*offset/maxi(1,size)))
	if numeric or pending: return PackedByteArray()
	return xml

static func markup_end(data:PackedByteArray,start:int) -> int:
	# Return -1 when the terminator crosses a chunk boundary. The caller
	# retains the pending bytes, capped at 64 KiB.
	if data.size()-start<4: return -1
	if data[start+1]==33 and data[start+2]==45 and data[start+3]==45:
		for i in range(start+4,data.size()-2):
			if data[i]==45 and data[i+1]==45 and data[i+2]==62: return i+2
		return -1
	if data[start+1]==63:
		for i in range(start+2,data.size()-1):
			if data[i]==63 and data[i+1]==62: return i+1
		return -1
	var quote:=0
	for i in range(start+1,data.size()):
		var c:=data[i]
		if quote:
			if c==quote: quote=0
		elif c==34 or c==39: quote=c
		elif c==62: return i
	return -1

func numbers(span:Array,reader,integer:=false) -> PackedFloat32Array:
	var out:=PackedFloat32Array()
	var remaining:int=span[1]
	stream.seek(span[0])
	while remaining:
		if pack.job.cancelled(): return PackedFloat32Array()
		var buffer:=stream.get_buffer(mini(65536,remaining))
		var end:=buffer.size()
		if end<remaining:
			while end>0 and buffer[end-1]>32: end-=1
		if end==0:
			pack.report.fail("Повреждён числовой блок DAE · "+file)
			return PackedFloat32Array()
		if end<buffer.size(): stream.seek(stream.get_position()-(buffer.size()-end))
		remaining-=end
		var part:PackedFloat32Array=reader.parse_numbers(buffer.slice(0,end).get_string_from_utf8(),integer)
		if pack.report.error: return PackedFloat32Array()
		out.append_array(part)
		work+=part.size()
		if work>96000000:
			pack.report.fail("Слишком много повторных данных DAE · "+file)
			return PackedFloat32Array()
	return out
