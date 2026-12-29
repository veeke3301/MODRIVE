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
		if key.ends_with(".wav"): clip=pcm(bytes,pack.job)
		elif bytes.size()>64 and bytes.slice(0,4).get_string_from_ascii()=="OggS":
			var sound:=AudioStreamOggVorbis.load_from_buffer(bytes)
			if sound and sound.get_length()>0 and sound.get_length()<=120:
				var normalized:=ogg_pcm(sound,pack.job)
				if normalized:
					clip=normalized
				else:
					sound.loop=true
					clip=sound
					pack.report.warn("OGG · нормализация недоступна в текущем бюджете, оставлен исходный цикл.")
		if clip:
			car.set_meta("engine_loop",clip)
			if clip is AudioStreamWAV: car.set_meta("engine_volume_db",-3.0)
			return
		pack.report.warn("Не читается звук двигателя · "+path)
	if blends.size()==1:
		var clip:=idle_sample(pack,blends[0])
		if clip:
			car.set_meta("engine_loop",clip)
			car.set_meta("engine_volume_db",-3.0)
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
	return pcm(pack.bytes(chosen,LIMIT),pack.job)

func pcm(bytes:PackedByteArray,job=null) -> AudioStreamWAV:
	if bytes.size()<44 or bytes.decode_u32(0)!=0x46464952 or bytes.decode_u32(8)!=0x45564157: return null
	var p:=12
	var channels:=0
	var rate:=0
	var width:=0
	var codec:=0
	while p+8<=bytes.size():
		var length:=bytes.decode_u32(p+4)
		var tag:=bytes.decode_u32(p)
		p+=8
		if p+length>bytes.size(): return null
		if tag==0x20746d66:
			if length<16 or width: return null
			codec=bytes.decode_u16(p)
			var bits:=bytes.decode_u16(p+14)
			if codec==1 and bits in [8,16,24,32]: width=bits/8
			elif codec==3 and bits==32: width=4
			else: return null
			channels=bytes.decode_u16(p+2)
			rate=bytes.decode_u32(p+4)
			if channels not in [1,2] or rate<8000 or rate>96000: return null
			if bytes.decode_u16(p+12)!=channels*width: return null
		if tag==0x61746164 and rate and length>=channels*width and length%(width*channels)==0:
			var frames:=length/(channels*width)
			if frames>rate*120: return null
			var samples:=PackedByteArray()
			if width==2 and codec==1:
				samples=bytes.slice(p,p+length)
			else:
				var count:=length/width
				if count*2>LIMIT or (job and count*2>job.budget/4): return null
				if samples.resize(count*2)!=OK: return null
				for i in count:
					if i%16384==0 and job and job.cancelled(): return null
					var offset:=p+i*width
					var v:=0.0
					if codec==3:
						v=bytes.decode_float(offset)
					elif width==1:
						v=(float(bytes[offset])-128.0)/128.0
					elif width==3:
						var sample:=int(bytes[offset]) | int(bytes[offset+1])<<8 | int(bytes[offset+2])<<16
						if sample&0x800000: sample-=0x1000000
						v=float(sample)/8388608.0
					else:
						v=float(bytes.decode_s32(offset))/2147483648.0
					if not is_finite(v): return null
					samples.encode_s16(i*2,roundi(clampf(v,-1.0,1.0)*32767.0))
			return normalized_wave(samples,rate,channels,job)

		p+=length+length%2
	return null


# Decode short Vorbis loops in bounded blocks, not through an Audio player.
# Preserve the original loop when the full decode does not fit memory.
func ogg_pcm(sound:AudioStreamOggVorbis,job) -> AudioStreamWAV:
	var rate:=int(AudioServer.get_mix_rate())
	if rate<8000 or rate>96000: return null
	var frames:=roundi(sound.get_length()*rate)
	var bytes:=frames*4
	if frames<=0 or bytes>mini(LIMIT,job.budget/4) or not job.headroom(bytes*2): return null
	var pcm_bytes:=PackedByteArray()
	if pcm_bytes.resize(bytes)!=OK: return null
	var playback:=sound.instantiate_playback()
	if not playback: return null
	playback.start()
	var offset:=0
	while offset<frames:
		if job.cancelled():
			playback.stop()
			return null
		var count:=mini(4096,frames-offset)
		var frames_pcm:=playback.mix_audio(1.0,count)
		if frames_pcm.size()!=count:
			# Vorbis/resampler may round the tail down by a few frames.
			if offset+count!=frames or count-frames_pcm.size()>32 or frames_pcm.is_empty():
				playback.stop()
				return null
			count=frames_pcm.size()
			frames=offset+count
			pcm_bytes.resize(frames*4)
		for i in count:
			var sample:=frames_pcm[i]
			if not sample.is_finite():
				playback.stop()
				return null
			pcm_bytes.encode_s16((offset+i)*4,roundi(clampf(sample.x,-1,1)*32767.0))
			pcm_bytes.encode_s16((offset+i)*4+2,roundi(clampf(sample.y,-1,1)*32767.0))
		offset+=count
	playback.stop()
	return normalized_wave(pcm_bytes,rate,2,job)

# Fixed gain, not dynamic compression: preserves motor timbre and transients.
# Do not amplify silence/noise and do not clip peaks. All PCM is private,
# temporary runtime data; the ZIP and original samples are never modified.
static func normalized_wave(samples:PackedByteArray,rate:int,channels:int,job=null) -> AudioStreamWAV:
	var count:=samples.size()/2
	var sum:=0.0
	var peak:=0.0
	for i in count:
		if i%16384==0 and job and job.cancelled(): return null
		var v:=float(samples.decode_s16(i*2))/32768.0
		sum+=v*v
		peak=maxf(peak,absf(v))
	if count<=0: return null
	var rms:=sqrt(sum/count)
	if rms>0.0001 and peak>0.0:
		# Target -18 dBFS RMS, peak <= -1 dBFS, gain <= +18 dB.
		var gain:=minf(7.943282,minf(0.12589254/rms,0.89125094/peak))
		if absf(gain-1.0)>0.001:
			for i in count:
				if i%16384==0 and job and job.cancelled(): return null
				samples.encode_s16(i*2,clampi(roundi(samples.decode_s16(i*2)*gain),-32768,32767))
	var wave:=AudioStreamWAV.new()
	wave.format=AudioStreamWAV.FORMAT_16_BITS
	wave.mix_rate=rate
	wave.stereo=channels==2
	wave.data=samples
	wave.loop_mode=AudioStreamWAV.LOOP_FORWARD
	wave.loop_end=count/channels
	return wave
