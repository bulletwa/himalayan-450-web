extends RefCounted
# What the rider's hands and feet are doing, and the grip, levers and pedals moving with them. Looks
# only: the simulation has already had the inputs.

const TWIST := 0.9  # rad of throttle grip from shut to wide open
const PULL := 0.28  # rad of lever travel
const BRAKE_TRAVEL := 0.17  # rad of rear pedal
const SHIFT_TRAVEL := 0.15  # rad of gear pedal
const COVER_SPEED := 20.0  # km/h under which two fingers of each hand stay on the levers

# The right-hand grip and the levers where the model has them, in design axes; these figures stand in
# without it. The left side is their mirror image.
var grip_middle := Vector3(0.339, 1.151, -1.012)
var grip_axis := Vector3(0.95, 0.0, 0.31).normalized()  # outwards
var blades := {1.0: PackedVector3Array(), -1.0: PackedVector3Array()}  # along each lever, by distance out

# Pivots in design axes (right, up, back), found on the model. The levers hinge at their inboard ends.
const LEVER_FRONT := Vector3(0.215, 1.141, -1.100)
const LEVER_CLUTCH := Vector3(-0.215, 1.141, -1.100)
const PEDAL_BRAKE := Vector3(0.175, 0.287, -0.545)
const PEDAL_GEAR := Vector3(-0.160, 0.331, -0.608)

# What the hands and feet do now: all 0 to 1 but `shift`, the gear foot, from -1 (pressing) to 1 (lifting).
var throttle := 0.0
var front := 0.0
var rear := 0.0
var clutch := 0.0  # 1 pulled right in
var shift := 0.0
var aim := 0.0  # where the gear foot is getting to: 1 under the pedal, -1 on top, 0 on the peg
var reach_front := 0.0  # 1 with index and middle fingers on the lever
var reach_clutch := 0.0
var twist := 0.0  # rad

var _pieces: Array[Dictionary] = []


# `items` are the model's parts. Without the maker's model the pedals are the twin's, found by name.
func build(items: Array[Dictionary]) -> void:
	var by_node := {"m2290": "grip", "m2361": "front", "m2457": "clutch", "x_brake": "rear", "x_gear": "gear"}
	var by_name := {"PEDAL, BRAKE": "rear", "PEDAL, GEAR": "gear"}
	for item in items:
		var node_name: String = item.info.get("node", "")
		var kind: String = by_node.get(node_name, "")
		if node_name == "" and by_name.has(item.info.name):
			kind = by_name[item.info.name]
		if kind == "":
			continue
		var piece := {"item": item, "kind": kind}
		if kind == "grip":
			piece.merge(_line_of(item))
			grip_middle = piece.pivot
			grip_axis = piece.axis
		elif kind == "front" or kind == "clutch":
			_measure(item, 1.0 if kind == "front" else -1.0)
		_pieces.append(piece)


func found() -> Array:
	return _pieces.map(func(p: Dictionary) -> String: return p.kind)


# The middle of a grip and the direction of its bar, outwards.
func _line_of(item: Dictionary) -> Dictionary:
	var node: MeshInstance3D = item.node
	var points: PackedVector3Array = node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var box: AABB = item.home * node.mesh.get_aabb()
	var middle := box.get_center()
	var ends := [Vector3.ZERO, Vector3.ZERO]
	var counts := [0, 0]
	for p in points:
		var at: Vector3 = item.home * p
		var side := int(at.x > middle.x)
		ends[side] += at
		counts[side] += 1
	return {"pivot": middle, "axis": (ends[1] / counts[1] - ends[0] / counts[0]).normalized()}


# The middle of a lever's blade every centimetre from 26 to 41 cm out.
func _measure(item: Dictionary, side: float) -> void:
	var node: MeshInstance3D = item.node
	var sums := []
	var counts := []
	sums.resize(16)
	counts.resize(16)
	sums.fill(Vector3.ZERO)
	counts.fill(0)
	for surface in node.mesh.get_surface_count():
		for p: Vector3 in node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
			var at: Vector3 = item.home * p
			var i := roundi((at.x * side - 0.26) * 100.0)
			if i >= 0 and i < 16:
				sums[i] += at
				counts[i] += 1
	var out := PackedVector3Array()
	for i in 16:
		if counts[i] > 0:
			out.append(sums[i] / counts[i])
	blades[side] = out


