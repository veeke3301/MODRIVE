extends CharacterBody3D
## Arcade bicycle model. Horizontal traction, braking and gravity use a fixed physics tick.
const Coupe = preload("res://game/coupe.gd")
var model: Node3D
var camera: Camera3D
var spawn_pose: Transform3D
var throttle := 0.0
var steering := 0.0
var steer_angle := 0.0
var speed := 0.0
var brake := false
var camera_mode := 0
var streamed_map
var fall_limit:=-35.0
var outer_near:=.12
var engine:AudioStreamPlayer
var stopped := false:
	set(value):
		stopped=value
		if engine: engine.stream_paused=value
var interior: Node3D
var extent := Vector3(1.94,1.29,4.45)
var camera_yaw := 0.0
var braking := false
var orbit_yaw := 0.0
var orbit_pitch := 0.0

func orbit(delta:Vector2) -> void:
	if stopped or camera_mode!=0 or not delta.is_finite(): return
	orbit_yaw=wrapf(orbit_yaw-delta.x*0.006,-PI,PI)
	orbit_pitch=clampf(orbit_pitch+delta.y*0.004,-0.17,1.10)

func center_view() -> void:
	orbit_yaw=0.0
	orbit_pitch=0.0

func setup(car: Node3D, cam: Camera3D, spawn:Transform3D, cabin:Node3D=null) -> void:
	model = car
	add_child(car)
	if car.has_meta("engine_loop"):
		engine=AudioStreamPlayer.new()
		engine.stream=car.get_meta("engine_loop")
		engine.volume_db=clampf(float(car.get_meta("engine_volume_db",-12.0)),-60.0,0.0)
		add_child(engine)
		engine.play()
	interior = cabin
	if interior: add_child(interior)
	extent = car.get_meta("extent",extent)
	camera = cam
	outer_near=cam.near
	if car.has_meta("standalone_cabin"): camera_mode=2
	fall_limit=spawn.origin.y-35.0
	spawn_pose = spawn
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(maxf(extent.x*0.93,0.26),maxf(extent.y*0.77,0.4),maxf(extent.z*0.92,0.6))
	hull.shape = box
	hull.position.y = box.size.y*0.5
	add_child(hull)
	floor_snap_length = 0.36
	floor_max_angle = deg_to_rad(50)
	floor_stop_on_slope = true
	floor_constant_speed = true
	reset()

func reset() -> void:
	center_view()
	transform = spawn_pose
	if streamed_map: streamed_map.sync_car()
	speed = 0.0
	steer_angle = 0.0
	velocity = Vector3.ZERO
	camera_yaw = rotation.y
	update_camera(1.0,true)

func change_camera() -> void:
	center_view()
	camera_mode = (camera_mode+1) % (3 if interior or model.has_meta("integrated_cabin") else 2)
	update_camera(1.0,true)

func _physics_process(dt:float) -> void:
	if stopped: return
	var gas := clampf(throttle,-1,1)
	var v := absf(speed)
	if engine: engine.pitch_scale=1.0+minf(v/42.0,1.1)
	var grounded := is_on_floor()
	braking = brake or speed*gas<0
	var max_steer := lerpf(0.55,0.102,clampf(v/35.0,0.0,1.0))
	steer_angle = move_toward(steer_angle,steering*max_steer,dt*1.72)
	if grounded:
		if brake:
			speed = move_toward(speed,0,dt*13)
		elif gas*speed<0:
			speed = move_toward(speed,0,dt*10.6)
		else:
			speed = clampf(speed+gas*dt*7.85,-11.0,56.0)
		speed = move_toward(speed,0,dt*(0.39+0.00248*v*v+(1.15 if not gas else 0.0)))
		rotate_y(clampf(tan(steer_angle)*speed/maxf(extent.z*0.61,1.1),-1.42,1.42)*dt)
	var target := -basis.z*speed
	var traction := 0.8 if not grounded else (3.3 if brake else 10.1)
	velocity.x = lerpf(velocity.x,target.x,1.0-exp(-traction*dt))
	velocity.z = lerpf(velocity.z,target.z,1.0-exp(-traction*dt))
	velocity.y = -0.42 if grounded else maxf(velocity.y-19*dt,-60)
	move_and_slide()
	for i in get_slide_collision_count():
		var normal := get_slide_collision(i).get_normal()
		if absf(normal.y)<0.55:
			speed *= 1.0-0.8*absf(basis.z.dot(normal))
	if model is Coupe: model.animate_motion(steer_angle,speed*dt)
	if position.y<fall_limit: reset()
	update_camera(dt)

func update_camera(delta:float, snap:=false) -> void:
	camera.h_offset = 0
	var cockpit := camera_mode==2
	camera.near=minf(outer_near,.025) if cockpit else outer_near
	if interior:
		interior.visible = cockpit
		model.visible = not cockpit
	var a := 1.0 if snap else 1.0-exp(-delta*8.2)
	camera_yaw = lerp_angle(camera_yaw,rotation.y,a)
	var follow := Basis(Vector3.UP,camera_yaw+orbit_yaw)
	var eye := global_position
	var focus := eye
	if camera_mode==0:
		var distance:=maxf(7.1,1.60*extent.z)
		var height:=1.54+extent.y
		var amount:=clampf(absf(orbit_yaw)*2.5+absf(orbit_pitch)*4.0,0,1)
		eye += follow.z*distance*cos(orbit_pitch)+Vector3.UP*maxf(0.45,height+distance*sin(orbit_pitch))
		focus += Vector3.UP*(extent.y*lerpf(0.39,0.5,amount))-follow.z*3.1*(1.0-amount)
	elif cockpit:
		var seat:=Vector3(-extent.x*0.19,extent.y*0.82,0.08)
		if interior and interior.has_meta("driver_position"): seat=interior.get_meta("driver_position")
		elif model.has_meta("driver_position"): seat=model.get_meta("driver_position")
		eye += basis*seat
		focus = eye-basis.z*8.0-Vector3.UP*0.4
	else:
		eye += basis*Vector3(0,extent.y*0.92,-extent.z*0.32)
		focus = eye-basis.z*8.0-Vector3.UP*0.78
	camera.global_position = eye
	camera.look_at(focus)
	camera.fov = lerpf(camera.fov, (63.0 if camera_mode==0 else 76.0)+absf(speed)*0.18,a)
