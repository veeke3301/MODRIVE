extends Node3D
const Placement=preload("res://mods/placement.gd")
const Materials=preload("res://mods/level_materials.gd")
var terrain:=preload("res://mods/terrain_pages.gd").new()
var roads:=preload("res://mods/level_roads.gd").new()
var props:=preload("res://mods/level_props.gd").new()
var materials
var chunks:={}
var pending:=[]
var center:=Vector2i(-1000,-1000)
var radius:=4
var car:Node3D
var built:=0

func setup(data,adjust:Array) -> bool:
	var report=data.pack.report
	if not data.side or not terrain.open(data): return report.fail("Карта BeamNG.drive · недоступен кэш TER.")
	if not roads.index(terrain): return false
	materials=Materials.new(data)
	props.index(terrain,materials)
	transform=Placement.transform(adjust)
	radius=clampi(ceili(550.0/(terrain.CELLS*terrain.step*float(adjust[0]))),2,5)
	if data.pack.job.budget<128*1048576: radius=mini(radius,3)
	var choices:Array=data.spawns.duplicate()
	for spawn in data.spawns:
		if spawn.get("name")=="spawn_default":
			choices.erase(spawn)
			choices.push_front(spawn)
			break
	var mid:Vector3=data.offset+Vector3(-1,0,1)*data.step*(data.side-1)*.5
	var starts:=[mid]
	for r in data.roads:
		if not r.solid and starts.size()<33: starts.append(r.points[0])
	for p in starts: choices.append({"position":[-p.x,p.z,p.y]})
	for spawn in choices.slice(0,40):
		var pos:Vector3=data.xyz(spawn.position)
		var heading:Vector3=data.rotation(spawn.get("rotationMatrix"))*Vector3.FORWARD
		var start:=roads.spawn(pos,heading)
		if not start.origin.is_finite() or not terrain.inside(terrain.cell_key(start.origin)): continue
		var location:=transform*start
		var aim:Vector3=(-location.basis.z).slide(Vector3.UP).normalized()
		if not aim or location.basis.y.normalized().y<.65: continue
		location.basis=Basis.looking_at(aim)
		location.origin.y+=.32
		if not refresh(start.origin): return false
		set_meta("spawn",location)
		set_meta("floor_limit",minf(location.origin.y-35,transform.origin.y+data.offset.y*float(adjust[0])-35))
		set_meta("extent",Vector3(data.side*data.step,data.height,data.side*data.step)*float(adjust[0]))
		set_meta("start_name",str(spawn.get("name","TER")))
		return not report.error
	return report.fail("Карта BeamNG.drive · отсутствует безопасный старт на рельефе.")

func build(key:Vector2i) -> bool:
	if not terrain.inside(key) or chunks.has(key): return true
	var chunk:=Node3D.new()
	if not terrain.build(chunk,key,materials) or not roads.build(chunk,key,materials):
		chunk.free()
		return false
	props.build(chunk,key)
	add_child(chunk)
	chunks[key]=chunk
	built+=1
	return true

func refresh(pos:Vector3) -> bool:
	var key:=terrain.cell_key(pos)
	if key==center: return true
	center=key
	for old in chunks.keys():
		var delta:Vector2i=(old-key).abs()
		if maxi(delta.x,delta.y)>radius:
			chunks[old].free()
			chunks.erase(old)
	pending.clear()
	for ring in radius+1:
		for y in range(-ring,ring+1):
			for x in range(-ring,ring+1):
				if maxi(absi(x),absi(y))!=ring: continue
				var next:=key+Vector2i(x,y)
				if chunks.has(next) or not terrain.inside(next): continue
				if ring<=1:
					if not build(next): return false
				else: pending.append(next)
	return true

func follow(driver:Node3D) -> void:
	car=driver
	driver.streamed_map=self

func sync_car() -> void:
	if car: refresh(to_local(car.global_position))

func _physics_process(_dt:float) -> void:
	if not car or car.stopped: return
	sync_car()
	if pending: build(pending.pop_front())
