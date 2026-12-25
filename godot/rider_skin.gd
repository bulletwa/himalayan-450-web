extends Node3D
# The downloaded rider mesh, bent by a skeleton made here. It is private and not committed; without
# it rider.gd draws its own figure.

const PATH := "../research/references/rider/stunt_rider.glb"  # beside the Godot project
const TUCK := 0.054  # m radius of the jacket arm where it goes into a sleeve
const SCALE := 1.52  # the file is about 1.16 units tall with its helmet

# Joints of the mesh as it stands, arms out: x to the rider's right, y up, -z forward.
const PELVIS := Vector3(0.0, 0.61, 0.02)
const NECK := Vector3(0.0, 0.95, 0.0)
const HEAD := Vector3(0.0, 1.065, -0.01)
const SHOULDER := Vector3(0.13, 0.90, 0.0)
const ELBOW := Vector3(0.25, 0.867, -0.02)
const WRIST := Vector3(0.385, 0.832, -0.06)
const HAND := Vector3(0.48, 0.81, -0.09)
const HIP := Vector3(0.06, 0.60, 0.03)
const KNEE := Vector3(0.092, 0.335, 0.03)
const ANKLE := Vector3(0.115, 0.085, 0.05)
const TOE := Vector3(0.13, 0.025, -0.11)

enum { PELVIS_B, TORSO, HEAD_B, UPPER_L, FORE_L, HAND_L, THIGH_L, SHIN_L, FOOT_L, UPPER_R }
const PER_SIDE := 6  # the right arm and leg follow the left in the same order
const BONES := 15

var skeleton := Skeleton3D.new()
var upper: MeshInstance3D  # head, chest and upper arms: hidden when seeing through the rider's eyes
var rest_length := {}


static func file() -> String:
	var packed := "res://packed/stunt_rider.glb.dat"
	if FileAccess.file_exists(packed):
		return packed
	return ProjectSettings.globalize_path("res://").path_join(PATH)


static func available() -> bool:
	return FileAccess.file_exists(file())


