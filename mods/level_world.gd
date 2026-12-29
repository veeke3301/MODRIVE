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
var lod:=preload("res://mods/terrain_lod.gd").new()
var distance_m:=2000
var metres_per_unit:=1.0
var failed_near:=false
signal stream_error(detail:String)
var car:Node3D
var built:=0

# Worker-safe preparation. Only private data and the TER handle cross
# the thread boundary, after wait_to_finish(). Nodes stay on the main thread.
static func prepare_roads(data):
	var pages:=preload("res://mods/terrain_pages.gd").new()
	if not data.side or not pages.open(data):
		data.pack.report.fail("Карта BeamNG.drive · недоступен кэш TER.")
		return null
	data.pack.job.step("Границы объектов карты",84)
	preload("res://mods/level_props.gd").schedule(data)
	if data.pack.job.cancelled(): return null
	data.pack.job.step("Индекс дорог",86)
	var index:=preload("res://mods/level_roads.gd").new()
	if not index.index(pages) or data.pack.job.cancelled(): return null
	return index

func setup(data,adjust:Array,prepared=null) -> bool:
	var report=data.pack.report
	var index=prepared if prepared else prepare_roads(data)
	if not index: return false
	roads=index
	terrain=index.terrain
	materials=Materials.new(data)
	props.world_id=get_instance_id()
	props.index(terrain,materials)
	transform=Placement.transform(adjust)
	metres_per_unit=float(adjust[0])
	update_radius()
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

func update_radius() -> void:
	var budget:int=terrain.level.pack.job.budget
	var cap:=3 if budget<128*1048576 else (5 if budget<512*1048576 else 6)
	var span:=terrain.CELLS*terrain.step*metres_per_unit
	radius=clampi(ceili(minf(700.0,distance_m)/span),2,cap)
	terrain.limit=clampi((2*radius+3)**2,32,225)

func set_distance(value:int) -> void:
	var target:=clampi(value,500,10000)
	if target==distance_m: return
	distance_m=target
	if not terrain.level: return
	update_radius()
	if car: refresh(to_local(car.global_position),true)
	elif center.x>=0: reschedule(center)

func build(key:Vector2i) -> bool:
	if not terrain.inside(key) or chunks.has(key): return true
	var chunk:=Node3D.new()
	if not terrain.build(chunk,key,materials) or not roads.build(chunk,key,materials):
		terrain.level.pack.report.fail("Не удалось построить участок рельефа · "+str(key))
		chunk.free()
		return false
	props.build(chunk,key)
	add_child(chunk)
	chunks[key]=chunk
	built+=1
	return true

func refresh(pos:Vector3,force:=false) -> bool:
	var key:=terrain.cell_key(pos)
	if key==center and not force: return not failed_near
	return reschedule(key)

func reschedule(key:Vector2i) -> bool:
	center=key
	failed_near=false
	for old in chunks.keys():
		var delta:Vector2i=(old-key).abs()
		if maxi(delta.x,delta.y)>radius:
			props.release(old)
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
					if not build(next):
						failed_near=true
						return false
				else: pending.append(next)
	lod.plan(terrain,center,radius,distance_m,metres_per_unit)
	return true

func follow(driver:Node3D) -> void:
	car=driver
	driver.streamed_map=self

func sync_car() -> void:
	if car: refresh(to_local(car.global_position))

func _physics_process(_dt:float) -> void:
	if not car or car.stopped: return
	sync_car()
	if failed_near:
		car.stopped=true
		stream_error.emit(terrain.level.pack.report.describe())
		return
	# Keep the guard ring first. Give the backdrop a regular slot even
	# while the outer detailed square is still moving.
	if pending and (not lod.pending or Engine.get_physics_frames()%4!=0):
		if not build(pending.pop_front()): failed_near=true
	elif lod.pending: lod.stream(self,terrain,materials)
