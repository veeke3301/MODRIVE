extends RefCounted
## Add data-only decoders here. Each returns a detached Node3D or sets report.error.
var decoders := {"glb": preload("res://mods/glb_converter.gd").new()}

func register(extension: String, converter: RefCounted) -> void:
	decoders[extension.to_lower()] = converter

func convert(filename: String, data: PackedByteArray, report, textures) -> Node3D:
	var ext := filename.get_extension().to_lower()
	if not decoders.has(ext):
		report.foreign([filename])
		return null
	return decoders[ext].convert(data, report, textures)