# `gloved` false leaves off the forearms and hands, which hands.gd then draws.
func build(own_hands := true) -> bool:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_buffer(FileAccess.get_file_as_bytes(file()), "", state) != OK or state.get_meshes().is_empty():
		return false
	var source: ImporterMesh = state.get_meshes()[0].mesh
	var arrays := source.get_surface_arrays(0)
	var material := source.get_surface_material(0)
	var cloth := material as BaseMaterial3D
	if cloth != null:
		cloth.rim_enabled = true
		cloth.rim = 0.12
		cloth.rim_tint = 0.6
		cloth.roughness = maxf(cloth.roughness, 0.8)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var top := PackedByteArray()
	var forearm := PackedByteArray()
	bones.resize(points.size() * 4)
	weights.resize(points.size() * 4)
	top.resize(points.size())
	forearm.resize(points.size())
	for i in points.size():
		# the file lies on its back and faces the other way
		points[i] = Vector3(-points[i].x, -points[i].z, -points[i].y)
		normals[i] = Vector3(-normals[i].x, -normals[i].z, -normals[i].y)
		var share := _share(points[i])
		# With separate gloves and sleeves the jacket's arm stops square at the elbow and the sleeve covers the end.
		# Left to fade into a forearm that is not drawn, it ended in ragged points that stuck out of the sleeve.
		var side := 0 if points[i].x < 0.0 else PER_SIDE
		var past_elbow := false
		if not own_hands and share.has(UPPER_L + side):
			var mirror := Vector3(signf(points[i].x), 1, 1)
			var along := ((WRIST - SHOULDER) * mirror).normalized()
			var past := (points[i] - ELBOW * mirror).dot(along)
			if past > 0.0:
				points[i] -= along * past
				past_elbow = true
				past = 0.0
			# and narrows over its last few centimetres to go inside the sleeve
			var from_axis: Vector3 = points[i] - ELBOW * mirror - along * past
			var most_out := lerpf(TUCK / SCALE, 0.2, smoothstep(0.0, 0.07, -past))
			points[i] -= from_axis - from_axis.limit_length(most_out)
			var torso: float = share.get(TORSO, 0.0)
			share = {TORSO: torso, UPPER_L + side: 1.0 - torso}
		var below := 0.0  # how much of this point is forearm and hand
		for bone: int in [FORE_L, HAND_L, FORE_L + PER_SIDE, HAND_L + PER_SIDE]:
			below += share.get(bone, 0.0)
		forearm[i] = int(past_elbow)
		var k := 0
		var most := 0.0
		for bone: int in share:
			if share[bone] > 0.001 and k < 4:
				bones[i * 4 + k] = bone
				weights[i * 4 + k] = share[bone]
				if share[bone] > most:
					most = share[bone]
					top[i] = 1 if bone in [TORSO, HEAD_B, UPPER_L, UPPER_R] else 0
				k += 1
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = null
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights

	var skin := Skin.new()
	for b in BONES:
		skeleton.add_bone("b%d" % b)
		var rest := _rest(b)
		rest_length[b] = rest.length
		skin.add_bind(b, (rest.frame as Transform3D).affine_inverse())
	add_child(skeleton)

	var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var halves := [PackedInt32Array(), PackedInt32Array()]
	for t in range(0, index.size(), 3):
		if not own_hands and forearm[index[t]] + forearm[index[t + 1]] + forearm[index[t + 2]] == 3:
			continue
		var high := top[index[t]] + top[index[t + 1]] + top[index[t + 2]] >= 2
		for k in 3:
			halves[int(high)].append(index[t + k])
	for half in 2:
		arrays[Mesh.ARRAY_INDEX] = halves[half]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.skin = skin
		node.extra_cull_margin = 3.0
		skeleton.add_child(node)
		node.skeleton = NodePath("..")
		if half == 1:
			upper = node
	return true


# How much each bone owns a point of the standing mesh; the shares fade into each other at the joints.
func _share(p: Vector3) -> Dictionary:
	var side := 0 if p.x < 0.0 else PER_SIDE
	var x := absf(p.x)
	var out := {}
	if x > 0.115 and p.y > 0.90 - (x - 0.13) * 0.27 - 0.075 and p.y < 0.98:
		var arm := smoothstep(0.115, 0.175, x)
		var fore := smoothstep(0.22, 0.28, x)
		var hand := smoothstep(0.37, 0.40, x)
		out[TORSO] = 1.0 - arm
		out[UPPER_L + side] = arm * (1.0 - fore)
		out[FORE_L + side] = arm * fore * (1.0 - hand)
		out[HAND_L + side] = arm * fore * hand
	elif p.y > 0.62:
		var head := smoothstep(0.958, 0.985, p.y)
		var chest := smoothstep(0.62, 0.72, p.y)
		out[HEAD_B] = head
		out[TORSO] = (1.0 - head) * chest
		out[PELVIS_B] = (1.0 - head) * (1.0 - chest)
	else:
		var leg := 1.0 - smoothstep(0.52, 0.63, p.y)
		var below_knee := 1.0 - smoothstep(0.30, 0.37, p.y)
		var boot := 1.0 - smoothstep(0.07, 0.11, p.y)
		out[PELVIS_B] = 1.0 - leg
		out[THIGH_L + side] = leg * (1.0 - below_knee)
		out[SHIN_L + side] = leg * below_knee * (1.0 - boot)
		out[FOOT_L + side] = leg * below_knee * boot
	return out


# y runs from a towards b, x as near to `across` as that allows.
static func _frame(a: Vector3, b: Vector3, across: Vector3) -> Transform3D:
	var up := (b - a).normalized()
	var right := (across - up * across.dot(up)).normalized()
	return Transform3D(Basis(right, up, right.cross(up)), a)


