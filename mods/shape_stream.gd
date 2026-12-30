extends RefCounted
## Restricted MessagePack reader for TSShape v31. No extension/object decoding.
## Header metadata is bounded separately. Binary vectors stay as typed buffers.
var data:PackedByteArray
var disk:FileAccess
var length:=0
var base:=-1
var text_bytes:=0
var at:=0
var valid:=true
var scratch:=PackedByteArray()
var tokens:=0

func _init(bytes:PackedByteArray,file:FileAccess=null):
	data=bytes
	disk=file
	length=disk.get_length() if disk else data.size()
	scratch.resize(8)

func block(start:int,size:int) -> PackedByteArray:
	if not valid or start<0 or size<0 or size>length-start:
		valid=false
		return PackedByteArray()
	if size==0: return PackedByteArray()
	if not disk: return data.slice(start,start+size)
	if base>=0 and start>=base and start+size<=base+data.size():
		return data.slice(start-base,start-base+size)
	if disk.get_position()!=start: disk.seek(start)
	var out:=disk.get_buffer(size)
	if out.size()!=size: valid=false
	return out

func unsigned(width:int) -> int:
	if not valid or at>length-width:
		valid=false
		return 0
	var pos:=at
	if disk:
		if base<0 or at<base or at+width>base+data.size():
			data=block(at,mini(16384,length-at))
			base=at
			if not valid: return 0
		pos-=base
	var n:=0
	for i in width: n=(n<<8)|data[pos+i]
	at+=width
	return n

func integer() -> int:
	var tag:=unsigned(1)
	if tag<128: return tag
	if tag>=224: return tag-256
	match tag:
		0xcc: return unsigned(1)
		0xcd: return unsigned(2)
		0xce: return unsigned(4)
		0xd0: return (unsigned(1)^128)-128
		0xd1: return (unsigned(2)^32768)-32768
		0xd2: return (unsigned(4)^0x80000000)-0x80000000
	valid=false
	return 0

func count(limit:int) -> int:
	var n:=integer()
	if n<0 or n>limit:
		valid=false
		return 0
	return n

func number() -> float:
	var tag:=unsigned(1)
	var n:=0.0
	if not valid: return n
	if tag==0xca:
		scratch.encode_u32(0,unsigned(4))
		n=scratch.decode_float(0)
	elif tag==0xcb:
		scratch.encode_u64(0,unsigned(8))
		n=scratch.decode_double(0)
	else:
		at-=1
		n=float(integer())
	if not is_finite(n): valid=false
	return n

func numbers(n:int) -> PackedFloat32Array:
	var tag:=unsigned(1)
	var values:=PackedFloat32Array()
	if tag!=0x90+n: valid=false
	for i in n:
		var v:=number()
		if absf(v)>1000000: valid=false
		values.append(v)
	return values

func string() -> String:
	var tag:=unsigned(1)
	var n:=0
	if tag>=0xa0 and tag<0xc0: n=tag-0xa0
	elif tag>=0xd9 and tag<=0xdb: n=unsigned(1<<(tag-0xd9))
	else: valid=false
	if not valid or n>4096 or n>length-at:
		valid=false
		return ""
	var raw:=block(at,n)
	text_bytes+=n
	at+=n
	var value:=raw.get_string_from_utf8()
	if value.to_utf8_buffer()!=raw: valid=false
	return value

func metadata(depth:=0) -> Variant:
	tokens+=1
	if depth>4 or tokens>8192 or not valid:
		valid=false
		return null
	var tag:=unsigned(1)
	if tag in [0xc2,0xc3]: return tag==0xc3
	if tag==0xc0: return null
	if (tag>=0x80 and tag<0x90) or tag==0xde:
		var size:=unsigned(2) if tag==0xde else tag-0x80
		var fields:={}
		if size>64: valid=false
		for i in size:
			if not valid: break
			var key:=string()
			if fields.has(key): valid=false
			fields[key]=metadata(depth+1)
		return fields
	if (tag>=0x90 and tag<0xa0) or tag==0xdc:
		var size:=unsigned(2) if tag==0xdc else tag-0x90
		for i in size:
			if not valid: break
			metadata(depth+1)
		return null
	if not valid: return null
	at-=1
	if (tag>=0xa0 and tag<0xc0) or tag in [0xd9,0xda,0xdb]: return string()
	return integer()

# Validate count, stride, MessagePack byte count and file bounds for all
# vectors. Retain offsets only until the active configuration chooses a mesh.
func span(stride:int,limit:int) -> Vector2i:
	var size:=count(limit)*stride
	if integer()!=stride: valid=false
	var tag:=unsigned(1)
	if tag<0xc4 or tag>0xc6 or unsigned(1<<(tag-0xc4))!=size or size>length-at:
		valid=false
	if not valid: return Vector2i.ZERO
	at+=size
	return Vector2i(at-size,size)

func vector(stride:int,limit:int,keep:=true) -> PackedByteArray:
	var bounds:=span(stride,limit)
	return block(bounds.x,bounds.y) if keep else PackedByteArray()
