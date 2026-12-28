extends Node3D
## Single original reference car. Measurements in metres, nose along -Z.
const Geometry = preload("res://game/geometry.gd")
const AXLE := 1.36
const R := 0.355
const COLORS := ["f65b20", "dee5e8", "386dc2", "57998d", "363942"]
var g := Geometry.new()
var paint := Geometry.finish(Color(COLORS[0]), 0.47, 0.28)
var glass := Geometry.finish(Color("0b1922"), 0.47, 0.195)
var black := Geometry.finish(Color("10141a"), 0.26, 0.34)
var rim := Geometry.finish(Color("7f8a92"), 0.88, 0.22)
var rubber := Geometry.finish(Color("15171b"), 0.04, 0.77)
var light := Geometry.finish(Color("d4f7ff"), 0.0, 0.2, 4.5)
var red := Geometry.finish(Color("fa2412"), 0.1, 0.2, 3.2)
var wheels: Array[Node3D] = []

# z, half-width, hood height, shoulder height
const PROFILE := [
	[-2.25,0.70,0.536,0.53],[-2.18,0.852,0.558,0.604],[-1.95,0.951,0.606,0.766],
	[-1.60,0.984,0.670,0.873],[-1.32,0.988,0.715,0.895],[-1.05,0.964,0.75,0.86],
	[-0.74,0.934,0.791,0.809],[-0.34,0.910,0.809,0.79],[0.2,0.913,0.82,0.80],
	[0.70,0.946,0.85,0.842],[1.10,1.009,0.871,0.922],[1.39,1.021,0.875,0.952],
	[1.75,1.008,0.858,0.914],[2.08,0.969,0.864,0.867],[2.205,0.883,0.83,0.82]
]

func profile(z: float) -> Vector3:
	for i in range(1, PROFILE.size()):
		var a: Array = PROFILE[i-1]
		var b: Array = PROFILE[i]
		if z <= b[0]:
			var t := inverse_lerp(float(a[0]), float(b[0]), z)
			return Vector3(a[1],a[2],a[3]).lerp(Vector3(b[1],b[2],b[3]),t)
	return Vector3(0.883,0.83,0.82)

func arch(z: float) -> float:
	var dist := absf(absf(z)-AXLE)
	if dist >= 0.414: return 0.152
	if dist > 0.395: return lerpf(0.36,0.152,(dist-0.395)/0.019)
	return 0.36+sqrt(0.395*0.395-dist*dist)

func section(z: float, sign_x: float) -> Array:
	var p := profile(z)
	var w := p.x * sign_x
	var bottom := arch(z)
	var shoulder := p.z - 0.046
	var air := smoothstep(-0.2,0.80,z) * (1.0-smoothstep(0.8,1.1,z))
	return [
		Vector3(0,p.y,z), Vector3(w*0.48,p.y-0.012,z),
		Vector3(w*0.70,lerpf(p.y,p.z,0.56)-0.02,z), Vector3(w*0.83,p.z,z),
		Vector3(w*0.934,p.z-0.009,z), Vector3(w*0.991,shoulder,z),
		Vector3(w,lerpf(shoulder,bottom,0.27),z),
		Vector3(w*(0.989-air*0.065),lerpf(shoulder,bottom,0.72),z),
		Vector3(w*0.967,bottom,z), Vector3(w*0.84,bottom-0.009,z)
	]

func normals(row: Array, prev: Array, following: Array, s: float) -> Array:
	var result := []
	for i in row.size():
		var across: Vector3 = row[mini(row.size()-1,i+1)]-row[maxi(0,i-1)]
		var along: Vector3 = following[i]-prev[i]
		result.append(along.cross(across).normalized()*s)
	return result

