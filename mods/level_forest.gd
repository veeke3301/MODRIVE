extends RefCounted
## BeamNG Forest4 stores one NDJSON file per managed item type. Retain the
## transform and an integer link, never an object graph per plant. Unavailable
## stock types stay unavailable: this reader only uses the selected package.
const ModelFile=preload("res://mods/model_file.gd")
const Pages=preload("res://mods/terrain_pages.gd")
const CHUNK:=64*1024
const BATCH:=4096
const GROUP_BYTES:=BATCH*40+1024
const MAX_TYPES:=8192
const MAX_BYTES:=256*1048576

# Two Vector4s (position+scale, rotation quaternion) and one packed link
# (type index in the high word, next record in this cell in the low word).
# Fixed-size blocks avoid copying the entire forest when capacity grows.
class Block:
	var frames:=PackedVector4Array()
	var links:=PackedInt64Array()
	func allocate() -> bool:
		return frames.resize(BATCH*2)==OK and links.resize(BATCH)==OK

var enabled:=false
var types:={}
var shapes:Array[Dictionary]=[]
var heads:=PackedInt32Array()
var blocks:Array[Block]=[]
var side:=0
var count:=0
var unavailable:=0
var invalid:=0
var outside:=0
var bytes_left:=0
var full:=false

func define(level,record:Dictionary,source:String,key:="") -> void:
	if shapes.size()>=MAX_TYPES or types.size()>=MAX_TYPES*3: return
	var shape=record.get("shapeFile")
	if not shape is String or not shape: return
	var file:String=level.resolve_shape(shape,source.get_base_dir())
	var index:=-1
	if file:
		index=shapes.size()
		# Without an explicit request only authored collision meshes are
		# physical. Foliage cards must not become solid walls.
		var mode:="dedicated"
		if record.has("collidable"): mode="collision mesh" if level.enabled(record.collidable) else "none"
		if mode!="none" and record.get("collisionType") is String: mode=record.collisionType.to_lower().left(64)
		shapes.append({"file":file,"mode":mode})
	for alias in [key,record.get("internalName"),record.get("name")]:
		if alias is String and alias and alias.length()<=256: types[alias.to_lower()]=index

func read(level) -> bool:
	if not enabled: return true
	var pack=level.pack
	var config:String=level.resolve("art/forest/managedItemData.json")
	if config and pack.byte_size(config)<=mini(4*1048576,pack.job.budget/8):
		var entries:Dictionary=level.parse(level.read_text(config))
		for key in entries:
			if pack.job.cancelled() or pack.report.error: return false
			var rec=entries[key]
			if rec is Dictionary and str(rec.get("class","TSForestItemData")).to_lower()=="tsforestitemdata":
				define(level,rec,config,key)
	if not types:
		pack.report.omitted("Forest · нет доступных описаний TSForestItemData.")
		return true
	var sources:Array[String]=[]
	for name in pack.names:
		var low:String=name.to_lower()
		if not low.begins_with(level.folder+"forest/") or not low.ends_with(".forest4.json"): continue
		var stem:=low.get_file().trim_suffix(".forest4.json")
		if not shapes or (types.has(stem) and types[stem]<0):
			unavailable+=1
			continue
		sources.append(name)
	if unavailable: pack.report.omitted("Forest · нет локальных моделей для %d типов."%unavailable)
	if not sources:
		if not unavailable: pack.report.omitted("Forest · нет размещений forest4.json.")
		return true
	side=ceili(float(level.side-1)/Pages.CELLS)
	bytes_left=mini(MAX_BYTES,pack.job.budget/3)-side*side*4
	if bytes_left<GROUP_BYTES or not pack.job.headroom(side*side*4+GROUP_BYTES) or heads.resize(side*side)!=OK:
		pack.report.omitted("Forest · мало памяти для индекса участков.")
		return true
	# Match TerrainPages.cell_key exactly. No file is opened for this grid.
	var grid:=Pages.new()
	grid.size=level.side
	grid.step=level.step
	grid.offset=level.offset
	for i in sources.size():
		if pack.job.cancelled() or pack.report.error: return false
		pack.job.step("Лес · %d / %d"%[i+1,sources.size()],62+int(i*18/sources.size()))
		var name:=sources[i]
		var size:int=pack.byte_size(name)
		if size<=0: continue
		var source:ModelFile
		if size>CHUNK:
			source=ModelFile.new()
			if not source.open(pack,name):
				source.close()
				return false
		read_lines(level,grid,name,size,source)
		if source: source.close()
		if full:
			pack.report.omitted("Forest · исчерпан бюджет памяти после %d размещений."%count)
			break
	if invalid: pack.report.omitted("Forest · пропущено некорректных записей: %d."%invalid)
	if outside: pack.report.omitted("Forest · за пределами рельефа: %d."%outside)
	types.clear()
	return not pack.report.error and not pack.job.cancelled()