func _rest(b: int) -> Dictionary:
	var mirror := Vector3(1, 1, 1) if b >= UPPER_R else Vector3(-1, 1, 1)
	var part := b - PER_SIDE if b >= UPPER_R else b
	var ends: Array
	var across := Vector3.RIGHT
	match part:
		PELVIS_B: ends = [PELVIS, PELVIS + Vector3.UP * 0.1]
		TORSO: ends = [PELVIS, NECK]
		HEAD_B: return {"frame": Transform3D(Basis.IDENTITY, HEAD), "length": 1.0}
		UPPER_L:
			ends = [SHOULDER, ELBOW]
			across = Vector3.UP  # the arms lie along x here, so their tops are what is known
		FORE_L:
			ends = [ELBOW, WRIST]
			across = Vector3.UP
		HAND_L:
			ends = [WRIST, HAND]
			across = Vector3.UP
		THIGH_L: ends = [HIP, KNEE]
		SHIN_L: ends = [KNEE, ANKLE]
		FOOT_L: ends = [ANKLE, TOE]
	var a: Vector3 = ends[0] * mirror
	var z: Vector3 = ends[1] * mirror
	return {"frame": _frame(a, z, across), "length": a.distance_to(z)}


# Put bone b between the posed joints a and c, stretched along itself to reach.
func _bone(b: int, a: Vector3, c: Vector3, across: Vector3, at: Vector3, length := -1.0) -> void:
	var frame := _frame(a - at, c - at, across)
	var long: float = SCALE if length < 0.0 else length / rest_length[b]
	frame.basis = frame.basis * Basis.from_scale(Vector3(SCALE, long, SCALE))
	skeleton.set_bone_pose(b, frame)


# The joints rider.gd has worked out, in world space.
func draw(j: Dictionary) -> void:
	var at: Vector3 = j.pelvis
	skeleton.position = at  # kept with the rider so that the mesh is not culled as if at the start line
	var right: Vector3 = j.right
	var up: Vector3 = j.up
	var spine: Vector3 = (j.neck - j.pelvis).normalized()
	_bone(PELVIS_B, j.pelvis, j.pelvis + spine * 0.1, right, at)
	_bone(TORSO, j.pelvis, j.neck, j.get("chest", right), at, j.pelvis.distance_to(j.neck))
	var head_up: Vector3 = j.get("head_up", up)
	var back: Vector3 = -j.face
	back = (back - head_up * back.dot(head_up)).normalized()
	skeleton.set_bone_pose(HEAD_B, Transform3D(Basis(head_up.cross(back), head_up, back).scaled_local(Vector3.ONE * SCALE), j.head - at - head_up * 0.025))  # down onto the collar
	for name in ["l", "r"]:
		var side := 0 if name == "l" else PER_SIDE
		var shoulder: Vector3 = j["shoulder_" + name]
		var elbow: Vector3 = j["elbow_" + name]
		var grip: Vector3 = j["grip_" + name]
		var wrist: Vector3 = j["wrist_" + name]
		var along: Vector3 = j.get("along_" + name, (grip - wrist).normalized())
		_bone(UPPER_L + side, shoulder, elbow, up, at, shoulder.distance_to(elbow))
		_bone(FORE_L + side, elbow, wrist, up, at, elbow.distance_to(wrist))
		_bone(HAND_L + side, wrist, wrist + along, j.get("palm_" + name, up), at)
		var hip: Vector3 = j["hip_" + name]
		var knee: Vector3 = j["knee_" + name]
		var ankle: Vector3 = j["ankle_" + name]
		var toe: Vector3 = j["toe_" + name]
		_bone(THIGH_L + side, hip, knee, right, at, hip.distance_to(knee))
		_bone(SHIN_L + side, knee, ankle, right, at, knee.distance_to(ankle))
		_bone(FOOT_L + side, ankle, toe, right, at)


func own_eyes(on: bool) -> void:
	upper.layers = 2 if on else 1  # rider.gd's OWN_BODY: out of the eye's sight, not the mirrors'
