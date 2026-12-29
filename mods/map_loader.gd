extends RefCounted
const Placement=preload("res://mods/placement.gd")
# Each run keeps its own search state. Never reuse a previous map's spawn.
class RoadSearch:
	var best:=-INF
	var point:=Vector3.ZERO
	var yaw:=0.0
	var bottom:=INF
	var requested:=Vector3.ZERO
	var manual:=false

	func consider(a:Vector3,b:Vector3,c:Vector3,road:bool,heading:float) -> void:
		var normal:=(b-a).cross(c-a)
		if absf(normal.y)<0.00001 or normal.y*normal.y<normal.length_squared()*.65: return
		# Project the requested XZ onto this actual triangle, without trusting its winding.
		var u:=(requested-a).cross(c-a).y/normal.y
		var v:=(b-a).cross(requested-a).y/normal.y
		var inside:=u>=-0.000001 and v>=-0.000001 and u+v<=1.000001
		var p:=a+(b-a)*u+(c-a)*v if inside else (a+b+c)/3.0
		var distance:=Vector2(p.x-requested.x,p.z-requested.z).length()
		var score:=(2000000.0 if road else 0.0)+(1000000.0 if inside else 0.0)
		if manual and inside: score+=4000000.0
		score-=distance
		score+=clampf(p.y,-50000,50000)*0.00001
		if score>best:
			best=score
			point=p
			yaw=heading

func prepare(root:Node3D, manifest:Dictionary, report, adjustment:=Placement.DEFAULT, budget:=268435456) -> Node3D:
	var pivot:=Node3D.new()
	pivot.add_child(root)
	var correction:=Placement.transform(adjustment)
	root.transform=correction*Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*float(manifest.get("scale",1))),Vector3.ZERO)
	var search:=RoadSearch.new()
	search.manual=manifest.has("spawn")
	var xyz:Array=manifest.get("spawn",[0,0,0])
	search.requested=correction*Vector3(xyz[0],xyz[1],xyz[2])
	var body:=StaticBody3D.new()
	pivot.add_child(body)
	var used:=0
	for piece in root.get_children():
		var pose:Transform3D=root.transform*piece.transform
		var box:AABB=pose*piece.get_aabb()
		if not box.is_finite() or box.size.length()>100000 or box.get_center().length()>150000:
			report.fail("Проверьте единицы и координаты карты.")
			pivot.free()
			return null
		search.bottom=minf(search.bottom,box.position.y)
		var name:=String(piece.name).to_lower()
		for i in piece.mesh.get_surface_count():
			var n:int=piece.mesh.surface_get_array_index_len(i)
			used+=n if n else piece.mesh.surface_get_array_len(i)
			var mat=piece.get_active_material(i)
			if mat: name+=" "+mat.resource_name.to_lower()
		if used>12000000 or used*28>budget:
			report.fail("Недостаточно памяти для коллизий карты · "+String(piece.name))
			pivot.free()
			return null
		if "skybox" in name or "water_surface" in name: continue
		var road:=false
		for token in ["road","asphalt","highway","track","racing","tarmac","дорог","шоссе"]:
			if token in name: road=true
		var heading:=0.0 if box.size.z>=box.size.x else -PI/2
		if manifest.has("yaw"): heading=deg_to_rad(float(manifest.yaw)+adjustment[5])
		# Bake the full authored transform into vertices. Physics bodies stay at unit scale.
		var faces:PackedVector3Array=pose*piece.mesh.get_faces()
		if faces.is_empty(): continue
		for i in range(0,faces.size(),3):
			search.consider(faces[i],faces[i+1],faces[i+2],road,heading)
		var shape:=ConcavePolygonShape3D.new()
		shape.backface_collision=true
		shape.set_faces(faces)
		var col:=CollisionShape3D.new()
		col.shape=shape
		body.add_child(col)
	if not is_finite(search.best):
		report.fail("На карте не найдено поверхности для старта. Проверьте вертикальную ось.")
		pivot.free()
		return null
	var start:=search.point+Vector3.UP*.18
	pivot.set_meta("spawn",Transform3D(Basis(Vector3.UP,search.yaw),start))
	pivot.set_meta("floor_limit",search.bottom-20.0)
	pivot.set_meta("extent",Placement.bounds(root).size)
	return pivot
