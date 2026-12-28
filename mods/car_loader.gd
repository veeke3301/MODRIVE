extends RefCounted

func prepare(root:Node3D, manifest:Dictionary, report) -> Node3D:
	var pivot := Node3D.new()
	pivot.add_child(root)
	var scale_factor := float(manifest.get("scale",1.0))
	root.scale = Vector3.ONE*scale_factor
	root.rotation.y = deg_to_rad(manifest.get("yaw",0))
	if manifest.type=="interior":
		var xyz:Array = manifest.get("offset",[0,0,0])
		root.position = Vector3(xyz[0],xyz[1],xyz[2])
		return pivot
	var bounds := AABB()
	var first := true
	var wheels:={}
	for piece in root.get_children():
		var key:String=piece.name.to_lower()
		for token in ["interior","cockpit","dashboard","steeringwheel","steering_wheel"]:
			if token in key: pivot.set_meta("integrated_cabin",true)
		var world_box: AABB = (root.transform * piece.transform)*piece.get_aabb()
		for id in ["fl","fr","rl","rr"]:
			if key.begins_with("wheel_"+id) or key.begins_with("rim_"+id):
				wheels[id]=wheels[id].merge(world_box) if wheels.has(id) else world_box
		bounds = world_box if first else bounds.merge(world_box)
		first = false
	if bounds.size.length()<0.1 or bounds.size.length()>22.0:
		report.fail("Проверьте масштаб автомобиля. Единица длины равна метру.")
		pivot.free()
		return null
	var center := bounds.get_center()
	root.position = Vector3(-center.x,-bounds.position.y,-center.z)
	for id in wheels: wheels[id]=wheels[id].get_center()+root.position
	if wheels: pivot.set_meta("wheel_centers",wheels)
	pivot.set_meta("extent",bounds.size)
	return pivot
