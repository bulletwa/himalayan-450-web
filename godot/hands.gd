extends Node3D
# The rider's gloves, with jointed fingers, and the jacket sleeves below the elbow. The gloves are the
# Godot XR Tools hand models (DigitalN8m4r3, CC0), downloaded beside the rider mesh; without them
# rider.gd keeps the hands it had.

const PATH := "../research/references/hands/"  # beside the Godot project
const WRIST := Vector3(0.0, 0.0, 0.025)  # in the glove's own axes: fingers along -z, thumb +y
const BAR := Vector3(0.020, 0.0, -0.068)  # the grip's centre line against the palm, x towards the palm side

const RADIUS := [0.027, 0.025, 0.022]  # how near the grip's centre line each length of a finger comes
const MOST := [1.5, 1.7, 1.3]  # rad each joint can bend
const HOOK := 1.0  # rad the last joint curls over the front of a lever
# The thumb goes under the bar and round: where each of its three lengths points to, in the glove's axes,
# x towards the palm side.
const THUMB := [Vector3(0.036, 0.045, -0.045), Vector3(0.047, 0.035, -0.068), Vector3(0.038, 0.022, -0.090)]
const FINGERS := ["Index", "Middle", "Ring", "Little"]
const JOINTS := ["Proximal", "Intermediate", "Distal"]

var _hands := {}  # side: {node, skeleton, joints, wrap: the bends round the grip}
var _sleeves := {}
var _uppers := {}


static func available() -> bool:
	return FileAccess.file_exists(_file("Hand_Glove_R.gltf")) and FileAccess.file_exists(_file("Hand_Glove_L.gltf"))


static func _file(name: String) -> String:
	var packed := "res://packed/%s.dat" % name
	if FileAccess.file_exists(packed):
		return packed
	return ProjectSettings.globalize_path("res://").path_join(PATH).path_join(name)


func build() -> bool:
	var leather := StandardMaterial3D.new()  # plain dark leather: the models' colours are for bare hands
	leather.albedo_color = Color(0.028, 0.028, 0.032)
	leather.roughness = 0.72
	leather.normal_enabled = true
	leather.normal_texture = _texture("glove_normal.png")
	_edge_light(leather)
	for side in ["l", "r"]:
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		if document.append_from_buffer(FileAccess.get_file_as_bytes(_file("Hand_Glove_%s.gltf" % side.to_upper())), "", state) != OK:
			return false
		var scene := document.generate_scene(state)
		var skeletons := scene.find_children("*", "Skeleton3D", true, false)
		if skeletons.is_empty():
			scene.free()
			return false
		var skeleton: Skeleton3D = skeletons[0]
		for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
			mesh.material_override = leather
			mesh.extra_cull_margin = 1.0
		add_child(scene)
		_armour(skeleton, side)
		_hands[side] = {"node": scene, "skeleton": skeleton, "joints": _joints(skeleton, side)}
		_sleeves[side] = _sleeve()
		_uppers[side] = _upper(_sleeves[side])
	return true


# A hard shell over each knuckle, as adventure gloves have, so that the fingers read from above.
func _armour(skeleton: Skeleton3D, side: String) -> void:
	var shell := StandardMaterial3D.new()
	shell.albedo_color = Color(0.05, 0.05, 0.056)
	shell.roughness = 0.38
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	var back := Vector3.RIGHT if side == "r" else Vector3.LEFT
	for finger: String in FINGERS:
		var bone := skeleton.find_bone("%s_Proximal_%s" % [finger, side.to_upper()])
		var rest := skeleton.get_bone_global_rest(bone)
		var holder := BoneAttachment3D.new()
		skeleton.add_child(holder)
		holder.bone_idx = bone
		var pad := MeshInstance3D.new()
		pad.mesh = mesh
		pad.material_override = shell
		var size := Basis.from_scale(Vector3(0.011, 0.017, 0.024))
		pad.transform = rest.affine_inverse() * Transform3D(size, rest.origin + back * 0.009)
		holder.add_child(pad)


func _texture(name: String) -> ImageTexture:
	var image := Image.new()
	image.load_png_from_buffer(FileAccess.get_file_as_bytes(_file(name)))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


# Each finger joint with the axis, in its own frame, that bends it towards the palm.
func _joints(skeleton: Skeleton3D, side: String) -> Dictionary:
	var palm := Vector3.LEFT if side == "r" else Vector3.RIGHT
	var out := {}
	for finger: String in FINGERS:
		var names: Array = JOINTS + ["Tip"]
		var chain := []
		for i in 3:
			var bone := skeleton.find_bone("%s_%s_%s" % [finger, names[i], side.to_upper()])
			var child := skeleton.find_bone("%s_%s_%s" % [finger, names[i + 1], side.to_upper()])
			var rest := skeleton.get_bone_global_rest(bone)
			var along := skeleton.get_bone_global_rest(child).origin - rest.origin
			var axis := along.cross(palm).normalized()
			chain.append({"bone": bone, "next": child, "axis": (rest.basis.orthonormalized().inverse() * axis).normalized(),
					"rest": skeleton.get_bone_rest(bone).basis.get_rotation_quaternion()})
		out[finger] = chain
	return out


