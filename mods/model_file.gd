extends RefCounted
## Random access to an immutable model, including an entry streamed from ZIP.
## Temporary files use private, generated names and are never archive paths.
const MiB:=1048576
var stream:FileAccess
var temp:=""
var pack
var length:=0
var page:=PackedByteArray()
var base:=-1

static func needed(source,path:String) -> bool:
	return source.byte_size(path)>=mini(32*MiB,source.job.budget/2)

func close() -> void:
	if stream: stream.close()
	stream=null
	if temp and FileAccess.file_exists(temp): DirAccess.remove_absolute(temp)

func open(source,path:String) -> bool:
	pack=source
	length=pack.byte_size(path)
	var file:String=pack.path
	if length<=0 or (path.get_extension().to_lower()=="glb" and length>0x7fffffff):
		return pack.report.fail("Неподдерживаемая длина одной модели · "+path)
	if pack.zip:
		var folder:=DirAccess.open(file.get_base_dir())
		if not folder or not pack.job.fits_disk(folder.get_space_left(),length):
			return pack.report.fail("Для временной модели нужно "+String.humanize_size(length)+" и 128 МиБ запаса.")
		temp=file.get_base_dir().path_join(".model-working-"+str(get_instance_id()))
		var out:=FileAccess.open(temp,FileAccess.WRITE)
		if not out: return pack.report.fail("Не удалось создать временную модель.")
		pack.zip.read(pack.origin+path,length,out)
		out.flush()
		var valid:bool=out.get_length()==length and out.get_error()==OK
		out.close()
		if pack.report.error or pack.job.cancelled(): return false
		if not valid: return pack.report.fail("Временная модель записана не полностью.")
		file=temp
	stream=FileAccess.open(file,FileAccess.READ)
	if not stream or stream.get_length()!=length: return pack.report.fail("Не удалось открыть модель с диска.")
	return true

func size() -> int:
	return length

func slice(start:int,end:int) -> PackedByteArray:
	var count:=end-start
	if start<0 or end>length or count<0 or count>pack.job.budget or (count>8*MiB and not pack.job.headroom(count*2)):
		pack.report.fail("Блок модели не помещается в доступную память · "+String.humanize_size(maxi(count,0)))
		return PackedByteArray()
	if stream.get_position()!=start: stream.seek(start)
	var data:=stream.get_buffer(count)
	if data.size()!=count:
		pack.report.fail("Чтение модели прервано.")
		return PackedByteArray()
	return data

# KN5 scalar fields are mostly sequential even in very large meshes.
func locate(pos:int,count:int) -> int:
	if base<0 or pos<base or pos+count>base+page.size():
		base=pos
		page=slice(base,mini(base+262144,length))
	if pos<base or pos+count>base+page.size():
		pack.report.fail("Не удалось прочитать поле модели.")
		return -1
	return pos-base

func decode_u32(pos:int) -> int:
	var p:=locate(pos,4)
	return page.decode_u32(p) if p>=0 else 0

func decode_float(pos:int) -> float:
	var p:=locate(pos,4)
	return page.decode_float(p) if p>=0 else 0.0

func decode_u16(pos:int) -> int:
	var p:=locate(pos,2)
	return page.decode_u16(p) if p>=0 else 0

func flag(pos:int) -> bool:
	var p:=locate(pos,1)
	return p>=0 and page[p]!=0