func shell(s: float) -> void:
	var rows := []
	for i in 145:
		rows.append(section(lerpf(-2.25,2.205,i/144.0),s))
	var ns := []
	for i in rows.size():
		ns.append(normals(rows[i],rows[maxi(i-1,0)],rows[mini(i+1,rows.size()-1)],s))
	for i in range(1,rows.size()):
		var a: Array = rows[i-1]
		var b: Array = rows[i]
		for k in range(9):
			g.quad(paint if k<8 else black,a[k],b[k],b[k+1],a[k+1],ns[i][k],
				[ns[i-1][k],ns[i][k],ns[i][k+1],ns[i-1][k+1]])
		if a[8].y>0.17: g.bar(black,a[8],b[8],0.014)
		if a[0].z < -0.77:
			g.bar(black,a[2]+Vector3.UP*0.002,b[2]+Vector3.UP*0.002,0.005)
	# Fascias and sill
	for end in [0,144]:
		var row: Array = rows[end]
		for j in 5:
			var a: Vector3 = row[j]
			var b: Vector3 = row[j+1]
			var dir := Vector3.FORWARD if end==0 else Vector3.BACK
			g.quad(paint,a,b,Vector3(b.x,0.156,b.z),Vector3(a.x,0.156,a.z),dir)
	g.bar(black,Vector3(s*0.92,0.144,-0.971),Vector3(s*0.98,0.144,0.96),0.108,0.065)
	g.bar(paint,Vector3(s*0.942,0.198,-0.95),Vector3(s*0.96,0.197,0.89),0.057,0.052)
	for z in [-AXLE,AXLE]:
		for i in 26:
			var a := PI*i/26.0
			var b := PI*(i+1)/26.0
			var u := Vector3(0,0.36+0.388*sin(a),z+0.388*cos(a))
			var v := Vector3(0,0.36+0.388*sin(b),z+0.388*cos(b))
			g.quad(black,u+Vector3(s*0.73,0,0),u+Vector3(s*0.94,0,0),v+Vector3(s*0.94,0,0),v+Vector3(s*0.73,0,0),Vector3.DOWN)
	var points := [
		Vector3(s*0.945,0.765,-0.77),Vector3(s*0.928,0.53,-0.719),
		Vector3(s*0.902,0.27,-0.55), Vector3(s*0.914,0.245,0.52),
		Vector3(s*0.961,0.675,0.742), Vector3(s*0.944,0.842,0.75)]
	for i in range(1,points.size()): g.bar(black,points[i-1],points[i],0.007)
	g.bar(black,Vector3(0.947*s,0.717,0.34),Vector3(0.95*s,0.727,0.506),0.02,0.024)
	g.quad(black,Vector3(0.959*s,0.22,0.36),Vector3(0.982*s,0.29,0.9),
		Vector3(0.99*s,0.696,0.92),Vector3(0.969*s,0.596,0.74),Vector3.RIGHT*s)
	# aero mirror
	g.bar(black,Vector3(0.825*s,0.855,-0.55),Vector3(1.034*s,0.941,-0.532),0.045)
	g.box(black,Vector3(1.04*s,0.958,-0.534),Vector3(0.205,0.073,0.115),Basis(Vector3.UP,s*0.22))
	g.box(paint,Vector3(1.04*s,0.988,-0.534),Vector3(0.198,0.035,0.124),Basis(Vector3.UP,s*0.22))

# Curved canopy strips. Each column gives Z, top, half width, belt half width.
const CABIN := [
	[-1.012,0.738,0.798,0.804],[-0.867,0.846,0.774,0.839],
	[-0.475,1.109,0.704,0.843],[-0.234,1.237,0.658,0.84],
	[-0.101,1.275,0.654,0.839],[0.16,1.294,0.655,0.84],
	[0.50,1.289,0.665,0.862],[0.693,1.256,0.672,0.87],
	[0.931,1.185,0.683,0.865],[1.325,1.012,0.718,0.846],[1.68,0.867,0.75,0.791]
]

func cabin(s:float) -> void:
	for i in range(1,CABIN.size()):
		var a: Array = CABIN[i-1]
		var b: Array = CABIN[i]
		var c := Vector3(s*a[2],a[1]-0.056,a[0])
		var d := Vector3(s*b[2],b[1]-0.056,b[0])
		var e := Vector3(s*a[3],profile(a[0]).z-0.018,a[0])
		var f := Vector3(s*b[3],profile(b[0]).z-0.018,b[0])
		var pillar := i>=8 or i<=1
		g.quad(paint if pillar else glass,c,d,f,e,Vector3.RIGHT*s)
		g.bar(paint,c,d,0.046,0.045)
		g.bar(black,e,f,0.018)
		if i in [1,6,7]: g.bar(black,d,f,0.046)
		for j in 8:
			var t := j/8.0
			var u := (j+1)/8.0
			var mid_a := Vector3(0,a[1],a[0])
			var mid_b := Vector3(0,b[1],b[0])
			var n1 := Vector3(0,0.056*t*(1-t),0)
			var n2 := Vector3(0,0.056*u*(1-u),0)
			g.quad(glass if (i<=3 or i>7) else paint,mid_a.lerp(c,t)+n1,mid_b.lerp(d,t)+n1,
				mid_b.lerp(d,u)+n2,mid_a.lerp(c,u)+n2,Vector3.UP)

func trim(s: float) -> void:
	var a := Vector3(s*0.396,0.533,-2.262)
	var b := Vector3(s*0.727,0.551,-2.256)
	var c := Vector3(s*0.918,0.752,-1.933)
	var d := Vector3(s*0.706,0.715,-1.946)
	g.quad(black,a,b,c,d,Vector3.UP)
	g.bar(light,a+Vector3(0,0.008,-0.008),b+Vector3(0,0.01,-0.009),0.024)
	g.bar(light,b,c,0.022)
	g.bar(light,a.lerp(b,0.4)+Vector3.DOWN*0.055,b+Vector3.DOWN*0.052,0.018)
	g.quad(black,Vector3(s*0.36,0.203,-2.265),Vector3(s*0.679,0.201,-2.26),
		Vector3(s*0.699,0.423,-2.26),Vector3(s*0.483,0.426,-2.265),Vector3.FORWARD)
	for i in 4:
		g.box(rim,Vector3(s*(0.534+0.018*i),0.246+0.04*i,-2.271),Vector3(0.24-0.028*i,0.009,0.01))
	g.bar(black,Vector3(s*0.679,0.139,-2.283),Vector3(s*0.968,0.139,-1.78),0.121,0.051)
	g.bar(black,Vector3(s*0.839,0.643,2.217),Vector3(s*0.990,0.649,1.971),0.055,0.117)
	g.bar(red,Vector3(s*0.84,0.67,2.245),Vector3(s*0.995,0.677,1.963),0.029)
	g.box(black,Vector3(s*0.705,0.269,2.226),Vector3(0.249,0.106,0.073))
	g.box(rim,Vector3(s*0.705,0.269,2.251),Vector3(0.211,0.081,0.046))
	g.box(black,Vector3(s*0.705,0.269,2.272),Vector3(0.19,0.06,0.016))

