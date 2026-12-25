extends Node
# The rear-view mirrors while riding: each has a small camera behind its glass, and the glass looks up
# what that camera saw along the ray a slightly convex mirror would send the eye's sight back on.

# UNECE Regulation 81, 7.2.3: a motorcycle mirror's radius of curvature is 1000 to 1500 mm.
const RADIUS := 1.2
const SIZE := 256  # pixels square for each mirror's picture
const AIM := Vector3(0.14, -0.03, 1.0)  # what each shows in the middle: behind, a little to its own side
const REACH := 8.0  # m: from further off the glass is too small to make a picture out in
const FOV := 30.0  # takes in the whole cone a 95 mm mirror of that radius shows from the saddle
const SHADER := """
shader_type spatial;
render_mode unshaded;
uniform sampler2D seen : source_color, filter_linear, repeat_disable;
uniform vec3 centre;  // of the glass, in the world, as are the other vectors
uniform vec3 facing;
uniform mat3 to_picture;  // world directions into the mirror camera's
uniform float spread;  // tan of half its field of view
uniform float radius;
varying vec3 world;
void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec3 off = world - centre;
	off -= facing * dot(off, facing);
	vec3 normal = normalize(facing + off / radius);  // bulging towards the rider
	vec3 ray = to_picture * reflect(normalize(world - CAMERA_POSITION_WORLD), normal);
	vec2 uv = 0.5 + vec2(ray.x, -ray.y) / max(-ray.z, 0.01) / (2.0 * spread);
	ALBEDO = texture(seen, uv).rgb * 0.85;  // silvered glass gives back a little less than it gets
}
"""

var mirrors: Array[Dictionary] = []
var _live := false
var _turn := 0


# Finds the glass among the model's parts: the maker's model has it as a perfect metal, the twin's own as
# a "mirror" finish.
func build(items: Array[Dictionary], sky: Environment) -> void:
	var shader := Shader.new()
	shader.code = SHADER
	# The picture is kept in light values, so that the eye's own camera tone-maps it only once.
	var plain := sky.duplicate() as Environment
	plain.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	plain.tonemap_exposure = 1.0
	plain.adjustment_enabled = false
	plain.glow_enabled = false
	plain.ssao_enabled = false
	for item in items:
		if not item.get("replaced", false) and _is_glass(item):
			_add(item, shader, plain)


func _is_glass(item: Dictionary) -> bool:
	var node: MeshInstance3D = item.node
	if (item.home * node.mesh.get_aabb()).get_center().y < 1.25:
		return false
	if item.info.get("finish", "") == "mirror":
		return true
	var made := node.mesh.surface_get_material(0) as BaseMaterial3D
	return made != null and made.metallic > 0.95 and made.roughness < 0.05


func _add(item: Dictionary, shader: Shader, plain: Environment) -> void:
	var node: MeshInstance3D = item.node
	var arrays := node.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var home: Transform3D = item.home
	var centre := Vector3.ZERO
	var count := 0
	for i in points.size():
		var n := (home.basis * normals[i]).normalized()
		if n.z > 0.7:  # the side towards the rider
			centre += points[i]
			count += 1
	if count == 0:
		return
	centre /= count
	var aim := Vector3(AIM.x * signf((home * centre).x), AIM.y, AIM.z).normalized()
	var view := SubViewport.new()
	view.size = Vector2i(SIZE, SIZE)
	view.use_hdr_2d = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(view)
	var camera := Camera3D.new()
	camera.fov = FOV
	camera.near = 0.6  # past its own housing and the rider's arm, which would fill the glass when they stand or lean
	camera.far = 300.0  # further off is nothing but sky in a picture this small
	view.mesh_lod_threshold = 8.0
	camera.environment = plain
	view.add_child(camera)
	var glass := ShaderMaterial.new()
	glass.shader = shader
	glass.set_shader_parameter("seen", view.get_texture())
	glass.set_shader_parameter("spread", tan(deg_to_rad(FOV / 2.0)))
	glass.set_shader_parameter("radius", RADIUS)
	mirrors.append({"node": node, "view": view, "camera": camera, "glass": glass, "was": node.material_override,
			"centre": centre, "aim": (home.basis.inverse() * aim).normalized()})


# Off, the glass is as the model made it (the garage, with its own lighting and picking).
func set_live(on: bool) -> void:
	if on == _live:
		return
	_live = on
	for mirror in mirrors:
		mirror.node.material_override = mirror.glass if on else mirror.was
		if not on:
			mirror.view.render_target_update_mode = SubViewport.UPDATE_DISABLED


# Each frame while riding. The mirrors take turns, which halves their cost.
func update(eye: Camera3D) -> void:
	set_live(true)
	_turn += 1
	for i in mirrors.size():
		var mirror := mirrors[i]
		var node: MeshInstance3D = mirror.node
		var at: Vector3 = node.global_transform * mirror.centre
		# Turned so that the eye sees along AIM from wherever it is now, as a rider would set it. Left as set
		# from the saddle, the glass would show a standing rider nothing but their own sleeve.
		var aim: Vector3 = (node.global_transform.basis * mirror.aim).normalized()
		var facing := ((eye.global_position - at).normalized() + aim).normalized()
		mirror.glass.set_shader_parameter("centre", at)
		mirror.glass.set_shader_parameter("facing", facing)
		var far := eye.global_position.distance_to(at) > REACH
		node.material_override = mirror.was if far else mirror.glass  # never a picture left standing
		# nothing to draw for glass that is out of sight, seen from behind or too far off
		if (i + _turn) % 2 != 0 or not eye.is_position_in_frustum(at) \
				or facing.dot(eye.global_position - at) <= 0.0 or far:
			continue
		var back := (at - eye.global_position).normalized().bounce(facing)
		var camera: Camera3D = mirror.camera
		camera.look_at_from_position(at, at + back, Vector3.UP)
		mirror.glass.set_shader_parameter("to_picture", camera.global_basis.inverse())
		mirror.view.render_target_update_mode = SubViewport.UPDATE_ONCE
