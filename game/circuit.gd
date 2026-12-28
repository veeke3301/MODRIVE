extends Node3D
## A small, flat proving ground for testing imported cars. One mesh for road furniture.
const G = preload("res://game/geometry.gd")
const COUNT := 128
var g := G.new()
var paint := G.finish(Color("e5e6da"),0.05,0.69)
var accent := G.finish(Color("ec531e"),0,0.56)
var rubber := G.finish(Color("242830"),0,0.7)
var steel := G.finish(Color("58636b"),0.53,0.32)
var grass := G.finish(Color("778057"),0,0.92)
var tarmac := ShaderMaterial.new()
var gravel := G.finish(Color("b2a68a"),0,0.95)
var barriers := PackedVector3Array()

func point(theta:float, margin:float, y:=0.01) -> Vector3:
	var z := sin(theta)*103
	var x := cos(theta)*61.0*(1.0+0.29*pow(sin(theta*2.0),2))
	return Vector3(x+cos(theta)*margin,y,z+sin(theta)*margin)

func strip(i:int, left:float,right:float,y:float,mat:Material) -> void:
	var a := TAU*i/COUNT
	var b := TAU*(i+1)/COUNT
	g.quad(mat,point(a,left,y),point(b,left,y),point(b,right,y),point(a,right,y),Vector3.UP)

func build() -> void:
	tarmac.shader = preload("res://art/road.gdshader")
	set_meta("spawn",Transform3D(Basis.IDENTITY, Vector3(61,0.12,12)))
	g.box(grass,Vector3(0,-0.17,0),Vector3(530,0.27,530))
	var body := StaticBody3D.new()
	add_child(body)
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(530,1,530)
	collider.shape = shape
	collider.position.y = -0.5
	body.add_child(collider)
	for i in COUNT:
		strip(i,-11,11,-0.024,gravel)
		strip(i,-7,7,-0.008,tarmac)
		for s in [-1,1]:
			strip(i,s*6.37,s*6.55,0.0,paint)
			strip(i,s*6.55,s*7.26,0.002,accent if i%2 else paint)
			var a := point(TAU*i/COUNT,11*s,0.0)
			var b := point(TAU*(i+1)/COUNT,11*s,0.0)
			var h := Vector3.UP*1.03
			g.bar(steel,a+h*0.49,b+h*0.49,0.16,0.98)
			g.bar(paint,a+h,b+h,0.18,0.048)
			g.bar(rubber,a+h*0.37,b+h*0.37,0.195,0.104)
			barriers.append_array(PackedVector3Array([a,b,a+h,a+h,b,b+h]))
			if i%6==0:
				g.bar(steel,a,a+h*4.8,0.086)
				g.bar(steel,a+h*4.79,a+h*4.79+Vector3(-s,0,0),0.14)
		if i%2==1: strip(i,-0.065,0.065,0.003,paint)
	var wall := ConcavePolygonShape3D.new()
	wall.set_faces(barriers)
	wall.backface_collision = true
	var rails := CollisionShape3D.new()
	rails.shape = wall
	body.add_child(rails)
	# Starting gantry and timing grid.
	for x in [52,70]:
		g.box(steel,Vector3(x,3,0),Vector3(0.39,6,0.45))
		g.box(accent,Vector3(x,1,0),Vector3(0.58,2,0.58))
	g.box(rubber,Vector3(61,5.6,0),Vector3(18,1.35,0.58))
	g.box(accent,Vector3(61,4.963,0),Vector3(18.1,0.085,0.63))
	for j in 28:
		for k in 2:
			g.box(paint if (j+k)%2 else rubber,Vector3(54.25+j*0.5,0.009,k*0.5),Vector3(0.5,0.008,0.5))
	for j in 5: g.box(accent,Vector3(59.3+j*0.85,5.59,0.31),Vector3(0.5,0.5,0.07))
	# Pit buildings and a distant serrated skyline.
	for j in 12:
		var c := Vector3(37,0,j*6-34.0)
		g.box(steel,c+Vector3.UP*2.5,Vector3(10,5,5.95))
		g.box(rubber,c+Vector3(5,1.65,0),Vector3(0.28,3.3,4.8))
		g.box(paint,c+Vector3.UP*5.25,Vector3(13,0.5,6))
		g.box(accent,c+Vector3(5,4.7,0),Vector3(0.31,0.22,5.95))
	var rng := RandomNumberGenerator.new()
	rng.seed = 131
	for layer in [0,1]:
		var rock := G.finish(Color("576f79") if layer==0 else Color("697964"))
		var last_height:=0.0
		for i in 97:
			var a := TAU*i/96
			var b := TAU*(i+1)/96
			var r:float = 231.0-49*layer
			var p := Vector3(cos(a),0,sin(a))*r
			var q := Vector3(cos(b),0,sin(b))*r
			var height:float = rng.randf_range(24,60)/(1+layer)
			g.quad(rock,p*0.74-Vector3.UP,q*0.74-Vector3.UP,q+Vector3.UP*height,p+Vector3.UP*last_height,-p)
			last_height = height
	g.build(self,"ProvingGround")
