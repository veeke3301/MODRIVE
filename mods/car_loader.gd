extends RefCounted

const Placement=preload("res://mods/placement.gd")
const SIDES:={"lf":"fl","rf":"fr","lr":"rl","rr":"rr","fl":"fl","fr":"fr","rl":"rl"}
static func wheel_id(label:String) -> String:
	var name:=label.to_lower().replace("-","_").replace(" ","_")
	if name.get_slice("_",0) not in ["wheel","rim","tire","tyre"]: return ""
	var code:=name.get_slice("_",1)
	if code.length()>2 and not code.substr(2).is_valid_int(): return ""
	var side:String=SIDES.get(code.left(2),"")
	# Encoded Beam axle number is independent of Godot's numeric suffixes
	# for multiple surfaces of a single wheel.
	var axle:=name.get_slice("_",2)
	if side and axle.length()==5 and axle.begins_with("axle") and axle.right(1) in "23456789":
		return side+axle.right(1)
	return side

static func cabin(label:String) -> bool:
	for token in ["interior","cockpit","dashboard","steeringwheel","steering_wheel"]:
		if token in label.to_lower(): return true
	return false

# Bare GLBs have no MODRIVE axis/scale metadata. Prefer axle names, then the
# height of the two ends of a low car. Leave ambiguous profiles untouched.
static func backwards(root:Node3D,box:AABB) -> bool:
	var front:=[]
	var rear:=[]
	for part in root.get_children():
		var wheel:=wheel_id(part.name)
		if wheel:
			var center:Vector3=root.transform*part.transform*part.get_aabb().get_center()
			if wheel.begins_with("f"): front.append(center.z)
			else: rear.append(center.z)
	if front and rear: return front.min()>rear.max()
	if box.size.y>box.size.x*.95: return false
	var high:=[-INF,-INF]
	var counts:=[0,0]
	var budget:=90000
	for part in root.get_children():
		var pose:Transform3D=root.transform*part.transform
		for i in part.mesh.get_surface_count():
			var n:int=part.mesh.surface_get_array_len(i)
			if n<=0 or n>300000 or budget<=0: continue
			var vertices:PackedVector3Array=part.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
			for k in range(0,n,maxi(1,n/10000)):
				var p:Vector3=pose*vertices[k]
				budget-=1
				var z:=(p.z-box.position.z)/box.size.z
				if z<.12 or z>.88:
					var end:=int(z>.5)
					high[end]=maxf(high[end],p.y)
					counts[end]+=1
				if budget<=0: break
	return mini(counts[0],counts[1])>=12 and high[0]-high[1]>.22*box.size.y

func align_glb(root:Node3D,report) -> void:
	var box:=Placement.bounds(root)
	if box.size.length()>22.0:
		for unit in [.01,.001]:
			var length:float=box.size.length()*unit
			if length<1.0 or length>12.0: continue
			root.scale*=unit
			box=Placement.bounds(root)
			report.warn("Предполагаемые единицы GLB · %s. Проверьте габариты." % ("см" if unit==.01 else "мм"))
			break
	var length:=maxf(box.size.z,box.size.x)
	var width:=minf(box.size.z,box.size.x)
	if length<.025 or width<length*.28 or width>length*.7 or box.size.y<width*.34 or box.size.y>width*1.35: return
	if box.size.x>box.size.z:
		root.rotate_y(PI*.5)
		box=Placement.bounds(root)
	var turn:=backwards(root,box)
	if turn: root.rotate_y(PI)
	if length<2.35:
		root.scale*=4.5/length
		report.warn("Малая модель GLB · длина принята за 4,5 м. Масштаб можно изменить.")
	if turn: report.warn("Нос машины развёрнут по направлению движения. Угол можно изменить.")

# Some Beam exports have different front/rear ride heights before
# suspension settling. Fit the original assembly as a rigid unit. Require
# two matched axle pairs above the lowest point, never infer missing tyres.
static func axle_pitch(wheels:Dictionary,low:float) -> float:
	if wheels.size()!=4: return 0
	for side in ["fl","fr","rl","rr"]:
		if not wheels.has(side): return 0
		var b:AABB=wheels[side]
		if b.size.y<.2 or b.position.y-low>.15: return 0
	for axle in ["f","r"]:
		var left:AABB=wheels[axle+"l"]
		var right:AABB=wheels[axle+"r"]
		if absf(left.position.y-right.position.y)>.015 or absf(left.get_center().z-right.get_center().z)>.1: return 0
		if absf(left.get_center().x-right.get_center().x)<.45: return 0
	var front:Vector3=(wheels.fl.get_center()+wheels.fr.get_center())*.5
	var rear:Vector3=(wheels.rl.get_center()+wheels.rr.get_center())*.5
	if rear.z-front.z<.75: return 0
	var delta:float=(wheels.rl.position.y+wheels.rr.position.y-wheels.fl.position.y-wheels.fr.position.y)*.5
	if absf(delta)<.002 or absf(delta)>.15: return 0
	return clampf(atan2(delta,rear.z-front.z),-.08,.08)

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
	if auto_units and manifest.type=="car" and not manifest.has("scale") and not manifest.has("yaw"):
		align_glb(root,report)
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
	if bounds.size.length()<0.1 or bounds.size.length()>22.0:
		report.fail("Проверьте масштаб автомобиля. Единица длины равна метру.")
		pivot.free()
		return null
	var pitch:=0.0
	if manifest.type=="car" and adjustment[4]==0 and adjustment[6]==0:
		pitch=axle_pitch(wheels,bounds.position.y)
	var tilt:=Basis(Vector3.RIGHT,pitch)
	var floor_level:=bounds.position.y
	if pitch:
		root.basis=tilt*root.basis
		bounds=Placement.bounds(root)
		floor_level=INF
		for box:AABB in wheels.values():
			floor_level=minf(floor_level,(tilt*box.get_center()).y-box.size.y*.5)
	var center := bounds.get_center()
	root.position = Vector3(-center.x,-floor_level,-center.z)+change.origin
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
	if wheels:
		var contacts:={}
		for id in wheels:
			var box:AABB=wheels[id]
			var hub:=tilt*box.get_center()+root.position
			wheels[id]=hub
			contacts[id]=Vector3(hub.x,hub.y-box.size.y*.5,hub.z)
		pivot.set_meta("wheel_centers",wheels)
		pivot.set_meta("wheel_contacts",contacts)
	pivot.set_meta("extent",bounds.size)
	return pivot
