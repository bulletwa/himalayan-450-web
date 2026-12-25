extends Node3D
# Results of the structural analysis (fea/export.py), coloured by stress as a share of yield.

const PATH := "res://assets/stress.json"
const CENTRE := Vector3(0, 0.62, -0.72)

var views: Array = []
var current := -1


static func available() -> bool:
	return FileAccess.file_exists(PATH)


func _ready() -> void:
	views = JSON.parse_string(FileAccess.get_file_as_string(PATH))


static func shade(fraction: float) -> Color:
	# blue at no stress, through green and yellow, to red at yield
	return Color.from_hsv(0.66 * (1.0 - clampf(fraction, 0.0, 1.0)), 0.9, 0.95)


# Step to the next part; returns its view, or an empty one after the last.
func next() -> Dictionary:
	current = current + 1 if current + 1 < views.size() else -1
	for child in get_children():
		child.free()
	if current < 0:
		return {}
	var view: Dictionary = views[current]
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	material.roughness = 0.8
	if view.has("segments"):
		for s in view.segments:
			_tube(_v(s.a), _v(s.b), float(s.d), shade(s.f), material)
	else:
		_solid(view, material)
	return view


func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


func _tube(a: Vector3, b: Vector3, diameter: float, colour: Color, material: StandardMaterial3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(colour)
	var along := (b - a).normalized()
	var across := along.cross(Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT).normalized()
	var other := along.cross(across)
	var r := maxf(diameter, 0.012) / 2.0
	for k in 10:
		var ring := []
		for j in [k, k + 1]:
			var angle: float = TAU * j / 10.0
			ring.append(across * cos(angle) * r + other * sin(angle) * r)
		for v in [[a, ring[0]], [b, ring[0]], [b, ring[1]], [a, ring[0]], [b, ring[1]], [a, ring[1]]]:
			st.set_normal((v[1] as Vector3).normalized())
			st.add_vertex(v[0] + v[1])
	_add(st.commit(), material, Vector3.ZERO)


func _solid(view: Dictionary, material: StandardMaterial3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	var v: Array = view.v
	for n in view.f.size():
		st.set_color(shade(view.f[n]))
		st.add_vertex(Vector3(v[3 * n], v[3 * n + 1], v[3 * n + 2]))
	for i in view.i:
		st.add_index(int(i))
	st.generate_normals()
	_add(st.commit(), material, CENTRE)


func _add(mesh: ArrayMesh, material: StandardMaterial3D, at: Vector3) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = at
	add_child(node)
