extends RefCounted
const Fields=preload("res://mods/material_converter.gd")
const Textures=preload("res://mods/texture_converter.gd")
const Builder=preload("res://mods/vehicle_builder.gd")
var level
var decoder
var loaded:={}
var images:={}
var alpha_modes:={}
var by_file:={}
var masks:={}
var pixels:=0

func _init(data):
	level=data
	decoder=Builder.new(data.pack)
	var requested:=int(level.pack.job.limits.get("texture_pixels",0))
	if requested>0: decoder.image_limits.limit_pixels=mini(decoder.image_limits.limit_pixels,requested)
	for name in level.pack.names:
		var basename:String=name.get_file().to_lower()
		if basename.get_extension() in ["dds","png","jpg","jpeg"]:
			by_file[basename]=name if not by_file.has(basename) else ""

func resolve(path,base:="") -> String:
	if not path is String or not path: return ""
	# Resolve declared virtual paths within the selected level and the
	# archive wrapper's shared roots before any basename fallback.
	var rel:String=path.strip_edges().uri_decode().replace("\\","/").to_lower()
	if rel.length()>768 or rel.begins_with("//") or rel.trim_prefix("/").begins_with("@"): return ""
	var virtual:=rel.trim_prefix("/")
	if rel.begins_with("/") or virtual.begins_with("assets/") or virtual.begins_with("levels/") or virtual.begins_with("art/"):
		for variant in Fields.variants(rel):
			if variant.get_extension() not in Fields.IMAGE_EXTENSIONS: continue
			var file:String=level.resolve(variant,base)
			if file: return file
		if virtual.begins_with("levels/") or rel.begins_with("/assets/") or rel.begins_with("/art/"): return ""
	# Shared material libraries use paths relative to their own directory.
	# Keep .. within that allowlisted tree, not the level or a sibling ZIP.
	var scope:String=level.folder
	var marker:=("/"+scope).find("/levels/")
	if marker>=0:
		for group in ["art/","assets/"]:
			var shared:String=scope.left(marker)+group
			if (base.to_lower()+"/").begins_with(shared):
				scope=shared
				break
	return Fields.resolve_local(level.pack,path,base,scope,by_file)

func file_for(desc:Dictionary,keys:Array,base:String) -> String:
	for key in keys:
		var ref=desc.get(key)
		if not ref is String or not ref: continue
		if Fields.skip_reference(ref,level.pack.report): continue
		var file:=resolve(ref,base)
		if file: return file
		level.pack.report.omitted("Материал уровня: нет локальной текстуры · "+ref.left(110))
	return ""

func read_image(file:String) -> Image:
	if not file or level.pack.job.cancelled(): return null
	var pack=level.pack
	var size:int=pack.byte_size(file)
	if size<=0 or size>pack.job.budget or pack.zip.expanded_total+size>pack.job.budget*4:
		pack.report.omitted("Достигнут бюджет текстур уровня.")
		return null
	# Refuse an optional image before the ZIP reader raises a fatal memory
	# error. Its CRC/path checks remain authoritative for data we actually use.
	if size>8*1048576 and not pack.job.headroom(size*2):
		pack.report.warn("Мало свободной памяти для текстуры уровня · "+file.get_file())
		return null
	return decoder.decode_image(file,pack.bytes(file))

func upload(file:String,pic:Image) -> Texture2D:
	if not pic: return null
	var remaining:int=decoder.image_limits.limit_pixels-pixels
	if remaining<1:
		level.pack.report.omitted("Достигнут бюджет текстур уровня.")
		return null
	var dims:=pic.get_size()
	var target:=dims
	while target.x*target.y>remaining: target=Textures.reduce(target)
	if target!=dims:
		# Do not leave a material with a misleading 1x1 replacement for an
		# exhausted texture budget; retain its literal tint or diagnosed fallback.
		if target.x*target.y<4096 and dims.x*dims.y>=4096:
			level.pack.report.omitted("Достигнут бюджет текстур уровня · "+file.get_file())
			return null
		pic.resize(target.x,target.y,Image.INTERPOLATE_BILINEAR)
		level.pack.report.warn("Адаптировано разрешение текстуры уровня · "+file.get_file())
	pixels+=target.x*target.y
	alpha_modes[file]=pic.detect_alpha()
	if not pic.has_mipmaps(): pic.generate_mipmaps()
	images[file]=ImageTexture.create_from_image(pic)
	return images[file]

