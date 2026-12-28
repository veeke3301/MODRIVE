extends RefCounted

func prepare(root:Node3D, manifest:Dictionary, report) -> Node3D:
	var pivot := Node3D.new()
	pivot.add_child(root)
	root.scale = Vector3.ONE*float(manifest.get("scale",1))
	for piece in root.get_children():
		var shape:ConcavePolygonShape3D = piece.mesh.create_trimesh_shape()
		if not shape:
			report.fail("Не удалось создать коллизию карты.")
			pivot.free()
			return null
		shape.backface_collision = true
		var body := StaticBody3D.new()
		var col := CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
		piece.add_child(body)
	var xyz:Array = manifest.get("spawn",[0,0.5,0])
	pivot.set_meta("spawn",Transform3D(Basis(Vector3.UP,deg_to_rad(manifest.get("yaw",0))),Vector3(xyz[0],xyz[1],xyz[2])))
	return pivot
