extends RefCounted
## Static geometry is combined by material, keeping wheel/steering pivots separate.
var batches: Dictionary = {}

static func finish(color: Color, metal := 0.0, rough := 0.55, glow := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metal
	m.roughness = rough
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if glow > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = glow
	return m

func surface(mat: Material) -> SurfaceTool:
	if not batches.has(mat):
		var s := SurfaceTool.new()
		s.begin(Mesh.PRIMITIVE_TRIANGLES)
		s.set_material(mat)
		batches[mat] = s
	return batches[mat]

func quad(m: Material, a: Vector3, b: Vector3, c: Vector3, d: Vector3, axis: Vector3, smooth := []) -> void:
	var s := surface(m)
	var n := (b - a).cross(d - a).normalized()
	var flip := n.dot(axis) > 0.0
	if not flip: n = -n
	var ps := [a, b, c, d]
	for i in ([0, 3, 2, 0, 2, 1] if flip else [0, 1, 2, 0, 2, 3]):
		s.set_normal(smooth[i] if smooth.size() == 4 else n)
		s.set_uv(Vector2(float(i == 1 or i == 2), float(i >= 2)))
		s.add_vertex(ps[i])

func box(m: Material, ctr: Vector3, size: Vector3, basis := Basis.IDENTITY) -> void:
	var u := basis.x * (size.x * 0.5)
	var v := basis.y * (size.y * 0.5)
	var w := basis.z * (size.z * 0.5)
	for side in [-1.0, 1.0]:
		var p: Vector3 = ctr + u * side
		quad(m, p-v-w, p+v-w, p+v+w, p-v+w, u*side)
		p = ctr + v * side
		quad(m, p-u-w, p+u-w, p+u+w, p-u+w, v*side)
		p = ctr + w * side
		quad(m, p-u-v, p+u-v, p+u+v, p-u+v, w*side)

func bar(m: Material, a: Vector3, b: Vector3, width: float, height := 0.0) -> void:
	var z := (b-a).normalized()
	if z.is_zero_approx(): return
	var x := Vector3.UP.cross(z).normalized()
	if x.is_zero_approx(): x = Vector3.RIGHT
	box(m, (a+b)*0.5, Vector3(width, width if height == 0 else height, a.distance_to(b)+0.001), Basis(x, z.cross(x), z))

func build(parent: Node3D, label: String) -> MeshInstance3D:
	var mesh := ArrayMesh.new()
	for m in batches:
		var s: SurfaceTool = batches[m]
		s.index()
		s.commit(mesh)
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = mesh
	parent.add_child(instance)
	batches.clear()
	return instance