func image_file(file:String) -> Texture2D:
	if not file: return null
	if images.has(file): return images[file]
	images[file]=null
	if pixels>=decoder.image_limits.limit_pixels:
		level.pack.report.omitted("Достигнут бюджет текстур уровня · "+file.get_file())
		return null
	return upload(file,read_image(file))

func image(path,base:="") -> Texture2D:
	return image_file(resolve(path,base))

func texture(desc:Dictionary,keys:Array,base:String) -> Texture2D:
	# A present but unsupported map must not block a valid declared alias.
	for key in keys:
		var file:=file_for(desc,[key],base)
		var tex:=image_file(file)
		if tex: return tex
	return null

func opacity_image(diffuse:String,mask:String) -> Texture2D:
	if not mask: return image_file(diffuse)
	var key:="opacity:"+JSON.stringify([diffuse,mask])
	if images.has(key): return images[key]
	images[key]=null
	var a:=read_image(diffuse)
	if diffuse and not a: return null
	var b:=a if diffuse==mask else read_image(mask)
	if not b: return null
	# Some exporters reference the same RGBA image for both inputs. Its A
	# already contains the opacity; multiplying by diffuse red erases text.
	if a==b and a.detect_alpha()!=Image.ALPHA_NONE:
		return upload(key,a)
	var dims:=b.get_size().max(a.get_size()) if a else b.get_size()
	var count:=dims.x*dims.y
	if count>level.pack.job.budget/16 or count>decoder.image_limits.limit_pixels-pixels or not level.pack.job.headroom(count*16):
		level.pack.report.warn("Не хватает памяти для маски прозрачности уровня.")
		return null
	if a and a.get_size()!=dims: a.resize(dims.x,dims.y,Image.INTERPOLATE_BILINEAR)
	if b.get_size()!=dims: b.resize(dims.x,dims.y,Image.INTERPOLATE_BILINEAR)
	var data:=PackedByteArray()
	if a:
		a.convert(Image.FORMAT_RGBA8)
		data=a.get_data()
	else:
		if data.resize(count*4)!=OK: return null
		data.fill(255)
	var use_alpha:=b.detect_alpha()!=Image.ALPHA_NONE
	b.convert(Image.FORMAT_RGBA8 if use_alpha else Image.FORMAT_R8)
	var opacity:=b.get_data()
	a=null
	b=null
	for start in range(0,count,65536):
		if level.pack.job.cancelled(): return null
		for i in range(start,mini(count,start+65536)):
			var value:int=opacity[i] if not use_alpha else (opacity[i*4]*opacity[i*4+3]+127)/255
			data[i*4+3]=(data[i*4+3]*value+127)/255
	return upload(key,Image.create_from_data(dims.x,dims.y,false,Image.FORMAT_RGBA8,data))

static func strength(raw,fallback:float) -> float:
	# Beam terrain gives strengths for near/far bands. A single supported
	# detail layer uses the strongest declared value; zero means disabled.
	if raw is Array:
		var best:=0.0
		for n in raw: best=maxf(best,Fields.numeric(n,0))
		return clampf(best,0,1)
	return clampf(Fields.numeric(raw,fallback),0,1)

func detail_mask(amount:float) -> Texture2D:
	var key:=roundi(clampf(amount,0,1)*255)
	if not masks.has(key):
		var pic:=Image.create_empty(1,1,false,Image.FORMAT_RGBA8)
		pic.fill(Color8(key,key,key,255))
		masks[key]=ImageTexture.create_from_image(pic)
	return masks[key]

