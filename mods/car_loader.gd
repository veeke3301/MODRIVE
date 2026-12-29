extends RefCounted

const Placement=preload("res://mods/placement.gd")
const SIDES:={"lf":"fl","rf":"fr","lr":"rl","rr":"rr","fl":"fl","fr":"fr","rl":"rl"}
static func wheel_id(label:String) -> String:
	var name:=label.to_lower().replace("-","_").replace(" ","_")
	if name.get_slice("_",0) not in ["wheel","rim","tire","tyre"]: return ""
	var code:=name.get_slice("_",1)
	if code.length()>2 and not code.substr(2).is_valid_int(): return ""
	return SIDES.get(code.left(2),"")

static func cabin(label:String) -> bool:
	for token in ["interior","cockpit","dashboard","steeringwheel","steering_wheel"]:
		if token in label.to_lower(): return true
	return false

func prepare(root:Node3D, manifest:Dictionary, report, auto_units:=false, adjustment:=Placement.DEFAULT) -> Node3D:
	var pivot := Node3D.new()
	pivot.add_child(root)
	var scale_factor := float(manifest.get("scale",1.0))
	root.scale = Vector3.ONE*scale_factor
	root.rotation.y = deg_to_rad(manifest.get("yaw",0))
	var change:=Placement.transform(adjustment)
	if manifest.type=="interior":
		var raw:=Placement.bounds(root)
		if raw.size.length()<=.00001:
			report.fail("В салоне нет видимой геометрии.")
			pivot.free()
			return null
		# Normalize only a standalone cabin. Keep authored offsets in metres.
		if not manifest.has("scale"):
			var span:=maxf(raw.size.x,raw.size.y*.7)
			root.scale*=clampf(1.62/maxf(.0001,span),.00001,10000.0)
		if not manifest.has("yaw") and raw.size.x>raw.size.z*1.6 and raw.size.y>raw.size.z:
			# A shallow dashboard sits ahead of the driver, facing the seat.
			pivot.set_meta("dashboard_only",true)
	root.basis=change.basis*root.basis
	var bounds := AABB()
	var first := true
	var wheels:={}
	for piece in root.get_children():
		if cabin(piece.name) or piece.has_meta("cabin_group"): pivot.set_meta("integrated_cabin",true)
		var world_box: AABB = (root.transform * piece.transform)*piece.get_aabb()
		var id:String=piece.get_meta("wheel_group",wheel_id(piece.name))
		if id: wheels[id]=wheels[id].merge(world_box) if wheels.has(id) else world_box
		bounds = world_box if first else bounds.merge(world_box)
		first = false
	# Only infer units for an unannotated, oversized car. Keep explicit scales.
	if auto_units and manifest.type=="car" and adjustment[0]==1.0 and bounds.size.length()>22.0:
		for unit in [0.01,0.001]:
			var length:float=bounds.size.length()*unit
			if length<1.0 or length>12.0: continue
			root.scale*=unit
			bounds=AABB(bounds.position*unit,bounds.size*unit)
			for id in wheels:
				var box:AABB=wheels[id]
				wheels[id]=AABB(box.position*unit,box.size*unit)
			report.warn("Предполагаемые единицы GLB · %s. Проверьте габариты." % ("см" if unit==0.01 else "мм"))
			break
	if bounds.size.length()<0.1 or bounds.size.length()>22.0:
		report.fail("Проверьте масштаб автомобиля. Единица длины равна метру.")
		pivot.free()
		return null
	var center := bounds.get_center()
	root.position = Vector3(-center.x,-bounds.position.y,-center.z)+change.origin
	if manifest.type=="interior":
		var xyz:Array=manifest.get("offset",[0,0,0])
		var h:=bounds.size.y
		var width:=bounds.size.x
		var length:=bounds.size.z
		var shallow:=pivot.has_meta("dashboard_only") or length<.8
		var floor_y:=maxf(.12,1.05-h*.49) if shallow else .28
		root.position+=Vector3(xyz[0],xyz[1]+floor_y,xyz[2]-(.58 if shallow else 0.0))
		var seat:=Vector3(-width*.22,floor_y+h*.78,0.12 if shallow else length*.10)
		for piece in root.get_children():
			var key:=String(piece.name).to_lower()
			if "steering" in key or "steer_hr" in key or "steerwheel" in key:
				var wheel:AABB=(root.transform*piece.transform)*piece.get_aabb()
				seat=wheel.get_center()-change.origin+Vector3(0,.29,.43)
				break
		pivot.set_meta("driver_position",seat)
		pivot.set_meta("standalone_cabin",true)
		pivot.set_meta("integrated_cabin",true)
		bounds.size=Vector3(maxf(width*1.12,1.4),maxf(h+floor_y,1.25),maxf(length+1.6,3.8))
	for id in wheels: wheels[id]=wheels[id].get_center()+root.position
	if wheels: pivot.set_meta("wheel_centers",wheels)
	pivot.set_meta("extent",bounds.size)
	return pivot