# Set once, when the glove is first drawn: each length of the thumb turned to point at its place round the bar.
func _wrap_thumb(skeleton: Skeleton3D, side: String) -> void:
	var names := ["Metacarpal", "Proximal", "Distal", "Tip"]
	var turn := -1.0 if side == "r" else 1.0
	for i in 3:
		var bone := skeleton.find_bone("Thumb_%s_%s" % [names[i], side.to_upper()])
		var child := skeleton.find_bone("Thumb_%s_%s" % [names[i + 1], side.to_upper()])
		var at := skeleton.get_bone_global_pose(bone)
		var from := (skeleton.get_bone_global_pose(child).origin - at.origin).normalized()
		var to: Vector3 = (THUMB[i] * Vector3(turn, 1, 1) - at.origin).normalized()
		var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(bone)).basis.get_rotation_quaternion()
		var rotation := Quaternion(from, to) * at.basis.get_rotation_quaternion()
		skeleton.set_bone_pose_rotation(bone, parent.inverse() * rotation)


# Where a glove goes to hold a grip through `at`: `across` is the line the knuckles follow, outwards, and
# `axis` the grip's own, which the hand turns about. `tip` is how far the fingers point below level, and
# `roll` turns the whole hand with the throttle.
static func hold(side: float, at: Vector3, across: Vector3, axis: Vector3, up: Vector3, tip: float, roll: float) -> Transform3D:
	var thumb := -across.normalized()
	var x := up * side  # the palm faces down: it is -x on the right glove, +x on the left
	x = (x - thumb * x.dot(thumb)).normalized()
	var basis := Basis(x, thumb, x.cross(thumb))
	basis = Basis(axis.normalized() * side, roll - tip) * basis
	return Transform3D(basis, at - basis * Vector3(-BAR.x * side, BAR.y, BAR.z))


# In the rider's own sight the jacket's arms are not drawn (its shoulders would fill the lens), and the sleeve
# would stop at the elbow in mid-air. A plain upper sleeve carries it on towards the shoulder instead.
func own_eyes(on: bool) -> void:
	for upper: Node3D in _uppers.values():
		upper.visible = on


# The joints rider.gd has worked out: each hand's place, how far two fingers have gone to the lever and
# where its blade is, and the arm.
func draw(j: Dictionary) -> void:
	for side: String in ["l", "r"]:
		var hand: Dictionary = _hands[side]
		var wrist: Vector3 = j["wrist_" + side]
		var at: Transform3D
		if j.has("hand_" + side):
			at = j["hand_" + side]
		else:  # thrown off: the hand carries on from the forearm
			var along: Vector3 = (j["grip_" + side] - wrist).normalized()
			var across := along.cross(Vector3.UP).normalized()
			at.basis = Basis(across.cross(along), across, -along)
			at.origin = wrist - at.basis * WRIST
		hand.node.global_transform = at
		if j.has("blade_" + side):
			_fingers(hand, side, at, j["axis_" + side], j["blade_" + side], j["reach_" + side])
		var elbow: Vector3 = j["elbow_" + side]
		_lay(_sleeves[side], elbow, wrist, j.get("palm_" + side, j.up))
		if j.has("shoulder_" + side):
			# from the elbow towards the shoulder, only as far as it takes to leave the picture: nothing where the
			# elbow is out of it already, and never an end in sight or up against the lens
			var shoulder: Vector3 = j["shoulder_" + side]
			var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
			var shown := 0.0
			while shown < 1.0 and _in_picture(camera, elbow.lerp(shoulder, shown)):
				shown += 0.05
			_lay(_uppers[side], elbow, elbow.lerp(shoulder, maxf(shown, 0.001)), j.up)
		for part: String in ["elbow", "plug"]:  # round, not stretched with the arm
			(_sleeves[side].get_node(part) as Node3D).scale.y = 1.0 / elbow.distance_to(wrist)


# Whether any of a sleeve's thickness at `at` is on screen. The frustum's planes face outwards.
func _in_picture(camera: Camera3D, at: Vector3) -> bool:
	if camera == null:
		return false
	for plane: Plane in camera.get_frustum():
		if plane.distance_to(at) > 0.065:
			return false
	return true


