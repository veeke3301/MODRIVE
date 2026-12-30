extends RefCounted
## Read only the entries the game needs. No archive path is ever passed to the OS.
const U32 := 0xffffffff
const MAX_FILES := 32768
const CHUNK := 32768
var entries := {}
var names:Array[String] = []
var path := ""
var job
var report
const BLOCKED := ["apk","apks","xapk","aab","dex","exe","msi","com","scr","dll","so","dylib","pck","gdextension","bat","cmd","ps1","vbs","jar"]
const SCRIPTS := ["lua","luac","js","mjs","gd","gdc","py","sh"]
var expanded_total := 0
var streamed_total:=0
var stream_budget:=0

static func safe_name(s:String) -> bool:
	if s.is_empty() or s.length()>768 or s.contains("\\") or s.contains(":"): return false
	for i in s.length():
		if s.unicode_at(i)<32: return false
	for part in s.trim_suffix("/").split("/"):
		if part in ["",".",".."] or part.ends_with(" ") or part.ends_with("."): return false
	return true

# Info-ZIP Unicode Path (0x7075). Legacy bytes are only an alias within
# the archive. Check their CRC, structure and suffix before using the UTF-8 name.
static func unicode_path(raw:PackedByteArray,extra:PackedByteArray) -> String:
	var p:=0
	var result:=""
	while p+4<=extra.size():
		var end:=p+4+extra.decode_u16(p+2)
		if end>extra.size(): return ""
		if extra.decode_u16(p)==0x7075:
			if result or end-p<10 or end-p>1033 or extra[p+4]!=1: return ""
			var crc:=U32
			for b in raw:
				crc^=b
				for bit in 8: crc=(crc>>1)^(0xedb88320 if crc&1 else 0)
			if (crc^U32)!=extra.decode_u32(p+5): return ""
			var bytes:=extra.slice(p+9,end)
			result=bytes.get_string_from_utf8()
			if bytes!=result.to_utf8_buffer() or not safe_name(result): return ""
		p=end
	return result if p==extra.size() else ""

static func entry_name(raw:PackedByteArray,extra:PackedByteArray,flags:int) -> String:
	if 0 in raw: return ""
	if not (flags&0x800) and extra.has(0x75) and extra.has(0x70):
		var name:=unicode_path(raw,extra)
		if name:
			var legacy:=raw.get_string_from_ascii()
			if not safe_name(legacy) or legacy.ends_with("/")!=name.ends_with("/"): return ""
			var old:=legacy.split("/")
			var parts:=name.split("/")
			if old.size()!=parts.size(): return ""
			for i in old.size():
				if old[i].get_extension().to_lower()!=parts[i].get_extension().to_lower(): return ""
				if old[i].to_utf8_buffer().size()==old[i].length() and old[i]!=parts[i]: return ""
			return name
	var utf8:=raw.get_string_from_utf8()
	return utf8 if raw==utf8.to_utf8_buffer() else ""