# TerrainPages calls this with just the layer name. Explicit road and
# object requests must not pick up a terrain material or terrain UV scale.
func material(name:String,road:=false,terrain:=true,source:Dictionary={},base:="",decal:=true) -> StandardMaterial3D:
	terrain=terrain and not road
	var key:=name.to_lower()
	var id:=JSON.stringify([key,road,terrain,source,base,decal])
	if loaded.has(id): return loaded[id]
	var m:=StandardMaterial3D.new()
	m.resource_name=name
	m.cull_mode=BaseMaterial3D.CULL_DISABLED
	m.roughness=.91
	m.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var spec:Dictionary=level.materials.get(key,{})
	if terrain: spec=level.terrain_materials.get(key,spec)
	var desc:=Fields.descriptor(spec,level.pack.report,name) if spec else source
	var origin:String=spec.get("_modrive_base",base)
	# Terrain base colour/satellite is the actual map. Detail and macro maps
	# often contain grayscale data; they are not substitutes for base colour.
	var color_keys:=Fields.COLOR_MAPS.duplicate()
	var modern:bool=terrain and level.terrain.get("materialTextureSet") is String and not level.terrain.materialTextureSet.is_empty()
	if terrain:
		# Legacy and v1.5 declarations may coexist in one file. Classic
		# terrain can have a unique full-map diffuse, not the tiled PBR base.
		if modern: color_keys.push_front("baseColorBaseTex")
		else: color_keys.append("baseColorBaseTex")
	# Keep the selected file paired with its alpha mode and physical scale,
	# even when an unsupported first declaration needs a later alias.
	var color_file:=""
	var mask_file:=file_for(desc,["opacityMap"],origin) if not terrain else ""
	var directory:=origin
	for layer in [desc,source]:
		for field in color_keys:
			var file:=file_for(layer,[field],directory)
			if not file: continue
			if mask_file: m.albedo_texture=opacity_image(file,mask_file)
			if not m.albedo_texture: m.albedo_texture=image_file(file)
			if m.albedo_texture:
				color_file=file
				break
		if m.albedo_texture or not spec or not source: break
		directory=base
	if mask_file and not m.albedo_texture: m.albedo_texture=opacity_image("",mask_file)
	var alpha_key:="opacity:"+JSON.stringify([color_file,mask_file])
	var tint=desc.get("baseColorFactor",desc.get("baseColor",desc.get("diffuseColor",source.get("baseColor"))))
	if tint!=null:
		var rgba:=Fields.rgba(tint)
		m.albedo_color=Color(rgba[0],rgba[1],rgba[2],rgba[3]).linear_to_srgb()
	elif not m.albedo_texture:
		# Missing assets from base BeamNG are diagnosed; use an unobtrusive
		# neutral material, not a random detail/normal texture or a black quad.
		m.albedo_color=Color("b8aa96") if terrain else Color("a2a3a1")
		if terrain and "grass" in key: m.albedo_color=Color("7e8453")
		if terrain and "rock" in key: m.albedo_color=Color("95745b")
		if road and not ("dirt" in key or "sand" in key): m.albedo_color=Color("73716e")
		elif road: m.albedo_color=Color("bca387")
		if road: level.pack.report.warn("Дорожный материал без локального цвета · "+name.left(80))
	m.albedo_color.a*=clampf(Fields.numeric(desc.get("opacityFactor"),1.0),0,1)
	if desc.has("doubleSided") and not Fields.flag(desc.doubleSided): m.cull_mode=BaseMaterial3D.CULL_BACK
	if not terrain:
		if Fields.flag(desc.get("alphaTest")) and m.albedo_texture:
			m.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold=Fields.alpha_threshold(desc.get("alphaRef"))
		elif Fields.flag(desc.get("translucent")) or m.albedo_color.a<.999 or (mask_file and images.get(alpha_key)!=null) or (road and decal and alpha_modes.get(color_file,Image.ALPHA_NONE)!=Image.ALPHA_NONE):
			m.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
			var op:=str(desc.get("translucentBlendOp","")).to_lower()
			if op=="add": m.blend_mode=BaseMaterial3D.BLEND_MODE_ADD
	m.roughness=clampf(Fields.numeric(desc.get("roughnessFactor"),.91),0,1)
	if not desc.has("roughnessFactor") and desc.get("specularPower")!=null:
		m.roughness=clampf(sqrt(2.0/(maxf(0.0,Fields.numeric(desc.specularPower,0))+2.0)),.07,1)
	m.metallic=clampf(Fields.numeric(desc.get("metallicFactor"),0.0),0,1)
	m.normal_texture=texture(desc,["normalBaseTex","normalMap"] if terrain else ["normalMap"],origin)
	m.normal_enabled=m.normal_texture!=null
	m.normal_scale=clampf(Fields.numeric(desc.get("normalMapStrength",desc.get("normalStrength")),1.0),0,4)
	m.roughness_texture=texture(desc,["roughnessBaseTex","roughnessMap"] if terrain else ["roughnessMap"],origin)
	if m.roughness_texture:
		m.roughness_texture_channel=BaseMaterial3D.TEXTURE_CHANNEL_RED
		if not desc.has("roughnessFactor"): m.roughness=1.0
	m.metallic_texture=texture(desc,["metallicBaseTex","metallicMap"] if terrain else ["metallicMap"],origin)
	if m.metallic_texture:
		m.metallic_texture_channel=BaseMaterial3D.TEXTURE_CHANNEL_RED
		if not desc.has("metallicFactor"): m.metallic=1.0
	m.ao_texture=texture(desc,["aoBaseTex","ambientOcclusionMap","occlusionMap"] if terrain else ["ambientOcclusionMap","occlusionMap"],origin)
	m.ao_enabled=m.ao_texture!=null
	m.ao_texture_channel=BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.emission_texture=texture(desc,["emissiveMap"],origin)
	if m.emission_texture or desc.get("emissiveFactor") is Array:
		var raw=desc.get("emissiveFactor",[1,1,1])
		var glow:=Vector3.ONE if m.emission_texture else Vector3.ZERO
		if raw is Array and raw.size()>=3:
			glow=Vector3(clampf(Fields.numeric(raw[0],0),0,32),clampf(Fields.numeric(raw[1],0),0,32),clampf(Fields.numeric(raw[2],0),0,32))
		var power:=maxf(1,glow[glow.max_axis_index()])
		m.emission_enabled=not glow.is_zero_approx()
		m.emission_operator=BaseMaterial3D.EMISSION_OP_MULTIPLY
		m.emission=Color(glow.x/power,glow.y/power,glow.z/power).linear_to_srgb()
		m.emission_energy_multiplier=power
	if terrain:
		var uses_base:bool=color_file!="" and color_file==resolve(desc.get("baseColorBaseTex"),origin)
		var size_field="baseColorBaseTexSize" if uses_base else "diffuseSize"
		var repeat_size:float=level.positive(desc.get(size_field,desc.get("diffuseSize")),8,200000)
		# A single orthophoto may also be the level minimap. If the classic
		# diffuse size agrees with the full grid, honour that registration
		# even when the PBR field describes the raster's pixel dimensions.
		var extent:float=level.side*level.step
		if uses_base and extent>0 and is_equal_approx(level.positive(desc.get("diffuseSize"),0,200000),extent) and color_file==resolve(level.terrain.get("minimapImage"),origin):
			repeat_size=extent
		m.uv1_scale=Vector3(1/repeat_size,1/repeat_size,1)
		var color_strength:=strength(spec.get("baseColorDetailStrength",desc.get("baseColorDetailStrength")),.25 if desc.get("detailMap") else 0.0)
		var normal_strength:=strength(spec.get("normalDetailStrength",desc.get("normalDetailStrength")),0.0)
		if color_strength>0: m.detail_albedo=texture(desc,["baseColorDetailTex","detailMap"],origin)
		if normal_strength>0: m.detail_normal=texture(desc,["normalDetailTex"],origin)
		if m.detail_albedo or m.detail_normal:
			m.detail_enabled=true
			m.detail_uv_layer=BaseMaterial3D.DETAIL_UV_2
			m.detail_blend_mode=BaseMaterial3D.BLEND_MODE_MUL
			m.detail_mask=detail_mask(maxf(color_strength,normal_strength))
			var detail_size:float=level.positive(desc.get("baseColorDetailTexSize",desc.get("detailSize")),4,200000)
			m.uv2_scale=Vector3(1/detail_size,1/detail_size,1)
	loaded[id]=m
	return m
