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
	# Cached TSShape data sometimes retains the source extension. The file
	# has already passed the ZIP stream checks. Never scan binary data as XML.
	if stream.get_8()==31:
		if size>mini(preload("res://mods/cdae_reader.gd").MAX_BYTES,pack.job.budget/4) or not pack.job.headroom(size*4):
			return invalid("Размер CDAE или свободная память",0)
		stream.seek(0)
		return stream.get_buffer(size)
	stream.seek(0)
	return index_xml(size)

func invalid(reason:String,offset:int) -> PackedByteArray:
	pack.report.fail("Индекс DAE · %s · байт %d · %s" % [file,offset,reason])
	return PackedByteArray()

# Numeric elements are lists of (absolute offset, byte count) pairs.
# Delimiters, comments and processing instructions consume no numeric bytes.
# Scan across chunk boundaries without buffering a whole comment/CDATA.
func index_xml(size:int) -> PackedByteArray:
	var xml:=PackedByteArray()
	var pending:=PackedByteArray()
	var numeric:=""
	var span:=[]
	var start:=0
	var limit:int=mini(24*1048576,pack.job.budget/5)
	var offset:=0
	var tags:=0
	var terminator:=PackedByteArray()
	var cdata:=false
	var keep_text:=false
	while offset<size:
		if pack.job.cancelled():
			pack.report.fail("Импорт отменён.")
			return PackedByteArray()
		var chunk:=stream.get_buffer(mini(CHUNK,size-offset))
		if chunk.is_empty(): return invalid("Не удалось прочитать файл",offset)
		var base:=offset-pending.size()
		offset+=chunk.size()
		pending.append_array(chunk)
		var pos:=0
		while pos<pending.size():
			if tags>240000: return invalid("Больше 240000 тегов",base+pos)
			if xml.size()>limit: return invalid("Превышен бюджет структуры XML",base+pos)
			if terminator:
				var stop:=pending.find(terminator[0],pos)
				while stop>=0 and stop+terminator.size()<=pending.size() and pending.slice(stop,stop+terminator.size())!=terminator:
					stop=pending.find(terminator[0],stop+1)
				if stop<0 or stop+terminator.size()>pending.size():
					if stop<0: stop=pending.size()
					if cdata and keep_text: xml.append_array(pending.slice(pos,stop))
					pos=stop
					break
				if cdata:
					if numeric: span.append_array([start,base+stop-start])
					elif keep_text: xml.append_array(pending.slice(pos,stop+terminator.size()))
				pos=stop+terminator.size()
				start=base+pos
				terminator=PackedByteArray()
				continue
			var lt:=pending.find(60,pos)
			if lt<0: lt=pending.size()
			# Skip unused data (skin weights, animations, whitespace) without
			# decoding UTF-8 fragments at an arbitrary chunk boundary.
			if keep_text and lt>pos: xml.append_array(pending.slice(pos,lt))
			pos=lt
			if pending.size()-pos<4: break
			if pending[pos+1] in [33,63]:
				if pending[pos+1]==33 and pending.size()-pos<9 and offset<size: break
				cdata=false
				var length:=0
				if pending[pos+1]==63:
					terminator="?>".to_ascii_buffer()
					length=2
				elif pending.slice(pos,pos+4)=="<!--".to_ascii_buffer():
					terminator="-->".to_ascii_buffer()
					length=4
				elif pending.slice(pos,pos+9)=="<![CDATA[".to_ascii_buffer():
					cdata=true
					terminator="]]>".to_ascii_buffer()
					length=9
					if keep_text: xml.append_array(pending.slice(pos,pos+length))
				else: return invalid("Запрещённое объявление XML",base+pos)
				if numeric: span.append_array([start,base+pos-start])
				pos+=length
				start=base+pos
				tags+=1
				continue
			var gt:=markup_end(pending,pos)
			if gt<0: break
			if gt-lt>65536: return invalid("Тег длиннее 64 КиБ",base+lt)
			var markup:=pending.slice(lt,gt+1)
			var text:=markup.get_string_from_utf8()
			var tag:=text.replace("\n"," ").replace("\t"," ").replace("\r"," ").get_slice(" ",0).trim_suffix(">").trim_suffix("/")
			var key:=tag.trim_prefix("<").trim_prefix("/").get_slice(":",tag.count(":"))
			var opening:=not tag.begins_with("</") and markup[markup.size()-2]!=47
			keep_text=opening and key in ["matrix","translate","rotate","scale","up_axis","color","init_from","source","float","ref"]
			if numeric:
				if not tag.begins_with("</") or key!=numeric: return invalid("Ожидался тег </"+numeric+">",base+lt)
				span.append_array([start,base+lt-start])
				ranges.append(span)
				numeric=""
			elif not tag.begins_with("</") and key in ["p","vcount","float_array"]:
				if opening:
					numeric=key
					start=base+gt+1
					span=[]
				else: ranges.append([])
			xml.append_array(markup)
			pos=gt+1
			tags+=1
		pending=pending.slice(pos)
		if pending.size()>65536: return invalid("Незакрытый или слишком длинный тег",offset-pending.size())
		if xml.size()>limit: return invalid("Превышен бюджет структуры XML",offset)
		pack.job.step("Индекс DAE",60+int(8*offset/maxi(1,size)))
	if numeric or pending or terminator: return invalid("Оборванный XML",offset)
	return xml

static func markup_end(data:PackedByteArray,start:int) -> int:
	# Return -1 when the terminator crosses a chunk boundary. The caller
	# retains the pending bytes, capped at 64 KiB.
	if data.size()-start<4: return -1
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
	var buffer:=PackedByteArray()
	for i in range(0,span.size(),2):
		var remaining:int=span[i+1]
		stream.seek(span[i])
		# Carry the last partial token over both physical chunk boundaries
		# and XML comments. "1<!--...-->.5" must still parse as 1.5.
		while remaining or (buffer and i+2==span.size()):
			if pack.job.cancelled(): return PackedFloat32Array()
			if remaining:
				var chunk:=stream.get_buffer(mini(65536-buffer.size(),remaining))
				if chunk.is_empty(): return invalid_numbers()
				buffer.append_array(chunk)
				remaining-=chunk.size()
			var end:=buffer.size()
			if remaining or i+2<span.size():
				while end>0 and buffer[end-1]>32: end-=1
				if not end:
					if buffer.size()>=65536: return invalid_numbers()
					break
			var part:PackedFloat32Array=reader.parse_numbers(buffer.slice(0,end).get_string_from_utf8(),integer)
			if pack.report.error: return PackedFloat32Array()
			buffer=buffer.slice(end)
			out.append_array(part)
			work+=part.size()
			if work>96000000:
				pack.report.fail("Слишком много повторных данных DAE · "+file)
				return PackedFloat32Array()
	return out

func invalid_numbers() -> PackedFloat32Array:
	pack.report.fail("Повреждён числовой блок DAE · "+file)
	return PackedFloat32Array()