func open(file:String, src:FileAccess, task, diagnostics, file_limit:=MAX_FILES) -> bool:
	path=file
	job=task
	report=diagnostics
	var length := src.get_length()
	stream_budget=maxi(job.budget*4,mini(length,16*1024*1048576)*8)
	var begin := maxi(0,length-65557)
	src.seek(begin)
	var tail := src.get_buffer(length-begin)
	var end := tail.size()-22
	while end>=0 and (tail.decode_u32(end)!=0x06054b50 or end+22+tail.decode_u16(end+20)!=tail.size()):
		end-=1
	if end<0: return report.fail("Не найден конец ZIP. Проверьте загрузку.")
	if tail.decode_u32(end+4)!=0 or tail.decode_u16(end+8)!=tail.decode_u16(end+10):
		return report.fail("Многотомные ZIP не поддерживаются.")
	var count := tail.decode_u16(end+10)
	var size := tail.decode_u32(end+12)
	var offset := tail.decode_u32(end+16)
	var limit := begin+end
	if limit>=20:
		src.seek(limit-20)
		if src.get_32()==0x07064b50:
			if src.get_32()!=0: return report.fail("Многотомный ZIP64.")
			var index := src.get_64()
			if src.get_32()!=1 or index<0 or index>limit-76: return report.fail("Повреждён указатель ZIP64.")
			src.seek(index)
			var z64 := src.get_buffer(56)
			if z64.size()!=56 or z64.decode_u32(0)!=0x06064b50 or z64.decode_u64(4)!=limit-index-32 or z64.decode_u64(16)!=0 or z64.decode_u64(24)!=z64.decode_u64(32):
				return report.fail("Повреждён каталог ZIP64.")
			count=z64.decode_u64(32)
			size=z64.decode_u64(40)
			offset=z64.decode_u64(48)
			limit=index
	if count>file_limit and file_limit<MAX_FILES:
		return report.fail("Превышен общий лимит записей вложенных ZIP.")
	if count<1 or count>MAX_FILES or size<46*count or size>32*1048576 or offset<0 or offset!=limit-size:
		return report.fail("Повреждён или слишком велик каталог ZIP (до 32 768 записей).")
	# Reserve room for per-file dictionaries, ranges and two UTF-32 keys
	# (original and normalized). Extra fields/comments are never retained.
	var index_bytes := count*2048+mini(size-count*46,count*768)*8
	if not job.headroom(index_bytes): return report.fail("Недостаточно свободной ОЗУ для каталога ZIP.")
	src.seek(offset)
	var seen := {}
	var aliases:={}
	var regions := []
	for i in count:
		if job.cancelled(): return report.fail("Импорт отменён.")
		var h := src.get_buffer(46)
		if h.size()!=46 or h.decode_u32(0)!=0x02014b50: return report.fail("Некорректная запись ZIP.")
		var flags := h.decode_u16(8)
		var method := h.decode_u16(10)
		var kind := (h.decode_u32(38)>>16)&0xf000
		if flags&0x2061 or method not in [0,8] or h.decode_u16(34)!=0:
			return report.fail("Нужен незашифрованный ZIP Store или Deflate.")
		if kind not in [0,0x8000,0x4000]: return report.fail("Ссылки и специальные файлы в ZIP запрещены.")
		var n := h.decode_u16(28)
		var extra_len := h.decode_u16(30)
		var next := src.get_position()+n+extra_len+h.decode_u16(32)
		if n<1 or n>1024 or next>limit: return report.fail("Повреждён путь в ZIP.")
		var raw := src.get_buffer(n)
		var extra:=src.get_buffer(extra_len)
		var name:=entry_name(raw,extra,flags)
		var key := name.trim_suffix("/").to_lower()
		if raw.size()!=n or extra.size()!=extra_len or not safe_name(name) or seen.has(key):
			return report.fail("Небезопасный путь, кодировка или дубликат в ZIP · "+name.left(100))
		seen[key]=true
		if not flags&0x800:
			var alias:=raw.get_string_from_ascii().trim_suffix("/").to_lower()
			if aliases.has(alias): return report.fail("Дубликат исходного имени ZIP · "+name.left(100))
			aliases[alias]=true
		var extension:=key.get_extension()
		if not name.ends_with("/"):
			if extension in BLOCKED:
				return report.fail("В архиве найден исполняемый файл или пакет · "+name.left(100))
			if extension in SCRIPTS:
				report.warn("Скрипты мода не загружаются и не выполняются.")
		var vals := [h.decode_u32(24),h.decode_u32(20),h.decode_u32(42)]
		if U32 in vals and not extend_sizes(extra,vals):
			return report.fail("Некорректные размеры ZIP64 · "+name)
		var expanded:int=vals[0]
		var packed:int=vals[1]
		var pos:int=vals[2]
		if pos<0 or pos>offset-30-n or packed<0 or packed>offset-pos or expanded<0 or expanded>128*1024*1048576 or (method==0 and expanded!=packed):
			return report.fail("Размеры файла выходят за границы ZIP · "+name)
		src.seek(pos)
		var local := src.get_buffer(30)
		if local.size()!=30 or local.decode_u32(0)!=0x04034b50 or local.decode_u16(6)!=flags or local.decode_u16(8)!=method or local.decode_u16(26)!=n or src.get_buffer(n)!=raw:
			return report.fail("Заголовки ZIP не совпадают · "+name)
		var local_len:=local.decode_u16(28)
		var start := pos+30+n+local_len
		if name.to_utf8_buffer()!=raw:
			# Require both headers to agree on a non-UTF8 alias. Read at most
			# one bounded extra field, and restore the cursor for ZIP64 sizes.
			if local_len>4096 or start>offset-packed or unicode_path(raw,src.get_buffer(local_len))!=name:
				return report.fail("Заголовки Unicode ZIP не совпадают · "+name)
			src.seek(pos+30+n)
		if start>offset-packed: return report.fail("Неполный файл ZIP · "+name)
		# Bit 3 permits placeholders until the data descriptor. Otherwise
		# 0xffffffff refers to a ZIP64 field, never an unchecked wildcard.
		var sizes := [local.decode_u32(22),local.decode_u32(18)]
		var stop := start+packed
		if flags&8:
			# A writer may have reserved ZIP64 locally even for a small file.
			var wide := U32 in sizes or h.decode_u32(20)==U32 or h.decode_u32(24)==U32
			src.seek(stop)
			var descriptor := src.get_buffer(mini(offset-stop,24 if wide else 16))
			var length_dd := descriptor_size(descriptor,wide,h.decode_u32(16),packed,expanded)
			if not length_dd: return report.fail("Нет дескриптора ZIP или не совпадают CRC и размеры · "+name)
			stop+=length_dd
		else:
			if U32 in sizes and not extend_sizes(src.get_buffer(local.decode_u16(28)),sizes):
				return report.fail("Повреждены размеры локального заголовка ZIP64 · "+name)
			if local.decode_u32(14)!=h.decode_u32(16) or sizes[0]!=expanded or sizes[1]!=packed:
				return report.fail("Разные размеры или CRC в ZIP · "+name)
		regions.append([pos,stop])
		entries[name]={"start":start,"bytes":packed,"size":expanded,"method":method,"crc":h.decode_u32(16)}
		names.append(name)
		src.seek(next)
	if src.get_position()!=limit: return report.fail("Неверная граница каталога ZIP.")
	regions.sort_custom(func(a,b): return a[0]<b[0])
	var last := 0
	for region in regions:
		if region[0]<last: return report.fail("Записи ZIP пересекаются.")
		last=region[1]
	return true

