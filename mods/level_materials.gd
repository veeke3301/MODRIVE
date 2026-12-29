extends RefCounted
const Builder=preload("res://mods/vehicle_builder.gd")
var level
var decoder
var loaded:={}
var images:={}
var pixels:=0

func _init(data):
	level=data
	decoder=Builder.new(data.pack)

func image(path) -> Texture2D:
	if not path is String or not path: return null
	var file:String=level.resolve(path)
	if not file:
		for ext in [".dds",".png",".jpg",".color.dds"]:
			file=level.resolve(path+ext)
			if not file: file=level.resolve(path.get_basename()+ext)
			if file: break
	if not file: return null
	if images.has(file): return images[file]
	images[file]=null
	var pack=level.pack
	var size:int=pack.byte_size(file)
	if size>pack.job.budget or pack.zip.expanded_total+size>pack.job.budget*4 or pixels>=decoder.image_limits.limit_pixels:
		pack.report.warn("Достигнут бюджет текстур уровня.")
		return null
	var pic:Image=decoder.decode_image(file,pack.bytes(file))
	if not pic: return null
	var remaining:int=decoder.image_limits.limit_pixels-pixels
	while pic.get_width()*pic.get_height()>remaining:
		if remaining<4096: return null
		pic.resize(maxi(1,pic.get_width()/2),maxi(1,pic.get_height()/2))
	pixels+=pic.get_width()*pic.get_height()
	if not pic.has_mipmaps(): pic.generate_mipmaps()
	images[file]=ImageTexture.create_from_image(pic)
	return images[file]

func material(name:String,road:=false) -> StandardMaterial3D:
	var key:=name.to_lower()
	var id:=key+("#road" if road else "")
	if loaded.has(id): return loaded[id]
	var m:=StandardMaterial3D.new()
	m.resource_name=name
	m.cull_mode=BaseMaterial3D.CULL_DISABLED
	m.roughness=.91
	m.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var spec:Dictionary=level.materials.get(key,{})
	var desc:=spec
	if spec.get("Stages") is Array and spec.Stages.size() and spec.Stages[0] is Dictionary:
		desc=spec.Stages[0]
	for k in ["baseColorMap","colorMap","diffuseMap","baseColorDetailTex","baseColorBaseTex","detailMap"]:
		m.albedo_texture=image(desc.get(k))
		if m.albedo_texture: break
	if not m.albedo_texture:
		m.albedo_color=Color("c49f75")
		if "grass" in key: m.albedo_color=Color("7e8453")
		if "rock" in key: m.albedo_color=Color("95745b")
		if "asphalt" in key or (road and not "dirt" in key): m.albedo_color=Color("525154")
		if road: level.pack.report.warn("Часть материалов дороги отсутствует. Применён резервный цвет.")
	elif road:
		m.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		m.alpha_scissor_threshold=.22
	if not road:
		var repeat_size:float=level.positive(desc.get("diffuseSize",desc.get("baseColorDetailTexSize")),8,200000)
		m.uv1_scale=Vector3(1/repeat_size,1/repeat_size,1)
	loaded[id]=m
	return m
