extends RefCounted
## Local user adjustments are separate from archive metadata. Units are metres and degrees.
const DEFAULT:=[1.0,0.0,0.0,0.0,0.0,0.0,0.0]

static func clean(raw) -> Array:
	var result:=DEFAULT.duplicate()
	if not raw is Array or raw.size()!=7: return result
	for i in 7:
		if (raw[i] is float or raw[i] is int) and is_finite(raw[i]):
			result[i]=clampf(raw[i],.001,1000) if not i else clampf(raw[i],-10000 if i<4 else -360,10000 if i<4 else 360)
	return result

static func transform(v:Array) -> Transform3D:
	return Transform3D(Basis.from_euler(Vector3(v[4],v[5],v[6])*(PI/180.0)).scaled(Vector3.ONE*v[0]),Vector3(v[1],v[2],v[3]))

static func bounds(root:Node3D) -> AABB:
	var first:=true
	var total:=AABB()
	for piece in root.get_children():
		var box:AABB=(root.transform*piece.transform)*piece.get_aabb()
		total=box if first else total.merge(box)
		first=false
	return total
