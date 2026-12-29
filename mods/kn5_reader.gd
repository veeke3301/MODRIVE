extends RefCounted
## Static geometry and embedded images from ordinary, unprotected KN5 v5/v6.
const Disk=preload("res://mods/model_file.gd")
var data
var at:=0
var bad:=false
var pack
var report
var builder
var images:={}
var materials:=[]
var nodes:=0
var file:=""

func take(count:int) -> int:
	if bad or count<0 or at>data.size()-count:
		bad=true
		return -1
	var old:=at
	at+=count
	return old

func u32(max_value:=0xffffffff) -> int:
	var pos:=take(4)
	if pos<0: return 0
	var n:int=data.decode_u32(pos)
	if n>max_value:
		bad=true
		return 0
	return n

func flag() -> bool:
	var pos:=take(1)
	return pos>=0 and (data.flag(pos) if data is RefCounted else data[pos]!=0)

func string() -> String:
	var n:=u32(2048)
	var p:=take(n)
	if p<0: return ""
	return data.slice(p,p+n).get_string_from_utf8()

func vector(p:int) -> Vector3:
	return Vector3(data.decode_float(p),data.decode_float(p+4),data.decode_float(p+8))

func read(source, output) -> bool:
	pack=source
	report=source.report
	builder=output
	file=pack.models[0]
	if Disk.needed(pack,file):
		var disk:=Disk.new()
		data=disk
		var ok:=disk.open(pack,file) and parse_model()
		disk.close()
		return ok and not report.error
	data=pack.bytes(file)
	return parse_model()

func parse_model() -> bool:
	if data.size()<14 or data.slice(0,6).get_string_from_ascii()!="sc6969":
		return report.fail("Не найдена открытая сигнатура KN5 · "+file)
	at=6
	var version:=u32()
	if version not in [5,6] or (version==6 and u32()!=0):
		return report.fail("Недоступная или неподдерживаемая версия KN5 · "+file)
	for i in u32(4096):
		var active:=u32()
		var key:=string().to_lower()
		var length:=u32(data.size())
		var pos:=take(length)
		if bad: return report.fail("Повреждена таблица текстур KN5 · "+file)
		if active and length:
			if length<=pack.job.budget: images[key]=[pos,pos+length]
			else: report.warn("Для встроенной текстуры KN5 не хватает памяти · "+key.left(96))
	for i in u32(2048):
		var m:={"name":string(),"shader":string(),"alpha":flag(),"cut":flag(),"maps":{}}
		take(4) # depth mode
		for j in u32(256):
			var key:=string().to_lower()
			var p:=take(40)
			if bad: break
			var value:float=data.decode_float(p)
			if not is_finite(value): continue
			if key=="kspecularexp" or key=="ksspecularexp":
				m["rough"]=clampf(sqrt(2.0/(maxf(value,0.0)+2.0)),0.06,1)
			if key=="fresnelmaxlevel": m["metal"]=clampf(value,0,1)
		for j in u32(128):
			var slot:=string().to_lower()
			take(4)
			var key:=string().to_lower()
			if slot in ["txdiffuse","txnormal"]: m.maps["diffuse" if slot=="txdiffuse" else "normal"]=key
		if bad: return report.fail("Повреждён материал KN5 · "+file)
		materials.append(m)
	if bad or not materials: return report.fail("Не удалось прочитать материалы KN5 · "+file)
	pack.job.step("KN5 · детали и текстуры",60)
	# KN5 +X points left and +Z forward. Keep both sides and DRIVEREYES aligned.
	var frame:=Transform3D(Basis.FLIP_X*Basis.FLIP_Z,Vector3.ZERO)
	if not node(frame,true,0) or bad:
		return report.fail("Нарушена структура KN5 около байта %d · %s" % [at,file])
	if at<data.size(): report.warn("Дополнительные данные после дерева KN5 пропущены.")
	return true