func _fingers(hand: Dictionary, side: String, at: Transform3D, axis: Vector3, blade: PackedVector3Array, reach: float) -> void:
	if not hand.has("wrap"):  # the hand never moves about its grip, so once is enough
		_wrap_thumb(hand.skeleton, side)  # here, in the scene: posed any earlier it does not take
		var through := Vector3(-BAR.x * (1.0 if side == "r" else -1.0), BAR.y, BAR.z)
		hand["wrap"] = _wrap(hand, through, (at.basis.inverse() * axis).normalized())
	var local := PackedVector3Array()
	for p in blade:
		local.append(at.affine_inverse() * p)
	var lift := sin(PI * reach)  # up and over the top of the grip on the way
	for i in FINGERS.size():
		var bend: Array = hand.wrap[i]
		if i < 2 and reach > 0.0:
			var over := _on_lever(hand, side, FINGERS[i], local)
			bend = [lerpf(bend[0], over[0], reach) - 0.45 * lift, lerpf(bend[1], over[1], reach) - 0.5 * lift,
					lerpf(bend[2], over[2], reach) - 0.3 * lift]
		for k in 3:
			_bend(hand, FINGERS[i], k, bend[k])


# Each joint in turn bends until the length beyond it meets the grip.
func _wrap(hand: Dictionary, through: Vector3, along: Vector3) -> Array:
	var skeleton: Skeleton3D = hand.skeleton
	var out := []
	for i in FINGERS.size():
		var finger: String = FINGERS[i]
		var bends := [0.0, 0.0, 0.0]
		for k in 3:
			_bend(hand, finger, k, 0.0)
		for k in 3:
			var from: int = hand.joints[finger][k].bone
			var to: int = hand.joints[finger][k].next
			while bends[k] < MOST[k]:
				var a := skeleton.get_bone_global_pose(from).origin
				var b := skeleton.get_bone_global_pose(to).origin
				var near := 1.0
				for f in [0.5, 0.75, 1.0]:
					var p := a.lerp(b, f) - through
					near = minf(near, (p - along * p.dot(along)).length())
				if near <= RADIUS[k]:
					break
				bends[k] += 0.025
				_bend(hand, finger, k, bends[k])
		out.append(bends)
	return out


# The bends that lay a finger over the lever: its last joint just above and ahead of the blade where the
# blade crosses the finger, the tip hooked down in front.
func _on_lever(hand: Dictionary, side: String, finger: String, blade: PackedVector3Array) -> Array:
	var chain: Array = hand.joints[finger]
	var palm := Vector3.LEFT if side == "r" else Vector3.RIGHT
	var skeleton: Skeleton3D = hand.skeleton
	var a := skeleton.get_bone_global_rest(chain[0].bone).origin
	var b := skeleton.get_bone_global_rest(chain[1].bone).origin
	var c := skeleton.get_bone_global_rest(chain[2].bone).origin
	var at := blade[0]
	for i in blade.size() - 1:  # the blade's point level with the finger, along the bar
		var p := blade[i]
		var q := blade[i + 1]
		at = p if absf(p.y - a.y) < absf(at.y - a.y) else at
		if (p.y - a.y) * (q.y - a.y) <= 0.0 and p.y != q.y:
			at = p.lerp(q, (a.y - p.y) / (q.y - p.y))
			break
	var target := at - palm * 0.012 + Vector3.FORWARD * 0.004 - a
	var u := target.dot(Vector3.FORWARD)
	var v := target.dot(palm)
	var first := Vector2((b - a).dot(Vector3.FORWARD), (b - a).dot(palm))
	var second := Vector2((c - b).dot(Vector3.FORWARD), (c - b).dot(palm))
	var l1 := first.length()
	var l2 := second.length()
	var d := clampf(Vector2(u, v).length(), absf(l1 - l2) + 0.001, l1 + l2 - 0.001)
	var knee := acos(clampf((d * d - l1 * l1 - l2 * l2) / (2.0 * l1 * l2), -1.0, 1.0))
	var hip := atan2(v, u) - atan2(l2 * sin(knee), l1 + l2 * cos(knee))
	var bend1 := clampf(wrapf(hip - first.angle(), -PI, PI), -0.6, MOST[0])
	var bend2 := clampf(wrapf(hip + knee - second.angle() - bend1, -PI, PI), 0.0, 1.9)
	return [bend1, bend2, HOOK]


func _bend(hand: Dictionary, finger: String, joint: int, angle: float) -> void:
	var at: Dictionary = hand.joints[finger][joint]
	hand.skeleton.set_bone_pose_rotation(at.bone, at.rest * Quaternion(at.axis, angle))


# Cloth and leather catch a little light along edges turned away from the eye.
func _edge_light(material: StandardMaterial3D) -> void:
	material.rim_enabled = true
	material.rim = 0.12
	material.rim_tint = 0.6