# A point on a grip's centre line, `out` metres from the bike's middle.
func grip_point(side: float, out: float) -> Vector3:
	var p := grip_middle + grip_axis * ((out - grip_middle.x) / grip_axis.x)
	return Vector3(p.x * side, p.y, p.z)


func grip_line(side: float) -> Vector3:
	return Vector3(grip_axis.x * side, grip_axis.y, grip_axis.z)


# The lever's blade as it is now, pulled or not.
func blade(side: float) -> PackedVector3Array:
	var points: PackedVector3Array = blades[side]
	if points.is_empty():
		for i in 16:
			points.append(Vector3((0.26 + i * 0.01) * side, 1.142, -1.085))
	var pivot := LEVER_FRONT if side > 0.0 else LEVER_CLUTCH
	var turn := Basis(Vector3.UP, -PULL * front * side if side > 0.0 else PULL * clutch)
	var out := PackedVector3Array()
	for p in points:
		out.append(pivot + turn * (p - pivot))
	return out


func reset() -> void:
	throttle = 0.0
	front = 0.0
	rear = 0.0
	clutch = 0.0
	shift = 0.0
	aim = 0.0
	reach_front = 0.0
	reach_clutch = 0.0
	twist = 0.0


# The inputs as given to the simulation, and what it says came of them: speed in km/h, `engaged`, the
# clutch (1 home), and how far a gear change has got (`shift_time`, negative without one) and what the
# foot does in it (`stroke`). `rough` is ground to keep the levers covered on.
func step(delta: float, gas: float, front_brake: float, rear_brake: float, speed: float, engaged: float,
		shift_time := -1.0, stroke := 0.0, rough := false) -> void:
	var changing := shift_time >= 0.0
	var stopped := absf(speed) < 1.0 and gas < 0.02
	var cover := rough or absf(speed) < COVER_SPEED
	throttle = 0.0 if changing and shift_time < 0.35 else gas
	rear = move_toward(rear, 1.0 if stopped else rear_brake, delta * 6.0)  # held on at a stop

	# Fingers first: a lever does not move until they are on it, and they stay while it is off its stop.
	reach_front = move_toward(reach_front, float(cover or front_brake > 0.01 or front > 0.02), delta * 9.0)
	var pull := 1.0 - engaged
	reach_clutch = move_toward(reach_clutch, float(cover or changing or pull > 0.02 or clutch > 0.02), delta * 11.0)
	front = move_toward(front, front_brake if reach_front > 0.7 else 0.0, delta * 9.0)
	clutch = move_toward(clutch, pull if reach_clutch > 0.7 else 0.0, delta * 14.0)

	# The boot gets under the pedal or over it, pushes, and goes back to the peg.
	var ready := smoothstep(0.0, 0.1, shift_time) * (1.0 - smoothstep(0.3, 0.45, shift_time))
	aim = signf(stroke) * ready if changing else 0.0
	shift = stroke * sin(PI * clampf((shift_time - 0.08) / 0.18, 0.0, 1.0)) if changing else 0.0
	twist = throttle * TWIST


# Move the pieces from where the drawing has them.
func apply() -> void:
	for piece in _pieces:
		var turn: Basis
		var pivot: Vector3
		match piece.kind:
			"grip":
				pivot = piece.pivot
				turn = Basis(piece.axis, twist)
			"front":
				pivot = LEVER_FRONT
				turn = Basis(Vector3.UP, -PULL * front)
			"clutch":
				pivot = LEVER_CLUTCH
				turn = Basis(Vector3.UP, PULL * clutch)
			"rear":
				pivot = PEDAL_BRAKE
				turn = Basis(Vector3.RIGHT, -BRAKE_TRAVEL * rear)
			"gear":
				pivot = PEDAL_GEAR
				turn = Basis(Vector3.RIGHT, SHIFT_TRAVEL * shift)
		var item: Dictionary = piece.item
		var home: Transform3D = item.home
		item.node.transform = item.to_body * Transform3D(turn * home.basis, pivot + turn * (home.origin - pivot))


# Back where the drawing has them, for the garage.
func rest() -> void:
	for piece in _pieces:
		var item: Dictionary = piece.item
		item.node.transform = item.to_body * (item.home as Transform3D)
		item.erase("shown")  # so that the parts' own update places it again