func resolve(m:Dictionary) -> Dictionary:
	for slot in m.maps:
		var key:String=m.maps[slot]
		var entry:String=pack.corsa.texture(pack,key,images.has(key))
		if entry and pack.byte_size(entry)<=pack.job.budget:
			var external:="zip:"+entry
			if not builder.textures.has(external): builder.image(external,pack.bytes(entry))
			if builder.textures[external]>=0:
				m[slot]=builder.textures[external]
				if pack.corsa.skin and entry.to_lower().begins_with(pack.corsa.skin):
					report.warn("Окраска из ZIP · "+pack.corsa.skin)
				continue
		var embedded:="kn5:"+key
		if images.has(key):
			var span:Array=images[key]
			if not builder.textures.has(embedded): builder.image(embedded,data.slice(span[0],span[1]))
			m[slot]=builder.textures[embedded]
		else: report.warn("Нет текстуры KN5 · "+key)
	m.maps.clear()
	return m

func node(parent:Transform3D, enabled:bool, depth:int, group:="") -> bool:
	nodes+=1
	if depth>64 or nodes>16384 or bad or pack.job.cancelled(): return false
	var kind:=u32(3)
	var label:=string()
	var children:=u32(16384)
	var active:=flag()
	var pose:=parent
	var visible:=enabled and active
	if bad or not kind: return false
	if kind==1:
		if label.to_lower().begins_with("wheel_") or "cockpit" in label.to_lower() or "interior" in label.to_lower(): group=label.left(40)
		var p:=take(64)
		if bad: return false
		pose=parent*Transform3D(Basis(vector(p),vector(p+16),vector(p+32)),vector(p+48))
		if not pose.is_finite(): return false
	elif not mesh(parent,visible,kind,group+"_"+label if group else label): return false
	for i in children:
		if not node(pose,visible,depth+1,group): return false
	return true

func mesh(pose:Transform3D, enabled:bool, kind:int, label:String) -> bool:
	take(1) # casts shadows
	var shown:=flag()
	var transparent:=flag()
	var stride:=44
	if kind==3:
		stride=76
		for i in u32(1024):
			string()
			take(64)
		report.warn("Скелет KN5 показан в исходной позе.")
	var count:=u32(1000000)
	var base:=take(count*stride)
	var n:=u32(6000000)
	var start:=take(n*2)
	var material:=u32()
	take(4) # layer
	var lod:=take(8)
	var renderable:=true
	if kind==2:
		take(16) # bounding sphere
		renderable=flag()
	if bad or n%3 or material>=materials.size(): return false
	if not enabled or not shown or not renderable or not n or data.decode_float(lod)>0.01: return true
	if absf(pose.basis.determinant())<0.0000001: return report.fail("Вырожденная матрица KN5 · "+label)
	if count*32+n*4>pack.job.budget: return report.fail("Недостаточно памяти для сетки KN5 · "+label)
	var normal_matrix:=pose.basis.inverse().transposed()
	var pos:=PackedVector3Array()
	var normal:=PackedVector3Array()
	var uv:=PackedVector2Array()
	var idx:=PackedInt32Array()
	pos.resize(count)
	normal.resize(count)
	uv.resize(count)
	idx.resize(n)
	for i in count:
		if i%4096==0 and pack.job.cancelled(): return false
		var p:=base+i*stride
		pos[i]=pose*vector(p)
		normal[i]=(normal_matrix*vector(p+12)).normalized()
		uv[i]=Vector2(data.decode_float(p+24),data.decode_float(p+28))
	for i in n:
		idx[i]=data.decode_u16(start+i*2)
	if pose.basis.determinant()<0:
		for i in range(0,n,3):
			var first:=idx[i]
			idx[i]=idx[i+2]
			idx[i+2]=first
	var mat:=resolve(materials[material]).duplicate()
	if transparent: mat["alpha"]=true
	return builder.surface(label,pos,normal,uv,idx,mat)