func ring(mat:Material, s:float, x1:float,r1:float,x2:float,r2:float) -> void:
	for i in 48:
		var a := (TAU*i)/48.0
		var b := (TAU*(i+1))/48.0
		var u := Vector3(0,sin(a),cos(a))
		var v := Vector3(0,sin(b),cos(b))
		var p := Vector3.RIGHT*s*x1
		var q := Vector3.RIGHT*s*x2
		var n := (u*(x2-x1)+Vector3.RIGHT*s*(r1-r2)).normalized()
		var o := (v*(x2-x1)+Vector3.RIGHT*s*(r1-r2)).normalized()
		g.quad(mat,p+u*r1,p+v*r1,q+v*r2,q+u*r2,n,[n,o,o,n])

func wheel(s:float,z:float) -> void:
	ring(rubber,s,-0.136,0.001,-0.131,0.335)
	ring(rubber,s,-0.131,0.335,-0.108,R)
	ring(rubber,s,-0.108,R,0.108,R)
	ring(rubber,s,0.108,R,0.136,0.328)
	ring(rubber,s,0.136,0.328,0.139,0.267)
	ring(black,s,0.14,0.267,0.14,0.246)
	ring(rim,s,0.142,0.265,0.142,0.258)
	ring(black,s,0.01,0.247,0.134,0.246)
	ring(rim,s,0.065,0.211,0.065,0.032)
	ring(black,s,0.139,0.069,0.139,0.001)
	ring(rim,s,0.144,0.036,0.144,0.027)
	g.box(Geometry.finish(Color("d73412"),0.3,0.27),Vector3(s*0.089,0,0.174),Vector3(0.052,0.214,0.06))
	for i in 10:
		var rot := Basis(Vector3.RIGHT,TAU*i/10.0)
		var a := rot*Vector3(0.126*s,0,0.047)
		var b := rot*Vector3(0.132*s,-0.04,0.247)
		g.bar(black,a,b,0.037)
		g.bar(rim,a+Vector3(s*0.02,0,0),b+Vector3(s*0.014,0,0),0.015)
	var pivot := Node3D.new()
	pivot.position = Vector3(s*(0.845 if z<0 else 0.869),R,z)
	add_child(pivot)
	g.build(pivot,"Alloy")
	wheels.append(pivot)

func construct(color_index := 0) -> void:
	paint.clearcoat_enabled = true
	paint.clearcoat = 0.85
	paint.clearcoat_roughness = 0.105
	paint.albedo_color = Color(COLORS[color_index])
	for s in [-1.0,1.0]:
		shell(s)
		cabin(s)
		trim(s)
	g.box(black,Vector3(0,0.14,-2.265),Vector3(1.419,0.056,0.183))
	g.box(black,Vector3(0,0.29,-2.256),Vector3(0.63,0.204,0.024))
	for i in range(-9,10): g.box(rubber,Vector3(0.032*i,0.286,-2.272),Vector3(0.011,0.184,0.016))
	g.box(rim,Vector3(0,0.497,-2.259),Vector3(0.068,0.036,0.018),Basis(Vector3.BACK,0.26))
	g.box(black,Vector3(0,0.643,2.208),Vector3(1.737,0.156,0.041))
	g.box(red,Vector3(0,0.67,2.235),Vector3(1.69,0.025,0.028))
	g.box(black,Vector3(0,0.857,2.16),Vector3(1.863,0.037,0.17))
	g.box(black,Vector3(0,0.184,2.14),Vector3(1.706,0.098,0.228))
	g.box(black,Vector3(0,0.438,2.211),Vector3(0.532,0.132,0.032))
	for i in range(-3,4): g.box(black,Vector3(i*0.14,0.186,2.214),Vector3(0.022,0.155,0.197))
	g.box(black,Vector3(0,0.183,0),Vector3(1.465,0.118,4.282))
	g.build(self,"Coachwork")
	for s in [-1.0,1.0]:
		for z in [-AXLE,AXLE]: wheel(s,z)

func animate_motion(steer:float, distance:float) -> void:
	for wheel_node in wheels:
		wheel_node.rotation.y = steer if wheel_node.position.z<0 else 0.0
		wheel_node.get_child(0).rotate_x(-distance/R)
