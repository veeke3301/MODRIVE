extends SceneTree
# Opt-in local drive. No third-party data or coordinates are embedded.
const Store=preload("res://mods/mod_store.gd")
const Driver=preload("res://game/driver.gd")
const Stage=preload("res://game/stage.gd")
const Coupe=preload("res://game/coupe.gd")

func _init() -> void: call_deferred("run")

func run() -> void:
	var store:=Store.new("user://highway")
	var args:=OS.get_cmdline_user_args()
	if not store.catalog and args:
		var cards:=await store.inspect(args[0],self)
		if cards:
			var id:=await store.install_choice(cards[0],self)
			print("installed=",id," ",store.last_report.describe())
		store.discard()
		store=Store.new("user://highway")
	if not store.catalog:
		print("FAIL install ",store.last_report.describe())
		quit(1)
		return
	var world:=Stage.new()
	root.add_child(world)
	world.setup(false,1)
	var map=store.load_mod(store.catalog.keys()[0])
	if not map:
		print("FAIL reload ",store.last_report.describe())
		quit(1)
		return
	world.add_child(map)
	var pose:Transform3D=map.get_meta("spawn")
	print("spawn ",pose.origin," ",map.get_meta("start_name")," ",store.last_report.describe())
	var d:=Driver.new()
	world.add_child(d)
	var car:=Coupe.new()
	car.construct()
	d.setup(car,world.camera,pose)
	map.follow(d)
	d.fall_limit=map.get_meta("floor_limit")
	for i in 45: await physics_frame
	var ok:bool=d.is_on_floor()
	print("at rest ",ok," floor=",d.position.y," source=",map.terrain.elevation(d.position)," props=",map.props.placements)
	d.throttle=1
	for i in 240:
		if i%85==0: d.change_camera()
		await physics_frame
	print("start drive ",d.position," ",d.speed)
	ok=ok and d.is_on_floor() and d.speed>5 and d.position.distance_to(pose.origin)>20
	# Pick the longest paved straight stretch from the actual level.
	var longest:=0.0
	var picked:=[]
	var from:=Vector3.ZERO
	var toward:=Vector3.ZERO
	for road in map.terrain.level.roads:
		if road.solid or "asphalt" not in road.mat.to_lower(): continue
		var pts:PackedVector3Array=road.points
		for i in pts.size()-1:
			var delta:=(pts[i+1]-pts[i]).slide(Vector3.UP)
			if delta.length()>longest:
				longest=delta.length()
				picked=[road,i,0,1,0.0,longest]
				from=pts[i]
				toward=delta.normalized()
	if not picked:
		print("FAIL no highway")
		quit(1)
		return
	var route:=PackedVector3Array()
	for i in 401:
		var pair:Array=map.roads.section(picked,i/400.0)
		var point:Vector3=(pair[0]+pair[1])*.5
		route.append(point.slide(Vector3.UP))
	from=route[3]
	toward=(route[4]-from).normalized()
	from.y=map.terrain.elevation(from)+.3
	print("longest=",longest," from=",from," toward=",toward)
	var start:=Transform3D(Basis.looking_at(toward),from)
	d.spawn_pose=start
	d.reset()
	d.throttle=0
	for i in 40: await physics_frame
	d.throttle=1
	var grounded:=0
	var deepest:=0.0
	var ticks:=0
	var moves:=0
	var nearest:=3
	var deviation:=0.0
	var prev:Vector2i=map.center
	for i in 2800:
		if i%400==0: d.change_camera()
		# Follow the exact spline using steering only. No correction of car position.
		var here:=d.position.slide(Vector3.UP)
		while nearest<399 and route[nearest+1].distance_squared_to(here)<route[nearest].distance_squared_to(here): nearest+=1
		var goal:=route[mini(nearest+7,400)]-here
		if nearest<397:
			var closest:=Geometry3D.get_closest_point_to_segment(here,route[nearest-1],route[nearest+1])
			deviation=maxf(deviation,closest.distance_to(here))
			d.steering=clampf((-d.basis.z).signed_angle_to(goal.normalized(),Vector3.UP)*2.1,-.8,.8)
		else: d.steering=0
		await physics_frame
		ticks+=1
		if d.is_on_floor(): grounded+=1
		if map.center!=prev:
			moves+=1
			prev=map.center
		var h:float=map.terrain.elevation(d.position)
		deepest=minf(deepest,d.position.y-h)
		if nearest>=397: break
	var metres:=d.position.distance_to(from)
	print("DRIVE metres=",metres," lane_error=",deviation," speed=",d.speed," contact=",grounded,"/",ticks," delta_y=",deepest," crossings=",moves," active=",map.chunks.size()," props=",map.props.placements," maps=",map.materials.images.size()," end=",d.position)
	ok=ok and deviation<3.0 and deepest>-.25 and moves>=4 and metres>1000 and grounded>ticks*.95 and world.camera.global_transform.is_finite()
	d.throttle=0
	d.brake=true
	for i in 300: await physics_frame
	print("brake ",d.speed," ",d.is_on_floor())
	ok=ok and d.is_on_floor() and absf(d.speed)<.01
	d.spawn_pose=pose
	d.reset()
	for i in 45: await physics_frame
	print("reset ",d.is_on_floor()," ",d.position," ",store.last_report.describe())
	ok=ok and d.is_on_floor() and d.position.distance_to(pose.origin)<.7
	print("PASS level drive" if ok else "FAIL level drive")
	world.free()
	quit(0 if ok else 1)
