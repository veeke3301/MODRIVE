extends RefCounted
## Only named engine loops or a documented engine event inside this ZIP.
const LIMIT := 8 * 1048576

func attach(car:Node3D, pack) -> void:
	var bank:=false
	var blends:Array[String]=[]
	for path in pack.names:
		var key:String=path.get_file().to_lower()
		if key.ends_with(".bank"): bank=true
		if key.ends_with(".sfxblend2d.json"): blends.append(path)
		if key.ends_with(".acd"): pack.report.warn("Данные ACD пропущены.")
		if key.get_basename() not in ["engine","engine_loop","engine_idle"] or key.get_extension() not in ["wav","ogg"]: continue
		if pack.byte_size(path)>LIMIT:
			pack.report.warn("Слишком большой звуковой цикл · "+path)
			continue
		var bytes:PackedByteArray=pack.bytes(path,LIMIT)
		var clip:AudioStream
		if key.ends_with(".wav"): clip=pcm(bytes)
		elif bytes.size()>64 and bytes.slice(0,4).get_string_from_ascii()=="OggS":
			var sound:=AudioStreamOggVorbis.load_from_buffer(bytes)
			if sound and sound.get_length()>0 and sound.get_length()<=120:
				sound.loop=true
				clip=sound
		if clip:
			car.set_meta("engine_loop",clip)
			return
		pack.report.warn("Не читается звук двигателя · "+path)
	if blends.size()==1:
		var clip:=idle_sample(pack,blends[0])
		if clip:
			car.set_meta("engine_loop",clip)
			pack.report.warn("sfxBlend2D · используется один цикл двигателя на малых оборотах. Сведение по нагрузке недоступно.")
			return
	if blends: pack.report.warn("Нет однозначного совместимого цикла двигателя sfxBlend2D.")
	if bank: pack.report.warn("Звук FMOD BANK недоступен. Двигатель без звука.")

# Pick one sample from the first (unloaded) bank, without loading the bank.
# A reference must resolve to an exact archive member, never a local file.
func idle_sample(pack, path:String) -> AudioStreamWAV:
	const MAX_JSON=262144
	if pack.byte_size(path)>MAX_JSON: return null
	var parse:=JSON.new()
	if parse.parse(pack.bytes(path,MAX_JSON).get_string_from_utf8().trim_prefix("\ufeff"))!=OK: return null
	var cfg=parse.data
	if not cfg is Dictionary or not cfg.get("eventName") is String: return null
	if not cfg.eventName.to_lower().begins_with("event:>engine>"): return null
	var bank=cfg.get("samples")
	if not bank is Array or not bank or not bank[0] is Array or bank[0].size()>256: return null
	var best:=INF
	var chosen:=""
	for row in bank[0]:
		if not row is Array or row.size()<2 or not row[0] is String: continue
		var rpm=row[1]
		if not (rpm is int or rpm is float) or not is_finite(rpm) or rpm<250 or rpm>2500 or rpm>=best: continue
		var key:String=row[0].to_lower().replace("\\","/").trim_prefix("/")
		if not key.begins_with("art/sound/engine/") or not key.ends_with(".wav") or ":" in key or ".." in key.split("/"): continue
		var entry:String=pack.lookup.get(key,"")
		if entry and pack.byte_size(entry)<=LIMIT:
			chosen=entry
			best=rpm
	if not chosen: return null
	return pcm(pack.bytes(chosen,LIMIT))

func pcm(bytes:PackedByteArray) -> AudioStreamWAV:
	if bytes.size()<44 or bytes.decode_u32(0)!=0x46464952 or bytes.decode_u32(8)!=0x45564157: return null
	var p:=12
	var channels:=0
	var rate:=0
	var width:=0
	while p+8<=bytes.size():
		var length:=bytes.decode_u32(p+4)
		var tag:=bytes.decode_u32(p)
		p+=8
		if p+length>bytes.size(): return null
		if tag==0x20746d66:
			if length<16 or width: return null
			var codec:=bytes.decode_u16(p)
			var bits:=bytes.decode_u16(p+14)
			if codec==1 and bits==16: width=2
			elif codec==3 and bits==32: width=4
			else: return null
			channels=bytes.decode_u16(p+2)
			rate=bytes.decode_u32(p+4)
			if channels not in [1,2] or rate<8000 or rate>96000: return null
			if bytes.decode_u16(p+12)!=channels*width: return null
		if tag==0x61746164 and rate and length>=channels*width and length%(width*channels)==0:
			var frames:=length/(channels*width)
			if frames>rate*120: return null
			var sound:=AudioStreamWAV.new()
			sound.format=AudioStreamWAV.FORMAT_16_BITS
			sound.mix_rate=rate
			sound.stereo=channels==2
			if width==2:
				sound.data=bytes.slice(p,p+length)
			else:
				var samples:=PackedByteArray()
				samples.resize(length/2)
				for i in length/4:
					var v:=bytes.decode_float(p+i*4)
					if not is_finite(v): return null
					samples.encode_s16(i*2,roundi(clampf(v,-1.0,1.0)*32767.0))
				sound.data=samples
			sound.loop_mode=AudioStreamWAV.LOOP_FORWARD
			sound.loop_end=frames
			return sound
		p+=length+length%2
	return null