# A jacket sleeve from the elbow (y 0) to the cuff (y 1), creased where cloth bunches.
# A tube of the sleeve's cloth, one metre long for _lay to stretch.
func _upper(sleeve: Node3D) -> Node3D:
	var tube := CylinderMesh.new()
	tube.bottom_radius = 0.058
	tube.top_radius = 0.042
	tube.rings = 24
	tube.height = 1.0
	tube.radial_segments = 32
	var shown := MeshInstance3D.new()
	shown.mesh = tube
	# thinning to nothing as it nears the lens, where the shoulder end would fill a corner of the view
	var cloth := (sleeve.get_node("elbow") as MeshInstance3D).material_override.duplicate() as StandardMaterial3D
	shown.material_override = cloth
	shown.position.y = 0.5
	var node := Node3D.new()
	node.add_child(shown)
	node.visible = false
	add_child(node)
	return node


func _sleeve() -> Node3D:
	var cloth := StandardMaterial3D.new()
	cloth.albedo_color = Color(0.055, 0.07, 0.105)
	cloth.roughness = 0.92
	var weave := FastNoiseLite.new()
	weave.frequency = 0.25
	var bumps := NoiseTexture2D.new()
	bumps.noise = weave
	bumps.as_normal_map = true
	bumps.seamless = true
	cloth.normal_enabled = true
	cloth.normal_texture = bumps
	cloth.normal_scale = 0.6
	cloth.uv1_scale = Vector3(3, 3, 1)
	_edge_light(cloth)
	var strap := StandardMaterial3D.new()
	strap.albedo_color = Color(0.012, 0.012, 0.014)
	strap.roughness = 0.7

	var node := Node3D.new()
	add_child(node)
	# [y, radius], the last ring of the cloth tucked under the strap
	_tube(node, [[-0.12, 0.02], [-0.06, 0.05], [0.0, 0.062], [0.12, 0.06], [0.3, 0.056], [0.5, 0.05], [0.68, 0.045], [0.82, 0.042], [0.92, 0.038]], cloth, 0.0045)
	# the elbow: round, so that the sleeve closes over the upper arm however far it bends
	var ball := SphereMesh.new()
	ball.radius = 0.0615
	ball.height = 0.123
	var elbow := MeshInstance3D.new()
	elbow.mesh = ball
	elbow.material_override = cloth
	elbow.name = "elbow"
	node.add_child(elbow)
	# and a plug just inside that end of the tube, which the rider would otherwise look into
	var plug := SphereMesh.new()
	plug.radius = 0.046
	plug.height = 0.092
	var stop := MeshInstance3D.new()
	stop.mesh = plug
	stop.material_override = cloth
	stop.name = "plug"
	stop.position.y = -0.06
	node.add_child(stop)
	_tube(node, [[0.86, 0.040], [0.875, 0.0425], [0.955, 0.041], [0.97, 0.036]], strap, 0.0)
	return node


func _tube(parent: Node3D, profile: Array, material: Material, crease: float) -> void:
	const AROUND := 40
	const STEPS := 5  # rings between two of the profile's
	var noise := FastNoiseLite.new()
	noise.frequency = 1.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := (profile.size() - 1) * STEPS + 1
	for r in rings:
		var i := mini(r / STEPS, profile.size() - 2)
		var f := float(r - i * STEPS) / STEPS
		var y := lerpf(profile[i][0], profile[i + 1][0], f)
		var radius := lerpf(profile[i][1], profile[i + 1][1], f)
		var bunch := 1.0 - smoothstep(0.05, 0.45, y) + smoothstep(0.55, 0.85, y) * 0.8
		for a in AROUND + 1:
			var angle := TAU * (a % AROUND) / AROUND
			var fold := noise.get_noise_3d(cos(angle) * 1.6, y * 14.0, sin(angle) * 1.6) * crease * bunch * 2.0
			st.set_uv(Vector2(float(a) / AROUND, y))
			st.add_vertex(Vector3(cos(angle) * (radius + fold), y, sin(angle) * (radius + fold)))
	for r in rings - 1:
		for a in AROUND:
			var v := r * (AROUND + 1) + a
			for k in [v, v + 1, v + AROUND + 1, v + 1, v + AROUND + 2, v + AROUND + 1]:
				st.add_index(k)
	st.generate_normals()
	st.generate_tangents()
	var mesh := MeshInstance3D.new()
	mesh.mesh = st.commit()
	mesh.material_override = material
	parent.add_child(mesh)


func _lay(node: Node3D, a: Vector3, b: Vector3, across: Vector3) -> void:
	var up := (b - a).normalized()
	var right := (across - up * across.dot(up)).normalized()
	node.global_transform = Transform3D(Basis(right, up * a.distance_to(b), right.cross(up)), a)
