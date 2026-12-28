extends RefCounted
## Apply PBR overrides only to named materials. Preserve embedded glTF maps by default.
func apply(root: Node3D, pack, libraries:Dictionary, textures, report) -> void:
	var rules:Dictionary = pack.manifest.get("materials",{})
	var seen := {}
	var cache := {}
	for mesh in root.get_children():
		for i in mesh.mesh.get_surface_count():
			var base: Material = mesh.get_active_material(i)
			if not base is StandardMaterial3D:
				base = StandardMaterial3D.new()
				mesh.set_surface_override_material(i,base)
				report.warn("Применён нейтральный материал PBR.")
			var key := base.resource_name
			if not rules.has(key): continue
			seen[key] = true
			var rule: Dictionary = rules[key]
			var mat := base.duplicate() as StandardMaterial3D
			if rule.has("metallic"): mat.metallic = rule.metallic
			if rule.has("roughness"): mat.roughness = rule.roughness
			if rule.has("color"): mat.albedo_color = Color.from_string(rule.color,mat.albedo_color)
			var path:String = rule.get("albedo","")
			if path:
				var src = libraries.get(path.get_slice(":",0)) if path.contains(":") else pack
				var name := path.get_slice(":",1) if path.contains(":") else path
				if not src or name not in src.names:
					report.warn("Не найдена текстура · "+path)
				else:
					if not cache.has(path):
						cache[path] = textures.convert(src.bytes(name),report)
					if cache[path]: mat.albedo_texture = cache[path]
			mesh.set_surface_override_material(i,mat)
	for key in rules:
		if not seen.has(key): report.warn("Нет материала в GLB · "+key)