static func descriptor_size(data:PackedByteArray,wide:bool,crc:int,packed:int,expanded:int) -> int:
	# The optional signature can itself be the CRC. Compare the entire
	# record in either layout before counting it as part of this entry.
	var size := 20 if wide else 12
	for pos in [0,4]:
		if data.size()<pos+size: return 0
		if pos and data.decode_u32(0)!=0x08074b50: return 0
		if data.decode_u32(pos)!=crc: continue
		if wide:
			if data.decode_u64(pos+4)!=packed or data.decode_u64(pos+12)!=expanded: continue
		elif data.decode_u32(pos+4)!=packed or data.decode_u32(pos+8)!=expanded: continue
		return pos+size
	return 0

static func extend_sizes(extra:PackedByteArray, values:Array) -> bool:
	var p := 0
	while p+4<=extra.size():
		var tag := extra.decode_u16(p)
		var end := p+4+extra.decode_u16(p+2)
		if end>extra.size(): return false
		p+=4
		if tag==1:
			for i in values.size():
				if values[i]!=U32: continue
				if p+8>end: return false
				values[i]=extra.decode_u64(p)
				p+=8
			return true
		p=end
	return false

func read(name:String, cap:int, sink:FileAccess=null, digest:HashingContext=null) -> PackedByteArray:
	var empty := PackedByteArray()
	if not entries.has(name) or name.get_extension().to_lower() in SCRIPTS: return empty
	var entry:Dictionary=entries[name]
	# A stream can consume lots of input with very little output. Charge
	# the larger value before reading, even if the decoder later fails.
	var work := maxi(entry.bytes,entry.size)
	# A uniform texture may be extremely compressible. Bound actual output, not
	# ratios. The consumer, the per-file allowance and the session all have limits.
	if sink:
		# A large stored mesh can pass through a small buffer. Limit disk writes
		# by free space and bound the work of compressed data separately.
		var dir:=DirAccess.open(sink.get_path().get_base_dir())
		var allowance:=maxi(job.budget*4,mini(entry.bytes,16*1024*1048576)*8)
		if entry.size>cap or entry.size>allowance or work>stream_budget-streamed_total:
			report.fail("Превышен бюджет потоковой распаковки · "+name)
			return empty
		if not dir or not job.fits_disk(dir.get_space_left(),entry.size):
			report.fail("Не хватает места для распаковки · "+name)
			return empty
		streamed_total+=work
	else:
		var ceiling:=mini(cap,job.budget)
		if entry.size>ceiling:
			report.fail("Размер %.1f МиБ превышает доступные %.1f МиБ · %s" % [entry.size/1048576.0,ceiling/1048576.0,name])
			return empty
		if entry.size>8388608 and not job.headroom(entry.size*2):
			report.fail("Недостаточно свободной ОЗУ · "+name)
			return empty
		if entry.bytes>job.budget*2 or work>job.budget*4-expanded_total:
			report.fail("Суммарный объём извлекаемых ресурсов превышает бюджет · "+name)
			return empty
		expanded_total+=work
	var f := FileAccess.open(path,FileAccess.READ)
	if not f:
		report.fail("Архив недоступен.")
		return empty
	f.seek(entry.start)
	# ZIP contains raw deflate. Wrap it in a gzip header and the directory's
	# CRC32/ISIZE so zlib checks the stream without a second full-size copy.
	var stream := StreamPeerGZIP.new()
	if stream.start_decompression(false,256*1024)!=OK or stream.put_data(PackedByteArray([31,139,8,0,0,0,0,0,0,255]))!=OK:
		report.fail("Не удалось запустить распаковку.")
		return empty
	var out := PackedByteArray()
	var written:=0
	var remaining:int=entry.bytes
	while true:
		if job.cancelled():
			report.fail("Импорт отменён.")
			return empty
		var n := mini(CHUNK,remaining)
		var input := f.get_buffer(n) if n>0 else PackedByteArray()
		if input.size()!=n:
			report.fail("Обрыв записи · "+name)
			return empty
		remaining-=n
		if entry.method==0:
			# Stored files become raw DEFLATE blocks so they get the same CRC check.
			var header := PackedByteArray([int(remaining==0),0,0,0,0])
			header.encode_u16(1,n)
			header.encode_u16(3,n^65535)
			header.append_array(input)
			input=header
		if remaining==0:
			var trailer := PackedByteArray()
			trailer.resize(9)
			trailer.encode_u32(0,entry.crc)
			trailer.encode_u32(4,entry.size&U32)
			input.append_array(trailer) # Last byte must remain unread at stream end.
		var used := 0
		while used<input.size():
			var ret := stream.put_partial_data(input.slice(used))
			var avail := stream.get_available_bytes()
			if ret[0]!=OK or (not ret[1] and not avail) or avail>entry.size-written:
				report.fail("Повреждены данные, CRC или размер · "+name)
				return empty
			used+=ret[1]
			if avail:
				var decoded:=stream.get_data(avail)
				if decoded[0]!=OK or decoded[1].size()!=avail:
					report.fail("Распаковка прервана · "+name)
					return empty
				written+=avail
				if sink:
					if not sink.store_buffer(decoded[1]) or (digest and digest.update(decoded[1])!=OK):
						report.fail("Не удалось записать временную модель.")
						return empty
					if written/(8*1048576)!=(written-avail)/(8*1048576):
						var dir:=DirAccess.open(sink.get_path().get_base_dir())
						if not dir or not job.fits_disk(dir.get_space_left(),entry.size-written):
							report.fail("Недостаточно места для распаковки модели.")
							return empty
						job.step("Распаковка рельефа" if name.to_lower().ends_with(".ter") else "Распаковка "+name.get_extension().to_upper(),50+int(10*written/maxi(1,entry.size)))
				else: out.append_array(decoded[1])
				if out.size()>=12 and out.size()-avail<12 and name.get_extension().to_lower()=="glb":
					if out.decode_u32(0)!=0x46546c67 or out.decode_u32(4)!=2 or out.decode_u32(8)!=entry.size:
						report.fail("Неверная сигнатура, версия или длина GLB в ZIP · "+name)
						return empty
			if remaining==0 and used==input.size()-1 and written==entry.size: return out
			if job.cancelled():
				report.fail("Импорт отменён.")
				return empty
		if remaining==0:
			report.fail("Незавершённый поток ZIP · "+name)
			return empty
	return empty

# Untrusted scheduling hint only. The mesh loader still uses read() with full
# CRC, byte and work checks. Never expose a general partial extraction API.
func cdae_hint(name:String) -> PackedByteArray:
	var empty:=PackedByteArray()
	if name.get_extension().to_lower()!="cdae" or not entries.has(name) or job.cancelled(): return empty
	var entry:Dictionary=entries[name]
	var size:=mini(4096,entry.size)
	if size<16 or expanded_total+size>job.budget*4: return empty
	expanded_total+=size
	var file:=FileAccess.open(path,FileAccess.READ)
	if not file: return empty
	file.seek(entry.start)
	var data:=file.get_buffer(mini(4096,entry.bytes))
	if entry.method==0: return data
	var decoder:=StreamPeerGZIP.new()
	if decoder.start_decompression(false,8192)!=OK or decoder.put_data(PackedByteArray([31,139,8,0,0,0,0,0,0,255]))!=OK: return empty
	var result:=decoder.put_partial_data(data)
	if result[0]!=OK: return empty
	var length:=mini(size,decoder.get_available_bytes())
	if length<16: return empty
	var out:=decoder.get_data(length)
	return out[1] if out[0]==OK else empty
