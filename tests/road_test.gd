extends SceneTree
const Store=preload("res://mods/mod_store.gd")
const Driver=preload("res://game/driver.gd")
const Stage=preload("res://game/stage.gd")
var errors:=0
func check(ok:bool,msg:String):
	if not ok:
		errors+=1
		print("FAIL ",msg)
func _init(): call_deferred("run")
func run():
	var dir:=OS.get_cmdline_user_args()[0]
	var folder:=dir.path_join("road_tests")
	var store:=Store.new(folder)
	for file in ["desert.zip","sky.zip","cockpit.zip","car.glb"]:
		check(store.install(dir.path_join(file),"car")!="",file+" "+store.last_report.describe())
	if errors: quit(1);return
	var sky:=store.load_mod("sky")
	check(sky and is_equal_approx(sky.get_meta("extent").z,320.0) and is_equal_approx(sky.get_meta("spawn").origin.y,.38),"map scale and high spawn")
	sky.free()
	check(store.set_adjustment("sky",[.5,17,5,20,0,90,0]),"manual alignment")
	store=Store.new(folder)
	sky=store.load_mod("sky")
	check(is_equal_approx(sky.get_meta("extent").x,160) and is_equal_approx(sky.get_meta("spawn").origin.y,5.28),"baked scaled and rotated map after restart")
	sky.free()
	var car_id:String=""
	for id in store.catalog:
		if id.begins_with("glb_"): car_id=id
	for solo in [false,true]:
		var world:=Stage.new()
		root.add_child(world)
		world.setup(false,1)
		var map:=store.load_mod("desert")
		world.add_child(map)
		var spawn:Transform3D=map.get_meta("spawn")
		check(is_equal_approx(map.get_meta("extent").z,20000.0) and absf(spawn.origin.x-125)<9 and is_equal_approx(spawn.origin.y,110.68),"20 km, automatic road start above sand")
		var d:=Driver.new()
		world.add_child(d)
		var interior:=store.load_mod("cockpit")
		d.setup(interior if solo else store.load_mod(car_id),world.camera,spawn,null if solo else interior)
		if not solo:
			check(not interior.visible,"cabin hidden outside")
			d.change_camera()
			d.change_camera()
		check(d.camera_mode==2 and interior.visible and world.camera.near<.04,"driver view")
		var eye:=d.to_local(world.camera.global_position)
		check(eye.x<0 and eye.y>1.0 and eye.z>-.55 and eye.z<1.0,"eye positioned inside corrected cabin")
		d.throttle=1
		var grounded:=true
		for i in 1500:
			await physics_frame
			if i>60 and (not d.is_on_floor() or absf(d.position.y-110.5)>.12): grounded=false
			if i==100: d.steering=.08
			if i==106: d.steering=-.08
			if i==112: d.steering=0
			if i%290==0: d.change_camera()
		var metres:=d.position.distance_to(spawn.origin)
		print("ROAD solo=",solo," spawn=",spawn.origin," eye=",eye," metres=",metres," speed=",d.speed," grounded=",grounded)
		check(grounded and metres>900 and d.speed>40,"drive through 5 road segments")
		d.brake=true
		for i in 300: await physics_frame
		check(absf(d.speed)<.01 and d.is_on_floor(),"brake")
		d.reset()
		for i in 45: await physics_frame
		check(d.is_on_floor() and absf(d.position.z-spawn.origin.z)<.1,"safe reset")
		world.free()
	print("Road failures ",errors)
	quit(1 if errors else 0)
