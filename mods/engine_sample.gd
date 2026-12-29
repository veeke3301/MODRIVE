extends RefCounted
## Only explicit standalone engine loops, never arbitrary audio from a package.
const LIMIT := 8 * 1048576

func attach(car:Node3D, pack) -> void:
	var bank:=false
	var blend:=false
	for path in pack.names:
		var key:String=path.get_file().to_lower()
		if key.ends_with(".bank"): bank=true
		if key.ends_with(".sfxblend2d.json"): blend=true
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
	if blend: pack.report.warn("Сведение звука sfxBlend2D пока недоступно. Нет отдельного цикла двигателя.")
	if bank: pack.report.warn("Звук FMOD BANK недоступен. Двигатель без звука.")

func pcm(bytes:PackedByteArray) -> AudioStreamWAV:
	if bytes.size()<44 or bytes.decode_u32(0)!=0x46464952 or bytes.decode_u32(8)!=0x45564157: return null
	var p:=12
	var channels:=0
	var rate:=0
	while p+8<=bytes.size():
		var length:=bytes.decode_u32(p+4)
		var tag:=bytes.decode_u32(p)
		p+=8
		if p+length>bytes.size(): return null
		if tag==0x20746d66:
			if length<16 or bytes.decode_u16(p)!=1 or bytes.decode_u16(p+14)!=16: return null
			channels=bytes.decode_u16(p+2)
			rate=bytes.decode_u32(p+4)
			if channels not in [1,2] or rate<8000 or rate>96000: return null
		if tag==0x61746164 and rate and length>=channels*2 and length%(2*channels)==0:
			var sound:=AudioStreamWAV.new()
			sound.format=AudioStreamWAV.FORMAT_16_BITS
			sound.mix_rate=rate
			sound.stereo=channels==2
			sound.data=bytes.slice(p,p+length)
			sound.loop_mode=AudioStreamWAV.LOOP_FORWARD
			sound.loop_end=length/(channels*2)
			return sound
		p+=length+length%2
	return null