func read_lines(level,grid:Pages,name:String,size:int,source:ModelFile) -> void:
	var pack=level.pack
	var stem:=name.to_lower().get_file().trim_suffix(".forest4.json")
	var offset:=0
	var pending:=PackedByteArray()
	var json:=JSON.new()
	while offset<size:
		if pack.job.cancelled() or pack.report.error: return
		var end:=mini(offset+CHUNK,size)
		var block:PackedByteArray=source.slice(offset,end) if source else pack.bytes(name)
		if not block or pack.report.error: return
		offset=end
		if pending:
			pending.append_array(block)
			block=pending
			pending=PackedByteArray()
		# Decode only complete rows to keep split UTF-8 sequences intact.
		if end<size:
			var last:=block.rfind(10)
			if last<0:
				if block.size()>CHUNK:
					invalid+=1
					return
				pending=block
				continue
			pending=block.slice(last+1)
			block=block.slice(0,last)
		var lines:=block.get_string_from_utf8().trim_prefix("\ufeff").split("\n",false)
		for i in lines.size():
			if i%256==0 and pack.job.cancelled(): return
			if lines[i].length()>CHUNK or json.parse(lines[i])!=OK or not json.data is Dictionary:
				invalid+=1
				continue
			var item:Dictionary=json.data
			var kind=item.get("type",stem)
			if not kind is String or kind.length()>256:
				invalid+=1
				continue
			var id:int=types.get(kind.to_lower(),-1)
			if id<0:
				invalid+=1
				continue
			var pos=item.get("pos",item.get("position"))
			var scale:float=level.positive(item.get("scale",1.0),0,256)
			if scale<.0001 or not level.vector_ok(pos):
				invalid+=1
				continue
			var origin:Vector3=level.xyz(pos)
			var key:=grid.cell_key(origin)
			if not grid.inside(key):
				outside+=1
				continue
			var matrix=item.get("rotationMatrix")
			if matrix!=null and (not matrix is Array or matrix.size()!=9):
				invalid+=1
				continue
			var basis:Basis=level.rotation(matrix)
			if not basis.is_finite():
				invalid+=1
				continue
			var index:=count%BATCH
			if not index:
				var next:=Block.new()
				if bytes_left<GROUP_BYTES or not pack.job.headroom(GROUP_BYTES) or not next.allocate():
					full=true
					return
				blocks.append(next)
				bytes_left-=GROUP_BYTES
			var entry:Block=blocks[-1]
			var cell:=key.y*side+key.x
			var q:=basis.get_rotation_quaternion()
			entry.frames[2*index]=Vector4(origin.x,origin.y,origin.z,scale)
			entry.frames[2*index+1]=Vector4(q.x,q.y,q.z,q.w)
			entry.links[index]=(id<<32)|heads[cell]
			count+=1
			heads[cell]=count

# Temporary batches for the requested page only. The caller creates one
# MultiMesh per shared mesh rather than a MeshInstance3D for each plant.
func instances(key:Vector2i,job,report) -> Dictionary:
	var groups:={}
	if not count or key.x<0 or key.y<0 or key.x>=side or key.y>=side: return groups
	var ptr:=heads[key.y*side+key.x]
	var left:=mini(65536,job.budget/8192)
	while ptr:
		if left<=0:
			report.warn("Forest · превышена плотность объектов на участке "+str(key))
			break
		if left%256==0 and job.cancelled(): return {}
		left-=1
		var entry:=blocks[(ptr-1)/BATCH]
		var index:=(ptr-1)%BATCH
		var pos:=entry.frames[2*index]
		var rot:=entry.frames[2*index+1]
		var link:=entry.links[index]
		var id:=link>>32
		ptr=link&0xffffffff
		if not groups.has(id): groups[id]=[]
		var basis:=Basis(Quaternion(rot.x,rot.y,rot.z,rot.w)).scaled(Vector3.ONE*pos.w)
		groups[id].append(Transform3D(basis,Vector3(pos.x,pos.y,pos.z)))
	return groups
